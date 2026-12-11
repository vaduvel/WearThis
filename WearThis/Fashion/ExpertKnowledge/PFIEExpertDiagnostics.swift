import Foundation

/// Deliberately separate recommendation evidence from the selected outfit's score.
enum PFIEExpertMode: String, Sendable {
    case off, knowledgeShadow, criticRefinerShadow, verifiedOntologyShadow

    var runsCritic: Bool { self == .criticRefinerShadow || self == .verifiedOntologyShadow }

    static var launchMode: Self {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-wearthis-pfie2-verified-ontology-shadow") { return .verifiedOntologyShadow }
        if args.contains("-wearthis-pfie2-refiner-shadow") { return .criticRefinerShadow }
        if args.contains("-wearthis-pfie2-knowledge-shadow") { return .knowledgeShadow }
        #endif
        return .off
    }
}

enum ExpertValue: Decodable, Equatable, Sendable {
    case boolean(Bool), number(Double), text(String), array([Self])
    init(from decoder: Decoder) throws {
        let v = try decoder.singleValueContainer()
        if let b = try? v.decode(Bool.self) { self = .boolean(b) }
        else if let n = try? v.decode(Double.self), n.isFinite { self = .number(n) }
        else if let s = try? v.decode(String.self) { self = .text(s) }
        else if let a = try? v.decode([Self].self) { self = .array(a) }
        else { throw DecodingError.dataCorruptedError(in: v, debugDescription: "Invalid expert predicate") }
    }
}

/// Shared predicate vocabulary. Undelivered evidence can be declared, but evaluates as unknown.
private enum ExpertFactContract {
    static let booleans: Set<String> = [
        "accessory_optional", "accessory_locked", "all_garments_available", "accessory_purpose_verified",
        "intentional_complexity", "shared_pattern_anchor", "contrast_intent", "user_requests_layer", "thermal_need_extra_layer",
        "layer_fit_conflict_verified", "shoe_allowed_by_explicit_code", "rain", "outdoor_exposure",
        "rain_protection_verified", "wearer_reports_too_warm", "wearer_reports_too_cold", "oversized_intent",
        "coverage_requirement_met", "long_walk", "shoe_comfort_confirmed", "style_intent_supported", "style_intent_known",
        "tuck_feasible", "waist_accessible", "untucked_feasible", "sleeve_roll_feasible", "sleeve_push_feasible",
        "jacket_open_feasible", "jacket_close_feasible", "thermal_need_closed", "cardigan_open_feasible",
        "cardigan_button_feasible", "belt_available", "belt_compatible", "cuff_feasible", "drape_feasible",
        "layer_exposure_feasible", "scarf_available", "scarf_placement_feasible", "statement_accessory_available",
        "focal_piece_count_zero_verified", "academy_print_anchor_missing", "academy_equal_waist_split",
        "academy_waist_unmarked", "academy_hem_disrupted", "academy_neckline_overlap",
        "academy_visual_weight_mismatch", "academy_shoe_hem_conflict", "academy_single_surface",
        "academy_bag_option", "academy_has_explicit_action", "academy_unfastened_outer", "academy_layer_fit_conflict"
    ]
    static let numbers: Set<String> = [
        "focal_piece_count", "optional_layer_count", "formality_gap", "dominant_pattern_count",
        "focal_color_count", "optional_accessory_count"
    ]
    static let texts: [String: Set<String>] = [
        "exposure": Set(FashionExposure.allCases.map(\.rawValue)),
        "intent": Set(FashionStyle.allCases.map(\.rawValue)).union(["defined_waist"]),
        "dress_code": Set(FashionDressCode.allCases.map(\.rawValue)),
        "top_volume": ["low", "medium", "high"],
        "bottom_volume": ["low", "medium", "high"],
        "occasion": Set(Occasion.allCases.map(\.rawValue)),
        "season": Set(WearSeason.allCases.map(\.rawValue))
    ]

    static func accepts(_ value: ExpertValue, for key: String) -> Bool {
        switch value {
        case .boolean: booleans.contains(key) || AcademyWearOperation.allCases.contains { $0.fact == key }
        case .number: numbers.contains(key)
        case .text(let value): texts[key]?.contains(value) ?? false
        case .array: false
        }
    }
}

enum ExpertFact: Equatable, Sendable {
    case known(ExpertValue), unknown, conflicting
    var value: ExpertValue? { if case let .known(v) = self { v } else { nil } }
}

struct ExpertEvidence: Equatable, Sendable {
    private(set) var facts: [String: ExpertFact] = [:]
    subscript(_ name: String) -> ExpertFact { facts[name] ?? .unknown }

    mutating func record(_ key: String, _ value: ExpertValue?) {
        guard let value else { return }
        guard let old = facts[key] else { facts[key] = .known(value); return }
        if old != .known(value) { facts[key] = .conflicting }
    }

    mutating func conflict(_ key: String) { facts[key] = .conflicting }

    mutating func overlay(_ other: Self) {
        for (key, fact) in other.facts {
            if fact == .conflicting { conflict(key) }
            else { record(key, fact.value) }
        }
    }
}

enum ExpertRuleState: String, Equatable, Sendable { case hit, noHit, unknown, conflicting }

indirect enum ExpertPredicate: Decodable, Sendable {
    enum Operation: String, Decodable, Sendable { case eq, ne, `in`, gt, gte, lt, lte, between, equalsFact }
    case comparison(feature: String, operation: Operation, value: ExpertValue)
    case all([Self]), any([Self]), not(Self)

    private enum CodingKeys: String, CodingKey { case feature, op, value, all, any, not }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let keys = Set(c.allKeys)
        switch keys {
        case [.feature, .op, .value]: self = try .comparison(feature: c.decode(String.self, forKey: .feature),
                                                             operation: c.decode(Operation.self, forKey: .op),
                                                             value: c.decode(ExpertValue.self, forKey: .value))
        case [.all]: self = try .all(c.decode([Self].self, forKey: .all))
        case [.any]: self = try .any(c.decode([Self].self, forKey: .any))
        case [.not]: self = try .not(c.decode(Self.self, forKey: .not))
        default: throw FashionKnowledgeEngine.Failure.invalidPack
        }
    }

    var isValid: Bool { valid(depth: 0) }

    private func valid(depth: Int) -> Bool {
        guard depth < 8 else { return false }
        switch self {
        case .all(let terms), .any(let terms):
            return (1...24).contains(terms.count) && terms.allSatisfy { $0.valid(depth: depth + 1) }
        case .not(let term): return term.valid(depth: depth + 1)
        case let .comparison(feature, op, value):
            switch op {
            case .eq, .ne: return ExpertFactContract.accepts(value, for: feature)
            case .gt, .gte, .lt, .lte:
                return ExpertFactContract.numbers.contains(feature) && ExpertFactContract.accepts(value, for: feature)
            case .in:
                guard case let .array(values) = value else { return false }
                return !values.isEmpty && values.allSatisfy { ExpertFactContract.accepts($0, for: feature) }
            case .between:
                guard case let .array(values) = value, values.count == 2,
                      case let .number(low) = values[0], case let .number(high) = values[1] else { return false }
                return ExpertFactContract.numbers.contains(feature) && low <= high
            case .equalsFact:
                guard case let .text(other) = value else { return false }
                let booleans = ExpertFactContract.booleans.union(AcademyWearOperation.allCases.map(\.fact))
                return (booleans.contains(feature) && booleans.contains(other))
                    || (ExpertFactContract.numbers.contains(feature) && ExpertFactContract.numbers.contains(other))
                    || (ExpertFactContract.texts[feature] != nil && ExpertFactContract.texts[feature] == ExpertFactContract.texts[other])
            }
        }
    }

    func evaluate(_ evidence: ExpertEvidence) -> ExpertRuleState {
        func aggregate(_ terms: [Self], decisive: ExpertRuleState, fallback: ExpertRuleState) -> ExpertRuleState {
            let states = terms.map { $0.evaluate(evidence) }
            if states.contains(decisive) { return decisive }
            if states.contains(.conflicting) { return .conflicting }
            if states.contains(.unknown) { return .unknown }
            return fallback
        }
        switch self {
        case .all(let terms): return aggregate(terms, decisive: .noHit, fallback: .hit)
        case .any(let terms): return aggregate(terms, decisive: .hit, fallback: .noHit)
        case .not(let term):
            let result = term.evaluate(evidence)
            if result == .hit { return .noHit }
            if result == .noHit { return .hit }
            return result
        case let .comparison(feature, op, value):
            let observed = evidence[feature]
            let target: ExpertFact
            if op == .equalsFact, case let .text(other) = value { target = evidence[other] }
            else { target = .known(value) }
            if observed == .conflicting || target == .conflicting { return .conflicting }
            guard let actual = observed.value, let expected = target.value else { return .unknown }
            return compare(actual, to: expected, op: op)
        }
    }

    private func compare(_ actual: ExpertValue, to expected: ExpertValue, op: Operation) -> ExpertRuleState {
        let matches: Bool
        switch op {
        case .eq, .equalsFact: matches = actual == expected
        case .ne: matches = actual != expected
        case .in:
            guard case let .array(values) = expected else { return .unknown }
            matches = values.contains(actual)
        case .between:
            guard case let .number(value) = actual, case let .array(values) = expected, values.count == 2,
                  case let .number(low) = values[0], case let .number(high) = values[1] else { return .unknown }
            matches = value >= low && value <= high
        case .gt, .gte, .lt, .lte:
            guard case let .number(a) = actual, case let .number(b) = expected else { return .unknown }
            switch op {
            case .gt: matches = a > b
            case .gte: matches = a >= b
            case .lt: matches = a < b
            case .lte: matches = a <= b
            default: return .unknown
            }
        }
        return matches ? .hit : .noHit
    }
}

struct ExpertCriticRule: Decodable, Sendable {
    let id: String
    let title: String
    let when: [ExpertPredicate]
    let unless: [ExpertPredicate]
    let severity: String
    let action: String
    let score_effect: Double
    let dimension: AcademyDimension?
    let sources: [AcademySource]?
    let explanation: String?

    private static let supportedActions: Set<String> = [
        "remove_optional_focal", "remove_optional_layer", "replace_outer_or_inner", "replace_shoe",
        "align_formality", "offer_verified_rain_layer", "add_functional_layer", "replace_one_pattern",
        "try_waist_definition", "remove_optional_accessory", "replace_unavailable", "replace_for_coverage",
        "align_style", "rebalance_volume", "compare_waist_position", "compare_hem_clearance",
        "compare_necklace_length", "compare_bag", "compare_footwear", "compare_texture",
        "repeat_print_color", "compare_single_accent", "preview_wear_instruction"
    ]

    var isValid: Bool {
        !id.isEmpty && !title.isEmpty && Self.supportedActions.contains(action) && ["critical", "high", "medium", "low", "info"].contains(severity)
            && score_effect == 0 && !when.isEmpty && (when + unless).allSatisfy(\.isValid)
    }

    func evaluate(_ facts: ExpertEvidence) -> ExpertRuleState {
        let required = when.map { $0.evaluate(facts) }
        let excluded = unless.map { $0.evaluate(facts) }
        if required.contains(.noHit) || excluded.contains(.hit) { return .noHit }
        if required.contains(.conflicting) || excluded.contains(.conflicting) { return .conflicting }
        if required.contains(.unknown) || excluded.contains(.unknown) { return .unknown }
        return .hit
    }
}

struct ExpertStylingAction: Decodable, Sendable {
    let id: String
    let roles: [FashionRole]
    let requires: [String: ExpertValue]
    let visual_effect: String
    let sources: [AcademySource]?
    let operation: AcademyWearOperation?

    var isValid: Bool {
        !id.isEmpty && !visual_effect.isEmpty && !roles.isEmpty && !roles.contains(.unknown)
            && Set(roles).count == roles.count && !requires.isEmpty
            && requires.allSatisfy { ExpertFactContract.accepts($0.value, for: $0.key) }
            && (operation.map { op in roles.allSatisfy(op.supports) && op.requirements.allSatisfy { requires[$0.key] == $0.value } } ?? true)
    }

    func allowed(for role: FashionRole, facts: ExpertEvidence) -> Bool {
        roles.contains(role) && !requires.isEmpty && requires.allSatisfy { facts[$0.key] == .known($0.value) }
    }
}

struct ExpertKnowledgePack: Sendable {
    let baselineRules: Data
    let recipes: Data
    let selectors: Data
    let palettes: Data
    let critic: [ExpertCriticRule]
    let actions: [ExpertStylingAction]
    let academy: FashionAcademy?

    private struct Rules: Decodable { let schema_version: Int; let rules: [ExpertCriticRule] }
    private struct Actions: Decodable { let schema_version: Int; let actions: [ExpertStylingAction] }
    static let bundled: Self? = {
        guard let directory = Bundle.main.resourceURL else { return nil }
        return (try? Self(resourceDirectory: directory)) ?? (try? Self(resourceDirectory: directory, includeAcademy: false))
    }()

    init(resourceDirectory: URL, includeAcademy: Bool = true) throws {
        func data(_ name: String) throws -> Data {
            try Data(contentsOf: resourceDirectory.appendingPathComponent("pfie2-" + name + ".json"))
        }
        let decoder = JSONDecoder()
        let rules = try decoder.decode(Rules.self, from: data("OUTFIT_CRITIC_KNOWLEDGE"))
        let styling = try decoder.decode(Actions.self, from: data("STYLING_ACTIONS"))
        let academyURL = resourceDirectory.appendingPathComponent("FashionAcademy.json")
        let extensionPack = includeAcademy && FileManager.default.fileExists(atPath: academyURL.path)
            ? try decoder.decode(FashionAcademy.self, from: Data(contentsOf: academyURL)).validated() : nil
        let allRules = rules.rules + (extensionPack?.critic ?? [])
        let allActions = styling.actions + (extensionPack?.actions ?? [])
        guard rules.schema_version == 1, styling.schema_version == 1,
              Set(allRules.map(\.id)).count == allRules.count, Set(allActions.map(\.id)).count == allActions.count,
              allRules.allSatisfy(\.isValid), allActions.allSatisfy(\.isValid)
        else { throw FashionKnowledgeEngine.Failure.invalidPack }
        baselineRules = try data("fashion_rules")
        recipes = try data("outfit_recipes")
        selectors = try data("concept_selectors")
        palettes = try data("color_palettes")
        critic = allRules
        actions = allActions
        academy = extensionPack
    }

}

struct ExpertDiagnostic: Equatable, Sendable {
    let id: String
    let state: ExpertRuleState
    let explanation: String
    let action: String

    var localizedExplanation: String {
        switch id {
        case "C01": "Mai multe piese marcate ca accent atrag atenția. Poți încerca să păstrezi un singur accent."
        case "C02": "Pentru condițiile alese, poți încerca ținuta fără un strat opțional."
        case "C03": "Două straturi au informații confirmate care indică un conflict de croi."
        case "C04": "Încălțămintea diferă ca formalitate de codul vestimentar strict ales."
        case "C05": "Piesele de bază au niveluri de formalitate diferite pentru direcția aleasă."
        case "C06": "Ținuta are nevoie de un strat cu protecție verificată pentru ploaie."
        case "C07": "Ai cerut o ținută mai răcoroasă. Încearcă un strat mai ușor."
        case "C08": "Ai cerut o ținută mai călduroasă. Încearcă un strat funcțional."
        case "C09": "Imprimeurile confirmate nu au o culoare comună în paletele salvate."
        case "C10": "Ținuta are mai multe culori de accent decât direcția discretă aleasă."
        case "C11": "Cele două volume pot ascunde talia pe care ai ales să o evidențiezi."
        case "C12": "Poți simplifica ținuta eliminând un accesoriu opțional."
        case "C13": "O piesă nu este disponibilă acum."
        case "C14": "Piesele de bază au acoperire mai mică decât ai ales."
        case "C15": "Ai ales mers lung, iar încălțămintea este marcată ca incomodă pentru el."
        case "C16": "Atributele confirmate ale pieselor de bază nu includ direcția stilistică aleasă."
        default: explanation
        }
    }
}

enum ExpertContextFact {
    static func context(_ context: RecommendationContext) -> [String: Any] {
        var result: [String: Any] = ["exposure": context.conditions.exposure.rawValue]
        if let occasion = context.occasion {
            result["occasion"] = occasion.rawValue
            // Map only directly equivalent product vocabularies, not ambiguous events.
            let recipeOccasions: [Occasion: String] = [.office: "office", .errands: "casual", .vacation: "travel"]
            if let recipeOccasion = recipeOccasions[occasion] {
                result["recipeOccasion"] = recipeOccasion
            }
        }
        if let season = context.season { result["season"] = season.rawValue }
        if let code = context.conditions.dressCode {
            result["dressCode"] = code.rawValue
            result["formalityLevel"] = (5 * code.formality).rounded()
        }
        if context.conditions.rain { result["rain"] = true }
        return result
    }
}

enum ExpertFeatureAdapter {
    static func confirmedSubtype(_ piece: FashionPiece) -> FashionSubtype? {
        guard let subtype = piece.garment.fashionAttributes?.subtype,
              FashionSubtype.options(for: piece.garment.category).contains(subtype),
              subtype.definition.role == piece.role
        else { return nil }
        return subtype
    }

    /// The baseline engine receives saved metadata only. Inferred labels, physical fit,
    /// worn area, pattern scale, verified set membership and comfort are not guessed.
    static func baselinePiece(_ piece: FashionPiece) -> [String: Any] {
        let detail = piece.garment.fashionAttributes
        var result: [String: Any] = ["id": piece.id.uuidString, "role": piece.role.rawValue]
        if let subtype = confirmedSubtype(piece) { result["subtype"] = subtype.rawValue }
        if piece.garment.color != .other { result["primaryColor"] = piece.garment.color.rawValue }
        if let colors = detail?.secondaryColors, !colors.contains(.other) {
            result["secondaryColors"] = colors.map(\.rawValue).sorted()
        }
        if let pattern = detail?.pattern { result["pattern"] = pattern.rawValue }
        if let texture = detail?.texture { result["texture"] = texture.rawValue }
        if let size = detail?.silhouette { result["silhouette"] = size.rawValue }
        if let length = detail?.length { result["length"] = length.rawValue }
        if let material = FashionMaterial.confirmed(by: detail?.material) { result["material"] = String(describing: material) }
        if let warmth = detail?.warmth, (0...3).contains(warmth) { result["warmth"] = warmth }
        if let rain = detail?.rainSuitable { result["rainSuitable"] = rain }
        if let formality = detail?.formality { result["formality"] = (5 * formality.value).rounded() }

        // Separate canonical identity and strictly verified enrichment from old
        // recipe subtype keys. No need to conflate construction with fit/fiber.
        let garment = piece.garment
        if let id = PFIETaxonomyBridge.verifiedFamilyID(garment) { result["canonicalFamily"] = id }
        if garment.ontology?.typeID != nil,
           let ontology = garment.resolvedOntology, let source = ontology.typeSource,
           source == .userConfirmed || source == .measured, let id = ontology.typeID {
            result["canonicalType"] = id
        }
        func verifiedChoice(_ key: String, matching valid: Set<String>) -> String? {
            guard case let .choice(value)? = PFIETaxonomyBridge.fact(key, on: garment)?.value,
                  valid.contains(value) else { return nil }
            return value
        }
        func reconcile(_ key: String, _ new: String?) {
            guard let new else { return }
            if let old = result[key] as? String, old != new {
                result.removeValue(forKey: key)
            } else {
                result[key] = new
            }
        }
        reconcile("pattern", verifiedChoice("pattern", matching: Set(FashionPattern.allCases.map(\.rawValue))))
        reconcile("silhouette", verifiedChoice("silhouette", matching: Set(FashionSilhouette.allCases.map(\.rawValue))))
        reconcile("length", verifiedChoice("length", matching: Set(FashionLength.allCases.map(\.rawValue))))
        if case let .level(level)? = PFIETaxonomyBridge.fact("warmth", on: garment)?.value,
           (0...3).contains(level) {
            if let old = result["warmth"] as? Int, old != level { result.removeValue(forKey: "warmth") }
            else { result["warmth"] = level }
        }
        return result
    }

    /// Exact vocabulary overlap checked against the bundled v2 selectors.
    /// No visual guess, family-only guess, name substring or contextual role
    /// override is allowed to supply a research recipe concept.
    private static let directlySharedRecipeConcepts: Set<String> = [
        "peasant_blouse", "sweatshirt", "suit_jacket", "denim_jacket", "biker_jacket",
        "cargo_trousers", "joggers", "track_pants", "pencil_skirt", "a_line_skirt",
        "shirt_dress", "wrap_dress", "slip_dress", "sheath_dress", "cocktail_dress", "evening_gown",
        "running_shoes", "training_shoes", "derby_shoes", "pumps", "espadrilles", "chelsea_boots",
        "clutch", "backpack", "cap", "beanie", "gloves", "tie", "bow_tie"
    ]

    static func recipePiece(_ piece: FashionPiece) -> [String: Any] {
        var row = baselinePiece(piece)
        let garment = piece.garment
        guard garment.ontology?.typeID != nil, let ontology = garment.resolvedOntology,
              ontology.typeSource?.isVerified == true, let id = ontology.typeID,
              let type = CanonicalGarmentTaxonomy.shared?.type(id: id), !type.restricted,
              !PFIETaxonomyBridge.excludedFromOrdinaryOutfits(garment) else { return row }
        if let legacy = confirmedSubtype(piece), let mapped = type.legacySubtype, legacy != mapped {
            row.removeValue(forKey: "subtype")
            row.removeValue(forKey: "canonicalType")
            return row
        }
        if garment.fashionAttributes?.subtype == nil, let mapped = type.legacySubtype,
           mapped.definition.role == piece.role, FashionSubtype.options(for: garment.category).contains(mapped) {
            row["subtype"] = mapped.rawValue
        }
        if directlySharedRecipeConcepts.contains(id) { row["verifiedConcepts"] = [id] }
        return row
    }

    static func evidence(_ pieces: [FashionPiece], request: RecommendationRequest,
                         mode: PFIEExpertMode = .criticRefinerShadow,
                         wearStyles: [UUID: OutfitWearStyle] = [:]) -> ExpertEvidence {
        var f = ExpertEvidence()
        let context = request.context
        f.record("all_garments_available", .boolean(pieces.allSatisfy(\.garment.isAvailable)))
        f.record("exposure", .text(context.conditions.exposure.rawValue))
        // Mixed exposure alone says nothing about duration/severity. Not false.
        if context.conditions.exposure != .mixed {
            f.record("outdoor_exposure", .boolean(context.conditions.exposure == .outdoor))
        }
        if let code = context.conditions.dressCode {
            f.record("dress_code", .text(code.rawValue))
            if context.conditions.strictDressCode, let shoe = pieces.first(where: { $0.role == .footwear }),
               let formality = shoe.garment.fashionAttributes?.formality {
                f.record("shoe_allowed_by_explicit_code", .boolean(abs(code.formality - formality.value) <= 0.30))
            }
        }
        if context.conditions.rain { f.record("rain", .boolean(true)) }
        if let layer = context.conditions.wantsAdditionalLayer {
            f.record("user_requests_layer", .boolean(layer))
        }
        if let activity = context.conditions.activity {
            f.record("long_walk", .boolean(activity == .longWalk))
        }
        if let shoe = pieces.first(where: { $0.role == .footwear }),
           let comfortable = shoe.garment.fashionAttributes?.walkingComfort {
            f.record("shoe_comfort_confirmed", .boolean(comfortable))
        }
        let focal = pieces.compactMap { $0.garment.fashionAttributes?.statementPiece }
        if !pieces.isEmpty, focal.count == pieces.count {
            let count = focal.filter { $0 }.count
            f.record("focal_piece_count", .number(Double(count)))
            f.record("focal_piece_count_zero_verified", .boolean(count == 0))
        }
        if context.conditions.asksForMoreCoverage == true {
            let base = pieces.filter { $0.role == .top || $0.role == .onePiece || $0.role == .bottom }
            let levels = base.compactMap { piece -> Int? in
                guard case let .level(level)? = PFIETaxonomyBridge.fact("coverage", on: piece.garment)?.value else { return nil }
                return level
            }
            if !base.isEmpty, levels.count == base.count {
                f.record("coverage_requirement_met", .boolean(levels.allSatisfy { $0 >= 2 }))
            }
        }
        let currentIDs = Set(pieces.map(\.id))
        if let original = request.previous, original.pieces == currentIDs {
            var warm: [Bool] = []
            if request.refinement == .cooler { warm.append(true) }
            if request.refinement == .warmer { warm.append(false) }
            if request.currentOutfitFeedback == .tooWarm { warm.append(true) }
            if request.currentOutfitFeedback == .tooCold { warm.append(false) }
            for tooWarm in warm {
                f.record("wearer_reports_too_warm", .boolean(tooWarm))
                f.record("wearer_reports_too_cold", .boolean(!tooWarm))
                f.record("thermal_need_extra_layer", .boolean(!tooWarm))
            }
        }
        if let style = context.conditions.styleDirection {
            f.record("style_intent_known", .boolean(true))
            if context.conditions.stylingGoal != .definedWaist { f.record("intent", .text(style.rawValue)) }
            let core = pieces.filter(\.role.isCore)
            let saved = core.map { $0.garment.fashionAttributes?.styles }
            if !saved.isEmpty, saved.allSatisfy({ $0?.isEmpty == false }) {
                f.record("style_intent_supported", .boolean(saved.contains { $0?.contains(style) == true }))
            }
        }
        if let volume = context.conditions.wantsOversizedVolume {
            f.record("oversized_intent", .boolean(volume))
        }
        switch context.conditions.stylingGoal {
        case .expressive:
            f.record("intentional_complexity", .boolean(true))
            f.record("contrast_intent", .boolean(true))
        case .simple:
            f.record("intentional_complexity", .boolean(false))
            f.record("contrast_intent", .boolean(false))
        case .definedWaist: f.record("intent", .text("defined_waist"))
        case nil: break
        }
        let optional = pieces.filter { !request.requiredIDs.contains($0.id) }
        f.record("optional_layer_count", .number(Double(optional.filter { $0.role == .midLayer || $0.role == .outerwear }.count)))
        let accessories = optional.filter { $0.role == .accessory }
        f.record("optional_accessory_count", .number(Double(accessories.count)))
        if accessories.contains(where: { $0.garment.fashionAttributes?.accessoryEssential == false }) {
            f.record("accessory_purpose_verified", .boolean(false))
        } else if !accessories.isEmpty && accessories.allSatisfy({ $0.garment.fashionAttributes?.accessoryEssential == true }) {
            f.record("accessory_purpose_verified", .boolean(true))
        }
        let outer = pieces.first { $0.role == .outerwear }
        if outer == nil { f.record("rain_protection_verified", .boolean(false)) }
        if let known = outer?.garment.fashionAttributes?.rainSuitable { f.record("rain_protection_verified", .boolean(known)) }
        // Only the endpoints are definitive. A windbreaker or model guess is
        // not verified rain protection.
        if let outer, case let .level(level)? = PFIETaxonomyBridge.fact("rain_protection", on: outer.garment)?.value {
            if level == 0 { f.record("rain_protection_verified", .boolean(false)) }
            if level == 3 { f.record("rain_protection_verified", .boolean(true)) }
        }
        if mode != .verifiedOntologyShadow, pieces.contains(where: { $0.garment.ontology != nil }),
           PFIETaxonomyLayerPlanner.plan(pieces.map(PFIETaxonomyBridge.layerInput))?.evidence == .verifiedConflict {
            f.record("layer_fit_conflict_verified", .boolean(true))
        }

        for role in [FashionRole.top, .bottom] {
            guard let piece = pieces.first(where: { $0.role == role }) else { continue }
            let key = role.rawValue + "_volume"
            let detail = piece.garment.fashionAttributes
            let fitted = FashionSilhouette.confirmed(by: detail?.fit)
            if let explicit = detail?.silhouette, let fitted, explicit != fitted {
                f.conflict(key)
            } else if let size = detail?.silhouette ?? fitted {
                switch size {
                case .fitted: f.record(key, .text("low"))
                case .straight: f.record(key, .text("medium"))
                case .voluminous: f.record(key, .text("high"))
                case .relaxed: break // Wearing ease alone is not high visual volume.
                }
            }
        }
        if mode == .verifiedOntologyShadow {
            for piece in pieces where piece.role == .top || piece.role == .bottom {
                guard case let .choice(shape)? = PFIETaxonomyBridge.fact("silhouette", on: piece.garment)?.value else { continue }
                let volume = ["fitted": "low", "straight": "medium", "voluminous": "high"][shape]
                // Garment-level visual volume only. Do not equate relaxed
                // fit with volume or visual silhouette with the user's intent.
                if let volume { f.record(piece.role.rawValue + "_volume", .text(volume)) }
            }
        }
        let core = pieces.filter(\.role.isCore)
        let forms = core.compactMap { $0.garment.fashionAttributes?.formality }.map { (5 * $0.value).rounded() }
        if forms.count == core.count, let hi = forms.max(), let lo = forms.min() {
            f.record("formality_gap", .number(hi - lo))
        }
        let visible = pieces.filter { $0.role != .footwear }
        let patterns = visible.compactMap { baselinePiece($0)["pattern"] as? String }
        if !visible.isEmpty, patterns.count == visible.count {
            let printed = zip(visible, patterns).filter { $0.1 != FashionPattern.solid.rawValue }.map(\.0)
            f.record("dominant_pattern_count", .number(Double(printed.count)))
            let palettes = printed.compactMap { piece -> Set<GarmentColor>? in
                guard piece.garment.color != .other, let secondary = piece.garment.fashionAttributes?.secondaryColors,
                      !secondary.contains(.other) else { return nil }
                return secondary.union([piece.garment.color])
            }
            if palettes.count >= 2, palettes.count == printed.count {
                f.record("shared_pattern_anchor", .boolean(!palettes.dropFirst().reduce(palettes[0]) { $0.intersection($1) }.isEmpty))
            }
        }
        if pieces.allSatisfy({ $0.garment.color != .other }) {
            let chromatic = pieces.filter { !$0.garment.color.isNeutral }
            f.record("focal_color_count", .number(Double(Set(chromatic.map { $0.garment.color }).count)))
        }
        if mode == .verifiedOntologyShadow { academyEvidence(pieces, request: request, wearStyles: wearStyles, base: &f) }
        return f
    }

    private static func academyEvidence(_ pieces: [FashionPiece], request: RecommendationRequest,
                                        wearStyles: [UUID: OutfitWearStyle], base: inout ExpertEvidence) {
        let context = request.context
        if let occasion = context.occasion { base.record("occasion", .text(occasion.rawValue)) }
        if let season = context.season { base.record("season", .text(season.rawValue)) }
        let core = pieces.filter(\.role.isCore)
        let separates = core.filter { $0.role != .footwear }
        let rows = separates.map(baselinePiece)
        if rows.count == 2, rows.allSatisfy({ $0["primaryColor"] != nil && $0["pattern"] != nil }),
           let printed = rows.first(where: { $0["pattern"] as? String != "solid" }),
           let solid = rows.first(where: { $0["pattern"] as? String == "solid" }),
           let shade = solid["primaryColor"] as? String,
           let primary = printed["primaryColor"] as? String,
           let secondary = printed["secondaryColors"] as? [String] {
            base.record("academy_print_anchor_missing", .boolean(!(secondary + [primary]).contains(shade)))
        }
        let textures = separates.compactMap(\.texture)
        if textures.count == 2 {
            base.record("academy_single_surface", .boolean(Set(textures.map(\.rawValue)).count == 1))
        }
        if pieces.contains(where: { $0.garment.ontology != nil }),
           PFIETaxonomyLayerPlanner.plan(pieces.map(PFIETaxonomyBridge.layerInput))?.evidence == .verifiedConflict {
            base.record("academy_layer_fit_conflict", .boolean(true))
        }
        let styling = pieces.compactMap { wearStyles[$0.id] }
        if styling.contains(where: { !$0.isEmpty }) {
            base.record("academy_has_explicit_action", .boolean(true))
        }
        let top = separates.first { $0.role == .top }
        if styling.contains(where: { $0.belted == true })
            || top.flatMap({ wearStyles[$0.id]?.tuck }).map({ $0 != .untucked }) == true {
            base.record("academy_waist_unmarked", .boolean(false))
        } else if let top, top.length == .longline, wearStyles[top.id]?.tuck == .untucked,
                  separates.contains(where: { $0.role == .bottom }), !pieces.contains(where: { FashionTemplate.accessorySlot($0) == "belt" }) {
            base.record("academy_waist_unmarked", .boolean(true))
        }
        if context.occasion == .event,
           let dress = separates.first(where: { $0.role == .onePiece }),
           let bag = pieces.first(where: { FashionTemplate.accessorySlot($0) == "bag" }),
           let bagFocal = bag.garment.fashionAttributes?.statementPiece,
           let dressFocal = dress.garment.fashionAttributes?.statementPiece {
            base.record("academy_visual_weight_mismatch", .boolean(bagFocal && dressFocal))
        }
        // The waist split, hem-to-shoe clearance and jewelry overlap require
        // worn geometry. Garment categories and measurements alone do not provide it.
    }

    static func actionEvidence(_ piece: FashionPiece, request: RecommendationRequest, outfitFacts: ExpertEvidence) -> ExpertEvidence {
        var result = outfitFacts
        if piece.role == .accessory {
            let locked = request.requiredIDs.contains(piece.id)
            result.record("accessory_locked", .boolean(locked))
            result.record("accessory_optional", .boolean(!locked))
        }
        return result
    }

    /// Trace-only observations from the applicable, verified ontology. These
    /// keys are intentionally not action-feasibility or wearer-fit predicates.
    static func constructionEvidence(_ piece: FashionPiece) -> ExpertEvidence {
        var facts = ExpertEvidence()
        let garment = piece.garment
        let observations = [
            "opening": "construction_opening", "closure": "construction_fastener",
            "sleeve_length": "construction_sleeve_length", "hem_shape": "construction_hem_shape",
            "rigidity": "construction_rigidity", "silhouette": "construction_silhouette",
            "coverage": "garment_coverage_level", "layering_capacity": "garment_layer_capacity"
        ]
        for (source, target) in observations {
            switch PFIETaxonomyBridge.fact(source, on: garment)?.value {
            case .choice(let value): facts.record(target, .text(value))
            case .level(let value): facts.record(target, .number(Double(value)))
            default: break
            }
        }
        return facts
    }

    /// The caller passes only PFIE-qualified wardrobe items. Absence of
    /// positively identified types is unknown, not "does not own".
    static func verifiedAccessoryInventory(_ available: [FashionPiece]) -> ExpertEvidence {
        var facts = ExpertEvidence()
        for piece in available where piece.role == .accessory {
            guard piece.garment.ontology?.typeID != nil, let ontology = piece.garment.resolvedOntology,
                  ontology.typeSource?.isVerified == true else { continue }
            if ontology.typeID == "belt" { facts.record("belt_available", .boolean(true)) }
            if ontology.typeID == "scarf" { facts.record("scarf_available", .boolean(true)) }
        }
        return facts
    }

    static func deltaE76(_ first: [Double], _ second: [Double]) -> Double? {
        guard first.count == 3, second.count == 3, (first + second).allSatisfy(\.isFinite) else { return nil }
        let d = sqrt(zip(first, second).reduce(0) { $0 + pow($1.0 - $1.1, 2) })
        return d.isFinite ? d : nil
    }
}

/// Measured garment dominant-color samples, never a guess at each item's worn
/// area. The reported distances are descriptive, not aesthetic scores.
struct ExpertPaletteObservation: Equatable, Sendable {
    let comparedPairs: Int
    let meanDeltaE76: Double
    let lightnessRange: Double
}

enum ExpertColorEvidence {
    static func describe(_ pieces: [FashionPiece], profiles: [UUID: FashionImageProfile]) -> ExpertPaletteObservation? {
        let samples = pieces.compactMap { item -> [Double]? in
            let garment = item.garment
            guard let profile = profiles[item.id], profile.photoID == garment.photoID,
                  profile.status == .ready, profile.schemaVersion == FashionImageProfile.version,
                  garment.color != .other,
                  let colorEvidence = garment.attributeProvenance?[.color],
                  colorEvidence.source == .userConfirmed,
                  colorEvidence.original?.source == .colorAnalysis,
                  colorEvidence.original?.value == garment.color.rawValue,
                  colorEvidence.original?.photoRevision == (garment.cutoutRevision ?? garment.photoID),
                  FashionColor.labelCoverage(profile.palette).first?.color == garment.color,
                  let swatch = profile.palette.filter({ $0.color == garment.color && $0.fraction.isFinite && $0.fraction > 0 }).max(by: {
                      $0.fraction == $1.fraction ? $0.rgb > $1.rgb : $0.fraction < $1.fraction
                  })
            else { return nil }
            return labD65(swatch.rgb)
        }
        guard samples.count >= 2 else { return nil }
        var distances: [Double] = []
        for i in samples.indices {
            for j in samples.indices where j > i {
                if let d = ExpertFeatureAdapter.deltaE76(samples[i], samples[j]) { distances.append(d) }
            }
        }
        let lightness = samples.map { $0[0] }
        guard !distances.isEmpty, let low = lightness.min(), let high = lightness.max() else { return nil }
        return .init(comparedPairs: distances.count,
                     meanDeltaE76: distances.reduce(0, +) / Double(distances.count), lightnessRange: high - low)
    }

    static func labD65(_ rgb: UInt32) -> [Double] {
        func linear(_ value: UInt32) -> Double {
            let channel = Double(value & 255) / 255
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgb >> 16), g = linear(rgb >> 8), b = linear(rgb)
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
        let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883
        let delta = 6.0 / 29
        func f(_ t: Double) -> Double {
            t > delta * delta * delta ? cbrt(t) : t / (3 * delta * delta) + 4.0 / 29
        }
        return [116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z))]
    }
}

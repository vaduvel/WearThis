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

struct ExpertPredicate: Decodable, Sendable {
    enum Operation: String, Decodable, Sendable { case eq, `in`, gte }
    let feature: String
    let op: Operation
    let value: ExpertValue

    func evaluate(_ evidence: ExpertEvidence) -> ExpertRuleState {
        switch evidence[feature] {
        case .unknown: return .unknown
        case .conflicting: return .conflicting
        case .known(let actual):
            switch op {
            case .eq: return actual == value ? .hit : .noHit
            case .in:
                guard case let .array(values) = value else { return .unknown }
                return values.contains(actual) ? .hit : .noHit
            case .gte:
                guard case let .number(a) = actual, case let .number(b) = value, a.isFinite, b.isFinite else { return .unknown }
                return a >= b ? .hit : .noHit
            }
        }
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

    private struct Rules: Decodable { let schema_version: Int; let rules: [ExpertCriticRule] }
    private struct Actions: Decodable { let schema_version: Int; let actions: [ExpertStylingAction] }
    static let bundled: Self? = try? load { name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            throw FashionKnowledgeEngine.Failure.invalidPack
        }
        return try Data(contentsOf: url)
    }

    /// Private replay input; production uses the same loader and bundled assets.
    init(resourceDirectory: URL) throws {
        self = try Self.load { try Data(contentsOf: resourceDirectory.appendingPathComponent($0 + ".json")) }
    }

    private init(baselineRules: Data, recipes: Data, selectors: Data, palettes: Data,
                 critic: [ExpertCriticRule], actions: [ExpertStylingAction]) {
        self.baselineRules = baselineRules
        self.recipes = recipes
        self.selectors = selectors
        self.palettes = palettes
        self.critic = critic
        self.actions = actions
    }

    private static func load(_ read: (String) throws -> Data) throws -> Self {
        func data(_ key: String) throws -> Data { try read("pfie2-" + key) }

        let critic = try JSONDecoder().decode(Rules.self, from: data("OUTFIT_CRITIC_KNOWLEDGE"))
        let actions = try JSONDecoder().decode(Actions.self, from: data("STYLING_ACTIONS"))
        guard critic.schema_version == 1, actions.schema_version == 1, critic.rules.count == 16,
              actions.actions.count == 16, Set(critic.rules.map(\.id)).count == 16,
              Set(actions.actions.map(\.id)).count == 16,
              critic.rules.allSatisfy({ $0.score_effect == 0 && !$0.when.isEmpty })
        else { throw FashionKnowledgeEngine.Failure.invalidPack }
        return try Self(baselineRules: data("fashion_rules"), recipes: data("outfit_recipes"),
                        selectors: data("concept_selectors"), palettes: data("color_palettes"),
                        critic: critic.rules, actions: actions.actions)
    }
}

struct ExpertDiagnostic: Equatable, Sendable {
    let id: String
    let state: ExpertRuleState
    let explanation: String
    let action: String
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
        if let legacy = confirmedSubtype(piece), let mapped = type.legacySubtype, legacy != mapped { return row }
        if garment.fashionAttributes?.subtype == nil, let mapped = type.legacySubtype,
           mapped.definition.role == piece.role, FashionSubtype.options(for: garment.category).contains(mapped) {
            row["subtype"] = mapped.rawValue
        }
        if directlySharedRecipeConcepts.contains(id) { row["verifiedConcepts"] = [id] }
        return row
    }

    static func evidence(_ pieces: [FashionPiece], request: RecommendationRequest,
                         mode: PFIEExpertMode = .criticRefinerShadow) -> ExpertEvidence {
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
        let optional = pieces.filter { !request.requiredIDs.contains($0.id) }
        f.record("optional_layer_count", .number(Double(optional.filter { $0.role == .midLayer || $0.role == .outerwear }.count)))
        f.record("optional_accessory_count", .number(Double(optional.filter { $0.role == .accessory }.count)))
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
        return f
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

import Foundation

enum AcademyDimension: String, Codable, CaseIterable, Sendable {
    case volumeBalance = "volume_balance", ruleOfThirds = "rule_of_thirds"
    case waistDefinition = "waist_definition", hemlineBalance = "hemline_balance"
    case necklineHarmony = "neckline_harmony", visualWeight = "visual_weight"
    case footwearBalance = "footwear_balance", layeringOrder = "layering_order"
    case textureContrast = "texture_contrast", colorPlacement = "color_placement"
    case focalPoint = "focal_point", stylingActions = "styling_actions"
}

/// Reviewed guidance with traceable sources. Confidence describes the source,
/// not a measured benefit or a universal preference.
struct AcademySource: Decodable, Equatable, Sendable {
    let lessonID: String
    let imageID: String
    let sha256: String
    let presentation: String
    let confidence: String

    var isValid: Bool {
        !lessonID.isEmpty && !imageID.isEmpty && !presentation.isEmpty
            && ["high", "medium", "low"].contains(confidence)
            && sha256.utf8.count == 64 && sha256.utf8.allSatisfy {
                (48...57).contains($0) || (97...102).contains($0)
            }
    }
}

struct AcademySelector: Decodable, Sendable {
    let role: FashionRole
    let subtypes: Set<FashionSubtype>?
    let colors: Set<GarmentColor>?
    let canonicalTypes: Set<String>?
    let verifiedChoices: [String: Set<String>]?
    let colorShades: Set<String>?
    let colorFamilies: Set<String>?
    let positivePlatform: Bool?

    var isValid: Bool {
        role != .unknown && (subtypes.map { !$0.isEmpty && $0.allSatisfy { $0.definition.role == role } } ?? true)
            && (colors.map { !$0.isEmpty && !$0.contains(.other) } ?? true)
            && (canonicalTypes.map { types in
                !types.isEmpty && types.allSatisfy { id in
                    guard let type = CanonicalGarmentTaxonomy.shared?.type(id: id), !type.restricted else { return false }
                    return PFIETaxonomyBridge.supportedRoles(forCanonicalType: id).contains(role)
                }
            } ?? true)
            && (verifiedChoices.map { facts in
                !facts.isEmpty && facts.allSatisfy { key, values in
                    guard let def = CanonicalGarmentTaxonomy.shared?.attributeDefinitions.first(where: { $0.id == key }),
                          def.kind == .choice else { return false }
                    return !values.isEmpty && values.isSubset(of: Set(def.values))
                }
            } ?? true)
            && (colorShades.map { shades in
                let known = Set(CanonicalGarmentTaxonomy.shared?.colorFamilies.flatMap { $0.shades.map(\.id) } ?? [])
                return !shades.isEmpty && shades.isSubset(of: known)
            } ?? true)
            && (colorFamilies.map { families in
                let known = Set(CanonicalGarmentTaxonomy.shared?.colorFamilies.map(\.id) ?? [])
                return !families.isEmpty && families.isSubset(of: known)
            } ?? true)
            && (positivePlatform == nil || (positivePlatform == true && role == .footwear))
    }

    func matches(_ item: FashionPiece, mapped: [String: Any], allowNeutralVariation: Bool = false) -> Bool {
        guard item.role == role else { return false }
        if let subtypes {
            guard let raw = mapped["subtype"] as? String, let subtype = FashionSubtype(rawValue: raw),
                  subtypes.contains(subtype) else { return false }
        }
        if let canonicalTypes {
            guard let type = mapped["canonicalType"] as? String, canonicalTypes.contains(type) else { return false }
        }
        if let verifiedChoices {
            guard verifiedChoices.allSatisfy({ key, values in
                guard case let .choice(value)? = PFIETaxonomyBridge.fact(key, on: item.garment)?.value else { return false }
                return values.contains(value)
            }) else { return false }
        }
        if let colorShades {
            guard let primary = item.garment.resolvedOntology?.colors?.primary,
                  primary.source.isVerified, let shade = primary.shadeID, colorShades.contains(shade)
            else { return false }
        }
        if let colorFamilies {
            guard let primary = item.garment.resolvedOntology?.colors?.primary,
                  primary.source.isVerified, colorFamilies.contains(primary.familyID) else { return false }
        }
        if positivePlatform == true {
            guard case let .millimeters(height)? = PFIETaxonomyBridge.fact("platform_height_mm", on: item.garment)?.value,
                  height > 0 else { return false }
        }
        guard let colors, !colors.contains(item.garment.color) else { return true }
        // Keep the intended type or construction and preserve light/dark contrast.
        // Exact shade/family and construction predicates above still apply.
        guard allowNeutralVariation, subtypes != nil || canonicalTypes != nil || role == .footwear,
              colors.allSatisfy(\.isNeutral), item.garment.color.isNeutral,
              let actual = item.palette.first?.lab.lightness else { return false }
        return colors.contains { color in
            FashionColor.labeled(color).first.map { abs($0.lab.lightness - actual) < 0.20 } ?? false
        }
    }
}

struct AcademyRecipe: Decodable, Sendable {
    let id: String
    let title: String
    let required: [String]
    let optional: [String]
    let occasions: Set<Occasion>?
    let seasons: Set<WearSeason>?
    let dressCodes: Set<FashionDressCode>?
    let style: FashionStyle?
    let sources: [AcademySource]

    func permits(_ context: RecommendationContext) -> Bool {
        func matches<T>(_ allowed: Set<T>?, _ value: T?) -> Bool {
            allowed.map { choices in value.map(choices.contains) ?? false } ?? true
        }
        let styleAllowed = context.conditions.styleDirection.map { style == nil || style == $0 } ?? true
        return matches(occasions, context.occasion) && matches(seasons, context.season)
            && matches(dressCodes, context.conditions.dressCode) && styleAllowed
    }
}

struct AcademyCorrection: Decodable, Sendable {
    enum Operation: String, Decodable, Sendable { case replace, addLayer, addAccessory, remove }
    let id: String
    let operation: Operation
    let anchors: [String]
    let from: String?
    let to: String?
    let occasions: Set<Occasion>?
    let dimensions: [AcademyDimension]
    let sources: [AcademySource]
}

struct FashionAcademy: Decodable, Sendable {
    let version: Int
    let selectors: [String: AcademySelector]
    let recipes: [AcademyRecipe]
    let critic: [ExpertCriticRule]
    let actions: [ExpertStylingAction]
    let corrections: [AcademyCorrection]

    func validated() throws -> Self {
        func unique(_ ids: [String]) -> Bool {
            ids.allSatisfy { $0.hasPrefix("academy-") && $0.count > 8 } && Set(ids).count == ids.count
        }
        func traceable(_ sources: [AcademySource]) -> Bool {
            !sources.isEmpty && sources.allSatisfy(\.isValid) && Set(sources.map(\.lessonID)).count == sources.count
        }
        func coreComplete(_ roles: [FashionRole]) -> Bool {
            let core = roles.filter(\.isCore)
            return core.count == Set(core).count
                && (Set(core) == [.onePiece, .footwear] || Set(core) == [.top, .bottom, .footwear])
        }
        guard version == 1, selectors.values.allSatisfy(\.isValid),
              unique(recipes.map(\.id) + critic.map(\.id) + actions.map(\.id) + corrections.map(\.id)),
              recipes.allSatisfy({ row in
                  let keys = row.required + row.optional
                  let roles = row.required.compactMap { selectors[$0]?.role }
                  return !row.title.isEmpty && traceable(row.sources)
                      && keys.allSatisfy { selectors[$0] != nil } && Set(keys).count == keys.count
                      && roles.count == Set(roles).count && coreComplete(roles)
                      && row.optional.allSatisfy { selectors[$0]?.role.isCore == false }
                      && row.occasions?.isEmpty != true && row.seasons?.isEmpty != true && row.dressCodes?.isEmpty != true
              }),
              critic.allSatisfy({ $0.isValid && $0.dimension != nil && traceable($0.sources ?? []) }),
              actions.allSatisfy({ $0.isValid && $0.operation != nil && traceable($0.sources ?? []) }),
              corrections.allSatisfy({ row in
                  let from = row.from.flatMap { selectors[$0]?.role }
                  let to = row.to.flatMap { selectors[$0]?.role }
                  guard traceable(row.sources), !row.dimensions.isEmpty, !row.anchors.isEmpty,
                        row.anchors.allSatisfy({ selectors[$0] != nil }), row.occasions?.isEmpty != true else { return false }
                  switch row.operation {
                  case .replace: return from != nil && from == to && row.from != row.to
                  case .addLayer: return row.from == nil && (to == .midLayer || to == .outerwear)
                  case .addAccessory: return row.from == nil && to == .accessory
                  case .remove: return (from?.isCore == false) && row.to == nil
                  }
              }) else { throw FashionKnowledgeEngine.Failure.invalidPack }
        return self
    }

    func seeds(available: [FashionPiece], mapped: [[String: Any]], context: RecommendationContext,
               intent: StylingIntent?, adaptNeutralPalette: Bool = false) -> [(String, [FashionKnowledgeEngine.RecipeSlot])] {
        let eligible = Dictionary(uniqueKeysWithValues: selectors.map { key, selector in
            (key, zip(available, mapped).compactMap { item, facts in
                selector.matches(item, mapped: facts) ? item.id.uuidString : nil
            })
        })
        let ordered = recipes.filter { $0.permits(context) }.sorted { a, b in
            let first = intent?.matchesRecipeStyle(a.style?.rawValue) == true
            let second = intent?.matchesRecipeStyle(b.style?.rawValue) == true
            return first == second ? a.id < b.id : first
        }
        return ordered.compactMap { row in
            let missing = row.required.filter { eligible[$0]?.isEmpty != false }
            var adapted = [String]()
            if !missing.isEmpty {
                // A single neutral substitution yields a new candidate for evaluation.
                guard adaptNeutralPalette, missing.count == 1, let selector = selectors[missing[0]] else { return nil }
                adapted = zip(available, mapped).compactMap { item, facts in
                    selector.matches(item, mapped: facts, allowNeutralVariation: true) ? item.id.uuidString : nil
                }
                guard !adapted.isEmpty else { return nil }
            }
            let slots = (row.required + row.optional).compactMap { key -> FashionKnowledgeEngine.RecipeSlot? in
                guard let selector = selectors[key], let exact = eligible[key] else { return nil }
                let ids = key == missing.first ? adapted : exact
                return .init(role: selector.role.rawValue, candidateIDs: ids, required: row.required.contains(key))
            }
            return (row.id, slots)
        }
    }
}

enum AcademyWearOperation: String, Decodable, CaseIterable, Sendable {
    case fullTuck, halfTuck, untucked, rollSleeves, cuffTrousers, openJacket, closeJacket, belt
    case pushSleeves, drape, showInnerEdge, arrangeScarf

    var fact: String { "academy_wear_" + rawValue }

    var requirements: [String: ExpertValue] { [fact: .boolean(true)] }

    func supports(_ role: FashionRole) -> Bool {
        switch self {
        case .fullTuck, .halfTuck, .untucked: role == .top
        case .rollSleeves, .pushSleeves, .showInnerEdge: [.top, .midLayer].contains(role)
        case .drape: [.midLayer, .outerwear].contains(role)
        case .arrangeScarf: role == .accessory
        case .cuffTrousers: role == .bottom
        case .openJacket, .closeJacket: [.midLayer, .outerwear].contains(role)
        case .belt: [.onePiece, .bottom, .midLayer, .outerwear].contains(role)
        }
    }

    private func demonstrated(_ style: OutfitWearStyle) -> Bool {
        switch self {
        case .fullTuck: style.tuck == .tucked
        case .halfTuck: style.tuck == .halfTucked
        case .untucked: style.tuck == .untucked
        case .rollSleeves: style.sleevesRolled == true
        case .pushSleeves: style.sleevesPushed == true
        case .drape: style.draped == true
        case .showInnerEdge: style.innerEdgeVisible == true
        case .arrangeScarf: style.scarfLooselyWrapped == true
        case .cuffTrousers: style.trouserCuffs == true
        case .openJacket: style.closure == .open
        case .closeJacket: style.closure == .closed
        case .belt: style.belted == true
        }
    }

    func proposal(item: FashionPiece, in outfit: Outfit, pieces: [FashionPiece], wear: [WearRecord],
                  request: RecommendationRequest) -> OutfitWearStyle? {
        guard supports(item.role), !request.requiredIDs.contains(item.id) else { return nil }
        var style = outfit.activeWearStyles[item.id] ?? .init()
        let context = request.context
        // Previously worn in the actual context with the same core/anchor pieces.
        // A missing entry cannot establish that the wearing instruction is feasible.
        let anchors = Set(pieces.filter { piece in
            piece.role.isCore || piece.id == item.id
                || (self == .belt && FashionTemplate.accessorySlot(piece) == "belt")
                || (self == .showInnerEdge && [.midLayer, .outerwear].contains(piece.role))
        }.map(\.id))
        let seenWorn = wear.contains { record in
            record.outfit.occasion == outfit.occasion && anchors.isSubset(of: record.outfit.pieces)
                && record.outfit.activeWearStyles[item.id].map(demonstrated) == true
        }
        let warmIndoor = context.conditions.exposure == .indoor && !context.conditions.rain
            && (context.effectiveTemperature ?? 0) >= 18
        switch self {
        case .fullTuck, .halfTuck, .untucked:
            guard style.tuck == nil, seenWorn else { return nil }
            style.tuck = self == .fullTuck ? .tucked : (self == .halfTuck ? .halfTucked : .untucked)
        case .rollSleeves:
            guard style.sleevesRolled == nil, style.sleevesPushed != true, seenWorn, warmIndoor else { return nil }
            style.sleevesRolled = true
        case .pushSleeves:
            guard style.sleevesPushed == nil, style.sleevesRolled != true, seenWorn, warmIndoor else { return nil }
            style.sleevesPushed = true
        case .drape:
            guard style.draped == nil, seenWorn, warmIndoor, style.closure != .closed else { return nil }
            style.draped = true
        case .showInnerEdge:
            let outerExists = pieces.contains { $0.id != item.id && [.midLayer, .outerwear].contains($0.role) }
            guard style.innerEdgeVisible == nil, seenWorn, outerExists else { return nil }
            style.innerEdgeVisible = true
        case .arrangeScarf:
            guard style.scarfLooselyWrapped == nil, FashionTemplate.accessorySlot(item) == "scarf", seenWorn else { return nil }
            style.scarfLooselyWrapped = true
        case .cuffTrousers:
            guard style.trouserCuffs == nil, seenWorn, !context.conditions.rain,
                  (context.effectiveTemperature ?? 0) >= 15 else { return nil }
            style.trouserCuffs = true
        case .belt:
            guard style.belted == nil, seenWorn,
                  pieces.contains(where: { FashionTemplate.accessorySlot($0) == "belt" }) else { return nil }
            style.belted = true
        case .openJacket, .closeJacket:
            guard style.closure == nil, style.draped != true else { return nil }
            let construction = ExpertFeatureAdapter.constructionEvidence(item)
            let front = construction["construction_opening"] == .known(.text("front"))
            let functional = ["buttons", "zip", "snap"].contains {
                construction["construction_fastener"] == .known(.text($0))
            }
            guard seenWorn || (front && functional) else { return nil }
            if self == .openJacket {
                guard warmIndoor else { return nil }
                style.closure = .open
            } else {
                guard context.conditions.exposure == .outdoor,
                      (context.effectiveTemperature ?? 99) <= 12,
                      let warmth = ExpertFeatureAdapter.baselinePiece(item)["warmth"] as? Int, warmth > 0 else { return nil }
                style.closure = .closed
            }
        }
        return style
    }

    static let legacy: [String: Self] = [
        "A01": .fullTuck, "A02": .halfTuck, "A03": .untucked, "A04": .rollSleeves,
        "A05": .pushSleeves, "A06": .openJacket, "A07": .closeJacket,
        "A08": .openJacket, "A09": .closeJacket, "A10": .belt, "A11": .cuffTrousers,
        "A12": .drape, "A13": .showInnerEdge, "A14": .arrangeScarf
    ]

    func legacyFacts(id: String) -> [String: ExpertValue] {
        switch id {
        case "A01", "A02": ["tuck_feasible": .boolean(true), "waist_accessible": .boolean(true)]
        case "A03": ["untucked_feasible": .boolean(true)]
        case "A04": ["sleeve_roll_feasible": .boolean(true)]
        case "A05": ["sleeve_push_feasible": .boolean(true)]
        case "A06": ["jacket_open_feasible": .boolean(true), "thermal_need_closed": .boolean(false)]
        case "A07": ["jacket_close_feasible": .boolean(true)]
        case "A08": ["cardigan_open_feasible": .boolean(true), "thermal_need_closed": .boolean(false)]
        case "A09": ["cardigan_button_feasible": .boolean(true)]
        case "A10": ["belt_available": .boolean(true), "belt_compatible": .boolean(true)]
        case "A11": ["cuff_feasible": .boolean(true)]
        case "A12": ["drape_feasible": .boolean(true), "thermal_need_closed": .boolean(false)]
        case "A13": ["layer_exposure_feasible": .boolean(true)]
        case "A14": ["scarf_available": .boolean(true), "scarf_placement_feasible": .boolean(true)]
        default: [:]
        }
    }

    var instruction: String {
        switch self {
        case .fullTuck: "Introdu topul complet în pantaloni sau fustă."
        case .halfTuck: "Introdu doar o parte din top pentru a lăsa talia vizibilă."
        case .untucked: "Poartă topul liber."
        case .rollSleeves: "Suflecă mânecile."
        case .pushSleeves: "Ridică mânecile fără a le rula."
        case .cuffTrousers: "Îndoaie tivul pantalonilor."
        case .openJacket: "Poartă stratul deschis."
        case .closeJacket: "Închide stratul pentru drumul pe frig."
        case .belt: "Folosește cureaua din ținută."
        case .drape: "Așază stratul pe umeri."
        case .showInnerEdge: "Lasă marginea stratului interior la vedere."
        case .arrangeScarf: "Înfășoară eșarfa lejer."
        }
    }
}

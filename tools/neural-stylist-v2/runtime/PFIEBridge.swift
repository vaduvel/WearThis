#if PFIE_EVALUATION
import Foundation

/// Host-only feature projection, using the same FashionPiece as PFIE.
/// No teacher labels, inferred worn geometry, or unobserved styling states.
enum NeuralPFIEInput {
    struct Visual {
        let photoRevision: UUID
        let values: [Float] // Caller must obtain these from the verified pinned Marqo cache.
    }

    private static func known(_ item: Garment, _ field: GarmentAttribute) -> Bool {
        item.attributeProvenance?[field]?.source.isUserValue ?? true
    }

    private static func level(_ value: Int) -> String? {
        [1: "low", 2: "medium", 3: "high"][value]
    }

    private static func role(_ piece: FashionPiece) -> String? {
        switch piece.role {
        case .top: return "top"
        case .bottom: return "bottom"
        case .footwear: return "shoes"
        case .midLayer: return "mid"
        case .outerwear: return "outer"
        case .onePiece: return "one_piece"
        case .accessory:
            if piece.intelligence.canonicalFamily == "bags" { return "bag" }
            if ["scarf", "foulard"].contains(piece.intelligence.canonicalType ?? "") { return "scarf" }
            return "accessory"
        case .unknown: return nil
        }
    }

    static func declaration(_ piece: FashionPiece, visual: Visual? = nil, wearStyle: OutfitWearStyle? = nil) -> NeuralStylistFeatureEncoder.Object? {
        guard let role = role(piece) else { return nil }
        let item = piece.garment
        let intelligence = piece.intelligence
        var attrs: NeuralStylistFeatureEncoder.Object = [:]
        for (key, fact) in intelligence.facts {
            switch fact.value {
            case .choice(let value): attrs[key] = value
            case .choices(let values): attrs[key] = values
            case .level(let value): attrs[key] = level(value)
            case .boolean(let value): attrs[key] = value
            case .millimeters(let value): attrs[key] = value
            case .fiberBlend: break // No compatible neural schema field for verified fiber percentages.
            }
        }
        let legacy = item.resolvedOntology
        attrs["canonical_type"] = intelligence.canonicalType ??
            (legacy?.typeSource == .legacyMapping && known(item, .subtype) ? legacy?.typeID : nil)
        if let primary = intelligence.colors?.primary {
            attrs["primary_color"] = primary.familyID
            attrs["primary_shade"] = primary.shadeID
        } else if item.color != .other && known(item, .color) {
            attrs["primary_color"] = item.color.rawValue
        }
        let canonicalSecondary = intelligence.colors?.secondary.map(\.familyID) ?? []
        let legacySecondary = known(item, .secondaryColors) ? item.fashionAttributes?.secondaryColors?.map(\.rawValue) : nil
        if !canonicalSecondary.isEmpty {
            if legacySecondary == nil || Set(legacySecondary ?? []) == Set(canonicalSecondary) {
                attrs["secondary_colors"] = canonicalSecondary.sorted()
            }
        } else if let legacySecondary { attrs["secondary_colors"] = legacySecondary.sorted() }
        if !intelligence.measuredPalette.isEmpty {
            let fractions = FashionColor.labelCoverage(intelligence.measuredPalette)
            if let primary = fractions.first, primary.color.rawValue == attrs["primary_color"] as? String {
                attrs["primary_color_fraction"] = primary.fraction
                attrs["secondary_color_fraction"] = fractions.dropFirst().reduce(0.0) { $0 + $1.fraction }
            }
        }
        if known(item, .formality), let explicit = item.fashionAttributes?.formality {
            attrs["formality"] = explicit.value
        }
        if attrs["pattern"] == nil && known(item, .pattern) { attrs["pattern"] = item.fashionAttributes?.pattern?.rawValue }
        if attrs["silhouette"] == nil && known(item, .silhouette) { attrs["silhouette"] = item.fashionAttributes?.silhouette?.rawValue }
        if attrs["length"] == nil && known(item, .length) { attrs["length"] = item.fashionAttributes?.length?.rawValue }
        // Conflicting mapped fields must remain unknown. Preserve canonical-only shapes
        // (e.g. flowing/midi) that have no equivalent in the old enum.
        if let old = item.fashionAttributes?.silhouette, let value = intelligence.choice("silhouette"),
           let mapped = FashionSilhouette(rawValue: value), old != mapped { attrs.removeValue(forKey: "silhouette") }
        if let old = item.fashionAttributes?.length, let value = intelligence.choice("length"),
           let mapped = FashionLength(rawValue: value), old != mapped { attrs.removeValue(forKey: "length") }
        if let old = item.fashionAttributes?.pattern, let value = intelligence.choice("pattern"),
           let mapped = FashionPattern(rawValue: value), old != mapped { attrs.removeValue(forKey: "pattern") }
        if let old = item.fashionAttributes?.warmth, let confirmed = intelligence.level("warmth"), old != confirmed {
            attrs.removeValue(forKey: "warmth")
        } else if attrs["warmth"] == nil, known(item, .warmth), let explicit = item.fashionAttributes?.warmth {
            attrs["warmth"] = level(explicit)
        }

        // Slot roles express intended garment order, not measured on-body geometry.
        let position = piece.role == .midLayer ? 1 : (piece.role == .outerwear ? 2 : 0)
        var state: NeuralStylistFeatureEncoder.Object = ["layer_position": position]
        if let wearStyle {
            state["tuck"] = wearStyle.tuck?.rawValue
            state["closure"] = wearStyle.closure?.rawValue
            state["sleeves_rolled"] = wearStyle.sleevesRolled
            state["trouser_cuffs"] = wearStyle.trouserCuffs
            state["belted"] = wearStyle.belted
        }
        var row: NeuralStylistFeatureEncoder.Object = ["id": item.id.uuidString, "role": role,
            "attrs": attrs, "state": state]
        if let visual, item.photoID == visual.photoRevision { row["embedding"] = visual.values }
        return row
    }

    static func context(_ context: RecommendationContext) -> NeuralStylistFeatureEncoder.Object {
        var row: NeuralStylistFeatureEncoder.Object = ["exposure": context.conditions.exposure.rawValue,
                                                        "rain": context.conditions.rain]
        switch context.occasion {
        case .office?: row["occasion"] = "office"
        case .errands?: row["occasion"] = "errands"
        case .event?: row["occasion"] = "event"
        case .vacation?: row["occasion"] = "travel"
        case .goingOut?: break // No exact going-out token in v2.0.2; do not guess dinner or city leisure.
        case nil: break
        }
        row["season"] = context.season?.rawValue ?? "all_season"
        row["temperature_c"] = context.conditions.currentTemperature
        switch context.conditions.dressCode {
        case .casual?: row["dress_code"] = "casual"
        case .smartCasual?: row["dress_code"] = "smart_casual"
        case .businessFormal?: row["dress_code"] = "business_formal"
        case .sport?: row["dress_code"] = "athletic"
        case .event?: row["dress_code"] = "dressy"
        case nil: break
        }
        // Forward only explicit directions with an exact schema token.
        switch context.conditions.styleDirection {
        case .classic?: row["aesthetic_intent"] = "classic"
        case .minimalist?: row["aesthetic_intent"] = "minimalist"
        case .streetwear?: row["aesthetic_intent"] = "streetwear"
        case .sporty?: row["aesthetic_intent"] = "sporty"
        case .smartCasual?: row["aesthetic_intent"] = "smart_casual"
        default: break
        }
        return row
    }

    static func encode(_ candidate: OutfitCandidate, request: RecommendationRequest,
                       wardrobe: [Garment], profiles: [UUID: FashionImageProfile] = [:],
                       visual: [UUID: Visual] = [:],
                       using encoder: NeuralStylistFeatureEncoder) throws -> NeuralStylistFeatureEncoder.Side {
        let picked = candidate.outfit.garments(in: wardrobe).map { FashionPiece($0, profile: profiles[$0.id]) }
        guard picked.count == candidate.outfit.garmentIDs.count else {
            throw NeuralStylistFeatureEncoder.ContractError.malformed("missing garment")
        }
        let pieces: [FashionPiece]
        if let placements = candidate.outfit.layering {
            guard let arranged = StyleLayering.arranged(picked, placements: placements, context: request.context) else {
                throw NeuralStylistFeatureEncoder.ContractError.malformed("invalid layer assignment")
            }
            pieces = arranged
        } else { pieces = picked }
        guard FashionTemplate.isComplete(pieces), pieces.allSatisfy({ $0.garment.isAvailable && FashionEligibility.allows($0, in: request.context) }),
              request.requiredIDs.isSubset(of: Set(pieces.map(\.id))),
              request.excludedIDs.isDisjoint(with: Set(pieces.map(\.id))),
              request.poolIDs.map({ Set(pieces.map(\.id)).isSubset(of: $0) }) ?? true
        else { throw NeuralStylistFeatureEncoder.ContractError.malformed("ineligible outfit") }
        let rows = pieces.compactMap { declaration($0, visual: visual[$0.id], wearStyle: candidate.outfit.activeWearStyles[$0.id]) }
        guard rows.count == pieces.count else { throw NeuralStylistFeatureEncoder.ContractError.malformed("unknown role") }
        return try encoder.encode(["id": candidate.id, "a": rows, "b": rows, "context": context(request.context)]).a
    }
}

/// Host-only, typed adapter for real OutfitRecommender output. Never selected by the iOS app.
enum PFIEBridge {
    static func rank(
        _ baseline: RecommendationResult, request: RecommendationRequest, wardrobe: [Garment],
        profiles: [UUID: FashionImageProfile] = [:], experimentalOptIn: Bool = false,
        priorityBand: (OutfitCandidate) -> Int?,
        score: (OutfitCandidate) throws -> Double?
    ) -> PFIENeuralDecision<OutfitCandidate> {
        let items = Dictionary(grouping: wardrobe, by: \.id)
        let unique = items.compactMapValues { $0.count == 1 ? $0[0] : nil }
        let usable = unique.values.filter { $0.isAvailable && (request.poolIDs?.contains($0.id) ?? true) }
        let pieces = Dictionary(uniqueKeysWithValues: usable.map { ($0.id, FashionPiece($0, profile: profiles[$0.id])) })
        let banned = request.excludedOutfits.union(request.shown)
        let available = Set(pieces.keys.map(\.uuidString))
        let requestIDs = PFIENeuralRequest(available: available,
                                           locked: Set(request.requiredIDs.map(\.uuidString)),
                                           excluded: Set(request.excludedIDs.map(\.uuidString)))
        var allBandsKnown = true
        let proposed = baseline.candidates.map { candidate -> NeuralCandidate<OutfitCandidate> in
            let ids = candidate.outfit.garmentIDs
            let picked = ids.compactMap { pieces[$0] }
            let resolved: [FashionPiece]?
            if let placements = candidate.outfit.layering {
                resolved = StyleLayering.arranged(picked, placements: placements, context: request.context)
            } else {
                resolved = !request.intentionalLayering && FashionTemplate.isComplete(picked) ? picked : nil
            }
            let valid = picked.count == ids.count && !banned.contains(Set(ids)) &&
                (resolved?.allSatisfy { FashionEligibility.allows($0, in: request.context) } == true)
            let band = valid ? priorityBand(candidate) : nil
            if valid && band == nil { allBandsKnown = false }
            return .init(id: candidate.id, garmentIDs: ids.map(\.uuidString), verifiedByPFIE: valid,
                         priorityBand: band ?? 0, payload: candidate)
        }
        // No real protection bands means no candidate can move in the experimental route.
        return PFIENeuralReranker.rank(proposed, for: requestIDs,
                                      experimentalOptIn: experimentalOptIn && baseline.issue == nil) { candidate in
            guard allBandsKnown else { return nil }
            return try score(candidate.payload)
        }
    }
}
#endif

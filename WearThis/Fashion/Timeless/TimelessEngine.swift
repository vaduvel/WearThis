import Foundation

struct TimelessEngine: Sendable {
    enum Status: String, Codable, Equatable, Sendable {
        case supported, uncertain, unavailable, partial
    }

    struct Match: Equatable, Sendable {
        let candidate: OutfitCandidate
        var recipeIDs: Set<String>
        var identity: String { SignatureLook.combination(candidate.outfit) }
    }

    struct Result: Sendable {
        var status: Status
        var matches: [Match] = []
        var uncertainMatches: [Match] = [] // Preview only; never saved as verified.
    }

    let catalog: TimelessCatalog

    /// A projection contains only evidence safe to use as an identity gate, not styling guesses.
    private struct Facts {
        let role: String
        let subtype: String?
        let fields: [String: String]
        let primary: String?
        let verifiedShade: String?
        let secondary: Set<String>?
    }

    private func facts(_ piece: FashionPiece, role override: FashionRole? = nil) -> Facts {
        let garment = piece.garment
        func known(_ field: GarmentAttribute) -> Bool {
            garment.attributeProvenance?[field].map { $0.source.isUserValue } ?? true
        }
        let ontology = garment.resolvedOntology
        let canon = ontology?.typeSource?.isVerified == true
            ? ontology?.typeID.flatMap { CanonicalGarmentTaxonomy.shared?.type(id: $0)?.legacySubtype } : nil
        let legacy = known(.subtype) ? ExpertFeatureAdapter.confirmedSubtype(piece) : nil
        let subtype = (canon != nil && legacy != nil && canon != legacy) ? nil : (canon ?? legacy)?.rawValue
        let verifiedColor = ontology?.colors?.primary.flatMap { $0.source.isVerified ? $0 : nil }
        let shade = verifiedColor?.shadeID
        let primary = verifiedColor?.familyID ?? (garment.color == .other ? nil : garment.color.rawValue)
        let secondary = known(.secondaryColors) ? garment.fashionAttributes?.secondaryColors?.map(\.rawValue) : nil
        var fields: [String: String] = [:]
        fields["subtype"] = subtype
        if known(.pattern) { fields["pattern"] = garment.fashionAttributes?.pattern?.rawValue }
        if case let .choice(pattern)? = PFIETaxonomyBridge.fact("pattern", on: garment)?.value {
            if let legacyPattern = fields["pattern"], legacyPattern != pattern { fields.removeValue(forKey: "pattern") }
            else { fields["pattern"] = pattern }
        }
        if known(.material), let material = FashionMaterial.confirmed(by: garment.fashionAttributes?.material) {
            fields["material"] = String(describing: material)
        }
        fields["color"] = primary
        // Breton is a specific verified stripe identity, not "stripes" guessed from a cutout.
        return .init(role: (override ?? piece.role).rawValue, subtype: subtype, fields: fields, primary: primary,
                     verifiedShade: shade, secondary: secondary.map(Set.init))
    }

    private func paletteStatus(_ strategy: TimelessCatalog.Palette, pieces: [Facts]) -> Status {
        guard let allowed = strategy.allowed else { return .supported }
        var colors = Set<String>()
        var unknown = false
        let explicitTokens = Set(catalog.palettes.values.flatMap { $0.allowed ?? [] })
        for item in pieces where item.role != FashionRole.accessory.rawValue {
            let namedShade = item.verifiedShade.flatMap { explicitTokens.contains($0) ? $0 : nil }
            if let color = namedShade ?? item.primary, color != "other" {
                guard allowed.contains(color) else { return .unavailable }
                colors.insert(color)
            } else { unknown = true }
            if let secondary = item.secondary {
                guard secondary.subtracting(["other"]).isSubset(of: allowed) else { return .unavailable }
                colors.formUnion(secondary.subtracting(["other"]))
                unknown = unknown || secondary.contains("other")
            } else { unknown = true }
        }
        if strategy.required_groups.contains(where: { colors.isDisjoint(with: $0) }) {
            let broadShade = ["navycream", "camelcream"].contains(strategy.id) && pieces.contains {
                $0.verifiedShade == nil && $0.primary.map { ["white", "beige", "brown"].contains($0) } == true
            }
            return unknown || broadShade ? .uncertain : .unavailable
        }
        return unknown ? .uncertain : .supported
    }

    private func identity(_ pieces: [Facts], recipe: TimelessCatalog.Recipe,
                          baseline: TimelessCatalog.BaselineRecipe) -> Status {
        var unknown = false
        for (role, expected) in baseline.required {
            guard let item = pieces.first(where: { $0.role == role }) else { return .partial }
            if let subtype = item.subtype {
                guard expected.contains(subtype) else { return .unavailable }
            } else { unknown = true }
        }
        for requirement in recipe.identity_requirements {
            let candidates = pieces.filter { requirement.roles.contains($0.role) }
            guard !candidates.isEmpty else { return .partial }
            if candidates.contains(where: { $0.fields[requirement.field].map(requirement.in.contains) == true }) { continue }
            guard candidates.contains(where: { $0.fields[requirement.field] == nil }) else { return .unavailable }
            unknown = true
        }
        guard let palette = catalog.palettes[recipe.palette_strategy_ref] else { return .unavailable }
        let color = paletteStatus(palette, pieces: pieces)
        if color == .unavailable { return .unavailable }
        return unknown || color == .uncertain ? .uncertain : .supported
    }

    /// Scoped discovery; candidate outfits AND their scores come from actual PFIE.
    /// This does not touch the request cache or ordinary recommendation path.
    func discover(collectionID: String, recommender: OutfitRecommender,
                  request: RecommendationRequest) async -> Result {
        let eligible = recommender.wardrobe.map { FashionPiece($0, profile: recommender.profiles[$0.id]) }.filter {
            $0.garment.isAvailable && $0.role != .unknown && !request.excludedIDs.contains($0.id)
                && (request.poolIDs?.contains($0.id) ?? true) && FashionEligibility.allows($0, in: request.context)
        }
        let items = Dictionary(eligible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byID = items.mapValues { facts($0) }
        guard request.requiredIDs.isSubset(of: Set(byID.keys)) else { return .init(status: .unavailable) }
        let recipes = catalog.applicable(to: collectionID, context: request.context)
        var matches: [String: Match] = [:]
        var uncertainMatches: [String: Match] = [:]
        var sawMissing = false
        var sawRoleStructure = false
        var sawUncertain = false
        guard !recipes.isEmpty else { return .init(status: .unavailable) }
        for recipe in recipes {
            guard !Task.isCancelled else { return .init(status: .unavailable) }
            guard let base = catalog.baseline[recipe.base_recipe_ref] else { continue }
            let roles = Set(base.required.keys)
            let hasRoles = roles.allSatisfy { role in eligible.contains {
                $0.role.rawValue == role || StyleLayering.roles(for: $0).contains { $0.rawValue == role }
            } }
            guard hasRoles else { sawMissing = true; continue }
            sawRoleStructure = true

            // Restrict required role slots; allow unknown facts through for the uncertainty
            // result. Preserve explicit locks and never hide their compatibility failures.
            let pool = Set(byID.compactMap { id, item -> UUID? in
                if request.requiredIDs.contains(id) { return id }
                if let expected = base.required[item.role], let subtype = item.subtype,
                   !expected.contains(subtype) { return nil }
                if let allowed = catalog.palettes[recipe.palette_strategy_ref]?.allowed,
                   item.role != FashionRole.accessory.rawValue, let color = item.verifiedShade ?? item.primary,
                   color != "other", !allowed.contains(color) { return nil }
                return id
            })
            guard !pool.isEmpty else { continue }
            var scoped = request
            scoped.poolIDs = pool
            scoped.limit = max(8, request.limit)
            let requirements = Set(recipe.identity_requirements.flatMap(\.roles)).union(roles)
            let layerRoles = requirements.intersection([FashionRole.midLayer.rawValue, FashionRole.outerwear.rawValue])
            var candidates = await recommender.recommend(scoped).candidates
            if !layerRoles.isEmpty && !Task.isCancelled {
                // Specialized collections can deliberately request a visible layer.
                // This uses the approved PFIE construction branch, never a custom fit rule.
                scoped.intentionalLayering = true
                candidates += await recommender.recommend(scoped).candidates
            }
            for candidate in candidates {
                let ids = candidate.outfit.garmentIDs
                let placements = candidate.outfit.layering ?? []
                let selected = ids.compactMap { id in
                    items[id].map { facts($0, role: placements.first { $0.garmentID == id }?.role) }
                }
                guard selected.count == ids.count, Set(ids).count == ids.count, request.requiredIDs.isSubset(of: Set(ids)) else { continue }
                switch identity(selected, recipe: recipe, baseline: base) {
                case .supported:
                    let key = SignatureLook.combination(candidate.outfit)
                    if let former = matches[key] {
                        let best = former.candidate.compareStyle(to: candidate) != .orderedDescending ? former.candidate : candidate
                        matches[key] = .init(candidate: best, recipeIDs: former.recipeIDs.union([recipe.id]))
                    } else { matches[key] = .init(candidate: candidate, recipeIDs: [recipe.id]) }
                case .uncertain:
                    sawUncertain = true
                    let key = SignatureLook.combination(candidate.outfit)
                    if let previous = uncertainMatches[key] {
                        let best = previous.candidate.compareStyle(to: candidate) != .orderedDescending ? previous.candidate : candidate
                        uncertainMatches[key] = .init(candidate: best, recipeIDs: previous.recipeIDs.union([recipe.id]))
                    } else { uncertainMatches[key] = .init(candidate: candidate, recipeIDs: [recipe.id]) }
                case .partial: sawMissing = true
                case .unavailable: break
                }
            }
        }
        let limit = max(1, min(50, request.limit))
        func sorted(_ options: [Match]) -> [Match] {
            Array(options.sorted {
                let order = $0.candidate.compareStyle(to: $1.candidate)
                return order == .orderedSame
                    ? SignatureLook.combination($0.candidate.outfit) < SignatureLook.combination($1.candidate.outfit)
                    : order == .orderedAscending
            }.prefix(limit))
        }
        let previews = sorted(uncertainMatches.filter { matches[$0.key] == nil }.map(\.value))
        if matches.isEmpty {
            return .init(status: sawUncertain ? .uncertain : (sawMissing && !sawRoleStructure ? .partial : .unavailable),
                         uncertainMatches: previews)
        }
        return .init(status: .supported, matches: sorted(Array(matches.values)), uncertainMatches: previews)
    }

    func stillSupports(_ outfit: Outfit, collectionID: String, recommender: OutfitRecommender,
                       context: RecommendationContext) async -> Bool {
        guard await Self.canWear(outfit, in: recommender, context: context) else { return false }
        let pieces = outfit.garments(in: recommender.wardrobe).map { FashionPiece($0, profile: recommender.profiles[$0.id]) }
        if pieces.count != outfit.garmentIDs.count { return false }
        let placements = outfit.layering ?? []
        let evidence = pieces.map { piece in facts(piece, role: placements.first { $0.garmentID == piece.id }?.role) }
        return catalog.applicable(to: collectionID, context: context).contains { recipe in
            guard let baseline = catalog.baseline[recipe.base_recipe_ref] else { return false }
            return identity(evidence, recipe: recipe, baseline: baseline) == .supported
        }
    }

    /// Always recheck an exact saved look using the shared PFIE gates.
    static func canWear(_ outfit: Outfit, in recommender: OutfitRecommender,
                        context: RecommendationContext) async -> Bool {
        guard Set(outfit.garmentIDs).count == outfit.garmentIDs.count, !outfit.garmentIDs.isEmpty else { return false }
        if recommender.usesUnifiedStylist {
            return recommender.unifiedAssessment(of: outfit, context: context)?.unifiedVerdict?.isEligible == true
        }
        var request = RecommendationRequest(context: context, requiredIDs: outfit.pieces, poolIDs: outfit.pieces, limit: 1)
        if let layer = outfit.layering {
            let pieces = outfit.garments(in: recommender.wardrobe).map { FashionPiece($0, profile: recommender.profiles[$0.id]) }
            guard pieces.allSatisfy({ $0.garment.isAvailable && FashionEligibility.allows($0, in: context) }),
                  StyleLayering.arranged(pieces, placements: layer, context: context) != nil else { return false }
            request.intentionalLayering = true
        }
        let result = await recommender.recommend(request)
        return result.candidates.contains { $0.outfit.pieces == outfit.pieces && $0.outfit.isComplete(in: recommender.wardrobe) }
    }
}

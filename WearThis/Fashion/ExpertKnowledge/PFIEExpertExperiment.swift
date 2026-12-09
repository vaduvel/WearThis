import Foundation
import OSLog

struct ExpertRecipeCandidate: Equatable, Sendable {
    let recipeID: String
    let ids: [UUID]
    let pfieQuality: Double
}

enum ExpertEdit: Equatable, Sendable {
    case replace(old: UUID, new: UUID), remove(UUID), addLayer(UUID)
}

struct ExpertCounterfactual: Equatable, Sendable {
    let edit: ExpertEdit
    let ids: [UUID]
    let originalQuality: Double
    let editedQuality: Double
    let resolvedDiagnostics: [String]
    let explanation: String
}

struct ExpertOutfitShadow: Equatable, Sendable {
    let outfitID: String
    var baselinePrior: Double?
    var explanations: [String] = []
    var matchedRecipeIDs: [String] = []
    var diagnostics: [ExpertDiagnostic] = []
    var allowedActions: [String] = []
    var measuredPalette: ExpertPaletteObservation?
    var layeringPlan: PFIETaxonomyLayerPlanner.Plan?
    var verifiedEvidence: ExpertEvidence?
    var constructionObservations: [UUID: ExpertEvidence] = [:]
}

struct PFIEExpertShadow: Equatable, Sendable {
    let mode: PFIEExpertMode
    let outfits: [ExpertOutfitShadow]
    let recipeCandidates: [ExpertRecipeCandidate]
    let counterfactuals: [ExpertCounterfactual]
    var appliedScoreDelta: Double { 0 }
}

struct PFIEExpertExperiment {
    private static let log = Logger(subsystem: "ro.wearthis.ios", category: "PFIE2")
    let pack: ExpertKnowledgePack

    private struct LegacyRecipePack: Decodable { let recipes: [LegacyRecipe] }
    private struct LegacyRecipe: Decodable {
        let id: String
        let occasions, seasons, dress_codes: [String]
        let required: [String: [String]]
        let optional: [String: [String]]
    }

    private func diagnostics(_ outfit: [FashionPiece], request: RecommendationRequest, mode: PFIEExpertMode) -> [ExpertDiagnostic] {
        let evidence = ExpertFeatureAdapter.evidence(outfit, request: request, mode: mode)
        return pack.critic.map { .init(id: $0.id, state: $0.evaluate(evidence), explanation: $0.title, action: $0.action) }
    }

    func run(_ mode: PFIEExpertMode, result: RecommendationResult, pieces wardrobe: [FashionPiece],
             profiles: [UUID: FashionImageProfile] = [:], taste: TasteSnapshot, request: RecommendationRequest) -> PFIEExpertShadow? {
        guard mode != .off, !result.candidates.isEmpty, !Task.isCancelled else { return nil }
        let byID = Dictionary(wardrobe.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let available = wardrobe.filter {
            $0.garment.isAvailable && !request.excludedIDs.contains($0.id)
                && (request.poolIDs?.contains($0.id) ?? true) && FashionEligibility.allows($0, in: request.context)
                && $0.role != .unknown
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let qualifiedIDs = Set(available.map(\.id))
        let context = ExpertContextFact.context(request.context)

        func valid(_ pieces: [FashionPiece]) -> Bool {
            let ids = Set(pieces.map(\.id))
            return request.requiredIDs.isSubset(of: ids) && ids.isSubset(of: qualifiedIDs)
                && !request.shown.contains(ids) && !request.excludedOutfits.contains(ids)
                && request.previous?.pieces != ids && FashionTemplate.isComplete(pieces)
        }

        let dresses = result.candidates.prefix(5).compactMap { candidate -> (OutfitCandidate, [FashionPiece])? in
            let items = candidate.outfit.garmentIDs.compactMap { byID[$0] }
            return items.count == candidate.outfit.garmentIDs.count && valid(items) ? (candidate, items) : nil
        }
        let observations = dresses.map { base -> ExpertOutfitShadow in
            let (candidate, items) = base
            let rows = items.map(ExpertFeatureAdapter.baselinePiece)
            let baseline = try? FashionKnowledgeEngine.score(
                pieces: rows, context: context, rulesData: pack.baselineRules, recipesData: pack.recipes
            )
            let research = (try? FashionKnowledgeEngine.researchRecipeMatches(
                pieces: rows, context: context, recipesData: pack.recipes, selectorsData: pack.selectors
            )) ?? []
            var out = ExpertOutfitShadow(outfitID: candidate.id, baselinePrior: baseline?.delta,
                                        explanations: baseline?.hits.prefix(3).map(\.explanation) ?? [],
                                        matchedRecipeIDs: (baseline?.matchedRecipeIDs ?? []) + research)
            out.measuredPalette = ExpertColorEvidence.describe(items, profiles: profiles)
            if mode.runsCritic {
                if items.contains(where: { $0.garment.ontology != nil }) {
                    out.layeringPlan = PFIETaxonomyLayerPlanner.plan(items.map(PFIETaxonomyBridge.layerInput))
                }
                out.diagnostics = diagnostics(items, request: request, mode: mode)
                var facts = ExpertFeatureAdapter.evidence(items, request: request, mode: mode)
                if mode == .verifiedOntologyShadow {
                    facts.overlay(ExpertFeatureAdapter.verifiedAccessoryInventory(available))
                    out.verifiedEvidence = facts
                    for item in items {
                        let evidence = ExpertFeatureAdapter.constructionEvidence(item)
                        if !evidence.facts.isEmpty { out.constructionObservations[item.id] = evidence }
                    }
                }
                out.allowedActions = Array(Set(items.flatMap { item in
                    let itemFacts = ExpertFeatureAdapter.actionEvidence(item, request: request, outfitFacts: facts)
                    return pack.actions.filter { $0.allowed(for: item.role, facts: itemFacts) }.map(\.id)
                })).sorted()
            }
            return out
        }
        let recipes = recipeCandidates(available, context: context, request: request, taste: taste, validate: valid)
        let edits = mode.runsCritic
            ? dresses.first.map { counterfactuals(from: $0.1, available: available, taste: taste, request: request, mode: mode, validate: valid) } ?? []
            : []
        let shadow = PFIEExpertShadow(mode: mode, outfits: observations, recipeCandidates: recipes, counterfactuals: edits)
        let findings = observations.flatMap(\.diagnostics).filter { $0.state == .hit }.count
        // No IDs, photos or wardrobe details leave the recommendation result or enter system logs.
        Self.log.debug("Shadow mode \(mode.rawValue, privacy: .public): outfits=\(observations.count) recipes=\(recipes.count) findings=\(findings) verified-edits=\(edits.count) applied-delta=0")
        return shadow
    }

    private func evaluate(_ pieces: [FashionPiece], context: RecommendationContext, taste: TasteSnapshot)
        -> (quality: FashionQuality, personalRank: Double) {
        let quality = FashionScoring.quality(pieces, context: context)
        let outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: pieces.map(\.id))
        let weight = taste.personalWeight(in: context)
        let estimate = weight > 0 ? taste.estimate(TasteFeatures(pieces: pieces), in: context).probability : 0.5
        let rank = (1 - weight) * (quality.score - FashionScoring.seasonalPenalty(pieces, context: context))
            + weight * estimate - taste.repeatPenalty(for: outfit, in: context)
        return (quality, rank)
    }

    private func recipeCandidates(_ available: [FashionPiece], context: [String: Any], request: RecommendationRequest,
                                  taste: TasteSnapshot, validate: ([FashionPiece]) -> Bool) -> [ExpertRecipeCandidate] {
        let byID = Dictionary(available.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let locked = available.filter { request.requiredIDs.contains($0.id) }
        let mapped = available.map(ExpertFeatureAdapter.baselinePiece)
        let advanced = (try? FashionKnowledgeEngine.researchRecipeSeeds(
            pieces: mapped, context: context, recipesData: pack.recipes, selectorsData: pack.selectors
        )) ?? []
        let legacy = (try? JSONDecoder().decode(LegacyRecipePack.self, from: pack.recipes).recipes) ?? []
        var seeds: [(String, [FashionKnowledgeEngine.RecipeSlot])] = []
        if let occasion = context["occasion"] as? String, let season = context["season"] as? String,
           let code = context["dressCode"] as? String {
            for recipe in legacy where recipe.occasions.contains(occasion) && recipe.seasons.contains(season) && recipe.dress_codes.contains(code) {
                var slots: [FashionKnowledgeEngine.RecipeSlot] = []
                for (required, spec) in [(true, recipe.required), (false, recipe.optional)] {
                    for (key, values) in spec.sorted(by: { $0.key < $1.key }) {
                        let eligible = available.filter {
                            $0.role.rawValue == key && (ExpertFeatureAdapter.confirmedSubtype($0).map { values.contains($0.rawValue) } ?? false)
                        }
                        slots.append(.init(role: key, candidateIDs: eligible.map { $0.id.uuidString }, required: required))
                    }
                }
                seeds.append((recipe.id, slots))
            }
        }
        seeds += advanced.map { ($0.id, $0.slots) }
        var seen = Set<Set<UUID>>()
        var results: [(ExpertRecipeCandidate, Double)] = []
        // A per-recipe bound keeps recipes from taking over native search time.
        for (recipeID, slots) in seeds.prefix(24) {
            if Task.isCancelled { break }
            let required = slots.filter(\.required)
            let optional = slots.filter { !$0.required }
            guard !required.isEmpty, required.count <= 4 else { continue }
            let matching = required.map { slot -> [FashionPiece] in
                let options = slot.candidateIDs.compactMap { byID[$0] }
                let already = locked.filter { $0.role.rawValue == slot.role }
                return already.isEmpty ? Array(options.prefix(3)) : options.filter { item in already.contains(where: { $0.id == item.id }) }
            }
            guard matching.allSatisfy({ !$0.isEmpty }) else { continue }
            let pinnedExtras = locked.filter { item in !required.contains { $0.role == item.role.rawValue } }
            func add(_ items: [FashionPiece]) {
                let key = Set(items.map(\.id))
                guard results.count < 96, validate(items), seen.insert(key).inserted else { return }
                let ordered = FashionTemplate.sorted(items)
                let assessed = evaluate(ordered, context: request.context, taste: taste)
                guard assessed.quality.score >= request.minimumQuality else { return }
                results.append((.init(recipeID: recipeID, ids: ordered.map(\.id), pfieQuality: assessed.quality.score), assessed.personalRank))
            }
            var completed = 0
            func traverse(_ index: Int, _ items: [FashionPiece]) {
                guard completed < 12, results.count < 96 else { return }
                if index == matching.count {
                    completed += 1
                    let base = items + pinnedExtras
                    add(base)
                    for slot in optional.prefix(4) {
                        guard let item = slot.candidateIDs.compactMap({ byID[$0] }).first(where: { item in !base.contains { $0.id == item.id } }) else { continue }
                        add(base + [item])
                    }
                    return
                }
                for item in matching[index] where !items.contains(where: { $0.id == item.id }) {
                    traverse(index + 1, items + [item])
                }
            }
            traverse(0, [])
        }
        return results.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.ids.map(\.uuidString).joined() < $1.0.ids.map(\.uuidString).joined()
        }.prefix(8).map { $0.0 }
    }

    private func counterfactuals(from original: [FashionPiece], available: [FashionPiece], taste: TasteSnapshot,
                                 request: RecommendationRequest, mode: PFIEExpertMode, validate: ([FashionPiece]) -> Bool) -> [ExpertCounterfactual] {
        let baseline = evaluate(original, context: request.context, taste: taste)
        let baselineDiagnostics = diagnostics(original, request: request, mode: mode).filter { $0.state == .hit }
        let originalIDs = Set(original.map(\.id))
        let eligibleNew = available.filter { !originalIDs.contains($0.id) }
        var candidates: [(ExpertCounterfactual, Double)] = []
        var seen = Set<Set<UUID>>()
        var attempts = 0
        func consider(_ items: [FashionPiece], _ edit: ExpertEdit) {
            guard attempts < 50, !Task.isCancelled else { return }
            attempts += 1
            guard validate(items), seen.insert(Set(items.map(\.id))).inserted else { return }
            let ordered = FashionTemplate.sorted(items)
            let assessed = evaluate(ordered, context: request.context, taste: taste)
            let revised = diagnostics(ordered, request: request, mode: mode)
            let old = Set(baselineDiagnostics.map(\.id))
            guard revised.allSatisfy({ $0.state != .hit || old.contains($0.id) }),
                  assessed.quality.score >= request.minimumQuality,
                  assessed.quality.score >= baseline.quality.score - 0.01 else { return }
            // An unknown/conflicting post-edit diagnosis is not a resolved finding.
            let fixed = revised.filter { $0.state == .noHit && old.contains($0.id) }.map(\.id)
            let gain = assessed.personalRank - baseline.personalRank
            guard gain >= 0.02 || (!fixed.isEmpty && gain >= 0) else { return }
            var explanation = "Combinația păstrează piesele blocate și se potrivește mai bine cu condițiile alese."
            if fixed.contains("C06") { explanation = "Adaugă protecție pentru ploaie, folosind o piesă marcată ca potrivită pentru ploaie." }
            else if (assessed.quality.occasion ?? 0) > (baseline.quality.occasion ?? 0) + 0.025 { explanation = "Combinația respectă mai bine nivelul de formalitate ales." }
            else if assessed.quality.color > baseline.quality.color + 0.025 { explanation = "Paleta cunoscută a pieselor se coordonează mai bine." }
            else if (assessed.quality.weather ?? 0) > (baseline.quality.weather ?? 0) + 0.025 { explanation = "Straturile se potrivesc mai bine cu temperatura sau expunerea specificată." }
            candidates.append((.init(edit: edit, ids: ordered.map(\.id), originalQuality: baseline.quality.score,
                                     editedQuality: assessed.quality.score, resolvedDiagnostics: fixed, explanation: explanation), gain))
        }
        // Try functional layers first so substitutions cannot consume the entire budget.
        let layers: Set<FashionRole> = [.midLayer, .outerwear]
        let occupied = Set(original.map(\.role))
        for layer in eligibleNew.filter({ layers.contains($0.role) && !occupied.contains($0.role) }).prefix(12) {
            let rainEvidence = request.context.conditions.rain && layer.role == .outerwear && layer.garment.fashionAttributes?.rainSuitable == true
            let coldEvidence = (request.context.effectiveTemperature ?? 99) <= 15 && (layer.garment.fashionAttributes?.warmth ?? 0) > 0
            if rainEvidence || coldEvidence { consider(original + [layer], .addLayer(layer.id)) }
        }
        for item in original where !request.requiredIDs.contains(item.id) {
            let remaining = original.filter { $0.id != item.id }
            if !item.role.isCore { consider(remaining, .remove(item.id)) }
            for replacement in eligibleNew.filter({ $0.role == item.role }).prefix(7) {
                consider(remaining + [replacement], .replace(old: item.id, new: replacement.id))
            }
        }
        return candidates.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.ids.map(\.uuidString).joined() < $1.0.ids.map(\.uuidString).joined()
        }.prefix(4).map { $0.0 }
    }
}

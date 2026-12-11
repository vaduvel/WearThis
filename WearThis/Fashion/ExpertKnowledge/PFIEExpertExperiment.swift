import Foundation
import OSLog

struct ExpertRecipeCandidate: Equatable, Sendable {
    let recipeID: String
    let ids: [UUID]
    let pfieQuality: Double
}

enum ExpertEdit: Equatable, Sendable {
    case replace(old: UUID, new: UUID), remove(UUID), addLayer(UUID), addAccessory(UUID)
}

struct ExpertCounterfactual: Equatable, Sendable {
    let edit: ExpertEdit
    let ids: [UUID]
    let originalQuality: Double
    let editedQuality: Double
    let resolvedDiagnostics: [String]
    let explanation: String
    var academyCorrectionID: String?
}

/// Explicit user preview only; never used to order the ordinary PFIE list.
struct GuidedFashionAlternative: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case construction
        case gemini
        case recipe(id: String, title: String?)
        case refinement([String])
        case stylingAction(id: String)
    }
    let outfit: Outfit
    let source: Source
    let explanation: String
    var id: String { outfit.stylingIdentity }
}

struct GuidedFashionReview: Sendable {
    var findings: [ExpertDiagnostic] = []
    var alternatives: [GuidedFashionAlternative] = []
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

struct ExpertRefinerTrace: Codable, Equatable, Sendable {
    var attempted = 0
    var invalid = 0
    var duplicate = 0
    var introducedFinding = 0
    var belowQuality = 0
    var insufficientGain = 0
    var acceptedBeforeResultCap = 0
}

struct PFIEExpertShadow: Equatable, Sendable {
    let mode: PFIEExpertMode
    let outfits: [ExpertOutfitShadow]
    let recipeCandidates: [ExpertRecipeCandidate]
    let counterfactuals: [ExpertCounterfactual]
    var refinerTrace: ExpertRefinerTrace?
    var appliedScoreDelta: Double { 0 }
}

struct PFIEExpertExperiment {
    private static let log = Logger(subsystem: "ro.wearthis.ios", category: "PFIE2")
    let pack: ExpertKnowledgePack

    private struct LegacyRecipePack: Decodable { let recipes: [LegacyRecipe] }
    private struct LegacyRecipe: Decodable {
        let id: String
        var title_ro: String?
        var style_intent: String?
        let occasions, seasons, dress_codes: [String]
        let required: [String: [String]]
        let optional: [String: [String]]
    }

    func diagnostics(_ outfit: [FashionPiece], request: RecommendationRequest, mode: PFIEExpertMode,
                     wearStyles: [UUID: OutfitWearStyle] = [:]) -> [ExpertDiagnostic] {
        let evidence = ExpertFeatureAdapter.evidence(outfit, request: request, mode: mode, wearStyles: wearStyles)
        return pack.critic.map { .init(id: $0.id, state: $0.evaluate(evidence), explanation: $0.explanation ?? $0.title, action: $0.action) }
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
            let rows = items.map(mode == .verifiedOntologyShadow ? ExpertFeatureAdapter.recipePiece : ExpertFeatureAdapter.baselinePiece)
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
        let recipes = recipeCandidates(available, context: context, request: request, taste: taste,
                                       verifiedOntology: mode == .verifiedOntologyShadow, validate: valid)
        let refinement = mode.runsCritic
            ? dresses.first.map { counterfactuals(from: $0.1, available: available, taste: taste, request: request, mode: mode, validate: valid) }
            : nil
        let edits = refinement?.edits ?? []
        let shadow = PFIEExpertShadow(mode: mode, outfits: observations, recipeCandidates: recipes,
                                      counterfactuals: edits, refinerTrace: refinement?.trace)
        let findings = observations.flatMap(\.diagnostics).filter { $0.state == .hit }.count
        // No IDs, photos or wardrobe details leave the recommendation result or enter system logs.
        Self.log.debug("Shadow mode \(mode.rawValue, privacy: .public): outfits=\(observations.count) recipes=\(recipes.count) findings=\(findings) verified-edits=\(edits.count) applied-delta=0")
        return shadow
    }

    func guidedAlternatives(current: OutfitSelection, wardrobe: [FashionPiece], taste: TasteSnapshot,
                            request: RecommendationRequest, wear: [WearRecord] = []) -> [GuidedFashionAlternative] {
        guard !Task.isCancelled, request.limit > 0 else { return [] }
        var preview = request
        preview.requiredIDs.formUnion(current.keptIDs)
        preview.previous = current.outfit
        let available = wardrobe.filter {
            $0.garment.isAvailable && !preview.excludedIDs.contains($0.id)
                && (preview.poolIDs?.contains($0.id) ?? true) && FashionEligibility.allows($0, in: preview.context)
                && $0.role != .unknown
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let byID = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let original = current.outfit.garmentIDs.compactMap { byID[$0] }
        let occasion = preview.context.occasion ?? current.outfit.occasion
        guard occasion == current.outfit.occasion, original.count == current.outfit.garmentIDs.count,
              preview.requiredIDs.isSubset(of: current.outfit.pieces), FashionTemplate.isComplete(original) else { return [] }

        func valid(_ candidate: [FashionPiece]) -> Bool {
            let ids = Set(candidate.map(\.id))
            return FashionTemplate.isComplete(candidate) && preview.requiredIDs.isSubset(of: ids)
                && ids.allSatisfy { byID[$0] != nil } && current.outfit.pieces != ids
                && !preview.shown.contains(ids) && !preview.excludedOutfits.contains(ids)
        }

        // Curated fills a separate list. At least the default PFIE quality
        // floor and near-baseline performance are required for recipe options.
        let baseline = evaluate(original, context: preview.context, taste: taste).quality.score
        preview.minimumQuality = max(preview.minimumQuality, FashionRules.qualityFloor, baseline - 0.01)
        let names = (try? JSONDecoder().decode(LegacyRecipePack.self, from: pack.recipes).recipes) ?? []
        var titleByID = Dictionary(names.compactMap { row in row.title_ro.map { (row.id, $0) } },
                                   uniquingKeysWith: { first, _ in first })
        for row in pack.academy?.recipes ?? [] { titleByID[row.id] = row.title }
        var seen = Set<Set<UUID>>()
        var results = [GuidedFashionAlternative]()
        let limit = min(3, preview.limit)
        func add(_ ids: [UUID], source: GuidedFashionAlternative.Source, explanation: String) {
            guard results.count < limit, !Task.isCancelled else { return }
            let candidate = ids.compactMap { byID[$0] }
            guard ids.count == candidate.count, valid(candidate), seen.insert(Set(ids)).inserted else { return }
            results.append(.init(outfit: .init(occasion: occasion, garmentIDs: ids), source: source, explanation: explanation))
        }
        let edits = counterfactuals(from: original, available: available, taste: taste,
                                    request: preview, mode: .verifiedOntologyShadow, validate: valid)
        for edit in edits.edits where !edit.resolvedDiagnostics.isEmpty || edit.academyCorrectionID != nil {
            add(edit.ids, source: .refinement(edit.resolvedDiagnostics), explanation: edit.explanation)
        }
        if results.count < limit, !request.excludedOutfits.contains(current.outfit.pieces) {
            let count = min(2, limit - results.count)
            results += stylingAlternatives(current.outfit, original: original, wear: wear,
                                           request: preview, limit: count)
        }
        let intent = StylingIntent(request: preview, available: available, taste: taste)
        let recipes = recipeCandidates(available, context: ExpertContextFact.context(preview.context),
                                      request: preview, taste: taste, verifiedOntology: true, intent: intent, validate: valid)
        for recipe in recipes {
            add(recipe.ids, source: .recipe(id: recipe.recipeID, title: titleByID[recipe.recipeID]),
                explanation: "O formulă pentru ocazia aleasă, alcătuită numai din piese disponibile în dulap.")
        }
        return results
    }

    func stylingAlternatives(_ outfit: Outfit, original: [FashionPiece], wear: [WearRecord],
                                     request: RecommendationRequest, limit: Int) -> [GuidedFashionAlternative] {
        let baseline = ExpertFeatureAdapter.evidence(original, request: request, mode: .verifiedOntologyShadow)
        var variants = [GuidedFashionAlternative]()
        var seen = Set<String>()
        let ordered = pack.actions.filter { $0.operation != nil } + pack.actions.filter { $0.operation == nil }
        for action in ordered {
            guard let operation = action.operation ?? AcademyWearOperation.legacy[action.id], !Task.isCancelled else { continue }
            for item in original {
                if ["A08", "A09"].contains(action.id), ExpertFeatureAdapter.confirmedSubtype(item) != .cardigan { continue }
                if action.id == "A09", PFIETaxonomyBridge.fact("closure", on: item.garment)?.value != .choice("buttons") { continue }
                guard let proposed = operation.proposal(item: item, in: outfit, pieces: original, wear: wear, request: request)
                else { continue }
                var facts = ExpertFeatureAdapter.actionEvidence(item, request: request, outfitFacts: baseline)
                facts.record(operation.fact, .boolean(true))
                for (key, value) in operation.legacyFacts(id: action.id) { facts.record(key, value) }
                guard action.allowed(for: item.role, facts: facts) else { continue }
                var styled = outfit
                styled.setWearStyle(proposed, for: item.id)
                guard seen.insert(styled.stylingIdentity).inserted else { continue }
                let explanation = action.operation == nil ? operation.instruction : action.visual_effect
                variants.append(.init(outfit: styled, source: .stylingAction(id: action.id),
                                      explanation: item.garment.title + " · " + explanation))
                if variants.count == limit { return variants }
            }
        }
        return variants
    }

    func guidedReview(current: OutfitSelection, wardrobe: [FashionPiece], taste: TasteSnapshot,
                      request: RecommendationRequest, wear: [WearRecord]) -> GuidedFashionReview {
        let options = guidedAlternatives(current: current, wardrobe: wardrobe, taste: taste, request: request, wear: wear)
        var reviewRequest = request
        reviewRequest.requiredIDs.formUnion(current.keptIDs)
        reviewRequest.previous = current.outfit
        let pieces = wardrobe.filter { current.outfit.pieces.contains($0.id) }
        guard pieces.count == current.outfit.pieces.count, FashionTemplate.isComplete(pieces),
              pieces.allSatisfy({ !request.excludedIDs.contains($0.id) && (request.poolIDs?.contains($0.id) ?? true) })
        else { return .init(alternatives: options) }
        let findings = diagnostics(pieces, request: reviewRequest, mode: .verifiedOntologyShadow).filter { $0.state == .hit }
        return .init(findings: findings, alternatives: options)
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

    func recipeCandidates(_ available: [FashionPiece], context: [String: Any], request: RecommendationRequest,
                                  taste: TasteSnapshot, verifiedOntology: Bool, intent: StylingIntent? = nil,
                                  academyOnly: Bool = false, adaptNeutralPalette: Bool = false,
                                  sampleLimit: Int = 96, reserveSample: () -> Bool = { true },
                                  submit: ((String, [FashionPiece]) -> Void)? = nil, validate: ([FashionPiece]) -> Bool) -> [ExpertRecipeCandidate] {
        let byID = Dictionary(available.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let locked = available.filter { request.requiredIDs.contains($0.id) }
        let mapped = available.map(verifiedOntology ? ExpertFeatureAdapter.recipePiece : ExpertFeatureAdapter.baselinePiece)
        let legacyByID = Dictionary(mapped.compactMap { row -> (String, String)? in
            guard let id = row["id"] as? String, let subtype = row["subtype"] as? String else { return nil }
            return (id, subtype)
        }, uniquingKeysWith: { first, _ in first })
        let advanced: [FashionKnowledgeEngine.RecipeSeed] = academyOnly ? [] : (
            (try? FashionKnowledgeEngine.researchRecipeSeeds(
                pieces: mapped, context: context, recipesData: pack.recipes, selectorsData: pack.selectors
            )) ?? []
        )
        let legacy = academyOnly ? [] : ((try? JSONDecoder().decode(LegacyRecipePack.self, from: pack.recipes).recipes) ?? [])
        var seeds: [(String, [FashionKnowledgeEngine.RecipeSlot])] = []
        if let occasion = context["occasion"] as? String, let season = context["season"] as? String,
           let code = context["dressCode"] as? String {
            let prioritized = intent.map { direction in
                legacy.sorted { a, b in
                    let x = direction.matchesRecipeStyle(a.style_intent), y = direction.matchesRecipeStyle(b.style_intent)
                    return x == y ? a.id < b.id : x
                }
            } ?? legacy
            for recipe in prioritized where recipe.occasions.contains(occasion) && recipe.seasons.contains(season) && recipe.dress_codes.contains(code) {
                var slots: [FashionKnowledgeEngine.RecipeSlot] = []
                for (required, spec) in [(true, recipe.required), (false, recipe.optional)] {
                    for (key, values) in spec.sorted(by: { $0.key < $1.key }) {
                        let eligible = available.filter {
                            $0.role.rawValue == key && (legacyByID[$0.id.uuidString].map(values.contains) ?? false)
                        }
                        slots.append(.init(role: key, candidateIDs: eligible.map { $0.id.uuidString }, required: required))
                    }
                }
                seeds.append((recipe.id, slots))
            }
        }
        let academySeeds = verifiedOntology
            ? (pack.academy?.seeds(available: available, mapped: mapped, context: request.context, intent: intent,
                                 adaptNeutralPalette: adaptNeutralPalette) ?? []) : []
        seeds += advanced.map { ($0.id, $0.slots) }
        seeds += academySeeds
        let context = request.context
        let legacyStyles = legacy.compactMap { row in row.style_intent.map { (row.id, $0) } }
        let advancedStyles = advanced.map { ($0.id, $0.style) }
        let academyStyles = (pack.academy?.recipes ?? []).compactMap { row in row.style.map { (row.id, $0.rawValue) } }
        let styleByRecipe = Dictionary(legacyStyles + advancedStyles + academyStyles, uniquingKeysWith: { first, _ in first })
        let priorities = Dictionary(uniqueKeysWithValues: available.map { item in
            let form = context.targetFormality.flatMap { target in item.formality.map { 1 - abs(target - $0) } } ?? 0.5
            let style = FashionScoring.directionAffinity([item], context: context) ?? 0.5
            let local = taste.personalWeight(in: context) > 0
                ? taste.preference(TasteFeatures(pieces: [item]), in: context) : 0.5
            let retention = request.preferredIDs.contains(item.id) ? 1.0 : 0
            return (item.id, form * 0.4 + style * 0.3 + local * 0.3 + retention)
        })
        func orderedItems(_ slot: FashionKnowledgeEngine.RecipeSlot) -> [FashionPiece] {
            slot.candidateIDs.compactMap { byID[$0] }.sorted {
                let a = priorities[$0.id, default: 0], b = priorities[$1.id, default: 0]
                return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
            }
        }

        struct PreparedRecipe {
            let id: String
            let matching: [[FashionPiece]]
            let optional: [[FashionPiece]]
            let pinned: [FashionPiece]
            let rank: Double
        }
        let preferredStyle = context.conditions.styleDirection?.rawValue
        let prepared = seeds.compactMap { id, slots -> PreparedRecipe? in
            guard !Task.isCancelled else { return nil }
            let required = slots.filter(\.required)
            guard !required.isEmpty else { return nil }
            let matching = required.map { slot in
                let items = orderedItems(slot)
                let already = locked.filter { $0.role.rawValue == slot.role }
                return already.isEmpty ? items : items.filter { item in already.contains(where: { $0.id == item.id }) }
            }
            guard matching.allSatisfy({ !$0.isEmpty }) else { return nil }
            let bestItems = matching.compactMap(\.first)
            let localRank = bestItems.reduce(0.0) { $0 + priorities[$1.id, default: 0] } / Double(bestItems.count)
            let declared = styleByRecipe[id]
            let intentBonus: Double
            if let preferredStyle, declared == preferredStyle { intentBonus = 0.24 }
            else { intentBonus = intent?.matchesRecipeStyle(declared) == true ? 0.08 : 0 }
            let pinned = locked.filter { item in
                !required.contains { $0.role == item.role.rawValue }
            }
            return .init(id: id, matching: matching, optional: slots.filter { !$0.required }.map(orderedItems),
                         pinned: pinned, rank: localRank + intentBonus)
        }.sorted { $0.rank == $1.rank ? $0.id < $1.id : $0.rank > $1.rank }

        var seen = Set<Set<UUID>>()
        var results: [(ExpertRecipeCandidate, Double)] = []
        var sampled = 0
        let perRecipeLimit = academyOnly ? 2 : max(2, min(12, sampleLimit / max(1, min(16, prepared.count))))
        for recipe in prepared {
            if Task.isCancelled || sampled >= sampleLimit { break }
            let sampleStart = sampled
            let recipeID = recipe.id
            let matching = recipe.matching
            let optional = recipe.optional
            let pinnedExtras = recipe.pinned
            func add(_ items: [FashionPiece]) {
                let key = Set(items.map(\.id))
                guard sampled < sampleLimit, sampled - sampleStart < perRecipeLimit,
                      validate(items), seen.insert(key).inserted, reserveSample() else { return }
                sampled += 1
                let ordered = FashionTemplate.sorted(items)
                if let submit { submit(recipeID, items); return }
                let assessed = evaluate(ordered, context: request.context, taste: taste)
                guard assessed.quality.score >= request.minimumQuality else { return }
                results.append((.init(recipeID: recipeID, ids: ordered.map(\.id), pfieQuality: assessed.quality.score), assessed.personalRank))
            }
            var completed = 0
            func traverse(_ index: Int, _ items: [FashionPiece]) {
                let probeLimit = max(12, 4 * perRecipeLimit)
                guard completed < probeLimit, sampled < sampleLimit, sampled - sampleStart < perRecipeLimit else { return }
                if index == matching.count {
                    completed += 1
                    let base = items + pinnedExtras
                    add(base)
                    var assembled = base
                    for options in optional {
                        if let item = options.first(where: { FashionTemplate.canKeep(base + [$0]) && !base.map(\.id).contains($0.id) }) {
                            add(base + [item])
                        }
                        if let item = options.first(where: { FashionTemplate.canKeep(assembled + [$0]) && !assembled.map(\.id).contains($0.id) }) {
                            assembled.append(item)
                        }
                    }
                    add(assembled)
                    return
                }
                for item in matching[index] where !items.contains(where: { $0.id == item.id }) {
                    traverse(index + 1, items + [item])
                    if completed >= max(12, 4 * perRecipeLimit) || sampled >= sampleLimit || sampled - sampleStart >= perRecipeLimit { break }
                }
            }
            traverse(0, [])
        }
        return results.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.ids.map(\.uuidString).joined() < $1.0.ids.map(\.uuidString).joined()
        }.prefix(8).map { $0.0 }
    }

    /// Authored corrections supply concrete edits to the caller's own evaluator.
    func academyEdits(from original: [FashionPiece], available: [FashionPiece], request: RecommendationRequest,
                      requiresWeatherEvidenceForLayer: Bool = true, canContinue: () -> Bool, submit: ([FashionPiece], ExpertEdit, String) -> Void) {
        guard let academy = pack.academy, canContinue() else { return }
        let originalIDs = Set(original.map(\.id))
        let eligibleNew = available.filter { !originalIDs.contains($0.id) }
        let occupied = Set(original.map(\.role))
        let mapped = Dictionary(uniqueKeysWithValues: (original + eligibleNew).map { ($0.id, ExpertFeatureAdapter.recipePiece($0)) })
        func pool(_ key: String?, _ items: [FashionPiece]) -> [FashionPiece] {
            guard let key, let selector = academy.selectors[key] else { return [] }
            return items.filter { selector.matches($0, mapped: mapped[$0.id] ?? [:]) }
        }
        func anchorsMatch(_ selectors: ArraySlice<String>, used: Set<UUID> = []) -> Bool {
            guard let selector = selectors.first else { return true }
            return pool(selector, original).contains { item in
                !used.contains(item.id) && anchorsMatch(selectors.dropFirst(), used: used.union([item.id]))
            }
        }
        for row in academy.corrections {
            if !canContinue() || Task.isCancelled { break }
            let contextFits = row.occasions.map { allowed in
                request.context.occasion.map(allowed.contains) ?? false
            } ?? true
            guard contextFits, anchorsMatch(row.anchors[...]) else { continue }
            let targets = pool(row.to, eligibleNew).prefix(3)
            switch row.operation {
            case .replace, .remove:
                for current in pool(row.from, original) where !request.requiredIDs.contains(current.id) {
                    let remaining = original.filter { $0.id != current.id }
                    if row.operation == .remove {
                        guard current.garment.fashionAttributes?.accessoryEssential != true else { continue }
                        submit(remaining, .remove(current.id), row.id)
                    } else {
                        for target in targets {
                            submit(remaining + [target], .replace(old: current.id, new: target.id), row.id)
                        }
                    }
                }
            case .addAccessory:
                for target in targets {
                    submit(original + [target], .addAccessory(target.id), row.id)
                }
            case .addLayer:
                for target in targets where !occupied.contains(target.role) {
                    let evidence = ExpertFeatureAdapter.baselinePiece(target)
                    let forCold = request.context.conditions.exposure != .indoor
                        && (request.context.effectiveTemperature ?? 99) <= 15 && (evidence["warmth"] as? Int ?? 0) > 0
                    let forRain = request.context.conditions.rain && target.role == .outerwear && (evidence["rainSuitable"] as? Bool == true)
                    if !requiresWeatherEvidenceForLayer || forCold || forRain {
                        submit(original + [target], .addLayer(target.id), row.id)
                    }
                }
            }
        }
    }

    private func counterfactuals(from original: [FashionPiece], available: [FashionPiece], taste: TasteSnapshot,
                                 request: RecommendationRequest, mode: PFIEExpertMode, validate: ([FashionPiece]) -> Bool)
        -> (edits: [ExpertCounterfactual], trace: ExpertRefinerTrace) {
        let baseline = evaluate(original, context: request.context, taste: taste)
        let baselineDiagnostics = diagnostics(original, request: request, mode: mode).filter { $0.state == .hit }
        let originalIDs = Set(original.map(\.id))
        let eligibleNew = available.filter { !originalIDs.contains($0.id) }
        var candidates: [(ExpertCounterfactual, Double)] = []
        var seen = Set<Set<UUID>>()
        var trace = ExpertRefinerTrace()
        func consider(_ items: [FashionPiece], _ edit: ExpertEdit, academyID: String? = nil) {
            guard trace.attempted < (academyID == nil ? 50 : 25), !Task.isCancelled else { return }
            trace.attempted += 1
            guard validate(items) else { trace.invalid += 1; return }
            guard seen.insert(Set(items.map(\.id))).inserted else { trace.duplicate += 1; return }
            let ordered = FashionTemplate.sorted(items)
            let assessed = evaluate(ordered, context: request.context, taste: taste)
            let revised = diagnostics(ordered, request: request, mode: mode)
            let old = Set(baselineDiagnostics.map(\.id))
            guard revised.allSatisfy({ $0.state != .hit || old.contains($0.id) }) else {
                trace.introducedFinding += 1
                return
            }
            guard assessed.quality.score >= request.minimumQuality,
                  assessed.quality.score >= baseline.quality.score - 0.01 else {
                trace.belowQuality += 1
                return
            }
            // An unknown/conflicting post-edit diagnosis is not a resolved finding.
            let fixed = revised.filter { $0.state == .noHit && old.contains($0.id) }.map(\.id)
            let gain = assessed.personalRank - baseline.personalRank
            guard gain >= 0.02 || (!fixed.isEmpty && gain >= 0) else {
                trace.insufficientGain += 1
                return
            }
            trace.acceptedBeforeResultCap += 1
            var explanation = "Combinația păstrează piesele blocate și se potrivește mai bine cu condițiile alese."
            if fixed.contains("C06") { explanation = "Adaugă protecție pentru ploaie, folosind o piesă marcată ca potrivită pentru ploaie." }
            else if (assessed.quality.occasion ?? 0) > (baseline.quality.occasion ?? 0) + 0.025 { explanation = "Combinația respectă mai bine nivelul de formalitate ales." }
            else if assessed.quality.color > baseline.quality.color + 0.025 { explanation = "Paleta cunoscută a pieselor se coordonează mai bine." }
            else if (assessed.quality.weather ?? 0) > (baseline.quality.weather ?? 0) + 0.025 { explanation = "Straturile se potrivesc mai bine cu temperatura sau expunerea specificată." }
            if let finding = baselineDiagnostics.first(where: { fixed.contains($0.id) }) {
                explanation = finding.localizedExplanation
            } else if academyID == "A15" { explanation = "Poți simplifica ținuta prin eliminarea accesoriului marcat ca opțional." }
            else if academyID == "A16" { explanation = "Această variantă adaugă accesoriul de accent pe care l-ai confirmat." }
            candidates.append((.init(edit: edit, ids: ordered.map(\.id), originalQuality: baseline.quality.score,
                                     editedQuality: assessed.quality.score, resolvedDiagnostics: fixed, explanation: explanation,
                                     academyCorrectionID: academyID), gain))
        }
        // Try functional layers first so substitutions cannot consume the entire budget.
        let layers: Set<FashionRole> = [.midLayer, .outerwear]
        let occupied = Set(original.map(\.role))
        if mode == .verifiedOntologyShadow {
            academyEdits(from: original, available: eligibleNew, request: request,
                         canContinue: { trace.attempted < 25 }) { items, edit, id in
                consider(items, edit, academyID: id)
            }
        }
        for layer in eligibleNew.filter({ layers.contains($0.role) && !occupied.contains($0.role) }).prefix(12) {
            var rain = layer.garment.fashionAttributes?.rainSuitable
            var warmth = layer.garment.fashionAttributes?.warmth
            if mode == .verifiedOntologyShadow {
                if case let .level(level)? = PFIETaxonomyBridge.fact("rain_protection", on: layer.garment)?.value,
                   level == 0 || level == 3 {
                    let verified = level == 3
                    if let saved = rain, saved != verified { rain = nil } else { rain = verified }
                }
                if case let .level(level)? = PFIETaxonomyBridge.fact("warmth", on: layer.garment)?.value {
                    if let saved = warmth, saved != level { warmth = nil } else { warmth = level }
                }
            }
            let rainEvidence = request.context.conditions.rain && layer.role == .outerwear && rain == true
            let coldEvidence = (request.context.effectiveTemperature ?? 99) <= 15 && (warmth ?? 0) > 0
            if rainEvidence || coldEvidence { consider(original + [layer], .addLayer(layer.id)) }
        }
        if request.context.conditions.stylingGoal == .expressive,
           let action = pack.actions.first(where: { $0.id == "A16" }) {
            var facts = ExpertFeatureAdapter.evidence(original, request: request, mode: mode)
            let accents = eligibleNew.filter { $0.role == .accessory && $0.garment.fashionAttributes?.statementPiece == true }
            if !accents.isEmpty { facts.record("statement_accessory_available", .boolean(true)) }
            if action.allowed(for: .accessory, facts: facts) {
                for item in accents.prefix(3) {
                    consider(original + [item], .addAccessory(item.id), academyID: action.id)
                }
            }
        }
        for item in original where !request.requiredIDs.contains(item.id) {
            let remaining = original.filter { $0.id != item.id }
            if !item.role.isCore && item.garment.fashionAttributes?.accessoryEssential != true {
                let action = pack.actions.first { $0.id == "A15" }
                let facts = ExpertFeatureAdapter.actionEvidence(item, request: request, outfitFacts: .init())
                let reviewedOptional = item.garment.fashionAttributes?.accessoryEssential == false
                    && request.context.conditions.stylingGoal == .simple && action?.allowed(for: item.role, facts: facts) == true
                consider(remaining, .remove(item.id), academyID: reviewedOptional ? "A15" : nil)
            }
            let originalSlot = item.role == .accessory ? FashionTemplate.accessorySlot(item) : nil
            for replacement in eligibleNew.filter({
                $0.role == item.role && (originalSlot == nil || FashionTemplate.accessorySlot($0) == originalSlot)
            }).prefix(7) {
                consider(remaining + [replacement], .replace(old: item.id, new: replacement.id))
            }
        }
        let accepted = candidates.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.ids.map(\.uuidString).joined() < $1.0.ids.map(\.uuidString).joined()
        }.prefix(4).map { $0.0 }
        return (Array(accepted), trace)
    }
}

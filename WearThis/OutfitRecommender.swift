import Foundation
#if WEARTHIS_UNIFIED
import OSLog
#endif

struct OutfitRecommender: OutfitRecommending {
    let wardrobe: [Garment]
    let profiles: [UUID: FashionImageProfile]
    let wear: [WearRecord]
    let taste: TasteSnapshot
    var cache: RecommendationCache?
    var revision: UInt64 = 0
    let stylistArm: StylistArm
    let expertMode: PFIEExpertMode
    let expertPack: ExpertKnowledgePack?
    let betaProvider: MarqoBetaProvider?
    let neuralPhotoURLs: [UUID: URL]

    init(wardrobe: [Garment], profiles: [UUID: FashionImageProfile] = [:], wear: [WearRecord] = [], taste: TasteSnapshot = .empty,
         cache: RecommendationCache? = nil, revision: UInt64 = 0, expertMode: PFIEExpertMode = .launchMode, expertPack: ExpertKnowledgePack? = nil, stylistArm: StylistArm = .launch,
         betaProvider: MarqoBetaProvider? = nil, neuralPhotoURLs: [UUID: URL] = [:]) {
        self.wardrobe = wardrobe
        self.profiles = profiles
        self.wear = wear
        self.taste = taste
        self.cache = cache
        self.revision = revision
        self.stylistArm = stylistArm
        self.expertMode = expertMode
        self.expertPack = expertPack
        self.betaProvider = betaProvider
        self.neuralPhotoURLs = neuralPhotoURLs
    }

    private var pieces: [FashionPiece] { wardrobe.map { FashionPiece($0, profile: profiles[$0.id]) } }

    func recommend(_ request: RecommendationRequest) async -> RecommendationResult {
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        if UnifiedRuntime.enabled, let pack = expertPack ?? ExpertKnowledgePack.bundled {
            let bank = UnifiedRuntime.bank
            var vectors = [UUID: [Float]]()
            if bank != nil, let betaProvider {
                var warmupSlots = 6
                for item in wardrobe.sorted(by: { request.requiredIDs.contains($0.id) && !request.requiredIDs.contains($1.id) }) where item.isAvailable && !request.excludedIDs.contains(item.id)
                    && (request.poolIDs?.contains(item.id) ?? true) {
                    if Task.isCancelled { return .init(issue: .cancelled) }
                    guard let url = neuralPhotoURLs[item.id] else { continue }
                    if let vector = await betaProvider.cachedEmbedding(at: url) {
                        vectors[item.id] = vector
                    } else if warmupSlots > 0 {
                        warmupSlots -= 1
                        if case .prepared = await betaProvider.prepareCachedEmbedding(at: url, permitInference: true),
                           let vector = await betaProvider.cachedEmbedding(at: url) {
                            vectors[item.id] = vector
                        }
                    }
                }
            }
            let engine = UnifiedStylist(inventory: pieces, request: request, taste: taste, wear: wear,
                                        pack: pack, bank: bank, embeddings: vectors)
            let worker = Task.detached(priority: .userInitiated) { engine.run() }
            let run = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            #if WEARTHIS_UNIFIED
            Logger(subsystem: UnifiedRuntime.bundleID, category: "OutfitConstruction").notice(
                "candidates=\(run.generated.count, privacy: .public) selected=\(run.result.candidates.count, privacy: .public) embeddings=\(vectors.count, privacy: .public) visual=\(run.trace.visualExtensions, privacy: .public) hybrid=\(run.trace.hybridExtensions, privacy: .public)")
            #endif
            return run.result
        }
        let baseKey = request.fingerprint(revision: revision)
        let legacyKey = expertMode == .off ? baseKey : baseKey + ":" + expertMode.rawValue
        let fingerprint = stylistArm == .baseline ? legacyKey : legacyKey + ":pfie21:" + stylistArm.rawValue
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        let neural = NeuralAppRuntime.enabled
        #else
        let neural = false
        #endif
        if !neural, expertPack == nil, let result = await cache?.value(for: fingerprint), !Task.isCancelled { return result }
        var preparedRequest = request
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        if NeuralAppRuntime.expandedRankingEnabled, request.refinement == nil, !request.intentionalLayering,
           [.daily, .styleItem].contains(request.mode), (1...NeuralCandidatePool.maximum).contains(request.limit) {
            preparedRequest.neuralCandidateLimit = NeuralCandidatePool.maximum
        }
        #endif
        let searchRequest = preparedRequest
        let worker = Task.detached(priority: .userInitiated) { self.result(for: searchRequest) }
        var result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        if neural {
            result = await NeuralAppRuntime.shared.rank(result, request: request, wardrobe: wardrobe,
                                                       profiles: profiles, provider: betaProvider, photoURLs: neuralPhotoURLs, taste: taste)
        }
        #endif
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        result.inputFingerprint = neural ? fingerprint + ":neural-experimental" : fingerprint
        if !neural, expertPack == nil { await cache?.insert(result, for: fingerprint) }
        return result
    }

    func result(for request: RecommendationRequest) -> RecommendationResult {
        let wardrobePieces = pieces
        if stylistArm != .baseline, let pack = expertPack ?? ExpertKnowledgePack.bundled {
            return HolisticStylist(arm: stylistArm, pack: pack, request: request, inventory: wardrobePieces,
                                   taste: taste, wear: wear).run()
        }
        let academy = FashionFeatures.pfieEnabled ? (expertPack ?? ExpertKnowledgePack.bundled) : nil
        var result = FashionSearch(pieces: wardrobePieces, wear: wear, taste: taste,
                                   request: request, academyPack: academy).run()
        if !request.intentionalLayering, expertMode != .off, let pack = expertPack ?? ExpertKnowledgePack.bundled, !Task.isCancelled {
            result.expertShadow = PFIEExpertExperiment(pack: pack).run(expertMode, result: result, pieces: wardrobePieces, profiles: profiles, taste: taste, request: request)
        }
        return result
    }

    func guidedAlternatives(for current: OutfitSelection, request: RecommendationRequest) async -> [GuidedFashionAlternative] {
        await guidedReview(for: current, request: request).alternatives
    }

    func guidedReview(for current: OutfitSelection, request: RecommendationRequest) async -> GuidedFashionReview {
        guard FashionFeatures.pfieEnabled, FashionFeatures.guidedFashionAlternativesEnabled, !Task.isCancelled else { return .init() }
        let worker = Task.detached(priority: .userInitiated) {
            guard let pack = self.expertPack ?? ExpertKnowledgePack.bundled else { return GuidedFashionReview() }
            return PFIEExpertExperiment(pack: pack).guidedReview(current: current, wardrobe: self.pieces,
                                                                  taste: self.taste, request: request, wear: self.wear)
        }
        return await withTaskCancellationHandler {
            let result = await worker.value
            return Task.isCancelled ? .init() : result
        } onCancel: { worker.cancel() }
    }

    func suggestions(
        for occasion: Occasion,
        context: RecommendationContext? = nil,
        keeping keptIDs: Set<UUID> = [],
        changing previous: Outfit? = nil,
        avoiding recent: [Outfit] = [],
        excluding shown: Set<Set<UUID>> = [],
        preferring preferredIDs: Set<UUID> = [],
        limit: Int = 6
    ) -> [Outfit] {
        let context = context ?? RecommendationContext(day: .today, occasion: occasion, conditions: .init(allSeasons: true))
        return result(for: RecommendationRequest(
            context: context, requiredIDs: keptIDs, previous: previous, avoiding: recent,
            shown: shown, preferredIDs: preferredIDs, limit: limit
        )).candidates.map(\.outfit)
    }

    func repair(_ selection: OutfitSelection, context: RecommendationContext? = nil, avoiding recent: [Outfit] = []) -> OutfitSelection? {
        let available = selection.outfit.garments(in: wardrobe).filter(\.isAvailable)
        let preferred = Set(available.map(\.id))
        let kept = selection.keptIDs
        guard kept.isSubset(of: preferred) else { return nil }
        if selection.outfit.layering != nil {
            let context = context ?? RecommendationContext(day: .today, occasion: selection.outfit.occasion,
                                                           conditions: .init(allSeasons: true))
            return result(for: .init(context: context, requiredIDs: kept, avoiding: recent,
                                     preferredIDs: preferred, limit: 1, mode: .styleItem, intentionalLayering: true,
                                     wearStyleReference: selection.outfit))
                .candidates.first.map {
                    var repaired = $0.outfit
                    repaired.retainWearStyles(from: selection.outfit)
                    return OutfitSelection(outfit: repaired, keptIDs: kept)
                }
        }
        let base = context ?? RecommendationContext(day: .today, occasion: selection.outfit.occasion,
                                                     conditions: .init(allSeasons: true))
        return result(for: .init(context: base, requiredIDs: kept, avoiding: recent, preferredIDs: preferred,
                                 limit: 1, wearStyleReference: selection.outfit)).candidates.first.map {
            var repaired = $0.outfit
            repaired.retainWearStyles(from: selection.outfit)
            return OutfitSelection(outfit: repaired, keptIDs: kept)
        }
    }

    func replacements(for id: UUID, in selection: OutfitSelection, context: RecommendationContext? = nil) -> [Garment] {
        let current = pieces.filter { selection.outfit.pieces.contains($0.id) }
        guard !selection.keptIDs.contains(id), let piece = current.first(where: { $0.id == id }) else { return [] }
        let remaining = current.filter { $0.id != id }
        let context = context ?? RecommendationContext(day: .today, occasion: selection.outfit.occasion, conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: context, requiredIDs: selection.keptIDs,
                                            intentionalLayering: selection.outfit.layering != nil)
        let holisticPack = (stylistArm == .holistic || stylistArm == .full) ? (expertPack ?? ExpertKnowledgePack.bundled) : nil
        let intent = holisticPack.map { _ in StylingIntent(request: request, available: pieces.filter { $0.garment.isAvailable }, taste: taste) }
        return pieces.compactMap { candidate -> (FashionPiece, Double, Int, Bool)? in
            guard candidate.garment.isAvailable, !selection.outfit.pieces.contains(candidate.id),
                  FashionEligibility.allows(candidate, in: context) else { return nil }
            let outfit: [FashionPiece]
            if let layering = selection.outfit.layering {
                let placements = layering.map { $0.garmentID == id ? StyleLayering.Placement(garmentID: candidate.id, role: $0.role) : $0 }
                guard let arranged = StyleLayering.arranged(remaining + [candidate], placements: placements, context: context) else { return nil }
                outfit = arranged
            } else {
                guard candidate.role == piece.role, FashionTemplate.isComplete(remaining + [candidate]) else { return nil }
                outfit = remaining + [candidate]
            }
            // A replacement may not preserve an unavailable or strictly
            // ineligible companion merely because its own role is correct.
            guard outfit.allSatisfy({ $0.garment.isAvailable && FashionEligibility.allows($0, in: context) }) else { return nil }
            let quality = FashionScoring.quality(outfit, context: context)
            if let holisticPack, let intent {
                let assessment = StylistAssessment(outfit, quality: quality, intent: intent, request: request,
                                                   pack: holisticPack, critique: stylistArm == .full)
                let weight = taste.personalWeight(in: context)
                let personal = taste.preference(TasteFeatures(pieces: outfit, wearStyles: selection.outfit.activeWearStyles), in: context)
                let score = (0.85 - weight) * assessment.aesthetic + weight * personal + assessment.practical
                    - 0.025 * (1 - assessment.confidence)
                return (candidate, score, assessment.findings.count, quality.score >= request.minimumQuality)
            }
            return (candidate, quality.score - FashionScoring.seasonalPenalty(outfit, context: context), 0, true)
        }.sorted { first, second in
            if first.3 != second.3 { return first.3 }
            if first.2 != second.2 { return first.2 < second.2 }
            if first.1 != second.1 { return first.1 > second.1 }
            let order = first.0.garment.title.localizedCompare(second.0.garment.title)
            return order == .orderedSame ? first.0.id.uuidString < second.0.id.uuidString : order == .orderedAscending
        }.map { $0.0.garment }
    }

    func explain(_ outfit: Outfit, context: RecommendationContext, keeping: Set<UUID> = []) -> [FashionReason] {
        let pieces = outfit.garments(in: wardrobe).map { FashionPiece($0, profile: profiles[$0.id]) }
        let selected: [FashionPiece]
        if let layering = outfit.layering {
            guard let arranged = StyleLayering.arranged(pieces, placements: layering, context: context) else { return [] }
            selected = arranged
        } else {
            guard FashionTemplate.isComplete(pieces) else { return [] }
            selected = pieces
        }
        let quality = FashionScoring.quality(selected, context: context)
        var reasons = FashionScoring.reasons(selected, quality: quality, context: context)
        if quality.score < FashionRules.qualityFloor { reasons.insert(.limitedMatch, at: 0) }
        if !keeping.isEmpty, keeping.isSubset(of: outfit.pieces) { reasons.insert(.retainedSelection, at: 0) }
        if taste.personalWeight(in: context) > 0 {
            let estimate = taste.estimate(TasteFeatures(pieces: selected, wearStyles: outfit.activeWearStyles), in: context)
            if estimate.previousChoices { reasons.insert(.personalPreference, at: 0) }
            if estimate.conditionsFeedback { reasons.insert(.personalConditions, at: 0) }
        }
        if (stylistArm == .full || stylistArm == .holistic), let pack = expertPack ?? ExpertKnowledgePack.bundled {
            let request = RecommendationRequest(context: context, requiredIDs: keeping, intentionalLayering: outfit.layering != nil)
            let intent = StylingIntent(request: request, available: self.pieces.filter { $0.garment.isAvailable }, taste: taste)
            let assessment = StylistAssessment(selected, quality: quality, intent: intent, request: request,
                                               pack: pack, critique: stylistArm == .full)
            reasons.insert(contentsOf: assessment.reasons, at: 0)
        }
        return reasons
    }
}

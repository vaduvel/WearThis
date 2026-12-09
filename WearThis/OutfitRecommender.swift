import Foundation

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

    init(wardrobe: [Garment], profiles: [UUID: FashionImageProfile] = [:], wear: [WearRecord] = [], taste: TasteSnapshot = .empty,
         cache: RecommendationCache? = nil, revision: UInt64 = 0, expertMode: PFIEExpertMode = .launchMode, expertPack: ExpertKnowledgePack? = nil, stylistArm: StylistArm = .launch) {
        self.wardrobe = wardrobe
        self.profiles = profiles
        self.wear = wear
        self.taste = taste
        self.cache = cache
        self.revision = revision
        self.stylistArm = stylistArm
        self.expertMode = expertMode
        self.expertPack = expertPack
    }

    private var pieces: [FashionPiece] { wardrobe.map { FashionPiece($0, profile: profiles[$0.id]) } }

    func recommend(_ request: RecommendationRequest) async -> RecommendationResult {
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        let baseKey = request.fingerprint(revision: revision)
        let legacyKey = expertMode == .off ? baseKey : baseKey + ":" + expertMode.rawValue
        let fingerprint = stylistArm == .baseline ? legacyKey : legacyKey + ":pfie21:" + stylistArm.rawValue
        if expertPack == nil, let result = await cache?.value(for: fingerprint), !Task.isCancelled { return result }
        let worker = Task.detached(priority: .userInitiated) { self.result(for: request) }
        var result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        result.inputFingerprint = fingerprint
        if expertPack == nil { await cache?.insert(result, for: fingerprint) }
        return result
    }

    func result(for request: RecommendationRequest) -> RecommendationResult {
        let wardrobePieces = pieces
        if stylistArm != .baseline, let pack = expertPack ?? ExpertKnowledgePack.bundled {
            return HolisticStylist(arm: stylistArm, pack: pack, request: request, inventory: wardrobePieces,
                                   taste: taste, wear: wear).run()
        }
        var result = FashionSearch(pieces: wardrobePieces, wear: wear, taste: taste, request: request).run()
        if !request.intentionalLayering, expertMode != .off, let pack = expertPack ?? ExpertKnowledgePack.bundled, !Task.isCancelled {
            result.expertShadow = PFIEExpertExperiment(pack: pack).run(expertMode, result: result, pieces: wardrobePieces, profiles: profiles, taste: taste, request: request)
        }
        return result
    }

    func guidedAlternatives(for current: OutfitSelection, request: RecommendationRequest) async -> [GuidedFashionAlternative] {
        guard FashionFeatures.pfieEnabled, FashionFeatures.guidedFashionAlternativesEnabled, !Task.isCancelled else { return [] }
        let worker = Task.detached(priority: .userInitiated) {
            guard let pack = self.expertPack ?? ExpertKnowledgePack.bundled else { return [GuidedFashionAlternative]() }
            return PFIEExpertExperiment(pack: pack).guidedAlternatives(current: current, wardrobe: self.pieces,
                                                                      taste: self.taste, request: request)
        }
        return await withTaskCancellationHandler {
            let result = await worker.value
            return Task.isCancelled ? [] : result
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
                                     preferredIDs: preferred, limit: 1, mode: .styleItem, intentionalLayering: true))
                .candidates.first.map { OutfitSelection(outfit: $0.outfit, keptIDs: kept) }
        }
        return suggestions(
            for: selection.outfit.occasion, context: context, keeping: kept, avoiding: recent, preferring: preferred, limit: 1
        ).first.map { OutfitSelection(outfit: $0, keptIDs: kept) }
    }

    func replacements(for id: UUID, in selection: OutfitSelection, context: RecommendationContext? = nil) -> [Garment] {
        let current = pieces.filter { selection.outfit.pieces.contains($0.id) }
        guard !selection.keptIDs.contains(id), let piece = current.first(where: { $0.id == id }) else { return [] }
        let remaining = current.filter { $0.id != id }
        let context = context ?? RecommendationContext(day: .today, occasion: selection.outfit.occasion, conditions: .init(allSeasons: true))
        return pieces.compactMap { candidate -> (FashionPiece, Double)? in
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
            return (candidate, FashionScoring.quality(outfit, context: context).score - FashionScoring.seasonalPenalty(outfit, context: context))
        }.sorted { first, second in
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
            let estimate = taste.estimate(TasteFeatures(pieces: selected), in: context)
            if estimate.previousChoices { reasons.insert(.personalPreference, at: 0) }
            if estimate.conditionsFeedback { reasons.insert(.personalConditions, at: 0) }
        }
        if (stylistArm == .full || stylistArm == .holistic), let pack = expertPack ?? ExpertKnowledgePack.bundled,
           outfit.layering == nil {
            let request = RecommendationRequest(context: context, requiredIDs: keeping)
            let intent = StylingIntent(request: request, available: self.pieces.filter { $0.garment.isAvailable }, taste: taste)
            let assessment = StylistAssessment(selected, quality: quality, intent: intent, request: request,
                                               pack: pack, critique: stylistArm == .full)
            reasons.insert(contentsOf: assessment.reasons, at: 0)
        }
        return reasons
    }
}

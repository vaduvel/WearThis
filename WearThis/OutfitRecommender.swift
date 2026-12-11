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
    let enhancedPhotoURLs: [UUID: URL]
    let usesUnifiedStylist: Bool
    private let suppliedVectors: [UUID: [Float]]

    init(wardrobe: [Garment], profiles: [UUID: FashionImageProfile] = [:], wear: [WearRecord] = [], taste: TasteSnapshot = .empty,
         cache: RecommendationCache? = nil, revision: UInt64 = 0, expertMode: PFIEExpertMode = .launchMode, expertPack: ExpertKnowledgePack? = nil, stylistArm: StylistArm = .launch,
         betaProvider: MarqoBetaProvider? = nil, neuralPhotoURLs: [UUID: URL] = [:],
         usesUnifiedStylist: Bool = UnifiedRuntime.enabled, suppliedVectors: [UUID: [Float]] = [:],
         enhancedPhotoURLs: [UUID: URL] = [:]) {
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
        self.enhancedPhotoURLs = enhancedPhotoURLs
        self.usesUnifiedStylist = usesUnifiedStylist
        self.suppliedVectors = suppliedVectors
    }

    private var pieces: [FashionPiece] { wardrobe.map { FashionPiece($0, profile: profiles[$0.id]) } }

    private var unifiedPack: ExpertKnowledgePack? {
        expertPack ?? ExpertKnowledgePack.bundled
    }

    private func unifiedEngine(for request: RecommendationRequest, pack: ExpertKnowledgePack,
                               vectors: [UUID: [Float]] = [:]) -> UnifiedStylist {
        UnifiedStylist(inventory: pieces, request: request, taste: taste, wear: wear,
                       pack: pack, bank: UnifiedRuntime.bank, embeddings: vectors)
    }

    private func unifiedInventory(for request: RecommendationRequest) -> [Garment] {
        wardrobe.filter { $0.isAvailable && !request.excludedIDs.contains($0.id) && (request.poolIDs?.contains($0.id) ?? true) }
    }

    private func cachedVectors(for request: RecommendationRequest) -> [UUID: [Float]] {
        let cached = betaProvider?.persistedUnifiedVectors(for: unifiedInventory(for: request), urls: neuralPhotoURLs) ?? [:]
        return cached.merging(suppliedVectors) { _, supplied in supplied }
    }

    private func unifiedStatus(for request: RecommendationRequest, pack: ExpertKnowledgePack?,
                               vectors: [UUID: [Float]]) -> UnifiedRunStatus {
        let photos = unifiedInventory(for: request).filter { $0.photoID != nil }
        return .init(rulesAvailable: pack != nil, academyAvailable: pack?.academy != nil,
                     checkpointAvailable: UnifiedRuntime.bank != nil,
                     analyzedPhotos: photos.count { vectors[$0.id].map(MarqoLocalEmbeddingCache.isValid) == true },
                     wardrobePhotos: photos.count)
    }

    func neutralSearch(wardrobe: [Garment], profiles: [UUID: FashionImageProfile],
                       visualVectors: [UUID: [Float]] = [:]) -> OutfitRecommender {
        OutfitRecommender(wardrobe: wardrobe, profiles: profiles, expertMode: expertMode, expertPack: expertPack,
                          stylistArm: stylistArm, betaProvider: betaProvider, neuralPhotoURLs: neuralPhotoURLs,
                          usesUnifiedStylist: usesUnifiedStylist, suppliedVectors: suppliedVectors.merging(visualVectors) { _, recent in recent },
                          enhancedPhotoURLs: enhancedPhotoURLs)
    }

    func recommend(_ request: RecommendationRequest) async -> RecommendationResult {
        await recommend(request, including: [])
    }

    private func recommend(_ request: RecommendationRequest, including alternatives: [Outfit]) async -> RecommendationResult {
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        if usesUnifiedStylist {
            guard let pack = unifiedPack else {
                return .init(issue: .stylistUnavailable, unifiedStatus: unifiedStatus(for: request, pack: nil, vectors: [:]))
            }
            var vectors = suppliedVectors
            if UnifiedRuntime.bank != nil, let betaProvider {
                var warmupSlots = 6
                for item in unifiedInventory(for: request).sorted(by: { request.requiredIDs.contains($0.id) && !request.requiredIDs.contains($1.id) }) where vectors[item.id] == nil {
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
            let authorization = UnifiedRuntime.enabled ? WearThisEnhancedSettings.snapshot(styling: true) : nil
            let requestedCloud = UnifiedRuntime.enabled && WearThisEnhancedSettings.hasStylingConsent
            let vectorIDs = vectors.keys.map(\.uuidString).sorted().joined(separator: ",")
            let fingerprint = "unified-" + request.fingerprint(revision: revision) + "-" + vectorIDs
                + "-" + (authorization?.generation.uuidString ?? (requestedCloud ? "cloud-unavailable" : "local"))
            let canCache = expertPack == nil && suppliedVectors.isEmpty && alternatives.isEmpty
            if canCache, let cached = await cache?.value(for: fingerprint), !Task.isCancelled {
                if let authorization {
                    if WearThisEnhancedSettings.isCurrent(authorization, projectID: authorization.primary.projectID, styling: true) {
                        return cached
                    }
                } else {
                    return cached
                }
            }
            let engine = unifiedEngine(for: request, pack: pack, vectors: vectors)
            let worker = Task.detached(priority: .userInitiated) { engine.run() }
            let run = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            #if WEARTHIS_UNIFIED
            Logger(subsystem: UnifiedRuntime.bundleID, category: "OutfitConstruction").notice(
                "candidates=\(run.generated.count, privacy: .public) selected=\(run.result.candidates.count, privacy: .public) embeddings=\(vectors.count, privacy: .public) visual=\(run.trace.visualExtensions, privacy: .public) hybrid=\(run.trace.hybridExtensions, privacy: .public) academyRecipes=\(pack.academy?.recipes.count ?? 0, privacy: .public) academyRated=\(run.trace.academyRecipesRated, privacy: .public) academyEditsRated=\(run.trace.academyCorrectionsRated, privacy: .public)")
            #endif
            guard !Task.isCancelled else { return .init(issue: .cancelled) }
            var result = run.result
            result.unifiedStatus = unifiedStatus(for: request, pack: pack, vectors: vectors)
            result.inputFingerprint = fingerprint
            if let authorization {
                let ranking = await enhancedRanking(for: request, engine: engine, local: run.generated,
                                                    alternatives: alternatives, key: fingerprint, authorization: authorization)
                guard !Task.isCancelled else { return .init(issue: .cancelled) }
                if let ranking, WearThisEnhancedSettings.isCurrent(authorization,
                    projectID: authorization.primary.projectID, styling: true) {
                    let selected = engine.selectFromRanking(ranking).map(engine.presentation)
                    if let first = selected.first {
                        result.candidates = selected
                        result.issue = nil
                        result.unifiedStatus?.comparedFinalists = first.comparedByGemini
                        result.unifiedStatus?.advice = first.isGeminiAssisted
                            ? .gemini : .localFallback("Unified a selectat varianta locală")
                    }
                } else {
                    result.unifiedStatus?.advice = .localFallback("Gemini nu a răspuns în această cerere")
                }
            } else if requestedCloud {
                result.unifiedStatus?.advice = .localFallback("Gemini indisponibil")
            }
            if canCache {
                if requestedCloud, result.unifiedStatus?.advice != .gemini {
                    await cache?.insert(result, for: fingerprint, lifetime: 30)
                } else if result.issue == nil {
                    await cache?.insert(result, for: fingerprint)
                }
            }
            return result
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

    private func enhancedRanking(for request: RecommendationRequest, engine: UnifiedStylist, local: [UnifiedStylist.Reviewed],
                                 alternatives: [Outfit], key: String,
                                 authorization: WearThisEnhancedSettings.Authorization) async -> [UnifiedStylist.Reviewed]? {
        guard request.limit > 0, request.operationLimit > 0 else { return nil }
        let service = WearThisEnhancedImport.service(authorization, styling: true)
        let pieces = self.pieces
        let photos = enhancedPhotoURLs
        let preparation = Task.detached(priority: .userInitiated) {
            GeminiStylingInventory(pieces: pieces, request: request, photoURLs: photos, taste: taste)
        }
        guard let inventory = await withTaskCancellationHandler(operation: { await preparation.value },
                                                               onCancel: { preparation.cancel() }),
              !Task.isCancelled,
              WearThisEnhancedSettings.isCurrent(authorization, projectID: authorization.primary.projectID, styling: true),
              let reply = await WearThisEnhancedStylingRequests.shared.send(inventory.input, key: key,
                  authorization: authorization, service: service), let proposals = reply.proposals,
              !Task.isCancelled, WearThisEnhancedSettings.isCurrent(authorization,
                projectID: authorization.primary.projectID, styling: true) else { return nil }
        let previews = alternatives.compactMap { outfit in placedPieces(for: outfit).map { ($0, outfit.activeWearStyles) } }
        let ranked = Self.rankEnhanced(proposals, inventory: inventory, engine: engine,
                                       local: local + engine.evaluateExisting(previews))
        let finalists = engine.visualFinalists(in: ranked, limit: GeminiOutfitComparison.maximum)
        guard finalists.count >= 2 else { return ranked }
        let photosTask = Task.detached(priority: .userInitiated) {
            GeminiOutfitComparison(finalists, request: request, photoURLs: photos, taste: taste)
        }
        guard let comparison = await withTaskCancellationHandler(operation: { await photosTask.value },
                                                                onCancel: { photosTask.cancel() }),
              !Task.isCancelled, WearThisEnhancedSettings.isCurrent(authorization,
                projectID: authorization.primary.projectID, styling: true),
              let response = await WearThisEnhancedStylingRequests.shared.compare(comparison, key: key,
                authorization: authorization, service: service),
              !Task.isCancelled, WearThisEnhancedSettings.isCurrent(authorization,
                projectID: authorization.primary.projectID, styling: true),
              let order = comparison.resolve(response) else { return ranked }
        return Self.applyVisualOrder(order, to: ranked, engine: engine)
    }

    static func rankEnhanced(_ proposals: [GeminiOutfitReply.Proposal], inventory: GeminiStylingInventory,
                             engine: UnifiedStylist, local: [UnifiedStylist.Reviewed]) -> [UnifiedStylist.Reviewed] {
        let candidates = engine.evaluateExisting(proposals.prefix(8).compactMap(inventory.resolve)).map { review in
            var result = review
            result.result.usesGemini = true
            return result
        }
        return engine.rankReviews(local + candidates)
    }

    static func applyVisualOrder(_ order: [Set<UUID>], to ranked: [UnifiedStylist.Reviewed],
                                 engine: UnifiedStylist) -> [UnifiedStylist.Reviewed] {
        guard (2...GeminiOutfitComparison.maximum).contains(order.count) else { return ranked }
        let finalists = engine.visualFinalists(in: ranked, limit: order.count)
        let byOutfit = Dictionary(uniqueKeysWithValues: finalists.map { ($0.result.outfit.pieces, $0) })
        guard order.count == byOutfit.count, Set(order) == Set(byOutfit.keys) else { return ranked }
        let reviewed = order.compactMap { ids -> UnifiedStylist.Reviewed? in
            guard var row = byOutfit[ids] else { return nil }
            row.result.comparedByGemini = true
            return row
        }
        return reviewed + ranked.dropFirst(order.count)
    }

    func result(for request: RecommendationRequest) -> RecommendationResult {
        if usesUnifiedStylist {
            guard let pack = unifiedPack else {
                return .init(issue: .stylistUnavailable, unifiedStatus: unifiedStatus(for: request, pack: nil, vectors: [:]))
            }
            let vectors = cachedVectors(for: request)
            var result = unifiedEngine(for: request, pack: pack, vectors: vectors).run().result
            result.unifiedStatus = unifiedStatus(for: request, pack: pack, vectors: vectors)
            return result
        }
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
        guard FashionFeatures.pfieEnabled, FashionFeatures.guidedFashionAlternativesEnabled,
              request.limit > 0, !Task.isCancelled else { return .init() }
        let worker = Task.detached(priority: .userInitiated) {
            if !self.usesUnifiedStylist {
                guard let pack = self.expertPack ?? ExpertKnowledgePack.bundled else { return GuidedFashionReview() }
                return PFIEExpertExperiment(pack: pack).guidedReview(current: current, wardrobe: self.pieces,
                                                                     taste: self.taste, request: request, wear: self.wear)
            }
            guard let unifiedPack = self.unifiedPack else { return GuidedFashionReview() }
            var preview = request
            preview.requiredIDs.formUnion(current.keptIDs)
            preview.wearStyleReference = current.outfit
            preview.shown.insert(current.outfit.pieces)
            preview.intentionalLayering = preview.intentionalLayering || current.outfit.requiresLayer(inUnified: true)

            let critic = PFIEExpertExperiment(pack: unifiedPack)
            let engine = self.unifiedEngine(for: preview, pack: unifiedPack, vectors: self.cachedVectors(for: preview))
            let run = engine.run()
            let recipeTitles = Dictionary(uniqueKeysWithValues: (unifiedPack.academy?.recipes ?? []).map { ($0.id, $0.title) })
            let selectedRows = engine.selectedReviews(run.generated)
            var combinations: [(UnifiedStylist.Reviewed, GuidedFashionAlternative.Source, String)] = selectedRows.map { row in
                if let id = row.source, let title = recipeTitles[id] {
                    return (row, .recipe(id: id, title: title), "Formulă Academy adaptată la piesele disponibile.")
                }
                return (row, .construction, row.result.reasons.first?.title ?? "Alternativă pentru condițiile alese.")
            }
            var actions: [GuidedFashionAlternative] = []
            var findings: [ExpertDiagnostic] = []
            if let original = self.placedPieces(for: current.outfit) {
                findings = critic.diagnostics(original, request: preview, mode: .verifiedOntologyShadow,
                                             wearStyles: current.outfit.activeWearStyles).filter { $0.state == .hit }
                let originalCandidate = self.unifiedAssessment(of: current.outfit, context: preview.context,
                                                                keeping: current.keptIDs)
                if originalCandidate?.limited == false {
                    actions = critic.stylingAlternatives(current.outfit, original: original, wear: self.wear,
                                                        request: preview, limit: min(2, preview.limit))
                }
                let available = self.pieces.filter { $0.garment.isAvailable }.sorted { $0.garment.title < $1.garment.title }
                var edits = 0
                critic.academyEdits(from: original, available: available, request: preview,
                                    requiresWeatherEvidenceForLayer: false, canContinue: { edits < 25 }) { items, _, _ in
                    guard edits < 25 else { return }
                    edits += 1
                    guard let row = engine.reviewExisting([items]).first, row.verdict.isEligible else { return }
                    let revised = critic.diagnostics(row.pieces, request: preview, mode: .verifiedOntologyShadow,
                                                     wearStyles: row.result.outfit.activeWearStyles)
                    let resolved = findings.map(\.id).filter { id in revised.contains { $0.id == id && $0.state == .noHit } }
                    guard originalCandidate.map({ row.result.compareStyle(to: $0) != .orderedDescending }) ?? true
                            || !resolved.isEmpty && !row.verdict.hasPracticalCompromise else { return }
                    combinations.append((row, .refinement(resolved),
                                         "Corecție Academy pentru ținuta curentă, cu piesele păstrate."))
                }
            }
            combinations.sort {
                let order = $0.0.result.compareStyle(to: $1.0.result)
                if order != .orderedSame { return order == .orderedAscending }
                if $0.0.result.id != $1.0.result.id { return $0.0.result.id < $1.0.result.id }
                return $0.1 != .construction && $1.1 == .construction
            }
            var eligible = Set(engine.rankReviews(combinations.map { $0.0 }).map { $0.result.outfit.pieces })
            let alternatives = actions + combinations.compactMap { row, source, explanation in
                guard eligible.remove(row.result.outfit.pieces) != nil else { return nil }
                return .init(outfit: row.result.outfit, source: source, explanation: explanation)
            }
            return GuidedFashionReview(findings: findings, alternatives: Array(alternatives.prefix(min(3, request.limit))))
        }
        var review = await withTaskCancellationHandler {
            let result = await worker.value
            return Task.isCancelled ? .init() : result
        } onCancel: { worker.cancel() }
        guard usesUnifiedStylist, WearThisEnhancedSettings.hasStylingConsent, !Task.isCancelled else { return review }
        var preview = request
        preview.requiredIDs.formUnion(current.keptIDs)
        preview.wearStyleReference = current.outfit
        preview.shown.insert(current.outfit.pieces)
        preview.intentionalLayering = preview.intentionalLayering || current.outfit.requiresLayer(inUnified: true)
        let actions = review.alternatives.filter { $0.outfit.pieces == current.outfit.pieces }
        let combinations = review.alternatives.filter { $0.outfit.pieces != current.outfit.pieces }
        let advice = await recommend(preview, including: combinations.map(\.outfit))
        guard !Task.isCancelled, advice.candidates.contains(where: \.isGeminiAssisted) else { return review }
        let options = advice.candidates.map { candidate in
            combinations.first { $0.id == candidate.outfit.stylingIdentity }
                ?? GuidedFashionAlternative(outfit: candidate.outfit, source: candidate.usesGemini ? .gemini : .construction,
                                             explanation: candidate.reasons.first?.title ?? "Alternativă pentru condițiile alese.")
        }
        review.alternatives = Array((actions + options).prefix(min(3, request.limit)))
        return review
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
        guard let request = repairRequest(selection, context: context, avoiding: recent) else { return nil }
        return result(for: request).candidates.first.map { Self.repaired($0.outfit, original: selection) }
    }

    func recommendRepair(_ selection: OutfitSelection, context: RecommendationContext?, avoiding recent: [Outfit]) async -> RecommendationResult {
        guard let request = repairRequest(selection, context: context, avoiding: recent) else { return .init(issue: .lockedItemUnavailable) }
        return await recommend(request)
    }

    private func repairRequest(_ selection: OutfitSelection, context: RecommendationContext?, avoiding recent: [Outfit]) -> RecommendationRequest? {
        let available = selection.outfit.garments(in: wardrobe).filter(\.isAvailable)
        let preferred = Set(available.map(\.id))
        let kept = selection.keptIDs
        guard kept.isSubset(of: preferred) else { return nil }
        let base = context ?? RecommendationContext(day: .today, occasion: selection.outfit.occasion,
                                                     conditions: .init(allSeasons: true))
        let layered = selection.outfit.requiresLayer(inUnified: usesUnifiedStylist)
        return .init(context: base, requiredIDs: kept, avoiding: recent, preferredIDs: preferred,
                     limit: 1, mode: layered ? .styleItem : .daily, intentionalLayering: layered, wearStyleReference: selection.outfit)
    }

    static func repaired(_ proposal: Outfit, original: OutfitSelection) -> OutfitSelection {
        var outfit = proposal
        outfit.retainWearStyles(from: original.outfit)
        return OutfitSelection(outfit: outfit, keptIDs: original.keptIDs)
    }

    func recommendReplacement(for id: UUID, in selection: OutfitSelection, context: RecommendationContext?) async -> UUID? {
        guard usesUnifiedStylist, WearThisEnhancedSettings.hasStylingConsent else { return nil }
        let substitutes = Set(replacements(for: id, in: selection, context: context).map(\.id))
        guard !substitutes.isEmpty else { return nil }
        let retained = selection.outfit.pieces.subtracting([id])
        let context = context ?? .init(day: .today, occasion: selection.outfit.occasion, conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: context, requiredIDs: retained, excludedIDs: [id],
                                            poolIDs: retained.union(substitutes), limit: 3, mode: .styleItem,
                                            intentionalLayering: selection.outfit.requiresLayer(inUnified: true),
                                            wearStyleReference: selection.outfit)
        let result = await recommend(request)
        guard result.candidates.contains(where: \.isGeminiAssisted) else { return nil }
        for candidate in result.candidates where candidate.outfit.pieces.count == selection.outfit.pieces.count {
            guard let replacement = candidate.outfit.pieces.subtracting(retained).first, substitutes.contains(replacement),
                  candidate.outfit.activeWearStyles[replacement] == nil else { continue }
            if let original = selection.outfit.layering {
                let expected = original.map { $0.garmentID == id ? StyleLayering.Placement(garmentID: replacement, role: $0.role) : $0 }
                let updated = candidate.outfit.layering ?? []
                guard Set(expected) == Set(updated),
                      expected.filter({ $0.role == .midLayer }).map(\.garmentID) ==
                      updated.filter({ $0.role == .midLayer }).map(\.garmentID) else { continue }
            }
            return replacement
        }
        return nil
    }

    func replacements(for id: UUID, in selection: OutfitSelection, context: RecommendationContext? = nil) -> [Garment] {
        let current = pieces.filter { selection.outfit.pieces.contains($0.id) }
        guard !selection.keptIDs.contains(id), let piece = current.first(where: { $0.id == id }) else { return [] }
        let remaining = current.filter { $0.id != id }
        let context = context ?? RecommendationContext(day: .today, occasion: selection.outfit.occasion, conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: context, requiredIDs: selection.keptIDs,
                                            intentionalLayering: selection.outfit.requiresLayer(inUnified: usesUnifiedStylist))
        if usesUnifiedStylist {
            guard let pack = unifiedPack else { return [] }
            var replacementRequest = request
            replacementRequest.requiredIDs.formUnion(remaining.map(\.id))
            replacementRequest.excludedIDs.insert(id)
            replacementRequest.wearStyleReference = selection.outfit
            let candidateSets = pieces.compactMap { candidate -> [FashionPiece]? in
                guard !selection.outfit.pieces.contains(candidate.id) else { return nil }
                if let layering = selection.outfit.layering {
                    let placements = layering.map { $0.garmentID == id ? StyleLayering.Placement(garmentID: candidate.id, role: $0.role) : $0 }
                    let items = remaining + [candidate]
                    guard StyleLayering.arranged(items, placements: placements) != nil else { return nil }
                    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
                    return placements.compactMap { byID[$0.garmentID]?.withRole($0.role) }
                }
                return candidate.role == piece.role ? remaining + [candidate] : nil
            }
            let engine = unifiedEngine(for: replacementRequest, pack: pack)
            return engine.rankReviews(engine.reviewExisting(candidateSets)).compactMap { row in
                row.pieces.first { !selection.outfit.pieces.contains($0.id) }?.garment
            }
        }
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

    private func placedPieces(for outfit: Outfit) -> [FashionPiece]? {
        let items = pieces.filter { outfit.pieces.contains($0.id) }
        guard items.count == outfit.pieces.count else { return nil }
        if let layers = outfit.layering {
            guard StyleLayering.arranged(items, placements: layers) != nil else { return nil }
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            return layers.compactMap { byID[$0.garmentID]?.withRole($0.role) }
        }
        return FashionTemplate.isComplete(items) ? items : nil
    }

    func unifiedAssessment(of outfit: Outfit, context: RecommendationContext, keeping: Set<UUID> = []) -> OutfitCandidate? {
        guard usesUnifiedStylist, let pack = unifiedPack, let selected = placedPieces(for: outfit) else { return nil }
        var context = context
        context.occasion = context.occasion ?? outfit.occasion
        let request = RecommendationRequest(context: context, requiredIDs: keeping,
                                            intentionalLayering: outfit.requiresLayer(inUnified: true), wearStyleReference: outfit)
        let engine = unifiedEngine(for: request, pack: pack)
        return engine.reviewExisting([selected], includingConflicts: true).first.map(engine.presentation)
    }

    func contextualIssue(for selection: OutfitSelection, in context: RecommendationContext) -> RecommendationIssue? {
        guard usesUnifiedStylist else { return nil }
        guard unifiedPack != nil else { return .stylistUnavailable }
        guard let verdict = unifiedAssessment(of: selection.outfit, context: context, keeping: selection.keptIDs)?.unifiedVerdict
        else { return .weatherOrActivityConflict }
        guard !verdict.isEligible else { return nil }
        let conflicts = verdict.evidence.conflicts
        if let layer = conflicts.compactMap(StyleLayering.UnverifiedFit.init(rawValue:)).first {
            return .layerFitUnconfirmed(layer)
        }
        if conflicts.contains("exposedFootInWeather") || conflicts.contains("lightFootwearInCold") {
            return .weatherFootwear(unknown: false)
        }
        if verdict.evidence.unknown.contains("coldFootwear") { return .weatherFootwear(unknown: true) }
        if conflicts.contains("missingColdLayer") { return .weatherOuterwear }
        if conflicts.contains("strictDressCode") { return .strictConstraintConflict }
        if conflicts.contains("strictSeason"), let season = context.requiredSeason { return .strictSeasonConflict(season) }
        return .weatherOrActivityConflict
    }

    func explain(_ outfit: Outfit, context: RecommendationContext, keeping: Set<UUID> = []) -> [FashionReason] {
        if usesUnifiedStylist {
            guard unifiedPack != nil else { return [.limitedMatch, .stylingCompromise(RecommendationIssue.stylistUnavailable.title)] }
            return unifiedAssessment(of: outfit, context: context, keeping: keeping)?.reasons
                ?? [.limitedMatch, .stylingCompromise("Verifică piesele disponibile și ordinea straturilor acestei ținute.")]
        }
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

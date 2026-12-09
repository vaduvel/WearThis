import Foundation

struct GarmentPhotoAssessment: Codable, Sendable {
    let evidence: GarmentVisualEvidence
    let scores: [SemanticPrototypeScore]
    let palette: [FashionSwatch]
    let paletteEstimated: Bool
    var history = GarmentCorrectionHistory()
    var correctionPredictions = FashionFeatures.importCorrectionPredictionsEnabled
    var modelFailed = false
    /// Raw ranks stay separate from the legacy classifier and persisted evidence.
    var betaObservation: MarqoBetaObservation? = nil
    var betaPipeline = false

    var usesBetaPipeline: Bool { betaPipeline || betaObservation != nil }

    var betaCategoryAlternatives: [GarmentCategory] {
        betaAlternatives(.category).compactMap { GarmentCategory(rawValue: $0) }
    }

    func betaSubtypeAlternatives(for category: GarmentCategory) -> [FashionSubtype] {
        betaAlternatives(.subtype, category: category).compactMap { FashionSubtype(rawValue: $0) }
    }

    var betaRawColorAlternatives: [GarmentColor] {
        betaAlternatives(.color).compactMap { GarmentColor(rawValue: $0) }
    }

    private func betaAlternatives(_ field: GarmentAttribute, category: GarmentCategory? = nil) -> [String] {
        Array(betaRanks(field, category: category).prefix(3).map(\.label))
    }

    private func betaRanks(_ field: GarmentAttribute, category: GarmentCategory? = nil) -> [SemanticPrototypeScore] {
        guard let betaObservation else { return [] }
        let bank = field == .color ? betaObservation.semanticColorScores : betaObservation.recognitionScores
        let valid = bank.filter { score in
            guard score.group == field.rawValue, score.score.isFinite, abs(score.score) <= 1.001 else { return false }
            if field == .color { return GarmentColor(rawValue: score.label).map { $0 != .other } ?? false }
            return GarmentCorrectionEngine.isValid(score.label, for: field, category: category)
        }
        let ranked = valid.sorted { a, b in a.score == b.score ? a.label < b.label : a.score > b.score }
        var seen = Set<String>()
        return ranked.filter { seen.insert($0.label).inserted }
    }

    private func betaProposal(_ field: GarmentAttribute, category: GarmentCategory? = nil) -> GarmentAttributeProposal? {
        guard let observed = betaObservation,
              let top = betaRanks(field, category: category).first, top.score > 0 else { return nil }
        return .init(value: top.label, source: .visionModel, photoRevision: evidence.photoRevision,
                     modelVersion: observed.modelRevision, categoryScope: category)
    }

    /// Margin is a review flag, not a measured probability or an auto-save policy.
    /// Tentative top candidates remain visible/editable; a batch never silently saves a review-flagged row.
    func betaReviewFields(for category: GarmentCategory?) -> Set<GarmentAttribute> {
        guard usesBetaPipeline else { return [] }
        let supportedSubtype = category.map { !FashionSubtype.importOptions(for: $0).isEmpty } ?? false
        let fields: [GarmentAttribute] = supportedSubtype ? [.category, .color, .subtype] : [.category, .color]
        return Set(fields.filter { field in
            let ranks = betaRanks(field, category: field == .subtype ? category : nil)
            guard ranks.count >= 2, ranks[0].score > 0 else { return true }
            return ranks[0].score - ranks[1].score < 0.015
        })
    }

    var hasClassification: Bool {
        usesBetaPipeline ? categoryProposal != nil : scores.contains { $0.group == "category" }
    }

    private static let minimumScore = 0.16
    private static let minimumMargin = 0.03

    var categories: [GarmentCategory] {
        if usesBetaPipeline { return betaCategoryAlternatives }
        return Array(ranking(.category).filter { $0.score >= Self.minimumScore }.prefix(3).compactMap { GarmentCategory(rawValue: $0.label) })
    }

    func subtypes(for category: GarmentCategory) -> [FashionSubtype] {
        if usesBetaPipeline { return betaSubtypeAlternatives(for: category) }
        return Array(ranking(.subtype, category: category).filter { $0.score >= Self.minimumScore }.prefix(3).compactMap { FashionSubtype(rawValue: $0.label) })
    }

    var categoryProposal: GarmentAttributeProposal? {
        classification(.category)
    }

    func metadata(for category: GarmentCategory?, confirmedSubtype: FashionSubtype?) -> [GarmentAttribute: GarmentAttributeProposal] {
        var result: [GarmentAttribute: GarmentAttributeProposal] = [:]
        func add(_ field: GarmentAttribute, _ value: String?, _ source: GarmentAttributeSource) {
            guard let value else { return }
            result[field] = proposal(value, source: source)
        }
        if let colors = FashionColor.photoColors(from: palette, estimated: paletteEstimated) {
            add(.color, colors.primary.rawValue, .colorAnalysis)
            if !paletteEstimated {
                add(.secondaryColors, Garment.encode(colors.secondary), .colorAnalysis)
            }
        }
        if usesBetaPipeline {
            if let semantic = betaProposal(.color) {
                // Agreement does not need to discard the actual color measurement.
                // Disagreement retains the existing review policy; no calibration claim.
                if paletteEstimated || result[.color]?.value != semantic.value {
                    result[.color] = semantic
                }
            }
        } else {
            let hints = FashionSemanticPolicy.hints(from: scores, category: category ?? .unknown)
            add(.pattern, hints.pattern?.rawValue, .visionModel)
            add(.styles, Garment.encode(hints.styles), .visionModel)
            add(.formality, hints.formality?.rawValue, .visionModel)
        }
        let subtype = category.flatMap { classification(.subtype, category: $0) }
        result[.subtype] = subtype
        if let known = confirmedSubtype ?? subtype.flatMap({ FashionSubtype(rawValue: $0.value) }) {
            add(.name, known.definition.title, .ruleInference)
            add(.warmth, known.definition.warmth.map(String.init), .ruleInference)
            if known.definition.seasonHint != WearSeason.all {
                add(.seasons, Garment.encode(known.definition.seasonHint), .ruleInference)
            }
        }
        return result
    }

    private func classification(_ field: GarmentAttribute, category: GarmentCategory? = nil) -> GarmentAttributeProposal? {
        if usesBetaPipeline { return betaProposal(field, category: category) }
        let original = ranking(field, category: category, allowCorrection: false)
        let ranked = ranking(field, category: category)
        guard let label = Self.decisiveLabel(ranked) else { return nil }
        let source: GarmentAttributeSource = label == Self.decisiveLabel(original) ? .visionModel : .localCorrectionModel
        var suggestion = proposal(label, source: source)
        suggestion.categoryScope = category
        return suggestion
    }

    static func decisiveLabel(_ ranked: [SemanticPrototypeScore]) -> String? {
        guard ranked.count >= 2, ranked[0].score >= minimumScore, ranked[0].score - ranked[1].score >= minimumMargin else { return nil }
        return ranked[0].label
    }

    func ranking(_ field: GarmentAttribute, category: GarmentCategory? = nil,
                         allowCorrection: Bool = true) -> [SemanticPrototypeScore] {
        var eligible = scores.filter {
            $0.group == field.rawValue && $0.score.isFinite
                && GarmentCorrectionEngine.isValid($0.label, for: field, category: category)
        }
        if correctionPredictions && allowCorrection {
            eligible = GarmentCorrectionEngine.adjusted(eligible, query: evidence, attribute: field,
                                                       category: category, history: history)
        }
        return eligible.sorted { a, b in a.score == b.score ? a.label < b.label : a.score > b.score }
    }

    private func proposal(_ value: String, source: GarmentAttributeSource) -> GarmentAttributeProposal {
        let semantic = source == .visionModel || source == .localCorrectionModel
        return .init(value: value, source: source, photoRevision: evidence.photoRevision,
                     modelVersion: semantic ? evidence.modelVersion : nil)
    }
}

struct GarmentPhotoAnalysis: Sendable {
    let provider: FashionCLIPProvider
    let betaProvider: MarqoBetaProvider?

    init(provider: FashionCLIPProvider, betaProvider: MarqoBetaProvider? = nil) {
        self.provider = provider
        self.betaProvider = betaProvider
    }

    func assess(at url: URL, revision: UUID, digest: String, palette: [FashionSwatch], estimated: Bool,
                cached: GarmentVisualEvidence?, history: GarmentCorrectionHistory) async -> GarmentPhotoAssessment {
        if let betaProvider {
            // Do not feed a 768-D observation into the legacy 512-D acceptance
            // thresholds or leave a persisted recognition trace. Measured colors
            // continue through the existing independent palette policy.
            let beta = await betaProvider.observe(at: url)
            return .init(evidence: .init(photoRevision: revision, digest: digest, vector: nil), scores: [],
                         palette: palette, paletteEstimated: estimated, history: history,
                         correctionPredictions: false, modelFailed: beta == nil && !Task.isCancelled,
                         betaObservation: beta, betaPipeline: true)
        }
        let configured = await provider.isConfigured
        #if DEBUG
        let started = ContinuousClock.now
        #endif
        var evidence = GarmentVisualEvidence(photoRevision: revision, digest: digest, vector: nil)
        var scores: [SemanticPrototypeScore] = []
        if let cached, cached.photoRevision == revision, cached.digest == digest,
           let priorScores = await provider.rank(cached) {
            evidence = cached
            scores = priorScores
        } else if let observation = await provider.observe(at: url) {
            evidence = .init(photoRevision: revision, digest: digest, vector: observation.vector)
            scores = observation.scores
        }
        #if DEBUG
        if await SmartImportQA.active, !scores.isEmpty {
            await SmartImportQA.inference(started.duration(to: .now), usedCache: evidence == cached)
        }
        #endif
        return .init(evidence: evidence, scores: scores, palette: palette, paletteEstimated: estimated,
                     history: history, modelFailed: configured && scores.isEmpty && !Task.isCancelled)
    }
}

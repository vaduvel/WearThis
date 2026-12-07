import Foundation

struct GarmentPhotoAssessment: Sendable {
    let evidence: GarmentVisualEvidence
    let scores: [SemanticPrototypeScore]
    let palette: [FashionSwatch]
    let paletteEstimated: Bool
    var history = GarmentCorrectionHistory()
    var correctionPredictions = FashionFeatures.importCorrectionPredictionsEnabled
    var modelFailed = false

    var hasClassification: Bool { scores.contains { $0.group == "category" } }

    private static let minimumScore = 0.16
    private static let minimumMargin = 0.03

    var categories: [GarmentCategory] {
        Array(ranking(.category).filter { $0.score >= Self.minimumScore }.prefix(3).compactMap { GarmentCategory(rawValue: $0.label) })
    }

    func subtypes(for category: GarmentCategory) -> [FashionSubtype] {
        Array(ranking(.subtype, category: category).filter { $0.score >= Self.minimumScore }.prefix(3).compactMap { FashionSubtype(rawValue: $0.label) })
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
        let coverage = FashionColor.labelCoverage(palette)
        if let lead = coverage.first, lead.color != .other {
            add(.color, lead.color.rawValue, .colorAnalysis)
            if !paletteEstimated {
                let accents = Set(coverage.dropFirst().filter {
                    $0.fraction >= 0.12 && $0.color != .other
                }.prefix(3).map(\.color))
                add(.secondaryColors, Garment.encode(accents), .colorAnalysis)
            }
        }
        let hints = FashionSemanticPolicy.hints(from: scores, category: category ?? .unknown)
        add(.pattern, hints.pattern?.rawValue, .visionModel)
        add(.styles, Garment.encode(hints.styles), .visionModel)
        add(.formality, hints.formality?.rawValue, .visionModel)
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

    func assess(at url: URL, revision: UUID, digest: String, palette: [FashionSwatch], estimated: Bool,
                cached: GarmentVisualEvidence?, history: GarmentCorrectionHistory) async -> GarmentPhotoAssessment {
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

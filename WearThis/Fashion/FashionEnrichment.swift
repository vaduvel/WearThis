import CoreML
import Accelerate
import Foundation

struct FashionSemanticHints: Codable, Equatable, Sendable {
    let modelVersion: String
    let subtype: FashionSubtype?
    let styleAffinities: [FashionStyle: Double]
    let patternLabel: String?
    var formality: FashionFormalityHint?

    var pattern: FashionPattern? {
        switch patternLabel {
        case "striped": .stripes
        case "checked": .checks
        case "other": .patterned
        default: patternLabel.flatMap(FashionPattern.init(rawValue:))
        }
    }

    var styles: Set<FashionStyle> {
        Set(styleAffinities.sorted { a, b in
            a.value == b.value ? a.key.rawValue < b.key.rawValue : a.value > b.value
        }.prefix(2).map(\.key))
    }

}

enum FashionFormalityHint: String, CaseIterable, Codable, Identifiable, Sendable {
    case casual, smartCasual, formal

    var id: Self { self }
    var title: String {
        switch self {
        case .casual: "Casual"
        case .smartCasual: "Smart casual"
        case .formal: "Elegant"
        }
    }

    var value: Double {
        switch self {
        case .casual: 0.25
        case .smartCasual: 0.55
        case .formal: 0.85
        }
    }
}

struct SemanticPrototypeScore: Codable, Equatable, Sendable {
    let group: String
    let label: String
    let score: Double
}

enum FashionSemanticPolicy {
    private static let minimumScore = 0.16
    private static let margin = 0.03

    static func hints(from results: [SemanticPrototypeScore], category: GarmentCategory) -> FashionSemanticHints {
        func top(_ group: String, allowed: Set<String>? = nil) -> SemanticPrototypeScore? {
            let eligible = results.filter { $0.group == group && $0.score.isFinite && (allowed?.contains($0.label) ?? true) }
                .sorted { a, b in a.score == b.score ? a.label < b.label : a.score > b.score }
            guard eligible.count >= 2, eligible[0].score >= minimumScore, eligible[0].score - eligible[1].score >= margin else { return nil }
            return eligible[0]
        }
        let subtypes = Set(FashionSubtype.options(for: category).map(\.rawValue))
        let styleScores = results.filter { $0.group == "style" && $0.score.isFinite }
        var styles: [FashionStyle: Double] = [:]
        if let highest = styleScores.map(\.score).max(), let lowest = styleScores.map(\.score).min(), highest - lowest >= margin {
            for entry in styleScores where entry.score >= minimumScore && entry.score >= highest - 0.02 && entry.score >= lowest + margin {
                if let style = FashionStyle(rawValue: entry.label) { styles[style] = entry.score }
            }
        }
        return FashionSemanticHints(modelVersion: FashionCLIPInput.modelVersion,
                                    subtype: top("subtype", allowed: subtypes).flatMap { FashionSubtype(rawValue: $0.label) },
                                    styleAffinities: styles, patternLabel: top("pattern")?.label,
                                    formality: top("formality").flatMap { FashionFormalityHint(rawValue: $0.label) })
    }
}

struct GarmentAnalysisInput: Sendable {
    let url: URL
    let photoID: UUID
    let category: GarmentCategory
}

protocol GarmentEnriching: Sendable {
    func enrich(_ input: GarmentAnalysisInput) async throws -> FashionImageProfile
}

struct LocalGarmentEnrichment: GarmentEnriching {
    let semanticProvider: FashionCLIPProvider

    func enrich(_ input: GarmentAnalysisInput) async throws -> FashionImageProfile {
        try Task.checkCancellation()
        var profile = try GarmentImages.profile(at: input.url, photoID: input.photoID)
        if await semanticProvider.isConfigured {
            try Task.checkCancellation()
            profile.semanticHints = await semanticProvider.analyze(input)
            profile.semanticRevision = FashionCLIPInput.semanticRevision
        }
        profile.analysisCategory = input.category
        return profile
    }
}

actor FashionCLIPProvider {
    private struct Prototype: Decodable {
        let group: String
        let label: String
        let vector: [Float]
    }

    private struct PrototypeSet: Decodable {
        let modelVersion: String
        let preprocessing: String
        let version: Int
        let dimension: Int
        let entries: [Prototype]
    }

    private let enabled: Bool
    private let modelURL: URL?
    private let prototypeURL: URL?
    private let reclaimModelWhenIdle: Bool
    private let expectedPrototypeVersion: Int
    private var releaseTask: Task<Void, Never>?
    private var prototypes: [Prototype]?
    private var model: MLModel?
    private var attemptedPrototypes = false
    private var attemptedModel = false
    var isConfigured: Bool { enabled && modelURL != nil && prototypeURL != nil }

    init(enabled: Bool = FashionFeatures.fashionCLIPEnabled,
         modelURL: URL? = Bundle.main.url(forResource: "FashionCLIP", withExtension: "mlmodelc"),
         prototypeURL: URL? = Bundle.main.url(forResource: "FashionCLIP-prototypes", withExtension: "json"),
         reclaimModelWhenIdle: Bool = false,
         expectedPrototypeVersion: Int = FashionCLIPInput.prototypeVersion) {
        self.enabled = enabled
        self.modelURL = modelURL
        self.prototypeURL = prototypeURL
        self.reclaimModelWhenIdle = reclaimModelWhenIdle
        #if PFIE_EVALUATION
        self.expectedPrototypeVersion = expectedPrototypeVersion
        #else
        // The normal shipping/QA runtime always rejects v3. Only the
        // explicitly compiled, separately identified Lab app accepts it.
        self.expectedPrototypeVersion = FashionCLIPInput.prototypeVersion
        #endif
    }

    func analyze(_ input: GarmentAnalysisInput) -> FashionSemanticHints? {
        guard let observation = observe(at: input.url) else { return nil }
        return FashionSemanticPolicy.hints(from: observation.scores, category: input.category)
    }

    func observe(at url: URL) -> (vector: [Float], scores: [SemanticPrototypeScore])? {
        releaseTask?.cancel()
        defer { scheduleModelRelease() }
        guard isConfigured, !Task.isCancelled, let prototypes = loadPrototypes(), let model = loadModel(),
              let tensor = try? FashionCLIPInput.tensor(from: url),
              let vector = try? FashionCLIPInput.embedding(input: tensor, model: model),
              !Task.isCancelled else { return nil }
        let embedding = vector.map(Float.init)
        return (embedding, scores(for: embedding, prototypes: prototypes))
    }

    func rank(_ evidence: GarmentVisualEvidence) -> [SemanticPrototypeScore]? {
        guard isConfigured, !Task.isCancelled, let vector = evidence.vector, let prototypes = loadPrototypes() else { return nil }
        return scores(for: vector, prototypes: prototypes)
    }

    private func scores(for embedding: [Float], prototypes: [Prototype]) -> [SemanticPrototypeScore] {
        prototypes.map { prototype in
            SemanticPrototypeScore(group: prototype.group, label: prototype.label, score: Double(vDSP.dot(embedding, prototype.vector)))
        }
    }

    func unload() {
        releaseTask?.cancel()
        releaseTask = nil
        releaseModel()
        if prototypes != nil { attemptedPrototypes = false }
        prototypes = nil
    }

    private func releaseModel() {
        if model != nil { attemptedModel = false }
        model = nil
    }

    private func scheduleModelRelease() {
        guard reclaimModelWhenIdle, model != nil else { return }
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            await self?.releaseModel()
        }
    }

    private func loadPrototypes() -> [Prototype]? {
        if let prototypes { return prototypes }
        guard !attemptedPrototypes else { return nil }
        attemptedPrototypes = true
        guard let prototypeURL,
              let size = try? prototypeURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_000_000,
              let bytes = try? Data(contentsOf: prototypeURL),
              let decoded = try? JSONDecoder().decode(PrototypeSet.self, from: bytes),
              decoded.modelVersion == FashionCLIPInput.modelVersion, decoded.preprocessing == FashionCLIPInput.preprocessing,
              decoded.version == expectedPrototypeVersion, decoded.dimension == FashionCLIPInput.dimension,
              (1...128).contains(decoded.entries.count),
              Set(decoded.entries.map { "\($0.group)/\($0.label)" }).count == decoded.entries.count,
              decoded.entries.allSatisfy({ entry in
                  entry.vector.count == decoded.dimension && entry.vector.allSatisfy(\.isFinite)
                    && abs(entry.vector.reduce(0) { $0 + $1 * $1 } - 1) < 0.01
              }) else { return nil }
        prototypes = decoded.entries
        return decoded.entries
    }

    private func loadModel() -> MLModel? {
        if let model { return model }
        guard !attemptedModel else { return nil }
        attemptedModel = true
        guard let modelURL, isWithinBudget(modelURL) else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let model = try? MLModel(contentsOf: modelURL, configuration: configuration),
              model.modelDescription.inputDescriptionsByName["pixel_values"]?.multiArrayConstraint?.shape.map(\.intValue) == [1, 3, 224, 224],
              model.modelDescription.outputDescriptionsByName["embedding"]?.multiArrayConstraint?.shape.map(\.intValue) == [1, FashionCLIPInput.dimension]
        else { return nil }
        self.model = model
        return model
    }

    private func isWithinBudget(_ url: URL) -> Bool {
        guard let iterator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
            return false
        }
        var total = 0
        for case let file as URL in iterator {
            guard let details = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) else { return false }
            if details.isRegularFile == true { total += details.fileSize ?? 0 }
            if total > FashionCLIPInput.artifactLimit { return false }
        }
        return total > 0
    }
}

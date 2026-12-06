import CoreML
import Foundation

struct FashionSemanticHints: Codable, Equatable, Sendable {
    let modelVersion: String
    let subtype: FashionSubtype?
    let styleAffinities: [FashionStyle: Double]
    let patternLabel: String?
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
        if FashionFeatures.fashionCLIPEnabled {
            try Task.checkCancellation()
            profile.semanticHints = await semanticProvider.analyze(input)
        }
        return profile
    }
}

actor FashionCLIPProvider {
    private struct Prototype: Decodable {
        let group: String
        let label: String
        let vector: [Double]
    }

    private struct PrototypeSet: Decodable {
        let modelVersion: String
        let preprocessing: String
        let version: Int
        let dimension: Int
        let entries: [Prototype]
    }

    private struct Resources {
        let model: MLModel
        let prototypes: [Prototype]
    }

    private let enabled: Bool
    private let modelURL: URL?
    private let prototypeURL: URL?
    private var resources: Resources?
    private var attempted = false

    init(enabled: Bool = FashionFeatures.fashionCLIPEnabled,
         modelURL: URL? = Bundle.main.url(forResource: "FashionCLIP", withExtension: "mlmodelc"),
         prototypeURL: URL? = Bundle.main.url(forResource: "FashionCLIP-prototypes", withExtension: "json")) {
        self.enabled = enabled
        self.modelURL = modelURL
        self.prototypeURL = prototypeURL
    }

    func analyze(_ input: GarmentAnalysisInput) -> FashionSemanticHints? {
        guard enabled, !Task.isCancelled, let resources = load(),
              let tensor = try? FashionCLIPInput.tensor(from: input.url),
              let vector = try? FashionCLIPInput.embedding(input: tensor, model: resources.model),
              !Task.isCancelled else { return nil }
        let scores = resources.prototypes.map { prototype in
            (prototype, zip(vector, prototype.vector).reduce(0.0) { $0 + $1.0 * $1.1 })
        }
        let permitted = Set(FashionSubtype.options(for: input.category).map(\.rawValue))
        func top(_ group: String, allowed: Set<String>? = nil) -> String? {
            let sorted = scores.filter { row in row.0.group == group && (allowed?.contains(row.0.label) ?? true) }
                .sorted { a, b in a.1 == b.1 ? a.0.label < b.0.label : a.1 > b.1 }
            guard sorted.count >= 2, sorted[0].1 - sorted[1].1 >= 0.03 else { return nil }
            return sorted[0].0.label
        }
        var styles: [FashionStyle: Double] = [:]
        let styleScores = scores.filter { $0.0.group == "style" }
        if let low = styleScores.map(\.1).min(), let high = styleScores.map(\.1).max(), high - low >= 0.03 {
            for entry in styleScores {
                if let style = FashionStyle(rawValue: entry.0.label) {
                    styles[style] = FashionRules.clamp((entry.1 - low) / (high - low))
                }
            }
        }
        return FashionSemanticHints(modelVersion: FashionCLIPInput.modelVersion,
                                    subtype: top("subtype", allowed: permitted).flatMap(FashionSubtype.init(rawValue:)),
                                    styleAffinities: styles, patternLabel: top("pattern"))
    }

    func unload() {
        if resources != nil { attempted = false }
        resources = nil
    }

    private func load() -> Resources? {
        if let resources { return resources }
        guard !attempted else { return nil }
        attempted = true
        guard let modelURL, let prototypeURL, isWithinBudget(modelURL),
              let size = try? prototypeURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1_000_000,
              let bytes = try? Data(contentsOf: prototypeURL),
              let decoded = try? JSONDecoder().decode(PrototypeSet.self, from: bytes),
              decoded.modelVersion == FashionCLIPInput.modelVersion, decoded.preprocessing == FashionCLIPInput.preprocessing,
              decoded.version == 1, decoded.dimension == FashionCLIPInput.dimension, (1...128).contains(decoded.entries.count),
              decoded.entries.allSatisfy({ entry in
                  entry.vector.count == decoded.dimension && entry.vector.allSatisfy(\.isFinite)
                    && abs(entry.vector.reduce(0) { $0 + $1 * $1 } - 1) < 0.01
              }) else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let model = try? MLModel(contentsOf: modelURL, configuration: configuration) else { return nil }
        let loaded = Resources(model: model, prototypes: decoded.entries)
        resources = loaded
        return loaded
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

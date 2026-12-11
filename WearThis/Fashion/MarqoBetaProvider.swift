import Accelerate
import CryptoKit
import Foundation

#if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
import CoreML
#endif

/// Deliberately separate from accepted garment proposals and the FashionCLIP
/// evidence store. These uncalibrated ranks are ephemeral alternatives only.
struct MarqoBetaObservation: Codable, Sendable {
    let modelRevision: String
    let recognitionScores: [SemanticPrototypeScore]
    let semanticColorScores: [SemanticPrototypeScore]
    /// Raw, uncalibrated top-k evidence in the opt-in Taxonomy 2.0 shadow lane.
    /// These scores are not eligibility, a probability, or accepted values.
    var taxonomyScores: [SemanticPrototypeScore]? = nil
    var attributeSuggestions: [String: String]? = nil
}

/// Family stage works on normalized centroids of the same frozen text tower.
enum MarqoTaxonomyRouting {
    static func rank(_ scores: [SemanticPrototypeScore]) -> [SemanticPrototypeScore] {
        scores.sorted { $0.score == $1.score ? $0.label < $1.label : $0.score > $1.score }
    }

    static func centroid(_ vectors: [[Float]]) -> [Float]? {
        guard let n = vectors.first?.count, n > 0, vectors.allSatisfy({ $0.count == n }) else { return nil }
        var sum = Array(repeating: Float(0), count: n)
        for vector in vectors {
            for i in sum.indices { sum[i] += vector[i] }
        }
        let norm = sqrt(vDSP.dot(sum, sum))
        guard norm.isFinite, norm > 0 else { return nil }
        return sum.map { $0 / norm }
    }

    static func uniqueWinner(_ ranks: [SemanticPrototypeScore]) -> String? {
        guard let first = ranks.first, first.score.isFinite, first.score > 0,
              ranks.count < 2 || first.score - ranks[1].score > 0.000001 else { return nil }
        return first.label
    }
}

/// Local, discardable derived data. No photo paths, identities or labels are stored.
/// Key includes exact prepared JPEG bytes plus the verified model/preprocess contract.
struct MarqoLocalEmbeddingCache {
    static let dimension = 768
    static let contract = "c56244cc94f92419e8369fa71efdaf403b124ce8|bb462328dbeaf8d162fb62b7ced120548ada28e2e3ee34269d7e0376280e1d6c|preparedOpaqueJPEG|marqo-squash-bicubic-normalized-r1"
    private struct Record: Codable {
        let key: String
        let values: [Float]
        let checksum: String
    }
    private var memory: [String: [Float]] = [:]
    private var order: [String] = []
    private let directory: URL?
    private let capacity: Int

    init(directory: URL? = nil, capacity: Int = 1024) {
        self.directory = directory
        self.capacity = max(1, min(1024, capacity))
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func key(forPhotoDigest photo: String) -> String? {
        guard photo.utf8.count == 64, photo.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return digest(Data((contract + "|" + photo).utf8))
    }

    static func isValid(_ vector: [Float]) -> Bool {
        guard vector.count == dimension, vector.allSatisfy(\.isFinite) else { return false }
        let norm = sqrt(vDSP.dot(vector, vector))
        return norm.isFinite && abs(norm - 1) < 0.002
    }

    private static func checksum(_ key: String, _ values: [Float]) -> String {
        var bytes = Data(key.utf8)
        for value in values {
            var bits = value.bitPattern.bigEndian
            withUnsafeBytes(of: &bits) { bytes.append(contentsOf: $0) }
        }
        return digest(bytes)
    }

    private mutating func remember(_ values: [Float], key: String) {
        memory[key] = values
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > min(capacity, 128) { memory.removeValue(forKey: order.removeFirst()) }
    }

    mutating func value(photoDigest: String) -> [Float]? {
        guard let key = Self.key(forPhotoDigest: photoDigest) else { return nil }
        if let values = memory[key] { remember(values, key: key); return values }
        guard let directory else { return nil }
        let file = directory.appending(path: key + ".json")
        guard let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize, (1...32768).contains(size),
              let data = try? Data(contentsOf: file), let record = try? JSONDecoder().decode(Record.self, from: data),
              record.key == key, Self.isValid(record.values), record.checksum == Self.checksum(key, record.values)
        else { return nil }
        remember(record.values, key: key)
        return record.values
    }

    mutating func insert(_ vector: [Float], photoDigest: String) {
        guard let key = Self.key(forPhotoDigest: photoDigest), Self.isValid(vector) else { return }
        remember(vector, key: key)
        guard var directory else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            try directory.setResourceValues(resource)
            let data = try JSONEncoder().encode(Record(key: key, values: vector, checksum: Self.checksum(key, vector)))
            #if os(iOS)
            try data.write(to: directory.appending(path: key + ".json"), options: [.atomic, .completeFileProtectionUnlessOpen])
            #else
            try data.write(to: directory.appending(path: key + ".json"), options: .atomic)
            #endif
            let files = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
                .filter { $0.pathExtension == "json" && (try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map { $0.isRegularFile == true && $0.isSymbolicLink == false } == true }
            if files.count > capacity {
                let sorted = files.sorted {
                    let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return a == b ? $0.lastPathComponent < $1.lastPathComponent : a < b
                }
                for file in sorted.prefix(files.count - capacity) { try? FileManager.default.removeItem(at: file) }
            }
        } catch { /* Cache failure never affects wardrobe or inference. */ }
    }

    mutating func clear() {
        memory.removeAll()
        order.removeAll()
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }
}

/// Candidate centroid heads from the locally trained, explicitly staged bank.
/// These are suggestions only, never automatic facts or inferred fiber/fit.
struct MarqoAttributeBank: Decodable, Sendable {
    struct Choice: Decodable, Sendable { let label: String; let vector: [Float]; let margin: Double? }
    struct Head: Decodable, Sendable { let field: String; let classes: [Choice] }
    let schema: String
    let encoderContract: String
    let ontologySHA256: String
    let heads: [Head]
    static let visibleFields: Set<String> = ["neckline", "collar", "sleeve_length", "sleeve_construction",
        "closure", "button_configuration", "hem_shape", "opening", "shoulder_construction", "length",
        "silhouette", "leg_cut", "fabric", "surface_texture", "material_appearance", "pattern",
        "heel_shape", "toe_shape", "shaft_height"]

    func validated(ontology: Data) -> Bool {
        schema == "wearthis-attribute-heads-v1" && encoderContract == MarqoLocalEmbeddingCache.contract &&
        ontologySHA256 == MarqoLocalEmbeddingCache.digest(ontology) && (1...Self.visibleFields.count).contains(heads.count) &&
        Set(heads.map(\.field)).count == heads.count && heads.allSatisfy { head in
            Self.visibleFields.contains(head.field) && (2...40).contains(head.classes.count) &&
            Set(head.classes.map(\.label)).count == head.classes.count &&
            head.classes.allSatisfy { choice in
                !choice.label.isEmpty && MarqoLocalEmbeddingCache.isValid(choice.vector) &&
                (choice.margin.map { $0.isFinite && $0 > 0 && $0 <= 2 } ?? true)
            }
        }
    }

    func suggest(_ unit: [Float]) -> [String: String] {
        guard MarqoLocalEmbeddingCache.isValid(unit) else { return [:] }
        var result: [String: String] = [:]
        for head in heads {
            // Explicit intermediate type avoids the reported Swift solver timeout
            // while preserving score, ordering and calibrated margin semantics.
            let unsorted: [(choice: Choice, score: Double)] = head.classes.map { choice in
                (choice: choice, score: Double(vDSP.dot(unit, choice.vector)))
            }
            let scores = unsorted.sorted { lhs, rhs in
                if lhs.score == rhs.score { return lhs.choice.label < rhs.choice.label }
                return lhs.score > rhs.score
            }
            guard scores.count >= 2, let margin = scores[0].0.margin,
                  scores[0].1 - scores[1].1 >= margin else { continue }
            result[head.field] = scores[0].0.label
        }
        return result
    }

    static func bundled() -> Self? {
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        guard ProcessInfo.processInfo.arguments.contains("-wearthis-attribute-heads"),
              let url = Bundle.main.url(forResource: "MarqoAttributeHeads", withExtension: "json"),
              let receipt = Bundle.main.url(forResource: "MarqoAttributeHeads", withExtension: "sha256"),
              let ontologyURL = Bundle.main.url(forResource: "GARMENT_ATTRIBUTE_ONTOLOGY", withExtension: "json")
                ?? Bundle.main.url(forResource: "GARMENT_ATTRIBUTE_ONTOLOGY", withExtension: "json", subdirectory: "TaxonomyAssets"),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...16_000_000).contains(size),
              let data = try? Data(contentsOf: url), data.count == size,
              let expected = try? String(contentsOf: receipt, encoding: .utf8),
              expected.trimmingCharacters(in: .whitespacesAndNewlines) == MarqoLocalEmbeddingCache.digest(data),
              let ontology = try? Data(contentsOf: ontologyURL),
              let bank = try? JSONDecoder().decode(Self.self, from: data), bank.validated(ontology: ontology)
        else { return nil }
        return bank
        #else
        return nil
        #endif
    }
}

actor MarqoBetaProvider {
    static let betaBundleIdentifier = "ro.wearthis.ios.beta"
    static let modelRevision = "marqo-fashionSigLIP-c56244c/fp16-cpu-gpu/canonical-r1"
    private static let upstreamModel = "marqo-fashionSigLIP-c56244c"
    private static let preprocessing = "marqo-squash-bicubic-normalized-r1"
    private static let dimension = 768

    private struct Entry: Decodable, Sendable {
        let group: String
        let label: String
        let vector: [Float]
        let scope: String?

        init(group: String, label: String, vector: [Float], scope: String? = nil) {
            self.group = group
            self.label = label
            self.vector = vector
            self.scope = scope
        }
    }

    private struct Catalog: Decodable {
        let schema: String?
        let referenceSHA256: String?
        let labels: [String]?
        let categories: [String]?
        let modelVersion: String
        let preprocessing: String
        let dimension: Int
        let entries: [Entry]
    }

    private struct TaxonomyCatalog: Decodable, Sendable {
        let schema, modelVersion, preprocessing, sourceRevision: String
        let recognitionReferenceSHA256, colorReferenceSHA256: String
        let taxonomySHA256, colorOntologySHA256: String
        let dimension: Int
        let entries: [Entry]
    }

    private struct Assets: Sendable {
        let model: URL
        let recognition: URL
        let colors: URL
    }

    private let assets: Assets?
    private var embeddings: MarqoLocalEmbeddingCache
    private let embeddingCacheDirectory: URL?

    static var taxonomyShadowEnabled: Bool {
        if UnifiedRuntime.enabled { return true }
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        return ProcessInfo.processInfo.arguments.contains("-wearthis-taxonomy-recognition-shadow")
        #else
        return false
        #endif
    }
    #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
    private var model: MLModel?
    private var workspace: MarqoBetaNativePreprocessor.Workspace?
    private var recognition: [Entry] = []
    private var colors: [Entry] = []
    private var taxonomy: [Entry] = []
    private var taxonomyGarmentFamilies: [Entry] = []
    private var attemptedTaxonomyCatalog = false
    private var modelVerified = false
    private var attributeBank: MarqoAttributeBank?
    private var attemptedAttributeBank = false
    private var releaseTask: Task<Void, Never>?
    private var useGeneration: UInt64 = 0
    #endif

    /// A named Beta target and its own sandbox are both required. Neither a
    /// command-line argument nor a test fixture enables this in another app.
    init(bundle: Bundle = .main, expectedBundleIdentifier: String = MarqoBetaProvider.betaBundleIdentifier,
         embeddingCacheDirectory: URL? = nil) {
        self.embeddingCacheDirectory = embeddingCacheDirectory
        embeddings = MarqoLocalEmbeddingCache(directory: embeddingCacheDirectory)
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        let verifiedBundle = expectedBundleIdentifier == Self.betaBundleIdentifier ||
            (UnifiedRuntime.enabled && expectedBundleIdentifier == UnifiedRuntime.bundleID)
        if verifiedBundle, Bundle.main.bundleIdentifier == expectedBundleIdentifier,
           bundle.bundleIdentifier == expectedBundleIdentifier,
           let model = bundle.url(forResource: "MarqoFashionSigLIP-FP16", withExtension: "mlmodelc"),
           let recognition = bundle.url(forResource: "MarqoFashionSigLIP-prototypes", withExtension: "json"),
           let colors = bundle.url(forResource: "MarqoColor-v2-candidate", withExtension: "json") {
            assets = .init(model: model, recognition: recognition, colors: colors)
        } else {
            assets = nil
        }
        #else
        assets = nil
        #endif
    }

    var isConfigured: Bool { assets != nil }

    /// Calls are actor-serialized; the native decoder/workspace is never
    /// shared concurrently. Cancellation does not interrupt the synchronous
    /// Core ML call, but its result is discarded and resources are released.
    func observe(at url: URL) -> MarqoBetaObservation? {
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        guard let assets, url.isFileURL, !Task.isCancelled,
              ProcessInfo.processInfo.thermalState != .serious,
              ProcessInfo.processInfo.thermalState != .critical else {
            unload()
            return nil
        }
        releaseTask?.cancel()
        releaseTask = nil
        useGeneration &+= 1
        let generation = useGeneration
        defer {
            if Task.isCancelled || ProcessInfo.processInfo.thermalState == .serious
                || ProcessInfo.processInfo.thermalState == .critical {
                unload()
            } else {
                scheduleRelease(generation: generation)
            }
        }
        return autoreleasepool {
            guard loadCatalogs(assets), let unit = unitEmbedding(at: url, assets: assets), !Task.isCancelled else { return nil }
            let stableRecognition = Self.score(unit, recognition)
            let stableColors = Self.score(unit, colors)
            if !attemptedAttributeBank {
                attemptedAttributeBank = true
                attributeBank = MarqoAttributeBank.bundled()
            }
            return MarqoBetaObservation(modelRevision: Self.modelRevision,
                                        recognitionScores: stableRecognition,
                                        semanticColorScores: stableColors,
                                        taxonomyScores: taxonomyEvidence(unit, recognition: stableRecognition,
                                                                          colors: stableColors),
                                        attributeSuggestions: attributeBank?.suggest(unit))
        }
        #else
        return nil
        #endif
    }

    /// Cached-only path: no surprise wardrobe-wide model inference.
    func cachedEmbedding(photoDigest: String) -> [Float]? {
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        guard let assets, !Task.isCancelled else { return nil }
        if !modelVerified {
            guard Self.verifyModel(assets.model) else { return nil }
            modelVerified = true
        }
        return embeddings.value(photoDigest: photoDigest)
        #else
        return nil
        #endif
    }

    enum CachePreparation: Sendable { case cached, prepared, unavailable, deferred }

    /// Explicit, bounded backfill for old wardrobe photos, using exactly the
    /// same prepared JPEG and pinned encoder as import. No label changes.
    func prepareCachedEmbedding(at url: URL, permitInference: Bool) -> CachePreparation {
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        guard !Task.isCancelled, ProcessInfo.processInfo.thermalState != .serious,
              ProcessInfo.processInfo.thermalState != .critical else { return .deferred }
        guard assets != nil, url.isFileURL,
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= 30 * 1024 * 1024, let digest = Self.fileHash(url, count: size) else { return .unavailable }
        if cachedEmbedding(photoDigest: digest) != nil { return .cached }
        guard permitInference else { return .deferred }
        guard observe(at: url) != nil, !Task.isCancelled,
              cachedEmbedding(photoDigest: digest) != nil else { return .unavailable }
        return .prepared
        #else
        return .unavailable
        #endif
    }

    func cachedEmbedding(at url: URL) -> [Float]? {
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        guard url.isFileURL, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= 30 * 1024 * 1024, let digest = Self.fileHash(url, count: size) else { return nil }
        return cachedEmbedding(photoDigest: digest)
        #else
        return nil
        #endif
    }

    /// Synchronous callers can read atomic, checksum-validated records from
    /// the cache. Only the actor may warm it through Core ML inference.
    nonisolated func persistedUnifiedVectors(for items: [Garment], urls: [UUID: URL]) -> [UUID: [Float]] {
        #if WEARTHIS_UNIFIED && canImport(WTMarqoNative)
        guard UnifiedRuntime.enabled, assets != nil, let embeddingCacheDirectory else { return [:] }
        var cache = MarqoLocalEmbeddingCache(directory: embeddingCacheDirectory)
        var vectors = [UUID: [Float]]()
        for item in items where !Task.isCancelled {
            guard let url = urls[item.id], url.isFileURL, let count = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...30 * 1024 * 1024).contains(count) else { continue }
            // Wardrobe photo digests track immutable prepared JPEGs. Older
            // manifests can lack that digest, so read their bytes once here.
            let digest = item.photoDigest ?? Self.fileHash(url, count: count)
            if let digest, let vector = cache.value(photoDigest: digest) { vectors[item.id] = vector }
        }
        return vectors
        #else
        return [:]
        #endif
    }

    func clearEmbeddingCache() { embeddings.clear() }

    #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
    private func unitEmbedding(at url: URL, assets: Assets) -> [Float]? {
            guard !Task.isCancelled else { return nil }
            if !modelVerified {
                guard Self.verifyModel(assets.model) else { return nil }
                modelVerified = true
            }
            let photoDigest: String? = {
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size > 0, size <= 30 * 1024 * 1024 else { return nil }
                return Self.fileHash(url, count: size)
            }()
            if let photoDigest, let cached = embeddings.value(photoDigest: photoDigest) { return cached }
            guard let model = loadModel(assets.model) else { return nil }
            if workspace == nil { workspace = try? MarqoBetaNativePreprocessor.Workspace() }
            guard let workspace,
                  let pixels = try? workspace.input(at: url, layout: .preparedOpaqueJPEG),
                  !Task.isCancelled,
                  let inputs = try? MLDictionaryFeatureProvider(dictionary: ["pixel_values": MLFeatureValue(multiArray: pixels)]),
                  let output = try? model.prediction(from: inputs),
                  let result = output.featureValue(for: "embedding")?.multiArrayValue,
                  result.count == Self.dimension,
                  !Task.isCancelled,
                  ProcessInfo.processInfo.thermalState != .serious,
                  ProcessInfo.processInfo.thermalState != .critical else { return nil }
            let values = (0..<Self.dimension).map { result[$0].floatValue }
            guard values.allSatisfy(\.isFinite) else { return nil }
            let norm = sqrt(vDSP.dot(values, values))
            // The verified graph already normalizes. Fail closed if its output
            // drifts; normalize residual FLOAT16 error for cosine presentation.
            guard norm.isFinite, abs(norm - 1) < 0.02 else { return nil }
            let unit = values.map { $0 / norm }
            if let photoDigest, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > 0, size <= 30 * 1024 * 1024, Self.fileHash(url, count: size) == photoDigest {
                embeddings.insert(unit, photoDigest: photoDigest)
            }
            return unit
    }
    #endif

    func unload() {
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        releaseTask?.cancel()
        releaseTask = nil
        useGeneration &+= 1
        workspace = nil
        model = nil
        recognition.removeAll()
        colors.removeAll()
        taxonomy.removeAll()
        taxonomyGarmentFamilies.removeAll()
        attemptedTaxonomyCatalog = false
        attributeBank = nil
        attemptedAttributeBank = false
        #endif
    }

    #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
    private func scheduleRelease(generation: UInt64) {
        guard model != nil || workspace != nil else { return }
        releaseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            await self?.releaseIfCurrent(generation)
        }
    }

    private func releaseIfCurrent(_ generation: UInt64) {
        guard useGeneration == generation else { return }
        unload()
    }

    private static func score(_ unit: [Float], _ bank: [Entry]) -> [SemanticPrototypeScore] {
        bank.map { .init(group: $0.group, label: $0.label, score: Double(vDSP.dot(unit, $0.vector))) }
    }

    private func loadCatalogs(_ assets: Assets) -> Bool {
        if !recognition.isEmpty && !colors.isEmpty { return true }
        guard let recogn = Self.catalog(assets.recognition, count: 67,
                                       digest: "1471fbba213c3d6d073e749b5220de272cdad36b72578f348bc390da99766776"),
              let semantic = Self.catalog(assets.colors, count: 110,
                                          digest: "2e29e1eae2476c59a6607e4359e96dad6305bb35f589ffe0c0bac3b791a4a610"),
              semantic.schema == "wearthis-marqo-color-v2-candidate",
              semantic.referenceSHA256 == "54e87cc3764ac391bdcd8c1ceca9823f324c6480edafe7620f5f20328f7815c8"
        else { return false }
        let recognized = recogn.entries.filter { ["category", "subtype"].contains($0.group) }
        let groups: Set<String> = ["garment", "shirts", "sweaters", "trousers", "skirts",
                                   "dress", "outerwear", "shoes", "accessory", "jeans"]
        let paint = Set(GarmentColor.allCases.filter { $0 != .other }.map(\.rawValue))
        // Fail closed rather than silently produce an incomplete semantic
        // score bank when a new selectable family is added to the wardrobe.
        guard !recognized.isEmpty, let labels = semantic.labels, labels.count == paint.count,
              Set(labels) == paint, let categories = semantic.categories, categories.count == groups.count,
              Set(categories) == groups, semantic.entries.count == groups.count * paint.count,
              semantic.entries.allSatisfy({ groups.contains($0.group) && paint.contains($0.label) })
        else { return false }
        let color = semantic.entries.filter { $0.group == "garment" }
        recognition = recognized
        colors = color.map { .init(group: "color", label: $0.label, vector: $0.vector) }
        return true
    }

    private func taxonomyEvidence(_ unit: [Float], recognition: [SemanticPrototypeScore],
                                  colors: [SemanticPrototypeScore]) -> [SemanticPrototypeScore]? {
        guard Self.taxonomyShadowEnabled, !Task.isCancelled else { return nil }
        if !attemptedTaxonomyCatalog {
            attemptedTaxonomyCatalog = true
            taxonomy = Self.loadTaxonomyCatalog() ?? []
            if let registry = CanonicalGarmentTaxonomy.shared {
                for category in GarmentCategory.importCategories {
                    let members = taxonomy.filter { $0.group == "taxonomy_type" && $0.scope == category.rawValue }
                    let grouped = Dictionary(grouping: members.compactMap { entry -> (CanonicalGarmentType, Entry)? in
                        guard let type = registry.type(id: entry.label), !type.restricted else { return nil }
                        return (type, entry)
                    }, by: { $0.0.familyID })
                    for familyID in grouped.keys.sorted() {
                        guard let group = grouped[familyID],
                              let vector = MarqoTaxonomyRouting.centroid(group.map { $0.1.vector }) else { continue }
                        taxonomyGarmentFamilies.append(.init(group: "taxonomy_garment_family", label: familyID,
                                                             vector: vector, scope: category.rawValue))
                    }
                }
            }
        }
        guard !taxonomy.isEmpty else { return nil }
        let category = MarqoTaxonomyRouting.uniqueWinner(MarqoTaxonomyRouting.rank(recognition.filter { $0.group == "category" }))
        let color = MarqoTaxonomyRouting.rank(colors).first?.label
        let families = MarqoTaxonomyRouting.rank(Self.score(unit, taxonomyGarmentFamilies.filter { category != nil && $0.scope == category }))
        let winningFamily = MarqoTaxonomyRouting.uniqueWinner(families)
        let registry = CanonicalGarmentTaxonomy.shared
        let compatible = taxonomy.filter {
            switch $0.group {
            case "taxonomy_type":
                guard let category, let winningFamily, let type = registry?.type(id: $0.label) else { return false }
                return $0.scope == category && type.familyID == winningFamily && !type.restricted
            case "taxonomy_shade": return color != nil && $0.scope == color
            case "taxonomy_family": return true // color families, not garment families
            default: return false
            }
        }
        let grouped = Dictionary(grouping: Self.score(unit, compatible), by: \.group)
        let ranked = ["taxonomy_type", "taxonomy_family", "taxonomy_shade"].flatMap { group in
            MarqoTaxonomyRouting.rank(grouped[group] ?? []).prefix(3)
        }
        return Array(families.prefix(3)) + ranked
    }

    private static func loadTaxonomyCatalog() -> [Entry]? {
        // This is an independently validated optional asset. Loss, corruption
        // or a mismatch with the taxonomy documents does not disable Marqo.
        let bundle = Bundle.main
        guard let url = bundle.url(forResource: "MarqoTaxonomy-v2-shadow", withExtension: "json"),
              let taxonomy = bundle.url(forResource: "GARMENT_TAXONOMY_V2", withExtension: "json")
                ?? bundle.url(forResource: "GARMENT_TAXONOMY_V2", withExtension: "json", subdirectory: "TaxonomyAssets"),
              let colors = bundle.url(forResource: "COLOR_ONTOLOGY_V2", withExtension: "json")
                ?? bundle.url(forResource: "COLOR_ONTOLOGY_V2", withExtension: "json", subdirectory: "TaxonomyAssets"),
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let count = info.fileSize, (1...3_500_000).contains(count),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count == count,
              hex(SHA256.hash(data: data)) == taxonomyCatalogSHA256,
              let taxData = try? Data(contentsOf: taxonomy, options: .mappedIfSafe),
              let colorData = try? Data(contentsOf: colors, options: .mappedIfSafe),
              let value = try? JSONDecoder().decode(TaxonomyCatalog.self, from: data),
              value.schema == "wearthis-marqo-taxonomy-shadow-v2",
              value.modelVersion == upstreamModel, value.preprocessing == preprocessing,
              value.sourceRevision == "c56244cc94f92419e8369fa71efdaf403b124ce8",
              value.recognitionReferenceSHA256 == "1471fbba213c3d6d073e749b5220de272cdad36b72578f348bc390da99766776",
              value.colorReferenceSHA256 == "2e29e1eae2476c59a6607e4359e96dad6305bb35f589ffe0c0bac3b791a4a610",
              value.taxonomySHA256 == hex(SHA256.hash(data: taxData)),
              value.colorOntologySHA256 == hex(SHA256.hash(data: colorData)),
              value.dimension == dimension, (1...512).contains(value.entries.count),
              Set(value.entries.map { "\($0.group)/\($0.label)" }).count == value.entries.count,
              value.entries.allSatisfy({ entry in
                  ["taxonomy_type", "taxonomy_shade", "taxonomy_family"].contains(entry.group)
                    && entry.vector.count == dimension && entry.vector.allSatisfy(\.isFinite)
                    && abs(vDSP.dot(entry.vector, entry.vector) - 1) < 0.01
              }) else { return nil }
        return value.entries
    }

    private static let taxonomyCatalogSHA256 = "934a6cfd5aae8c048462bd2dc58ebea7e8855cf3d4291d165daab85199063cd8"

    private static func catalog(_ url: URL, count: Int, digest: String) -> Catalog? {
        guard let details = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              details.isRegularFile == true, details.isSymbolicLink == false,
              let size = details.fileSize, (1...3_000_000).contains(size),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count == size,
              hex(SHA256.hash(data: data)) == digest,
              let value = try? JSONDecoder().decode(Catalog.self, from: data),
              value.modelVersion == upstreamModel, value.preprocessing == preprocessing,
              value.dimension == dimension, value.entries.count == count,
              Set(value.entries.map { "\($0.group)/\($0.label)" }).count == count,
              value.entries.allSatisfy({ entry in
                  entry.vector.count == dimension && entry.vector.allSatisfy(\.isFinite)
                     && abs(vDSP.dot(entry.vector, entry.vector) - 1) < 0.01
              }) else { return nil }
        return value
    }

    private func loadModel(_ url: URL) -> MLModel? {
        if let model { return model }
        // A signed bundle is immutable to this app. Verify exact pinned files
        // once per process; only model/decoder memory expires during idle.
        if !modelVerified {
            guard Self.verifyModel(url) else { return nil }
            modelVerified = true
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        guard let loaded = try? MLModel(contentsOf: url, configuration: configuration),
              let input = loaded.modelDescription.inputDescriptionsByName["pixel_values"]?.multiArrayConstraint,
              let output = loaded.modelDescription.outputDescriptionsByName["embedding"]?.multiArrayConstraint,
              input.shape.map(\.intValue) == [1, 3, 224, 224], input.dataType == .float32,
              output.shape.map(\.intValue) == [1, Self.dimension], output.dataType == .float32 else { return nil }
        model = loaded
        return loaded
    }

    private static func verifyModel(_ url: URL) -> Bool {
        // Phase 2 physical exact compiled tree; do not silently substitute a
        // mixed/LoRA/general encoder, resource manifest or platform variant.
        let lock: [String: (Int, String)] = [
            "analytics/coremldata.bin": (243, "a699ba328415f1cd25ccda8bcdec9f97df6e0aa7e93f40c05bee863636684ff8"),
            "coremldata.bin": (383, "6e9b009f97ecb1e4a6f226349038de734b864b4fac527fe2c866bc8f21afcfcf"),
            "metadata.json": (2075, "8197cc5fe4da0ccd15484f82d73a50314cfbfd8c85c189cc68ec6ac88c5d9797"),
            "model.mil": (139854, "0707c8b026149b31fd96838adb0bbb841fadbf6200e9c6d2e3246162a3e777ba"),
            "weights/weight.bin": (184597568, "bb462328dbeaf8d162fb62b7ced120548ada28e2e3ee34269d7e0376280e1d6c"),
        ]
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard let root = try? url.resourceValues(forKeys: Set(keys)), root.isDirectory == true,
              root.isSymbolicLink == false,
              let children = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys)
        else { return false }
        let prefix = url.standardizedFileURL.path + "/"
        var seen = Set<String>()
        for case let file as URL in children {
            let path = file.standardizedFileURL.path
            guard !Task.isCancelled, path.hasPrefix(prefix),
                  let attrs = try? file.resourceValues(forKeys: Set(keys)), attrs.isSymbolicLink == false else { return false }
            let name = String(path.dropFirst(prefix.count))
            if attrs.isDirectory == true {
                guard name == "analytics" || name == "weights" else { return false }
                continue
            }
            guard let expected = lock[name], seen.insert(name).inserted,
                  attrs.isRegularFile == true, attrs.fileSize == expected.0,
                  fileHash(file, count: expected.0) == expected.1 else { return false }
        }
        return seen.count == lock.count
    }

    private static func fileHash(_ url: URL, count: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var state = SHA256()
        var bytes = 0
        do {
            while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
                bytes += data.count
                guard !Task.isCancelled, bytes <= count else { return nil }
                state.update(data: data)
            }
        } catch { return nil }
        return bytes == count ? hex(state.finalize()) : nil
    }

    private static func hex<D: Digest>(_ bytes: D) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
    #endif
}
#if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
import CoreGraphics
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WTMarqoNative

/// Research-only Marqo preprocessing for opaque RGB JPEG/PNG. The host helper
/// is selected explicitly; no binaries or decoder are linked into standard Lab.
enum MarqoBetaNativePreprocessor {
    enum Failure: Error { case unreadable, unsupportedLayout, unsafeExtent, nativeStatus(Int32) }
    enum Layout { case strictReference, preparedOpaqueJPEG }
    static let side = 224
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Bounded work buffers for one non-concurrent owner. Decoder and reusable
    /// integer-resample pools are released by dropping the owner.
    final class Workspace {
        private let storage:OpaquePointer

        init() throws {
            guard let p=wt_marqo_create() else { throw Failure.unreadable }
            self.storage=p
        }

        deinit { wt_marqo_destroy(storage) }

        func input(at url:URL,layout:Layout = .strictReference)throws -> MLMultiArray {
            let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
            guard (2...64_000_000).contains(bytes.count) else { throw Failure.unsafeExtent }
            let options:CFDictionary=[kCGImageSourceShouldCache:false] as CFDictionary
            guard let source=CGImageSourceCreateWithData(bytes as CFData,options),
                  let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=props[kCGImagePropertyPixelWidth] as? Int,
                  let h=props[kCGImagePropertyPixelHeight] as? Int,
                  w>0,h>0,w<=16384,h<=16384,w*h<=32_000_000
            else { throw Failure.unreadable }
            let orientation=(props[kCGImagePropertyOrientation] as? Int) ?? 1
            guard (1...8).contains(orientation) else { throw Failure.unsupportedLayout }
            let type=CGImageSourceGetType(source) as String?
            let side=MarqoBetaNativePreprocessor.side
            let tensor=try MLMultiArray(shape:[1,3,NSNumber(value:side),NSNumber(value:side)],dataType:.float32)
            let status:Int32
            if type == UTType.jpeg.identifier {
                // JPEG case takes libjpeg-turbo's numeric RGB directly, never
                // ColorSync. In particular P3 canonical JPEG colorants match
                // the OpenCLIP/PIL operations which do not apply the ICC tag.
                let profile=props[kCGImagePropertyProfileName] as? String
                guard layout == .preparedOpaqueJPEG || profile?.localizedCaseInsensitiveContains("display p3") != true else {
                    throw Failure.unsupportedLayout
                }
                status=tensor.withUnsafeMutableBufferPointer(ofType:Float.self){ out,strides in
                    guard strides[1]==side*side,strides[2]==side,strides[3]==1 else { return -1 }
                    return bytes.withUnsafeBytes { input in
                        wt_marqo_jpeg(storage,input.bindMemory(to:UInt8.self).baseAddress,bytes.count,
                                      Int32(w),Int32(h),Int32(orientation),out.baseAddress,out.count)
                    }
                }
            } else {
                // Preserve the frozen non-JPEG path. It purposely does not
                // claim alpha, CMYK, HDR, grayscale or wide-gamut PNG parity.
                guard type == UTType.png.identifier,
                      let image=CGImageSourceCreateImageAtIndex(source,0,options),
                      image.width==w,image.height==h,image.bitsPerComponent==8,
                      let space=image.colorSpace,space.model == .rgb,space.name != CGColorSpace.displayP3,
                      image.alphaInfo == .none || image.alphaInfo == .noneSkipFirst || image.alphaInfo == .noneSkipLast
                else { throw Failure.unsupportedLayout }
                var rgba=[UInt8](repeating:0,count:w*h*4)
                try rgba.withUnsafeMutableBytes { p in
                    guard let ctx=CGContext(data:p.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                              space:MarqoBetaNativePreprocessor.sRGB,
                              bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
                    else { throw Failure.unreadable }
                    ctx.setBlendMode(.copy)
                    ctx.interpolationQuality = .none
                    ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
                }
                status=tensor.withUnsafeMutableBufferPointer(ofType:Float.self){ out,strides in
                    guard strides[1]==side*side,strides[2]==side,strides[3]==1 else { return -1 }
                    return rgba.withUnsafeBufferPointer { input in
                        wt_marqo_rgba(storage,input.baseAddress,input.count,
                                      Int32(w),Int32(h),Int32(orientation),out.baseAddress,out.count)
                    }
                }
            }
            guard status == 0 else { throw Failure.nativeStatus(status) }
            return tensor
        }
    }

    /// Explicit one-shot API; use a scoped Workspace for a sequence.
    static func input(at url:URL,layout:Layout = .strictReference)throws -> MLMultiArray {
        try Workspace().input(at:url,layout:layout)
    }
}
#endif

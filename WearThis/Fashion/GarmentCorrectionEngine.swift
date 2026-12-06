import Accelerate
import CryptoKit
import Foundation

struct GarmentVisualEvidence: Codable, Equatable, Sendable {
    let photoRevision: UUID
    let digest: String
    let modelVersion: String?
    private let embedding: Data?

    init(photoRevision: UUID, digest: String, vector: [Float]?, modelVersion: String? = FashionCLIPInput.semanticRevision) {
        self.photoRevision = photoRevision
        self.digest = digest
        self.modelVersion = vector == nil ? nil : modelVersion
        embedding = vector.map { floats in floats.withUnsafeBytes { Data($0) } }
    }

    var vector: [Float]? {
        guard modelVersion == FashionCLIPInput.semanticRevision, let embedding,
              embedding.count == FashionCLIPInput.dimension * MemoryLayout<Float>.size else { return nil }
        let floats = embedding.withUnsafeBytes { bytes in
            (0..<FashionCLIPInput.dimension).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
        guard floats.allSatisfy(\.isFinite), abs(vDSP.dot(floats, floats) - 1) < 0.01 else { return nil }
        return floats
    }

    static func fingerprint(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

struct GarmentCorrectionEvent: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let garmentID: UUID
    let photoRevision: UUID
    let attribute: GarmentAttribute
    let originalSuggestion: String
    let correctedValue: String
    let categoryScope: GarmentCategory?
    let modelVersion: String
    let taxonomyVersion: Int
    let createdAt: Date
}

struct GarmentCorrectionHistory: Codable, Equatable, Sendable {
    static let maxEvidence = 240
    static let maxEvents = 200
    static let taxonomyVersion = 1

    var enabled = true
    private(set) var events: [GarmentCorrectionEvent] = []
    private(set) var evidence: [GarmentVisualEvidence] = []


    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? container.decode(Bool.self, forKey: .enabled)) ?? true
        events = (try? container.decode([GarmentCorrectionEvent].self, forKey: .events)) ?? []
        evidence = (try? container.decode([GarmentVisualEvidence].self, forKey: .evidence)) ?? []
    }

    func evidence(for photoRevision: UUID?) -> GarmentVisualEvidence? {
        evidence.last { $0.photoRevision == photoRevision }
    }

    mutating func register(_ observation: GarmentVisualEvidence) {
        guard observation.vector != nil, evidence(for: observation.photoRevision) != observation else { return }
        evidence.removeAll { $0.photoRevision == observation.photoRevision }
        evidence.append(observation)
        if evidence.count > Self.maxEvidence {
            let referenced = Set(events.map(\.photoRevision))
            while evidence.count > Self.maxEvidence {
                let index = evidence.firstIndex { !referenced.contains($0.photoRevision) } ?? 0
                evidence.remove(at: index)
            }
        }
    }

    mutating func recordCommittedEdits(_ garment: Garment, previous: Garment?, at date: Date) {
        guard let revision = garment.photoID else { return }
        if let previous {
            events.removeAll {
                guard $0.photoRevision == revision else { return false }
                let incompatible = $0.attribute == .subtype && $0.categoryScope != garment.category
                let reverted = garment.attributeValue($0.attribute) != previous.attributeValue($0.attribute)
                    && garment.attributeValue($0.attribute) != $0.correctedValue
                return incompatible || reverted
            }
        }
        guard enabled, let observation = evidence(for: revision),
              let version = observation.modelVersion, observation.vector != nil else { return }
        for field in [GarmentAttribute.category, .subtype] {
            guard let record = garment.attributeProvenance?[field], record.source == .userEdited,
                  let original = record.original, original.source == .visionModel, original.photoRevision == revision,
                  original.modelVersion == version,
                  previous == nil || garment.attributeValue(field) != previous?.attributeValue(field) else { continue }
            let scope = field == .subtype ? garment.category : nil
            guard original.categoryScope == scope,
                  GarmentCorrectionEngine.isValid(original.value, for: field, category: scope),
                  let corrected = garment.attributeValue(field),
                  GarmentCorrectionEngine.isValid(corrected, for: field, category: scope) else { continue }
            let matching = events.filter { $0.photoRevision == revision && $0.attribute == field }
            if corrected == original.value {
                events.removeAll { $0.photoRevision == revision && $0.attribute == field }
                continue
            }
            if matching.last?.correctedValue == corrected { continue }
            let seen = events.contains {
                $0.photoRevision != revision && $0.attribute == field
                    && evidence(for: $0.photoRevision)?.digest == observation.digest
            }
            guard !seen else { continue }
            events.removeAll { $0.photoRevision == revision && $0.attribute == field }
            let id = GarmentVisualEvidence.fingerprint(Data("\(revision)/\(field.rawValue)/\(corrected)/\(version)".utf8))
            events.append(.init(id: id, garmentID: garment.id, photoRevision: revision, attribute: field,
                                originalSuggestion: original.value, correctedValue: corrected, categoryScope: scope,
                                modelVersion: version, taxonomyVersion: Self.taxonomyVersion, createdAt: date))
            if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
        }
    }

    mutating func invalidate(_ revision: UUID?) {
        guard let revision else { return }
        evidence.removeAll { $0.photoRevision == revision }
        events.removeAll { $0.photoRevision == revision }
    }

    mutating func revoke(_ id: String) { events.removeAll { $0.id == id } }

    mutating func reset() { events.removeAll() }

    mutating func clearDerived() {
        reset()
        evidence.removeAll()
    }

    mutating func recover(garments: [Garment]) {
        let photoIDs = Set(garments.compactMap(\.photoID))
        var seen: Set<UUID> = []
        evidence = Array(evidence.suffix(Self.maxEvidence).reversed().filter {
            photoIDs.contains($0.photoRevision) && seen.insert($0.photoRevision).inserted && $0.vector != nil
        }.reversed())
        let revisions = Set(evidence.map(\.photoRevision))
        let garmentRevisions = Dictionary(garments.compactMap { garment in
            garment.photoID.map { (garment.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        var eventKeys: Set<String> = []
        events = Array(events.suffix(Self.maxEvents).reversed().filter { event in
            guard revisions.contains(event.photoRevision), garmentRevisions[event.garmentID] == event.photoRevision,
                  event.modelVersion == FashionCLIPInput.semanticRevision, event.taxonomyVersion == Self.taxonomyVersion,
                  event.originalSuggestion != event.correctedValue,
                  GarmentCorrectionEngine.isValid(event.originalSuggestion, for: event.attribute, category: event.categoryScope),
                  GarmentCorrectionEngine.isValid(event.correctedValue, for: event.attribute, category: event.categoryScope) else { return false }
            return eventKeys.insert("\(event.photoRevision)/\(event.attribute)").inserted
        }.reversed())
    }
}

enum GarmentCorrectionEngine {
    // Candidate gates remain behind the evaluated prediction switch. These are similarities, not probabilities.
    static let minimumSimilarity: Float = 0.86
    static let nearDuplicateSimilarity: Float = 0.995
    static let minimumAgreement: Float = 0.8
    static let maximumAdjustment = 0.025

    static func isValid(_ value: String, for attribute: GarmentAttribute, category: GarmentCategory?) -> Bool {
        switch attribute {
        case .category:
            category == nil && GarmentCategory.importCategories.contains { $0.rawValue == value }
        case .subtype:
            category.map { FashionSubtype.importOptions(for: $0).contains { $0.rawValue == value } } ?? false
        default:
            false
        }
    }

    static func adjusted(_ scores: [SemanticPrototypeScore], query: GarmentVisualEvidence, attribute: GarmentAttribute,
                         category: GarmentCategory?, history: GarmentCorrectionHistory) -> [SemanticPrototypeScore] {
        guard history.enabled, scores.count >= 2, let queryVector = query.vector else { return scores }
        let permitted = Set(scores.map(\.label))
        let byRevision = Dictionary(history.evidence.map { ($0.photoRevision, $0) }, uniquingKeysWith: { first, _ in first })
        let neighbors = history.events.compactMap { event -> (event: GarmentCorrectionEvent, evidence: GarmentVisualEvidence, vector: [Float], similarity: Float)? in
            guard event.attribute == attribute, event.categoryScope == category, event.modelVersion == query.modelVersion,
                  event.taxonomyVersion == GarmentCorrectionHistory.taxonomyVersion,
                  permitted.contains(event.correctedValue), let reference = byRevision[event.photoRevision],
                  reference.digest != query.digest, let vector = reference.vector else { return nil }
            let similarity = vDSP.dot(queryVector, vector)
            guard similarity >= minimumSimilarity, similarity < nearDuplicateSimilarity else { return nil }
            return (event, reference, vector, similarity)
        }.sorted { a, b in a.similarity == b.similarity ? a.event.id < b.event.id : a.similarity > b.similarity }

        var independent: [(label: String, vector: [Float], weight: Float)] = []
        var digests: Set<String> = []
        for candidate in neighbors {
            guard !digests.contains(candidate.evidence.digest),
                  !independent.contains(where: { vDSP.dot(candidate.vector, $0.vector) >= nearDuplicateSimilarity }) else { continue }
            independent.append((candidate.event.correctedValue, candidate.vector, candidate.similarity - minimumSimilarity + 0.01))
            digests.insert(candidate.evidence.digest)
            if independent.count == 6 { break }
        }
        guard independent.count >= 2 else { return scores }
        let weightByLabel = independent.reduce(into: [String: Float]()) { $0[$1.label, default: 0] += $1.weight }
        let sorted = weightByLabel.sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }
        let totalWeight = independent.reduce(0) { $0 + $1.weight }
        guard let winner = sorted.first, winner.value / totalWeight >= minimumAgreement,
              independent.filter({ $0.label == winner.key }).count >= 2 else { return scores }
        let adjustment = maximumAdjustment * Double(winner.value / totalWeight)
            * min(1, Double(winner.value) / 0.15)
        return scores.map {
            .init(group: $0.group, label: $0.label, score: $0.score + ($0.label == winner.key ? adjustment : 0))
        }
    }
}

import CryptoKit
import Foundation

struct SignatureLook: Codable, Equatable, Identifiable, Sendable {
    enum Origin: String, Codable, Sendable { case collection, favorite, recurrence, personal }

    let id: String
    let outfit: Outfit
    let collectionID: String?
    let recipeIDs: [String]
    let knowledgeVersion: String
    let createdContext: RecommendationContext
    let origin: Origin
    var pinned: Bool
    var favorite: Bool
    var fingerprint: String

    static func combination(_ outfit: Outfit) -> String {
        let base = outfit.pieces.map(\.uuidString).sorted().joined(separator: "|")
        var identity = base
        if let placements = outfit.layering, !placements.isEmpty {
            let arrangement = placements.map { "\($0.role.rawValue):\($0.garmentID.uuidString)" }.sorted()
            identity += "#layers:" + arrangement.joined(separator: "|")
        }
        if !outfit.wearStyleIdentity.isEmpty { identity += "#style:" + outfit.wearStyleIdentity }
        return identity
    }

    var combination: String { Self.combination(outfit) }

    func isPresent(in wardrobe: [Garment]) -> Bool { outfit.isComplete(in: wardrobe) }
}

struct SignaturePreferences: Codable, Equatable, Sendable {
    var style: FashionStyle?
    var color: GarmentColor?
    var silhouette: FashionSilhouette?
    var formality: FashionDressCode?

    func preferredIDs(in wardrobe: [Garment]) -> Set<UUID> {
        Set(wardrobe.compactMap { garment in
            guard garment.isAvailable else { return nil }
            let piece = FashionPiece(garment)
            if let style, piece.styles.contains(style) { return garment.id }
            if let color, garment.color == color { return garment.id }
            if let silhouette, piece.silhouette == silhouette { return garment.id }
            if let formality, let value = piece.formality, abs(value - formality.formality) <= 0.13 { return garment.id }
            return nil
        })
    }

    var fingerprintParts: [String] {
        [style?.rawValue ?? "", color?.rawValue ?? "", silhouette?.rawValue ?? "", formality?.rawValue ?? ""]
    }
}

struct SignatureLookArchive: Codable, Equatable, Sendable {
    var version = 1
    var looks: [SignatureLook] = []
    var suggestions: [String: SignatureLook] = [:]
    var hiddenCollections: Set<String> = []
    var preferences: SignaturePreferences?
    var personalSuggestion: SignatureLook?

    /// These are proposals, not inferred likes; only explicit favorite/pin makes a retained look.
    static func recurring(from records: [WearRecord]) -> [Outfit] {
        let groups = Dictionary(grouping: records) { SignatureLook.combination($0.outfit) }
        return groups.compactMap { _, records in
            guard Set(records.map(\.day)).count >= 3 else { return nil }
            return records.sorted {
                if $0.day != $1.day { return $0.day > $1.day }
                return $0.outfit.occasion.rawValue < $1.outfit.occasion.rawValue
            }.first?.outfit
        }.sorted { SignatureLook.combination($0) < SignatureLook.combination($1) }
    }

    mutating func save(_ look: SignatureLook, pinned: Bool, favorite: Bool) {
        if let index = looks.firstIndex(where: { $0.combination == look.combination }) {
            looks[index].pinned = pinned || looks[index].pinned
            looks[index].favorite = favorite || looks[index].favorite
        } else {
            var retained = look
            retained.pinned = pinned
            retained.favorite = favorite
            looks.append(retained)
        }
    }

    mutating func setPinned(_ id: String, to value: Bool) {
        guard let index = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[index].pinned = value
        looks.removeAll { !$0.pinned && !$0.favorite }
    }
}

enum SignatureLookFingerprint {
    static func make(wardrobe: [Garment], context: RecommendationContext, locks: Set<UUID>,
                     taste: TasteHistory, version: String, preferences: SignaturePreferences? = nil) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Season, not launch day, drives this identity. Ordinary PFIE can still
        // use the actual date for a wear action after revalidation.
        var payload: [[String]] = [[version, String(FashionRules.version), context.occasion?.rawValue ?? "", context.timeZoneID,
                                    context.season?.rawValue ?? "", context.requiredSeason?.rawValue ?? "",
                                    context.conditions.currentTemperature.map { String($0) } ?? "",
                                    (try? encoder.encode(context.conditions)).flatMap { String(data: $0, encoding: .utf8) } ?? ""]]
        payload.append(locks.map(\.uuidString).sorted())
        payload.append(preferences?.fingerprintParts ?? [])
        for item in wardrobe.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            var row = [item.id.uuidString, String(item.isAvailable), item.category.rawValue]
            row += GarmentAttribute.allCases.filter { $0 != .name }.map { field in
                [field.rawValue, item.attributeValue(field) ?? "", item.attributeProvenance?[field]?.source.rawValue ?? ""]
                    .joined(separator: "=")
            }
            if let ontology = item.resolvedOntology, let data = try? encoder.encode(ontology) {
                row.append(String(decoding: data, as: UTF8.self))
            }
            payload.append(row)
        }
        let eventSignatures = taste.events.map { "\($0.id.uuidString):\($0.kind.rawValue)" }.sorted()
        payload.append([String(taste.enabled)] + eventSignatures)
        guard let data = try? encoder.encode(payload) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class SignatureLookFile {
    let url: URL

    init(url: URL) {
        self.url = url
    }

    func read() throws -> SignatureLookArchive {
        do {
            let value = try JSONDecoder().decode(SignatureLookArchive.self, from: Data(contentsOf: url))
            guard value.version == 1 else { throw TimelessCatalog.Invalid.document }
            return value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return .init() }
    }

    @discardableResult
    func update(_ body: (inout SignatureLookArchive) -> Void) throws -> SignatureLookArchive {
        var current = try read()
        body(&current)
        let bytes = try JSONEncoder().encode(current)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        return current
    }
}

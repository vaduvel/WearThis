import CryptoKit
import Foundation

actor RecommendationCache {
    private struct Entry {
        let value: RecommendationResult
        let expires: Date
    }

    private let capacity: Int
    private var entries: [String: Entry] = [:]
    private var order: [String] = []

    init(capacity: Int = 32) { self.capacity = max(1, capacity) }

    func value(for key: String, now: Date = Date()) -> RecommendationResult? {
        guard let entry = entries[key] else { return nil }
        order.removeAll { $0 == key }
        guard entry.expires > now else {
            entries.removeValue(forKey: key)
            return nil
        }
        order.append(key)
        return entry.value
    }

    func insert(_ result: RecommendationResult, for key: String, now: Date = Date(), lifetime: TimeInterval = 30 * 60) {
        guard result.issue != .cancelled else { return }
        order.removeAll { $0 == key }
        order.append(key)
        entries[key] = Entry(value: result, expires: now.addingTimeInterval(lifetime))
        if order.count > capacity { entries.removeValue(forKey: order.removeFirst()) }
    }

    func clear() {
        entries.removeAll()
        order.removeAll()
    }
}

extension RecommendationRequest {
    func fingerprint(revision: UInt64) -> String {
        func key(_ ids: Set<UUID>) -> String { ids.map(\.uuidString).sorted().joined(separator: ",") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let contextKey = (try? encoder.encode(context)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let model = FashionFeatures.fashionCLIPEnabled ? FashionCLIPInput.modelVersion : "rules"
        let contextParts = [
            String(revision), String(FashionRules.version), String(TasteFeatures.version), model, contextKey, mode.rawValue,
            key(requiredIDs), key(excludedIDs), poolIDs.map(key) ?? "*", previous.map(\.stylingIdentity) ?? "", wearStyleReference.map(\.stylingIdentity) ?? "",
        ]
        var varietyParts = [
            avoiding.suffix(7).map { key($0.pieces) }.joined(separator: ";"),
            shown.map(key).sorted().joined(separator: ";"),
            key(preferredIDs), excludedOutfits.map(key).sorted().joined(separator: ";"),
            String(limit), String(minimumQuality), String(operationLimit), refinement?.rawValue ?? "", currentOutfitFeedback?.rawValue ?? "",
        ]
        if intentionalLayering { varietyParts.append("intentional-layers-v1") }
        let payload = (contextParts + varietyParts).map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

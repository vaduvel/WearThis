import CoreFoundation
import Foundation

/// Experimental host-only implementation of the versioned feature contract.
/// This module imports no WearThis state and never reads supervision fields.
struct NeuralStylistFeatureEncoder {
    typealias Object = [String: Any]

    enum ContractError: LocalizedError, Equatable {
        case malformed(String)
        case invalidEmbedding(String)
        var errorDescription: String? {
            switch self {
            case .malformed(let details): return "Invalid feature contract input: \(details)"
            case .invalidEmbedding(let details): return "Invalid visual embedding: \(details)"
            }
        }
    }

    struct Descriptor: Decodable {
        enum Kind: String, Decodable { case category, multi, number, bool }
        let key: String
        let kind: Kind
        let values: [String]?
        let min: Double?
        let max: Double?

        var width: Int {
            switch kind {
            case .category, .multi: return (values?.count ?? 0) + 1
            case .number, .bool: return 2
            }
        }

        func validated() throws {
            guard !key.isEmpty, !key.split(separator: ".", omittingEmptySubsequences: false).contains(where: \.isEmpty) else {
                throw ContractError.malformed("empty descriptor key segment in \(key)")
            }
            switch kind {
            case .category, .multi:
                guard let values, !values.isEmpty, !values.contains(""), Set(values).count == values.count else {
                    throw ContractError.malformed("invalid vocabulary: \(key)")
                }
            case .number:
                guard let min, let max, min.isFinite, max.isFinite, min < max, (max-min).isFinite else {
                    throw ContractError.malformed("invalid normalization bounds: \(key)")
                }
            case .bool: break
            }
        }

        func value(in dict: Object) -> Any? {
            key.split(separator: ".").reduce(dict as Any?) { value, component in
                (value as? Object)?[String(component)]
            }
        }

        func encode(_ source: Object) -> [Float] {
            var out = [Float](repeating: 0, count: width)
            let raw = value(in: source)
            switch kind {
            case .category:
                guard let token = raw as? String, let i = values?.firstIndex(of: token) else { return out }
                out[i] = 1
            case .multi:
                guard let tokens = raw as? [Any], let values else { return out }
                var matched = false
                for token in tokens {
                    guard let text = token as? String, let i = values.firstIndex(of: text) else { continue }
                    out[i] = 1
                    matched = true
                }
                guard matched else { return out }
            case .number:
                guard let num = NeuralStylistFeatureEncoder.number(raw), let min, let max else { return out }
                out[0] = Float((Swift.min(Swift.max(num, min), max)-min)/(max-min))
            case .bool:
                guard let num = raw as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() else { return out }
                out[0] = num.boolValue ? 1 : 0
            }
            out[width-1] = 1
            return out
        }
    }

    struct Schema: Decodable {
        let version: String
        let slots: Int
        let visualDimensions: Int
        let itemFields: [Descriptor]
        let contextFields: [Descriptor]
        let relationFields: [Descriptor]

        enum CodingKeys: String, CodingKey {
            case version, slots
            case visualDimensions = "visual_dim"
            case itemFields = "item_fields"
            case contextFields = "context_fields"
            case relationFields = "relation_fields"
        }

        func validated() throws {
            let supported = ["wearthis-neural-stylist/features-v2.0.0", "wearthis-neural-stylist/features-v2.0.1", "wearthis-neural-stylist/features-v2.0.2"]
            guard supported.contains(version), slots == 12, visualDimensions == 768 else {
                throw ContractError.malformed("unsupported version, slot capacity, or visual dimension")
            }
            guard itemFields.first?.key == "role", itemFields.first?.kind == .category else {
                throw ContractError.malformed("the first item field must be the canonical role")
            }
            for group in [itemFields, contextFields, relationFields] {
                guard Set(group.map(\.key)).count == group.count else {
                    throw ContractError.malformed("descriptor keys repeat in a field group")
                }
                for descriptor in group {
                    try descriptor.validated()
                }
            }
        }
    }

    struct Example: Encodable {
        let id: String
        let a: Side
        let b: Side
    }

    struct Side: Encodable {
        var visual: [[Float]]
        var metadata: [[Float]]
        var mask: [Float]
        var visualPresent: [Float]
        var context: [Float]
        var relation: [Float]

        enum CodingKeys: String, CodingKey {
            case visual, metadata, mask, context, relation
            case visualPresent = "visual_present"
        }
    }

    static let maxItems = 12
    static let visualDimensions = 768
    let schema: Schema

    init(schema: Schema) throws {
        try schema.validated()
        self.schema = schema
    }

    static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    private static func visualVector(_ raw: Any?, item: String) throws -> [Float]? {
        if raw == nil || raw is NSNull { return nil }
        guard let raw = raw as? [Any], raw.count == visualDimensions else {
            throw ContractError.invalidEmbedding("\(item) is not a \(visualDimensions)-value vector")
        }
        let values = raw.compactMap(number)
        guard values.count == visualDimensions else {
            throw ContractError.invalidEmbedding("\(item) contains a nonfinite, Boolean, or nonnumeric value")
        }
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 0 else {
            throw ContractError.invalidEmbedding("\(item) has zero or nonfinite L2 norm")
        }
        return values.map { Float($0 / norm) }
    }

    private func side(items: Any?, context: [Float], evidence: Object) throws -> Side {
        guard let items = items as? [Object], (1...Self.maxItems).contains(items.count) else {
            throw ContractError.malformed("outfit must be an object array with at most \(Self.maxItems) entries")
        }
        let metadataWidth = schema.itemFields.reduce(0) { $0 + $1.width }
        var side = Side(
            visual: Array(repeating: Array(repeating: 0, count: Self.visualDimensions), count: Self.maxItems),
            metadata: Array(repeating: Array(repeating: 0, count: metadataWidth), count: Self.maxItems),
            mask: Array(repeating: 0, count: Self.maxItems), visualPresent: Array(repeating: 0, count: Self.maxItems),
            context: context, relation: schema.relationFields.flatMap { $0.encode(evidence) }
        )
        var seen = Set<String>()
        let allowedRoles = Set(schema.itemFields[0].values ?? [])
        for (i, item) in items.enumerated() {
            guard let itemID = item["id"] as? String, !itemID.isEmpty, seen.insert(itemID).inserted else {
                throw ContractError.malformed("duplicate or invalid garment ID")
            }
            guard let role = item["role"] as? String, allowedRoles.contains(role) else {
                throw ContractError.malformed("invalid role")
            }
            side.mask[i] = 1
            side.metadata[i] = schema.itemFields.flatMap { $0.encode(item) }
            if let vector = try Self.visualVector(item["embedding"], item: (item["id"] as? String) ?? "item \(i)") {
                side.visual[i] = vector
                side.visualPresent[i] = 1
            }
        }
        return side
    }

    func encode(_ row: Object) throws -> Example {
        guard let id = row["id"] as? String, !id.isEmpty else { throw ContractError.malformed("missing row id") }
        let rawContext = row["context"] ?? [:] as Object
        guard let contextObject = rawContext as? Object else {
            throw ContractError.malformed("context must be an object")
        }
        let context = schema.contextFields.flatMap { $0.encode(contextObject) }
        return Example(id: id,
            a: try side(items: row["a"], context: context, evidence: (row["a_evidence"] as? Object) ?? [:]),
            b: try side(items: row["b"], context: context, evidence: (row["b_evidence"] as? Object) ?? [:]))
    }
}

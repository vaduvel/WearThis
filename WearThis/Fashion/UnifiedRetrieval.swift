import Accelerate
import CryptoKit
import Foundation

/// Validation-selected complementary-retrieval heads. No fitted model is used
/// to judge complete outfits or infer garment properties.
struct UnifiedRetrieval: Decodable, Sendable {
    struct Head: Decodable, Sendable {
        let weights: [String: [Float]]
        let source: String

        func valid(hybrid: Bool) -> Bool {
            let expected = ["visual.0.weight": 768 * 64, "query.0.weight": 97 * 64, "roles.weight": 120]
            let branches = hybrid ? ["visual", "query", "metadata"] : ["visual", "query"]
            guard source.count == 64, expected.allSatisfy({ weights[$0.key]?.count == $0.value }) else { return false }
            if hybrid && (weights["words.weight"]?.count != 4096 * 24 || weights["metadata.0.weight"]?.count != 24 * 64) { return false }
            return branches.allSatisfy { name in
                [(".0.bias", 64), (".1.weight", 64), (".1.bias", 64), (".3.weight", 4096), (".3.bias", 64)]
                    .allSatisfy { weights[name + $0.0]?.count == $0.1 }
            } && weights.values.allSatisfy { $0.allSatisfy(\.isFinite) }
        }

        private func affine(_ x: [Float], stem: String) -> [Float] {
            guard let matrix = weights[stem + ".weight"], let bias = weights[stem + ".bias"] else { return [] }
            var output = bias
            matrix.withUnsafeBufferPointer { a in
                x.withUnsafeBufferPointer { b in
                    output.withUnsafeMutableBufferPointer { c in
                        cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(bias.count), Int32(x.count),
                                    1, a.baseAddress, Int32(x.count), b.baseAddress, 1, 1, c.baseAddress, 1)
                    }
                }
            }
            return output
        }

        private func project(_ x: [Float], _ name: String) -> [Float] {
            let hidden = affine(x, stem: name + ".0")
            let mean = vDSP.mean(hidden)
            let variance = vDSP.mean(hidden.map { ($0 - mean) * ($0 - mean) })
            let gain = weights[name + ".1.weight"]!, bias = weights[name + ".1.bias"]!
            let activation = hidden.indices.map { index -> Float in
                let z = (hidden[index] - mean) / sqrt(variance + 0.00001) * gain[index] + bias[index]
                return 0.5 * z * (1 + erff(z / sqrt(2)))
            }
            return affine(activation, stem: name + ".3")
        }

        func article(_ embedding: [Float], tokens: [Int]?) -> [Float] {
            let image = project(embedding, "visual")
            guard let tokens, let words = weights["words.weight"] else { return image }
            var average = Array(repeating: Float(0), count: 24)
            for token in tokens { for i in average.indices { average[i] += words[token * 24 + i] } }
            average = average.map { $0 / Float(max(1, tokens.count)) }
            let metadata = project(average, "metadata")
            return zip(image, metadata).map { ($0 + $1) * 0.5 }
        }

        func query(prefix: [[Float]], role: Int, context: [Float]) -> [Float]? {
            guard !prefix.isEmpty, let roles = weights["roles.weight"] else { return nil }
            var average = Array(repeating: Float(0), count: 64)
            for vector in prefix { for i in average.indices { average[i] += vector[i] } }
            average = average.map { $0 / Float(prefix.count) }
            return Self.unit(project(average + Array(roles[role * 12..<(role + 1) * 12]) + context, "query"))
        }

        static func unit(_ values: [Float]) -> [Float] {
            let norm = sqrt(vDSP.dot(values, values))
            return values.map { $0 / max(norm, 1e-12) }
        }
    }

    private let schema: Int
    let models: [String: Head]
    private let tokens: [String: [Int]]
    private let patterns: [String: Int]
    private let materials: [String: Int]

    static func load(_ file: URL, checksum: URL) -> Self? {
        guard let data = try? Data(contentsOf: file), data.count < 8_000_000,
              let expected = try? String(contentsOf: checksum, encoding: .utf8),
              String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()) ==
                  expected.trimmingCharacters(in: .whitespacesAndNewlines),
              let bank = try? JSONDecoder().decode(Self.self, from: data), bank.schema == 1,
              bank.models["visual"]?.valid(hybrid: false) == true, bank.models["hybrid"]?.valid(hybrid: true) == true,
              bank.tokens.values.allSatisfy({ $0.count <= 28 && $0.allSatisfy { (1..<4096).contains($0) } }),
              (Array(bank.patterns.values) + Array(bank.materials.values)).allSatisfy({ (1..<4096).contains($0) })
        else { return nil }
        return bank
    }

    func descriptors(_ piece: FashionPiece) -> [Int] {
        let role = piece.role.rawValue
        let subtype = piece.subtype?.rawValue ?? FashionTemplate.accessorySlot(piece) ?? role
        let color = piece.garment.color.rawValue
        var result = tokens["\(role)|\(subtype)|\(color)"] ?? tokens["\(role)|\(role)|\(color)"] ?? []
        if let pattern = piece.pattern?.rawValue, let index = patterns[pattern], !result.contains(index) { result.append(index) }
        if let material = piece.material.flatMap({ materials[String(describing: $0)] }), let prefix = materials["material"] {
            result += [prefix, material].sorted()
        }
        return Array(result.prefix(28))
    }

    static func roleIndex(_ item: FashionPiece) -> Int {
        switch item.role {
        case .top: 0
        case .bottom: 1
        case .onePiece: 2
        case .footwear: 3
        case .midLayer: 4
        case .outerwear: 5
        case .accessory:
            switch FashionTemplate.accessorySlot(item) {
            case "bag": 6
            case "belt": 7
            case "scarf": 8
            default: 9
            }
        case .unknown: 9
        }
    }

    static func contextVector(_ context: RecommendationContext) -> [Float] {
        var result = Array(repeating: Float(0), count: 21)
        if let season = WearSeason.allCases.firstIndex(of: context.season ?? context.day.season) { result[season] = 1 }
        switch context.conditions.styleDirection {
        case .minimalist: result[4] = 1
        case .classic, .business: result[5] = 1
        case .smartCasual: result[5] = 1; result[12] = 1
        case .streetwear: result[6] = 1
        case .sporty: result[7] = 1
        case .formal: result[8] = 1
        case .casual: result[12] = 1
        case nil: result[13] = 1
        }
        switch context.occasion {
        case .office: result[14] = 1
        case .event: result[15] = 1; result[16] = 1
        case .errands, .goingOut: result[17] = 1
        case .vacation: result[18] = 1
        case nil: result[20] = 1
        }
        return result
    }
}

// Offline diagnostic only. This file is not part of an app target.
enum SmartImportHybrid {
    static let policy = "category-cosine-0.65+best-compatible-subtype-cosine-0.35"
    static let categoryWeight = 0.65
    static let subtypeWeight = 0.35

    struct Score: Equatable {
        let label: String
        let similarity: Double
    }

    static func rank(categories: [Score], subtypes: [Score],
                     compatibleSubtypes: [String: Set<String>]) -> [Score] {
        let validSubtypes = subtypes.filter { $0.similarity.isFinite }
        return categories.compactMap { category -> Score? in
            guard category.similarity.isFinite, let compatible = compatibleSubtypes[category.label],
                  let best = validSubtypes.lazy.filter({ compatible.contains($0.label) })
                    .map(\.similarity).max() else { return nil }
            let fused = category.similarity * categoryWeight + best * subtypeWeight
            guard fused.isFinite else { return nil }
            return Score(label: category.label, similarity: fused)
        }
        .sorted { first, second in
            first.similarity == second.similarity
                ? first.label < second.label
                : first.similarity > second.similarity
        }
    }
}

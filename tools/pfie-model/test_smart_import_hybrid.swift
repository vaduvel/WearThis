@main
struct SmartImportHybridSmoke {
    static func main() {
        let compatibility: [String: Set<String>] = [
            "shirts": ["blouse", "tee"],
            "trousers": ["jeans"],
            "skirts": ["skater"],
        ]
        let categories: [SmartImportHybrid.Score] = [
            .init(label: "shirts", similarity: 0.30), .init(label: "trousers", similarity: 0.37),
            .init(label: "skirts", similarity: 0.39), .init(label: "unknown", similarity: 0.99),
        ]
        let subtypes: [SmartImportHybrid.Score] = [
            .init(label: "blouse", similarity: 0.58), .init(label: "tee", similarity: 0.51),
            .init(label: "jeans", similarity: 0.20), .init(label: "skater", similarity: .nan),
            .init(label: "unmapped", similarity: 0.99),
        ]
        let rank = SmartImportHybrid.rank(categories: categories, subtypes: subtypes, compatibleSubtypes: compatibility)
        precondition(rank.map(\.label) == ["shirts", "trousers"])
        precondition(abs(rank[0].similarity - (0.30 * 0.65 + 0.58 * 0.35)) < 0.000001)
        let tied = SmartImportHybrid.rank(
            categories: [.init(label: "trousers", similarity: 0.3), .init(label: "shirts", similarity: 0.3)],
            subtypes: [.init(label: "blouse", similarity: 0.3), .init(label: "jeans", similarity: 0.3)],
            compatibleSubtypes: compatibility
        )
        precondition(tied.map(\.label) == ["shirts", "trousers"])
        precondition(SmartImportHybrid.rank(categories: categories, subtypes: [], compatibleSubtypes: compatibility).isEmpty)
        print("Experimental Smart Import hybrid policy smoke passed.")
    }
}

import CryptoKit
import Foundation

private struct Study: Decodable {
    struct Wardrobe: Decodable {
        let id: String
        let garments: [Garment]
        var profiles: [UUID: FashionImageProfile]?
        var wear: [WearRecord]?
        var taste: TasteHistory?
    }

    struct Scenario: Decodable {
        let id: String
        let wardrobe: String
        let context: RecommendationContext
        var requiredIDs: Set<UUID>?
        var excludedIDs: Set<UUID>?
        var strictSeason: Bool?
    }

    let wardrobes: [Wardrobe]
    let cases: [Scenario]
    var holdout: [Choice]?

    struct Choice: Decodable {
        let caseID: String
        let timestamp: Date
        let chosen: [UUID]
        let declined: [UUID]
    }
}

private struct Candidate: Encodable {
    let wardrobe: String
    let scenario: String
    let variant: String
    let rank: Int
    let outfit: [UUID]
    let coreKey: String
    let hardViolations: Int
    let latencyMS: Double
}

private struct Prediction: Encodable {
    let qualityOnly: Double
    let personalized: Double
}

private struct Export: Encodable {
    let candidates: [Candidate]
    let holdout: [Prediction]
}

@main
struct ExportCandidates {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileReadInvalidFileName) }
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let study = try JSONDecoder().decode(Study.self, from: Data(contentsOf: input))
        var rows: [Candidate] = []
        var holdout: [Prediction] = []
        for scenario in study.cases {
            guard let wardrobe = study.wardrobes.first(where: { $0.id == scenario.wardrobe }),
                  Set(wardrobe.garments.map(\.id)).count == wardrobe.garments.count else { throw CocoaError(.coderInvalidValue) }
            let pieces = Dictionary(uniqueKeysWithValues: wardrobe.garments.map {
                ($0.id, FashionPiece($0, profile: wardrobe.profiles?[$0.id]))
            })
            let engine = OutfitRecommender(wardrobe: wardrobe.garments, profiles: wardrobe.profiles ?? [:], wear: wardrobe.wear ?? [])
            let required = scenario.requiredIDs ?? []
            let excluded = scenario.excludedIDs ?? []
            let request = RecommendationRequest(context: scenario.context, requiredIDs: required, excludedIDs: excluded, limit: 3)
            let start = ContinuousClock.now
            let outfits = engine.result(for: request).candidates.map { $0.outfit.garmentIDs }
            #if PFIE_V1
            let version = "pfie_v1"
            #else
            let version = "pfie_v1_1"
            #endif
            func record(_ outfits: [[UUID]], variant: String, start: ContinuousClock.Instant) {
                let elapsed = (ContinuousClock.now - start).components
                let latency = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
                for (index, outfit) in outfits.enumerated() {
                    let garments = outfit.compactMap { pieces[$0] }
                    let ids = Set(outfit)
                    let violations = garments.filter { !eligible($0, in: scenario) }.count
                        + (required.isSubset(of: ids) ? 0 : 1)
                        + (ids.count == garments.count && FashionTemplate.isComplete(garments) ? 0 : 1)
                    rows.append(.init(wardrobe: wardrobe.id, scenario: scenario.id, variant: variant, rank: index + 1,
                                      outfit: outfit, coreKey: garments.filter(\.role.isCore).map { $0.id.uuidString }.sorted().joined(separator: "|"),
                                      hardViolations: violations, latencyMS: latency))
                }
            }
            record(outfits, variant: version, start: start)
            #if !PFIE_V1
            let random = ContinuousClock.now
            let pool = baselines(Array(pieces.values), scenario: scenario)
            record(pool.prefix(3).map { $0.map(\.id) }, variant: "random_eligible", start: random)
            let simple = ContinuousClock.now
            let scored: [(index: Int, score: Double)] = pool.enumerated().map { entry in
                let (index, pieces) = entry
                let quality = FashionScoring.quality(pieces, context: scenario.context)
                let formality = quality.occasion ?? 0.60
                let score = (quality.color + formality) / 2
                return (index: index, score: score)
            }
            let ranked = scored.sorted { a, b in a.score == b.score ? a.index < b.index : a.score > b.score }
            record(ranked.prefix(3).map { pool[$0.index].map(\.id) }, variant: "color_formality", start: simple)
            for choice in study.holdout ?? [] where choice.caseID == scenario.id {
                if let prediction = predict(choice, scenario: scenario, pieces: pieces, history: wardrobe.taste) {
                    holdout.append(prediction)
                }
            }
            #endif
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try FileHandle.standardOutput.write(contentsOf: encoder.encode(Export(candidates: rows, holdout: holdout)))
    }

    private static func eligible(_ piece: FashionPiece, in scenario: Study.Scenario) -> Bool {
        guard piece.garment.isAvailable, !(scenario.excludedIDs ?? []).contains(piece.id), piece.role != .unknown else { return false }
        if scenario.strictSeason == true, !piece.isSeasonal(scenario.context.season) { return false }
        if scenario.context.conditions.strictDressCode, piece.role != .accessory,
           let formality = piece.formality, let target = scenario.context.targetFormality, abs(formality - target) > 0.30 { return false }
        return true
    }

    #if !PFIE_V1
    private static func predict(_ choice: Study.Choice, scenario: Study.Scenario, pieces: [UUID: FashionPiece],
                                history: TasteHistory?) -> Prediction? {
        guard let history, history.enabled else { return nil }
        let prior = TasteHistory(events: history.events.filter {
            $0.timestamp < choice.timestamp && ($0.targetDay ?? $0.day) <= scenario.context.day
        })
        let context = scenario.context
        let snapshot = TasteSnapshot(history: prior)
        let weight = snapshot.personalWeight(in: context)
        func scores(_ ids: [UUID]) -> (Double, Double)? {
            let items = FashionTemplate.sorted(ids.compactMap { pieces[$0] })
            guard items.count == ids.count, FashionTemplate.isComplete(items), items.allSatisfy({ eligible($0, in: scenario) }),
                  (scenario.requiredIDs ?? []).isSubset(of: Set(ids)) else { return nil }
            let quality = FashionScoring.quality(items, context: context).score
            let probability = snapshot.preference(TasteFeatures(pieces: items), in: context)
            return (quality, (0.90 - weight) * quality + weight * probability)
        }
        guard Set(choice.chosen) != Set(choice.declined), let chosen = scores(choice.chosen), let declined = scores(choice.declined) else {
            return nil
        }
        func correct(_ lhs: Double, _ rhs: Double) -> Double {
            if abs(lhs - rhs) <= 0.000_001 { return 0.5 }
            return lhs > rhs ? 1 : 0
        }
        return Prediction(qualityOnly: correct(chosen.0, declined.0), personalized: correct(chosen.1, declined.1))
    }

    private static func baselines(_ pieces: [FashionPiece], scenario: Study.Scenario) -> [[FashionPiece]] {
        func key(_ value: String) -> [UInt8] { Array(SHA256.hash(data: Data(value.utf8))) }
        let seed = scenario.wardrobe + "/" + scenario.id
        let available = pieces.filter { eligible($0, in: scenario) }.map { ($0, key(seed + $0.id.uuidString)) }
            .sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
        let required = scenario.requiredIDs ?? []
        let locks = available.filter { required.contains($0.id) }
        guard locks.count == required.count, FashionTemplate.canKeep(locks) else { return [] }
        let options = Dictionary(grouping: available, by: \.role)
        let locked = Dictionary(grouping: locks, by: \.role)
        let needed = Set(locked.keys.filter(\.isCore))
        let extras = locks.filter { !$0.role.isCore }
        var combinations: [[FashionPiece]] = []
        for template in FashionTemplate.bases where needed.isSubset(of: Set(template)) {
            let groups = template.map { locked[$0] ?? options[$0, default: []] }
            let product = groups.reduce(1) { $0 * $1.count }
            guard product > 0 else { continue }
            let count = min(product, 600)
            for index in 0..<count {
                var position = index * product / count
                let items = groups.map { group -> FashionPiece in
                    let item = group[position % group.count]
                    position /= group.count
                    return item
                }
                combinations.append(FashionTemplate.sorted(items + extras))
            }
        }
        return combinations.map { pieces in
            (pieces, key(seed + pieces.map { $0.id.uuidString }.joined(separator: "|")))
        }.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
    }
    #endif
}

#if os(macOS)
extension String {
    // OfficeCalendar also compiles here without the SwiftUI Today view.
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
#endif

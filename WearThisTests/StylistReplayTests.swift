import Foundation
import XCTest
@testable import WearThis

/// Optional owner-run benchmark. The private fixture and output live only in
/// this test host's Documents directory. Ordinary regression tests use generated data.
final class StylistReplayTests: XCTestCase {
    struct Wardrobe: Decodable {
        let id: String
        let garments: [Garment]
        var profiles: [UUID: FashionImageProfile]?
        var taste: TasteHistory?
        var wear: [WearRecord]?
    }

    struct Scenario: Decodable {
        let id: String
        let wardrobe: String
        let context: RecommendationContext
        var requiredIDs: Set<UUID>?
        var excludedIDs: Set<UUID>?
        var poolIDs: Set<UUID>?
        var previousIDs: [UUID]?
    }

    struct Study: Decodable {
        let wardrobes: [Wardrobe]
        let cases: [Scenario]
    }

    func testPrivateFourArmReplay() throws {
        let directory = URL.documentsDirectory
        let path = directory.appendingPathComponent("pfie21-input.json")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Private replay fixture not staged.") }
        let study = try JSONDecoder().decode(Study.self, from: Data(contentsOf: path))
        XCTAssertNotNil(ExpertKnowledgePack.bundled)
        var rows = [[String: Any]]()
        for (index, scenario) in study.cases.enumerated() {
            let shelf = try XCTUnwrap(study.wardrobes.first { $0.id == scenario.wardrobe })
            let locks = scenario.requiredIDs ?? []
            let excluded = scenario.excludedIDs ?? []
            let pieces = shelf.garments.map { FashionPiece($0, profile: shelf.profiles?[$0.id]) }
            let previous = scenario.previousIDs.map { Outfit(occasion: scenario.context.occasion ?? .office, garmentIDs: $0) }
            let req = RecommendationRequest(context: scenario.context, requiredIDs: locks, excludedIDs: excluded,
                poolIDs: scenario.poolIDs, previous: previous, limit: 3, mode: previous == nil ? .daily : .regenerate)
            // Counterbalance the order of the four arms across scenarios.
            for offset in 0..<4 {
                let arm = StylistArm.allCases[(index + offset) % 4]
                let engine = OutfitRecommender(wardrobe: shelf.garments, profiles: shelf.profiles ?? [:], wear: shelf.wear ?? [],
                    taste: shelf.taste.map { TasteSnapshot(history: $0) } ?? .empty, expertMode: .off, stylistArm: arm)
                let start = ContinuousClock.now
                let result = engine.result(for: req)
                let elapsed = (ContinuousClock.now - start).components
                let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                let candidates = result.candidates
                for candidate in candidates {
                    let ids = candidate.outfit.pieces
                    let selected = pieces.filter { ids.contains($0.id) }
                    XCTAssertTrue(FashionTemplate.isComplete(selected))
                    XCTAssertEqual(selected.count, candidate.outfit.garmentIDs.count)
                    XCTAssertTrue(locks.isSubset(of: ids) && ids.isDisjoint(with: excluded) && ids != previous?.pieces)
                    XCTAssertTrue(selected.allSatisfy { $0.garment.isAvailable && FashionEligibility.allows($0, in: scenario.context) })
                    if let pool = scenario.poolIDs { XCTAssertTrue(ids.isSubset(of: pool)) }
                }
                var record: [String: Any] = ["case": scenario.id, "wardrobe": shelf.id, "arm": arm.rawValue,
                    "ms": ms, "peakRSSBytes": usage.ru_maxrss, "thermal": ProcessInfo.processInfo.thermalState.rawValue,
                    "ops": result.operations, "ranked": candidates.map { $0.outfit.garmentIDs.map(\.uuidString) },
                    "scores": candidates.map(\.score), "reasons": candidates.map { $0.reasons.map(\.title) },
                    "recipes": result.stylistTrace?.recipes ?? 0, "editAttempts": result.stylistTrace?.editAttempts ?? 0,
                    "improvingEdits": result.stylistTrace?.improvedEdits ?? 0,
                    "findings": result.stylistTrace?.topFindings ?? [], "approximate": result.approximate]
                record["confidence"] = result.stylistTrace?.topConfidence
                record["issue"] = result.issue.map { String(describing: $0) }
                if scenario.wardrobe == "owner-seven", arm == .baseline {
                    var insertions = [[String: Any]]()
                    let search = FashionSearch(pieces: pieces, wear: shelf.wear ?? [],
                        taste: shelf.taste.map { TasteSnapshot(history: $0) } ?? .empty, request: req) { base, added, before, after, accepted in
                        insertions.append(["base": base.map(\.uuidString).sorted(), "added": added.uuidString,
                                           "before": before, "after": after, "accepted": accepted])
                    }
                    _ = search.run()
                    record["insertions"] = insertions
                    if let first = candidates.first {
                        let top = pieces.filter { first.outfit.pieces.contains($0.id) }
                        var pairs = [[String: Any]]()
                        for (i, a) in top.enumerated() {
                            for b in top.dropFirst(i + 1) {
                                let pair = FashionCompatibility.pair(a, b, context: scenario.context)
                                var values: [String: Any] = ["first": a.id.uuidString, "second": b.id.uuidString]
                                values["compatibility"] = pair.score
                                values["style"] = FashionCompatibility.styleAffinity(a.styles, b.styles)
                                pairs.append(values)
                            }
                        }
                        record["pairs"] = pairs
                    }
                }
                rows.append(record)
            }
        }
        let output = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
        try output.write(to: directory.appendingPathComponent("pfie21-output.json"), options: .atomic)
    }
}

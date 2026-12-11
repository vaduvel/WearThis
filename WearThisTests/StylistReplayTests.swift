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

    func testPrivateEnhancedWardrobeReplay() throws {
        struct Shelf: Decodable { let garments: [Garment] }
        let directory = URL.documentsDirectory.appendingPathComponent("enhanced-wardrobe")
        let path = directory.appendingPathComponent("wardrobe.json")
        guard FileManager.default.fileExists(atPath: path.path) else { throw XCTSkip("Private wardrobe copy not staged.") }
        let shelf = try JSONDecoder().decode(Shelf.self, from: Data(contentsOf: path))
        let pieces = shelf.garments.map { FashionPiece($0) }
        let pictures = Dictionary(uniqueKeysWithValues: shelf.garments.compactMap { garment -> (UUID, URL)? in
            guard let id = garment.photoID, garment.photoShowsOriginal == false else { return nil }
            let revision = garment.cutoutRevision.map { "-adaptive-\($0.uuidString)" } ?? ""
            let cutout = directory.appendingPathComponent("\(id.uuidString)-cutout-v1\(revision).png")
            return FileManager.default.fileExists(atPath: cutout.path) ? (garment.id, cutout) : nil
        })
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let scenarios: [(Occasion, FashionConditions)] = [
            (.office, .init(allSeasons: true, exposure: .indoor)),
            (.goingOut, .init(allSeasons: true, exposure: .indoor)),
            (.errands, .init(allSeasons: true, exposure: .indoor)),
            (.office, .init(seasonOverride: .winter, temperatureCelsius: -1))
        ]
        var merged = 0
        var compared = 0
        for (index, scenario) in scenarios.enumerated() {
            let request = RecommendationRequest(context: .init(day: .today, occasion: scenario.0, conditions: scenario.1),
                                                limit: 6, minimumQuality: 0)
            let engine = UnifiedStylist(inventory: pieces, request: request, taste: .empty, wear: [],
                                        pack: pack, bank: nil, embeddings: [:])
            let run = engine.run()
            let standalone = engine.rankReviews(run.generated)
            if index == scenarios.count - 1 {
                if standalone.isEmpty { XCTAssertNotNil(run.result.issue) }
                XCTAssertTrue(standalone.allSatisfy { !$0.evidence.unknown.contains("coldFootwear") })
            }
            guard let extra = standalone.dropFirst().first,
                  let inventory = GeminiStylingInventory(pieces: pieces, request: request, photoURLs: pictures) else { continue }
            let aliases = Dictionary(uniqueKeysWithValues: inventory.byAlias.map { ($0.value.id, $0.key) })
            let proposal = GeminiOutfitReply.Proposal(pieces: extra.pieces.compactMap { piece in
                aliases[piece.id].map { .init(id: $0, role: piece.role, action: nil) }
            }, explanation: nil, compromises: nil, uncertainties: nil)
            let local = run.generated.filter { $0.result.outfit.pieces != extra.result.outfit.pieces }
            let result = OutfitRecommender.rankEnhanced([proposal, proposal], inventory: inventory, engine: engine, local: local)
            XCTAssertEqual(result.first?.result.outfit.pieces, standalone.first?.result.outfit.pieces)
            XCTAssertEqual(result.count, Set(result.map(\.result.outfit.pieces)).count)
            XCTAssertTrue(result.contains { $0.result.usesGemini })
            merged += 1
            let finalists = engine.visualFinalists(in: result, limit: GeminiOutfitComparison.maximum)
            guard let match = GeminiOutfitComparison(finalists, request: request, photoURLs: pictures, taste: .empty) else { continue }
            let represented = try XCTUnwrap((2...GeminiOutfitComparison.maximum).compactMap {
                match.resolve(.init(ranked: Array((1...$0).reversed())))
            }.first)
            let shown = OutfitRecommender.applyVisualOrder(represented, to: result, engine: engine)
            XCTAssertEqual(shown.prefix(represented.count).map(\.result.outfit.pieces), represented)
            XCTAssertTrue(shown.prefix(represented.count).allSatisfy(\.result.comparedByGemini))
            compared += 1
            print("Enhanced replay scenario \(index + 1): \(result.count) eligible, \(represented.count) finalists, \(match.photos.count) cutouts")
        }
        XCTAssertGreaterThan(merged, 0)
        XCTAssertGreaterThan(compared, 0)
        print("Enhanced replay: \(pieces.count) garments, \(pictures.count) approved cutouts, \(merged) combined scenarios, \(compared) visual comparisons with controlled responses")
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

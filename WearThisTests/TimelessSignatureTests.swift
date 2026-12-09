import Foundation
import Testing
@testable import WearThis

struct TimelessSignatureTests {
    private func reference() -> [Garment] {
        [
            .init(name: "Black sweater", category: .sweaters, color: .black, fashionAttributes: .init(subtype: .sweater, secondaryColors: [])),
            .init(name: "Black trousers", category: .trousers, color: .black, fashionAttributes: .init(subtype: .tailoredTrousers, secondaryColors: [])),
            .init(name: "Black loafers", category: .shoes, color: .black, fashionAttributes: .init(subtype: .loafers, secondaryColors: []))
        ]
    }
    private var context: RecommendationContext {
        .init(day: .today, occasion: .errands, conditions: .init(seasonOverride: .spring))
    }

    @Test func bundlesExactCuratedRuntimeCatalog() throws {
        let catalog = try #require(TimelessCatalog.bundled)
        #expect(catalog.collections.count == 26)
        #expect(catalog.recipes.count == 91)
        #expect(catalog.variants.count == 97)
        #expect(catalog.palettes.count == 8)
        #expect(catalog.baseline["ST-02"] != nil)
        #expect(catalog.applicable(to: "TL-all_black", context: context).contains { $0.base_recipe_ref == "ST-02" })
    }

    @Test func completeBlackOutfitUsesRealPFIEAndRespectsLocks() async throws {
        let catalog = try #require(TimelessCatalog.bundled)
        let garments = reference()
        let locked = try #require(garments.first?.id)
        let result = await TimelessEngine(catalog: catalog).discover(collectionID: "TL-all_black",
            recommender: OutfitRecommender(wardrobe: garments), request: .init(context: context, requiredIDs: [locked]))
        #expect(result.status == .supported)
        let outfit = try #require(result.matches.first?.candidate.outfit)
        #expect(outfit.pieces == Set(garments.map(\.id)))
        #expect(await TimelessEngine.canWear(outfit, in: OutfitRecommender(wardrobe: garments), context: context))
    }

    @Test func noFootwearOrSecondaryEvidenceNeverMasqueradesAsReady() async throws {
        let catalog = try #require(TimelessCatalog.bundled)
        var garments = reference()
        let engine = TimelessEngine(catalog: catalog)
        let request = RecommendationRequest(context: context)
        let missing = await engine.discover(collectionID: "TL-all_black",
            recommender: OutfitRecommender(wardrobe: Array(garments.prefix(2))), request: request)
        #expect(missing.status == .partial && missing.matches.isEmpty)
        garments[0].fashionAttributes?.secondaryColors = nil
        let unknown = await engine.discover(collectionID: "TL-all_black",
            recommender: OutfitRecommender(wardrobe: garments), request: request)
        #expect(unknown.status == .uncertain && unknown.matches.isEmpty)
        #expect(!unknown.uncertainMatches.isEmpty)
        #expect(unknown.uncertainMatches.first?.candidate.outfit.pieces == Set(garments.map(\.id)))
        garments[0].fashionAttributes?.secondaryColors = [.red]
        let conflicting = await engine.discover(collectionID: "TL-all_black",
            recommender: OutfitRecommender(wardrobe: garments), request: request)
        #expect(conflicting.matches.isEmpty && conflicting.uncertainMatches.isEmpty)
    }

    @MainActor @Test func persistedPinnedLookSurvivesUnavailableGarmentsAndRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("signature-looks-v1.json")
        let file = SignatureLookFile(url: url)
        var wardrobe = reference()
        let outfit = Outfit(occasion: .errands, garmentIDs: wardrobe.map(\.id))
        let look = SignatureLook(id: SignatureLook.combination(outfit), outfit: outfit, collectionID: "TL-all_black",
                                 recipeIDs: ["TLR-all_black-ST-02"], knowledgeVersion: "timeless-1.0", createdContext: context,
                                 origin: .collection, pinned: false, favorite: false, fingerprint: "key")
        try file.update { $0.save(look, pinned: true, favorite: false) }
        wardrobe.removeLast()
        let loaded = try SignatureLookFile(url: url).read()
        #expect(loaded.looks.count == 1 && loaded.looks[0].pinned)
        #expect(loaded.looks[0].outfit == outfit && !loaded.looks[0].isPresent(in: wardrobe))
        #expect(loaded.looks[0].createdContext == context)
    }

    @Test func differentLayerAssignmentsDoNotCollapseIntoOneSignature() {
        let garments = reference()
        let upper = garments[0].id
        let outer = UUID()
        let ids = garments.map(\.id) + [outer]
        let first = Outfit(occasion: .errands, garmentIDs: ids,
            layering: [.init(garmentID: upper, role: .top), .init(garmentID: outer, role: .midLayer)])
        let second = Outfit(occasion: .errands, garmentIDs: ids,
            layering: [.init(garmentID: upper, role: .midLayer), .init(garmentID: outer, role: .top)])
        #expect(SignatureLook.combination(first) != SignatureLook.combination(second))
        let day = CalendarDay.today
        #expect(SignatureLookArchive.recurring(from: [.init(day: day, outfit: first),
            .init(day: day.adding(-1), outfit: second), .init(day: day.adding(-2), outfit: first)]).isEmpty)
    }

    @Test func recurrenceCountsDistinctDaysAndFingerprintIgnoresOrder() {
        let garments = reference()
        let outfit = Outfit(occasion: .errands, garmentIDs: garments.map(\.id))
        let day = CalendarDay.today
        let wear = WearRecord(day: day, outfit: outfit)
        #expect(SignatureLookArchive.recurring(from: [wear, wear, wear]).isEmpty)
        #expect(SignatureLookArchive.recurring(from: [wear, .init(day: day.adding(-1), outfit: outfit),
                                                       .init(day: day.adding(-2), outfit: outfit)]) == [outfit])
        let first = SignatureLookFingerprint.make(wardrobe: garments, context: context, locks: [],
                                                  taste: .init(), version: "timeless-1.0")
        #expect(first == SignatureLookFingerprint.make(wardrobe: Array(garments.reversed()), context: context, locks: [],
                                                      taste: .init(), version: "timeless-1.0"))
        #expect(first != SignatureLookFingerprint.make(wardrobe: garments, context: context, locks: [garments[0].id],
                                                      taste: .init(), version: "timeless-1.0"))
    }
}

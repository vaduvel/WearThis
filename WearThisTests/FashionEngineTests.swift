import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import WearThis

func fashionDay(_ date: String, zone: String = "Europe/Bucharest") -> CalendarDay {
    let instant = ISO8601DateFormatter().date(from: "\(date)T12:00:00Z")!
    return CalendarDay(instant, timeZone: TimeZone(identifier: zone)!)
}

func fashionFixture() -> [Garment] {
    [
        Garment(name: "Cămașă albă", category: .shirts, color: .white, seasons: [.spring, .summer]),
        Garment(name: "Pulover", category: .sweaters, color: .navy, seasons: [.autumn, .winter]),
        Garment(name: "Pantaloni de costum", category: .trousers, color: .gray),
        Garment(name: "Mocasini", category: .shoes, color: .brown),
        Garment(name: "Rochie", category: .dress, color: .black, seasons: [.summer]),
        Garment(name: "Sacou", category: .outerwear, color: .navy),
        Garment(name: "Palton", category: .outerwear, color: .beige),
        Garment(name: "Geantă", category: .accessory, color: .brown),
        Garment(name: "Curea", category: .accessory, color: .brown),
    ]
}

struct FashionEngineTests {
    @Test func seasonsResolveAtLocalMidnightAndAcrossDST() throws {
        let boundary = try #require(ISO8601DateFormatter().date(from: "2027-03-01T00:15:00Z"))
        let bucharest = try #require(TimeZone(identifier: "Europe/Bucharest"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(CalendarDay(boundary, timeZone: bucharest).season == .spring)
        #expect(CalendarDay(boundary, timeZone: losAngeles).season == .winter)
        #expect(fashionDay("2027-03-29").daysSince(fashionDay("2027-03-27"), in: bucharest) == 2)
        #expect(fashionDay("2027-06-01").season == .summer)
        #expect(fashionDay("2027-09-01").season == .autumn)
    }

    @MainActor @Test func multipleSeasonsPersistAcrossImportAndPhotoEdits() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let pixels = try #require(patchImage())
        let bytes = try #require(UIImage(cgImage: pixels).jpegData(compressionQuality: 0.9))
        let batch = GarmentImportBatch()
        await batch.add([GarmentImportSource { PreparedGarmentPhoto(original: bytes, cutout: nil) },
                         GarmentImportSource { PreparedGarmentPhoto(original: bytes, cutout: nil) }],
                        category: .shirts, seasons: [.summer, .autumn])
        let ids = batch.entries.map(\.id)
        try #require(ids.count == 2)
        batch.setSeasons([.winter, .autumn], for: ids[1])
        #expect(try batch.save(to: store) == 2)
        let reopened = WardrobeStore(directory: directory)
        var first = try #require(reopened.garments.first { $0.id == ids[0] })
        #expect(first.seasons == [.summer, .autumn])
        #expect(reopened.garments.first { $0.id == ids[1] }?.seasons == [.autumn, .winter])
        let url = try #require(reopened.photoURL(for: first, thumbnail: false))
        #expect(try Data(contentsOf: url) == bytes)
        first.seasons = WearSeason.all
        try reopened.save(first, photo: nil)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(WardrobeStore(directory: directory).garments.first { $0.id == first.id }?.seasons == WearSeason.all)
    }

    @MainActor @Test func savedOutfitStaysIntactWhileSearchingAlternatives() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let items = fashionFixture()
        for item in items { try store.save(item, photo: nil) }
        let day = fashionDay("2027-01-03")
        let existing = OutfitSelection(outfit: Outfit(occasion: .office, garmentIDs: [items[0].id, items[2].id, items[3].id]))
        try store.saveLooks([PlannedLook(day: day, selection: existing)])
        let data = store.data
        let request = RecommendationRequest(context: .init(day: day, occasion: .office), shown: [existing.outfit.pieces])
        let alternatives = await store.recommender.recommend(request)
        #expect(!alternatives.candidates.isEmpty)
        #expect(alternatives.candidates.allSatisfy { $0.outfit.pieces != existing.outfit.pieces })
        #expect(store.savedToday(.office, on: day) == existing)
        #expect(store.data == data)
    }

    @Test func confirmedRotationUsesOnlyDaysBeforeTheTarget() {
        let items = fashionFixture()
        let outfit = Outfit(occasion: .office, garmentIDs: [items[1].id, items[2].id, items[3].id])
        let day = fashionDay("2027-03-29")
        let context = RecommendationContext(day: day, timeZoneID: "Europe/Bucharest", occasion: .office)
        let past = WearRecord(day: day.adding(-2), outfit: outfit)
        let today = WearRecord(day: day, outfit: outfit)
        let future = WearRecord(day: day.adding(2), outfit: outfit)
        let both = FashionRotation(records: [past, today, future], context: context, avoiding: [])
        let onlyPast = FashionRotation(records: [past], context: context, avoiding: [])
        #expect(both.score(outfit.pieces) == onlyPast.score(outfit.pieces))
        #expect(both.penalty(outfit.pieces) == 0.08)
        #expect(abs(FashionRotation(records: [today, future], context: context, avoiding: []).score(outfit.pieces) - 0.70) < 0.000001)
    }

    @MainActor @Test func oldStoreRetainsCanonicalIDsAndUsesDateForNewPlan() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let items = fashionFixture()
        let summer = fashionDay("2027-07-07")
        let winter = fashionDay("2027-12-07")
        let existing = OutfitSelection(outfit: Outfit(occasion: .office, garmentIDs: [items[0].id, items[2].id, items[3].id]))
        var data = WearThisData()
        data.garments = Array(items.prefix(4))
        data.todayChoice = PlannedLook(day: winter, selection: existing)
        data.plan = [PlannedLook(day: winter, selection: existing)]
        data.wearHistory = [WearRecord(day: winter, outfit: existing.outfit)]
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        old.removeValue(forKey: "fashionProfiles")
        old["garments"] = (try #require(old["garments"] as? [[String: Any]])).map { item in
            var oldItem = item
            oldItem.removeValue(forKey: "seasons")
            oldItem.removeValue(forKey: "fashionAttributes")
            return oldItem
        }
        try JSONSerialization.data(withJSONObject: old).write(to: directory.appending(path: "wardrobe.json"))
        let store = WardrobeStore(directory: directory)
        #expect(store.garments.map(\.id) == data.garments.map(\.id))
        #expect(store.plan == data.plan)
        #expect(store.wearHistory == data.wearHistory)
        #expect(store.garments.allSatisfy { $0.seasons == nil })
        #expect(store.today(.office, on: winter) == existing)
        for item in items.prefix(4) { try store.save(item, photo: nil) }
        let accepted = try store.generateDrafts(for: [summer, winter, winter.adding(1)], today: summer)
        #expect(accepted == [summer, winter.adding(1)])
        #expect(store.drafts.first(where: { $0.day == summer })?.selection.outfit.pieces.contains(items[0].id) == true)
        #expect(store.drafts.first(where: { $0.day == winter.adding(1) })?.selection.outfit.pieces.contains(items[1].id) == true)
        #expect(store.plan == data.plan)
        #expect(WardrobeStore(directory: directory).data == store.data)
    }

    @Test func searchIsStableAndUsesSeasonAvailabilityAndLocks() throws {
        let items = fashionFixture()
        var sold = Garment(name: "Pantofi eleganți", category: .shoes, color: .black)
        sold.sold = true
        var washing = Garment(name: "Tricou", category: .shirts, color: .white)
        washing.unavailable = true
        let wardrobe = items + [sold, washing]
        let context = RecommendationContext(day: fashionDay("2027-12-23"), occasion: .office)
        let request = RecommendationRequest(context: context, requiredIDs: [items[3].id, items[6].id, items[7].id, items[8].id])
        let engine = OutfitRecommender(wardrobe: wardrobe)
        let result = engine.result(for: request)
        try #require(!result.candidates.isEmpty)
        #expect(result == OutfitRecommender(wardrobe: wardrobe.reversed()).result(for: request))
        for candidate in result.candidates {
            #expect(request.requiredIDs.isSubset(of: candidate.outfit.pieces))
            #expect(candidate.outfit.pieces.contains(items[1].id))
            #expect(candidate.outfit.pieces.isDisjoint(with: [items[0].id, items[4].id, sold.id, washing.id]))
            #expect(candidate.outfit.isComplete(in: wardrobe))
        }
        #expect(engine.result(for: RecommendationRequest(context: context, requiredIDs: [sold.id])).issue == .lockedItemUnavailable)
        #expect(engine.result(for: RecommendationRequest(context: context, requiredIDs: [items[0].id, items[1].id])).issue == .invalidLockCombination)
        let anchored = engine.result(for: RecommendationRequest(context: context, requiredIDs: [items[4].id, items[5].id]))
        let dress = try #require(anchored.candidates.first)
        #expect(Set([items[4].id, items[5].id]).isSubset(of: dress.outfit.pieces))
        #expect(dress.reasons.contains(.includesOtherSeason))
        #expect(!dress.outfit.pieces.contains(items[2].id))
        #expect(engine.replacements(for: items[1].id, in: .init(outfit: result.candidates[0].outfit), context: context).contains(items[0]))
    }

    @Test func missingDataAndQualityFloorAreExplicit() throws {
        let dress = Garment(category: .dress)
        let shoe = Garment(category: .shoes)
        let context = RecommendationContext(day: fashionDay("2027-07-07"))
        let unready = OutfitRecommender(wardrobe: [dress]).result(for: .init(context: context))
        #expect(unready.issue == .insufficientWardrobe([.footwear], season: .summer))
        #expect(unready.candidates.isEmpty)
        let result = OutfitRecommender(wardrobe: [dress, shoe, Garment(category: .dress)]).result(for: .init(context: context, minimumQuality: 1))
        let best = try #require(result.candidates.first)
        #expect(best.limited)
        #expect(best.quality.weather == nil)
        #expect(best.quality.occasion == nil)
        #expect(best.quality.coverage == 0)
        #expect(!best.reasons.contains(.coordinatedColors))
        #expect(Set(result.candidates.map(\.coreIDs)).count == result.candidates.count)
        let unsupported = try JSONDecoder().decode(GarmentCategory.self, from: Data("\"future-category\"".utf8))
        let item = Garment(category: unsupported)
        #expect(item.category == .unknown)
        let resultWithUnknown = OutfitRecommender(wardrobe: [dress, shoe, item]).result(for: .init(context: context, requiredIDs: [item.id]))
        #expect(resultWithUnknown.issue == .needsCategory)
    }

    @Test func temperatureAndStrictFormalityUseKnownSignals() throws {
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .white, style: .formal,
                            fashionAttributes: FashionAttributes(warmth: 0))
        let sweater = Garment(name: "Pulover", category: .sweaters, color: .white, style: .formal,
                              fashionAttributes: FashionAttributes(warmth: 3))
        let trousers = Garment(name: "Pantaloni de costum", category: .trousers, color: .gray)
        let shoes = Garment(name: "Pantofi eleganți", category: .shoes, color: .black)
        let casual = Garment(name: "Tricou", category: .shirts, style: .casual)
        let pieces = [trousers, shoes].map { FashionPiece($0) }
        let day = fashionDay("2027-01-03")
        let warm = RecommendationContext(day: day, occasion: .office, conditions: .init(temperature: .hot, exposure: .outdoor))
        let cold = RecommendationContext(day: day, occasion: .office, conditions: .init(temperature: .cold, exposure: .outdoor))
        func weather(_ top: Garment, _ context: RecommendationContext) -> Double {
            FashionScoring.quality([FashionPiece(top)] + pieces, context: context).weather ?? 0
        }
        #expect(weather(shirt, warm) > weather(sweater, warm))
        #expect(weather(sweater, cold) > weather(shirt, cold))
        let strict = RecommendationContext(day: day, occasion: .office, conditions: .init(dressCode: .businessFormal, strictDressCode: true))
        let engine = OutfitRecommender(wardrobe: [shirt, sweater, trousers, shoes, casual])
        #expect(engine.result(for: .init(context: strict, requiredIDs: [casual.id])).issue == .strictConstraintConflict)
        #expect(!engine.result(for: .init(context: strict)).candidates.isEmpty)
    }

    @Test func okLabPaletteRejectsTransparencyAndHandlesNeutrals() throws {
        #expect(abs(FashionLab(rgb: 0xFF0000).lightness - 0.627955) < 0.00001)
        #expect(FashionColor.label(FashionLab(rgb: 0)) == .black)
        #expect(FashionColor.label(FashionLab(rgb: 0xFFFFFF)) == .white)
        #expect(FashionLab(rgb: 0x777777).hue == nil)
        #expect(FashionColor.hueDistance(359, 2) == 3)
        let image = try #require(patchImage())
        let palette = FashionColor.extract(from: image)
        #expect(Set(palette.map(\.rgb)) == [0xFF0000, 0x0000FF])
        #expect(abs(palette.map(\.fraction).reduce(0, +) - 1) < 0.0001)
        let empty = try #require(patchImage(paint: false))
        #expect(FashionColor.extract(from: empty).isEmpty)
    }

    @MainActor @Test func stalePhotoAnalysisCannotResurrectAnOldRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let image = try #require(patchImage())
        let jpeg = try #require(UIImage(cgImage: image).jpegData(compressionQuality: 0.9))
        let owned = Garment(category: .shirts, color: .green)
        try store.save(owned, photo: jpeg)
        let first = try #require(store.garments.first)
        let oldPhoto = try #require(first.photoID)
        try store.save(first, photo: jpeg)
        let profile = FashionImageProfile(photoID: oldPhoto, fingerprint: "old", palette: FashionColor.labeled(.red), status: .ready)
        try store.recordPhotoProfile(profile, for: owned.id)
        #expect(store.fashionProfiles[owned.id]?.photoID != oldPhoto)
        let current = try #require(store.garments.first)
        #expect(FashionPiece(current, profile: profile).palette.first?.color == .green)
        try store.remove(current)
        try store.recordPhotoProfile(profile, for: owned.id)
        #expect(store.fashionProfiles[owned.id] == nil)
        #expect(store.garments.isEmpty)
    }

    private func patchImage(paint: Bool = true) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if paint {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 64))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 40, y: 0, width: 24, height: 64))
        }
        return context.makeImage()
    }
}

import CoreImage
import Foundation
import ImageIO
import Testing
import UIKit
@testable import WearThis

struct ImportAndWearHistoryTests {
    @MainActor
    @Test func editingTwoPhotosPreservesTheRestOfTheBatch() async throws {
        let photos = try [UIColor.red, .blue, .green, .orange, .purple, .brown].map(makePhoto)
        let batch = GarmentImportBatch()
        await batch.add(photos.prefix(4).map { photo in GarmentImportSource { photo } }, category: .shirts)
        let initial = batch.entries
        try #require(initial.count == 4)

        batch.setCategory(.sweaters, for: initial[1].id)
        await batch.retry(initial[1].id, replacingWith: GarmentImportSource { photos[4] })
        batch.setCategory(.outerwear, for: initial[3].id)
        await batch.retry(initial[3].id, replacingWith: GarmentImportSource { photos[5] })

        #expect(batch.entries.map(\.id) == initial.map(\.id))
        #expect(batch.entries.map(\.category) == [.shirts, .sweaters, .shirts, .outerwear])
        for (index, expected) in [(0, 0), (1, 4), (2, 2), (3, 5)] {
            let url = try #require(batch.entries[index].image?.full)
            #expect(try Data(contentsOf: url) == photos[expected].original)
        }
    }

    @MainActor
    @Test func failedPhotoCanBeRetriedAfterSavingTheRestWithNoDuplicates() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WardrobeStore(directory: folder)
        let good = try makePhoto(.yellow)
        var goodAttempts = 0
        var failedAttempts = 0
        let batch = GarmentImportBatch()
        await batch.add([
            GarmentImportSource {
                goodAttempts += 1
                return good
            },
            GarmentImportSource {
                failedAttempts += 1
                if failedAttempts == 1 { throw URLError(.notConnectedToInternet) }
                return good
            },
            GarmentImportSource { good },
        ], category: .shoes)

        #expect(batch.readyCount == 2)
        let failedEntry = batch.entries.first { $0.failed }
        let failed = try #require(failedEntry)
        #expect(try batch.save(to: store) == 2)
        #expect(batch.entries.map(\.id) == [failed.id])
        await batch.retry(failed.id)
        #expect(failedAttempts == 2)
        #expect(goodAttempts == 1)
        #expect(try batch.save(to: store) == 1)
        #expect(batch.entries.isEmpty)
        #expect(try store.importGarments([
            GarmentFileImport(id: failed.id, category: .shoes, photoURL: folder.appending(path: "removed-source"))
        ]) == 0)

        let reopened = WardrobeStore(directory: folder)
        #expect(reopened.garments.count == 3)
        for item in reopened.garments {
            #expect(item.addedOn == .today)
            let full = try #require(reopened.photoURL(for: item, thumbnail: false))
            let thumb = try #require(reopened.photoURL(for: item))
            #expect(try Data(contentsOf: full) == good.original)
            #expect(!((try Data(contentsOf: thumb)).isEmpty))
        }
    }

    @MainActor
    @Test func failedFileWriteRollsBackTheWholeReadyBatch() throws {
        let folder = temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wardrobe = folder.appending(path: "wardrobe")
        let store = WardrobeStore(directory: wardrobe)
        let photoURL = folder.appending(path: "photo.jpg")
        try makePhoto(.magenta).original.write(to: photoURL)
        let incoming = GarmentFileImport(id: UUID(), category: .sweaters, photoURL: photoURL)
        let broken = GarmentFileImport(id: UUID(), category: .skirts, photoURL: folder.appending(path: "missing.jpg"))

        #expect(throws: (any Error).self) { try store.importGarments([incoming, broken]) }
        #expect(store.garments.isEmpty)
        #expect((try FileManager.default.contentsOfDirectory(atPath: wardrobe.path)).isEmpty)
        #expect(try store.importGarments([incoming]) == 1)
        #expect(WardrobeStore(directory: wardrobe).garments.map(\.category) == [.sweaters])
    }

    @MainActor
    @Test func photoStudioPersistsCanonicalOriginalSourceAndTransparentVariants() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WardrobeStore(directory: folder)
        let normalized = try makePhoto(.yellow).original
        let photoSource = try #require(UIGraphicsImageRenderer(size: .init(width: 50, height: 40)).image { _ in
            UIColor.blue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 50, height: 40))
        }.pngData())
        let cutout = try studioCutout()
        let prepared = PreparedGarmentPhoto(original: normalized, cutout: cutout, sourceBytes: photoSource)
        let batch = GarmentImportBatch()
        await batch.add([GarmentImportSource { prepared }], category: .shirts)
        #expect(try batch.save(to: store) == 1)

        let reopened = WardrobeStore(directory: folder)
        let garment = try #require(reopened.garments.first)
        let revision = try #require(garment.photoID)
        let canonicalURL = try #require(reopened.photoURL(for: garment, thumbnail: false))
        let derivedURL = try #require(reopened.photoDisplayURL(for: garment, thumbnail: false))
        let thumbnailURL = try #require(reopened.photoDisplayURL(for: garment))
        let archivedSourceURL = folder.appending(path: "\(revision.uuidString)-source-v1")
        #expect(try Data(contentsOf: canonicalURL) == normalized)
        #expect(try Data(contentsOf: archivedSourceURL) == photoSource)
        #expect(try Data(contentsOf: derivedURL) == cutout)
        #expect(derivedURL.pathExtension == "png")
        #expect(garment.photoDigest == GarmentVisualEvidence.fingerprint(normalized))
        for url in [derivedURL, thumbnailURL] {
            let encoded = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(encoded, 0, nil))
            #expect(image.alphaInfo == .premultipliedLast || image.alphaInfo == .last
                    || image.alphaInfo == .premultipliedFirst || image.alphaInfo == .first)
            #expect(image.width > 40)
            let color = try #require(image.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
            var pixel = [UInt8](repeating: 255, count: 4)
            let space = CGColorSpaceCreateDeviceRGB()
            try pixel.withUnsafeMutableBytes { raw in
                let context = try #require(CGContext(data: raw.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.setBlendMode(.copy)
                context.draw(color, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            #expect(pixel[3] == 0)
        }

        try reopened.save(garment, photo: nil, showsOriginal: true)
        let preferredStore = WardrobeStore(directory: folder)
        let preferred = try #require(preferredStore.garments.first)
        #expect(preferredStore.photoDisplayURL(for: preferred, thumbnail: false) == canonicalURL)
        #expect(preferredStore.photoDisplayURL(for: preferred, thumbnail: false, showsOriginal: false) == derivedURL)
        #expect(preferred.photoID == revision)
        #expect(preferred.photoDigest == garment.photoDigest)
    }

    @MainActor
    @Test func replacingAndRestoringKeepsLegacyPhotoBytesAndGarmentIdentity() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WardrobeStore(directory: folder)
        let legacy = try makePhoto(.green).original
        let replacement = try makePhoto(.red).original
        try store.save(Garment(category: .shirts), photo: legacy)
        let original = try #require(store.garments.first)
        let originalURL = try #require(store.photoURL(for: original, thumbnail: false))
        #expect(!store.hasPhotoCutout(for: original))
        #expect(store.photoDisplayURL(for: original, thumbnail: false) == originalURL)

        var framed = original
        framed.originalPhotoFraming = .init(zoom: 2, horizontal: 0.2, vertical: 0.8)
        try store.save(framed, photo: nil)
        #expect(store.garments.first?.originalPhotoFraming == framed.originalPhotoFraming)
        try store.save(original, photo: replacement, cutout: studioCutout())
        let edited = try #require(store.garments.first)
        let replacementURL = try #require(store.photoURL(for: edited, thumbnail: false))
        #expect(edited.id == original.id)
        #expect(edited.photoID != original.photoID)
        #expect(try Data(contentsOf: originalURL) == legacy)
        #expect(store.canRestorePriorPhoto(for: edited))
        try store.restorePriorPhoto(for: edited)
        let restored = try #require(WardrobeStore(directory: folder).garments.first)
        #expect(restored.id == original.id)
        #expect(restored.photoID == original.photoID)
        #expect(restored.photoDigest == original.photoDigest)
        #expect(restored.originalPhotoFraming == framed.originalPhotoFraming)
        #expect(try Data(contentsOf: replacementURL) == replacement)
    }

    @MainActor
    @Test func studioDecodeFallsBackToOriginalWhenCutoutIsCorrupt() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cutout = folder.appending(path: "cutout-v1.png")
        let canonical = folder.appending(path: "original.jpg")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: cutout)
        try makePhoto(.yellow).original.write(to: canonical)

        let decoder = WearPhotoDecoder.shared
        let image = await decoder.decode(url: cutout, maxPixels: 320, framing: nil, fallbackURL: canonical)
        #expect(image?.usedFallback == true)
        #expect((image?.image.width ?? 0) > 0)

        try studioCutout().write(to: cutout)
        let valid = await decoder.decode(url: cutout, maxPixels: 320, framing: nil, fallbackURL: canonical)
        #expect(valid?.usedFallback == false)
    }

    @Test func photoFramingClampsToImageBoundsAndDoesNotMutateSource() {
        let centered = GarmentPhotoFraming(zoom: 2)
        #expect(centered.rect(width: 100, height: 80) == CGRect(x: 25, y: 20, width: 50, height: 40))
        let moved = GarmentPhotoFraming(zoom: 2, horizontal: -1, vertical: 2)
        #expect(moved.rect(width: 100, height: 80) == CGRect(x: 0, y: 40, width: 50, height: 40))
        #expect(GarmentPhotoFraming(zoom: .infinity).isIdentity)
    }

    private func studioCutout() throws -> Data {
        try GarmentImages.transparentCutout(from: CIImage(color: CIColor(red: 0.8, green: 0.1, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 40)))
    }

    @Test func newCategoriesShareSlotsAndAnAccessoryCanBeKept() throws {
        let shirt = Garment(category: .shirts)
        let skirt = Garment(category: .skirts)
        let trousers = Garment(category: .trousers)
        let shoes = Garment(category: .shoes)
        let accessory = Garment(category: .accessory)
        let wardrobe = [shirt, skirt, trousers, shoes, accessory]
        let recommender = OutfitRecommender(wardrobe: wardrobe)
        let outfit = try #require(recommender.suggestions(for: .office, keeping: [accessory.id, skirt.id]).first)
        #expect(outfit.isComplete(in: wardrobe))
        #expect(outfit.pieces == [shirt.id, skirt.id, shoes.id, accessory.id])
        #expect(recommender.replacements(for: skirt.id, in: OutfitSelection(outfit: outfit)) == [trousers])
        #expect(recommender.suggestions(for: .office, keeping: [skirt.id, trousers.id]).isEmpty)
    }

    @MainActor
    @Test func exactWearIsUniquePerDayAndPieceCountsDistinctDays() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WardrobeStore(directory: folder)
        let shirt = Garment(category: .shirts)
        let trousers = Garment(category: .trousers)
        let skirt = Garment(category: .skirts)
        let shoes = Garment(category: .shoes)
        for garment in [shirt, trousers, skirt, shoes] { try store.save(garment, photo: nil) }

        let day = CalendarDay.today.adding(-1)
        let outfit = Outfit(occasion: .office, garmentIDs: [shirt.id, trousers.id, shoes.id])
        let reordered = Outfit(occasion: .goingOut, garmentIDs: [shoes.id, shirt.id, trousers.id])
        let another = Outfit(occasion: .office, garmentIDs: [shirt.id, skirt.id, shoes.id])
        try store.saveLooks([PlannedLook(day: day, selection: OutfitSelection(outfit: outfit))])
        #expect(store.wearHistory.isEmpty)

        try store.chooseToday(OutfitSelection(outfit: outfit), on: day)
        try store.chooseToday(OutfitSelection(outfit: reordered, keptIDs: [shirt.id]), on: day)
        #expect(store.wearHistory.count == 1)
        #expect(store.isWearing(OutfitSelection(outfit: outfit), on: day))
        try store.chooseToday(OutfitSelection(outfit: another), on: day)
        #expect(store.wearByGarment[shirt.id]?.count == 1)
        try store.chooseToday(OutfitSelection(outfit: outfit), on: day.adding(1))

        let reopened = WardrobeStore(directory: folder)
        #expect(reopened.wearSummary(for: reordered).count == 2)
        #expect(reopened.wearByGarment[shirt.id]?.count == 2)
        #expect(reopened.wearByGarment[shirt.id]?.lastWorn == day.adding(1))
        try reopened.undoWear(reordered, on: day)
        #expect(reopened.wearSummary(for: outfit).count == 1)
        #expect(reopened.wearByGarment[shirt.id]?.count == 2)
        try reopened.undoWear(outfit, on: day.adding(1))
        #expect(reopened.wearSummary(for: outfit).count == 0)
        #expect(reopened.wearByGarment[shirt.id]?.lastWorn == day)
        #expect(reopened.wearByGarment[shirt.id]?.count == 1)
        #expect(reopened.plannedLook(on: day) != nil)
    }

    @Test func ninetyDayFilterUsesKnownAgeAndLastWear() {
        let day = CalendarDay.today
        let unknown = Garment(category: .top)
        let new = Garment(category: .shirts, addedOn: day.adding(-1))
        let old = Garment(category: .sweaters, addedOn: day.adding(-90))
        let sold = Garment(category: .skirts, addedOn: day.adding(-100), sold: true)
        let none = WearSummary()
        #expect(GarmentWearFilter.never.includes(new, summary: none, today: day))
        #expect(!GarmentWearFilter.ninetyDays.includes(new, summary: none, today: day))
        #expect(!GarmentWearFilter.ninetyDays.includes(unknown, summary: none, today: day))
        #expect(GarmentWearFilter.ninetyDays.includes(old, summary: none, today: day))
        #expect(!GarmentWearFilter.ninetyDays.includes(sold, summary: none, today: day))
        #expect(GarmentWearFilter.ninetyDays.includes(unknown, summary: WearSummary(days: [day.adding(-90)]), today: day))
        #expect(!GarmentWearFilter.ninetyDays.includes(old, summary: WearSummary(days: [day.adding(-89)]), today: day))
    }

    @Test func olderManifestMigratesOnlyItsDatedChoice() throws {
        let day = CalendarDay.today
        let garment = Garment(category: .top)
        let outfit = Outfit(occasion: .office, garmentIDs: [garment.id])
        var fixture = WearThisData()
        fixture.garments = [garment]
        fixture.todayChoice = PlannedLook(day: day, selection: OutfitSelection(outfit: outfit))
        fixture.recent = [Outfit(occasion: .event, garmentIDs: [garment.id]), outfit]
        let encoded = try JSONEncoder().encode(fixture)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "wearHistory")
        let decoded = try JSONDecoder().decode(WearThisData.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.wearHistory == [WearRecord(day: day, outfit: outfit)])
        #expect(decoded.recent.count == 1)
        #expect(decoded.garments == [garment])
    }

    @MainActor
    @Test func soldPieceStaysInHistoryAndDoesNotRewriteARecurringLook() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WardrobeStore(directory: folder)
        let shirt = Garment(category: .shirts)
        let trousers = Garment(category: .trousers)
        var shoes = Garment(category: .shoes)
        let replacement = Garment(category: .shoes)
        for garment in [shirt, trousers, shoes] { try store.save(garment, photo: nil) }
        let future = CalendarDay.today.adding(2)
        try store.updateSchedule(OfficeSchedule(weekdays: [future.weekday]))
        let planned = try #require(store.plannedLook(on: future))
        try store.chooseToday(planned.selection)
        try store.save(replacement, photo: nil)

        shoes.sold = true
        try store.save(shoes, photo: nil)
        try store.refreshSchedule()
        #expect(store.plannedLook(on: future) == planned)
        #expect(store.wearHistory.first?.outfit.pieces.contains(shoes.id) == true)
        #expect(store.wearByGarment[shoes.id]?.count == 1)
        #expect(store.garments.contains { $0.id == shoes.id && $0.isSold })
        #expect(store.recommender.suggestions(for: .office).allSatisfy { !$0.pieces.contains(shoes.id) })
        #expect(store.recommender.repair(planned.selection)?.outfit.pieces.contains(replacement.id) == true)
        #expect(OfficeReminder.upcoming(plan: store.plan, wardrobe: store.garments, schedule: store.schedule)
            .contains { $0.day == future && $0.needsRepair })
    }

    @MainActor
    private func makePhoto(_ color: UIColor) throws -> PreparedGarmentPhoto {
        let bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
            color.setFill()
            context.fill(bounds)
        }
        return PreparedGarmentPhoto(original: try #require(image.jpegData(compressionQuality: 0.9)), cutout: nil)
    }

    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "wearthis-import-history-\(UUID().uuidString)")
    }
}

import CoreImage
import Foundation
import ImageIO
import Testing
import UIKit
@testable import WearThis

struct ImportAndWearHistoryTests {
    @MainActor
    @Test func thermalBackpressureWaitsBetweenItemsAndProcessesEachOnce() async throws {
        var thermal = ProcessInfo.ThermalState.nominal
        var waits = 0
        var seen: [Int] = []
        let photo = try makePhoto(.blue)
        let batch = GarmentImportBatch(backpressure: .init(thermalState: { thermal }, wait: {
            waits += 1
            if waits == 2 { thermal = .fair }
        }, maximumWaits: 3))
        await batch.add((1...3).map { n in
            GarmentImportSource {
                seen.append(n)
                #expect(thermal == .nominal || thermal == .fair)
                if n == 1 { thermal = .serious }
                return photo
            }
        }, category: .shirts)
        #expect(seen == [1,2,3])
        #expect(waits == 2)
        #expect(batch.readyCount == 3)
        #expect(!batch.isCooling && !batch.isWorking && !batch.canResumeQueuedPhotos)
    }

    @MainActor
    @Test func thermalTimeoutPreservesFinishedPhotosAndResumesOnlyRemainingQueue() async throws {
        var thermal = ProcessInfo.ThermalState.nominal
        var seen: [Int] = []
        let photo = try makePhoto(.black)
        let batch = GarmentImportBatch(backpressure: .init(thermalState: { thermal }, wait: {}, maximumWaits: 1))
        await batch.add((1...3).map { n in
            GarmentImportSource {
                seen.append(n)
                if n == 1 { thermal = .critical }
                return photo
            }
        }, category: .shirts)
        let ids = batch.entries.map(\.id)
        let first = try #require(batch.entries.first?.image?.full)
        #expect(seen == [1])
        #expect(batch.readyCount == 1)
        #expect(batch.canResumeQueuedPhotos)
        thermal = .fair
        await batch.resumeQueuedPhotos(context: .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false))))
        #expect(batch.entries.map(\.id) == ids)
        #expect(batch.entries.first?.image?.full == first)
        #expect(try Data(contentsOf: first) == photo.original)
        #expect(seen == [1,2,3])
        #expect(batch.readyCount == 3)
        #expect(!batch.canResumeQueuedPhotos)
    }

    @MainActor
    @Test func interruptRejectsStaleThermalWaitAndKeepsSourceForExplicitResume() async throws {
        var thermal = ProcessInfo.ThermalState.serious
        var resume: CheckedContinuation<Void, Never>?
        var prepared = 0
        let photo = try makePhoto(.green)
        let batch = GarmentImportBatch(backpressure: .init(thermalState: { thermal }, wait: {
            await withCheckedContinuation { resume = $0 }
        }, maximumWaits: 2))
        let worker = Task {
            await batch.add([GarmentImportSource { prepared += 1; return photo }], category: .shirts)
        }
        while resume == nil { await Task.yield() }
        #expect(batch.isCooling && batch.isWorking)
        batch.interrupt()
        thermal = .nominal
        resume?.resume()
        await worker.value
        #expect(prepared == 0)
        #expect(!batch.isCooling && batch.canResumeQueuedPhotos)
        await batch.resumeQueuedPhotos(context: .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false))))
        #expect(prepared == 1)
        #expect(batch.readyCount == 1)
    }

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
    @Test func boundedBatchPreservesReadyItemsAndAllowsRetryAfterCapacityFailure() async throws {
        let directory = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let batch = GarmentImportBatch(requiresDuplicateReview: true)
        let distinct = try (0...GarmentImportBatch.maximumPhotos).map {
            try makePhoto(UIColor(hue: CGFloat($0) / 30, saturation: 0.96, brightness: 0.86, alpha: 1))
        }
        var attempts: [Int] = []
        let sources = distinct.enumerated().map { index, photo in
            GarmentImportSource {
                attempts.append(index)
                if index == 11, attempts.filter({ $0 == index }).count == 1 { throw URLError(.notConnectedToInternet) }
                return photo
            }
        }
        await batch.add(sources, category: .shirts)
        #expect(batch.entries.count == GarmentImportBatch.maximumPhotos)
        #expect(attempts == Array(0..<GarmentImportBatch.maximumPhotos))
        let failed = try #require(batch.entries.first(where: { $0.failed }))
        #expect(batch.readyCount == 23)
        #expect(try batch.save(to: store) == 23)
        #expect(batch.entries.map(\.id) == [failed.id])
        await batch.retry(failed.id, context: store.smartImportContext)
        #expect(batch.readyCount == 1)
        #expect(try batch.save(to: store) == 1)
        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.garments.count == 24)
        #expect(Set(reopened.garments.map(\.id)).count == 24)
        #expect(attempts.last == 11 && attempts.count == 25)
    }

    @MainActor
    @Test(arguments: [4, 12, 24])
    func smartReviewRestoresPartialBatchWithoutRepeatingAnalysisOrSaves(size: Int) async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let drafts = folder.appending(path: "pending")
        let wardrobe = folder.appending(path: "wardrobe")
        let store = WardrobeStore(directory: wardrobe)
        let batch = GarmentImportBatch(requiresDuplicateReview: true, persistent: true, draftDirectory: drafts)
        var loads = 0
        let photo = try makePhoto(.blue)
        let sources = (0..<size).map { position in
            GarmentImportSource {
                loads += 1
                if position == size - 1 { throw CocoaError(.fileReadCorruptFile) }
                return photo
            }
        }
        await batch.add(sources, category: .trousers)
        let first = try #require(batch.entries.first)
        let second = batch.entries[1]
        #expect(batch.isBatchSession)
        #expect(batch.reviewReasons(second) == [.duplicate])
        #expect(!batch.completeReview(second.id))
        #expect(try batch.save(to: store) == 1)
        #expect(batch.savedCount == 1)

        let restored = GarmentImportBatch(requiresDuplicateReview: true, persistent: true, draftDirectory: drafts)
        restored.reconcile(with: store)
        #expect(restored.savedEntries.map(\.id) == [first.id])
        #expect(restored.entries.count == size - 1)
        #expect(restored.entries.last?.failed == true)
        let pending = try #require(restored.entry(second.id))
        #expect(restored.reviewReasons(pending) == [.duplicate])
        let url = try #require(pending.photo?.original.full)
        #expect(try Data(contentsOf: url) == photo.original)
        restored.keepDuplicate(second.id)
        #expect(restored.completeReview(second.id))
        #expect(try restored.save(to: store) == 1)
        #expect(try restored.save(to: store) == 0)
        #expect(loads == size)
        #expect(store.garments.count == 2)

        for row in restored.entries { restored.remove(row.id) }
        let summary = GarmentImportBatch(requiresDuplicateReview: true, persistent: true, draftDirectory: drafts)
        #expect(summary.savedCount == 2)
        #expect(summary.removedCount == size - 2)
        #expect(summary.entries.isEmpty)
        summary.finishSession()
        let reset = GarmentImportBatch(requiresDuplicateReview: true, persistent: true, draftDirectory: drafts)
        #expect(reset.savedCount == 0 && reset.removedCount == 0 && !reset.isBatchSession)
    }

    @MainActor
    @Test func smartReviewCommitsOnlyTheSelectedGarmentAndProtectsUnresolvedDrafts() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let drafts = folder.appending(path: "pending")
        let wardrobe = WardrobeStore(directory: folder.appending(path: "wardrobe"))
        let batch = GarmentImportBatch(requiresDuplicateReview: true, persistent: true, draftDirectory: drafts)
        let blue = try makePhoto(.blue)
        let brown = try makePhoto(.brown)
        let green = try makePhoto(.green)
        await batch.add([.init { blue }, .init { brown }, .init { green }])
        let ids = batch.entries.map(\.id)
        batch.setCategory(.shirts, for: ids[0])
        batch.setCategory(.trousers, for: ids[1])
        #expect(try batch.saveReviewed(ids[2], to: wardrobe) == 0)
        #expect(try batch.saveReviewed(ids[1], to: wardrobe) == 1)
        #expect(batch.entries.map(\.id) == [ids[0], ids[2]])
        #expect(wardrobe.garments.map(\.id) == [ids[1]])
        #expect(try batch.saveReviewed(ids[1], to: wardrobe) == 0)
        let resumed = GarmentImportBatch(requiresDuplicateReview: true, persistent: true, draftDirectory: drafts)
        #expect(resumed.savedCount == 1)
        #expect(resumed.entries.map(\.id) == [ids[0], ids[2]])
        #expect(try resumed.save(to: wardrobe) == 1)
        #expect(resumed.entries.map(\.id) == [ids[2]])
        #expect(Set(wardrobe.garments.map(\.id)) == Set(ids.prefix(2)))
    }

    @MainActor
    @Test func smartReviewReconcilesACommittedWardrobeWriteBeforeTheReceipt() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let drafts = folder.appending(path: "pending")
        let store = WardrobeStore(directory: folder.appending(path: "wardrobe"))
        let batch = GarmentImportBatch(persistent: true, draftDirectory: drafts)
        let original = try makePhoto(.blue)
        await batch.add([.init { original }], category: .shirts)
        let row = try #require(batch.entries.first)
        let photo = try #require(row.photo)
        #expect(try store.importGarments([.init(id: row.id, category: .shirts, photoURL: photo.original.full)]) == 1)

        let restored = GarmentImportBatch(persistent: true, draftDirectory: drafts)
        restored.reconcile(with: store)
        #expect(restored.savedEntries.map(\.id) == [row.id])
        #expect(restored.entries.isEmpty)
        #expect(try restored.save(to: store) == 0)
        #expect(store.garments.count == 1)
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
    @Test func populatedStoreRollbackLeavesEveryExistingFileByteIdentical() throws {
        let scratch = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let directory = scratch.appending(path: "wardrobe")
        let store = WardrobeStore(directory: directory)
        let prior = Garment(name: "Pinned garment", category: .shirts, color: .white)
        let priorPhoto = try makePhoto(.white).original
        let priorSource = try studioCutout()
        try store.save(prior, photo: priorPhoto, cutout: priorSource, originalSource: priorSource)
        try store.save(Garment(category: .trousers), photo: nil)
        try store.save(Garment(category: .shoes), photo: nil)
        let outfit = Outfit(occasion: .office, garmentIDs: store.garments.map(\.id))
        try store.chooseToday(OutfitSelection(outfit: outfit))
        func snapshot() throws -> [String: Data] {
            let paths = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            return try Dictionary(uniqueKeysWithValues: paths.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        let before = try snapshot()
        let input = scratch.appending(path: "new.jpg")
        try makePhoto(.orange).original.write(to: input)
        let ready = GarmentFileImport(id: UUID(), category: .shoes, photoURL: input)
        let missing = GarmentFileImport(id: UUID(), category: .skirts, photoURL: scratch.appending(path: "lost.jpg"))

        #expect(throws: (any Error).self) { try store.importGarments([ready, missing]) }
        #expect(try snapshot() == before)
        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.garments == store.garments)
        #expect(reopened.wearHistory == store.wearHistory)
        #expect(reopened.plan == store.plan)
        #expect(try reopened.importGarments([ready]) == 1)
        #expect(try reopened.importGarments([ready]) == 0)
        #expect(WardrobeStore(directory: directory).garments.count == 4)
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
    @Test func legacyUpgradePersistsCanonicalPhotoAndDatedWearExactlyOnce() throws {
        let directory = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let current = WardrobeStore(directory: directory)
        let shirt = Garment(name: "Legacy shirt", category: .shirts, color: .white)
        let trousers = Garment(category: .trousers)
        let shoes = Garment(category: .shoes)
        let photo = try makePhoto(.yellow).original
        let delivered = try studioCutout()
        try current.save(shirt, photo: photo, cutout: delivered, originalSource: delivered)
        try current.save(trousers, photo: nil)
        try current.save(shoes, photo: nil)
        let dated = CalendarDay.today
        let chosen = Outfit(occasion: .office, garmentIDs: [shirt.id, trousers.id, shoes.id])
        try current.chooseToday(OutfitSelection(outfit: chosen))
        let manifest = directory.appending(path: "wardrobe.json")
        let bytes = try Data(contentsOf: manifest)
        var legacy = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        legacy.removeValue(forKey: "wearHistory")
        let original = try #require(current.garments.first { $0.id == shirt.id })
        let photoID = try #require(original.photoID)
        let canonicalURL = try #require(current.photoURL(for: original, thumbnail: false))
        let sourceURL = directory.appending(path: "\(photoID.uuidString)-source-v1")
        try JSONSerialization.data(withJSONObject: legacy).write(to: manifest, options: .atomic)

        let migrated = WardrobeStore(directory: directory)
        let preserved = try #require(migrated.garments.first { $0.id == shirt.id })
        #expect(preserved == original)
        #expect(migrated.wearSummary(for: chosen).count == 1)
        #expect(migrated.wearByGarment[shirt.id]?.lastWorn == dated)
        #expect(try Data(contentsOf: canonicalURL) == photo)
        #expect(try Data(contentsOf: sourceURL) == delivered)
        try migrated.save(preserved, photo: nil)

        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.garments.first { $0.id == shirt.id }?.photoID == photoID)
        #expect(reopened.wearSummary(for: chosen).count == 1)
        #expect(try Data(contentsOf: sourceURL) == delivered)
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

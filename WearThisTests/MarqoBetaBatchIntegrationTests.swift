import Foundation
import Testing
import UIKit
@testable import WearThis

/// Hosted app integration, not Photos permissions, a physical-device check,
/// or a classification accuracy benchmark. Every photo is generated in-process.
struct MarqoBetaBatchIntegrationTests {
    @MainActor @Test(.enabled(if: ["ro.wearthis.ios.beta", UnifiedRuntime.bundleID].contains(Bundle.main.bundleIdentifier ?? "")))
    func hostedBetaBatchRunsTwentyFourNativeInferencesWithRetryReviewAndPersistence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "wearthis-beta-batch-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let provider = MarqoBetaProvider(expectedBundleIdentifier: try #require(Bundle.main.bundleIdentifier))
        let configured = await provider.isConfigured
        try #require(configured, "Real app host must include the verified Core ML + prototype bundles.")
        let store = WardrobeStore(directory: directory, betaProvider: provider)
        // Keep this test about native model and draft/storage integration;
        // it does not simulate or claim a thermal transition.
        let batch = GarmentImportBatch(requiresDuplicateReview: true,
                                       backpressure: .init(thermalState: { .nominal }, wait: {}, maximumWaits: 0))
        var bytes = try (0..<22).map(Self.jacket)
        #expect(Set(bytes.map(GarmentVisualEvidence.fingerprint)).count == 22)
        // 22 unique rows, 1 intentional duplicate, 1 corrupt JPEG and 1
        // over-cap sentinel that must never appear in the batch.
        bytes.append(bytes[0])
        let broken = Data([0xFF, 0xD8, 0xFF, 0x00, 0xFF])
        var sources = bytes.map(GarmentImportSource.camera)
        sources.append(.camera(broken))
        sources.append(.camera(try Self.jacket(23)))

        await batch.add(sources, context: store.smartImportContext)
        #expect(batch.entries.count == GarmentImportBatch.maximumPhotos)
        #expect(batch.entries.filter(\.failed).count == 1)
        #expect(batch.entries.prefix(23).allSatisfy {
            $0.draft.assessment?.betaObservation != nil && !$0.failed && $0.photo != nil
        })
        #expect(batch.entries.prefix(23).allSatisfy { $0.category != .unknown })
        #expect(batch.entries.filter(batch.isReady).allSatisfy { !$0.requiresBetaReview })
        let failure = try #require(batch.entries.last)
        #expect(failure.failed && failure.photo == nil)
        let retry = try Self.jacket(24)
        await batch.retry(failure.id, replacingWith: .camera(retry), context: store.smartImportContext)
        bytes.append(retry)
        #expect(batch.entries.count == 24)
        #expect(batch.entries.allSatisfy {
            $0.draft.assessment?.betaObservation?.semanticColorScores.count == 11 &&
            $0.draft.assessment?.betaCategoryAlternatives.count == 3 &&
            $0.draft.assessment?.evidence.vector == nil &&
            $0.category != .unknown && !$0.failed && $0.photo != nil
        })

        let duplicate = try #require(batch.entries.dropFirst(22).first)
        #expect(batch.isDuplicate(duplicate))
        #expect(batch.entries.filter(batch.isDuplicate).count == 1)
        let itemIDs = batch.entries.map(\.id)
        for id in itemIDs { batch.markBetaReviewed(id) }
        #expect(batch.readyCount == 23)
        batch.keepDuplicate(duplicate.id)
        #expect(batch.readyCount == 24)

        let edited = try #require(batch.entry(failure.id))
        var draft = edited.draft
        var item = draft.garment
        let manuallyChosenCategory: GarmentCategory = item.category == .outerwear ? .shirts : .outerwear
        item.category = manuallyChosenCategory
        item.color = .yellow
        draft.edit(item)
        batch.setDraft(draft, for: failure.id)
        batch.markBetaReviewed(failure.id)
        let saved = try batch.save(to: store)
        #expect(saved == 24)
        #expect(batch.entries.isEmpty)
        await provider.unload()

        // New store instance opens the same isolated manifest. Application
        // process relaunch is not implied by this simulator persistence test.
        let reopened = WardrobeStore(directory: directory, betaProvider: provider)
        #expect(!reopened.storageUnavailable)
        #expect(Set(reopened.garments.map(\.id)) == Set(itemIDs))
        #expect(Set(reopened.garments.compactMap(\.photoID)).count == 24)
        for (id, expected) in zip(itemIDs, bytes) {
            let item = try #require(reopened.garments.first { $0.id == id })
            let exact = try #require(reopened.exactPhotoSource(for: item))
            #expect(try Data(contentsOf: exact) == expected)
            #expect(reopened.classificationHistory.evidence(for: item.photoID) == nil)
        }
        let editedAfterReopen = try #require(reopened.garments.first { $0.id == failure.id })
        #expect(editedAfterReopen.category == manuallyChosenCategory)
        #expect(editedAfterReopen.color == .yellow)
        #expect(editedAfterReopen.attributeProvenance?[.category]?.source == .userEdited)
        #expect(editedAfterReopen.attributeProvenance?[.color]?.source == .userEdited)
    }

    @MainActor private static func jacket(_ index: Int) throws -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            UIColor(white: 0.96, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            UIColor(hue: CGFloat(index) / 26, saturation: 0.63, brightness: 0.52, alpha: 1).setFill()
            context.fill(CGRect(x: 31, y: 23, width: 66, height: 79))
            context.fill(CGRect(x: 19, y: 24, width: 90, height: 32))
            UIColor(white: 0.4, alpha: 1).setFill()
            context.fill(CGRect(x: 61 + CGFloat(index % 5), y: 29, width: 3, height: 63))
        }
        return try #require(image.jpegData(compressionQuality: 0.94))
    }
}

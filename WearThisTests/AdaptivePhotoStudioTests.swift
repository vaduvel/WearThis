import CoreImage
import Foundation
import Testing
import UIKit
@testable import WearThis

@MainActor
struct AdaptivePhotoStudioTests {
    private func image(transparent: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !transparent
        return UIGraphicsImageRenderer(size: .init(width: 96, height: 128), format: format).image { context in
            if !transparent { UIColor.white.setFill(); context.fill(.init(x: 0, y: 0, width: 96, height: 128)) }
            UIColor.blue.setFill()
            context.fill(.init(x: 18, y: 8, width: 48, height: 64))
        }
    }

    @Test func diagnosticsRejectBlankAndOpaqueFrames() throws {
        let original = try #require(image(transparent: false).cgImage)
        #expect(throws: AdaptivePhotoStudio.Failure.self) {
            _ = try AdaptivePhotoStudio.render(CIImage(cgImage: original), source: original, instances: 1, method: .highResolution)
        }
        let clear = CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 96, height: 128))
        #expect(throws: AdaptivePhotoStudio.Failure.self) {
            _ = try AdaptivePhotoStudio.render(clear, source: original, instances: 1, method: .highResolution)
        }
    }

    @Test func validMaskHasOriginalFrameDiagnosticsAndPalette() throws {
        let original = try #require(image(transparent: false).cgImage)
        let mask = try #require(image(transparent: true).cgImage)
        let result = try AdaptivePhotoStudio.render(CIImage(cgImage: mask), source: original, instances: 1, method: .selective,
            review: [.init(x: 0.3, y: 0.1, include: true), .init(x: 0.3, y: 0.75, include: false)])
        #expect(result.reviewAlpha == [1, 0])
        let diag = try #require(result.diagnostics)
        #expect(abs(diag.coverage - 0.25) < 0.02)
        #expect(diag.borderContact == 0)
        #expect(diag.width == 96 && diag.height == 128)
        #expect(!result.palette.isEmpty)
        let derivative = try #require(UIImage(data: result.png))
        #expect(derivative.size.height < 128)
    }

    @Test func existingRefinementPreservesIdentityBytesAndManualAttributesAfterReopen() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WardrobeStore(directory: dir)
        let photo = try #require(image(transparent: false).jpegData(compressionQuality: 0.85))
        let exact = try #require(image(transparent: false).pngData())
        let oldMask = try #require(image(transparent: true).pngData())
        let input = Garment(name: "Manual QA", category: .shirts, color: .white, seasons: [.autumn])
        try store.save(input, photo: photo, cutout: oldMask, originalSource: exact)
        let original = try #require(store.garments.first)
        let oldDerivative = try #require(store.photoDisplayURL(for: original, thumbnail: false))
        let mask = try #require(image(transparent: true).cgImage)
        let source = try #require(image(transparent: false).cgImage)
        let candidate = try AdaptivePhotoStudio.render(CIImage(cgImage: mask), source: source,
                                                      instances: 1, method: .selective)
        try store.applyPhotoRefinement(candidate, to: original)
        let reopened = WardrobeStore(directory: dir)
        let saved = try #require(reopened.garments.first)
        #expect(saved.id == original.id && saved.photoID == original.photoID && saved.photoDigest == original.photoDigest)
        #expect(saved.name == original.name && saved.category == original.category && saved.color == original.color)
        #expect(saved.seasons == original.seasons && saved.attributeProvenance == original.attributeProvenance)
        let exactURL = try #require(reopened.exactPhotoSource(for: saved))
        let originalURL = try #require(reopened.photoURL(for: saved, thumbnail: false))
        let final = try #require(reopened.photoDisplayURL(for: saved, thumbnail: false))
        #expect(try Data(contentsOf: exactURL) == exact)
        #expect(try Data(contentsOf: originalURL) == photo)
        #expect(try Data(contentsOf: final) == candidate.png)
        #expect(final != oldDerivative)
        #expect(!FileManager.default.fileExists(atPath: oldDerivative.path))
        #expect(throws: (any Error).self) { try store.applyPhotoRefinement(candidate, to: original) }
    }
}

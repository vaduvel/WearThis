import Foundation
import Testing
@testable import WearThis

struct CaptureQualitySignalTests {
    @Test func onlyNearlyFlatExtremesProduceExposureAdvice() {
        #expect(CaptureQualitySignal.exposure(sample: .init(repeating: 6, count: 1024)) == .nearlyBlack)
        #expect(CaptureQualitySignal.exposure(sample: .init(repeating: 250, count: 1024)) == .nearlyWhite)
        #expect(CaptureQualitySignal.exposure(sample: .init(repeating: 128, count: 1024)) == nil)
        #expect(CaptureQualitySignal.exposure(sample: [1, 2]) == nil)
    }

    @Test func veryDarkAndVeryLightGarmentsWithContrastDoNotTrigger() {
        for (garment, backdrop) in [(UInt8(0), UInt8(220)), (UInt8(255), UInt8(20))] {
            var frame = [UInt8](repeating: garment, count: 1024)
            for i in 0..<32 { frame[i] = backdrop }
            #expect(CaptureQualitySignal.exposure(sample: frame) == nil)
        }
    }

    @Test func gradualSoftPreviewAndSharpEdgeAreSeparatedWithoutFlaggingPlainGarments() {
        let soft = (0..<96).flatMap { _ in (0..<96).map { UInt8(30 + $0 * 2) } }
        let sharp = (0..<96).flatMap { _ in (0..<96).map { UInt8($0 < 48 ? 30 : 220) } }
        #expect(CaptureQualitySignal.lowDetail(sample: soft, width: 96, height: 96))
        #expect(!CaptureQualitySignal.lowDetail(sample: sharp, width: 96, height: 96))
        #expect(!CaptureQualitySignal.lowDetail(sample: .init(repeating: 120, count: 96 * 96), width: 96, height: 96))
    }

    @Test func nearCopyRequiresColorStructureAndAspectAgreement() throws {
        func pixels(redShift: Int = 0, smallShift: Int = 0) -> [UInt8] {
            (0..<16).flatMap { y in
                (0..<16).flatMap { x -> [UInt8] in
                    let base = 30 + (x * 6 + y * 3)
                    return [UInt8(base + redShift + smallShift), UInt8(base + smallShift), UInt8(base + smallShift), 255]
                }
            }
        }
        let a = try #require(PhotoSimilaritySignature.fromRGBA(pixels(), aspect: 0.8))
        let copy = try #require(PhotoSimilaritySignature.fromRGBA(pixels(smallShift: 3), aspect: 0.81))
        let color = try #require(PhotoSimilaritySignature.fromRGBA(pixels(redShift: 75), aspect: 0.8))
        let aspect = try #require(PhotoSimilaritySignature.fromRGBA(pixels(), aspect: 1.2))
        #expect(a.isNearCopy(of: copy))
        #expect(!a.isNearCopy(of: color))
        #expect(!a.isNearCopy(of: aspect))
        #expect(PhotoSimilaritySignature.fromRGBA(.init(repeating: 128, count: 1024), aspect: 1) == nil)
    }

    @Test func unreadableURLOnlyGeneratesAdvice() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(CaptureQualitySignal.inspect(missing) == .unreadable)
    }
}

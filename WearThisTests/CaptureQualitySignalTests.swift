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

    @Test func unreadableURLOnlyGeneratesAdvice() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(CaptureQualitySignal.inspect(missing) == .unreadable)
    }
}

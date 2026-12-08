import Foundation
import CoreGraphics
import CoreML
import Dispatch
import ImageIO

@available(iOS 17.0, macOS 14.0, *)
public enum SAMBenchmarkSupport {
    public struct Row: Codable {
        public let imageDecodeMS: Double
        public let preprocessMS: Double
        public let encodeMS: Double
        public let promptMS: [Double]
        public let maskRenderMS: Double
        public let maskWidth: Int
        public let maskHeight: Int
        public let foregroundFraction: Double
        public let scores: [Float]
        /// Fraction of output pixels that differ between the final and penultimate prompt lists.
        public let refinementChangedFraction: Double?
    }

    /// Prompt sets represent complete point lists; repeat an identical list to measure warm replay.
    /// Returned mask is full-frame, top-left, and independent of the input image bytes.
    public static func run(
        model: WearThisSAM2Tiny, originalURL: URL, promptSets: [[WearThisSAM2Tiny.Point]],
        maxOutputSide: Int? = nil
    ) throws -> (Row, [UInt8]) {
        guard !promptSets.isEmpty, maxOutputSide.map({ $0 > 0 }) ?? true else {
            throw WearThisSAM2Tiny.AdapterError.invalidPrompt
        }
        let start = DispatchTime.now()
        let image = try decodeOriented(originalURL)
        let decoded = DispatchTime.now()
        let prepared = try model.prepare(image)
        let prepped = DispatchTime.now()
        let embedding = try model.encode(prepared)
        let encoded = DispatchTime.now()
        var timings: [Double] = []
        var previous: WearThisSAM2Tiny.Mask?
        var current: WearThisSAM2Tiny.Mask?
        for points in promptSets {
            let time = DispatchTime.now()
            previous = current
            current = try model.predict(embedding, points: points)
            timings.append(diff(time, DispatchTime.now()))
        }
        let mask = current!
        let scale = min(1.0, Double(maxOutputSide ?? max(image.width,image.height)) / Double(max(image.width,image.height)))
        let w = max(1, Int((Double(image.width)*scale).rounded()))
        let h = max(1, Int((Double(image.height)*scale).rounded()))
        let renderStart = DispatchTime.now()
        let binary = try mask.binary(width: w, height: h)
        let renderEnd = DispatchTime.now()
        let previousBinary = try previous?.binary(width: w, height: h)
        let changed = previousBinary.map { old in
            var count = 0
            for i in binary.indices where binary[i] != old[i] { count += 1 }
            return Double(count)/Double(binary.count)
        }
        let foreground = binary.reduce(into: 0) { count, byte in if byte == 255 { count += 1 } }
        return (Row(imageDecodeMS: diff(start, decoded), preprocessMS: diff(decoded, prepped),
                    encodeMS: diff(prepped, encoded), promptMS: timings,
                    maskRenderMS: diff(renderStart, renderEnd), maskWidth: w, maskHeight: h,
                    foregroundFraction: Double(foreground)/Double(binary.count),
                    scores: mask.scores, refinementChangedFraction: changed), binary)
    }

    private static func diff(_ start: DispatchTime, _ end: DispatchTime) -> Double {
        Double(end.uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
    }

    public static func decodeOriented(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...30_000).contains(w), (1...30_000).contains(h), w * h <= 64_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w,h)
              ] as CFDictionary) else { throw WearThisSAM2Tiny.AdapterError.invalidGeometry }
        return image
    }

    public static func maskImage(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, !width.multipliedReportingOverflow(by: height).overflow,
              bytes.count == width * height, let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

import CoreGraphics
import CoreML
import Foundation

/// Research-only adapter for metaclass's pinned BiRefNet Lite 1024 FP16-compute / Float32 I/O r1.
public final class BiRefNetLite {
    public struct Matte {
        public let width: Int
        public let height: Int
        /// Row-major top-left origin, unthresholded foreground probability.
        public let alpha: [Float]
        /// Model invocation only. Input normalization and alpha processing excluded.
        public let inferenceMilliseconds: Double

        public func grayImage() -> CGImage? {
            let bytes = Data(alpha.map { UInt8((max(0, min(1, $0)) * 255).rounded()) })
            guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                           bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true,
                           intent: .defaultIntent)
        }
    }

    public enum Failure: Error {
        case wrongModelContract
        case cannotDraw
        case missingMask
        case nonFiniteMask
    }

    public static let size = 1024
    public static let archiveSHA256 = "46e7f3306069d1385761c0db86d65913dc3f980bf5348eb0c3db429e3f8414b7"

    private let model: MLModel

    public init(compiledURL: URL, computeUnits: MLComputeUnits = .cpuOnly) throws {
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        model = try MLModel(contentsOf: compiledURL, configuration: config)
        let input = model.modelDescription.inputDescriptionsByName["image"]?.multiArrayConstraint
        let output = model.modelDescription.outputDescriptionsByName["mask_logits"]?.multiArrayConstraint
        guard input?.shape.map(\.intValue) == [1, 3, 1024, 1024], input?.dataType == .float32,
              output?.shape.map(\.intValue) == [1, 1, 1024, 1024], output?.dataType == .float32
        else { throw Failure.wrongModelContract }
    }

    /// Requires an EXIF-oriented source, not a crop. Uses stretch resize (upstream PyTorch default);
    /// the square returned matte maps over the complete oriented source bounds.
    public static func input(for image: CGImage) throws -> MLMultiArray {
        let n = size
        var rgba = [UInt8](repeating: 0, count: n * n * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.cannotDraw }
        let drawn = rgba.withUnsafeMutableBytes { p in
            guard let ctx = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                      bytesPerRow: 4 * n, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                                  CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drawn else { throw Failure.cannotDraw }
        let tensor = try MLMultiArray(shape: [1, 3, NSNumber(value: n), NSNumber(value: n)],
                                      dataType: .float32)
        let p = tensor.dataPointer.assumingMemoryBound(to: Float.self)
        let stride = tensor.strides.map(\.intValue)
        let mean: [Float] = [0.485, 0.456, 0.406]
        let std: [Float] = [0.229, 0.224, 0.225]
        for c in 0..<3 {
            for y in 0..<n {
                for x in 0..<n {
                    p[c * stride[1] + y * stride[2] + x * stride[3]] =
                        (Float(rgba[(y * n + x) * 4 + c]) / 255 - mean[c]) / std[c]
                }
            }
        }
        return tensor
    }

    /// Check cancellation before allocating and after the synchronous Core ML call.
    /// The public synchronous prediction call is not interruptible mid-flight.
    public func predict(_ orientedImage: CGImage) throws -> Matte {
        try Task.checkCancellation()
        let input = try Self.input(for: orientedImage)
        try Task.checkCancellation()
        let provider = try MLDictionaryFeatureProvider(dictionary: ["image": input])
        let start = DispatchTime.now().uptimeNanoseconds
        let features = try model.prediction(from: provider)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        try Task.checkCancellation()
        guard let output = features.featureValue(for: "mask_logits")?.multiArrayValue,
              output.shape.map(\.intValue) == [1, 1, Self.size, Self.size],
              output.dataType == .float32 else { throw Failure.missingMask }
        let stride = output.strides.map(\.intValue)
        let src = output.dataPointer.assumingMemoryBound(to: Float.self)
        let n = Self.size
        var alpha = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let v = src[y * stride[2] + x * stride[3]]
                guard v.isFinite else { throw Failure.nonFiniteMask }
                alpha[y * n + x] = v >= 0 ? 1 / (1 + exp(-v)) : exp(v) / (1 + exp(v))
            }
        }
        try Task.checkCancellation()
        return Matte(width: n, height: n, alpha: alpha, inferenceMilliseconds: elapsed)
    }
}

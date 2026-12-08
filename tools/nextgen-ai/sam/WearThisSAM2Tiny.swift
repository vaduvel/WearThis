#if os(macOS) || PFIE_EVALUATION || WEARTHIS_SAM_RESEARCH
import Foundation
import CoreGraphics
import CoreML
import Dispatch
import Vision

/// Research-only adapter for Apple's exact FP16 SAM2.1 Tiny model triplet.
@available(iOS 17.0, macOS 14.0, *)
public final class WearThisSAM2Tiny {
    public struct Point {
        public let x: Double
        public let y: Double
        public let positive: Bool

        /// Coordinates normalized independently by original oriented width and height, top-left origin.
        public init(x: Double, y: Double, positive: Bool = true) {
            self.x = x
            self.y = y
            self.positive = positive
        }

        public init(pixelX: Double, pixelY: Double, width: Int, height: Int, positive: Bool = true) {
            self.init(x: pixelX / Double(width), y: pixelY / Double(height), positive: positive)
        }
    }

    public struct PreparedImage {
        fileprivate let input: MLFeatureValue
        fileprivate let width: Int
        fileprivate let height: Int
    }

    public struct Embedding {
        fileprivate let features: MLFeatureProvider
        public let originalWidth: Int
        public let originalHeight: Int
    }

    public struct Mask {
        public let logits: [Float]
        public let width: Int
        public let height: Int
        public let originalWidth: Int
        public let originalHeight: Int
        public let score: Float
        public let scores: [Float]

        /// Samples bilinear logits before applying the zero-logit threshold (align_corners=false).
        /// Input is normalized in the same oriented, top-left image coordinates as prompts.
        public func logit(x: Double, y: Double) -> Float? {
            guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return nil }
            let sx = min(Double(width - 1), max(0, x * Double(width) - 0.5))
            let sy = min(Double(height - 1), max(0, y * Double(height) - 0.5))
            let x0 = Int(sx), y0 = Int(sy)
            let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
            let dx = Float(sx - Double(x0)), dy = Float(sy - Double(y0))
            let a = logits[y0 * width + x0] * (1 - dx) + logits[y0 * width + x1] * dx
            let b = logits[y1 * width + x0] * (1 - dx) + logits[y1 * width + x1] * dx
            return a * (1 - dy) + b * dy
        }

        /// A 0/255 grayscale plane, row 0 at top. Default size is the oriented original.
        public func binary(width: Int? = nil, height: Int? = nil) throws -> [UInt8] {
            let w = width ?? originalWidth, h = height ?? originalHeight
            guard w > 0, h > 0, !w.multipliedReportingOverflow(by: h).overflow, w * h <= 64_000_000 else {
                throw AdapterError.invalidGeometry
            }
            var output = [UInt8](repeating: 0, count: w*h)
            for y in 0..<h {
                if y.isMultiple(of: 64) { try Task.checkCancellation() }
                for x in 0..<w {
                    if logit(x: (Double(x)+0.5)/Double(w), y: (Double(y)+0.5)/Double(h))! > 0 {
                        output[y*w+x] = 255
                    }
                }
            }
            return output
        }
    }

    public enum AdapterError: Error {
        case invalidGeometry, invalidPrompt, invalidModelContract(String), nonFiniteOutput
    }

    private let imageModel: MLModel
    private let promptModel: MLModel
    private let maskModel: MLModel
    private let imageConstraint: MLImageConstraint
    public let loadMilliseconds: Double

    /// Expects the compiled .mlmodelc directories, never downloads models. Serialize access.
    public init(compiledModels: URL, computeUnits: MLComputeUnits = .cpuAndGPU) throws {
        let start = DispatchTime.now().uptimeNanoseconds
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        func load(_ component: String) throws -> MLModel {
            try MLModel(contentsOf: compiledModels.appendingPathComponent("SAM2_1Tiny\(component)FLOAT16.mlmodelc"), configuration: config)
        }
        imageModel = try load("ImageEncoder")
        promptModel = try load("PromptEncoder")
        maskModel = try load("MaskDecoder")
        guard let constraint = imageModel.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
              constraint.pixelsWide == 1024, constraint.pixelsHigh == 1024,
              promptModel.modelDescription.inputDescriptionsByName["points"]?.multiArrayConstraint?.dataType == .float16,
              promptModel.modelDescription.inputDescriptionsByName["labels"]?.multiArrayConstraint?.dataType == .float16 else {
            throw AdapterError.invalidModelContract("Image/prompt inputs")
        }
        imageConstraint = constraint
        loadMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    /// The caller must orient the original image exactly once (e.g. ImageIO EXIF transform).
    /// The reference Swift demo and Meta predictor resize the entire frame to a 1024 square.
    public func prepare(_ orientedImage: CGImage) throws -> PreparedImage {
        try Task.checkCancellation()
        let input = try MLFeatureValue(cgImage: orientedImage, constraint: imageConstraint,
                                       options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue])
        return PreparedImage(input: input, width: orientedImage.width, height: orientedImage.height)
    }

    public func encode(_ prepared: PreparedImage) throws -> Embedding {
        try Task.checkCancellation()
        let prediction = try imageModel.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": prepared.input]))
        try Task.checkCancellation()
        return Embedding(features: prediction, originalWidth: prepared.width, originalHeight: prepared.height)
    }

    public func encode(_ orientedImage: CGImage) throws -> Embedding {
        try encode(prepare(orientedImage))
    }

    /// A refinement reuses the original image embedding and the new complete point list.
    /// No previous-mask input is exposed by this pinned Apple triplet.
    public func predict(_ embedding: Embedding, points: [Point]) throws -> Mask {
        try Task.checkCancellation()
        guard !points.isEmpty, points.count <= 16,
              points.contains(where: \.positive),
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
                  (0...1).contains($0.x) && (0...1).contains($0.y) }) else {
            throw AdapterError.invalidPrompt
        }
        let coords = try MLMultiArray(shape: [1, NSNumber(value: points.count), 2], dataType: .float16)
        let labels = try MLMultiArray(shape: [1, NSNumber(value: points.count)], dataType: .float16)
        for (i, p) in points.enumerated() {
            coords[[0, NSNumber(value: i), 0]] = NSNumber(value: p.x * Double(imageConstraint.pixelsWide))
            coords[[0, NSNumber(value: i), 1]] = NSNumber(value: p.y * Double(imageConstraint.pixelsHigh))
            labels[[0, NSNumber(value: i)]] = p.positive ? 1 : 0
        }
        let prompt = try promptModel.prediction(from: MLDictionaryFeatureProvider(dictionary: ["points": coords, "labels": labels]))
        try Task.checkCancellation()
        func array(_ source: MLFeatureProvider, _ name: String) throws -> MLMultiArray {
            guard let found = source.featureValue(for: name)?.multiArrayValue else {
                throw AdapterError.invalidModelContract(name)
            }
            return found
        }
        let output = try maskModel.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "image_embedding": try array(embedding.features, "image_embedding"),
            "feats_s0": try array(embedding.features, "feats_s0"),
            "feats_s1": try array(embedding.features, "feats_s1"),
            "sparse_embedding": try array(prompt, "sparse_embeddings"),
            "dense_embedding": try array(prompt, "dense_embeddings")
        ]))
        try Task.checkCancellation()
        let scoresArray = try array(output, "scores"), maskArray = try array(output, "low_res_masks")
        let shape = maskArray.shape.map(\.intValue)
        guard shape == [1,3,256,256], scoresArray.count == 3 else {
            throw AdapterError.invalidModelContract("mask/scores outputs")
        }
        let scores = (0..<3).map { scoresArray[$0].floatValue }
        guard scores.allSatisfy(\.isFinite) else { throw AdapterError.nonFiniteOutput }
        let best = scores.indices.reduce(0) { scores[$1] > scores[$0] ? $1 : $0 }
        let strides = maskArray.strides.map(\.intValue)
        let logits: [Float]
        if maskArray.dataType == .float16 {
            logits = try maskArray.withUnsafeBytes { bytes in
                let pixels = bytes.bindMemory(to: Float16.self)
                let offset = best * strides[1]
                guard offset + 255 * strides[2] + 255 * strides[3] < pixels.count else {
                    throw AdapterError.invalidModelContract("mask strides")
                }
                return (0..<(256*256)).map { i in
                    Float(pixels[offset + (i / 256) * strides[2] + (i % 256) * strides[3]])
                }
            }
        } else {
            throw AdapterError.invalidModelContract("FP16 raw masks")
        }
        guard logits.allSatisfy(\.isFinite) else { throw AdapterError.nonFiniteOutput }
        return Mask(logits: logits, width: 256, height: 256,
                    originalWidth: embedding.originalWidth, originalHeight: embedding.originalHeight,
                    score: scores[best], scores: scores)
    }
}

#endif

import CoreGraphics
import CoreML
import Foundation
import ImageIO

enum FashionCLIPInput {
    static let size = 224
    static let dimension = 512
    static let preprocessing = "center-bilinear-srgb-v1"
    static let modelVersion = "fashionclip-2.0-7e3ba62"
    // A Lab build needs both a compile-time flag and its own application
    // identity. Standard QA and Release cannot enable v3 via arguments.
    static var isLabBuild: Bool {
        #if DEBUG && WEARTHIS_LAB
        Bundle.main.bundleIdentifier == "ro.wearthis.ios.lab"
        #else
        false
        #endif
    }

    enum LabColorPolicy: String {
        case baseline, candidate, separated
    }

    static let labColorPolicy: LabColorPolicy = {
        guard isLabBuild else { return .baseline }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-wearthis-lab-color-separated") { return .separated }
        if arguments.contains("-wearthis-lab-color-candidate") { return .candidate }
        return .baseline
    }()

    static var experimentalColorEnabled: Bool {
        labColorPolicy == .candidate
    }

    static var experimentalPairPreviewEnabled: Bool {
        isLabBuild && ProcessInfo.processInfo.arguments.contains("-wearthis-lab-paired-mask")
    }

    static let prototypeVersion = isLabBuild ? 3 : 2
    static let semanticRevision = "\(modelVersion)/\(preprocessing)/\(prototypeVersion)"
    static let artifactLimit = 120_000_000
    private static let mean = [0.48145466, 0.4578275, 0.40821073]
    private static let deviation = [0.26862954, 0.26130258, 0.27577711]

    enum Failure: Error {
        case invalidImage, invalidOutput, invalidModel
    }

    static func tensor(from url: URL) throws -> MLMultiArray {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1280,
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.invalidImage }
        let width = image.width
        let height = image.height
        let rowLength = width * 4
        let bitmap = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: rowLength, space: space, bitmapInfo: bitmap),
              let buffer = canvas.data else { throw Failure.invalidImage }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        canvas.fill(frame)
        canvas.draw(image, in: frame)
        let rgb = buffer.assumingMemoryBound(to: UInt8.self)
        let side = min(width, height)
        let column = interpolationAxis(length: width, side: side)
        let row = interpolationAxis(length: height, side: side)
        let shape: [NSNumber] = [1, 3, NSNumber(value: size), NSNumber(value: size)]
        let values = try MLMultiArray(shape: shape, dataType: .float32)
        values.withUnsafeMutableBufferPointer(ofType: Float.self) { target, strides in
            for y in 0..<size {
                let dy = row[y]
                for x in 0..<size {
                    let dx = column[x]
                    let top = dy.lower * rowLength
                    let bottom = dy.upper * rowLength
                    let left = dx.lower * 4
                    let right = dx.upper * 4
                    for channel in 0..<3 {
                        let first = Double(rgb[top + left + channel]) * (1 - dx.fraction) + Double(rgb[top + right + channel]) * dx.fraction
                        let last = Double(rgb[bottom + left + channel]) * (1 - dx.fraction) + Double(rgb[bottom + right + channel]) * dx.fraction
                        let unit = (first * (1 - dy.fraction) + last * dy.fraction) / 255
                        target[channel * strides[1] + y * strides[2] + x * strides[3]] = Float((unit - mean[channel]) / deviation[channel])
                    }
                }
            }
        }
        return values
    }

    static func embedding(input: MLMultiArray, model: MLModel) throws -> [Double] {
        let inputs = try MLDictionaryFeatureProvider(dictionary: ["pixel_values": MLFeatureValue(multiArray: input)])
        let output = try model.prediction(from: inputs)
        guard let projected = output.featureValue(for: "embedding")?.multiArrayValue,
              projected.shape.map(\.intValue) == [1, dimension] else { throw Failure.invalidOutput }
        let values = (0..<dimension).map { projected[$0].doubleValue }
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard norm.isFinite, norm > 0.0001 else { throw Failure.invalidOutput }
        return values.map { $0 / norm }
    }

    private static func interpolationAxis(length: Int, side: Int) -> [(lower: Int, upper: Int, fraction: Double)] {
        (0..<size).map { index in
            let center = Double(length - side) / 2 + (Double(index) + 0.5) * Double(side) / Double(size) - 0.5
            let position = max(0, min(Double(length - 1), center))
            let floor = Int(position)
            return (floor, min(length - 1, floor + 1), position - Double(floor))
        }
    }
}

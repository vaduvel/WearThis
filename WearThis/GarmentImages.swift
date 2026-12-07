import CoreImage
import CoreTransferable
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import Vision

struct ImportedGarmentPhoto: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("wearthis-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return ImportedGarmentPhoto(url: copy)
        }
    }
}

struct PreparedGarmentPhoto: Sendable {
    let original: Data
    let cutout: Data?
    var palette: [FashionSwatch] = []
    var paletteEstimated = false
    // Exact bytes supplied by the PhotosPicker or camera bridge, separate from the
    // normalized JPEG whose bytes and fingerprints Smart Import already expects.
    var sourceBytes: Data?
}

enum GarmentImages {
    enum ImageError: LocalizedError {
        case unreadable

        var errorDescription: String? {
            "Poza nu a putut fi deschisă. Alege o altă imagine sau încearcă din nou."
        }
    }

    static func prepare(at url: URL) throws -> PreparedGarmentPhoto {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        return try prepare(source: CGImageSourceCreateWithData(bytes as CFData, options), sourceBytes: bytes)
    }

    static func prepare(cameraData: Data) throws -> PreparedGarmentPhoto {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return try prepare(source: CGImageSourceCreateWithData(cameraData as CFData, options), sourceBytes: cameraData)
    }

    static func thumbnail(from data: Data, preserveAlpha: Bool = false) throws -> Data {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        guard let image = downsample(source, maxDimension: 320) else { throw ImageError.unreadable }
        return try preserveAlpha ? encode(image, as: .png) : jpeg(image)
    }

    private static func prepare(source: CGImageSource?, sourceBytes: Data) throws -> PreparedGarmentPhoto {
        guard let image = downsample(source, maxDimension: 1280) else {
            throw ImageError.unreadable
        }
        let original = try jpeg(image)
        let processed = try? removeBackground(from: image)
        if let palette = processed?.palette, !palette.isEmpty {
            return PreparedGarmentPhoto(original: original, cutout: processed?.image, palette: palette, sourceBytes: sourceBytes)
        }
        let estimate = FashionColor.flatBackdropPalette(from: image)
        return PreparedGarmentPhoto(original: original, cutout: processed?.image, palette: estimate, paletteEstimated: !estimate.isEmpty, sourceBytes: sourceBytes)
    }

    static func profile(at url: URL, photoID: UUID, useForeground: Bool = true) throws -> FashionImageProfile {
        let data = try Data(contentsOf: url)
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        guard let image = downsample(source, maxDimension: 1024) else { throw ImageError.unreadable }
        let palette = useForeground ? (try? foreground(from: image)).map { paletteFromForeground($0.image, count: $0.count) } ?? [] : []
        if !palette.isEmpty { return profile(photoID: photoID, data: data, palette: palette) }
        let estimate = FashionColor.flatBackdropPalette(from: image)
        return profile(photoID: photoID, data: data, palette: estimate, estimated: true)
    }

    static func profile(photoID: UUID, data: Data, palette: [FashionSwatch], estimated: Bool = false) -> FashionImageProfile {
        FashionImageProfile(
            photoID: photoID,
            fingerprint: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            palette: palette, status: palette.isEmpty || estimated ? .partial : .ready
        )
    }

    private static func downsample(_ source: CGImageSource?, maxDimension: Int) -> CGImage? {
        guard let source else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    private static func foreground(from image: CGImage) throws -> (image: CIImage, count: Int)? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
        let buffer = try result.generateMaskedImage(
            ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true
        )
        return (CIImage(cvPixelBuffer: buffer), result.allInstances.count)
    }

    private static func paletteFromForeground(_ image: CIImage, count: Int) -> [FashionSwatch] {
        let longestSide = max(image.extent.width, image.extent.height)
        guard count == 1, longestSide > 0 else { return [] }
        let scale = min(1, 256 / longestSide)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let rendered = CIContext().createCGImage(small, from: small.extent) else { return [] }
        return FashionColor.extract(from: rendered)
    }

    private static func removeBackground(from image: CGImage) throws -> (image: Data, palette: [FashionSwatch])? {
        guard let selected = try foreground(from: image) else { return nil }
        let foreground = selected.image
        // A single subject is required. Multiple Vision instances can indicate
        // unrelated foreground objects; keep the original presentation instead.
        guard selected.count == 1 else { return nil }
        return (try transparentCutout(from: foreground), paletteFromForeground(foreground, count: selected.count))
    }

    static func transparentCutout(from foreground: CIImage) throws -> Data {
        let extent = foreground.extent
        guard !extent.isEmpty, !extent.isInfinite else { throw ImageError.unreadable }
        let padding = ceil(min(extent.width, extent.height) * 0.08)
        let frame = extent.insetBy(dx: -padding, dy: -padding).integral
        let transparent = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: frame)
        let composite = foreground.composited(over: transparent)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cutout = CIContext().createCGImage(composite, from: frame, format: .RGBA8, colorSpace: colorSpace)
        else { throw ImageError.unreadable }
        return try encode(cutout, as: .png)
    }

    private static func jpeg(_ image: CGImage) throws -> Data {
        try encode(image, as: .jpeg)
    }

    private static func encode(_ image: CGImage, as type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ImageError.unreadable
        }
        let options = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { throw ImageError.unreadable }
        return data as Data
    }
}

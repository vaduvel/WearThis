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
        return try prepare(source: CGImageSourceCreateWithURL(url as CFURL, options))
    }

    static func prepare(cameraData: Data) throws -> PreparedGarmentPhoto {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return try prepare(source: CGImageSourceCreateWithData(cameraData as CFData, options))
    }

    static func thumbnail(from data: Data) throws -> Data {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        guard let image = downsample(source, maxDimension: 320) else { throw ImageError.unreadable }
        return try jpeg(image)
    }

    private static func prepare(source: CGImageSource?) throws -> PreparedGarmentPhoto {
        guard let image = downsample(source, maxDimension: 1280) else {
            throw ImageError.unreadable
        }
        let original = try jpeg(image)
        let processed = try? removeBackground(from: image)
        if let palette = processed?.palette, !palette.isEmpty {
            return PreparedGarmentPhoto(original: original, cutout: processed?.image, palette: palette)
        }
        let estimate = FashionColor.flatBackdropPalette(from: image)
        return PreparedGarmentPhoto(original: original, cutout: processed?.image, palette: estimate, paletteEstimated: !estimate.isEmpty)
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
        let padding = min(foreground.extent.width, foreground.extent.height) * 0.08
        let frame = foreground.extent.insetBy(dx: -padding, dy: -padding)
        let background = CIImage(color: CIColor(red: 0.96, green: 0.94, blue: 0.91)).cropped(to: frame)
        let composite = foreground.composited(over: background)
        guard let cutout = CIContext().createCGImage(composite, from: frame) else { return nil }
        return (try jpeg(cutout), paletteFromForeground(foreground, count: selected.count))
    }

    private static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImageError.unreadable
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageError.unreadable }
        return data as Data
    }
}

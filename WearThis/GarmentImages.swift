import CoreImage
import CoreTransferable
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
        let cutout = try? removeBackground(from: image)
        return PreparedGarmentPhoto(original: original, cutout: cutout)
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

    private static func removeBackground(from image: CGImage) throws -> Data? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
        let buffer = try result.generateMaskedImage(
            ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true
        )
        let foreground = CIImage(cvPixelBuffer: buffer)
        let padding = min(foreground.extent.width, foreground.extent.height) * 0.08
        let frame = foreground.extent.insetBy(dx: -padding, dy: -padding)
        let background = CIImage(color: CIColor(red: 0.96, green: 0.94, blue: 0.91)).cropped(to: frame)
        let composite = foreground.composited(over: background)
        guard let cutout = CIContext().createCGImage(composite, from: frame) else { return nil }
        return try jpeg(cutout)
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

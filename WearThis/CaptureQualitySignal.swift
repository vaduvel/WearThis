import CoreGraphics
import Foundation
import ImageIO

/// Advisories describe obvious properties of a small preview, never mask or photo quality.
enum CaptureQualitySignal: Equatable, Sendable {
    case unreadable, verySmall, nearlyBlack, nearlyWhite

    var advice: String {
        switch self {
        case .unreadable: "Nu am putut citi poza originală. Poți încerca o altă poză."
        case .verySmall: "Poza are puțini pixeli. Dacă ai originalul la rezoluție mai mare, încearcă-l."
        case .nearlyBlack: "Previzualizarea e aproape complet întunecată. Dacă nu vezi detaliile, încearcă o lumină mai uniformă."
        case .nearlyWhite: "Previzualizarea e aproape complet albă. Dacă nu vezi conturul, încearcă un fundal contrastant, fără lumină directă."
        }
    }

    nonisolated static func inspect(_ url: URL) -> Self? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 32,
                kCGImageSourceShouldCache: false,
              ] as CFDictionary) else { return .unreadable }
        if max(width, height) < 160 { return .verySmall }

        var bytes = [UInt8](repeating: 128, count: 32 * 32)
        let rendered = bytes.withUnsafeMutableBytes { region -> Bool in
            guard let context = CGContext(data: region.baseAddress, width: 32, height: 32,
                                          bitsPerComponent: 8, bytesPerRow: 32,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
            // Map transparent pixels to neutral mid-gray rather than flagging them as black.
            context.setFillColor(gray: 0.5, alpha: 1)
            context.fill(bounds)
            context.draw(image, in: bounds)
            return true
        }
        return rendered ? exposure(sample: bytes) : nil
    }

    nonisolated static func exposure(sample: [UInt8]) -> Self? {
        guard sample.count == 32 * 32, let low = sample.min(), let high = sample.max(),
              Int(high) - Int(low) <= 8 else { return nil }
        if high <= 15 { return .nearlyBlack }
        if low >= 246 { return .nearlyWhite }
        return nil
    }
}

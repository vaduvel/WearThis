import CoreGraphics
import Foundation
import ImageIO

/// Advisories describe obvious properties of a small preview, never mask or photo quality.
enum CaptureQualitySignal: Equatable, Sendable {
    case unreadable, verySmall, nearlyBlack, nearlyWhite, lowDetail

    var advice: String {
        switch self {
        case .unreadable: "Nu am putut citi poza originală. Poți încerca o altă poză."
        case .verySmall: "Poza are puțini pixeli. Dacă ai originalul la rezoluție mai mare, încearcă-l."
        case .nearlyBlack: "Previzualizarea e aproape complet întunecată. Dacă nu vezi detaliile, încearcă o lumină mai uniformă."
        case .nearlyWhite: "Previzualizarea e aproape complet albă. Dacă nu vezi conturul, încearcă un fundal contrastant, fără lumină directă."
        case .lowDetail: "Detaliile par foarte moi în această poză. Verifică focalizarea; poți păstra fotografia dacă este suficient de clară."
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
                kCGImageSourceThumbnailMaxPixelSize: 96,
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
        guard rendered else { return nil }
        if let signal = exposure(sample: bytes) { return signal }
        if min(width, height) >= 320 {
            let dimension = 96
            var detail = [UInt8](repeating: 128, count: dimension * dimension)
            let okay = detail.withUnsafeMutableBytes { region -> Bool in
                guard let context = CGContext(data: region.baseAddress, width: dimension, height: dimension,
                    bitsPerComponent: 8, bytesPerRow: dimension, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                let rect = CGRect(x: 0, y: 0, width: dimension, height: dimension)
                context.setFillColor(gray: 0.5, alpha: 1)
                context.fill(rect)
                context.draw(image, in: rect)
                return true
            }
            if okay && lowDetail(sample: detail, width: dimension, height: dimension) { return .lowDetail }
        }
        return nil
    }

    /// A conservative, nonblocking preview signal: a meaningful tonal range
    /// but almost no abrupt edge detail. Not a calibrated blur classifier.
    nonisolated static func lowDetail(sample: [UInt8], width: Int, height: Int) -> Bool {
        guard width >= 8, height >= 8, width <= 256, height <= 256,
              sample.count == width * height, let lo = sample.min(), let hi = sample.max(),
              Int(hi) - Int(lo) >= 48 else { return false }
        var edges = 0
        var sharp = 0
        var curvature = 0.0
        var count = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let center = Int(sample[i])
                let left = Int(sample[i - 1]), right = Int(sample[i + 1])
                let up = Int(sample[i - width]), down = Int(sample[i + width])
                let gradient = max(abs(right - left), abs(down - up))
                if gradient >= 4 { edges += 1 }
                if gradient >= 28 { sharp += 1 }
                curvature += Double(abs(left + right + up + down - 4 * center))
                count += 1
            }
        }
        guard count > 0 else { return false }
        return Double(edges) / Double(count) >= 0.10
            && Double(sharp) / Double(max(1, edges)) < 0.015
            && curvature / Double(count) < 1.8
    }

    nonisolated static func exposure(sample: [UInt8]) -> Self? {
        guard sample.count == 32 * 32, let low = sample.min(), let high = sample.max(),
              Int(high) - Int(low) <= 8 else { return nil }
        if high <= 15 { return .nearlyBlack }
        if low >= 246 { return .nearlyWhite }
        return nil
    }
}


/// Conservative near-copy detector. Similarity is an advisory, not a proof of
/// garment identity: different views of the same garment may not match.
struct PhotoSimilaritySignature: Codable, Equatable, Sendable {
    let version: Int
    let aspect: Double
    let horizontal: UInt64
    let vertical: UInt64
    let cells: [UInt8]

    nonisolated static func from(_ url: URL) -> Self? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return from(source)
    }

    nonisolated static func from(_ data: Data) -> Self? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return from(source)
    }

    nonisolated private static func from(_ source: CGImageSource) -> Self? {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceShouldCache: false
        ] as CFDictionary), image.width > 0, image.height > 0 else { return nil }
        let size = 16
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        let rendered = pixels.withUnsafeMutableBytes { region -> Bool in
            guard let context = CGContext(data: region.baseAddress, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            context.fill(bounds)
            context.interpolationQuality = .high
            context.draw(image, in: bounds)
            return true
        }
        guard rendered else { return nil }
        return fromRGBA(pixels, aspect: Double(image.width) / Double(image.height))
    }

    nonisolated static func fromRGBA(_ pixels: [UInt8], aspect: Double) -> Self? {
        guard pixels.count == 16 * 16 * 4, aspect.isFinite, aspect > 0 else { return nil }
        func pixel(_ x: Int, _ y: Int) -> Int {
            let p = (y * 16 + x) * 4
            return (77 * Int(pixels[p]) + 150 * Int(pixels[p+1]) + 29 * Int(pixels[p+2])) / 256
        }
        let luminance = (0..<16).flatMap { y in (0..<16).map { pixel($0, y) } }
        guard let lo = luminance.min(), let hi = luminance.max(), hi - lo >= 28 else { return nil }
        var h: UInt64 = 0, v: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                let bit = UInt64(y * 8 + x)
                if pixel(x * 2, y * 2) > pixel(x * 2 + 1, y * 2) { h |= UInt64(1) << bit }
                if pixel(x * 2, y * 2) > pixel(x * 2, y * 2 + 1) { v |= UInt64(1) << bit }
            }
        }
        var cells: [UInt8] = []
        for gy in 0..<4 {
            for gx in 0..<4 {
                for channel in 0..<3 {
                    var total = 0
                    for y in (gy * 4)..<(gy * 4 + 4) {
                        for x in (gx * 4)..<(gx * 4 + 4) { total += Int(pixels[(y * 16 + x) * 4 + channel]) }
                    }
                    cells.append(UInt8(total / 16))
                }
            }
        }
        return .init(version: 1, aspect: aspect, horizontal: h, vertical: v, cells: cells)
    }

    nonisolated func isNearCopy(of other: Self) -> Bool {
        guard version == 1, other.version == 1, cells.count == 48, other.cells.count == 48,
              aspect.isFinite, other.aspect.isFinite, aspect > 0, other.aspect > 0,
              abs(log(aspect / other.aspect)) <= 0.055 else { return false }
        let difference = (horizontal ^ other.horizontal).nonzeroBitCount + (vertical ^ other.vertical).nonzeroBitCount
        let color = zip(cells, other.cells).map { abs(Int($0.0) - Int($0.1)) }
        return difference <= 10 && color.reduce(0, +) <= 48 * 8 && (color.max() ?? 256) <= 32
    }
}

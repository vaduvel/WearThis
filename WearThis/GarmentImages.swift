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
    // An experimental, high-contrast cutout is a preview, not a verified mask.
    // Review opens on the untouched original until the owner selects it.
    var cutoutNeedsReview = false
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
        let selected = try? foreground(from: image)
        if let selected, selected.count == 1, usableMask(selected.image, source: image),
           let cutout = try? transparentCutout(from: selected.image) {
            let palette = paletteFromForeground(selected.image, count: selected.count)
            if !palette.isEmpty {
                return PreparedGarmentPhoto(original: original, cutout: cutout, palette: palette, sourceBytes: sourceBytes)
            }
            let estimate = FashionColor.flatBackdropPalette(from: image)
            return PreparedGarmentPhoto(original: original, cutout: cutout, palette: estimate,
                                        paletteEstimated: !estimate.isEmpty, sourceBytes: sourceBytes)
        }
        // Lab-only review of a two-instance mask. Footwear is frequently a
        // pair; two masks can also mean unrelated objects, so do not claim
        // that this is a valid garment or propose colors from the union.
        // The existing staging logic opens on the original, not this preview.
        if FashionCLIPInput.experimentalPairPreviewEnabled, let selected,
           selected.count == 2, usableMask(selected.image, source: image),
           let cutout = try? transparentCutout(from: selected.image) {
            return PreparedGarmentPhoto(original: original, cutout: cutout, palette: [],
                                        paletteEstimated: true, sourceBytes: sourceBytes,
                                        cutoutNeedsReview: true)
        }
        // Never automatically reinterpret a multi-instance scene as a single garment. For a
        // failed/suspicious mask, only a very simple, high-contrast backdrop can
        // produce an optional preview. Do not silently select the preview.
        if (selected?.count ?? 0) <= 1, let fallback = flatBackgroundCutout(from: image),
           let cutout = try? transparentCutout(from: CIImage(cgImage: fallback)) {
            let estimate = FashionColor.extract(from: fallback)
            return PreparedGarmentPhoto(original: original, cutout: cutout, palette: estimate,
                                        paletteEstimated: true, sourceBytes: sourceBytes, cutoutNeedsReview: true)
        }
        let estimate = FashionColor.flatBackdropPalette(from: image)
        return PreparedGarmentPhoto(original: original, cutout: nil, palette: estimate,
                                    paletteEstimated: !estimate.isEmpty, sourceBytes: sourceBytes)
    }

    static func profile(at url: URL, photoID: UUID, useForeground: Bool = true) throws -> FashionImageProfile {
        let data = try Data(contentsOf: url)
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        guard let image = downsample(source, maxDimension: 1024) else { throw ImageError.unreadable }
        let selected = useForeground ? (try? foreground(from: image)) : nil
        let palette: [FashionSwatch]
        if let selected, selected.count == 1, usableMask(selected.image, source: image) {
            palette = paletteFromForeground(selected.image, count: selected.count)
        } else {
            palette = []
        }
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

    /// Reject empty or nearly opaque full-frame masks. An opaque, tightly
    /// cropped rectangle may be a genuine scarf or folded garment, so the
    /// full-frame condition matters. This is a sanity check, not an IoU score.
    static func usableMask(_ foreground: CIImage, source: CGImage) -> Bool {
        let extent = foreground.extent
        guard !extent.isEmpty, !extent.isInfinite, extent.width > 0, extent.height > 0,
              let rendered = maskSample(foreground),
              let bitmap = rgbaBitmap(rendered, maximumSide: 64),
              let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        defer { withExtendedLifetime(bitmap) {} }
        let count = bitmap.width * bitmap.height
        var visible = 0
        var opaque = 0
        for index in 0..<count {
            let alpha = bytes[index * 4 + 3]
            if alpha > 16 { visible += 1 }
            if alpha >= 240 { opaque += 1 }
        }
        guard visible * 100 >= count * 5 else { return false }
        let nearFullFrame = extent.width >= CGFloat(source.width) * 0.90
            && extent.height >= CGFloat(source.height) * 0.90
        return !nearFullFrame || opaque * 100 < count * 97
    }

    private static func maskSample(_ image: CIImage) -> CGImage? {
        let scale = min(1, 64 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext().createCGImage(small, from: small.extent)
    }

    private static func rgbaBitmap(_ image: CGImage, maximumSide: Int) -> CGContext? {
        let scale = min(1, Double(maximumSide) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    /// Conservative optional preview for a single item against a uniform,
    /// contrasting background. No synthesis or changes to the original bytes.
    /// Reject textured borders, low contrast, clipped objects, or disconnected
    /// foregrounds rather than guessing. The thresholds are experimental.
    static func flatBackgroundCutout(from image: CGImage) -> CGImage? {
        guard let bitmap = rgbaBitmap(image, maximumSide: 960),
              bitmap.width >= 32, bitmap.height >= 32,
              let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = bitmap.width, h = bitmap.height, count = w * h
        let edges = [Array(0..<w), Array((h - 1) * w..<count),
                     (0..<h).map { $0 * w }, (0..<h).map { $0 * w + w - 1 }]
        let border = edges.flatMap { $0 }
        guard border.allSatisfy({ bytes[$0 * 4 + 3] >= 250 }) else { return nil }
        let reference = (0..<3).map { channel -> Int in
            let values = border.map { Int(bytes[$0 * 4 + channel]) }.sorted()
            return values[values.count / 2]
        }
        func distance(_ index: Int) -> Int {
            let p = index * 4
            return max(abs(Int(bytes[p]) - reference[0]),
                       abs(Int(bytes[p + 1]) - reference[1]),
                       abs(Int(bytes[p + 2]) - reference[2]))
        }
        guard edges.allSatisfy({ edge in edge.filter { distance($0) <= 12 }.count * 100 >= edge.count * 98 }) else {
            return nil
        }
        var state = Array(repeating: UInt8(0), count: count)
        var strong = 0, ambiguous = 0
        for index in 0..<count {
            guard bytes[index * 4 + 3] >= 250 else { return nil }
            let d = distance(index)
            if d >= 30 { strong += 1 }
            else if d > 12 { ambiguous += 1 }
            if d > 20 { state[index] = 1 }
        }
        guard strong * 100 >= count * 10, strong * 100 <= count * 75,
              ambiguous * 100 <= count * 5 else { return nil }
        // A clipped garment cannot be reliably separated by this fallback.
        guard border.allSatisfy({ state[$0] == 0 }) else { return nil }
        var largest: [Int] = []
        var foregroundCount = 0
        for start in 0..<count where state[start] == 1 {
            var queue = [start]
            state[start] = 2
            var head = 0
            while head < queue.count {
                let index = queue[head]
                head += 1
                let x = index % w, y = index / w
                for next in [x > 0 ? index - 1 : -1, x + 1 < w ? index + 1 : -1,
                             y > 0 ? index - w : -1, y + 1 < h ? index + w : -1]
                where next >= 0 && state[next] == 1 {
                    state[next] = 2
                    queue.append(next)
                }
            }
            foregroundCount += queue.count
            if queue.count > largest.count { largest = queue }
        }
        guard largest.count * 100 >= foregroundCount * 96,
              largest.count * 100 <= count * 75,
              largest.contains(where: {
                  (w / 3..<2 * w / 3).contains($0 % w) && (h / 3..<2 * h / 3).contains($0 / w)
              }) else { return nil }
        // Keep only the dominant connected component. This is deliberately a
        // user-reviewed preview; pale details may be lost on similar backdrops.
        var left = w, right = 0, bottom = h, top = 0
        for index in largest {
            state[index] = 3
            left = min(left, index % w); right = max(right, index % w)
            bottom = min(bottom, index / w); top = max(top, index / w)
        }
        for index in 0..<count where state[index] != 3 {
            let p = index * 4
            bytes[p] = 0; bytes[p + 1] = 0; bytes[p + 2] = 0; bytes[p + 3] = 0
        }
        // CGImage cropping uses bitmap row coordinates; retain a small safety margin.
        guard let masked = bitmap.makeImage() else { return nil }
        let margin = 2
        let x = max(0, left - margin), y = max(0, bottom - margin)
        let endX = min(w, right + margin + 1), endY = min(h, top + margin + 1)
        return masked.cropping(to: CGRect(x: x, y: y, width: endX - x, height: endY - y))
    }

    #if PFIE_EVALUATION
    // Reproduce the earlier single-instance policy for paired local review.
    // Not available in the app target; uses the same Vision implementation
    // and normalized source size as the experimental path on this host.
    static func legacyVisionPreview(at url: URL) throws -> Data? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let image = downsample(CGImageSourceCreateWithData(bytes as CFData, options), maxDimension: 1280) else {
            throw ImageError.unreadable
        }
        guard let selected = try? foreground(from: image), selected.count == 1 else { return nil }
        return try? transparentCutout(from: selected.image)
    }
    #endif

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

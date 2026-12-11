import CoreGraphics
import Foundation

struct FashionLab: Codable, Equatable, Sendable {
    let lightness: Double
    let a: Double
    let b: Double

    var chroma: Double { hypot(a, b) }

    var hue: Double? {
        guard chroma >= 0.045 else { return nil }
        let degrees = atan2(b, a) * 180 / .pi
        return degrees >= 0 ? degrees : degrees + 360
    }

    init(lightness: Double, a: Double, b: Double) {
        self.lightness = lightness
        self.a = a
        self.b = b
    }

    init(rgb: UInt32) {
        func linear(_ channel: UInt32) -> Double {
            let value = Double(channel & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgb >> 16)
        let g = linear(rgb >> 8)
        let b = linear(rgb)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        self.init(
            lightness: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    func squaredDistance(to other: Self) -> Double {
        let dl = lightness - other.lightness
        let da = a - other.a
        let db = b - other.b
        return dl * dl + da * da + db * db
    }
}

struct FashionSwatch: Codable, Equatable, Sendable {
    let rgb: UInt32
    let lab: FashionLab
    let fraction: Double
    let color: GarmentColor

    init(rgb: UInt32, fraction: Double, color: GarmentColor? = nil) {
        self.rgb = rgb
        lab = FashionLab(rgb: rgb)
        self.fraction = fraction
        self.color = color ?? FashionColor.label(lab)
    }
}

enum FashionColor {
    /// Group shades by the existing user-facing color vocabulary. A dark and
    /// light swatch of the same color must not compete as separate colors when
    /// proposing attributes. Keep the original measured swatches for other uses.
    static func labelCoverage(_ palette: [FashionSwatch]) -> [(color: GarmentColor, fraction: Double)] {
        var totals: [GarmentColor: Double] = [:]
        for swatch in palette where swatch.fraction.isFinite && swatch.fraction > 0 {
            totals[swatch.color, default: 0] += swatch.fraction
        }
        let total = totals.values.reduce(0, +)
        guard total.isFinite, total > 0 else { return [] }
        return GarmentColor.allCases.compactMap { color -> (color: GarmentColor, fraction: Double)? in
            guard let fraction = totals[color] else { return nil }
            return (color, fraction / total)
        }.sorted { first, second in
            first.fraction == second.fraction ? first.color.rawValue < second.color.rawValue : first.fraction > second.fraction
        }
    }

    static func photoColors(from palette: [FashionSwatch], estimated: Bool,
                            policy: FashionCLIPInput.LabColorPolicy = FashionCLIPInput.labColorPolicy)
        -> (primary: GarmentColor, secondary: Set<GarmentColor>)? {
        let coverage = labelCoverage(palette)
        guard let lead = coverage.first, lead.color != .other else { return nil }
        guard !estimated else { return (lead.color, []) }

        let primary = policy == .separated && lead.color == .gray && lead.fraction >= 0.55
            ? dominantNeutral(from: palette) : lead.color
        // Measured accents retain their original labels and coverage. If an
        // accent matches the new primary, remove the duplicate.
        let accents = coverage.dropFirst().filter {
            $0.fraction >= 0.12 && $0.color != .other && $0.color != primary
        }
        return (primary, Set(accents.prefix(3).map(\.color)))
    }

    /// Relabel only a gray-majority foreground and only with positive,
    /// area-weighted evidence. The neutral range can contain highlights and
    /// shadows from the same material. A single minority swatch cannot
    /// choose the primary, and weak warm casts remain gray.
    private static func dominantNeutral(from palette: [FashionSwatch]) -> GarmentColor {
        var total = 0.0
        var nearBlack = 0.0
        var nearWhite = 0.0
        var coolBlue = 0.0
        var warmBeige = 0.0
        var aboveMidtone = 0.0
        for swatch in palette where swatch.fraction.isFinite && swatch.fraction > 0 {
            let lab = swatch.lab
            let mass = swatch.fraction
            total += mass
            if lab.lightness < 0.28 && lab.chroma < 0.030 { nearBlack += mass }
            if lab.lightness >= 0.75 && lab.chroma < 0.022 { nearWhite += mass }
            if lab.b <= -0.013 && abs(lab.a) <= -1.5 * lab.b { coolBlue += mass }
            if lab.chroma >= 0.022 && lab.b >= 0.019 && lab.a >= 0 && lab.a <= lab.b {
                warmBeige += mass
            }
            if lab.lightness >= 0.50 { aboveMidtone += mass }
        }
        if nearBlack >= total * 0.67 { return .black }
        if nearWhite >= total * 0.65 { return .white }
        if coolBlue >= total * 0.55 { return .blue }
        if warmBeige >= total * 0.60 && aboveMidtone >= total * 0.50 { return .beige }
        return .gray
    }

    static func label(_ color: FashionLab) -> GarmentColor {
        // Only positive yellow evidence takes the new path. Muted warm
        // swatches, shadows and neighboring orange/green still follow the
        // existing palette policy. Keep the legacy labelers replayable.
        if color.lightness >= 0.70, color.chroma >= 0.10,
           let hue = color.hue, (82..<112).contains(hue) {
            return .yellow
        }
        if FashionCLIPInput.experimentalColorEnabled {
            return candidateLabel(color)
        }
        return baselineLabel(color)
    }

    static func baselineLabel(_ color: FashionLab) -> GarmentColor {
        guard let hue = color.hue else {
            if color.lightness < 0.22 { return .black }
            if color.lightness > 0.88 { return .white }
            return .gray
        }
        switch hue {
        case 0..<38, 342...360:
            return color.lightness > 0.68 ? .pink : .red
        case 38..<95:
            return color.lightness > 0.69 ? .beige : .brown
        case 95..<185:
            return .green
        case 185..<294:
            return color.lightness < 0.47 ? .navy : .blue
        default:
            return color.lightness > 0.63 ? .pink : .other
        }
    }

    /// Exploratory photo-label policy. Lower chroma bands preserve muted denim
    /// and beige that the baseline maps to gray. The lightness boundaries
    /// account for ordinary garment shadows. Not an illuminant correction:
    /// warm lighting and low-contrast backgrounds can still cause errors.
    /// Keep this isolated until a separate holdout evaluation supports it.
    static func candidateLabel(_ color: FashionLab) -> GarmentColor {
        let l = color.lightness
        let c = color.chroma
        guard l.isFinite, c.isFinite else { return .other }
        if l < 0.28 && c < 0.035 { return .black }
        if l >= 0.79 && c < 0.022 { return .white }
        if c < 0.018 { return .gray }
        if c >= 0.045 { return baselineLabel(color) }
        let degrees = atan2(color.b, color.a) * 180 / .pi
        let hue = degrees >= 0 ? degrees : degrees + 360
        // Do not infer highly specific shades from barely chromatic samples.
        if (35..<100).contains(hue) {
            if l >= 0.76 && c < 0.022 { return .white }
            return l >= 0.58 ? .beige : .brown
        }
        if (200..<290).contains(hue) {
            return l < 0.33 ? .navy : .blue
        }
        if c >= 0.030 && (105..<185).contains(hue) { return .green }
        return .gray
    }

    static func labeled(_ color: GarmentColor) -> [FashionSwatch] {
        let rgb: UInt32
        switch color {
        case .black: rgb = 0x202020
        case .white: rgb = 0xF5F5F5
        case .gray: rgb = 0x818181
        case .beige: rgb = 0xCFB898
        case .navy: rgb = 0x243650
        case .brown: rgb = 0x705038
        case .blue: rgb = 0x486EAB
        case .green: rgb = 0x4B8058
        case .red: rgb = 0xB93639
        case .pink: rgb = 0xCE779B
        case .yellow: rgb = 0xE0B82D
        case .other: return []
        }
        return [FashionSwatch(rgb: rgb, fraction: 1, color: color)]
    }

    /// Saved secondary labels describe accents, not measured surface coverage.
    /// Keep a known primary dominant and ignore duplicates and the unknown color.
    static func labeled(_ primary: GarmentColor, secondaryColors: Set<GarmentColor>) -> [FashionSwatch] {
        guard let dominant = labeled(primary).first else { return [] }
        let accents = GarmentColor.allCases.compactMap { color -> FashionSwatch? in
            guard color != primary, secondaryColors.contains(color) else { return nil }
            return labeled(color).first
        }
        guard !accents.isEmpty else { return [dominant] }
        let portion = min(0.14, 0.28 / Double(accents.count))
        let main = FashionSwatch(rgb: dominant.rgb, fraction: 1 - portion * Double(accents.count), color: primary)
        return [main] + accents.map { FashionSwatch(rgb: $0.rgb, fraction: portion, color: $0.color) }
    }

    /// Return actual normalized surface measurements only when the current photo
    /// and every represented color agree with the accepted measured labels.
    /// No label-only percentages, unknown colors, or stale photo evidence.
    static func acceptedMeasuredPalette(for garment: Garment, profile: FashionImageProfile?) -> [FashionSwatch] {
        guard let photo = garment.photoID, let profile, profile.photoID == photo,
              profile.schemaVersion == FashionImageProfile.version, profile.status == .ready,
              let primary = garment.attributeProvenance?[.color],
              primary.source == .userConfirmed, primary.original?.source == .colorAnalysis,
              primary.original?.photoRevision == photo, primary.original?.value == garment.color.rawValue,
              garment.color != .other, !profile.palette.isEmpty,
              profile.palette.allSatisfy({ $0.color != .other && $0.fraction.isFinite && $0.fraction > 0 })
        else { return [] }
        let secondary = garment.fashionAttributes?.secondaryColors ?? []
        let expected = secondary.union([garment.color])
        let coverage = labelCoverage(profile.palette)
        guard coverage.first?.color == garment.color, Set(coverage.map(\.color)) == expected else { return [] }
        if !secondary.isEmpty {
            guard let accepted = garment.attributeProvenance?[.secondaryColors],
                  accepted.source == .userConfirmed, accepted.original?.source == .colorAnalysis,
                  accepted.original?.photoRevision == photo,
                  accepted.original?.value == garment.attributeValue(.secondaryColors) else { return [] }
        }
        let total = profile.palette.reduce(0) { $0 + $1.fraction }
        guard total.isFinite, total > 0 else { return [] }
        return profile.palette.map { .init(rgb: $0.rgb, fraction: $0.fraction / total, color: $0.color) }
    }

    /// Measured fractions are distinct from label-only conventional weights.
    /// Manual or conflicting labels retain canonical swatches. Partial measured
    /// evidence may refine only a currently accepted shade, never its fraction.
    static func resolvedPalette(for garment: Garment, profile: FashionImageProfile?) -> [FashionSwatch] {
        let measured = acceptedMeasuredPalette(for: garment, profile: profile)
        if !measured.isEmpty {
            // The old harmony model treats index zero as the dominant family.
            // Retain every original swatch in GarmentIntelligence, but combine
            // shade fragments by color family here so its fractions sum correctly.
            return labelCoverage(measured).compactMap { group in
                guard let representative = measured.filter({ $0.color == group.color }).sorted(by: {
                    $0.fraction == $1.fraction ? $0.rgb < $1.rgb : $0.fraction > $1.fraction
                }).first else { return nil }
                return FashionSwatch(rgb: representative.rgb, fraction: group.fraction, color: group.color)
            }
        }
        let canonical = labeled(garment.color, secondaryColors: garment.fashionAttributes?.secondaryColors ?? [])
        guard !canonical.isEmpty, let profile, profile.photoID == garment.photoID,
              profile.schemaVersion == FashionImageProfile.version, profile.status == .ready,
              labelCoverage(profile.palette).first?.color == garment.color,
              let primary = garment.attributeProvenance?[.color],
              primary.source == .userConfirmed, primary.original?.source == .colorAnalysis,
              primary.original?.photoRevision == garment.photoID,
              primary.original?.value == garment.color.rawValue else { return canonical }

        let secondary = garment.attributeProvenance?[.secondaryColors]
        let allowMeasuredAccents = secondary?.source == .userConfirmed
            && secondary?.original?.source == .colorAnalysis
            && secondary?.original?.photoRevision == garment.photoID
            && secondary?.original?.value == garment.attributeValue(.secondaryColors)
        return canonical.enumerated().map { index, fallback in
            guard index == 0 || allowMeasuredAccents else { return fallback }
            let samples = profile.palette.filter {
                $0.color == fallback.color && $0.fraction.isFinite && $0.fraction > 0
            }
            guard let representative = samples.sorted(by: {
                $0.fraction == $1.fraction ? $0.rgb < $1.rgb : $0.fraction > $1.fraction
            }).first else { return fallback }
            return FashionSwatch(rgb: representative.rgb, fraction: fallback.fraction, color: fallback.color)
        }
    }

    static func hueDistance(_ first: Double, _ second: Double) -> Double {
        let distance = abs(first - second)
        return min(distance, 360 - distance)
    }

    static func harmony(_ first: FashionLab, _ second: FashionLab) -> Double {
        guard let firstHue = first.hue, let secondHue = second.hue else {
            return first.hue == nil && second.hue == nil && abs(first.lightness - second.lightness) < 0.10 ? 0.82 : 0.90
        }
        let distance = hueDistance(firstHue, secondHue)
        let analogous = max(0, 1 - distance / 45)
        let complementary = max(0, 1 - abs(distance - 180) / 40)
        let triadic = max(0, 1 - abs(distance - 120) / 35)
        var result = max(0.52, 0.92 * analogous, 0.82 * complementary, 0.76 * triadic)
        if first.chroma <= 0.10 && second.chroma <= 0.10 { result += 0.08 }
        if first.chroma > 0.18 && second.chroma > 0.18 && distance > 45 && complementary <= 0.70 {
            result -= 0.10
        }
        return min(1, max(0, result))
    }

    static func harmony(_ first: [FashionSwatch], _ second: [FashionSwatch]) -> Double? {
        guard !first.isEmpty, !second.isEmpty else { return nil }
        return first.reduce(0) { total, swatch in
            total + second.reduce(0) { subtotal, other in
                subtotal + harmony(swatch.lab, other.lab) * swatch.fraction * other.fraction
            }
        }
    }

    static func outfitHarmony(_ first: [FashionSwatch], _ second: [FashionSwatch], accent: Bool) -> Double? {
        guard let a = first.first, let b = second.first else { return nil }
        func pair(_ first: FashionSwatch, _ second: FashionSwatch) -> Double {
            let base = harmony(first.lab, second.lab)
            let neutral = first.color.isNeutral || second.color.isNeutral
            let quiet = min(first.lab.chroma, second.lab.chroma) <= 0.10
            let contrast = abs(first.lab.lightness - second.lab.lightness)
            if first.color == second.color, first.color != .other {
                return max(base, contrast < 0.08 ? 0.89 : 0.95)
            }
            if neutral && quiet { return max(base, contrast >= 0.20 ? 0.93 : 0.87) }
            return base
        }

        var blend = 0.0
        var mass = 0.0
        var echo = false
        for (index, swatch) in first.enumerated() {
            for (otherIndex, other) in second.enumerated() {
                let share = swatch.fraction * other.fraction
                blend += share * pair(swatch, other)
                mass += share
                if (index > 0 || otherIndex > 0), swatch.fraction >= 0.12, other.fraction >= 0.12,
                   swatch.color == other.color, swatch.color != .other { echo = true }
            }
        }
        guard mass > 0 else { return nil }
        let dominance = accent ? 0.45 : 0.65
        let accentBonus = echo ? 0.055 : 0
        return FashionRules.clamp(dominance * pair(a, b) + (1 - dominance) * blend / mass + accentBonus)
    }

    /// Organize known colors by their outfit role. No estimate of the
    /// proportion visible on the body is derived from product photographs.
    static func ensembleHarmony(_ pieces: [FashionPiece], pairHarmony: Double) -> Double {
        let clothing = pieces.filter { $0.role != .accessory && $0.role != .footwear }
        let dominant = clothing.compactMap { $0.paletteVerified ? $0.palette.first : nil }
        guard dominant.count >= 2 else { return pairHarmony }
        let saturated = dominant.filter { !$0.color.isNeutral && $0.lab.chroma > 0.12 }
        let hueGroups = Set(saturated.map(\.color))
        let uniqueHueSupport = hueGroups.count == 1 && dominant.count > saturated.count
        let echo = dominant.contains { clothing in
            pieces.contains { accessory in
                accessory.role == .accessory && accessory.paletteVerified
                    && accessory.palette.first?.color == clothing.color && !clothing.color.isNeutral
            }
        }
        // A deliberate triad is distinct from three unrelated strong colors.
        let saturatedHues = saturated.compactMap(\.lab.hue)
        let triad = saturatedHues.count == 3 && saturatedHues.enumerated().allSatisfy { index, hue in
            saturatedHues.dropFirst(index + 1).allSatisfy { abs(hueDistance(hue, $0) - 120) <= 23 }
        }
        let competition = hueGroups.count >= 3 && saturated.count == dominant.count && !triad
        let support = uniqueHueSupport ? 0.04 : 0
        return FashionRules.clamp(pairHarmony + support + (echo ? 0.03 : 0) - (competition ? 0.09 : 0))
    }

    static func extract(from image: CGImage) -> [FashionSwatch] {
        guard let bitmap = bitmap(from: image, maxDimension: 256) else { return [] }
        let count = bitmap.width * bitmap.height
        let samples = min(4096, count)
        let bytes = bitmap.context.data?.assumingMemoryBound(to: UInt8.self)
        guard let bytes else { return [] }
        let colors = withExtendedLifetime(bitmap.context) {
            (0..<samples).compactMap { pixel(bytes, offset: $0 * count / samples * 4) }
        }
        return quantize(colors)
    }

    static func flatBackdropPalette(from image: CGImage) -> [FashionSwatch] {
        guard let bitmap = bitmap(from: image, maxDimension: 64), bitmap.width >= 24, bitmap.height >= 24,
              let bytes = bitmap.context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        let width = bitmap.width
        let height = bitmap.height
        let count = width * height
        let colors = withExtendedLifetime(bitmap.context) { (0..<count).map { pixel(bytes, offset: $0 * 4) } }
        let edges = [
            Array(0..<width), Array((height - 1) * width..<count),
            (0..<height).map { $0 * width }, (0..<height).map { $0 * width + width - 1 },
        ]
        let border = edges.flatMap { $0 }.compactMap { colors[$0] }
        guard border.count >= (width + height) * 3 / 2 else { return [] }
        let samples = border.map(FashionLab.init(rgb:))
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let background = FashionLab(lightness: median(samples.map(\.lightness)), a: median(samples.map(\.a)), b: median(samples.map(\.b)))
        let distant = colors.map { $0.map { FashionLab(rgb: $0).squaredDistance(to: background) > 0.075 * 0.075 } ?? false }
        guard edges.allSatisfy({ edge in edge.filter { !distant[$0] }.count * 100 >= 90 * edge.count }) else { return [] }

        var seen = Array(repeating: false, count: count)
        var largest: [Int] = []
        var foregroundCount = 0
        for start in distant.indices where distant[start] && !seen[start] {
            var group = [start]
            seen[start] = true
            var next = 0
            while next < group.count {
                let index = group[next]
                next += 1
                let x = index % width
                let y = index / width
                for neighbor in [x > 0 ? index - 1 : -1, x + 1 < width ? index + 1 : -1,
                                 y > 0 ? index - width : -1, y + 1 < height ? index + width : -1]
                where neighbor >= 0 && distant[neighbor] && !seen[neighbor] {
                    seen[neighbor] = true
                    group.append(neighbor)
                }
            }
            foregroundCount += group.count
            if group.count > largest.count { largest = group }
        }
        guard largest.count >= max(128, count / 10), largest.count <= count * 3 / 4,
              largest.count * 100 >= foregroundCount * 75, largest.contains(where: {
                  (width / 3..<2 * width / 3).contains($0 % width)
                      && (height / 3..<2 * height / 3).contains($0 / width)
              }) else { return [] }
        return quantize(largest.compactMap { colors[$0] })
    }

    private static func bitmap(from image: CGImage, maxDimension: Int) -> (width: Int, height: Int, context: CGContext)? {
        let scale = min(1, Double(maxDimension) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: colorSpace, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (width, height, context)
    }

    private static func pixel(_ bytes: UnsafePointer<UInt8>, offset: Int) -> UInt32? {
        let alpha = UInt32(bytes[offset + 3])
        guard alpha >= 230 else { return nil }
        let red = min(255, UInt32(bytes[offset]) * 255 / alpha)
        let green = min(255, UInt32(bytes[offset + 1]) * 255 / alpha)
        let blue = min(255, UInt32(bytes[offset + 2]) * 255 / alpha)
        return red << 16 | green << 8 | blue
    }

    static func quantize(_ pixels: [UInt32]) -> [FashionSwatch] {
        guard pixels.count >= 128 else { return [] }
        let counts = pixels.reduce(into: [UInt32: Int]()) { $0[$1, default: 0] += 1 }
        let samples = counts.keys.sorted().map { Sample(rgb: $0, lab: FashionLab(rgb: $0), count: counts[$0] ?? 0) }
        let distinct = min(5, samples.count)
        guard let seed = samples.max(by: { $0.count < $1.count }) else { return [] }
        var centers = [seed.lab]
        while centers.count < distinct {
            var distance: Double = -1
            var next = seed.lab
            for sample in samples {
                let nearest = centers.map { $0.squaredDistance(to: sample.lab) }.min() ?? 0
                if nearest > distance {
                    distance = nearest
                    next = sample.lab
                }
            }
            centers.append(next)
        }
        var totals = Array(repeating: Cluster(), count: distinct)
        for _ in 0..<15 {
            totals = Array(repeating: Cluster(), count: distinct)
            for sample in samples {
                let index = centers.indices.min {
                    centers[$0].squaredDistance(to: sample.lab) < centers[$1].squaredDistance(to: sample.lab)
                } ?? 0
                totals[index].add(sample)
            }
            let updated = centers.indices.map { totals[$0].center ?? centers[$0] }
            if zip(updated, centers).allSatisfy({ $0.squaredDistance(to: $1) < 0.0000001 }) { break }
            centers = updated
        }
        let significant = totals.filter { Double($0.count) / Double(pixels.count) >= 0.04 }
        let total = significant.reduce(0) { $0 + $1.count }
        return significant.compactMap { cluster -> FashionSwatch? in
            guard let center = cluster.center, let nearest = samples.min(by: {
                $0.lab.squaredDistance(to: center) < $1.lab.squaredDistance(to: center)
            }) else { return nil }
            return FashionSwatch(rgb: nearest.rgb, fraction: Double(cluster.count) / Double(total))
        }.sorted { $0.fraction == $1.fraction ? $0.rgb < $1.rgb : $0.fraction > $1.fraction }
    }

    private struct Sample {
        let rgb: UInt32
        let lab: FashionLab
        let count: Int
    }

    private struct Cluster {
        var count = 0
        var lightness = 0.0
        var a = 0.0
        var b = 0.0

        mutating func add(_ sample: Sample) {
            count += sample.count
            let weight = Double(sample.count)
            lightness += sample.lab.lightness * weight
            a += sample.lab.a * weight
            b += sample.lab.b * weight
        }

        var center: FashionLab? {
            guard count > 0 else { return nil }
            let weight = Double(count)
            return FashionLab(lightness: lightness / weight, a: a / weight, b: b / weight)
        }
    }
}

struct FashionImageProfile: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable { case ready, partial, failed }

    static let version = 2
    let photoID: UUID
    let fingerprint: String
    let palette: [FashionSwatch]
    let status: Status
    var schemaVersion = Self.version
    var semanticHints: FashionSemanticHints?
    var analysisCategory: GarmentCategory?
    var semanticRevision: String?

    func currentHints(for garment: Garment, enabled: Bool = FashionFeatures.fashionCLIPEnabled) -> FashionSemanticHints? {
        guard enabled, garment.photoID == photoID, garment.category == analysisCategory,
              semanticRevision == FashionCLIPInput.semanticRevision, semanticHints?.modelVersion == FashionCLIPInput.modelVersion else { return nil }
        return semanticHints
    }

    static func needsAnalysis(_ profile: Self?, photoID: UUID, category: GarmentCategory, semanticEnabled: Bool) -> Bool {
        guard let profile, profile.photoID == photoID, profile.schemaVersion == version else { return true }
        return semanticEnabled && (profile.semanticRevision != FashionCLIPInput.semanticRevision || profile.analysisCategory != category)
    }
}

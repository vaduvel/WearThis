import SwiftUI

enum WearThisAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let preferenceKey = "wearthis-unified-appearance"
    var id: Self { self }
    var title: String {
        switch self {
        case .system: "Ca în sistem"
        case .light: "Luminos"
        case .dark: "Întunecat"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
import ImageIO

enum WearStyle {
    // Editorial 2027: single adaptive palette shared by old and new views.
    static let editorialCanvas = adaptive(day: 0xFAF8F4, night: 0x282124)
    static let editorialSurface = adaptive(day: 0xFFFDF9, night: 0x30272A)
    static let editorialPhoto = adaptive(day: 0xF0EBE3, night: 0x392E31)
    static let editorialInk = adaptive(day: 0x272320, night: 0xF6EEE7)
    static let editorialAccent = adaptive(day: 0x803E52, night: 0xECB1C0)
    static let editorialSecondary = adaptive(day: 0x736962, night: 0xC0AEB0)
    static let editorialBorder = adaptive(day: 0xE4DDD4, night: 0x493C40)
    static let editorialStrongBorder = adaptive(day: 0x9D7F86, night: 0xA98F95)
    static let editorialPrimary = adaptive(day: 0x532B3B, night: 0xEDB3C2)
    static let editorialOnPrimary = adaptive(day: 0xFFFAF6, night: 0x36202B)
    static let muted = adaptive(day: 0xEFE2E3, night: 0x493139)
    static let raised = adaptive(day: 0xFFFFFF, night: 0x352A30)
    static let rose = adaptive(day: 0xD6A9B2, night: 0xB98091)
    static let roseSoft = adaptive(day: 0xEFE2E3, night: 0x493139)
    static let onRoseSoft = adaptive(day: 0x432C35, night: 0xF8E8EC)
    static let photoAlt = adaptive(day: 0xE9E1D8, night: 0x493B40)
    static let tertiary = adaptive(day: 0x78676B, night: 0xC3AEB6)
    static let success = adaptive(day: 0x426354, night: 0xB5D9C1)
    static let warning = adaptive(day: 0x80531D, night: 0xF2C98C)
    static let danger = adaptive(day: 0x9B3D4D, night: 0xF2A9B5)
    static let successSurface = adaptive(day: 0xE3ECE4, night: 0x2D4439)
    static let warningSurface = adaptive(day: 0xF7EAD5, night: 0x4A3625)
    static let dangerSurface = adaptive(day: 0xF6E1E3, night: 0x4D2B34)
    static let focus = adaptive(day: 0x905D70, night: 0xF0B9D0)

    static let canvas = editorialCanvas
    static let surface = editorialSurface
    static let photo = editorialPhoto
    static let ink = editorialInk
    static let secondary = editorialSecondary
    static let border = editorialBorder
    // Keep legacy selected controls paired with their contrasting foreground.
    static let accent = editorialPrimary
    static let onAccent = editorialOnPrimary
    static let gutter: CGFloat = 24
    static let display = Font.system(.largeTitle, design: .serif, weight: .regular)
    static let title = Font.system(.title2, design: .serif, weight: .regular)
    static let editorialTitle = title

    private static func adaptive(day: UInt32, night: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(
                red: Double((hex >> 16) & 255) / 255,
                green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255,
                alpha: 1
            )
        })
    }
}

struct WearButton: ButtonStyle {
    var primary = true
    var editorial = true

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: editorial ? 56 : 48)
            .foregroundStyle(primary
                             ? (editorial ? WearStyle.editorialOnPrimary : WearStyle.onAccent)
                             : (editorial ? WearStyle.editorialAccent : WearStyle.accent))
            .background(primary
                        ? (editorial ? WearStyle.editorialPrimary : WearStyle.accent)
                        : (editorial ? WearStyle.editorialSurface : WearStyle.surface),
                        in: RoundedRectangle(cornerRadius: editorial ? 14 : 16))
            .overlay {
                if !primary {
                    RoundedRectangle(cornerRadius: editorial ? 14 : 16)
                        .strokeBorder(editorial ? WearStyle.editorialStrongBorder : WearStyle.border)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.5)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct WearActionBar<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, WearStyle.gutter)
            .padding(.vertical, 8)
            .background {
                WearStyle.canvas.ignoresSafeArea(edges: .bottom)
            }
            .overlay(alignment: .top) {
                Rectangle().fill(WearStyle.border).frame(height: 1)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
    }
}

struct WearHeader: View {
    let title: String
    var detail: String?
    var eyebrow: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let eyebrow {
                WearEyebrow(text: eyebrow)
            }
            Text(title)
                .font(WearStyle.display)
                .tracking(-0.8)
                .foregroundStyle(WearStyle.ink)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(WearStyle.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WearConfirmation<Content: View>: View {
    let sticker: ImageResource
    @ViewBuilder let content: () -> Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        layout {
            Image(sticker)
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            content()
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WearStyle.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border)
                .allowsHitTesting(false)
        }
    }
}

// Photo Studio presentation may crop the rendered copy, never the stored assets.
// Downsample outside the UI actor, bound the decoded cache, and discard stale tasks.
// CGImage is immutable; only its read-only backing image crosses the actor boundary.
struct WearDecodedPhoto: @unchecked Sendable {
    let image: CGImage
    var usedFallback = false
}

actor WearPhotoDecoder {
    static let shared = WearPhotoDecoder()

    func decode(url: URL, maxPixels: Int, framing: GarmentPhotoFraming?,
                fallbackURL: URL? = nil, fallbackMaxPixels: Int? = nil,
                fallbackFraming: GarmentPhotoFraming? = nil) -> WearDecodedPhoto? {
        if let result = decodeImage(url: url, maxPixels: maxPixels, framing: framing) {
            return result
        }
        guard !Task.isCancelled, let fallbackURL, fallbackURL != url,
              var result = decodeImage(url: fallbackURL, maxPixels: fallbackMaxPixels ?? maxPixels,
                                       framing: fallbackFraming) else { return nil }
        result.usedFallback = true
        return result
    }

    private func decodeImage(url: URL, maxPixels: Int, framing: GarmentPhotoFraming?) -> WearDecodedPhoto? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL,
                [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary), !Task.isCancelled else { return nil }
        guard let framing, !framing.isIdentity,
              let cropped = image.cropping(to: framing.rect(width: image.width, height: image.height))
        else { return WearDecodedPhoto(image: image) }
        return WearDecodedPhoto(image: cropped)
    }
}

@MainActor
enum WearPhotoCache {
    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 100
        return cache
    }()

    static func image(for key: String) -> UIImage? { images.object(forKey: key as NSString) }
    static func insert(_ image: UIImage, key: String, cost: Int) {
        images.setObject(image, forKey: key as NSString, cost: cost)
    }
    static func clear() { images.removeAllObjects() }
}

struct WearStudioPhoto: View {
    let url: URL?
    let placeholder: String
    var fullSize = false
    var seamless = false
    // Only committed immutable photo IDs are cacheable; staged photos are not.
    var cacheable = false
    var framing: GarmentPhotoFraming?
    var fallbackURL: URL?
    var fallbackFraming: GarmentPhotoFraming?

    @State private var decoded: UIImage?
    @State private var displayedKey: String?
    @State private var finished = false

    private func photoKey(url: URL?, framing: GarmentPhotoFraming?) -> String {
        let crop = framing.map { "\($0.effectiveZoom)|\($0.horizontal)|\($0.vertical)" } ?? "full"
        return "\(url?.absoluteString ?? "none")|\(fullSize ? 1280 : 320)|\(crop)"
    }

    private var key: String {
        photoKey(url: url, framing: framing) + "|" + photoKey(url: fallbackURL, framing: fallbackFraming)
    }

    var body: some View {
        let current = key
        Color.clear.overlay {
            GeometryReader { proxy in
                let inset = min(12, min(proxy.size.width, proxy.size.height) * 0.055)
                ZStack {
                    if displayedKey == current, let decoded {
                        Image(uiImage: decoded)
                            .resizable()
                            .scaledToFit()
                            .padding(inset)
                    } else if url != nil && (displayedKey != current || !finished) {
                        ProgressView().tint(WearStyle.editorialAccent)
                    } else {
                        Image(systemName: placeholder)
                            .font(.title2.weight(.light))
                            .foregroundStyle(WearStyle.secondary)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .background(seamless ? Color.clear : WearStyle.photo)
        .clipped()
        .task(id: current) {
            decoded = nil
            displayedKey = current
            finished = false
            guard let url else { finished = true; return }
            if cacheable, let image = WearPhotoCache.image(for: current) {
                decoded = image
                finished = true
                return
            }
            let size = fullSize ? 1280 : Int(320 * (framing?.effectiveZoom ?? 1))
            let fallbackSize = fullSize ? 1280 : Int(320 * (fallbackFraming?.effectiveZoom ?? 1))
            let result = await WearPhotoDecoder.shared.decode(
                url: url, maxPixels: size, framing: framing, fallbackURL: fallbackURL,
                fallbackMaxPixels: fallbackSize, fallbackFraming: fallbackFraming
            )
            guard !Task.isCancelled, displayedKey == current else { return }
            if let result {
                let image = UIImage(cgImage: result.image)
                decoded = image
                // Never pin the fallback under the primary key; the derived file
                // could be repaired later without changing the photo revision.
                if cacheable && !result.usedFallback {
                    WearPhotoCache.insert(image, key: current, cost: result.image.bytesPerRow * result.image.height)
                }
            }
            finished = true
        }
    }
}

struct GarmentPhoto: View {
    let garment: Garment
    var fullSize = false
    var seamless = false

    @Environment(WardrobeStore.self) private var store

    var body: some View {
        let ordinaryURL = store.photoDisplayURL(for: garment, thumbnail: !fullSize)
        let framing = ordinaryURL?.pathExtension == "png" ? garment.cutoutPhotoFraming : garment.originalPhotoFraming
        let imageURL = framing?.isIdentity == false && !fullSize
            ? store.photoDisplayURL(for: garment, thumbnail: false) : ordinaryURL
        let fallbackURL = imageURL?.pathExtension == "png"
            ? store.photoURL(for: garment, thumbnail: !fullSize && garment.originalPhotoFraming?.isIdentity != false)
            : nil
        WearStudioPhoto(url: imageURL, placeholder: garment.category.symbol, fullSize: fullSize,
                        seamless: seamless, cacheable: true, framing: framing, fallbackURL: fallbackURL,
                        fallbackFraming: fallbackURL == nil ? nil : garment.originalPhotoFraming)
            .accessibilityHidden(true)
    }
}

// Shared editorial controls; all interactive labels retain native accessibility.
struct WearEyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(1.5)
            .foregroundStyle(WearStyle.editorialAccent)
    }
}

struct WearCircleAction: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(width: 44, height: 44)
                .background(WearStyle.surface, in: Circle())
                .overlay { Circle().strokeBorder(WearStyle.editorialStrongBorder) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct WearChipLabel: View {
    let title: String
    var symbol: String? = nil
    var selected = false
    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(title)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(selected ? WearStyle.onAccent : WearStyle.ink)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(selected ? WearStyle.accent : WearStyle.surface, in: Capsule())
        .overlay {
            if !selected { Capsule().strokeBorder(WearStyle.editorialStrongBorder) }
        }
    }
}

struct WearToolRow: View {
    let title: String
    let detail: String
    let symbol: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(WearStyle.onRoseSoft)
                .frame(width: 48, height: 48)
                .background(WearStyle.roseSoft, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(WearStyle.ink)
                Text(detail).font(.footnote).foregroundStyle(WearStyle.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.medium))
                .foregroundStyle(WearStyle.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}


#if DEBUG
private struct WearEditorialComponentsPreview: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                WearHeader(title: "WearThis.", detail: "O ținută care se simte ca tine.", eyebrow: "Editorial 2027")
                HStack(spacing: 8) {
                    WearChipLabel(title: "Smart casual", selected: true)
                    WearChipLabel(title: "Iarnă", symbol: "slider.horizontal.3")
                }
                RoundedRectangle(cornerRadius: 24)
                    .fill(WearStyle.photo)
                    .aspectRatio(1.16, contentMode: .fit)
                    .overlay {
                        Image(systemName: "hanger")
                            .font(.system(size: 52, weight: .light))
                            .foregroundStyle(WearStyle.secondary)
                    }
                Button("Creează o ținută") {}.buttonStyle(WearButton())
                Button("Alte combinații") {}.buttonStyle(WearButton(primary: false))
                WearToolRow(title: "Redescoperă piese", detail: "Mai multe idei din dulapul tău.", symbol: "hanger")
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .tint(WearStyle.editorialAccent)
    }
}

struct WearEditorialComponents_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            WearEditorialComponentsPreview()
                .preferredColorScheme(.light)
                .previewDisplayName("Editorial Light")
            WearEditorialComponentsPreview()
                .preferredColorScheme(.dark)
                .previewDisplayName("Editorial Dark")
            WearEditorialComponentsPreview()
                .environment(\.dynamicTypeSize, .accessibility5)
                .previewDisplayName("Editorial Accessibility")
        }
    }
}
#endif

// Editorial surface used for actionable, real-data cards throughout the app.
extension View {
    func wearEditorialCard(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

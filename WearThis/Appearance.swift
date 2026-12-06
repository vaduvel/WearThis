import SwiftUI

enum WearStyle {
    static let canvas = adaptive(day: 0xF9F5ED, night: 0x1B1719)
    static let surface = adaptive(day: 0xFFFCF6, night: 0x282226)
    static let photo = adaptive(day: 0xEFE8DE, night: 0x342A30)
    static let ink = adaptive(day: 0x2C2128, night: 0xF4EBEF)
    static let secondary = adaptive(day: 0x6E5B63, night: 0xCDB8C2)
    static let border = adaptive(day: 0xE7DDD7, night: 0x4A3C43)
    static let accent = adaptive(day: 0x6E324B, night: 0xF0B9D0)
    static let onAccent = adaptive(day: 0xFFF9F6, night: 0x341828)

    static let editorialCanvas = adaptive(day: 0xFAF7F3, night: 0x211B1E)
    static let editorialSurface = adaptive(day: 0xFFFCF9, night: 0x2B2327)
    static let editorialPhoto = adaptive(day: 0xF0E9E1, night: 0x3D3235)
    static let editorialInk = adaptive(day: 0x292322, night: 0xF9EFEA)
    static let editorialAccent = adaptive(day: 0x825064, night: 0xE3B0BF)
    static let editorialSecondary = adaptive(day: 0x6F5C61, night: 0xD0BFC3)
    static let editorialBorder = adaptive(day: 0xE3D8D4, night: 0x4B3A42)
    static let editorialStrongBorder = adaptive(day: 0x9D7F86, night: 0xA98F95)
    static let editorialPrimary = adaptive(day: 0x432C35, night: 0xE4B7C3)
    static let editorialOnPrimary = adaptive(day: 0xFFF9F5, night: 0x39222D)
    static let editorialTitle = Font.system(.title2, design: .serif, weight: .regular)
    static let gutter: CGFloat = 24
    static let display = Font.system(.largeTitle, design: .serif, weight: .semibold)
    static let title = Font.system(.title2, design: .serif, weight: .semibold)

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
    var editorial = false

    @Environment(\.isEnabled) private var isEnabled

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
                        in: RoundedRectangle(cornerRadius: editorial ? 28 : 16))
            .overlay {
                if !primary {
                    RoundedRectangle(cornerRadius: editorial ? 28 : 16)
                        .strokeBorder(editorial ? WearStyle.editorialStrongBorder : WearStyle.border)
                }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.5)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(WearStyle.display)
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

struct GarmentPhoto: View {
    let garment: Garment
    var fullSize = false

    @Environment(WardrobeStore.self) private var store

    var body: some View {
        Color.clear
            .overlay {
                if let url = store.photoURL(for: garment, thumbnail: !fullSize),
                   let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: garment.category.symbol)
                        .font(.title2)
                        .foregroundStyle(WearStyle.secondary)
                }
            }
            .background(WearStyle.photo)
            .clipped()
            .accessibilityHidden(true)
    }
}

import Foundation

enum GarmentCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case top, bottom, dress, shoes, layer
    case shirts, sweaters, trousers, skirts, outerwear, accessory

    static let importCategories: [Self] = [.shirts, .sweaters, .trousers, .skirts, .dress, .outerwear, .shoes, .accessory]

    var id: String { rawValue }

    var outfitCategory: Self {
        switch self {
        case .shirts, .sweaters: .top
        case .trousers, .skirts: .bottom
        case .outerwear: .layer
        default: self
        }
    }

    var title: String {
        switch self {
        case .top: "Top / cămașă"
        case .bottom: "Pantaloni / fustă"
        case .dress: "Rochii"
        case .shoes: "Încălțăminte"
        case .layer: "Sacou / jachetă"
        case .shirts: "Bluze și cămăși"
        case .sweaters: "Pulovere"
        case .trousers: "Pantaloni și blugi"
        case .skirts: "Fuste"
        case .outerwear: "Geci și paltoane"
        case .accessory: "Accesorii"
        }
    }

    var pieceTitle: String {
        switch self {
        case .shirts: "Bluză / cămașă"
        case .sweaters: "Pulover"
        case .trousers: "Pantaloni / blugi"
        case .skirts: "Fustă"
        case .dress: "Rochie / salopetă"
        case .outerwear: "Geacă / palton"
        case .accessory: "Accesoriu"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .top, .shirts: "tshirt"
        case .sweaters: "tshirt.fill"
        case .bottom, .trousers: "figure.stand"
        case .skirts, .dress: "hanger"
        case .shoes: "shoe"
        case .layer, .outerwear: "coat"
        case .accessory: "handbag"
        }
    }
}

enum GarmentColor: String, CaseIterable, Codable, Identifiable, Sendable {
    case black, white, gray, beige, navy, brown, blue, green, red, pink, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: "Negru"
        case .white: "Alb"
        case .gray: "Gri"
        case .beige: "Bej"
        case .navy: "Bleumarin"
        case .brown: "Maro"
        case .blue: "Albastru"
        case .green: "Verde"
        case .red: "Roșu"
        case .pink: "Roz"
        case .other: "Altă culoare"
        }
    }

    var isNeutral: Bool {
        switch self {
        case .black, .white, .gray, .beige, .navy, .brown: true
        default: false
        }
    }
}

enum GarmentStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case casual, versatile, formal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .casual: "Casual"
        case .versatile: "Versatil"
        case .formal: "Elegant"
        }
    }
}

struct Garment: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var category: GarmentCategory = .top
    var color: GarmentColor = .other
    var style: GarmentStyle = .versatile
    var photoID: UUID?
    var unavailable: Bool?
    var addedOn: CalendarDay?
    var sold: Bool?

    var isSold: Bool { sold == true }
    var isAvailable: Bool { unavailable != true && !isSold }

    var title: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? category.pieceTitle : trimmedName
    }
}

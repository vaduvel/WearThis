import Foundation

enum GarmentCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case top, bottom, dress, shoes, layer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .top: "Top / cămașă"
        case .bottom: "Pantaloni / fustă"
        case .dress: "Rochie / salopetă"
        case .shoes: "Încălțăminte"
        case .layer: "Sacou / jachetă"
        }
    }

    var symbol: String {
        switch self {
        case .top: "tshirt"
        case .bottom: "figure.stand"
        case .dress: "figure.dress.line.vertical.figure"
        case .shoes: "shoe"
        case .layer: "coat"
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

    var isAvailable: Bool { unavailable != true }

    var title: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? category.title : trimmedName
    }
}

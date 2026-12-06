import Foundation

enum GarmentCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case top, bottom, dress, shoes, layer
    case shirts, sweaters, trousers, skirts, outerwear, accessory
    case unknown

    static let importCategories: [Self] = [.shirts, .sweaters, .trousers, .skirts, .dress, .outerwear, .shoes, .accessory]

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .unknown
    }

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
        case .unknown: "Categorie de ales"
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
        case .unknown: "questionmark.circle"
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
    var seasons: Set<WearSeason>?
    var fashionAttributes: FashionAttributes?
    var attributeProvenance: [GarmentAttribute: GarmentAttributeRecord]?
    var photoDigest: String?

    var isSold: Bool { sold == true }
    var isAvailable: Bool { unavailable != true && !isSold }

    var title: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? category.pieceTitle : trimmedName
    }

    func matchesSearch(_ terms: [Substring]) -> Bool {
        guard !terms.isEmpty else { return true }
        let searchable = "\(title) \(category.title) \(color.title)"
        return terms.allSatisfy {
            searchable.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

extension Garment {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        category = try values.decode(GarmentCategory.self, forKey: .category)
        color = try values.decode(GarmentColor.self, forKey: .color)
        style = try values.decode(GarmentStyle.self, forKey: .style)
        photoID = try values.decodeIfPresent(UUID.self, forKey: .photoID)
        unavailable = try values.decodeIfPresent(Bool.self, forKey: .unavailable)
        addedOn = try values.decodeIfPresent(CalendarDay.self, forKey: .addedOn)
        sold = try values.decodeIfPresent(Bool.self, forKey: .sold)
        seasons = try values.decodeIfPresent(Set<WearSeason>.self, forKey: .seasons)
        fashionAttributes = try values.decodeIfPresent(FashionAttributes.self, forKey: .fashionAttributes)
        attributeProvenance = try? values.decodeIfPresent([GarmentAttribute: GarmentAttributeRecord].self, forKey: .attributeProvenance)
        photoDigest = try? values.decodeIfPresent(String.self, forKey: .photoDigest)
    }
}

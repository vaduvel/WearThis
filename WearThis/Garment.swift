import CoreGraphics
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
    case black, white, gray, beige, navy, brown, blue, green, red, pink, yellow, other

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
        case .yellow: "Galben"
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

/// Presentation-only crop. Coordinates are normalized and never affect the
/// canonical source, classification, or duplicate fingerprint.
struct GarmentPhotoFraming: Codable, Equatable, Sendable {
    var zoom: Double = 1
    var horizontal: Double = 0.5
    var vertical: Double = 0.5

    var effectiveZoom: Double { Self.clamp(zoom, 1...3, fallback: 1) }
    var isIdentity: Bool { effectiveZoom == 1 }

    func rect(width: Int, height: Int) -> CGRect {
        let w = max(1, Int((Double(width) / effectiveZoom).rounded(.down)))
        let h = max(1, Int((Double(height) / effectiveZoom).rounded(.down)))
        let x = Double(max(0, width - w)) * Self.clamp(horizontal, 0...1, fallback: 0.5)
        let y = Double(max(0, height - h)) * Self.clamp(vertical, 0...1, fallback: 0.5)
        return CGRect(x: Int(x.rounded()), y: Int(y.rounded()), width: w, height: h)
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

struct GarmentPhotoArchive: Codable, Equatable, Sendable {
    let id: UUID
    let digest: String?
    let showsOriginal: Bool?
    let originalFraming: GarmentPhotoFraming?
    let cutoutFraming: GarmentPhotoFraming?
    var cutoutRevision: UUID? = nil
}

/// Laundry progression and ironing are independent: a clean garment can
/// still need ironing, including after a wash/dry cycle.
struct GarmentCare: Codable, Equatable, Sendable {
    enum Laundry: String, Codable, CaseIterable, Identifiable, Sendable {
        case ready, needsWashing, washing, drying
        var id: String { rawValue }
        func title(english: Bool = false) -> String {
            switch self {
            case .ready: english ? "Clean" : "Curată"
            case .needsWashing: english ? "Needs washing" : "De spălat"
            case .washing: english ? "Washing" : "La spălat"
            case .drying: english ? "Drying" : "La uscat"
            }
        }
    }

    var laundry: Laundry = .ready
    var needsIroning = false
    var isReady: Bool { laundry == .ready && !needsIroning }
}

enum GarmentCareBlocker: Equatable, Sendable {
    case laundry(GarmentCare.Laundry), ironing, temporarilyUnavailable

    func title(english: Bool = false) -> String {
        switch self {
        case let .laundry(state): state.title(english: english)
        case .ironing: english ? "Needs ironing" : "De călcat"
        case .temporarilyUnavailable: english ? "Temporarily unavailable" : "Temporar indisponibilă"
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
    var care: GarmentCare?
    var addedOn: CalendarDay?
    var sold: Bool?
    var seasons: Set<WearSeason>?
    var fashionAttributes: FashionAttributes?
    var attributeProvenance: [GarmentAttribute: GarmentAttributeRecord]?
    var photoDigest: String?
    var photoShowsOriginal: Bool?
    var priorPhotos: [GarmentPhotoArchive]?
    var originalPhotoFraming: GarmentPhotoFraming?
    var cutoutPhotoFraming: GarmentPhotoFraming?
    var cutoutRevision: UUID?
    /// Optional versioned evidence. The legacy archive is never rewritten just to migrate it.
    var ontology: GarmentOntologyMetadata?

    /// Optional locally reviewed garment-label evidence, never inferred visually.
    var labelEvidence: GarmentLabelEvidence?

    var resolvedOntology: GarmentOntologyMetadata? { CanonicalGarmentTaxonomy.shared?.resolved(self) }

    /// Explicit draft edits only. Migration/read projection never calls these.
    @discardableResult
    mutating func setCanonicalFamily(_ familyID: String, registry: CanonicalGarmentTaxonomy) -> Bool {
        guard let family = registry.family(for: familyID), (ontology?.version ?? 2) == 2 else { return false }
        let current = registry.resolved(self)
        let retainedType = current?.typeID.flatMap(registry.type(id:)).flatMap {
            $0.familyID == familyID ? $0 : nil
        }
        if let retainedType, !registry.isCompatible(retainedType, category: category) {
            category = retainedType.displayCategory
        } else if !registry.family(familyID, supports: category) {
            category = family.displayCategory
        }
        var metadata = ontology ?? GarmentOntologyMetadata()
        metadata.familyID = familyID
        metadata.familySource = .userConfirmed
        metadata.typeID = retainedType?.id
        metadata.typeSource = retainedType != nil ? current?.typeSource : nil
        if retainedType == nil {
            fashionAttributes?.subtype = nil
            metadata.attributes = [:]
        }
        metadata.setMemberIDs = familyID == "sets" && current?.familyID == "sets" ? current?.setMemberIDs ?? [] : []
        ontology = metadata
        return true
    }

    /// Picking a detail commits its family and a safe category projection
    /// together; any category-independent palette evidence remains untouched.
    @discardableResult
    mutating func setCanonicalType(_ typeID: String, registry: CanonicalGarmentTaxonomy) -> Bool {
        guard let type = registry.type(id: typeID), (ontology?.version ?? 2) == 2 else { return false }
        let current = registry.resolved(self)
        var metadata = ontology ?? GarmentOntologyMetadata()
        if !registry.isCompatible(type, category: category) { category = type.displayCategory }
        metadata.familyID = type.familyID
        metadata.familySource = .userConfirmed
        metadata.typeID = type.id
        metadata.typeSource = .userConfirmed
        metadata.attributes = metadata.attributes.filter {
            registry.validatedAttribute(id: $0.key, evidence: $0.value, for: type.id) != nil
        }
        metadata.setMemberIDs = type.familyID == "sets" && current?.familyID == "sets" ? current?.setMemberIDs ?? [] : []
        if let legacy = type.legacySubtype, FashionSubtype.options(for: category).contains(legacy) {
            if fashionAttributes == nil { fashionAttributes = FashionAttributes() }
            fashionAttributes?.subtype = legacy
        } else { fashionAttributes?.subtype = nil }
        ontology = metadata
        return true
    }

    var isSold: Bool { sold == true }
    var careBlockers: [GarmentCareBlocker] {
        guard !isSold else { return [] }
        var result: [GarmentCareBlocker] = []
        if let care {
            if care.laundry != .ready { result.append(.laundry(care.laundry)) }
            if care.needsIroning { result.append(.ironing) }
        }
        if unavailable == true { result.append(.temporarilyUnavailable) }
        return result
    }

    var isAvailable: Bool { !isSold && unavailable != true && care?.isReady != false }

    mutating func setCare(_ state: GarmentCare) { care = state.isReady ? nil : state }

    mutating func markReadyToWear() {
        care = nil
        unavailable = nil
    }

    func availabilityTitle(english: Bool = false) -> String {
        if isSold { return english ? "Sold" : "Vândută" }
        let blockers = careBlockers
        return blockers.isEmpty ? (english ? "Ready to wear" : "Gata de purtat")
            : blockers.map { $0.title(english: english) }.joined(separator: " · ")
    }

    var title: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep custom and legacy names verbatim. Enrich only empty names and
        // untouched names generated from the old type-only import suggestion.
        let record = attributeProvenance?[.name]
        let automatic = record?.source != .userEdited
            && record?.original?.source == .ruleInference
            && record?.original?.value == trimmedName
        guard trimmedName.isEmpty || automatic else { return trimmedName }
        return GarmentDisplayName.make(category: category, subtype: fashionAttributes?.subtype, color: color)
    }

    func matchesSearch(_ terms: [Substring]) -> Bool {
        guard !terms.isEmpty else { return true }
        var searchableParts = [title, category.title, color.title]
        if let labelEvidence {
            searchableParts += [labelEvidence.brand, labelEvidence.size, labelEvidence.articleReference].compactMap { $0 }
            searchableParts += labelEvidence.fibers.map(\.id)
            let romanianFibers = ["cotton": "bumbac", "linen": "in", "wool": "lână",
                                  "silk": "mătase", "cashmere": "cașmir", "polyester": "poliester",
                                  "nylon": "nailon", "viscose": "viscoză", "elastane": "elastan"]
            searchableParts += labelEvidence.fibers.compactMap { romanianFibers[$0.id] }
        }
        let searchable = searchableParts.joined(separator: " ")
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
        do {
            care = try values.decodeIfPresent(GarmentCare.self, forKey: .care)
        } catch {
            // A malformed optional extension cannot erase the old wardrobe
            // or mark the item ready without an explicit user correction.
            care = nil
            unavailable = true
        }
        addedOn = try values.decodeIfPresent(CalendarDay.self, forKey: .addedOn)
        sold = try values.decodeIfPresent(Bool.self, forKey: .sold)
        seasons = try values.decodeIfPresent(Set<WearSeason>.self, forKey: .seasons)
        fashionAttributes = try values.decodeIfPresent(FashionAttributes.self, forKey: .fashionAttributes)
        attributeProvenance = try values.decodeIfPresent([GarmentAttribute: GarmentAttributeRecord].self, forKey: .attributeProvenance)
        photoDigest = try? values.decodeIfPresent(String.self, forKey: .photoDigest)
        photoShowsOriginal = try? values.decodeIfPresent(Bool.self, forKey: .photoShowsOriginal)
        priorPhotos = try? values.decodeIfPresent([GarmentPhotoArchive].self, forKey: .priorPhotos)
        originalPhotoFraming = try? values.decodeIfPresent(GarmentPhotoFraming.self, forKey: .originalPhotoFraming)
        cutoutPhotoFraming = try? values.decodeIfPresent(GarmentPhotoFraming.self, forKey: .cutoutPhotoFraming)
        cutoutRevision = try? values.decodeIfPresent(UUID.self, forKey: .cutoutRevision)
        // Missing optional keys remain compatible with older wardrobes.
        // Malformed reviewed evidence must not silently disappear on the next save.
        ontology = try values.decodeIfPresent(GarmentOntologyMetadata.self, forKey: .ontology)
        labelEvidence = try values.decodeIfPresent(GarmentLabelEvidence.self, forKey: .labelEvidence)
    }
}


/// A presentation-only label. Does not mutate user data or infer an unobserved
/// subtype, fabric, cut, or exact shade. Romanian agreement uses the label's
/// grammatical gender/number, independently of the garment's intended wearer.
enum GarmentDisplayName {
    private enum Agreement { case masculine, feminine, pluralMasculine, pluralFeminine }

    static func make(category: GarmentCategory, subtype: FashionSubtype?, color: GarmentColor) -> String {
        let known = subtype.flatMap { FashionSubtype.options(for: category).contains($0) ? $0 : nil }
        let base: (String, Agreement)
        if let known {
            switch known {
            case .tee: base = ("Tricou", .masculine)
            case .polo: base = ("Tricou polo", .masculine)
            case .dressShirt: base = ("Cămașă", .feminine)
            case .hoodie: base = ("Hanorac", .masculine)
            case .sweater: base = ("Pulover", .masculine)
            case .jeans: base = ("Blugi", .pluralMasculine)
            case .chinos: base = ("Chinos", .pluralMasculine)
            case .tailoredTrousers: base = ("Pantaloni de costum", .pluralMasculine)
            case .shorts: base = ("Pantaloni scurți", .pluralMasculine)
            case .straightSkirt: base = ("Fustă dreaptă", .feminine)
            case .flowySkirt: base = ("Fustă fluidă", .feminine)
            case .casualDress: base = ("Rochie de zi", .feminine)
            case .tailoredDress: base = ("Rochie structurată", .feminine)
            case .eveningDress: base = ("Rochie de seară", .feminine)
            case .jumpsuit: base = ("Salopetă", .feminine)
            case .sneakers: base = ("Pantofi sport", .pluralMasculine)
            case .loafers: base = ("Mocasini", .pluralMasculine)
            case .formalShoes: base = ("Pantofi eleganți", .pluralMasculine)
            case .sandals: base = ("Sandale", .pluralFeminine)
            case .boots: base = ("Ghete sau cizme", .pluralFeminine)
            case .blazer: base = ("Sacou", .masculine)
            case .cardigan: base = ("Cardigan", .masculine)
            case .lightJacket: base = ("Geacă ușoară", .feminine)
            case .coat: base = ("Geacă / palton de iarnă", .masculine)
            case .rainShell: base = ("Jachetă de ploaie", .feminine)
            case .bag: base = ("Geantă", .feminine)
            case .belt: base = ("Curea", .feminine)
            case .scarf: base = ("Eșarfă / fular", .masculine)
            case .hat: base = ("Pălărie / căciulă", .feminine)
            case .jewelry: base = ("Bijuterie", .feminine)
            case .blouse: base = ("Bluză", .feminine)
            case .camisole: base = ("Top cu bretele", .masculine)
            case .bodysuit: base = ("Body", .masculine)
            case .leggings: base = ("Colanți", .pluralMasculine)
            case .wideLegTrousers: base = ("Pantaloni largi", .pluralMasculine)
            case .pleatedSkirt: base = ("Fustă plisată", .feminine)
            case .denimSkirt: base = ("Fustă denim", .feminine)
            case .trenchCoat: base = ("Trench", .masculine)
            case .pufferJacket: base = ("Geacă matlasată", .feminine)
            case .balletFlats: base = ("Balerini", .pluralMasculine)
            case .heels: base = ("Pantofi cu toc", .pluralMasculine)
            case .ankleBoots: base = ("Botine", .pluralFeminine)
            }
        } else {
            switch category {
            case .top, .shirts: base = ("Top", .masculine)
            case .bottom: base = ("Piesă de jos", .feminine)
            case .trousers: base = ("Pantaloni", .pluralMasculine)
            case .skirts: base = ("Fustă", .feminine)
            case .dress: base = ("Rochie / salopetă", .feminine)
            case .shoes: base = ("Încălțăminte", .feminine)
            case .sweaters: base = ("Pulover", .masculine)
            case .layer, .outerwear: base = ("Strat exterior", .masculine)
            case .accessory: base = ("Accesoriu", .masculine)
            case .unknown: return category.pieceTitle
            }
        }
        guard color != .other else { return base.0 }
        // Mixed-gender alternatives use a separate color label.
        if base.0.contains(" / ") {
            return base.0 + " · " + color.title.lowercased()
        }
        return base.0 + " " + adjective(color, agreement: base.1)
    }

    private static func adjective(_ color: GarmentColor, agreement: Agreement) -> String {
        let forms: (String, String, String, String)
        switch color {
        case .black: forms = ("negru", "neagră", "negri", "negre")
        case .white: forms = ("alb", "albă", "albi", "albe")
        case .blue: forms = ("albastru", "albastră", "albaștri", "albastre")
        case .green: forms = ("verde", "verde", "verzi", "verzi")
        case .red: forms = ("roșu", "roșie", "roșii", "roșii")
        case .yellow: forms = ("galben", "galbenă", "galbeni", "galbene")
        default: return color.title.lowercased()
        }
        switch agreement {
        case .masculine: return forms.0
        case .feminine: return forms.1
        case .pluralMasculine: return forms.2
        case .pluralFeminine: return forms.3
        }
    }
}

import SwiftUI

/// The catalogue is grouped by family and scoped to the current wardrobe category.
/// The empty search intentionally never presents one large, flat master list.
struct GarmentOntologyPicker: View {
    let title: String
    let types: [CanonicalGarmentType]
    let familyTitle: (String) -> String
    let selectedID: String?
    var suggestionIDs: Set<String> = []
    var clearLabel: String?
    var aliases: (String) -> [String] = { _ in [] }
    let choose: (CanonicalGarmentType?) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var expandedFamily: String?

    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private var words: [Substring] { query.split(whereSeparator: \.isWhitespace) }

    private func label(for type: CanonicalGarmentType) -> String { english ? type.labels.en : type.labels.ro }

    private var grouped: [(id: String, types: [CanonicalGarmentType])] {
        let matching = types.filter { item in
            let text = ([item.labels.ro, item.labels.en, familyTitle(item.familyID)] + aliases(item.id)).joined(separator: " ")
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        let groups = Dictionary(grouping: matching, by: \.familyID)
        return groups.map { id, values in
            (id: id, types: values.sorted { a, b in
                let l = label(for: a).localizedStandardCompare(label(for: b))
                return l == .orderedSame ? a.id < b.id : l == .orderedAscending
            })
        }.sorted { a, b in
            let order = familyTitle(a.id).localizedStandardCompare(familyTitle(b.id))
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let clearLabel {
                    SmartImportCard {
                        Button(clearLabel) { select(nil) }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilityAddTraits(selectedID == nil ? .isSelected : [])
                            .accessibilityIdentifier("ontology-type-clear")
                    }
                }
                if words.isEmpty, !suggestionIDs.isEmpty {
                    let suggested = types.filter { suggestionIDs.contains($0.id) }
                    if !suggested.isEmpty {
                        SmartImportCard {
                            Text(english ? "Suggestions" : "Sugestii")
                                .font(.subheadline.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            ForEach(suggested, id: \.id, content: typeButton)
                        }
                    }
                }
                ForEach(grouped, id: \.id) { group in
                    SmartImportCard {
                        DisclosureGroup(isExpanded: Binding(
                            get: { expandedFamily == group.id || grouped.count == 1 || !words.isEmpty },
                            set: { expanded in expandedFamily = expanded ? group.id : nil }
                        )) {
                            ForEach(group.types, id: \.id, content: typeButton)
                        } label: {
                            Text(familyTitle(group.id))
                                .frame(minHeight: 44, alignment: .leading)
                                .accessibilityIdentifier("ontology-family-\(group.id)")
                        }
                    }
                }
                if grouped.isEmpty {
                    Text(english ? "No matching garment types." : "Niciun tip de piesă găsit.")
                        .foregroundStyle(WearStyle.editorialSecondary)
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .foregroundStyle(WearStyle.editorialInk)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: english ? "Search garment types" : "Caută tipul piesei")
    }

    private func select(_ type: CanonicalGarmentType?) {
        choose(type)
        dismiss()
    }

    private func typeButton(_ type: CanonicalGarmentType) -> some View {
        Button {
            select(type)
        } label: {
            HStack(spacing: 8) {
                Text(label(for: type))
                    .foregroundStyle(WearStyle.editorialInk)
                Spacer(minLength: 4)
                if selectedID == type.id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(WearStyle.editorialAccent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedID == type.id ? .isSelected : [])
        .accessibilityIdentifier("ontology-type-\(type.id)")
    }
}

enum GarmentOntologyUI {
    /// Fallback for an unexpected family ID in a future, forward-compatible catalogue.
    static func fallbackLabel(_ id: String) -> String {
        id.replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func familyLabel(_ id: String, english: Bool) -> String {
        guard let item = CanonicalGarmentTaxonomy.shared?.families.first(where: { $0.id == id })
        else { return fallbackLabel(id) }
        return english ? item.labels.en : item.labels.ro
    }

    static func confirmedTypeLabel(for garment: Garment, english: Bool) -> String? {
        guard let details = garment.resolvedOntology, details.typeSource == .userConfirmed,
              let id = details.typeID, let type = CanonicalGarmentTaxonomy.shared?.type(id: id)
        else { return nil }
        return english ? type.labels.en : type.labels.ro
    }

    static func confirmedColorLabel(for garment: Garment, english: Bool) -> String? {
        guard let primary = garment.resolvedOntology?.colors?.primary,
              primary.source == .userConfirmed, primary.familyID != "other",
              let family = CanonicalGarmentTaxonomy.shared?.colorFamilies.first(where: { $0.id == primary.familyID })
        else { return nil }
        let labels = family.shades.first { $0.id == primary.shadeID }?.labels ?? family.labels
        return english ? labels.en : labels.ro
    }

    static func categoryLabel(_ category: GarmentCategory, english: Bool) -> String {
        guard english else { return category.title }
        switch category {
        case .top: return "Top or shirt"
        case .bottom: return "Trousers or skirt"
        case .dress: return "Dresses"
        case .shoes: return "Footwear"
        case .layer: return "Blazers and jackets"
        case .shirts: return "Tops and shirts"
        case .sweaters: return "Knitwear"
        case .trousers: return "Trousers and jeans"
        case .skirts: return "Skirts"
        case .outerwear: return "Jackets and coats"
        case .accessory: return "Accessories"
        case .unknown: return "Choose category"
        }
    }

    static func attributeGroupLabel(_ id: String, english: Bool) -> String {
        switch id {
        case "construction": return english ? "Construction" : "Construcție"
        case "fit": return english ? "Fit and silhouette" : "Croială și siluetă"
        case "materials": return english ? "Materials and texture" : "Materiale și texturi"
        case "visual": return english ? "Patterns and details" : "Imprimeuri și detalii"
        case "function": return english ? "Functional properties" : "Proprietăți funcționale"
        case "aesthetic": return english ? "Aesthetic" : "Stil și estetică"
        case "footwear": return english ? "Footwear details" : "Detalii de încălțăminte"
        default: return fallbackLabel(id)
        }
    }

    static func levelLabel(_ value: Int, english: Bool) -> String {
        let options = english ? ["None", "Low", "Moderate", "High"] : ["Deloc", "Puțin", "Mediu", "Ridicat"]
        return options.indices.contains(value) ? options[value] : String(value)
    }

    static func choiceLabel(_ id: String, english: Bool) -> String {
        if english {
            switch id {
            case "v_neck": return "V-neck"
            case "turtleneck": return "Turtleneck"
            case "mid_calf": return "Mid-calf"
            case "single_breasted": return "Single-breasted"
            case "double_breasted": return "Double-breasted"
            default: return fallbackLabel(id)
            }
        }
        return choicesRO[id] ?? fallbackLabel(id)
    }

    private static let choicesRO: [String: String] = [
        "a_line": "În A",
        "abstract": "Abstract",
        "activewear": "Sport",
        "almond": "Migdalat",
        "animal_print": "Imprimeu animalier",
        "ankle": "La gleznă",
        "asymmetric": "Asimetric",
        "back": "Spate",
        "barrel_leg": "Curbat, tip butoi",
        "batwing": "Liliac",
        "belted": "Cu cordon",
        "block": "Toc gros",
        "boat": "Bărcuță",
        "bohemian": "Boem",
        "bootcut": "Evazat discret",
        "brushed": "Periat",
        "buckle": "Cataramă",
        "button_down": "Cu nasturi la vârfuri",
        "buttons": "Nasturi",
        "cashmere": "Cașmir",
        "ceremony": "Ceremonie",
        "checks": "Carouri simple",
        "chiffon": "Șifon",
        "classic": "Clasic",
        "colour_blocking": "Blocuri de culoare",
        "corduroy": "Reiat",
        "cotton": "Bumbac",
        "covered": "Nasturi ascunși",
        "crew": "Rotund",
        "crochet": "Croșetat",
        "cropped": "Scurtat",
        "curved": "Curbat",
        "denim": "Denim",
        "denim_like": "Aspect de denim",
        "double_breasted": "Două rânduri de nasturi",
        "drawstring": "Șnur",
        "drop_shoulder": "Umăr coborât",
        "dropped": "Coborât",
        "elastane": "Elastan",
        "elastic": "Elastic",
        "elbow": "Până la cot",
        "embroidery": "Broderie",
        "faux_leather_like": "Aspect de piele sintetică",
        "fitted": "Cambrat",
        "fixed": "Fix",
        "flare": "Evazat",
        "flat": "Plat",
        "fleece": "Polar",
        "floral": "Floral",
        "flowing": "Fluid",
        "fringe": "Franjuri",
        "front": "Față",
        "geometric": "Geometric",
        "glossy": "Lucios",
        "graphic": "Grafic",
        "half_zip": "Fermoar scurt",
        "halter": "Prindere la gât",
        "high": "Înalt",
        "hiking": "Drumeții",
        "home": "Acasă",
        "hook": "Cârlig",
        "houndstooth": "Picior de cocoș",
        "kimono": "Chimono",
        "kitten": "Toc mic subțire",
        "knee_high": "Până la genunchi",
        "knit": "Tricot",
        "knit_like": "Aspect tricotat",
        "lace": "Dantelă",
        "lace_detailing": "Detalii din dantelă",
        "laces": "Șireturi",
        "leather": "Piele",
        "leather_like": "Aspect de piele",
        "linen": "In",
        "long": "Lung",
        "longline": "Alungit",
        "low": "Jos",
        "lyocell": "Lyocell",
        "mandarin": "Mao",
        "matte": "Mat",
        "maxi": "Maxi",
        "mesh": "Plasă",
        "mid": "Mediu",
        "mid_calf": "Mijlocul gambei",
        "midi": "Midi",
        "mini": "Mini",
        "minimalist": "Minimalist",
        "mock_neck": "Guler înalt scurt",
        "modal": "Modal",
        "moderate": "Moderat",
        "napped": "Cu puf",
        "natural": "Natural",
        "none": "Fără",
        "notch": "Cu rever crestat",
        "nylon": "Nailon",
        "office": "Birou",
        "opaque": "Opac",
        "open": "Deschis",
        "other": "Altul",
        "over_knee": "Peste genunchi",
        "oversized": "Supradimensionat",
        "padded": "Căptușit",
        "paisley": "Paisley",
        "palazzo": "Palazzo",
        "peak": "Cu rever ascuțit",
        "plaid": "Carouri tartan",
        "pleats": "Pliuri",
        "point": "Ascuțit",
        "pointed": "Ascuțit",
        "polka_dots": "Buline",
        "polyester": "Poliester",
        "preppy": "Stil colegial",
        "puff": "Bufantă",
        "pullover": "Îmbrăcare peste cap",
        "raglan": "Raglan",
        "regular": "Standard",
        "relaxed": "Lejer",
        "rhinestones": "Strasuri",
        "ribbed": "Striat",
        "romantic": "Romantic",
        "round": "Rotund",
        "ruffles": "Volane",
        "satin": "Satin",
        "satin_like": "Aspect satinat",
        "scalloped": "Festonut",
        "scoop": "Adânc rotunjit",
        "semi_sheer": "Semitransparent",
        "sequins": "Paiete",
        "set_in": "Clasică montată",
        "shawl": "Șal",
        "sheer": "Transparent",
        "short": "Scurt",
        "side": "Lateral",
        "silk": "Mătase",
        "single_breasted": "Un rând de nasturi",
        "skinny": "Foarte îngust",
        "sleep": "Somn",
        "sleeveless": "Fără mâneci",
        "slim": "Îngust",
        "smooth": "Neted",
        "snap": "Capse",
        "soft": "Moale",
        "solid": "Uni",
        "split": "Cu despicătură",
        "sporty": "Sportiv",
        "spread": "Deschis",
        "square": "Pătrat",
        "stand": "Drept",
        "stiletto": "Toc cui",
        "straight": "Drept",
        "streetwear": "Urban",
        "stripes": "Dungi",
        "structured": "Structurat",
        "suede": "Piele întoarsă",
        "suede_like": "Aspect de piele întoarsă",
        "sweetheart": "În formă de inimă",
        "swim": "Înot",
        "tailored": "Croit pe linie",
        "tapered": "Îngustat spre gleznă",
        "textured": "Texturat",
        "three_quarter": "Trei sferturi",
        "tie": "Legătură",
        "travel": "Călătorie",
        "turtleneck": "Helancă",
        "tweed": "Tweed",
        "unstructured": "Nestructurat",
        "v_neck": "În V",
        "velvet": "Catifea",
        "viscose": "Vâscoză",
        "voluminous": "Voluminos",
        "wedge": "Toc pană",
        "wide_leg": "Crac larg",
        "wool": "Lână",
        "woven": "Țesut",
        "wrap": "Petrecut",
        "zip": "Fermoar",
    ]
}

/// Families are directly selectable. Section headings are only visual groupings;
/// no additional tap or subtype selection is required to save a family.
struct GarmentFamilyPicker: View {
    let title: String
    let selectedID: String?
    var preferredCategories: [GarmentCategory] = []
    var clearLabel: String?
    let choose: (CanonicalGarmentFamily?) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let english = locale.language.languageCode?.identifier == "en"
        let terms = query.split(whereSeparator: \.isWhitespace)
        let families = CanonicalGarmentTaxonomy.shared?.families.filter { family in
            let labels = family.labels.ro + " " + family.labels.en
            return terms.allSatisfy { labels.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        } ?? []
        let groups = Dictionary(grouping: families, by: \.displayCategory)
        var used = Set<GarmentCategory>()
        let categories = (preferredCategories + families.map(\.displayCategory)).filter {
            groups[$0] != nil && used.insert($0).inserted
        }

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let clearLabel {
                    SmartImportCard {
                        Button(clearLabel) { select(nil) }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .accessibilityAddTraits(selectedID == nil ? .isSelected : [])
                            .accessibilityIdentifier("import-family-clear")
                    }
                }
                ForEach(categories) { category in
                    SmartImportCard {
                        Text(GarmentOntologyUI.categoryLabel(category, english: english))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WearStyle.editorialSecondary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(groups[category] ?? []) { family in
                            let selected = family.id == selectedID
                            Button { select(family) } label: {
                                HStack {
                                    Text(english ? family.labels.en : family.labels.ro)
                                    Spacer(minLength: 4)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(WearStyle.editorialAccent)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("import-family-\(family.id)")
                        }
                    }
                }
                if families.isEmpty {
                    Text(english ? "No matching categories." : "Nicio categorie găsită.")
                        .foregroundStyle(WearStyle.editorialSecondary)
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas)
        .foregroundStyle(WearStyle.editorialInk)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: english ? "Search categories" : "Caută categorii")
    }

    private func select(_ family: CanonicalGarmentFamily?) {
        choose(family)
        dismiss()
    }
}

extension GarmentOntologyUI {
    static func garmentCategoryLabel(_ garment: Garment, english: Bool) -> String {
        if let id = garment.resolvedOntology?.familyID {
            return familyLabel(id, english: english)
        }
        return categoryLabel(garment.category, english: english)
    }
}

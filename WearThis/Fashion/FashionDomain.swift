import Foundation

enum WearSeason: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case spring, summer, autumn, winter

    var id: Self { self }

    var title: String {
        switch self {
        case .spring: "Primăvară"
        case .summer: "Vară"
        case .autumn: "Toamnă"
        case .winter: "Iarnă"
        }
    }

    static var all: Set<Self> { Set(allCases) }

    static func label(for seasons: Set<Self>) -> String {
        if seasons == all { return "Tot anul" }
        return allCases.filter(seasons.contains).map(\.title).joined(separator: ", ")
    }
}

extension CalendarDay {
    var season: WearSeason {
        switch month {
        case 3...5: .spring
        case 6...8: .summer
        case 9...11: .autumn
        default: .winter
        }
    }
}

enum FashionStyle: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case casual, minimalist, classic, smartCasual, business, formal, streetwear, sporty

    var id: Self { self }

    var title: String {
        switch self {
        case .casual: "Casual"
        case .minimalist: "Minimalist"
        case .classic: "Clasic"
        case .smartCasual: "Smart casual"
        case .business: "Business"
        case .formal: "Elegant"
        case .streetwear: "Streetwear"
        case .sporty: "Sport"
        }
    }
}

enum FashionPattern: String, CaseIterable, Codable, Identifiable, Sendable {
    case solid, patterned, stripes, checks, floral, graphic

    var id: Self { self }
    var title: String {
        switch self {
        case .solid: "Uni"
        case .patterned: "Alt imprimeu sau model"
        case .stripes: "Dungi"
        case .checks: "Carouri"
        case .floral: "Floral"
        case .graphic: "Imprimeu grafic"
        }
    }
}

enum FashionRole: String, CaseIterable, Codable, Hashable, Sendable {
    case top, bottom, onePiece, footwear, midLayer, outerwear, accessory, unknown

    var isCore: Bool {
        switch self {
        case .top, .bottom, .onePiece, .footwear: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .top: "bluză, cămașă sau pulover"
        case .bottom: "pantaloni sau fustă"
        case .onePiece: "rochie sau salopetă"
        case .footwear: "încălțăminte"
        case .midLayer: "strat intermediar"
        case .outerwear: "geacă sau palton"
        case .accessory: "accesoriu"
        case .unknown: "piesă de clasificat"
        }
    }
}

enum FashionSubtype: String, Codable, CaseIterable, Identifiable, Sendable {
    case tee, polo, dressShirt, hoodie, sweater, jeans, chinos, tailoredTrousers, shorts
    case straightSkirt, flowySkirt, casualDress, tailoredDress, eveningDress, jumpsuit
    case sneakers, loafers, formalShoes, sandals, boots, blazer, cardigan, lightJacket, coat, rainShell
    case bag, belt, scarf, hat, jewelry
    // Additive vocabulary: existing persisted raw values and v2 model labels remain valid.
    case blouse, camisole, bodysuit, leggings, wideLegTrousers, pleatedSkirt, denimSkirt
    case trenchCoat, pufferJacket, balletFlats, heels, ankleBoots

    var id: Self { self }

    struct Definition: Sendable {
        let title: String
        let terms: [String]
        let role: FashionRole
        let formality: Double?
        let warmth: Int?
        let styles: Set<FashionStyle>
        var seasonHint = WearSeason.all

        init(
            _ title: String, _ terms: [String], _ role: FashionRole,
            _ formality: Double?, _ warmth: Int?, _ styles: Set<FashionStyle>,
            _ seasonHint: Set<WearSeason> = WearSeason.all
        ) {
            self.title = title
            self.terms = terms
            self.role = role
            self.formality = formality
            self.warmth = warmth
            self.styles = styles
            self.seasonHint = seasonHint
        }
    }

    var definition: Definition {
        switch self {
        case .tee: .init("Tricou", ["tricou", "t shirt"], .top, 0.20, 1, [.casual, .minimalist])
        case .polo: .init("Tricou polo", ["polo"], .top, 0.45, 1, [.casual, .smartCasual, .classic])
        case .dressShirt: .init("Cămașă elegantă", ["camasa", "dress shirt"], .top, 0.75, 1, [.business, .classic, .smartCasual])
        case .hoodie: .init("Hanorac", ["hanorac", "hoodie"], .top, 0.15, 2, [.streetwear, .casual, .sporty], [.spring, .autumn, .winter])
        case .sweater: .init("Pulover tricotat", ["pulover", "sweater"], .top, 0.40, 2, [.classic, .minimalist, .casual], [.spring, .autumn, .winter])
        case .jeans: .init("Blugi", ["blugi", "jeans"], .bottom, 0.25, 1, [.casual, .streetwear])
        case .chinos: .init("Chinos", ["chinos"], .bottom, 0.50, 1, [.smartCasual, .classic])
        case .tailoredTrousers: .init("Pantaloni de costum", ["pantaloni de costum", "pantaloni eleganti", "tailored trousers"], .bottom, 0.80, 1, [.business, .classic])
        case .shorts: .init("Pantaloni scurți", ["pantaloni scurti", "shorts"], .bottom, 0.15, 0, [.casual, .sporty], [.summer])
        case .straightSkirt: .init("Fustă dreaptă", ["fusta dreapta", "fusta creion", "pencil skirt"], .bottom, 0.75, 1, [.business, .classic])
        case .flowySkirt: .init("Fustă fluidă", ["fusta fluida", "flowy skirt"], .bottom, 0.52, 1, [.classic, .smartCasual])
        case .casualDress: .init("Rochie de zi", ["rochie de zi", "rochie casual", "day dress"], .onePiece, 0.38, 1, [.casual, .minimalist])
        case .tailoredDress: .init("Rochie structurată", ["rochie structurata", "rochie tip sacou", "tailored dress"], .onePiece, 0.76, 1, [.business, .classic])
        case .eveningDress: .init("Rochie de seară", ["rochie de seara", "rochie de ocazie", "evening dress"], .onePiece, 0.92, 1, [.formal, .classic])
        case .jumpsuit: .init("Salopetă", ["salopeta", "jumpsuit"], .onePiece, 0.49, 1, [.casual, .smartCasual])
        case .sneakers: .init("Pantofi sport", ["pantofi sport", "adidasi", "sneakers"], .footwear, 0.25, 0, [.casual, .streetwear, .sporty])
        case .loafers: .init("Mocasini", ["mocasini", "loafers"], .footwear, 0.65, 0, [.smartCasual, .classic])
        case .formalShoes: .init("Pantofi eleganți", ["pantofi eleganti", "pantofi de costum"], .footwear, 0.90, 0, [.formal, .business])
        case .sandals: .init("Sandale", ["sandale", "sandals", "espadrile"], .footwear, 0.30, 0, [.casual], [.summer])
        case .boots: .init("Ghete sau cizme", ["ghete", "cizme", "bocanci", "boots"], .footwear, 0.50, 0, [.casual, .classic], [.autumn, .winter])
        case .blazer: .init("Sacou", ["sacou", "blazer"], .midLayer, 0.80, 1, [.business, .classic, .smartCasual])
        case .cardigan: .init("Cardigan", ["cardigan"], .midLayer, 0.45, 2, [.classic, .smartCasual], [.spring, .autumn, .winter])
        case .lightJacket: .init("Geacă ușoară", ["geaca usoara", "jacheta subtire", "light jacket"], .outerwear, 0.35, 1, [.casual], [.spring, .autumn])
        case .coat: .init("Palton sau geacă groasă", ["palton", "geaca groasa", "puffer", "coat"], .outerwear, 0.55, 3, [.classic, .casual], [.autumn, .winter])
        case .rainShell: .init("Jachetă de ploaie", ["geaca de ploaie", "jacheta de ploaie", "rain jacket"], .outerwear, 0.20, 1, [.sporty, .casual], [.spring, .autumn])
        case .bag: .init("Geantă", ["geanta", "bag"], .accessory, nil, nil, [])
        case .belt: .init("Curea", ["curea", "belt"], .accessory, nil, nil, [])
        case .scarf: .init("Eșarfă sau fular", ["esarfa", "fular", "scarf"], .accessory, nil, nil, [])
        case .hat: .init("Pălărie sau căciulă", ["palarie", "caciula", "sapca", "hat"], .accessory, nil, nil, [])
        case .jewelry: .init("Bijuterie", ["colier", "cercei", "inel", "bijuterie"], .accessory, nil, nil, [])
        // Defaults are conservative styling priors, not measured garment properties.
        case .blouse: .init("Bluză", ["bluza", "blouse"], .top, 0.60, nil, [.smartCasual, .classic])
        case .camisole: .init("Top cu bretele", ["top cu bretele", "camisole", "maiou"], .top, nil, 0, [.casual, .minimalist], [.spring, .summer])
        case .bodysuit: .init("Body", ["body", "bodysuit"], .top, nil, nil, [])
        case .leggings: .init("Colanți", ["colanti", "leggings"], .bottom, 0.18, nil, [.casual, .sporty])
        case .wideLegTrousers: .init("Pantaloni largi", ["pantaloni largi", "wide leg trousers", "pantaloni palazzo"], .bottom, 0.55, nil, [.classic, .smartCasual])
        case .pleatedSkirt: .init("Fustă plisată", ["fusta plisata", "pleated skirt"], .bottom, 0.58, nil, [.classic, .smartCasual])
        case .denimSkirt: .init("Fustă denim", ["fusta denim", "fusta de blugi", "denim skirt"], .bottom, 0.30, nil, [.casual, .streetwear])
        case .trenchCoat: .init("Trench", ["trench", "trench coat"], .outerwear, 0.65, 1, [.classic, .smartCasual], [.spring, .autumn])
        case .pufferJacket: .init("Geacă matlasată", ["geaca matlasata", "puffer jacket", "geaca pufoasa"], .outerwear, 0.35, 3, [.casual], [.autumn, .winter])
        case .balletFlats: .init("Balerini", ["balerini", "ballet flats"], .footwear, 0.60, 0, [.classic, .smartCasual], [.spring, .summer, .autumn])
        case .heels: .init("Pantofi cu toc", ["pantofi cu toc", "heels", "high heels"], .footwear, 0.78, 0, [.formal, .classic])
        case .ankleBoots: .init("Botine", ["botine", "ankle boots"], .footwear, 0.60, 0, [.classic, .smartCasual], [.autumn, .winter])
        }
    }

    static func options(for category: GarmentCategory) -> [Self] {
        let skirts: Set<Self> = [.straightSkirt, .flowySkirt, .pleatedSkirt, .denimSkirt]
        if category == .skirts { return allCases.filter(skirts.contains) }
        let roles: Set<FashionRole>
        switch category.outfitCategory {
        case .top: roles = [.top, .midLayer]
        case .bottom: roles = [.bottom]
        case .dress: roles = [.onePiece]
        case .shoes: roles = [.footwear]
        case .layer: roles = [.midLayer, .outerwear]
        case .accessory: roles = [.accessory]
        default: roles = []
        }
        return allCases.filter {
            roles.contains($0.definition.role) && (category.outfitCategory != .top || $0 != .blazer)
                && (category != .trousers || !skirts.contains($0))
        }
    }

    static func infer(name: String, category: GarmentCategory) -> Self? {
        let words = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter }.joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let text = " \(words) "
        return options(for: category).compactMap { subtype -> (Self, Int)? in
            let matched = subtype.definition.terms.filter { text.contains(" \($0) ") }
            guard let length = matched.map(\.count).max() else { return nil }
            return (subtype, length)
        }.sorted { first, second in
            first.1 == second.1 ? first.0.rawValue < second.0.rawValue : first.1 > second.1
        }.first?.0
    }
}

struct FashionAttributes: Codable, Equatable, Sendable {
    var subtype: FashionSubtype?
    var pattern: FashionPattern?
    var warmth: Int?
    var rainSuitable: Bool?
    // Wearer-confirmed use, separate from predicted construction.
    var walkingComfort: Bool? = nil
    var statementPiece: Bool? = nil
    var accessoryEssential: Bool? = nil
    var styles: Set<FashionStyle>?
    var size: String?
    var material: String?
    var fit: String?
    var silhouette: FashionSilhouette?
    var length: FashionLength?
    var texture: FashionTexture?
    var formality: FashionFormalityHint?
    var secondaryColors: Set<GarmentColor>?
}

enum FashionSilhouette: String, CaseIterable, Codable, Identifiable, Sendable {
    case fitted, straight, relaxed, voluminous

    var id: Self { self }
    var title: String {
        switch self {
        case .fitted: "Apropiată de corp"
        case .straight: "Dreaptă"
        case .relaxed: "Lejeră"
        case .voluminous: "Voluminoasă"
        }
    }

    static func confirmed(by fit: String?) -> Self? {
        switch FashionAttributeText.normalized(fit) {
        case "cambrat", "cambrata", "slim", "fitted", "slim fit": .fitted
        case "drept", "dreapta", "straight", "regular", "regular fit": .straight
        case "lejer", "lejera", "relaxed", "relaxed fit": .relaxed
        case "voluminos", "voluminoasa", "oversize", "oversized": .voluminous
        default: nil
        }
    }
}

enum FashionLength: String, CaseIterable, Codable, Identifiable, Sendable {
    case cropped, regular, longline

    var id: Self { self }
    var title: String {
        switch self {
        case .cropped: "Scurtă"
        case .regular: "Medie"
        case .longline: "Lungă"
        }
    }
}

enum FashionTexture: String, CaseIterable, Codable, Identifiable, Sendable {
    case smooth, textured, knit, sheen

    var id: Self { self }
    var title: String {
        switch self {
        case .smooth: "Netedă"
        case .textured: "Texturată"
        case .knit: "Tricotată"
        case .sheen: "Lucioasă"
        }
    }
}

enum FashionMaterial: Sendable {
    case linen, denim, wool, satin, leather, cotton, knit

    static func confirmed(by material: String?) -> Self? {
        guard let material, !material.isEmpty else { return nil }
        let words = Set(FashionAttributeText.normalized(material).split { !$0.isLetter }.map(String.init))
        if words == ["in"] { return .linen }
        let matches: [(Set<String>, Self)] = [
            (["linen"], .linen), (["denim"], .denim), (["lana", "wool"], .wool),
            (["satin", "matase", "silk"], .satin), (["piele", "leather"], .leather),
            (["bumbac", "cotton"], .cotton), (["tricot", "knit"], .knit),
        ]
        let known = matches.compactMap { words.isDisjoint(with: $0.0) ? nil : $0.1 }
        return known.count == 1 ? known.first : nil
    }

    var texture: FashionTexture? {
        switch self {
        case .denim: .textured
        case .satin: .sheen
        case .knit: .knit
        default: nil
        }
    }
}

private enum FashionAttributeText {
    static func normalized(_ value: String?) -> String {
        (value ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ro"))
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

enum FashionTemperature: String, CaseIterable, Codable, Identifiable, Sendable {
    case hot, mild, cool, cold

    var id: Self { self }

    var title: String {
        switch self {
        case .hot: "Cald"
        case .mild: "Blând"
        case .cool: "Răcoros"
        case .cold: "Rece"
        }
    }

    var celsius: Double {
        switch self {
        case .hot: 29
        case .mild: 22
        case .cool: 15
        case .cold: 3
        }
    }

    static func bucket(for celsius: Double) -> Self {
        switch celsius {
        case 28...: .hot
        case 20..<28: .mild
        case 12..<20: .cool
        default: .cold
        }
    }
}

enum FashionWarmthPreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case lighter, standard, warmer

    var id: Self { self }
    var title: String {
        switch self {
        case .lighter: "Prefer haine mai ușoare"
        case .standard: "Fără preferință"
        case .warmer: "Prefer haine mai călduroase"
        }
    }

    var temperatureAdjustment: Double {
        switch self {
        case .lighter: 3
        case .standard: 0
        case .warmer: -3
        }
    }
}

enum FashionExposure: String, CaseIterable, Codable, Identifiable, Sendable {
    case indoor, mixed, outdoor

    var id: Self { self }
    var title: String {
        switch self {
        case .indoor: "În interior"
        case .mixed: "Interior și exterior"
        case .outdoor: "În exterior"
        }
    }
}

enum FashionDressCode: String, CaseIterable, Codable, Identifiable, Sendable {
    case casual, smartCasual, businessFormal, event, sport
    case relaxedOffice, conservativeOffice, businessCasual, interview, restaurant, cocktail, gala

    static var legacyChoices: [Self] { [.casual, .smartCasual, .businessFormal, .event, .sport] }

    var id: Self { self }

    var title: String {
        switch self {
        case .casual: "Casual"
        case .smartCasual: "Smart casual"
        case .businessFormal: "Business formal"
        case .event: "Eveniment"
        case .sport: "Sport"
        case .relaxedOffice: "Birou relaxat"
        case .conservativeOffice: "Birou conservator"
        case .businessCasual: "Business casual"
        case .interview: "Interviu"
        case .restaurant: "Restaurant"
        case .cocktail: "Cocktail"
        case .gala: "Gală"
        }
    }

    var formality: Double {
        switch self {
        case .casual: 0.30
        case .smartCasual: 0.55
        case .businessFormal: 0.85
        case .event: 0.75
        case .sport: 0.15
        case .relaxedOffice: 0.47
        case .conservativeOffice: 0.76
        case .businessCasual: 0.65
        case .interview: 0.80
        case .restaurant: 0.67
        case .cocktail: 0.78
        case .gala: 0.94
        }
    }

    var professional: Bool { [.relaxedOffice, .conservativeOffice, .businessCasual, .businessFormal, .interview].contains(self) }
}

enum FashionActivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case longWalk, commute, office, dinner, ceremony, travel

    var id: Self { self }

    var title: String {
        switch self {
        case .longWalk: "Mult mers pe jos"
        case .commute: "Navetă"
        case .office: "Lucru la birou"
        case .dinner: "Cină"
        case .ceremony: "Ceremonie"
        case .travel: "Călătorie"
        }
    }

    var neuralValue: String { self == .longWalk ? "walking" : rawValue }
}

enum FashionStylingGoal: String, Codable, CaseIterable, Identifiable, Sendable {
    case simple = "restrained_focal_point"
    case expressive = "intentional_contrast"
    case definedWaist = "defined_waist"

    var id: Self { self }

    var title: String {
        switch self {
        case .simple: "Accente și contraste discrete"
        case .expressive: "Contraste intenționate"
        case .definedWaist: "Talie evidențiată"
        }
    }
}

struct FashionConditions: Codable, Equatable, Sendable {
    enum TemperatureSource: String, Sendable { case measuredInput, category, appleWeather, unspecified }
    var seasonOverride: WearSeason?
    var allSeasons = false
    var temperature: FashionTemperature?
    var rain = false
    var exposure: FashionExposure = .mixed
    var dressCode: FashionDressCode?
    var strictDressCode = false
    var strictSeason: Bool?
    var temperatureCelsius: Int?
    var weatherAppliedOn: CalendarDay?
    var weatherRainAppliedOn: CalendarDay?
    var warmthPreference: FashionWarmthPreference?
    // Explicit direction for this recommendation, not inferred permanent taste.
    var styleDirection: FashionStyle? = nil
    var activity: FashionActivity? = nil
    var outdoorMinutes: Int? = nil
    var stylingGoal: FashionStylingGoal? = nil
    var wantsAdditionalLayer: Bool? = nil
    var wantsOversizedVolume: Bool? = nil
    var asksForMoreCoverage: Bool? = nil

    var currentTemperature: Double? {
        if let temperatureCelsius, (-55...60).contains(temperatureCelsius) { return Double(temperatureCelsius) }
        return temperature?.celsius
    }

    var temperatureSource: TemperatureSource {
        if let temperatureCelsius, (-55...60).contains(temperatureCelsius) { return .measuredInput }
        if weatherAppliedOn != nil && temperature != nil { return .appleWeather }
        return temperature == nil ? .unspecified : .category
    }

    var needsWalkingComfort: Bool { [.longWalk, .travel].contains(activity) }
}

struct RecommendationContext: Codable, Equatable, Sendable {
    let day: CalendarDay
    var timeZoneID = TimeZone.current.identifier
    var occasion: Occasion?
    var conditions = FashionConditions()

    init(day: CalendarDay, timeZoneID: String = TimeZone.current.identifier, occasion: Occasion? = nil,
         conditions: FashionConditions = FashionConditions()) {
        self.day = day
        self.timeZoneID = timeZoneID
        self.occasion = occasion
        self.conditions = conditions
        if let sourceDay = conditions.weatherAppliedOn, sourceDay != day {
            self.conditions.weatherAppliedOn = nil
            self.conditions.temperature = nil
        }
        if let sourceDay = conditions.weatherRainAppliedOn, sourceDay != day {
            self.conditions.weatherRainAppliedOn = nil
            self.conditions.rain = false
        }
    }

    var season: WearSeason? { conditions.allSeasons ? nil : conditions.seasonOverride ?? day.season }
    var requiredSeason: WearSeason? { conditions.strictSeason == true ? season : nil }

    var effectiveTemperature: Double? {
        conditions.currentTemperature.map { $0 + (conditions.warmthPreference?.temperatureAdjustment ?? 0) }
    }

    var targetFormality: Double? {
        if let dressCode = conditions.dressCode { return dressCode.formality }
        switch occasion {
        case .office: return FashionDressCode.smartCasual.formality
        case .errands, .vacation: return FashionDressCode.casual.formality
        case .goingOut: return 0.58
        case .event: return FashionDressCode.event.formality
        case nil: return nil
        }
    }
}

extension Garment {
    var fashionSubtype: FashionSubtype? {
        if let chosen = fashionAttributes?.subtype, FashionSubtype.options(for: category).contains(chosen) { return chosen }
        if UnifiedRuntime.enabled, let ontology = resolvedOntology, ontology.typeSource?.isVerified == true,
           let canonical = ontology.typeID.flatMap({ CanonicalGarmentTaxonomy.shared?.type(id: $0) }),
           let subtype = canonical.legacySubtype, FashionSubtype.options(for: category).contains(subtype) { return subtype }
        return FashionSubtype.infer(name: name, category: category)
    }

    var fashionRole: FashionRole { fashionRole(subtype: fashionSubtype) }

    func fashionRole(subtype: FashionSubtype?) -> FashionRole {
        PFIETaxonomyBridge.primary(self, legacy: legacyFashionRole(subtype: subtype))
    }

    private func legacyFashionRole(subtype: FashionSubtype?) -> FashionRole {
        if let subtype {
            if subtype == .cardigan && category.outfitCategory == .top && fashionAttributes?.subtype == nil { return .top }
            return subtype.definition.role
        }
        switch category.outfitCategory {
        case .bottom: return .bottom
        case .dress: return .onePiece
        case .shoes: return .footwear
        case .layer: return category == .outerwear ? .outerwear : .midLayer
        case .accessory: return .accessory
        case .unknown: return .unknown
        default: return .top
        }
    }

    var suggestedSeasons: Set<WearSeason> { suggestedSeasons(subtype: fashionSubtype) }

    private func suggestedSeasons(subtype: FashionSubtype?) -> Set<WearSeason> {
        if let subtype, subtype.definition.seasonHint != WearSeason.all {
            return subtype.definition.seasonHint
        }
        if category == .sweaters || category == .outerwear { return [.spring, .autumn, .winter] }
        return WearSeason.all
    }

    var wearableSeasons: Set<WearSeason> { seasonProfile(subtype: fashionSubtype) }

    func seasonProfile(subtype: FashionSubtype?) -> Set<WearSeason> {
        if let seasons, !seasons.isEmpty { return seasons }
        return suggestedSeasons(subtype: subtype)
    }

    var seasonLabel: String { WearSeason.label(for: wearableSeasons) }
}


/// Presentation policy for manual choices. Preserve the engine's existing order
/// within each group. Explicit season overrides remain possible only for options
/// already allowed by the recommendation engine's hard eligibility constraints.
struct SeasonalReplacementChoices {
    let suitable: [Garment]
    let otherSeason: [Garment]

    init(_ candidates: [Garment], season: WearSeason?) {
        guard let season else {
            suitable = candidates
            otherSeason = []
            return
        }
        suitable = candidates.filter { $0.wearableSeasons.contains(season) }
        otherSeason = candidates.filter { !$0.wearableSeasons.contains(season) }
    }
}

/// Boundary from canonical Wardrobe vocabulary into PFIE. The canonical ID is
/// not inferred from freeform names here and never changes the legacy subtype.
enum PFIETaxonomyBridge {
    private static let ordinary: [String: FashionRole] = [
        "primary_top": .top, "lower_body": .bottom, "one_piece": .onePiece,
        "footwear": .footwear, "mid_layer": .midLayer, "structured_mid_layer": .midLayer,
        "outerwear": .outerwear, "functional_accessory": .accessory, "decorative_accessory": .accessory
    ]

    static func supportedRoles(forCanonicalType id: String) -> [FashionRole] {
        CanonicalGarmentTaxonomy.shared?.roles(for: id).compactMap { ordinary[$0.rawValue] } ?? []
    }

    private static func roleIDs(_ item: Garment) -> [String] {
        guard let id = item.resolvedOntology?.typeID,
              let registry = CanonicalGarmentTaxonomy.shared else { return [] }
        return registry.roles(for: id).map(\.rawValue)
    }

    private static func isVerified(_ evidence: OntologyAttributeEvidence) -> Bool {
        evidence.source == .userConfirmed || evidence.source == .measured
    }

    static func fact(_ key: String, on item: Garment) -> OntologyAttributeEvidence? {
        // Legacy migration does not make a visual hypothesis a verified fact.
        guard let e = item.ontology?.attributes[key], isVerified(e),
              let typeID = item.resolvedOntology?.typeID else { return nil }
        return CanonicalGarmentTaxonomy.shared?.validatedAttribute(id: key, evidence: e, for: typeID)
    }

    private enum FamilyRole: Sendable {
        case ordinary(FashionRole)
        case excluded
        case unresolved
    }

    /// Cache dispositions from the bundled catalog; family evidence does not
    /// imply a type, nor does it grant any optional/secondary role.
    private static let familyRoles: [String: FamilyRole] = {
        guard let registry = CanonicalGarmentTaxonomy.shared else { return [:] }
        return Dictionary(uniqueKeysWithValues: registry.families.map { family in
            let members = registry.types(inFamily: family.id)
            guard !members.isEmpty else { return (family.id, .unresolved) }
            let decisions: [FamilyRole] = members.map { type in
                let roles = registry.roles(for: type.id).map(\.rawValue)
                if type.restricted || roles.contains("restricted") || roles.contains("reference_only") { return .excluded }
                guard let primary = roles.compactMap({ ordinary[$0] }).first else { return .unresolved }
                return .ordinary(primary)
            }
            if decisions.allSatisfy({ if case .excluded = $0 { return true }; return false }) {
                return (family.id, .excluded)
            }
            if case let .ordinary(first) = decisions[0],
               decisions.allSatisfy({ if case let .ordinary(role) = $0 { return role == first }; return false }) {
                return (family.id, .ordinary(first))
            }
            return (family.id, .unresolved)
        })
    }()

    static func verifiedFamilyID(_ item: Garment) -> String? {
        guard let stored = item.ontology, stored.familyID != nil || stored.typeID != nil,
              let resolved = item.resolvedOntology,
              resolved.familySource == .userConfirmed || resolved.familySource == .measured else { return nil }
        return resolved.familyID
    }

    private static func familyRole(_ item: Garment) -> FamilyRole {
        guard let id = verifiedFamilyID(item) else { return .unresolved }
        return familyRoles[id] ?? .unresolved
    }

    static func excludedFromOrdinaryOutfits(_ item: Garment) -> Bool {
        guard let ontology = item.ontology, ontology.typeID != nil || ontology.familyID != nil else { return false }
        // An explicitly stored specialist/reference type remains excluded
        // regardless of provenance. For family-only data every member must
        // be excluded, and the family itself must be verified.
        if ontology.typeID != nil,
           roleIDs(item).contains(where: { $0 == "restricted" || $0 == "reference_only" }) { return true }
        if case .excluded = familyRole(item) { return true }
        return false
    }

    static func primary(_ item: Garment, legacy: FashionRole) -> FashionRole {
        guard let ontology = item.ontology, ontology.typeID != nil || ontology.familyID != nil else { return legacy }
        if excludedFromOrdinaryOutfits(item) { return .unknown }
        // Neither projected identities nor absent/unknown family evidence
        // replace an explicitly saved legacy subtype.
        guard item.fashionAttributes?.subtype == nil else { return legacy }
        if ontology.typeID != nil, let source = item.resolvedOntology?.typeSource,
           source == .userConfirmed || source == .measured,
           let primary = roleIDs(item).compactMap({ ordinary[$0] }).first { return primary }
        if case let .ordinary(primary) = familyRole(item) { return primary }
        return legacy
    }

    static func layerInput(_ piece: FashionPiece) -> PFIETaxonomyLayerPlanner.Item {
        let item = piece.garment
        guard !excludedFromOrdinaryOutfits(item) else {
            return .init(id: item.id, roles: [], cannotFitUnderlyingLayer: false)
        }
        let role = piece.role
        // The ordinary result may use a manually set legacy role. Preserve it;
        // allow a second role only when the relevant construction is explicit.
        var roles: [FashionRole] = role == .unknown ? [] : [role]
        let opening = piece.intelligence.facts["opening"]?.value
        let closure = piece.intelligence.facts["closure"]?.value
        let layering = piece.intelligence.facts["layering_capacity"]?.value
        let front = opening == .choice("front")
        let canProposeOpen = front && (closure.map { [.choice("buttons"), .choice("zip"), .choice("open"), .choice("snap")].contains($0) } ?? false)
        let hasCapacity: Bool
        if case let .level(n)? = layering { hasCapacity = (1...3).contains(n) } else { hasCapacity = false }

        for candidate in roleIDs(item).compactMap({ ordinary[$0] }) where !roles.contains(candidate) {
            switch candidate {
            case .top:
                // A cardigan doesn't become a stand-alone top just because the
                // front can be zipped. Require known front + coverage.
                if front && closure == .choice("buttons"),
                   let level = piece.intelligence.level("coverage"),
                   (2...3).contains(level) { roles.append(candidate) }
            case .midLayer, .outerwear:
                if hasCapacity || canProposeOpen { roles.append(candidate) }
            default:
                break
            }
        }
        return .init(id: item.id, roles: roles, cannotFitUnderlyingLayer: layering == .level(0))
    }
}

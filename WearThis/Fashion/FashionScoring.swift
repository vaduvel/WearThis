import CryptoKit
import Foundation

enum FashionRules {
    static let version = 10 // Explicit styling direction shared by recommendation modules.
    static let beamWidth = 40
    static let poolLimit = 20
    static let completeLimit = 120
    static let operationsLimit = 2_500
    static let qualityFloor = 0.55

    static func clamp(_ value: Double) -> Double { max(0, min(1, value)) }
}

/// Shared read-only garment evidence. Do not copy model guesses into confirmed facts,
/// or treat a garment's photographed surface as its worn visible area.
struct GarmentIntelligence: Sendable {
    let canonicalType: String?
    let canonicalFamily: String?
    let facts: [String: OntologyAttributeEvidence]
    let visualEstimates: [String: OntologyAttributeEvidence]
    let conflictingFields: Set<String>
    let verifiedWarmth: Int?
    let estimatedWarmth: Int?
    let walkingComfort: Bool?
    let verifiedRainProtection: Bool?
    let verifiedShape: FashionSilhouette?
    let verifiedLength: FashionLength?
    let verifiedPattern: FashionPattern?
    let verifiedTexture: FashionTexture?
    let seasonalEvidence: Set<WearSeason>?
    let colors: OntologyColors?
    let label: GarmentLabelEvidence?
    let measuredPalette: [FashionSwatch]

    init(_ garment: Garment, profile: FashionImageProfile?) {
        let ontology = garment.resolvedOntology
        canonicalType = ontology?.typeSource?.isVerified == true ? ontology?.typeID : nil
        canonicalFamily = ontology?.familySource?.isVerified == true ? ontology?.familyID : nil
        var verifiedFacts = (ontology?.attributes ?? [:]).filter { $0.value.isVerified }
        var contradictions = ontology?.conflictingPhotoFields ?? []
        func reconciled<T: Equatable>(_ key: String, _ manual: T?, _ canonical: T?) -> T? {
            if let manual, let canonical, manual != canonical {
                contradictions.insert(key)
                verifiedFacts.removeValue(forKey: key)
                return nil
            }
            if let manual { return manual }
            return canonical
        }
        func confirmed(_ attribute: GarmentAttribute) -> Bool {
            guard let evidence = garment.attributeProvenance?[attribute] else { return true }
            return evidence.source == .userEdited || (evidence.source == .userConfirmed &&
                (evidence.original == nil || evidence.explicitlyReviewed == true))
        }
        func canonicalChoice(_ key: String) -> String? {
            guard case let .choice(value)? = verifiedFacts[key]?.value else { return nil }
            return value
        }
        // Reviewed composition is a distinct source from fabric appearance.
        // Project it into the canonical contract only for applicable identities.
        if let label = garment.labelEvidence, !label.fibers.isEmpty,
           let type = ontology?.typeID, let registry = CanonicalGarmentTaxonomy.shared {
            let fromLabel = OntologyAttributeEvidence(value: .fiberBlend(label.fibers.map {
                .init(fiberID: $0.id, percentage: Double($0.percent))
            }), source: .userConfirmed)
            if let validated = registry.validatedAttribute(id: "fiber_composition", evidence: fromLabel, for: type) {
                if let existing = verifiedFacts["fiber_composition"] {
                    if case let .fiberBlend(old) = existing.value, case let .fiberBlend(new) = validated.value,
                       old.sorted(by: { $0.fiberID < $1.fiberID }) != new.sorted(by: { $0.fiberID < $1.fiberID }) {
                        verifiedFacts.removeValue(forKey: "fiber_composition")
                        contradictions.insert("fiber_composition")
                    }
                } else { verifiedFacts["fiber_composition"] = validated }
            }
        }
        let legacyWarmth = garment.fashionAttributes?.warmth.flatMap { (0...3).contains($0) ? $0 : nil }
        let manuallyKnown = confirmed(.warmth) ? legacyWarmth : nil
        let canonicalWarmth: Int?
        if case let .level(value)? = verifiedFacts["warmth"]?.value { canonicalWarmth = value }
        else { canonicalWarmth = nil }
        verifiedWarmth = reconciled("warmth", manuallyKnown, canonicalWarmth)
        estimatedWarmth = contradictions.contains("warmth") ? nil : legacyWarmth ?? garment.fashionSubtype?.definition.warmth
        let canonicalRain: Bool?
        if case let .level(value)? = verifiedFacts["rain_protection"]?.value, value != 1 { canonicalRain = value >= 2 }
        else { canonicalRain = nil }
        verifiedRainProtection = reconciled("rain_protection", confirmed(.rainSuitable) ? garment.fashionAttributes?.rainSuitable : nil, canonicalRain)
        walkingComfort = garment.fashionAttributes?.walkingComfort
        let legacyShape = (confirmed(.silhouette) ? garment.fashionAttributes?.silhouette : nil)
            ?? (confirmed(.fit) ? FashionSilhouette.confirmed(by: garment.fashionAttributes?.fit) : nil)
        let canonicalShape = canonicalChoice("silhouette").flatMap(FashionSilhouette.init(rawValue:))
            ?? FashionSilhouette.confirmed(by: canonicalChoice("fit"))
        verifiedShape = reconciled("silhouette", legacyShape, canonicalShape)
        verifiedLength = reconciled("length", confirmed(.length) ? garment.fashionAttributes?.length : nil,
                                    canonicalChoice("length").flatMap(FashionLength.init(rawValue:)))
        verifiedPattern = reconciled("pattern", confirmed(.pattern) ? garment.fashionAttributes?.pattern : nil,
                                     canonicalChoice("pattern").flatMap(FashionPattern.init(rawValue:)))
        let surface = canonicalChoice("surface_texture")
        let canonicalTexture = surface == "glossy" ? FashionTexture.sheen : surface.flatMap(FashionTexture.init(rawValue:))
        verifiedTexture = reconciled("surface_texture", confirmed(.texture) ? garment.fashionAttributes?.texture : nil, canonicalTexture)
        let seasons = garment.seasonProfile(subtype: garment.fashionSubtype)
        seasonalEvidence = (garment.seasons?.isEmpty == false || seasons != WearSeason.all) ? seasons : nil
        facts = verifiedFacts.filter { !contradictions.contains($0.key) }
        visualEstimates = (ontology?.attributes ?? [:]).filter { $0.value.source.isPhotoEstimate && !contradictions.contains($0.key) }
        conflictingFields = contradictions
        if let source = ontology?.colors {
            let verified = OntologyColors(primary: source.primary.flatMap { $0.source.isVerified ? $0 : nil },
                secondary: source.secondary.filter { $0.source.isVerified },
                accent: source.accent.filter { $0.source.isVerified },
                pattern: source.pattern.filter { $0.source.isVerified })
            colors = verified
        } else { colors = nil }
        label = garment.labelEvidence
        measuredPalette = FashionColor.acceptedMeasuredPalette(for: garment, profile: profile)
    }

    func choice(_ key: String) -> String? {
        guard case let .choice(value)? = facts[key]?.value else { return nil }
        return value
    }

    func level(_ key: String) -> Int? {
        guard case let .level(value)? = facts[key]?.value else { return nil }
        return value
    }

    func visualChoice(_ key: String) -> String? {
        guard case let .choice(value)? = visualEstimates[key]?.value else { return nil }
        return value
    }

    /// When both representations exist but disagree, do not assert either
    /// value as a resolved styling fact. Preserve both stored sources.
    static func reconcile<T: Equatable>(_ legacy: T?, _ canonical: T?) -> T? {
        if let legacy, let canonical, legacy != canonical { return nil }
        return legacy ?? canonical
    }
}

struct FashionPiece: Sendable {
    let intelligence: GarmentIntelligence
    let garment: Garment
    let role: FashionRole
    let subtype: FashionSubtype?
    let seasons: Set<WearSeason>
    let formality: Double?
    let warmth: Int?
    let styles: Set<FashionStyle>
    let pattern: FashionPattern?
    let material: FashionMaterial?
    let silhouette: FashionSilhouette?
    let length: FashionLength?
    let texture: FashionTexture?
    let palette: [FashionSwatch]
    let paletteVerified: Bool

    var id: UUID { garment.id }

    init(_ garment: Garment, profile: FashionImageProfile? = nil) {
        self.garment = garment
        let evidence = GarmentIntelligence(garment, profile: profile)
        intelligence = evidence
        let subtype = garment.fashionSubtype
        self.subtype = subtype
        let definition = subtype?.definition
        role = garment.fashionRole(subtype: subtype)
        seasons = garment.seasonProfile(subtype: subtype)
        if let confirmed = garment.fashionAttributes?.formality {
            formality = confirmed.value
        } else {
            switch garment.style {
            case .casual: formality = 0.22
            case .formal: formality = 0.85
            case .versatile: formality = definition?.formality
            }
        }
        warmth = evidence.verifiedWarmth ?? evidence.estimatedWarmth
        if let chosenStyles = garment.fashionAttributes?.styles {
            styles = chosenStyles
        } else if garment.style != .versatile {
            styles = garment.style == .casual ? [.casual] : [.formal]
        } else {
            styles = definition?.styles ?? []
        }
        pattern = evidence.conflictingFields.contains("pattern") ? nil : evidence.verifiedPattern
            ?? garment.fashionAttributes?.pattern ?? evidence.visualChoice("pattern").flatMap(FashionPattern.init(rawValue:))
        // Fabric construction and fiber composition are distinct. Only exact
        // legacy-compatible fabrics are projected; a blend is never guessed.
        let fabric = evidence.choice("fabric")
        let canonicalMaterial = (fabric == "denim" || fabric == "satin" || fabric == "knit")
            ? FashionMaterial.confirmed(by: fabric) : nil
        let materialDescription = garment.fashionAttributes?.material
        let materialEvidence = garment.attributeProvenance?[.material]
        let apparentMaterial = materialEvidence.map {
            $0.source != .userEdited && $0.explicitlyReviewed != true && $0.original != nil
        } ?? false
        let legacyMaterial = apparentMaterial ? nil : FashionMaterial.confirmed(by: materialDescription)
        let material = GarmentIntelligence.reconcile(legacyMaterial, canonicalMaterial)
        self.material = material
        silhouette = evidence.conflictingFields.contains("silhouette") ? nil : evidence.verifiedShape
            ?? garment.fashionAttributes?.silhouette ?? FashionSilhouette.confirmed(by: garment.fashionAttributes?.fit)
            ?? evidence.visualChoice("silhouette").flatMap(FashionSilhouette.init(rawValue:))
        length = evidence.conflictingFields.contains("length") ? nil : evidence.verifiedLength
            ?? garment.fashionAttributes?.length ?? evidence.visualChoice("length").flatMap(FashionLength.init(rawValue:))
        let visibleTexture = evidence.visualChoice("surface_texture").flatMap {
            $0 == "glossy" ? .sheen : FashionTexture(rawValue: $0)
        } ?? (apparentMaterial && materialDescription == "knit" ? .knit : nil)
        texture = evidence.conflictingFields.contains("surface_texture") ? nil : evidence.verifiedTexture
            ?? garment.fashionAttributes?.texture ?? material?.texture ?? visibleTexture
        let knownColor = FashionColor.resolvedPalette(for: garment, profile: profile)
        if !knownColor.isEmpty {
            palette = knownColor
            paletteVerified = true
        } else if let profile, profile.photoID == garment.photoID, profile.schemaVersion == FashionImageProfile.version {
            palette = profile.palette
            paletteVerified = profile.status == .ready
        } else {
            palette = []
            paletteVerified = false
        }
    }

    func withRole(_ role: FashionRole) -> FashionPiece { FashionPiece(copying: self, role: role) }

    private init(copying item: FashionPiece, role: FashionRole) {
        garment = item.garment
        intelligence = item.intelligence
        self.role = role
        subtype = item.subtype
        seasons = item.seasons
        formality = item.formality
        warmth = item.warmth
        styles = item.styles
        pattern = item.pattern
        material = item.material
        silhouette = item.silhouette
        length = item.length
        texture = item.texture
        palette = item.palette
        paletteVerified = item.paletteVerified
    }

    func isSeasonal(_ season: WearSeason?) -> Bool {
        season.map(seasons.contains) ?? true
    }
}

struct FashionQuality: Equatable, Sendable {
    let style: Double
    let color: Double
    let occasion: Double?
    let weather: Double?
    let layering: Double
    let coverage: Double
    let complementarity: FashionCompatibility.Evidence

    var aestheticScore: Double {
        FashionRules.clamp((0.28 * style + 0.25 * color + 0.10 * layering) / 0.63)
    }

    var score: Double {
        var weighted = 0.28 * style + 0.25 * color + 0.10 * layering
        var weight = 0.63
        if let occasion {
            weighted += 0.22 * occasion
            weight += 0.22
        }
        if let weather {
            weighted += 0.15 * weather
            weight += 0.15
        }
        return FashionRules.clamp(weighted / weight)
    }
}

enum FashionReason: Equatable, Sendable {
    case styling(String)
    case stylingCompromise(String)
    case seasonal(WearSeason)
    case includesOtherSeason
    case coordinatedColors
    case suitableFormality
    case addedLayer
    case unknownWeatherAttributes
    case unknownDressCodeAttributes
    case missingColdLayer
    case limitedMatch
    case personalPreference
    case personalConditions
    case retainedSelection
    case suitableTemperature
    case suitableRain
    case missingRainLayer
    case complementaryRoles
    case balancedProportions
    case coordinatedMaterials

    var title: String {
        switch self {
        case .styling(let text), .stylingCompromise(let text): text
        case .seasonal(let season): "Piese potrivite pentru sezonul ales (\(season.title.lowercased()))."
        case .includesOtherSeason: "Ținuta include piese din alt sezon."
        case .coordinatedColors: "Culorile cunoscute ale pieselor se potrivesc între ele."
        case .suitableFormality: "Piesele cu stil identificat se potrivesc ocaziei."
        case .addedLayer: "Include un strat suplimentar pentru condițiile alese."
        case .unknownWeatherAttributes: "Unele piese au date incomplete despre grosime sau ploaie."
        case .unknownDressCodeAttributes: "Pentru unele piese, stilul necesar codului vestimentar e necunoscut."
        case .missingColdLayer: "Verifică dacă ai nevoie de o geacă sau de încă un strat."
        case .limitedMatch: "Este cea mai apropiată combinație dintre opțiunile disponibile."
        case .personalPreference: "Ține cont de alegerile tale anterioare."
        case .personalConditions: "Ține cont de feedbackul tău în condiții similare."
        case .retainedSelection: "Include piesele pe care ai ales să le păstrezi."
        case .suitableTemperature: "Grosimea pieselor se potrivește temperaturii alese."
        case .suitableRain: "Geaca și încălțămintea sunt marcate ca potrivite pentru ploaie."
        case .missingRainLayer: "Verifică dacă ai nevoie de o geacă pentru ploaie."
        case .complementaryRoles: "Tipurile de piese se completează pentru această combinație."
        case .balancedProportions: "Croielile înregistrate echilibrează volumele pieselor."
        case .coordinatedMaterials: "Materialele sau texturile cunoscute se potrivesc."
        }
    }
}

struct FashionRotation: Sendable {
    let lastItems: [UUID: CalendarDay]
    let lastOutfits: [Set<UUID>: CalendarDay]
    let context: RecommendationContext
    let recentlySuggested: Set<Set<UUID>>

    init(records: [WearRecord], context: RecommendationContext, avoiding: [Outfit]) {
        self.context = context
        var items: [UUID: CalendarDay] = [:]
        var outfits: [Set<UUID>: CalendarDay] = [:]
        for record in records where record.day < context.day {
            let ids = record.outfit.pieces
            if outfits[ids].map({ $0 < record.day }) ?? true { outfits[ids] = record.day }
            for id in ids where items[id].map({ $0 < record.day }) ?? true { items[id] = record.day }
        }
        lastItems = items
        lastOutfits = outfits
        recentlySuggested = Set(avoiding.suffix(7).map(\.pieces))
    }

    private func age(_ previous: CalendarDay) -> Int {
        let zone = TimeZone(identifier: context.timeZoneID) ?? .autoupdatingCurrent
        return context.day.daysSince(previous, in: zone)
    }

    private func recency(_ previous: CalendarDay?) -> Double {
        guard let previous else { return lastOutfits.count >= 5 ? 0.80 : 0.70 }
        return FashionRules.clamp(Double(age(previous)) / 14)
    }

    func itemRecency(_ id: UUID) -> Double { recency(lastItems[id]) }

    func score(_ ids: Set<UUID>) -> Double {
        guard !ids.isEmpty else { return 0.70 }
        let average = ids.sorted { $0.uuidString < $1.uuidString }
            .reduce(0.0) { $0 + itemRecency($1) } / Double(ids.count)
        return 0.70 * average + 0.30 * recency(lastOutfits[ids])
    }

    func penalty(_ ids: Set<UUID>) -> Double {
        if let previous = lastOutfits[ids], age(previous) < 3 { return 0.08 }
        return recentlySuggested.contains(ids) ? 0.04 : 0
    }
}

enum FashionScoring {
    static func seasonalPenalty(_ pieces: [FashionPiece], context: RecommendationContext) -> Double {
        guard let season = context.season else { return 0 }
        let weight = context.effectiveTemperature != nil || context.conditions.exposure == .indoor ? 0.025 : 0.10
        let mismatch = pieces.filter { !$0.isSeasonal(season) }
            .reduce(0.0) { $0 + ($1.role.isCore ? 1 : 0.35) }
        return min(0.24, weight * mismatch)
    }

    /// One shared soft style-direction affinity. Unknown evidence does not
    /// imply mismatch; no hard constraint is changed by a styling direction.
    static func directionAffinity(_ pieces: [FashionPiece], context: RecommendationContext) -> Double? {
        guard let direction = context.conditions.styleDirection else { return nil }
        let known = pieces.filter { $0.role.isCore }.compactMap { piece in
            FashionCompatibility.styleAffinity(piece.styles, [direction])
        }
        guard !known.isEmpty else { return nil }
        return known.reduce(0, +) / Double(known.count)
    }

    static func quality(_ pieces: [FashionPiece], context: RecommendationContext, wholeOutfitColor: Bool = false) -> FashionQuality {
        var styleSum = 0.0
        var stylePairs = 0
        var coherence = 0.0
        var formalityPairs = 0
        var colorSum = 0.0
        var colorWeight = 0.0
        var coreCoherence: [Double] = []
        var connectedCore = Set<UUID>()
        var interactionSum = 0.0
        var interactionWeight = 0.0
        var patterns = 0.0
        var interaction = FashionCompatibility.Evidence()
        for (index, first) in pieces.enumerated() {
            for second in pieces.dropFirst(index + 1) {
                let accent = first.role == .accessory || second.role == .accessory
                if !accent {
                    if let affinity = FashionCompatibility.styleAffinity(first.styles, second.styles) {
                        styleSum += affinity
                        stylePairs += 1
                    }
                    if let a = first.formality, let b = second.formality {
                        coherence += 1 - abs(a - b)
                        formalityPairs += 1
                    }
                }
                let relation = FashionCompatibility.pair(first, second, context: context)
                if first.role.isCore && second.role.isCore,
                   let observed = relation.score ?? FashionCompatibility.styleAffinity(first.styles, second.styles) {
                    coreCoherence.append(observed)
                    connectedCore.formUnion([first.id, second.id])
                }
                if let score = relation.score {
                    let weight = accent ? 0.25 : 1.0
                    interactionSum += weight * score
                    interactionWeight += weight
                    interaction.complementaryRoles = interaction.complementaryRoles || (!accent && relation.complementaryRoles)
                    interaction.balancedProportions = interaction.balancedProportions || relation.balancedProportions
                    interaction.coordinatedMaterials = interaction.coordinatedMaterials || relation.coordinatedMaterials
                }
                patterns += FashionCompatibility.patternPenalty(first, second)
                if let harmony = FashionColor.outfitHarmony(first.palette, second.palette, accent: accent) {
                    let weight = paletteWeight(first.role, second.role)
                    let reliability = first.paletteVerified && second.paletteVerified ? 1.0 : 0.65
                    colorSum += weight * (0.60 + reliability * (harmony - 0.60))
                    colorWeight += weight
                }
            }
        }
        let affinity = stylePairs == 0 ? 0.60 : styleSum / Double(stylePairs)
        let formalityCoherence = formalityPairs == 0 ? 0.60 : coherence / Double(formalityPairs)
        interaction.score = interactionWeight > 0 ? interactionSum / interactionWeight : nil
        if !coreCoherence.isEmpty && pieces.filter(\.role.isCore).allSatisfy({ connectedCore.contains($0.id) }) {
            interaction.coreCoherence = coreCoherence.reduce(0, +) / Double(coreCoherence.count)
        }
        let originalStyle = 0.65 * affinity + 0.35 * formalityCoherence
        let coherenceStyle = FashionRules.clamp(0.67 * originalStyle + 0.33 * (interaction.score ?? originalStyle) - min(0.18, patterns))
        let style = directionAffinity(pieces, context: context).map { 0.75 * coherenceStyle + 0.25 * $0 } ?? coherenceStyle
        let pairColor = colorWeight == 0 ? 0.60 : colorSum / colorWeight
        let color = wholeOutfitColor ? FashionColor.ensembleHarmony(pieces, pairHarmony: pairColor) : pairColor
        let coverage = pieces.isEmpty ? 0 : pieces.reduce(0.0) { total, piece in
            let color = piece.palette.isEmpty ? 0 : (piece.paletteVerified ? 1.0 : 0.5)
            return total + color + (piece.formality == nil ? 0 : 1) + (piece.styles.isEmpty ? 0 : 1)
        } / Double(pieces.count * 3)
        return FashionQuality(
            style: style, color: color,
            occasion: context.targetFormality.map { occasionFit(pieces, target: $0) },
            weather: wholeOutfitColor ? nil : weatherFit(pieces, context: context),
            layering: layeringFit(pieces, context: context),
            coverage: coverage, complementarity: interaction
        )
    }

    static func reasons(_ pieces: [FashionPiece], quality: FashionQuality, context: RecommendationContext) -> [FashionReason] {
        var reasons: [FashionReason] = []
        let outside = context.conditions.exposure != .indoor
        let rain = outside && context.conditions.rain
        let outerwear = pieces.first { $0.role == .outerwear }
        let shoes = pieces.first { $0.role == .footwear }
        if rain && outerwear?.garment.fashionAttributes?.rainSuitable != true {
            reasons.append(.missingRainLayer)
        } else if rain && shoes?.garment.fashionAttributes?.rainSuitable == true {
            reasons.append(.suitableRain)
        }
        if outside && (context.effectiveTemperature ?? 22) < 12,
           !pieces.contains(where: { $0.role == .outerwear || $0.role == .midLayer }) {
            reasons.append(.missingColdLayer)
        }
        if let season = context.season {
            reasons.append(pieces.allSatisfy { $0.isSeasonal(season) } ? .seasonal(season) : .includesOtherSeason)
        }
        if outside, context.effectiveTemperature != nil, let weather = quality.weather, weather >= 0.84 {
            reasons.append(.suitableTemperature)
        }
        if pieces.filter({ !$0.palette.isEmpty && $0.paletteVerified }).count >= 2 && quality.color >= 0.77 {
            reasons.append(.coordinatedColors)
        }
        if (quality.occasion ?? 0) >= 0.77 { reasons.append(.suitableFormality) }
        if quality.complementarity.balancedProportions { reasons.append(.balancedProportions) }
        if quality.complementarity.complementaryRoles && (quality.complementarity.score ?? 0) >= 0.75 {
            reasons.append(.complementaryRoles)
        }
        if quality.complementarity.coordinatedMaterials { reasons.append(.coordinatedMaterials) }
        if context.conditions.strictDressCode && pieces.contains(where: { $0.role.isCore && $0.formality == nil }) {
            reasons.append(.unknownDressCodeAttributes)
        }
        if needsLayers(context) && pieces.contains(where: { $0.role == .outerwear || $0.role == .midLayer }) {
            reasons.append(.addedLayer)
        }
        if outside && (rain || (context.effectiveTemperature ?? 22) < 12)
            && pieces.contains(where: { $0.role == .footwear || $0.role == .outerwear })
            && pieces.filter({ $0.role == .footwear || $0.role == .outerwear }).contains(where: {
                rain ? $0.garment.fashionAttributes?.rainSuitable == nil : $0.warmth == nil
            }) {
            reasons.append(.unknownWeatherAttributes)
        }
        return reasons
    }

    static func similarity(_ first: Set<FashionStyle>, _ second: Set<FashionStyle>) -> Double? {
        guard !first.isEmpty, !second.isEmpty else { return nil }
        return Double(first.intersection(second).count) / sqrt(Double(first.count * second.count))
    }

    private static func paletteWeight(_ first: FashionRole, _ second: FashionRole) -> Double {
        if first == .accessory || second == .accessory { return 0.35 }
        let roles: Set<FashionRole> = [first, second]
        return roles == [.top, .bottom] || roles == [.onePiece, .footwear] ? 1.5 : 1
    }

    private static func occasionFit(_ pieces: [FashionPiece], target: Double) -> Double {
        var sum = 0.0
        var weight = 0.0
        for piece in pieces {
            guard let formality = piece.formality else { continue }
            let value = piece.role == .accessory ? 0.25 : (piece.role.isCore ? 1 : 0.65)
            sum += FashionRules.clamp(1 - abs(formality - target) / 0.75) * value
            weight += value
        }
        return weight == 0 ? 0.60 : sum / weight
    }

    private static func weatherFit(_ pieces: [FashionPiece], context: RecommendationContext) -> Double? {
        guard context.conditions.exposure != .indoor else { return nil }
        let warmth = pieces.filter { $0.role != .footwear && $0.role != .accessory }
        let known = warmth.compactMap(\.warmth)
        guard let temperature = context.effectiveTemperature else {
            return context.conditions.rain ? rainFit(pieces) : nil
        }
        let target = thermalWarmthRange(temperature)
        let sum = known.reduce(0, +)
        let distance = max(0, target.lowerBound - sum, sum - target.upperBound)
        let score = known.count * 2 <= warmth.count ? 0.60 : FashionRules.clamp(1 - Double(distance) / 4)
        if context.conditions.rain { return 0.70 * score + 0.30 * rainFit(pieces) }
        return score
    }

    static func thermalWarmthRange(_ temperature: Double) -> ClosedRange<Int> {
        switch temperature {
        case 28...: 1...2
        case 20..<28: 1...3
        case 12..<20: 2...4
        case 5..<12: 3...6
        default: 5...8
        }
    }

    private static func rainFit(_ pieces: [FashionPiece]) -> Double {
        let exposed = pieces.filter { $0.role == .footwear || $0.role == .outerwear }
        if exposed.contains(where: { $0.garment.fashionAttributes?.rainSuitable == false }) { return 0.50 }
        let protected = exposed.filter { $0.garment.fashionAttributes?.rainSuitable == true }.count
        switch protected {
        case 2...: return 0.95
        case 1: return 0.75
        default: return 0.60
        }
    }

    private static func needsLayers(_ context: RecommendationContext) -> Bool {
        guard context.conditions.exposure != .indoor else { return false }
        if let temperature = context.effectiveTemperature { return temperature < 20 }
        return context.season == .winter
    }

    private static func layeringFit(_ pieces: [FashionPiece], context: RecommendationContext) -> Double {
        let layers = pieces.filter { $0.role == .midLayer || $0.role == .outerwear }
        let adjustment = FashionCompatibility.layeringAdjustment(pieces)
        if layers.count == 2 && layers.allSatisfy({ ($0.warmth ?? 0) >= 3 }) { return FashionRules.clamp(0.55 + adjustment) }
        if layers.isEmpty { return needsLayers(context) ? 0.73 : 1 }
        if needsLayers(context) {
            return FashionRules.clamp((layers.contains(where: { $0.warmth != nil }) ? 0.97 : 0.78) + adjustment)
        }
        return FashionRules.clamp((layers.contains(where: { $0.warmth == nil }) ? 0.75 : 0.95) + adjustment)
    }
}

extension Outfit {
    /// Explicit feedback distinguishes styling variants while exposure caps and
    /// wear counts keep the historical garment-set signature.
    var feedbackSignature: String {
        guard !activeWearStyles.isEmpty || !(layering ?? []).isEmpty else { return fashionSignature }
        let digest = SHA256.hash(data: Data(stylingIdentity.utf8)).map { String(format: "%02x", $0) }.joined()
        return fashionSignature + ":" + digest
    }

    var fashionSignature: String {
        let key = pieces.map(\.uuidString).sorted().joined(separator: "|")
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

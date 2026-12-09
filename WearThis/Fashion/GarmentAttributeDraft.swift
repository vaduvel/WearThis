import Foundation

enum GarmentAttribute: String, Codable, CaseIterable, Identifiable, Sendable {
    case name, category, subtype, color, secondaryColors, pattern, style, styles, formality
    case silhouette, fit, material, warmth, seasons, availability, rainSuitable, length, texture, size

    var id: Self { self }

    var title: String {
        switch self {
        case .name: "Denumire"
        case .category: "Categorie"
        case .subtype: "Tipul piesei"
        case .color: "Culoare principală"
        case .secondaryColors: "Culori secundare"
        case .pattern: "Imprimeu"
        case .style: "Stil general"
        case .styles: "Stiluri"
        case .formality: "Grad de eleganță"
        case .silhouette: "Siluetă"
        case .fit: "Croială"
        case .material: "Material"
        case .warmth: "Grosime"
        case .seasons: "Sezoane"
        case .availability: "Disponibilitate"
        case .rainSuitable: "Potrivită pentru ploaie"
        case .length: "Lungime"
        case .texture: "Textură"
        case .size: "Mărime"
        }
    }

}

enum GarmentAttributeSource: String, Codable, Sendable {
    case visionModel, colorAnalysis, ruleInference, localCorrectionModel, userConfirmed, userEdited

    var isUserValue: Bool { self == .userConfirmed || self == .userEdited }

    var label: String {
        switch self {
        case .visionModel, .colorAnalysis: "Din fotografie"
        case .ruleInference: "Sugestie din tipul piesei"
        case .localCorrectionModel: "Din fotografie și corecturile tale"
        case .userConfirmed: "Confirmat"
        case .userEdited: "Ales de tine"
        }
    }
}

struct GarmentAttributeProposal: Codable, Equatable, Sendable {
    let value: String
    let source: GarmentAttributeSource
    let photoRevision: UUID
    let modelVersion: String?
    var categoryScope: GarmentCategory?
    // No probability is persisted: prototype similarities are not calibrated.
}

struct GarmentAttributeRecord: Codable, Equatable, Sendable {
    var source: GarmentAttributeSource
    var updatedAt: Date
    var original: GarmentAttributeProposal?
}

extension Garment {
    func attributeValue(_ field: GarmentAttribute) -> String? {
        let detail = fashionAttributes ?? FashionAttributes()
        switch field {
        case .name: return name.isEmpty ? nil : name
        case .category: return category == .unknown ? nil : category.rawValue
        case .subtype: return detail.subtype?.rawValue
        case .color: return color == .other ? nil : color.rawValue
        case .secondaryColors: return Self.encode(detail.secondaryColors)
        case .pattern: return detail.pattern?.rawValue
        case .style: return style.rawValue
        case .styles: return Self.encode(detail.styles)
        case .formality: return detail.formality?.rawValue
        case .silhouette: return detail.silhouette?.rawValue
        case .fit: return detail.fit
        case .material: return detail.material
        case .warmth: return detail.warmth.map(String.init)
        case .seasons: return Self.encode(seasons)
        case .availability: return isAvailable ? "true" : "false"
        case .rainSuitable: return detail.rainSuitable.map(String.init)
        case .length: return detail.length?.rawValue
        case .texture: return detail.texture?.rawValue
        case .size: return detail.size
        }
    }

    mutating func setAttribute(_ field: GarmentAttribute, value: String?) {
        var detail = fashionAttributes ?? FashionAttributes()
        switch field {
        case .name: name = value ?? ""
        case .category: category = value.flatMap(GarmentCategory.init(rawValue:)) ?? .unknown
        case .subtype: detail.subtype = value.flatMap(FashionSubtype.init(rawValue:))
        case .color: color = value.flatMap(GarmentColor.init(rawValue:)) ?? .other
        case .secondaryColors: detail.secondaryColors = Self.decode(value)
        case .pattern: detail.pattern = value.flatMap(FashionPattern.init(rawValue:))
        case .style: style = value.flatMap(GarmentStyle.init(rawValue:)) ?? .versatile
        case .styles: detail.styles = Self.decode(value)
        case .formality: detail.formality = value.flatMap(FashionFormalityHint.init(rawValue:))
        case .silhouette: detail.silhouette = value.flatMap(FashionSilhouette.init(rawValue:))
        case .fit: detail.fit = value
        case .material: detail.material = value
        case .warmth: detail.warmth = value.flatMap(Int.init)
        case .seasons: seasons = Self.decode(value)
        case .availability: unavailable = value == "false" ? true : nil
        case .rainSuitable: detail.rainSuitable = value.flatMap(Bool.init)
        case .length: detail.length = value.flatMap(FashionLength.init(rawValue:))
        case .texture: detail.texture = value.flatMap(FashionTexture.init(rawValue:))
        case .size: detail.size = value
        }
        fashionAttributes = detail == FashionAttributes() ? nil : detail
    }

    static func encode<T: RawRepresentable>(_ values: Set<T>?) -> String? where T.RawValue == String {
        guard let values, !values.isEmpty else { return nil }
        return values.map(\.rawValue).sorted().joined(separator: ",")
    }

    private static func decode<T: RawRepresentable>(_ value: String?) -> Set<T>? where T.RawValue == String {
        value.map { Set($0.split(separator: ",").compactMap { T(rawValue: String($0)) }) }
    }
}

extension FashionSubtype {
    // Keep older wardrobe categories and PFIE scoring intact.
    static func importOptions(for category: GarmentCategory) -> [Self] {
        switch category {
        case .shirts: [.tee, .polo, .dressShirt, .blouse, .camisole, .bodysuit]
        case .sweaters: [.hoodie, .sweater, .cardigan]
        default: options(for: category)
        }
    }
}

struct GarmentAttributeDraft: Codable, Sendable {
    private(set) var garment: Garment
    private(set) var assessment: GarmentPhotoAssessment?
    private(set) var suggestions: [GarmentAttribute: GarmentAttributeProposal] = [:]
    private var protectedLegacy: Set<GarmentAttribute> = []
    private let existingGarment: Bool

    init(garment: Garment, existing: Bool = false) {
        self.garment = garment
        existingGarment = existing
        if existing {
            protectedLegacy = Set(GarmentAttribute.allCases.filter {
                garment.attributeProvenance?[$0] == nil && garment.attributeValue($0) != nil
            })
        }
    }

    /// Resume with the exact ranks, evidence and user choices, without duplicating
    /// the user's wardrobe-wide correction history into every pending row.
    func batchSnapshot() -> Self {
        var copy = self
        if copy.assessment?.usesBetaPipeline == true {
            copy.assessment?.history = GarmentCorrectionHistory()
        }
        return copy
    }

    var categoryAlternatives: [GarmentCategory] { assessment?.categories ?? [] }
    var subtypeAlternatives: [FashionSubtype] { assessment?.subtypes(for: garment.category) ?? [] }

    var betaReviewFields: Set<GarmentAttribute> {
        guard let assessment, assessment.usesBetaPipeline else { return [] }
        let category = garment.category == .unknown ? nil : garment.category
        var fields = assessment.betaReviewFields(for: category).filter { !protects($0) }
        if category == nil { fields.insert(.category) }
        if garment.attributeValue(.color) == nil { fields.insert(.color) }
        if let category, !FashionSubtype.importOptions(for: category).isEmpty,
           garment.attributeValue(.subtype) == nil, !protects(.subtype) { fields.insert(.subtype) }
        return fields
    }

    func protects(_ field: GarmentAttribute) -> Bool {
        garment.attributeProvenance?[field]?.source.isUserValue == true || protectedLegacy.contains(field)
    }

    mutating func edit(_ updated: Garment, at date: Date = Date()) {
        let changed = GarmentAttribute.allCases.filter { garment.attributeValue($0) != updated.attributeValue($0) }
        guard garment != updated else { return }
        var records = garment.attributeProvenance ?? [:]
        for field in changed {
            records[field] = .init(source: .userEdited, updatedAt: date, original: records[field]?.original)
        }
        garment = updated
        garment.attributeProvenance = records
        if changed.contains(.category) {
            clearIncompatibleSubtype()
        }
        if changed.contains(.category) || changed.contains(.subtype) {
            refreshSuggestions(compareOnly: false, at: date)
        }
    }

    /// Recompute alternative suggestions after a focused edit, without letting that
    /// edit implicitly replace any other compatible garment attribute.
    mutating func editDuringBatchReview(_ updated: Garment, field: GarmentAttribute) {
        let prior = garment
        guard prior != updated else { return }
        edit(updated)
        let category = garment.category
        for other in GarmentAttribute.allCases where other != field {
            if field == .color && other == .secondaryColors { continue }
            if field == .category && other == .subtype,
               let priorSubtype = prior.fashionAttributes?.subtype,
               !FashionSubtype.importOptions(for: category).contains(priorSubtype) {
                garment.setAttribute(.subtype, value: nil)
                garment.attributeProvenance?.removeValue(forKey: .subtype)
                continue
            }
            if garment.attributeValue(other) != prior.attributeValue(other) {
                garment.setAttribute(other, value: prior.attributeValue(other))
            }
            garment.attributeProvenance?[other] = prior.attributeProvenance?[other]
        }
    }

    // The accepted-mask policy already validated identity, provenance and field selection.
    mutating func acceptRefinedColorResult(_ result: Garment) {
        garment = result
        suggestions[.color] = nil
        suggestions[.secondaryColors] = nil
    }

    mutating func updateAssessment(_ assessment: GarmentPhotoAssessment, apply: Bool, at date: Date = Date()) {
        if let prior = self.assessment, prior.evidence.photoRevision != assessment.evidence.photoRevision,
           !(existingGarment && assessment.usesBetaPipeline) {
            replacePhoto()
        }
        self.assessment = assessment
        refreshSuggestions(compareOnly: !apply, at: date)
    }

    mutating func replacePhoto() {
        // A saved garment remains unchanged until the user applies and saves a suggestion.
        if existingGarment && assessment?.usesBetaPipeline == true {
            assessment = nil
            suggestions = [:]
            return
        }
        for field in GarmentAttribute.allCases {
            guard var record = garment.attributeProvenance?[field], record.original != nil else { continue }
            if protects(field) {
                record.original = nil
                garment.attributeProvenance?[field] = record
            } else {
                garment.setAttribute(field, value: nil)
                garment.attributeProvenance?.removeValue(forKey: field)
            }
        }
        assessment = nil
        suggestions = [:]
    }

    mutating func useSuggestion(_ field: GarmentAttribute, at date: Date = Date()) {
        guard let proposal = suggestions[field] else { return }
        garment.setAttribute(field, value: proposal.value)
        record(field, source: .userConfirmed, proposal: proposal, at: date)
        if field == .category { clearIncompatibleSubtype() }
        if field == .category || field == .subtype { refreshSuggestions(compareOnly: false, at: date) }
    }

    func confirmed(at date: Date = Date()) -> Garment {
        var result = garment
        guard var records = result.attributeProvenance else { return result }
        for (field, entry) in records where !entry.source.isUserValue {
            records[field] = .init(source: .userConfirmed, updatedAt: date, original: entry.original)
        }
        result.attributeProvenance = records
        return result
    }

    private mutating func clearIncompatibleSubtype() {
        guard let subtype = garment.fashionAttributes?.subtype,
              !FashionSubtype.importOptions(for: garment.category).contains(subtype) else { return }
        garment.setAttribute(.subtype, value: nil)
        garment.attributeProvenance?.removeValue(forKey: .subtype)
        protectedLegacy.remove(.subtype)
    }

    private mutating func refreshSuggestions(compareOnly: Bool, at date: Date) {
        guard let assessment else { return }
        let compareOnly = compareOnly || (existingGarment && assessment.usesBetaPipeline)
        let category = assessment.categoryProposal
        suggestions = [:]
        if let category {
            suggestions[.category] = category
            if !compareOnly && !protects(.category) {
                if garment.category.rawValue != category.value {
                    garment.setAttribute(.category, value: category.value)
                    clearIncompatibleSubtype()
                }
                record(.category, source: category.source, proposal: category, at: date)
            }
        }
        let effectiveCategory = garment.category == .unknown ? nil : garment.category
        let inferred = assessment.metadata(for: effectiveCategory, confirmedSubtype: protects(.subtype) ? garment.fashionAttributes?.subtype : nil)
        for field in GarmentAttribute.allCases where field != .category {
            let proposal = inferred[field]
            suggestions[field] = proposal
            guard !compareOnly && !protects(field) else { continue }
            if let proposal {
                garment.setAttribute(field, value: proposal.value)
                record(field, source: proposal.source, proposal: proposal, at: date)
            } else if garment.attributeProvenance?[field]?.source.isUserValue == false {
                garment.setAttribute(field, value: nil)
                garment.attributeProvenance?.removeValue(forKey: field)
            }
        }
    }

    private mutating func record(_ field: GarmentAttribute, source: GarmentAttributeSource,
                                 proposal: GarmentAttributeProposal, at date: Date) {
        var records = garment.attributeProvenance ?? [:]
        records[field] = .init(source: source, updatedAt: date, original: proposal)
        garment.attributeProvenance = records
    }
}

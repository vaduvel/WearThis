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
    case visionModel, colorAnalysis, ruleInference, localCorrectionModel, enhancedModel, userConfirmed, userEdited

    var isUserValue: Bool { self == .userConfirmed || self == .userEdited }

    var label: String {
        switch self {
        case .visionModel, .colorAnalysis: "Din fotografie"
        case .ruleInference: "Sugestie din tipul piesei"
        case .localCorrectionModel: "Din fotografie și corecturile tale"
        case .enhancedModel: "Inteligență extinsă"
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
    var explicitlyReviewed: Bool?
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
    private(set) var enhancedCategoryResolved: Bool?
    private(set) var enhancedMultiple: Bool?
    /// Optional experimental evidence; never a persisted garment attribute
    /// and never used to decide whether this draft is ready to save.
    private(set) var taxonomyModelEvidence: GarmentOntologyMetadata?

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
        copy.taxonomyModelEvidence = nil
        copy.assessment?.betaObservation?.taxonomyScores = nil
        copy.assessment?.betaObservation?.attributeSuggestions = nil
        if copy.assessment?.usesBetaPipeline == true {
            copy.assessment?.history = GarmentCorrectionHistory()
        }
        return copy
    }

    var taxonomyLocalEvidence: [SemanticPrototypeScore] {
        assessment?.betaObservation?.taxonomyScores ?? []
    }

    func suggestedAttribute(_ key: String) -> OntologyAttributeEvidence? {
        guard let taxonomy = CanonicalGarmentTaxonomy.shared,
              let identity = garment.resolvedOntology?.typeID,
              garment.resolvedOntology?.attributes[key] == nil,
              MarqoAttributeBank.visibleFields.contains(key),
              let value = assessment?.betaObservation?.attributeSuggestions?[key] else { return nil }
        let legacyFields: [String: GarmentAttribute] = ["length": .length, "silhouette": .silhouette,
            "pattern": .pattern, "fabric": .material, "material_appearance": .material, "surface_texture": .texture]
        if let field = legacyFields[key], protects(field) { return nil }
        if key == "silhouette", protects(.fit) { return nil }
        let evidence = OntologyAttributeEvidence(value: .choice(value), source: .modelSuggested)
        return taxonomy.validatedAttribute(id: key, evidence: evidence, for: identity)
    }

    var taxonomySuggestedFamilyIDs: [String] {
        guard let taxonomy = CanonicalGarmentTaxonomy.shared, garment.category != .unknown,
              garment.ontology?.familySource?.isVerified != true else { return [] }
        return taxonomyLocalEvidence
            .filter { $0.group == "taxonomy_garment_family" && taxonomy.family($0.label, supports: garment.category) }
            .map(\.label)
    }

    var taxonomySuggestedTypeIDs: [String] {
        guard let taxonomy = CanonicalGarmentTaxonomy.shared, garment.category != .unknown,
              !protects(.subtype), garment.ontology?.typeSource?.isVerified != true else { return [] }
        let cloud: [String] = taxonomyModelEvidence?.typeID.map { [$0] } ?? []
        let local = taxonomyLocalEvidence.filter { $0.group == "taxonomy_type" }.map(\.label)
        var seen = Set<String>()
        return (cloud + local).filter { id in
            guard let type = taxonomy.type(id: id), taxonomy.isCompatible(type, category: garment.category),
                  garment.ontology?.familySource?.isVerified != true || garment.ontology?.familyID == type.familyID else { return false }
            return seen.insert(id).inserted
        }
    }

    var categoryAlternatives: [GarmentCategory] { assessment?.categories ?? [] }
    var subtypeAlternatives: [FashionSubtype] { assessment?.subtypes(for: garment.category) ?? [] }

    var betaReviewFields: Set<GarmentAttribute> {
        guard let assessment, assessment.usesBetaPipeline else { return [] }
        let category = garment.category == .unknown ? nil : garment.category
        var fields = assessment.betaReviewFields(for: category).filter { !protects($0) }
        if enhancedCategoryResolved == true, category != nil { fields.remove(.category) }
        if category == nil { fields.insert(.category) }
        if garment.attributeValue(.color) == nil, !protects(.color) { fields.insert(.color) }
        if let category, !FashionSubtype.importOptions(for: category).isEmpty,
           garment.attributeValue(.subtype) == nil, !protects(.subtype) { fields.insert(.subtype) }
        return fields
    }

    func protects(_ field: GarmentAttribute) -> Bool {
        if garment.attributeProvenance?[field]?.source.isUserValue == true || protectedLegacy.contains(field) { return true }
        guard let taxonomy = CanonicalGarmentTaxonomy.shared, let ontology = garment.ontology,
              ontology.version == 2 else { return false }
        switch field {
        case .category:
            if ontology.familySource?.isVerified == true,
               let id = ontology.familyID, taxonomy.family(id, supports: garment.category) { return true }
            fallthrough
        case .subtype:
            return ontology.typeSource?.isVerified == true
                && ontology.typeID.flatMap(taxonomy.type(id:)).map { taxonomy.isCompatible($0, category: garment.category) } == true
        case .color:
            guard let primary = ontology.colors?.primary, primary.source.isVerified,
                  primary.familyID != "other" else { return false }
            return taxonomy.validatedColor(primary) != nil
        default:
            return false
        }
    }

    mutating func edit(_ updated: Garment, at date: Date = Date()) {
        let changed = GarmentAttribute.allCases.filter { garment.attributeValue($0) != updated.attributeValue($0) }
        guard garment != updated else { return }
        var records = garment.attributeProvenance ?? [:]
        for field in changed {
            records[field] = .init(source: .userEdited, updatedAt: date, original: records[field]?.original)
        }
        garment = updated
        taxonomyModelEvidence = nil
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
               (!FashionSubtype.importOptions(for: category).contains(priorSubtype)
                || (prior.ontology?.familyID != garment.ontology?.familyID
                    && garment.ontology?.familySource?.isVerified == true
                    && garment.fashionAttributes?.subtype != priorSubtype)) {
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

    mutating func applyEnhanced(_ proposal: WearThisEnhancedProposal, revision: UUID, at date: Date = Date(),
                                saveCanonicalEvidence: Bool = UnifiedRuntime.enabled) {
        guard !existingGarment, assessment?.evidence.photoRevision == revision,
              garment.category == proposal.baseCategory else { return }
        if proposal.multiple {
            if enhancedMultiple == nil { enhancedMultiple = true }
            return
        }
        let categoryBefore = garment.category
        if let value = proposal.values[.category], !protects(.category),
           let category = GarmentCategory(rawValue: value), GarmentCategory.importCategories.contains(category),
           !(protects(.subtype) && garment.fashionAttributes?.subtype.map {
               !FashionSubtype.importOptions(for: category).contains($0)
           } == true) {
            if category != garment.category {
                clearRoutedIdentity()
                garment.setAttribute(.category, value: category.rawValue)
                clearIncompatibleSubtype()
                record(.category, source: .enhancedModel, proposal: .init(value: value, source: .enhancedModel,
                    photoRevision: revision, modelVersion: "wearthis-enhanced-v1"), at: date)
            }
            if proposal.resolvedCategory { enhancedCategoryResolved = true }
        }
        // A manual category selection made while cloud review was pending must
        // not inherit metadata produced for a different category.
        if let intended = proposal.values[.category].flatMap(GarmentCategory.init(rawValue:)),
           garment.category != intended && intended != categoryBefore { return }

        for field in [GarmentAttribute.color, .subtype, .secondaryColors, .pattern, .silhouette, .length, .material] {
            guard var value = proposal.values[field], !protects(field) else { continue }
            if field == .color && garment.color != .other { continue }
            if field == .subtype, let subtype = FashionSubtype(rawValue: value),
               !FashionSubtype.importOptions(for: garment.category).contains(subtype) { continue }
            if field == .subtype && (FashionSubtype(rawValue: value) == nil || !subtypeMatchesVerifiedFamily(value)) { continue }
            if field == .subtype && garment.attributeValue(.subtype) != value { clearRoutedIdentity() }
            if field == .secondaryColors {
                value = value.split(separator: ",").map(String.init).filter { $0 != garment.color.rawValue }.joined(separator: ",")
            }
            if field == .secondaryColors && value.isEmpty {
                var details = garment.fashionAttributes ?? FashionAttributes()
                details.secondaryColors = []
                garment.fashionAttributes = details
            } else {
                garment.setAttribute(field, value: value)
            }
            record(field, source: .enhancedModel, proposal: .init(value: value, source: .enhancedModel,
                photoRevision: revision, modelVersion: "wearthis-enhanced-v1", categoryScope: garment.category), at: date)
        }
        if saveCanonicalEvidence, let taxonomy = CanonicalGarmentTaxonomy.shared {
            if let enriched = taxonomy.mergingPhotoEvidence(for: garment, revision: revision,
                    local: assessment?.betaObservation, cloud: proposal.taxonomyEvidence) {
                garment.ontology = enriched
            }
        } else if let proposed = proposal.taxonomyEvidence, let taxonomy = CanonicalGarmentTaxonomy.shared {
            var evidence = proposed
            if protects(.subtype) || garment.ontology?.typeSource?.isVerified == true
                || proposed.typeID.flatMap(taxonomy.type(id:)).map({ !taxonomy.isCompatible($0, category: garment.category) }) == true {
                evidence.typeID = nil
                evidence.typeSource = nil
                evidence.attributes = [:]
            }
            if protects(.color) || garment.ontology?.colors?.primary?.source.isVerified == true {
                evidence.colors = nil
            }
            taxonomyModelEvidence = evidence.hasContent ? evidence : nil
        }
    }

    mutating func confirmSingleForeground() { enhancedMultiple = false }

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
        taxonomyModelEvidence = nil
        if UnifiedRuntime.enabled, var ontology = garment.ontology {
            ontology.discardPhotoEstimates()
            garment.ontology = ontology.hasContent ? ontology : nil
        }
        if !existingGarment { clearRoutedIdentity() }
        enhancedCategoryResolved = nil
        enhancedMultiple = nil
        // A saved garment remains unchanged until the user applies and saves a suggestion.
        if existingGarment && assessment?.usesBetaPipeline == true {
            assessment = nil
            suggestions = [:]
            return
        }
        for field in GarmentAttribute.allCases {
            guard var record = garment.attributeProvenance?[field], record.original != nil else { continue }
            if protects(field) {
                if UnifiedRuntime.enabled && record.source == .userConfirmed && record.original != nil { continue }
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
        taxonomyModelEvidence = nil
        if field == .category || field == .subtype { clearRoutedIdentity() }
        garment.setAttribute(field, value: proposal.value)
        record(field, source: .userConfirmed, proposal: proposal, at: date)
        if UnifiedRuntime.enabled { garment.attributeProvenance?[field]?.explicitlyReviewed = true }
        if field == .category { clearIncompatibleSubtype() }
        if field == .category || field == .subtype { refreshSuggestions(compareOnly: false, at: date) }
    }

    func confirmed(at date: Date = Date(), keepEstimates: Bool = false) -> Garment {
        var result = garment
        guard var records = result.attributeProvenance else { return result }
        for (field, entry) in records where !entry.source.isUserValue {
            if keepEstimates && field != .category { continue }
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
            let inferredProposal = inferred[field]
            let proposal = field == .subtype && inferredProposal.map { !subtypeMatchesVerifiedFamily($0.value) } == true
                ? nil : inferredProposal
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
        if !compareOnly {
            if UnifiedRuntime.enabled, let taxonomy = CanonicalGarmentTaxonomy.shared {
                if let enriched = taxonomy.mergingPhotoEvidence(for: garment, revision: assessment.evidence.photoRevision,
                                                                local: assessment.betaObservation, cloud: nil) {
                    garment.ontology = enriched
                }
            } else {
                applyLocalTaxonomyRouting()
            }
        }
    }

    private func subtypeMatchesVerifiedFamily(_ value: String) -> Bool {
        guard let taxonomy = CanonicalGarmentTaxonomy.shared, let fields = garment.ontology,
              fields.familySource?.isVerified == true, let family = fields.familyID else { return true }
        var projected = garment
        projected.ontology = nil
        projected.setAttribute(.subtype, value: value)
        return taxonomy.resolved(projected)?.familyID == family
    }

    /// Never change legacy classification or a user's explicit ontology choices.
    /// Automatic exact type is only eligible when independent legacy text-bank
    /// evidence agrees; unknown new IDs need independent guided validation.
    private mutating func applyLocalTaxonomyRouting() {
        guard let taxonomy = CanonicalGarmentTaxonomy.shared,
              assessment?.usesBetaPipeline == true, !existingGarment else { return }
        let ranks = taxonomyLocalEvidence
        let matches = ranks.filter { $0.group == "taxonomy_garment_family" && taxonomy.family($0.label, supports: garment.category) }
        let family = MarqoTaxonomyRouting.uniqueWinner(matches)
        let types = ranks.filter { $0.group == "taxonomy_type" }
        clearRoutedIdentity()
        guard let family, assessment?.betaReviewFields(for: garment.category).contains(.category) == false,
              garment.ontology?.familySource?.isVerified != true,
              garment.ontology?.typeSource?.isVerified != true else { return }
        var result = garment.ontology ?? .init()
        guard result.version == 2, result.familyID == nil, result.typeID == nil else { return }
        let trustedSubtype = assessment?.betaReviewFields(for: garment.category).contains(.subtype) == false
            ? taxonomy.resolved(garment)?.typeID.flatMap(taxonomy.type(id:)) : nil
        let singleCompatibleFamily = taxonomy.families.filter { $0.displayCategory == garment.category }.count == 1
        guard trustedSubtype?.familyID == family || (singleCompatibleFamily && trustedSubtype == nil) else { return }
        result.familyID = family
        result.familySource = .modelSuggested
        if let trustedSubtype, !trustedSubtype.restricted,
           !protects(.subtype), MarqoTaxonomyRouting.uniqueWinner(types) == trustedSubtype.id {
            result.typeID = trustedSubtype.id
            result.typeSource = .modelSuggested
        }
        garment.ontology = result
    }

    private mutating func clearRoutedIdentity() {
        guard var result = garment.ontology, result.familySource == .modelSuggested else { return }
        result.familyID = nil
        result.familySource = nil
        if result.typeSource == .modelSuggested {
            result.typeID = nil
            result.typeSource = nil
        }
        garment.ontology = result.hasContent ? result : nil
    }

    private mutating func record(_ field: GarmentAttribute, source: GarmentAttributeSource,
                                 proposal: GarmentAttributeProposal, at date: Date) {
        var records = garment.attributeProvenance ?? [:]
        records[field] = .init(source: source, updatedAt: date, original: proposal)
        garment.attributeProvenance = records
    }
}

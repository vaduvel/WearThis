import Foundation

struct OntologyLabel: Codable, Equatable, Sendable {
    let ro: String
    let en: String

    func label(language: String) -> String {
        language.lowercased().hasPrefix("ro") ? ro : en
    }

    var localized: String {
        // Bundle localization reflects the app's active language, rather than a
        // physical/device region where display language may differ.
        label(language: Bundle.main.preferredLocalizations.first ?? "ro")
    }
}

struct OntologyEvidenceSource: RawRepresentable, Codable, Equatable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    static let legacyMapping = Self(rawValue: "legacy_mapping")
    static let modelSuggested = Self(rawValue: "model_suggested")
    static let marqo = Self(rawValue: "marqo_prediction")
    static let gemini = Self(rawValue: "gemini_prediction")
    static let measured = Self(rawValue: "measured")
    static let userConfirmed = Self(rawValue: "user_confirmed")

    var isVerified: Bool { self == .userConfirmed || self == .measured }
    var isPhotoEstimate: Bool { self == .modelSuggested || self == .marqo || self == .gemini }
}

enum OntologyAttributeValue: Codable, Equatable, Sendable {
    case choice(String)
    case choices([String])
    case level(Int)
    case boolean(Bool)
    case millimeters(Double)
    case fiberBlend([OntologyFiberComponent])
}

struct OntologyFiberComponent: Codable, Equatable, Sendable {
    var fiberID: String
    var percentage: Double
}

struct OntologyAttributeEvidence: Codable, Equatable, Sendable {
    var value: OntologyAttributeValue
    var source: OntologyEvidenceSource
    var photoRevision: UUID? = nil
    var modelVersion: String? = nil
    var updatedAt: Date? = nil
    var confidence: Double? = nil
    var isVerified: Bool { source.isVerified }
}

struct OntologyLab: Codable, Equatable, Sendable {
    var l: Double
    var a: Double
    var b: Double

    /// CIE L*a*b* chroma (distance from neutral), not a claim about RGB saturation.
    var chroma: Double? { isValid ? hypot(a, b) : nil }

    // D65 CIE L*a*b*: bounds are a validation envelope, not inferences.
    var isValid: Bool {
        l.isFinite && (0...100).contains(l) && a.isFinite && b.isFinite
            && abs(a) <= 150 && abs(b) <= 150
    }
}

enum OntologyColorTemperature: String, Codable, Equatable, Sendable {
    case warm, neutral, cool
}

struct OntologyColor: Codable, Equatable, Sendable {
    var familyID: String
    var shadeID: String? = nil
    var source: OntologyEvidenceSource
    var lab: OntologyLab? = nil
    var confidence: Double? = nil
    /// Optional warm/cool color characterization, separate from garment warmth.
    var temperature: OntologyColorTemperature? = nil
}

struct OntologyColors: Codable, Equatable, Sendable {
    var primary: OntologyColor? = nil
    var secondary: [OntologyColor] = []
    var accent: [OntologyColor] = []
    var pattern: [OntologyColor] = []
}

struct GarmentOntologyMetadata: Codable, Equatable, Sendable {
    var version = 2
    var typeID: String? = nil
    var typeSource: OntologyEvidenceSource? = nil
    /// Optional first-class identity. Type-only v2 archives decode without it.
    var familyID: String? = nil
    var familySource: OntologyEvidenceSource? = nil
    var attributes: [String: OntologyAttributeEvidence] = [:]
    var colors: OntologyColors? = nil
    var analyzedPhotoID: UUID? = nil
    var marqoAnalyzedPhotoID: UUID? = nil
    var cloudAnalyzedPhotoID: UUID? = nil
    var conflictingPhotoFields: Set<String>? = nil
    /// IDs of independently wearable pieces. A coordinated set cannot itself
    /// fill a real outfit slot. A wardrobe-level caller validates membership.
    var setMemberIDs: [UUID] = []

    var hasContent: Bool {
        typeID != nil || familyID != nil || !attributes.isEmpty || colors != nil || !setMemberIDs.isEmpty
    }

    mutating func discardPhotoEstimates() {
        if typeSource?.isPhotoEstimate == true { typeID = nil; typeSource = nil }
        if familySource?.isPhotoEstimate == true { familyID = nil; familySource = nil }
        attributes = attributes.filter { !$0.value.source.isPhotoEstimate }
        if var palette = colors {
            if palette.primary?.source.isPhotoEstimate == true { palette.primary = nil }
            palette.secondary.removeAll { $0.source.isPhotoEstimate }
            palette.accent.removeAll { $0.source.isPhotoEstimate }
            palette.pattern.removeAll { $0.source.isPhotoEstimate }
            colors = palette.primary == nil && palette.secondary.isEmpty && palette.accent.isEmpty && palette.pattern.isEmpty
                ? nil : palette
        }
        analyzedPhotoID = nil
        marqoAnalyzedPhotoID = nil
        cloudAnalyzedPhotoID = nil
        conflictingPhotoFields = nil
    }
}

struct CanonicalGarmentFamily: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let displayCategory: GarmentCategory
    let labels: OntologyLabel
}

struct CanonicalGarmentType: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let familyID: String
    let displayCategory: GarmentCategory
    let labels: OntologyLabel
    let restricted: Bool
    let legacySubtype: FashionSubtype?
}

enum CanonicalGarmentRole: String, Codable, Hashable, Sendable {
    case baseLayer = "base_layer"
    case primaryTop = "primary_top"
    case midLayer = "mid_layer"
    case structuredMidLayer = "structured_mid_layer"
    case outerwear
    case lowerBody = "lower_body"
    case onePiece = "one_piece"
    case footwear
    case functionalAccessory = "functional_accessory"
    case decorativeAccessory = "decorative_accessory"
    case restricted
    case referenceOnly = "reference_only"
}

struct OntologyAttributeDefinition: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case choice, choices, level, boolean, millimeters
        case fiberBlend = "fiber_blend"
    }

    let id: String
    let labels: OntologyLabel
    let kind: Kind
    let group: String
    let values: [String]

    func accepts(_ evidence: OntologyAttributeEvidence) -> Bool {
        switch (kind, evidence.value) {
        case let (.choice, .choice(value)):
            return values.contains(value)
        case let (.choices, .choices(list)):
            return !list.isEmpty && list.count <= 16 && list.count == Set(list).count
                && list.allSatisfy(values.contains)
        case let (.level, .level(value)):
            return (0...3).contains(value)
        case (.boolean, .boolean):
            return true
        case let (.millimeters, .millimeters(value)):
            return value.isFinite && (0...350).contains(value)
        case let (.fiberBlend, .fiberBlend(components)):
            // A visual inference must never stand in for percentages read
            // from a manufacturer's label or directly confirmed by the user.
            return evidence.isVerified && !components.isEmpty && components.count <= 12
                && Set(components.map(\.fiberID)).count == components.count
                && components.allSatisfy { values.contains($0.fiberID) && $0.percentage.isFinite && (0.01...100).contains($0.percentage) }
                && abs(components.reduce(0) { $0 + $1.percentage } - 100) <= 0.1
        default:
            return false
        }
    }
}

struct CanonicalColorShade: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let labels: OntologyLabel
}

struct CanonicalColorFamily: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let labels: OntologyLabel
    let legacyColor: GarmentColor
    let shades: [CanonicalColorShade]
}

struct CanonicalGarmentTaxonomy: Sendable {
    enum LoadError: Error, Equatable {
        case missingAsset(String), incompatibleVersion, invalidRecord(String)
    }

    private struct GarmentsAsset: Decodable {
        let version: Int
        let families: [CanonicalGarmentFamily]
        let types: [CanonicalGarmentType]
    }
    private struct RoleAsset: Decodable { let version: Int; let roles: [String: [CanonicalGarmentRole]] }
    private struct SynonymAsset: Decodable { let version: Int; let synonyms: [String: [String]] }
    private struct AttributeAsset: Decodable { let version: Int; let attributes: [OntologyAttributeDefinition] }
    private struct ApplicabilityAsset: Decodable { let version: Int; let applicability: [String: [String]] }
    private struct ColorAsset: Decodable { let version: Int; let families: [CanonicalColorFamily] }
    private struct LegacyAsset: Decodable { let version: Int; let exact: [String: String]; let retainedWithoutCanonical: [String] }

    static let assetNames = [
        "GARMENT_TAXONOMY_V2", "GARMENT_ROLE_MAPPING", "GARMENT_SYNONYM_REGISTRY",
        "GARMENT_ATTRIBUTE_ONTOLOGY", "GARMENT_ATTRIBUTE_APPLICABILITY",
        "COLOR_ONTOLOGY_V2", "LEGACY_TAXONOMY_MIGRATION_MAP"
    ]

    static let shared: Self? = try? Self(bundle: .main)

    let families: [CanonicalGarmentFamily]
    let types: [CanonicalGarmentType]
    let attributeDefinitions: [OntologyAttributeDefinition]
    let colorFamilies: [CanonicalColorFamily]
    private let typeIndex: [String: CanonicalGarmentType]
    private let attributeIndex: [String: OntologyAttributeDefinition]
    private let colorIndex: [String: CanonicalColorFamily]
    private let roleMapping: [String: [CanonicalGarmentRole]]
    private let applicability: [String: Set<String>]
    private let legacyMapping: [String: String]
    private let aliases: [String: Set<String>]

    init(bundle: Bundle) throws {
        try self.init { name in
            guard let url = bundle.url(forResource: name, withExtension: "json")
                ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "TaxonomyAssets") else {
                throw LoadError.missingAsset(name)
            }
            return try Data(contentsOf: url)
        }
    }

    init(resourceDirectory: URL) throws {
        try self.init { name in
            try Data(contentsOf: resourceDirectory.appendingPathComponent(name + ".json"))
        }
    }

    private init(read: (String) throws -> Data) throws {
        let decoder = JSONDecoder()
        let garment = try decoder.decode(GarmentsAsset.self, from: read(Self.assetNames[0]))
        let roles = try decoder.decode(RoleAsset.self, from: read(Self.assetNames[1]))
        let synonyms = try decoder.decode(SynonymAsset.self, from: read(Self.assetNames[2]))
        let attributes = try decoder.decode(AttributeAsset.self, from: read(Self.assetNames[3]))
        let applicability = try decoder.decode(ApplicabilityAsset.self, from: read(Self.assetNames[4]))
        let colors = try decoder.decode(ColorAsset.self, from: read(Self.assetNames[5]))
        let legacy = try decoder.decode(LegacyAsset.self, from: read(Self.assetNames[6]))
        guard [garment.version, roles.version, synonyms.version, attributes.version, applicability.version, colors.version, legacy.version]
            .allSatisfy({ $0 == 2 }) else { throw LoadError.incompatibleVersion }
        guard !garment.types.isEmpty, !garment.families.isEmpty, !attributes.attributes.isEmpty, !colors.families.isEmpty else {
            throw LoadError.invalidRecord("missing canonical data")
        }

        func requireIDs(_ ids: [String], _ label: String) throws {
            guard ids.count == Set(ids).count, ids.allSatisfy({ $0.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression) != nil }) else {
                throw LoadError.invalidRecord(label)
            }
        }
        try requireIDs(garment.families.map(\.id), "family IDs")
        try requireIDs(garment.types.map(\.id), "type IDs")
        try requireIDs(attributes.attributes.map(\.id), "attribute IDs")
        try requireIDs(colors.families.map(\.id), "color IDs")
        try requireIDs(colors.families.flatMap(\.shades).map(\.id), "shade IDs")
        let fs = Set(garment.families.map(\.id)), ts = Set(garment.types.map(\.id)), att = Set(attributes.attributes.map(\.id))
        let allowedCategories = Set(GarmentCategory.importCategories)
        guard garment.families.allSatisfy({ allowedCategories.contains($0.displayCategory) }),
              garment.types.allSatisfy({ fs.contains($0.familyID) && allowedCategories.contains($0.displayCategory) }),
              Set(roles.roles.keys) == ts,
              Set(applicability.applicability.keys) == ts,
              Set(synonyms.synonyms.keys) == ts,
              applicability.applicability.values.allSatisfy({ Set($0).isSubset(of: att) && Set($0).count == $0.count }),
              roles.roles.values.allSatisfy({ !$0.isEmpty && Set($0).count == $0.count }),
              garment.types.allSatisfy({ type in
                  let role = roles.roles[type.id, default: []]
                  let hasRestrictedRole = role.contains(.restricted) || role.contains(.referenceOnly)
                  return type.restricted == hasRestrictedRole
                      && (!hasRestrictedRole || role.allSatisfy { [.restricted, .referenceOnly, .baseLayer].contains($0) })
                      && type.legacySubtype.map { FashionSubtype.options(for: type.displayCategory).contains($0) } != false
              }) else { throw LoadError.invalidRecord("type, attribute applicability, synonym or role relationships") }
        let legacyItems = Set(FashionSubtype.allCases.map(\.rawValue))
        let mapped = Set(legacy.exact.keys)
        let retained = Set(legacy.retainedWithoutCanonical)
        guard mapped.isDisjoint(with: retained), mapped.union(retained) == legacyItems,
              legacy.exact.values.allSatisfy(ts.contains) else { throw LoadError.invalidRecord("legacy mapping coverage") }
        let allLabels = garment.families.map(\.labels) + garment.types.map(\.labels) + attributes.attributes.map(\.labels)
            + colors.families.map(\.labels) + colors.families.flatMap(\.shades).map(\.labels)
        guard allLabels.allSatisfy({ !$0.ro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !$0.en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
            Set(garment.types.map { Self.normalize($0.labels.en) }).count == ts.count,
            Set(garment.types.map { Self.normalize($0.labels.ro) }).count == ts.count else {
            throw LoadError.invalidRecord("missing or duplicate localized identities")
        }

        families = garment.families
        types = garment.types
        attributeDefinitions = attributes.attributes
        colorFamilies = colors.families
        typeIndex = Dictionary(uniqueKeysWithValues: garment.types.map { ($0.id, $0) })
        attributeIndex = Dictionary(uniqueKeysWithValues: attributes.attributes.map { ($0.id, $0) })
        colorIndex = Dictionary(uniqueKeysWithValues: colors.families.map { ($0.id, $0) })
        roleMapping = roles.roles
        self.applicability = applicability.applicability.mapValues(Set.init)
        legacyMapping = legacy.exact
        var built: [String: Set<String>] = [:]
        for (id, list) in synonyms.synonyms {
            for synonym in list + [id] where !Self.normalize(synonym).isEmpty {
                built[Self.normalize(synonym), default: []].insert(id)
            }
        }
        aliases = built
    }

    static func normalize(_ label: String) -> String {
        label.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    func type(id: String) -> CanonicalGarmentType? { typeIndex[id] }
    func family(for id: String) -> CanonicalGarmentFamily? { families.first { $0.id == id } }
    func types(inFamily familyID: String) -> [CanonicalGarmentType] { types.filter { $0.familyID == familyID } }
    func family(_ familyID: String, supports category: GarmentCategory) -> Bool {
        guard let family = family(for: familyID) else { return false }
        return family.displayCategory == category || types(inFamily: familyID).contains { isCompatible($0, category: category) }
    }
    func types(for category: GarmentCategory) -> [CanonicalGarmentType] {
        types.filter { isCompatible($0, category: category) }
    }
    func isCompatible(_ type: CanonicalGarmentType, category: GarmentCategory) -> Bool {
        if type.displayCategory == category { return true }
        switch category {
        case .top: return type.displayCategory == .shirts || type.displayCategory == .sweaters
        case .bottom: return type.displayCategory == .trousers || type.displayCategory == .skirts
        case .layer: return type.displayCategory == .outerwear
        default: return false
        }
    }
    func resolveType(label: String, category: GarmentCategory) -> CanonicalGarmentType? {
        let candidates = aliases[Self.normalize(label), default: []].compactMap { typeIndex[$0] }
            .filter { isCompatible($0, category: category) }
        return candidates.count == 1 ? candidates.first : nil
    }
    func roles(for typeID: String) -> [CanonicalGarmentRole] { roleMapping[typeID] ?? [] }
    func applicableAttributes(for typeID: String) -> [OntologyAttributeDefinition] {
        let keys = applicability[typeID, default: []]
        return attributeDefinitions.filter { keys.contains($0.id) }
    }
    func validatedAttribute(id: String, evidence: OntologyAttributeEvidence, for typeID: String) -> OntologyAttributeEvidence? {
        guard applicability[typeID, default: []].contains(id), attributeIndex[id]?.accepts(evidence) == true else { return nil }
        return evidence
    }

    func validatedColor(_ color: OntologyColor) -> OntologyColor? {
        guard let family = colorIndex[color.familyID],
              color.shadeID.map({ id in family.shades.contains { $0.id == id } }) != false,
              color.confidence.map({ $0.isFinite && (0...1).contains($0) }) != false,
              color.lab?.isValid != false else { return nil }
        return color
    }

    func legacyColor(for familyID: String) -> GarmentColor? { colorIndex[familyID]?.legacyColor }

    func resolved(_ garment: Garment) -> GarmentOntologyMetadata? {
        if let stored = garment.ontology, stored.version != 2 { return nil }
        var result = garment.ontology ?? GarmentOntologyMetadata()
        if let prior = result.analyzedPhotoID, let current = garment.photoID, prior != current {
            result.discardPhotoEstimates()
        }
        let storedTypeID = result.typeID
        let storedFamilyID = result.familyID
        let explicitFamily = storedFamilyID.flatMap { family($0, supports: garment.category) ? $0 : nil }
        var canonical: CanonicalGarmentType?
        var typeSource: OntologyEvidenceSource?
        if let storedTypeID {
            if let type = type(id: storedTypeID), isCompatible(type, category: garment.category) {
                canonical = type
                typeSource = result.typeSource
            }
        } else if let legacy = garment.fashionAttributes?.subtype,
                  FashionSubtype.options(for: garment.category).contains(legacy),
                  let id = legacyMapping[legacy.rawValue], let type = type(id: id),
                  isCompatible(type, category: garment.category)
                    || (legacy == .cardigan && type.id == "cardigan" && [.layer, .outerwear].contains(garment.category)) {
            // Older saved cardigans were sometimes categorized as layers.
            // Keep their saved category, but expose a single identity.
            canonical = type
            typeSource = .legacyMapping
        }
        // Never allow contradictory type evidence to silently rewrite a
        // selected family. Unknown/stale references stay untouched on disk.
        let typeHasHigherAuthority = typeSource?.isVerified == true && result.familySource?.isVerified != true
        if let storedFamilyID, canonical?.familyID != storedFamilyID || explicitFamily == nil, !typeHasHigherAuthority {
            canonical = nil
            typeSource = nil
        }
        result.typeID = canonical?.id
        result.typeSource = typeSource
        result.familyID = canonical?.familyID ?? explicitFamily
        result.familySource = result.familyID == explicitFamily && explicitFamily != nil
            ? result.familySource : (canonical != nil ? typeSource : nil)
        let identity = result.typeID
        result.attributes = result.attributes.reduce(into: [:]) { output, pair in
            if let identity, let value = validatedAttribute(id: pair.key, evidence: pair.value, for: identity) {
                output[pair.key] = value
            }
        }
        if result.familyID != "sets" {
            result.setMemberIDs = []
        } else {
            var members = Set<UUID>()
            result.setMemberIDs = result.setMemberIDs.filter { $0 != garment.id && members.insert($0).inserted }
        }
        if var palette = result.colors {
            palette.primary = palette.primary.flatMap(validatedColor)
            palette.secondary = palette.secondary.compactMap(validatedColor)
            palette.accent = palette.accent.compactMap(validatedColor)
            palette.pattern = palette.pattern.compactMap(validatedColor)
            result.colors = palette.primary != nil || !palette.secondary.isEmpty || !palette.accent.isEmpty || !palette.pattern.isEmpty ? palette : nil
        }
        if result.colors?.primary == nil, garment.color != .other,
           let known = validatedColor(OntologyColor(familyID: garment.color.rawValue, source: .legacyMapping)) {
            if result.colors == nil { result.colors = OntologyColors() }
            result.colors?.primary = known
        }
        return result.hasContent ? result : nil
    }

    /// Add observable construction and appearance to the current photo revision.
    /// Category, legacy fields, manually chosen identities and verified facts are
    /// owned by their original editors and never rewritten by this operation.
    func mergingPhotoEvidence(for garment: Garment, revision: UUID, local: MarqoBetaObservation?,
                              cloud: GarmentOntologyMetadata?) -> GarmentOntologyMetadata? {
        guard garment.category != .unknown, (garment.ontology?.version ?? 2) == 2 else { return nil }
        var result = garment.ontology ?? GarmentOntologyMetadata()
        if let prior = result.analyzedPhotoID, prior != revision { result.discardPhotoEstimates() }
        var legacyGarment = garment
        legacyGarment.ontology = nil
        let legacy = resolved(legacyGarment)?.typeID.flatMap(type(id:))
        func compatible(_ id: String?) -> CanonicalGarmentType? {
            guard let item = id.flatMap(type(id:)), isCompatible(item, category: garment.category), !item.restricted,
                  result.familySource?.isVerified != true || result.familyID == item.familyID else { return nil }
            if let legacy, item.id != legacy.id, item.legacySubtype != garment.fashionAttributes?.subtype { return nil }
            return item
        }
        let localRanks = local?.taxonomyScores ?? []
        let localType = compatible(MarqoTaxonomyRouting.uniqueWinner(localRanks.filter { $0.group == "taxonomy_type" }))
        let cloudType = compatible(cloud?.typeID)
        let stored = compatible(result.typeID)
        var disagreements = result.conflictingPhotoFields ?? []
        if let localType, let cloudType {
            if localType.id != cloudType.id { disagreements.insert("canonical_type") }
            else { disagreements.remove("canonical_type") }
        }
        let manualIdentity = result.typeSource?.isVerified == true || result.attributes.values.contains(where: \.isVerified)
        if !manualIdentity {
            let disputed = disagreements.contains("canonical_type")
            let supportedCloud = disputed ? nil : cloudType
            let supportedLocal = disputed ? nil : localType
            if let selected = supportedCloud ?? supportedLocal ?? stored ?? compatible(legacy?.id) {
                if selected.id != result.typeID { result.attributes.removeAll() }
                result.typeID = selected.id
                if let supportedCloud, supportedCloud.id == selected.id { result.typeSource = .gemini }
                else if supportedLocal?.id == selected.id { result.typeSource = .marqo }
                else if stored?.id != selected.id || result.typeSource == nil { result.typeSource = .legacyMapping }
                if result.familySource?.isVerified != true {
                    result.familyID = selected.familyID
                    result.familySource = result.typeSource
                }
            }
        }
        if let identity = result.typeID {
            let localAttributes = identity == localType?.id ? local?.attributeSuggestions ?? [:] : [:]
            let cloudAttributes = identity == cloudType?.id ? cloud?.attributes ?? [:] : [:]
            for key in Set(localAttributes.keys).union(cloudAttributes.keys) where result.attributes[key]?.isVerified != true {
                let localValue = (MarqoAttributeBank.visibleFields.contains(key) ? localAttributes[key] : nil).flatMap {
                    validatedAttribute(id: key, evidence: .init(value: .choice($0), source: .marqo), for: identity)
                }
                let cloudValue = (WearThisTaxonomyCloudVocabulary.visualAttributeIDs.contains(key) ? cloudAttributes[key] : nil).flatMap {
                    validatedAttribute(id: key, evidence: .init(value: $0.value, source: .gemini), for: identity)
                }
                if let localValue, let cloudValue, localValue.value != cloudValue.value {
                    disagreements.insert(key)
                    result.attributes.removeValue(forKey: key)
                } else if var value = cloudValue ?? localValue {
                    if localValue != nil && cloudValue != nil { disagreements.remove(key) }
                    if !disagreements.contains(key) {
                        let previous = result.attributes[key]
                        value.photoRevision = revision
                        value.modelVersion = value.source == .gemini ? WearThisGeminiTransport.PhotoModel.flash.rawValue : local?.modelRevision
                        value.updatedAt = previous?.value == value.value && previous?.source == value.source &&
                            previous?.photoRevision == revision ? previous?.updatedAt ?? Date() : Date()
                        result.attributes[key] = value
                    }
                }
            }
        }
        let localShade = MarqoTaxonomyRouting.uniqueWinner(localRanks.filter { $0.group == "taxonomy_shade" })
        let localPaint = colorFamilies.first { family in
            legacyColor(for: family.id) == garment.color && family.shades.contains { $0.id == localShade }
        }.map { OntologyColor(familyID: $0.id, shadeID: localShade, source: .marqo) }
        let cloudPaint = cloud?.colors?.primary.flatMap { proposal -> OntologyColor? in
            guard garment.color == .other || legacyColor(for: proposal.familyID) == garment.color else { return nil }
            return validatedColor(proposal).map {
                var accepted = $0
                accepted.source = .gemini
                return accepted
            }
        }
        if let localPaint, let cloudPaint, localPaint.familyID != cloudPaint.familyID ||
            (cloudPaint.shadeID != nil && localPaint.shadeID != cloudPaint.shadeID) {
            disagreements.insert("primary_color")
        } else if localPaint != nil && cloudPaint != nil { disagreements.remove("primary_color") }
        if result.colors?.primary?.source.isVerified != true, !disagreements.contains("primary_color"),
           let proposed = cloudPaint ?? localPaint {
            var colors = result.colors ?? .init()
            colors.primary = proposed
            result.colors = colors
        }
        guard result.hasContent else { return nil }
        result.analyzedPhotoID = revision
        if local?.taxonomyScores != nil { result.marqoAnalyzedPhotoID = revision }
        if cloud != nil { result.cloudAnalyzedPhotoID = revision }
        result.conflictingPhotoFields = disagreements.isEmpty ? nil : disagreements
        return result
    }
}

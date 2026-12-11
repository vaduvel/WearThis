import Accelerate
import Foundation

/// The separate Unified application uses the same engine in Debug and Release.
enum UnifiedRuntime {
    static let bundleID = "ro.wearthis.ios.unified"
    static var enabled: Bool {
        #if WEARTHIS_UNIFIED
        Bundle.main.bundleIdentifier == bundleID
        #else
        false
        #endif
    }

    static let bank: UnifiedRetrieval? = {
        guard enabled, let model = Bundle.main.url(forResource: "UnifiedRetrieval", withExtension: "json"),
              let digest = Bundle.main.url(forResource: "UnifiedRetrieval", withExtension: "sha256") else { return nil }
        return UnifiedRetrieval.load(model, checksum: digest)
    }()
}

struct UnifiedRunStatus: Equatable, Sendable {
    enum Advice: Equatable, Sendable { case local, gemini, localFallback(String) }
    let rulesAvailable: Bool
    let academyAvailable: Bool
    let checkpointAvailable: Bool
    let analyzedPhotos: Int
    let wardrobePhotos: Int
    var advice: Advice = .local
    var comparedFinalists = false

    var title: String {
        guard rulesAvailable else { return "Resursele de stil sunt indisponibile" }
        let source: String
        switch advice {
        case .local: source = "Inteligență locală"
        case .gemini: source = comparedFinalists ? "Gemini · comparație vizuală" : "Gemini · selecție Unified"
        case .localFallback(let reason): source = "Local · " + reason
        }
        if !academyAvailable { return source + " · Academy indisponibilă" }
        if !checkpointAvailable { return source + " · checkpoint vizual indisponibil" }
        if analyzedPhotos < wardrobePhotos { return source + " · analiză vizuală parțială" }
        return source
    }
}

struct UnifiedStylist {
    struct Evidence: Codable, Equatable, Sendable {
        let context, function, coherence, proportions, color, texture, style, preference: Double?
        let thermal: ThermalEvidence
        let walkingComfort: Double?
        let contextualPreference: Double?
        let seasonMismatches: Int
        let conflicts: [String]
        let contextConcerns: [String]
        let unknown: [String]

        var unverifiedFunction: Int {
            unknown.count { ["rainProtection", "walkingComfort", "thermalProperties", "strictDressCode", "coldFootwear", "windProtection"].contains($0) }
        }
    }

    struct ThermalEvidence: Codable, Equatable, Sendable {
        let fit: Double?
        let coverage: Double?
        let ventilation: Double?
        let windProtection: Int?
        let incompleteWarmth: Bool
        let guaranteedGap: Int
        var footCoverage: Int? = nil
        var footWarmth: Int? = nil
        var indoorFit: Double? = nil
    }

    private func confirmedWarmth(_ piece: FashionPiece) -> Int? {
        piece.intelligence.verifiedWarmth
    }

    private func rainProtection(_ piece: FashionPiece) -> Bool? {
        piece.intelligence.verifiedRainProtection
    }

    private func thermalEvidence(_ pieces: [FashionPiece]) -> ThermalEvidence {
        let upper = pieces.filter { [.top, .onePiece, .midLayer, .outerwear].contains($0.role) }
        let legs = pieces.first { $0.role == .bottom || $0.role == .onePiece }
        let footwear = pieces.first { $0.role == .footwear }
        let outer = upper.last { $0.role == .outerwear }
        let outside = context.conditions.exposure != .indoor
        let temperature = context.conditions.currentTemperature
        let windProtection = outer?.intelligence.level("wind_protection")
        let footWarmth = footwear.flatMap(confirmedWarmth)
        let foot = footwear.flatMap(footCoverage)
        guard let temperature, !upper.isEmpty else {
            return .init(fit: nil, coverage: nil, ventilation: nil, windProtection: windProtection,
                         incompleteWarmth: winterTransit && (foot == nil || footWarmth == nil || upper.contains { confirmedWarmth($0) == nil }),
                         guaranteedGap: 0, footCoverage: foot, footWarmth: footWarmth)
        }
        // The user-entered temperature describes the exposed part of a mixed
        // day. A removable coat is not part of its indoor warmth calculation.
        let comfortTemperature = context.effectiveTemperature ?? temperature
        let range = FashionScoring.thermalWarmthRange(comfortTemperature)
        let insulating = pieces.filter { $0.role != .footwear && $0.role != .accessory }
        let warmth = insulating.compactMap(confirmedWarmth)
        let missing = insulating.count - warmth.count
        let minimum = warmth.reduce(0, +)
        let maximum = minimum + 3 * missing
        let gap = max(0, range.lowerBound - maximum, minimum - range.upperBound)
        let coldFeetUnverified = outside && (freezingExposure || winterTransit) && (foot == nil || footWarmth == nil)
        let fit: Double? = !coldFeetUnverified && (missing == 0 || gap > 0)
            ? FashionRules.clamp(1 - Double(gap) / 4) : nil
        let torso = upper.compactMap { piece -> Int? in
            if piece.role != .onePiece, let level = piece.intelligence.level("coverage") { return level }
            switch piece.intelligence.choice("sleeve_length") {
            case "sleeveless": return 0
            case "short": return 1
            case "elbow", "three_quarter": return 2
            case "long": return 3
            default: return nil
            }
        }.max()
        let leg = legs.flatMap { piece -> Int? in
            if piece.role != .onePiece, let level = piece.intelligence.level("coverage") { return level }
            switch piece.intelligence.choice("length") {
            case "mini": return 0
            case "cropped": return 1
            case "midi": return 2
            case "maxi": return 3
            default: return nil
            }
        }
        let knownCoverage = [torso, leg, foot].compactMap { $0 }
        let coverage = outside && temperature <= FashionTemperature.cool.celsius && !knownCoverage.isEmpty
            ? knownCoverage.min().map { Double($0) / 3 } : nil
        let breathable = upper.compactMap { $0.intelligence.level("breathability") }
        // A known restrictive layer caps ventilation even when other layers are unknown.
        let ventilation = temperature >= 25 && (breathable.count == upper.count || breathable.contains(0))
            ? breathable.min().map { Double($0) / 3 } : nil
        return .init(fit: outside ? fit : nil, coverage: coverage, ventilation: ventilation,
                     windProtection: windProtection, incompleteWarmth: missing > 0 || coldFeetUnverified,
                     guaranteedGap: gap, footCoverage: foot, footWarmth: footWarmth, indoorFit: outside ? nil : fit)
    }

    struct Trace: Codable, Equatable, Sendable {
        var plans = 0
        var extensions = 0
        var evaluated = 0
        var edits = 0
        var academyRecipesRated = 0
        var academyCorrectionsRated = 0
        var academyRecipeIDs: Set<String> = []
        var academyCorrectionIDs: Set<String> = []
        var screenedExtensions = 0
        var visualExtensions = 0
        var hybridExtensions = 0
        var truncated = false
        var operations: Int { screenedExtensions + evaluated }
    }

    struct Verdict: Equatable, Sendable {
        let evidence: Evidence
        let severity: Int
        let findingCount: Int
        let retained: Int
        let newCorePieces: Int
        let extraLayers: Int
        let repeatPenalty: Double
        let rotationPenalty: Double
        let pieceCount: Int

        var isEligible: Bool { severity == 0 && !evidence.unknown.contains("coldFootwear") }
        var hasStyleEvidence: Bool {
            [evidence.coherence, evidence.proportions, evidence.color, evidence.texture, evidence.style].compactMap { $0 }.count >= 2
        }

        var hasPracticalCompromise: Bool {
            severity > 0 || evidence.seasonMismatches > 0 || !evidence.contextConcerns.isEmpty
                || evidence.thermal.guaranteedGap > 0 || evidence.unverifiedFunction > 0
        }

        private func smaller<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
            lhs == rhs ? .orderedSame : (lhs < rhs ? .orderedAscending : .orderedDescending)
        }

        func comparePractical(to other: Self) -> ComparisonResult {
            let left = evidence, right = other.evidence
            let priority = [
                smaller(severity, other.severity),
                smaller(left.thermal.guaranteedGap, right.thermal.guaranteedGap),
                smaller(left.seasonMismatches, right.seasonMismatches),
                smaller(left.contextConcerns.count, right.contextConcerns.count),
                smaller(left.unverifiedFunction, right.unverifiedFunction),
                UnifiedStylist.compareEvidence(left.function, right.function),
                UnifiedStylist.compareEvidence(left.walkingComfort, right.walkingComfort),
                UnifiedStylist.compareEvidence(left.thermal.fit, right.thermal.fit),
                UnifiedStylist.compareEvidence(left.thermal.coverage, right.thermal.coverage),
                UnifiedStylist.compareEvidence(left.thermal.ventilation, right.thermal.ventilation),
                UnifiedStylist.compareEvidence(left.thermal.indoorFit, right.thermal.indoorFit)
            ]
            return priority.first(where: { $0 != .orderedSame }) ?? .orderedSame
        }

        func compare(_ other: Self) -> ComparisonResult {
            let practical = comparePractical(to: other)
            if practical != .orderedSame { return practical }
            let left = evidence, right = other.evidence
            let priority = [
                UnifiedStylist.compareEvidence(left.context, right.context),
                smaller(other.hasStyleEvidence ? 1 : 0, hasStyleEvidence ? 1 : 0),
                smaller(findingCount, other.findingCount),
                UnifiedStylist.compareEvidence(left.coherence, right.coherence),
                smaller(other.retained, retained),
                smaller(repeatPenalty, other.repeatPenalty),
                UnifiedStylist.compareEvidence(left.contextualPreference, right.contextualPreference),
                smaller(other.newCorePieces, newCorePieces),
                smaller(extraLayers, other.extraLayers),
                UnifiedStylist.compareEvidence(left.style, right.style),
                UnifiedStylist.compareEvidence(left.proportions, right.proportions),
                UnifiedStylist.compareEvidence(left.color, right.color),
                UnifiedStylist.compareEvidence(left.texture, right.texture),
                UnifiedStylist.compareEvidence(left.preference, right.preference),
                smaller(rotationPenalty, other.rotationPenalty),
                smaller(pieceCount, other.pieceCount)
            ]
            return priority.first(where: { $0 != .orderedSame }) ?? .orderedSame
        }
    }

    struct Reviewed {
        let pieces: [FashionPiece]
        var result: OutfitCandidate
        let verdict: Verdict
        let findings: Set<String>
        let source: String?
        var evidence: Evidence { verdict.evidence }
        var severity: Int { verdict.severity }
    }

    struct Run {
        let result: RecommendationResult
        let generated: [Reviewed]
        let trace: Trace
    }

    private struct Plan {
        let order: [FashionRole]
        let lane: String
    }

    let inventory: [FashionPiece]
    let request: RecommendationRequest
    let taste: TasteSnapshot
    let wear: [WearRecord]
    let pack: ExpertKnowledgePack
    let bank: UnifiedRetrieval?
    let embeddings: [UUID: [Float]]

    private var context: RecommendationContext { request.context }
    private var needsLayer: Bool { request.intentionalLayering || context.conditions.wantsAdditionalLayer == true }

    private var winterTransit: Bool {
        context.season == .winter && context.conditions.exposure != .indoor && context.conditions.currentTemperature == nil
    }

    private var freezingExposure: Bool {
        context.conditions.exposure != .indoor && context.conditions.currentTemperature.map { $0 <= 0 } == true
    }

    private func footCoverage(_ piece: FashionPiece) -> Int? {
        if let coverage = piece.intelligence.level("coverage") { return coverage }
        switch piece.intelligence.choice("shaft_height") {
        case "ankle": return 2
        case "mid_calf", "knee_high", "over_knee": return 3
        default: break
        }
        switch piece.subtype {
        case .sandals: return 0
        case .balletFlats: return 1
        default: return nil
        }
    }

    private func footwearConflict(_ item: FashionPiece) -> String? {
        guard item.role == .footwear else { return nil }
        if inappropriateSandals(item) { return "exposedFootInWeather" }
        if freezingExposure {
            if footCoverage(item).map({ $0 < 2 }) == true { return "exposedFootInWeather" }
            if confirmedWarmth(item) == 0 { return "lightFootwearInCold" }
        }
        return nil
    }

    private func verifiedFootwear(_ item: FashionPiece) -> Bool {
        item.role == .footwear && footwearConflict(item) == nil
            && footCoverage(item).map { $0 >= 2 } == true && confirmedWarmth(item).map { $0 > 0 } == true
    }

    private func exposedFootwear(_ piece: FashionPiece) -> Bool {
        if let coverage = piece.intelligence.level("coverage") { return coverage < 2 }
        return piece.subtype.map { [.sandals, .balletFlats, .heels].contains($0) } ?? false
    }

    private func inappropriateSandals(_ piece: FashionPiece) -> Bool {
        guard piece.role == .footwear, piece.subtype == .sandals, context.conditions.exposure != .indoor else { return false }
        return context.conditions.rain || winterTransit || (context.conditions.currentTemperature.map { $0 <= 12 } ?? false)
    }

    private var targetFormality: Double? {
        if context.conditions.dressCode != nil { return context.targetFormality }
        if context.conditions.styleDirection == .formal { return FashionDressCode.event.formality }
        return context.targetFormality
    }

    private func formalityFit(_ pieces: [FashionPiece]) -> Double? {
        guard let target = targetFormality else { return nil }
        let core = pieces.filter(\.role.isCore)
        let distances = core.compactMap { $0.formality.map { abs($0 - target) } }
        // Missing formality on a core piece can otherwise make an outfit
        // look better simply by dropping its worst possible match.
        guard distances.count == core.count, let worst = distances.max() else { return nil }
        // A single highly mismatched core piece carries more weight than the
        // fit of a bag or a second jacket. Retain the ensemble's average fit.
        return FashionRules.clamp(1 - (worst + distances.reduce(0, +) / Double(distances.count)) / 1.5)
    }

    private func warmWinterOuter(_ piece: FashionPiece) -> Bool {
        (confirmedWarmth(piece) ?? 0) >= 2 && StyleLayering.roles(for: piece).contains(.outerwear)
    }

    private func compatibleLocks(_ pending: ArraySlice<FashionPiece>, placed: [FashionPiece] = []) -> Bool {
        guard let item = pending.first else { return true }
        return StyleLayering.roles(for: item).contains { role in
            let next = placed + [item.withRole(role)]
            return FashionTemplate.canKeep(next, stacked: needsLayer)
                && compatibleLocks(pending.dropFirst(), placed: next)
        }
    }

    private func plans(scope: [FashionRole: [FashionPiece]], locked: [FashionPiece]) -> [Plan] {
        let mandatoryRoles = locked.map(\.role)
        let protection = context.conditions.exposure != .indoor &&
            (context.conditions.rain || (context.conditions.currentTemperature.map { $0 <= 5 } ?? false))
        var layerChoices: [[FashionRole]] = [[], [.midLayer], [.outerwear], [.midLayer, .outerwear]]
        if needsLayer, let mids = scope[.midLayer], mids.count >= 2,
           mids.contains(where: { ($0.intelligence.level("layering_capacity") ?? 0) >= 2 }) {
            layerChoices += [[.midLayer, .midLayer], [.midLayer, .midLayer, .outerwear]]
        }
        let accessoryLocks = mandatoryRoles.filter { $0 == .accessory }.count
        var result: [Plan] = []
        for layers in layerChoices {
            if needsLayer && layers.isEmpty { continue }
            if context.conditions.exposure != .indoor && context.conditions.rain && !layers.contains(.outerwear) { continue }
            // Outer layers are conditional on exposure, core roles on the
            // available wardrobe. The alternative plans are composed from roles.
            for base in FashionTemplate.bases {
                for addAccessory in [false, true] {
                    let accessoryCount = accessoryLocks + (addAccessory && accessoryLocks < 2 ? 1 : 0)
                    if addAccessory && accessoryLocks == 2 { continue }
                    let structure = base + layers + Array(repeating: FashionRole.accessory, count: accessoryCount)
                    guard structure.count <= FashionTemplate.capacity,
                          structure.allSatisfy({ !(scope[$0] ?? []).isEmpty }),
                          locked.allSatisfy({ item in
                              structure.contains(where: { role in scope[role]?.contains { $0.id == item.id } == true })
                          }) else { continue }
                    let ordered = structure.sorted { left, right in
                        func priority(_ role: FashionRole) -> Int {
                            if locked.contains(where: { $0.role == role }) { return -2 }
                            if protection && role == .outerwear { return -1 }
                            return structure.firstIndex(of: role) ?? 0
                        }
                        return priority(left) < priority(right)
                    }
                    result.append(.init(order: ordered, lane: "context"))
                    if bank != nil && !embeddings.isEmpty {
                        result.append(.init(order: ordered, lane: "visual"))
                        let anchor = ordered.first ?? .top
                        let alternative = protection && layers.contains(.outerwear) ? FashionRole.footwear : (
                            base.contains(.bottom) ? .bottom : .footwear)
                        let first = locked.isEmpty && ordered.contains(alternative) ? alternative : anchor
                        var reversed = ordered
                        if let index = reversed.firstIndex(of: first) { reversed.insert(reversed.remove(at: index), at: 0) }
                        result.append(.init(order: reversed, lane: "hybrid"))
                    }
                }
            }
        }
        // Keep useful plan coverage even when the requested budget is small.
        return result
    }

    private func identity(_ pieces: [FashionPiece]) -> String {
        let canonical = pieces.map { $0.role.rawValue + ":" + $0.id.uuidString }.sorted().joined(separator: "|")
        let mids = pieces.filter { $0.role == .midLayer }
        return mids.count > 1 ? canonical + "|" + mids.map { $0.id.uuidString }.joined(separator: ":") : canonical
    }

    private func itemKey(_ item: FashionPiece) -> String {
        let facts = ["fit", "length", "closure", "pattern", "fabric", "surface_texture"].map {
            item.intelligence.choice($0) ?? ""
        }
        let shape = [item.silhouette?.rawValue ?? "", item.length?.rawValue ?? "", item.pattern?.rawValue ?? ""]
        let roles = [item.intelligence.canonicalType ?? "", item.subtype?.rawValue ?? "", item.garment.color.rawValue]
        let seasons = item.seasons.map(\.rawValue).sorted().joined(separator: ",")
        let identity = [item.garment.photoDigest ?? "", item.id.uuidString]
        return (roles + shape + facts + [seasons] + identity).joined(separator: "|")
    }

    private func stableKey(_ pieces: [FashionPiece]) -> String {
        pieces.map { $0.role.rawValue + ":" + itemKey($0) }.sorted().joined(separator: "|")
    }

    private func contribution(of item: FashionPiece, to prefix: [FashionPiece], intent: StylingIntent,
                              rotation: FashionRotation) -> Double {
        var terms: [Double] = [rotation.itemRecency(item.id)]
        if !item.styles.isEmpty { terms.append(item.styles.isDisjoint(with: intent.styles) ? 0 : 1) }
        if let value = item.formality, let target = targetFormality, item.role != .accessory {
            terms.append(1 - abs(target - value))
        }
        for existing in prefix {
            if let relation = FashionCompatibility.pair(existing, item, context: context).score { terms.append(relation) }
            if let color = FashionColor.outfitHarmony(existing.palette, item.palette, accent: item.role == .accessory) {
                terms.append(color)
            }
        }
        return terms.reduce(0, +) / Double(terms.count)
    }

    private func position(_ pieces: [FashionPiece]) -> [FashionPiece]? {
        let layers = pieces.contains { $0.role == .midLayer || $0.role == .outerwear }
        if needsLayer && !layers { return nil }
        if !layers { return FashionTemplate.isComplete(pieces) ? FashionTemplate.sorted(pieces) : nil }
        let placements = pieces.map { StyleLayering.Placement(garmentID: $0.id, role: $0.role) }
        return StyleLayering.arranged(pieces, placements: placements)
    }

    private func facts(_ pieces: [FashionPiece], quality: FashionQuality, intent: StylingIntent,
                       outfit: Outfit) -> (Int, Evidence) {
        let outdoor = context.conditions.exposure != .indoor
        let rain = outdoor && context.conditions.rain
        let longWalk = context.conditions.needsWalkingComfort
        let shell = pieces.first { $0.role == .outerwear }
        let shoes = pieces.first { $0.role == .footwear }
        let inner = pieces.first { $0.role == .top || $0.role == .onePiece }
        let core = pieces.filter(\.role.isCore)
        let thermal = thermalEvidence(pieces)
        var conflicts = [String]()
        var unknown = [String]()
        if let season = context.requiredSeason, pieces.contains(where: { !$0.isSeasonal(season) }) {
            conflicts.append("strictSeason")
        }
        if pieces.contains(where: { !FashionEligibility.fitsDressCode($0, in: context) }) {
            conflicts.append("strictDressCode")
        }
        if rain {
            for item in [shell, shoes] {
                let protection = item.flatMap(rainProtection)
                if item == nil || protection == false { conflicts.append("rainProtection") }
                else if protection == nil { unknown.append("rainProtection") }
            }
        }
        if let conflict = shoes.flatMap(footwearConflict) { conflicts.append(conflict) }
        if freezingExposure && (shoes.map(verifiedFootwear) != true) { unknown.append("coldFootwear") }
        if freezingExposure && shell == nil && !pieces.contains(where: {
            $0.role == .midLayer && $0.intelligence.level("wind_protection").map { $0 >= 2 } == true
                && confirmedWarmth($0).map { $0 >= 2 } == true
        }) { conflicts.append("missingColdLayer") }
        if let layerFit = StyleLayering.unverifiedFit(in: pieces) { conflicts.append(layerFit.rawValue) }
        if thermal.incompleteWarmth { unknown.append("thermalProperties") }
        if pieces.contains(where: { !$0.intelligence.conflictingFields.isEmpty }) { unknown.append("contradictoryAttributes") }
        let comfort = longWalk ? shoes?.intelligence.walkingComfort : nil
        if longWalk && comfort == false { conflicts.append("walkingComfort") }
        if longWalk && comfort == nil { unknown.append("walkingComfort") }
        if freezingExposure, let minutes = context.conditions.outdoorMinutes, minutes >= 30 {
            if (thermal.coverage ?? 1) < 0.5 { conflicts.append("extendedColdCoverage") }
            if thermal.windProtection == nil { unknown.append("windProtection") }
        }
        if pieces.filter({ $0.role == .midLayer || $0.role == .outerwear }).contains(where: {
            $0.intelligence.level("layering_capacity") == nil
        }) { unknown.append("physicalLayerFit") }
        if targetFormality != nil && core.contains(where: { $0.formality == nil }) {
            unknown.append("dressCode")
            if context.conditions.strictDressCode { unknown.append("strictDressCode") }
        }
        let stylePieces = core.filter { !$0.styles.isEmpty }
        let style = stylePieces.isEmpty ? nil : Double(stylePieces.filter { !$0.styles.isDisjoint(with: intent.styles) }.count) / Double(stylePieces.count)
        let proportions = inner.flatMap { a in pieces.first { $0.role == .bottom }.flatMap { FashionCompatibility.proportions(a, $0) } }
        let texture = pieces.indices.flatMap { i in pieces.dropFirst(i + 1).compactMap { FashionCompatibility.materials(pieces[i], $0) } }
        let knownColor = pieces.filter { !$0.palette.isEmpty }.count
        let seasonMismatches = pieces.count { piece in
            guard let season = context.season, let evidence = piece.intelligence.seasonalEvidence else { return false }
            return !evidence.contains(season)
        }
        if seasonMismatches > 0, freezingExposure, context.requiredSeason == nil, let season = context.season,
           thermal.fit != 1, pieces.contains(where: { piece in
               guard let chosen = piece.garment.seasons, !chosen.isEmpty, !chosen.contains(season) else { return false }
               return !rain || rainProtection(piece) != true
           }) {
            conflicts.append("outsideSeasonWithoutEvidence")
        }
        let features = TasteFeatures(pieces: pieces, wearStyles: outfit.activeWearStyles)
        let preference = taste.personalWeight(in: context) > 0 ? taste.preference(features, in: context) : nil
        let rainLevels = rain ? [shell, shoes].compactMap { $0.flatMap(rainProtection) } : []
        let functional = rainLevels.count == 2 ? Double(rainLevels.filter { $0 }.count) / 2 : nil
        let color = knownColor >= 2 ? quality.color : nil
        let evidence = Evidence(context: formalityFit(pieces), function: functional, coherence: quality.complementarity.coreCoherence,
                                proportions: proportions, color: color,
                                texture: texture.isEmpty ? nil : texture.reduce(0, +) / Double(texture.count), style: style,
                                preference: preference, thermal: thermal, walkingComfort: comfort.map { $0 ? 1 : 0 },
                                contextualPreference: taste.contextualPreference(features, in: context),
                                seasonMismatches: seasonMismatches,
                                conflicts: conflicts.sorted(), contextConcerns: contextConcerns(pieces, intent: intent),
                                unknown: Array(Set(unknown)).sorted())
        return (conflicts.count, evidence)
    }

    /// Soft deductions for observable construction and use. These do not
    /// turn a category into a claim about dress-code eligibility or weather protection.
    private func footwearConcerns(_ shoes: FashionPiece, intent: StylingIntent) -> [String] {
        let outside = context.conditions.exposure != .indoor
        let cold = outside && (context.conditions.currentTemperature.map { $0 <= 5 } ?? false)
        let rain = outside && context.conditions.rain
        let longWalk = context.conditions.needsWalkingComfort
        let lowShoe = shoes.subtype.map { [.heels, .balletFlats, .loafers].contains($0) } ?? false
        let coverage = shoes.intelligence.level("coverage")
        var concerns: [String] = []
        if intent.officeSportFootwear(shoes) { concerns.append("officeSportFootwear") }
        if longWalk && shoes.intelligence.walkingComfort != true && shoes.subtype == .heels {
            concerns.append("heelsForExtendedWalking")
        }
        if (cold && (coverage.map { $0 < 2 } ?? (lowShoe || shoes.subtype == .sneakers)))
            || (rain && lowShoe && rainProtection(shoes) != true) || (winterTransit && exposedFootwear(shoes)) {
            concerns.append("lowFootCoverage")
        }
        if (cold || winterTransit), confirmedWarmth(shoes) == 0 { concerns.append("lightFootwearInCold") }
        return concerns
    }

    private func contextConcerns(_ pieces: [FashionPiece], intent: StylingIntent) -> [String] {
        let conditions = context.conditions
        let outside = conditions.exposure != .indoor
        let cold = outside && (context.conditions.currentTemperature.map { $0 <= 5 } ?? false)
        let rain = outside && conditions.rain
        let longWalk = conditions.needsWalkingComfort
        let shoes = pieces.first { $0.role == .footwear }
        let base = pieces.first { $0.role == .onePiece }
        let bottom = pieces.first { $0.role == .bottom } ?? base
        let top = pieces.first { $0.role == .top } ?? base
        let layers = pieces.filter { $0.role == .midLayer || $0.role == .outerwear }
        var concerns = shoes.map { footwearConcerns($0, intent: intent) } ?? []
        if intent.office,
           base?.subtype == .eveningDress {
            concerns.append("occasionSpecificDress")
        }
        if longWalk && base?.subtype == .eveningDress { concerns.append("occasionSpecificDress") }
        if winterTransit {
            let outer = layers.first { $0.role == .outerwear }
            if let outer {
                if confirmedWarmth(outer).map({ $0 < 2 }) == true {
                    concerns.append("winterOuterLayer")
                }
            } else if conditions.exposure == .outdoor || inventory.contains(where: {
                $0.garment.isAvailable && !request.excludedIDs.contains($0.id)
                    && request.poolIDs?.contains($0.id) != false && FashionEligibility.allows($0, in: context)
                    && (warmWinterOuter($0) || [.coat, .pufferJacket].contains($0.subtype)
                        && confirmedWarmth($0) == nil)
            }) {
                concerns.append("winterOuterLayer")
            }
        }
        if cold && !layers.contains(where: { $0.role == .outerwear }) { concerns.append("coldOuterLayer") }
        if cold, let bottom {
            if bottom.role == .bottom, confirmedWarmth(bottom) == 0 { concerns.append("lightLowerBodyInCold") }
            let coverage = bottom.intelligence.level("coverage")
            let short = bottom.length == .cropped || bottom.subtype == .shorts
            if coverage.map({ $0 < 2 }) ?? short {
                concerns.append("lowLowerBodyCoverage")
            } else if coverage == nil && bottom.length != .longline &&
                        (bottom.role == .onePiece || bottom.garment.category == .skirts) {
                // A skirt or dress with an unknown hem needs a coverage check.
                // Keep it eligible, including when it is a required item.
                concerns.append("lowerBodyCoverageUnverified")
            }
        }
        if cold && needsLayer, !layers.contains(where: { $0.role == .midLayer }),
           top.flatMap(confirmedWarmth) == 0 {
            concerns.append("lightBaseUnderOuterwear")
        }
        if conditions.exposure == .indoor, context.conditions.currentTemperature.map({ $0 >= 18 }) != false, layers.contains(where: {
            $0.role == .outerwear && ($0.subtype == .coat || $0.subtype == .pufferJacket || $0.subtype == .rainShell)
        }) {
            concerns.append("outdoorLayerIndoors")
        }
        if outside && (context.conditions.currentTemperature.map { $0 >= 25 } ?? false) {
            let requestedLayers = needsLayer || rain ? 1 : 0
            if layers.count > requestedLayers { concerns.append("optionalLayersInHeat") }
            if let top, let warmth = confirmedWarmth(top), warmth >= 2 {
                concerns.append("heavyBaseInHeat")
            }
        }
        return Array(Set(concerns)).sorted()
    }

    /// Optional values carry an explicit evidence-presence tie-break. A
    /// missing value never gets a number. This remains a total ordering.
    static func compareEvidence(_ lhs: Double?, _ rhs: Double?) -> ComparisonResult {
        let left = lhs.flatMap { $0.isFinite ? $0 : nil }
        let right = rhs.flatMap { $0.isFinite ? $0 : nil }
        switch (left, right) {
        case let (.some(a), .some(b)):
            if a == b { return .orderedSame }
            return a > b ? .orderedAscending : .orderedDescending
        case (.some, nil): return .orderedAscending
        case (nil, .some): return .orderedDescending
        case (nil, nil): return .orderedSame
        }
    }

    private func better(_ a: Reviewed, _ b: Reviewed) -> Bool {
        let order = a.verdict.compare(b.verdict)
        if order != .orderedSame { return order == .orderedAscending }
        let leftKey = stableKey(a.pieces), rightKey = stableKey(b.pieces)
        if leftKey != rightKey { return leftKey < rightKey }
        return a.result.outfit.stylingIdentity < b.result.outfit.stylingIdentity
    }

    func rankReviews(_ reviewed: [Reviewed]) -> [Reviewed] {
        var selectedOutfits = Set<Set<UUID>>()
        let ranked = reviewed.filter {
            $0.verdict.isEligible && (request.mode != .regenerate || $0.result.meetsQualityFloor(request.minimumQuality))
        }.sorted(by: better)
            .filter { selectedOutfits.insert($0.result.outfit.pieces).inserted }
        // The season cannot override known thermal requirements. An in-season
        // alternative can displace an out-of-season one with the same or worse
        // thermal evidence.
        guard let bestSeasonal = ranked.first(where: { $0.evidence.seasonMismatches == 0 }) else { return ranked }
        return ranked.filter {
            $0.evidence.seasonMismatches == 0 ||
                $0.evidence.thermal.guaranteedGap < bestSeasonal.evidence.thermal.guaranteedGap
        }
    }

    func selectedReviews(_ reviewed: [Reviewed]) -> [Reviewed] {
        selectFromRanking(rankReviews(reviewed))
    }

    func selectFromRanking(_ ranked: [Reviewed]) -> [Reviewed] {
        let limit = max(0, min(50, request.limit))
        guard request.mode == .packing, limit > 0 else { return Array(ranked.prefix(limit)) }
        let qualified = ranked.filter { $0.result.meetsQualityFloor(request.minimumQuality) }
        // A trip needs alternatives with different pieces to respect per-item
        // use limits. Keep the same verdict order inside the selected pool.
        var coreItems: Set<UUID> = []
        var indices: Set<Int> = []
        for (index, row) in qualified.enumerated() where indices.count < limit {
            if index == 0 || !row.result.coreIDs.isSubset(of: coreItems) {
                coreItems.formUnion(row.result.coreIDs)
                indices.insert(index)
            }
        }
        for index in qualified.indices where indices.count < limit { indices.insert(index) }
        return indices.sorted().map { qualified[$0] }
    }

    func visualFinalists(in ranked: [Reviewed], limit: Int) -> [Reviewed] {
        guard let best = ranked.first else { return [] }
        return Array(ranked.prefix(limit).prefix { candidate in
            candidate.verdict.comparePractical(to: best.verdict) == .orderedSame &&
                candidate.evidence.contextConcerns == best.evidence.contextConcerns &&
                candidate.result.limited == best.result.limited &&
                candidate.verdict.repeatPenalty == best.verdict.repeatPenalty &&
                candidate.verdict.retained == best.verdict.retained
        })
    }

    private func review(_ input: [FashionPiece], intent: StylingIntent, critic: PFIEExpertExperiment,
                        rotation: FashionRotation, previous: Set<UUID>, oldPieces: [FashionPiece],
                        forbidden: Set<Set<UUID>>, source: String? = nil,
                        suggestedStyles: [UUID: OutfitWearStyle] = [:]) -> Reviewed? {
        let ids = Set(input.map(\.id))
        guard request.requiredIDs.isSubset(of: ids), ids != previous, !forbidden.contains(ids),
              let pieces = position(input) else { return nil }
        if let refinement = request.refinement, refinement.improvement(from: oldPieces, to: pieces, warmth: confirmedWarmth) == nil { return nil }
        let baseQuality = FashionScoring.quality(pieces, context: context, wholeOutfitColor: true)
        var outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: pieces.map(\.id))
        if pieces.contains(where: { $0.role == .midLayer || $0.role == .outerwear }) {
            outfit.layering = pieces.map { .init(garmentID: $0.id, role: $0.role) }
        }
        if request.intentionalLayering { outfit.requestedLayering = true }
        for (id, style) in suggestedStyles where request.retainedWearStyleSource?.activeWearStyles[id] == nil {
            outfit.setWearStyle(style, for: id)
        }
        if let reference = request.retainedWearStyleSource { outfit.retainWearStyles(from: reference) }
        let diagnostics = critic.diagnostics(pieces, request: request, mode: .verifiedOntologyShadow, wearStyles: outfit.activeWearStyles)
        let hits = diagnostics.filter { $0.state == .hit && $0.id != "academy-critic-styling-actions" }
        let (severity, evidence) = facts(pieces, quality: baseQuality, intent: intent, outfit: outfit)
        let quality = FashionQuality(style: baseQuality.style, color: baseQuality.color, occasion: evidence.context,
                                     weather: evidence.thermal.fit, layering: baseQuality.layering,
                                     coverage: baseQuality.coverage, complementarity: baseQuality.complementarity)
        var reasons = FashionScoring.reasons(pieces, quality: quality, context: context)
        if !request.requiredIDs.isEmpty { reasons.append(.retainedSelection) }
        let estimate = taste.estimate(TasteFeatures(pieces: pieces, wearStyles: outfit.activeWearStyles), in: context)
        if estimate.previousChoices { reasons.append(.personalPreference) }
        if estimate.conditionsFeedback { reasons.append(.personalConditions) }
        if context.conditions.exposure != .indoor && context.conditions.rain {
            reasons.removeAll { $0 == .missingRainLayer || $0 == .suitableRain }
            if evidence.conflicts.contains("rainProtection") { reasons.append(.missingRainLayer) }
            else if evidence.function.map({ $0 >= 2.0 / 3.0 }) == true { reasons.append(.suitableRain) }
        }
        if evidence.conflicts.contains("strictDressCode") {
            reasons.removeAll { $0 == .suitableFormality }
            reasons.append(.stylingCompromise(RecommendationIssue.strictConstraintConflict.title))
        }
        if evidence.contextConcerns.contains("winterOuterLayer") || evidence.contextConcerns.contains("coldOuterLayer") {
            reasons.removeAll { $0 == .suitableTemperature }
        }
        if evidence.conflicts.contains("walkingComfort") {
            reasons.append(.stylingCompromise("Încălțămintea este marcată ca nepotrivită pentru mers îndelungat."))
        }
        reasons += evidence.conflicts.compactMap(StyleLayering.UnverifiedFit.init(rawValue:))
            .map { .stylingCompromise($0.title) }
        if evidence.conflicts.contains("exposedFootInWeather") {
            reasons.append(.stylingCompromise("Încălțămintea lasă prea mult din picior descoperit pentru ieșirea în frig sau ploaie."))
        }
        if evidence.conflicts.contains("outsideSeasonWithoutEvidence") {
            reasons.append(.stylingCompromise("Piesele din alt sezon au nevoie de dovezi suplimentare de confort pentru exterior."))
        }
        if evidence.contextConcerns.contains("winterOuterLayer") || evidence.contextConcerns.contains("coldOuterLayer") {
            reasons.removeAll { $0 == .missingColdLayer }
            reasons.append(.stylingCompromise("Ținuta are nevoie de un strat exterior potrivit pentru condițiile alese."))
        }
        if evidence.contextConcerns.contains("lightFootwearInCold") || evidence.conflicts.contains("lightFootwearInCold") {
            reasons.append(.stylingCompromise("Încălțămintea este marcată ca ușoară. Pentru exterior, verifică dacă ai o pereche mai călduroasă."))
        }
        if evidence.contextConcerns.contains("officeSportFootwear") {
            reasons.append(.stylingCompromise("Pantofii sport dau ținutei de birou o direcție mai relaxată."))
        }
        if evidence.thermal.guaranteedGap > 0 || !verdictIsSeasonal(pieces)
            || evidence.contextConcerns.contains(where: { ["winterOuterLayer", "lightFootwearInCold", "lowFootCoverage"].contains($0) }) {
            reasons.removeAll {
                if case .seasonal = $0 { return true }
                return false
            }
        }
        if evidence.unknown.contains("dressCode") {
            reasons.removeAll { $0 == .suitableFormality }
        }
        if evidence.contextConcerns.contains("occasionSpecificDress") {
            reasons.removeAll { $0 == .suitableFormality }
            reasons.append(.stylingCompromise("Rochia de seară poate fi prea festivă pentru activitatea aleasă."))
        }
        if evidence.contextConcerns.contains("lowFootCoverage") {
            reasons.append(.stylingCompromise("Pentru condițiile alese, o încălțăminte cu mai multă acoperire poate fi mai potrivită."))
        }
        if evidence.contextConcerns.contains("lowerBodyCoverageUnverified") {
            reasons.append(.stylingCompromise("Verifică dacă lungimea piesei și straturile oferă suficientă acoperire la exterior."))
        }
        if evidence.unknown.contains("rainProtection") {
            reasons.append(.stylingCompromise("Protecția la ploaie trebuie confirmată pentru piesele propuse."))
        }
        if evidence.unknown.contains("thermalProperties") || evidence.contextConcerns.contains("lowFootCoverage") {
            reasons.removeAll { $0 == .suitableTemperature }
            reasons.append(.stylingCompromise("Confortul termic depinde de grosimea și căldura pieselor din dulap."))
        }
        if evidence.thermal.guaranteedGap > 0 {
            reasons.removeAll { $0 == .suitableTemperature }
            reasons.append(.stylingCompromise("Căldura confirmată a straturilor nu se încadrează în intervalul orientativ pentru temperatura aleasă."))
        }
        if evidence.unknown.contains("walkingComfort") {
            reasons.append(.stylingCompromise("Verifică dacă încălțămintea îți este comodă pentru mers îndelungat."))
        }
        if evidence.unknown.contains("windProtection") {
            reasons.append(.stylingCompromise("Protecția la vânt a stratului exterior trebuie confirmată pentru timpul petrecut afară."))
        }
        if evidence.unknown.contains("contradictoryAttributes") {
            reasons.append(.stylingCompromise("Unele atribute ale pieselor au valori contradictorii care merită verificate în Dulap."))
        }
        if evidence.unknown.contains("physicalLayerFit") {
            reasons.append(.stylingCompromise("Verifică libertatea de mișcare când probezi straturile."))
        }
        if evidence.unknown.contains("coldFootwear") {
            reasons.append(.stylingCompromise(RecommendationIssue.weatherFootwear(unknown: true).title))
        }
        let layers = pieces.filter { $0.role == .midLayer || $0.role == .outerwear }.count
        let warmWeather = context.effectiveTemperature.map { $0 >= 18 } ?? false
        let requestedLayers = needsLayer || context.conditions.rain || winterTransit ? 1 : 0
        let preferFewerLayers = context.conditions.wantsAdditionalLayer == false
        let verdict = Verdict(evidence: evidence, severity: severity, findingCount: hits.count,
                              retained: ids.intersection(request.preferredIDs).count,
                              newCorePieces: previous.isEmpty || request.refinement != nil ? 0
                                  : pieces.count { $0.role.isCore && !previous.contains($0.id) },
                              extraLayers: warmWeather || winterTransit || preferFewerLayers ? max(0, layers - requestedLayers) : 0,
                              repeatPenalty: taste.repeatPenalty(for: outfit, in: context),
                              rotationPenalty: rotation.penalty(ids) + (1 - rotation.score(ids)), pieceCount: pieces.count)
        if let finding = hits.first { reasons.append(.stylingCompromise(finding.localizedExplanation)) }
        if !verdict.hasStyleEvidence {
            reasons.append(.stylingCompromise("Pentru această combinație, avem prea puține detalii pentru a confirma coerența stilistică."))
        }
        if verdict.hasPracticalCompromise || !verdict.hasStyleEvidence || quality.aestheticScore < request.minimumQuality {
            reasons.insert(.limitedMatch, at: 0)
        }
        let result = OutfitCandidate(outfit: outfit, coreIDs: Set(pieces.filter(\.role.isCore).map(\.id)),
                                     quality: quality, score: quality.score, reasons: reasons, unifiedVerdict: verdict)
        return Reviewed(pieces: pieces, result: result, verdict: verdict, findings: Set(hits.map(\.id)), source: source)
    }

    private func verdictIsSeasonal(_ pieces: [FashionPiece]) -> Bool {
        guard let season = context.season else { return true }
        return pieces.allSatisfy { $0.intelligence.seasonalEvidence?.contains(season) == true }
    }

    func presentation(_ row: Reviewed) -> OutfitCandidate {
        let candidate = row.result
        let suggestions = PFIEExpertExperiment(pack: pack).stylingAlternatives(
            candidate.outfit, original: row.pieces, wear: wear, request: request, limit: 1
        )
        return OutfitCandidate(outfit: candidate.outfit, coreIDs: candidate.coreIDs, quality: candidate.quality,
                               score: candidate.score, reasons: candidate.reasons + suggestions.map { .styling($0.explanation) },
                               unifiedVerdict: row.verdict, usesGemini: candidate.usesGemini,
                               comparedByGemini: candidate.comparedByGemini)
    }

    func reviewExisting(_ candidates: [[FashionPiece]], includingConflicts: Bool = false) -> [Reviewed] {
        evaluateExisting(candidates.map { ($0, [:]) }, includingConflicts: includingConflicts)
    }

    func evaluateExisting(_ candidates: [(pieces: [FashionPiece], styles: [UUID: OutfitWearStyle])],
                          includingConflicts: Bool = false) -> [Reviewed] {
        let rotation = FashionRotation(records: wear, context: context, avoiding: request.avoiding)
        let previous = request.previous?.pieces ?? []
        let oldPieces = inventory.filter { previous.contains($0.id) }
        let forbidden = request.shown.union(request.excludedOutfits)
        let intent = StylingIntent(request: request, available: inventory, taste: taste)
        let critic = PFIEExpertExperiment(pack: pack)
        return candidates.compactMap { input, styles in
            guard input.allSatisfy({ item in
                item.garment.isAvailable && !request.excludedIDs.contains(item.id) &&
                    (request.poolIDs?.contains(item.id) ?? true)
                    && (includingConflicts || FashionEligibility.allows(item, in: context))
            }) else { return nil }
            return review(input, intent: intent, critic: critic, rotation: rotation,
                          previous: previous, oldPieces: oldPieces, forbidden: forbidden, suggestedStyles: styles)
        }
    }

    func run() -> Run {
        var trace = Trace()
        func empty(_ issue: RecommendationIssue) -> Run {
            .init(result: .init(issue: issue, approximate: trace.truncated, operations: trace.operations), generated: [], trace: trace)
        }
        let limit = min(FashionRules.operationsLimit, request.operationLimit)
        guard !Task.isCancelled else { return empty(.cancelled) }
        guard request.limit > 0, limit > 0 else { return empty(.searchLimit) }
        let usable = inventory.filter { $0.garment.isAvailable && !request.excludedIDs.contains($0.id) &&
            (request.poolIDs?.contains($0.id) ?? true) }
        let locks = usable.filter { request.requiredIDs.contains($0.id) }
        guard locks.count == request.requiredIDs.count else { return empty(.lockedItemUnavailable) }
        guard locks.allSatisfy({ $0.role != .unknown }) else { return empty(.needsCategory) }
        if let layerFit = StyleLayering.unverifiedFit(betweenLocked: locks) { return empty(.layerFitUnconfirmed(layerFit)) }
        guard locks.count <= FashionTemplate.capacity,
              compatibleLocks(locks[...]) else { return empty(.invalidLockCombination) }
        guard locks.allSatisfy({ FashionEligibility.fitsDressCode($0, in: context) }) else { return empty(.strictConstraintConflict) }
        if let season = context.requiredSeason, !locks.allSatisfy({ $0.isSeasonal(season) }) {
            return empty(.strictSeasonConflict(season))
        }
        let classified = usable.filter { $0.role != .unknown }
        let eligible = classified.filter { FashionEligibility.allows($0, in: context) }
        if let shoe = locks.first(where: { $0.role == .footwear }) {
            if footwearConflict(shoe) != nil {
                return empty(.lockedContextConflict(piece: shoe.garment.title,
                    reason: "Încălțămintea nu oferă acoperirea sau protecția cerută pentru exterior."))
            }
            if freezingExposure && !verifiedFootwear(shoe) {
                return empty(.lockedContextConflict(piece: shoe.garment.title,
                    reason: RecommendationIssue.weatherFootwear(unknown: true).title))
            }
        }
        let footwear = eligible.filter { $0.role == .footwear }
        if freezingExposure, !footwear.isEmpty, !footwear.contains(where: verifiedFootwear) {
            return empty(.weatherFootwear(unknown: footwear.contains { footwearConflict($0) == nil }))
        }
        if !footwear.isEmpty && footwear.allSatisfy({ footwearConflict($0) != nil }) {
            return empty(.weatherOrActivityConflict)
        }
        let available = eligible.filter {
            footwearConflict($0) == nil && (!freezingExposure || $0.role != .footwear || verifiedFootwear($0))
        }.sorted { itemKey($0) < itemKey($1) }
        let roles = Set(classified.flatMap(StyleLayering.roles(for:)))
        if !FashionTemplate.bases.contains(where: { Set($0).isSubset(of: roles) }) {
            let missing = FashionTemplate.bases.map { $0.filter { !roles.contains($0) } }.min { $0.count < $1.count } ?? []
            return empty(.insufficientWardrobe(missing, season: nil))
        }
        let intent = StylingIntent(request: request, available: available, taste: taste)
        let critic = PFIEExpertExperiment(pack: pack)
        let forbidden = request.shown.union(request.excludedOutfits)
        let previous = request.previous?.pieces ?? []
        let oldPieces = inventory.filter { previous.contains($0.id) }
        let rotation = FashionRotation(records: wear, context: context, avoiding: request.avoiding)
        var scope = [FashionRole: [FashionPiece]]()
        for item in available {
            for role in StyleLayering.roles(for: item) { scope[role, default: []].append(item.withRole(role)) }
        }
        let eligibleRoles = Set(scope.keys)
        if !FashionTemplate.bases.contains(where: { Set($0).isSubset(of: eligibleRoles) }) {
            if let season = context.requiredSeason { return empty(.strictSeasonConflict(season)) }
            if context.conditions.strictDressCode { return empty(.strictConstraintConflict) }
        }
        if context.conditions.rain, context.conditions.exposure != .indoor {
            let missing = [FashionRole.outerwear, .footwear].filter { role in
                !(scope[role] ?? []).contains { rainProtection($0) != false }
            }
            if !missing.isEmpty { return empty(.rainProtectionMissing(missing)) }
            if let locked = locks.first(where: { item in
                (item.role == .footwear || item.role == .outerwear) && rainProtection(item) == false
            }) {
                return empty(.lockedContextConflict(piece: locked.garment.title,
                    reason: "Piesa este marcată ca nepotrivită pentru ploaie."))
            }
        }
        let structures = plans(scope: scope, locked: locks)
        trace.plans = structures.count
        let contextVector = UnifiedRetrieval.contextVector(context)
        var modelVectors = [String: [UUID: [Float]]]()
        var unitVectors = modelVectors
        for lane in ["visual", "hybrid"] {
            guard let bank, let head = bank.models[lane] else { continue }
            let vectors = Dictionary(uniqueKeysWithValues: available.compactMap { item -> (UUID, [Float])? in
                guard let image = embeddings[item.id], MarqoLocalEmbeddingCache.isValid(image) else { return nil }
                return (item.id, head.article(image, tokens: lane == "hybrid" ? bank.descriptors(item) : nil))
            })
            modelVectors[lane] = vectors
            unitVectors[lane] = vectors.mapValues(UnifiedRetrieval.Head.unit)
        }
        var seen = Set<String>()
        var reviewed = [Reviewed]()
        var reviewedIdentities = Set<String>()
        let generationLimit = limit - limit / 5
        func assess(_ input: [FashionPiece], source: String? = nil) -> Reviewed? {
            let key = identity(input)
            guard !Task.isCancelled, trace.operations < limit, seen.insert(key).inserted else { return nil }
            trace.evaluated += 1
            let row = review(input, intent: intent, critic: critic, rotation: rotation,
                             previous: previous, oldPieces: oldPieces, forbidden: forbidden, source: source)
            if row != nil { reviewedIdentities.insert(key) }
            return row
        }
        let academySamples = min(40, generationLimit / 8)
        if pack.academy != nil, academySamples > 0 {
            _ = critic.recipeCandidates(available, context: [:], request: request, taste: taste,
                                        verifiedOntology: true, intent: intent, academyOnly: true, adaptNeutralPalette: true,
                                        sampleLimit: academySamples,
                                        submit: { id, pieces in
                guard let row = assess(pieces, source: id) else { return }
                trace.academyRecipesRated += 1
                trace.academyRecipeIDs.insert(id)
                reviewed.append(row)
            }, validate: { pieces in
                let ids = Set(pieces.map(\.id))
                return ids.count == pieces.count && request.requiredIDs.isSubset(of: ids)
                    && ids != previous && !forbidden.contains(ids) && self.position(pieces) != nil
            })
        }
        // Each admissible extension and full review costs one operation.
        // Reserve a full role scan at every remaining stage before widening
        // the beam. A retained prefix never sees a truncated role catalog.
        for (index, plan) in structures.enumerated() where !Task.isCancelled {
            let remainingPlans = structures.count - index
            let remaining = generationLimit - trace.operations
            let sizes = plan.order.map { scope[$0]?.count ?? 0 }
            let minimum = sizes.reduce(1, +)
            guard minimum <= remaining else { trace.truncated = true; continue }
            let quota = max(minimum, remaining / remainingPlans)
            let planLimit = trace.operations + quota
            // Use the entire space for small wardrobes. Count every intermediate
            // extension and the final review before deciding if it fits the quota.
            var fullCount = 1
            var fullCost = 0
            for size in sizes {
                fullCount = min(quota + 1, fullCount * size)
                fullCost += fullCount
            }
            let exhaustive = fullCost + fullCount <= quota
            if !exhaustive { trace.truncated = true }
            var beam = [(items: [FashionPiece](), affinity: 0.0, concerns: 0, seasonMismatches: 0)]
            for (step, role) in plan.order.enumerated() {
                let later = Set(plan.order.dropFirst(step + 1))
                let options = scope[role] ?? []
                let futureCost = sizes.dropFirst(step + 1).reduce(1, +)
                let availableScans = max(1, (planLimit - trace.operations - futureCost) / max(1, options.count))
                let finalSlot = step + 1 == sizes.count
                let remainingReviews = max(0, planLimit - trace.operations - options.count * min(beam.count, availableScans))
                let nextBeam = exhaustive ? fullCount : (finalSlot ? max(1, min(12, remainingReviews)) : min(7, availableScans))
                var proposals = [(items: [FashionPiece], affinity: Double, concerns: Int, seasonMismatches: Int, localRank: Int)]()
                if !exhaustive && beam.count > availableScans { trace.truncated = true }
                for parent in beam.prefix(exhaustive ? beam.count : availableScans) {
                    let prefix = parent.items
                    let chosen = Set(prefix.map(\.id))
                    let stillLocked = request.requiredIDs.subtracting(chosen)
                    let vectors = modelVectors[plan.lane] ?? [:]
                    let units = unitVectors[plan.lane] ?? [:]
                    let visible = prefix.compactMap { vectors[$0.id] }
                    var queries = [Int: [Float]]()
                    var extensions = [(item: FashionPiece, neural: Float?, seasonal: Bool, practical: Int, priority: Double)]()
                    for option in options where !chosen.contains(option.id) {
                        let needed = stillLocked.subtracting([option.id])
                        let viable = needed.allSatisfy { id in later.contains { future in scope[future]?.contains { $0.id == id } == true } }
                        let proposed = prefix + [option]
                        guard viable, FashionTemplate.canKeep(proposed, stacked: needsLayer),
                              StyleLayering.unverifiedFit(in: proposed) == nil else { continue }
                        trace.screenedExtensions += 1
                        let affinity = contribution(of: option, to: prefix, intent: intent, rotation: rotation)
                        let kind = UnifiedRetrieval.roleIndex(option)
                        let neural: Float?
                        if visible.count == prefix.count, !visible.isEmpty, let item = units[option.id], let head = bank?.models[plan.lane] {
                            if queries[kind] == nil { queries[kind] = head.query(prefix: visible, role: kind, context: contextVector) }
                            neural = queries[kind].map { vDSP.dot($0, item) }
                        } else { neural = nil }
                        if finalSlot && (chosen.union([option.id]) == previous || forbidden.contains(chosen.union([option.id]))) {
                            continue
                        }
                        let practical = role == .footwear ? footwearConcerns(option, intent: intent).count : 0
                        let seasonMismatch = context.season.map { option.intelligence.seasonalEvidence?.contains($0) == false } ?? false
                        extensions.append((option, neural, !seasonMismatch, practical, affinity))
                    }
                    // Rank retrieval and contextual proposals in separate
                    // beams. Slots with missing vectors use the contextual lane.
                    let share = nextBeam
                    if extensions.count > share { trace.truncated = true }
                    let hasEvidence = extensions.contains { $0.neural != nil }
                    // Do not compare cosine to the contextual priority. An
                    // interleaved shortlist keeps contextual alternatives.
                    let contextual = extensions.sorted {
                        if $0.practical != $1.practical { return $0.practical < $1.practical }
                        if $0.seasonal != $1.seasonal { return $0.seasonal }
                        return $0.priority != $1.priority ? $0.priority > $1.priority : itemKey($0.item) < itemKey($1.item)
                    }
                    let bestPractical = contextual.first?.practical
                    let learned = extensions.filter { $0.neural != nil && $0.practical == bestPractical }.sorted {
                        if $0.seasonal != $1.seasonal { return $0.seasonal }
                        let lhs = $0.neural ?? -.infinity, rhs = $1.neural ?? -.infinity
                        return lhs != rhs ? lhs > rhs : itemKey($0.item) < itemKey($1.item)
                    }
                    var added = Set<UUID>()
                    var retained = 0
                    let neuralChoices = hasEvidence ? Array(learned.prefix(max(1, share / 2))) : []
                    let contextualShortlist = Set(contextual.prefix(share).map { $0.item.id })
                    let queue = neuralChoices + contextual
                    for option in queue where retained < share {
                        guard added.insert(option.item.id).inserted else { continue }
                        trace.extensions += 1
                        retained += 1
                        if !contextualShortlist.contains(option.item.id) {
                            if plan.lane == "visual" { trace.visualExtensions += 1 }
                            if plan.lane == "hybrid" { trace.hybridExtensions += 1 }
                        }
                        proposals.append((prefix + [option.item], parent.affinity + option.priority,
                                          parent.concerns + option.practical,
                                          parent.seasonMismatches + (option.seasonal ? 0 : 1), retained))
                    }
                }
                let ranked = proposals.sorted {
                    if $0.concerns != $1.concerns { return $0.concerns < $1.concerns }
                    if $0.seasonMismatches != $1.seasonMismatches { return $0.seasonMismatches < $1.seasonMismatches }
                    if plan.lane != "context", $0.localRank != $1.localRank { return $0.localRank < $1.localRank }
                    if $0.affinity != $1.affinity { return $0.affinity > $1.affinity }
                    return stableKey($0.items) < stableKey($1.items)
                }
                if ranked.count > nextBeam { trace.truncated = true }
                beam = ranked.prefix(nextBeam).map { ($0.items, $0.affinity, $0.concerns, $0.seasonMismatches) }
                if beam.isEmpty { break }
            }
            for row in beam where row.items.count == plan.order.count && trace.operations < planLimit {
                if let row = assess(row.items, source: plan.lane) { reviewed.append(row) }
            }
        }
        // A pruned first choice can be exhausted by the combinations already
        // shown. Probe across the full role pools before declaring a search limit.
        if reviewed.isEmpty && trace.truncated && (!forbidden.isEmpty || !previous.isEmpty) {
            let contextPlans = structures.filter { $0.lane == "context" }
            let target = min(limit, trace.operations + 120)
            for index in 0..<120 where !Task.isCancelled && trace.operations < target && reviewed.count < request.limit {
                guard !contextPlans.isEmpty else { break }
                let plan = contextPlans[index % contextPlans.count]
                let step = index / contextPlans.count
                var items: [FashionPiece] = []
                for (offset, role) in plan.order.enumerated() {
                    let available = (scope[role] ?? []).filter { option in
                        !items.contains { $0.id == option.id }
                    }
                    guard !available.isEmpty else { break }
                    let needed = request.requiredIDs.subtracting(items.map(\.id))
                    let locked = available.filter { needed.contains($0.id) }
                    let choices = locked.isEmpty ? available : locked
                    let selected = (offset + step * (offset + 1)) % choices.count
                    items.append(choices[selected])
                }
                if items.count == plan.order.count, let row = assess(items, source: "context") { reviewed.append(row) }
            }
        }
        var seenRefinementCores = Set<Set<UUID>>()
        let first = reviewed.sorted(by: better).filter { row in
            seenRefinementCores.insert(row.result.coreIDs).inserted
        }.prefix(5)
        let academyEditLimit = trace.operations + (limit - trace.operations) / 2
        for parent in first where trace.operations < academyEditLimit && !Task.isCancelled {
            critic.academyEdits(from: parent.pieces, available: available, request: request,
                              requiresWeatherEvidenceForLayer: false, canContinue: { trace.operations < academyEditLimit }) { items, _, id in
                guard trace.operations < academyEditLimit else { return }
                let identity = self.identity(items)
                if reviewedIdentities.contains(identity) {
                    trace.academyCorrectionIDs.insert(id)
                    return
                }
                guard let child = assess(items, source: id) else { return }
                trace.academyCorrectionsRated += 1
                trace.academyCorrectionIDs.insert(id)
                if better(child, parent) {
                    reviewed.append(child)
                    trace.edits += 1
                }
            }
        }
        for parent in first where trace.operations < limit && !Task.isCancelled {
            // Reserve capacity for constructive edits rather than spending all
            // of it on a single category or a single parent.
            var edits = [[FashionPiece]]()
            for item in parent.pieces where !request.requiredIDs.contains(item.id) && !item.role.isCore
                && item.garment.fashionAttributes?.accessoryEssential != true {
                edits.append(parent.pieces.filter { $0.id != item.id })
            }
            for role in [FashionRole.midLayer, .outerwear, .accessory] {
                for item in (scope[role] ?? []).prefix(4) where !parent.result.outfit.pieces.contains(item.id) {
                    edits.append(parent.pieces + [item])
                }
            }
            for item in parent.pieces where !request.requiredIDs.contains(item.id) {
                for replacement in (scope[item.role] ?? []).prefix(6) where !parent.result.outfit.pieces.contains(replacement.id) {
                    edits.append(parent.pieces.map { $0.id == item.id ? replacement : $0 })
                }
            }
            for edit in edits where trace.operations < limit && !Task.isCancelled {
                guard let child = assess(edit) else { continue }
                if better(child, parent) {
                    reviewed.append(child)
                    trace.edits += 1
                }
            }
        }
        guard !Task.isCancelled else { return empty(.cancelled) }
        guard !reviewed.isEmpty else {
            if request.refinement != nil { return empty(.noRefinementMatch) }
            if needsLayer { return empty(.noIntentionalLayering) }
            return empty(!structures.isEmpty && !trace.truncated && (!forbidden.isEmpty || !previous.isEmpty)
                         ? .exhausted : .searchLimit)
        }
        if trace.operations >= limit { trace.truncated = true }
        let selected = selectedReviews(reviewed)
        if selected.isEmpty {
            let issue: RecommendationIssue
            if reviewed.contains(where: { $0.verdict.isEligible }) { issue = .noQualityMatch }
            else if reviewed.contains(where: { $0.evidence.conflicts.contains("missingColdLayer") }),
                    reviewed.allSatisfy({ $0.evidence.conflicts.contains("missingColdLayer") }) {
                issue = .weatherOuterwear
            } else { issue = .weatherOrActivityConflict }
            return Run(result: .init(issue: issue, approximate: trace.truncated, operations: trace.operations,
                                     academySeedsRated: trace.academyRecipesRated),
                       generated: reviewed, trace: trace)
        }
        let displayed = selected.map(presentation)
        return Run(result: .init(candidates: displayed, approximate: trace.truncated, operations: trace.operations,
                                 academySeedsRated: trace.academyRecipesRated, neuralTrace: "unified visual=\(trace.visualExtensions) hybrid=\(trace.hybridExtensions)"),
                   generated: reviewed, trace: trace)
    }
}

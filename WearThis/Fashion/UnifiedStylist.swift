import Accelerate
import Foundation

/// Debug laboratory app only. The production and private Beta app IDs do not
/// activate this entry point.
enum UnifiedRuntime {
    static let bundleID = "ro.wearthis.ios.unified"
    static var enabled: Bool {
        #if DEBUG && WEARTHIS_UNIFIED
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

struct UnifiedStylist {
    struct Evidence: Codable, Equatable, Sendable {
        let context, function, coherence, proportions, color, texture, style, preference: Double?
        let thermal: ThermalEvidence
        let walkingComfort: Double?
        let contextualPreference: Double?
        let conflicts: [String]
        let contextConcerns: [String]
        let unknown: [String]
    }

    struct ThermalEvidence: Codable, Equatable, Sendable {
        let fit: Double?
        let coverage: Double?
        let ventilation: Double?
        let windProtection: Int?
        let incompleteWarmth: Bool
        let guaranteedGap: Int
    }

    private func confirmedWarmth(_ piece: FashionPiece) -> Int? {
        let manual = piece.garment.fashionAttributes?.warmth.flatMap { (0...3).contains($0) ? $0 : nil }
        return GarmentIntelligence.reconcile(manual, piece.intelligence.level("warmth"))
    }

    private func rainProtection(_ piece: FashionPiece) -> Int? {
        let manual = piece.garment.fashionAttributes?.rainSuitable
        let level = piece.intelligence.level("rain_protection")
        if let manual, let level {
            if manual && level == 0 || !manual && level == 3 { return nil }
            return manual ? max(2, level) : 0
        }
        return manual.map { $0 ? 3 : 0 } ?? level
    }

    private func thermalEvidence(_ pieces: [FashionPiece]) -> ThermalEvidence {
        let upper = pieces.filter { [.top, .onePiece, .midLayer, .outerwear].contains($0.role) }
        let legs = pieces.first { $0.role == .bottom || $0.role == .onePiece }
        let footwear = pieces.first { $0.role == .footwear }
        let outer = upper.last { $0.role == .outerwear }
        guard let temperature = context.effectiveTemperature, !upper.isEmpty else {
            return .init(fit: nil, coverage: nil, ventilation: nil,
                         windProtection: outer?.intelligence.level("wind_protection"), incompleteWarmth: false, guaranteedGap: 0)
        }
        let outside = context.conditions.exposure != .indoor
        let range = FashionScoring.thermalWarmthRange(temperature)
        let insulating = pieces.filter { $0.role != .footwear && $0.role != .accessory }
        let warmth = insulating.compactMap(confirmedWarmth)
        let missing = insulating.count - warmth.count
        let minimum = warmth.reduce(0, +)
        let maximum = minimum + 3 * missing
        let gap = max(0, range.lowerBound - maximum, minimum - range.upperBound)
        let fit: Double? = missing == 0 || gap > 0 ? FashionRules.clamp(1 - Double(gap) / 4) : nil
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
        let foot = footwear.flatMap { piece -> Int? in
            if let level = piece.intelligence.level("coverage") { return level }
            switch piece.intelligence.choice("shaft_height") {
            case "ankle": return 1
            case "mid_calf": return 2
            case "knee_high", "over_knee": return 3
            default: return nil
            }
        }
        let coverage = outside && temperature <= 12 ? torso.flatMap { top in leg.flatMap { leg in
            foot.map { Double(top + leg + $0) / 9 }
        } } : nil
        let breathable = upper.compactMap { $0.intelligence.level("breathability") }
        // A known restrictive layer caps ventilation even when other layers are unknown.
        let ventilation = temperature >= 25 && (breathable.count == upper.count || breathable.contains(0))
            ? breathable.min().map { Double($0) / 3 } : nil
        return .init(fit: fit, coverage: coverage, ventilation: ventilation,
                     windProtection: outer?.intelligence.level("wind_protection"), incompleteWarmth: missing > 0,
                     guaranteedGap: gap)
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
        let extraLayers: Int
        let repeatPenalty: Double
        let rotationPenalty: Double
        let pieceCount: Int

        var hasPracticalCompromise: Bool {
            severity > 0 || !evidence.contextConcerns.isEmpty || evidence.thermal.guaranteedGap > 0
        }

        func compare(_ other: Self) -> ComparisonResult {
            func smaller<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
                lhs == rhs ? .orderedSame : (lhs < rhs ? .orderedAscending : .orderedDescending)
            }
            let left = evidence, right = other.evidence
            let priority = [
                smaller(severity, other.severity),
                smaller(left.thermal.guaranteedGap, right.thermal.guaranteedGap),
                smaller(left.contextConcerns.count, right.contextConcerns.count),
                UnifiedStylist.compareEvidence(left.function, right.function),
                UnifiedStylist.compareEvidence(left.walkingComfort, right.walkingComfort),
                UnifiedStylist.compareEvidence(left.thermal.fit, right.thermal.fit),
                UnifiedStylist.compareEvidence(left.thermal.coverage, right.thermal.coverage),
                UnifiedStylist.compareEvidence(left.thermal.ventilation, right.thermal.ventilation),
                smaller(other.retained, retained),
                smaller(repeatPenalty, other.repeatPenalty),
                UnifiedStylist.compareEvidence(left.contextualPreference, right.contextualPreference),
                UnifiedStylist.compareEvidence(left.context, right.context),
                smaller(extraLayers, other.extraLayers),
                smaller(findingCount, other.findingCount),
                UnifiedStylist.compareEvidence(left.style, right.style),
                UnifiedStylist.compareEvidence(left.coherence, right.coherence),
                UnifiedStylist.compareEvidence(left.preference, right.preference),
                UnifiedStylist.compareEvidence(left.proportions, right.proportions),
                UnifiedStylist.compareEvidence(left.color, right.color),
                UnifiedStylist.compareEvidence(left.texture, right.texture),
                smaller(rotationPenalty, other.rotationPenalty),
                smaller(pieceCount, other.pieceCount)
            ]
            return priority.first(where: { $0 != .orderedSame }) ?? .orderedSame
        }
    }

    struct Reviewed {
        let pieces: [FashionPiece]
        let result: OutfitCandidate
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

    private func plans(scope: [FashionRole: [FashionPiece]], locked: [FashionPiece]) -> [Plan] {
        let mandatoryRoles = locked.map(\.role)
        let protection = context.conditions.exposure != .indoor &&
            (context.conditions.rain || (context.effectiveTemperature.map { $0 <= 5 } ?? false))
        var layerChoices: [[FashionRole]] = [[], [.midLayer], [.outerwear], [.midLayer, .outerwear]]
        if needsLayer, let mids = scope[.midLayer], mids.count >= 2,
           mids.contains(where: { ($0.intelligence.level("layering_capacity") ?? 0) >= 2 }) {
            layerChoices += [[.midLayer, .midLayer], [.midLayer, .midLayer, .outerwear]]
        }
        let accessoryLocks = mandatoryRoles.filter { $0 == .accessory }.count
        var result: [Plan] = []
        for layers in layerChoices {
            if needsLayer && layers.isEmpty { continue }
            if protection && !(scope[.outerwear] ?? []).isEmpty && !layers.contains(.outerwear) { continue }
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
        [item.garment.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ro")),
         item.subtype?.rawValue ?? "", item.garment.color.rawValue, item.garment.photoDigest ?? "", item.id.uuidString].joined(separator: "|")
    }

    private func stableKey(_ pieces: [FashionPiece]) -> String {
        pieces.map { $0.role.rawValue + ":" + itemKey($0) }.sorted().joined(separator: "|")
    }

    private func position(_ pieces: [FashionPiece]) -> [FashionPiece]? {
        let layers = pieces.contains { $0.role == .midLayer || $0.role == .outerwear }
        if needsLayer && !layers { return nil }
        if !layers { return FashionTemplate.isComplete(pieces) ? FashionTemplate.sorted(pieces) : nil }
        let placements = pieces.map { StyleLayering.Placement(garmentID: $0.id, role: $0.role) }
        guard var placed = StyleLayering.arranged(pieces, placements: placements) else { return nil }
        var mids = pieces.filter { $0.role == .midLayer }.makeIterator()
        for index in placed.indices where placed[index].role == .midLayer {
            if let mid = mids.next() { placed[index] = mid }
        }
        return placed
    }

    private func facts(_ pieces: [FashionPiece], quality: FashionQuality, intent: StylingIntent,
                       outfit: Outfit) -> (Int, Evidence) {
        let outdoor = context.conditions.exposure != .indoor
        let cold = outdoor && (context.effectiveTemperature.map { $0 <= 5 } ?? false)
        let rain = outdoor && context.conditions.rain
        let longWalk = context.conditions.activity == .longWalk || context.conditions.activity == .travel
        let shell = pieces.first { $0.role == .outerwear }
        let shoes = pieces.first { $0.role == .footwear }
        let inner = pieces.first { $0.role == .top || $0.role == .onePiece }
        let core = pieces.filter(\.role.isCore)
        let thermal = thermalEvidence(pieces)
        var conflicts = [String]()
        var unknown = [String]()
        if rain {
            for item in [shell, shoes] {
                let protection = item.flatMap(rainProtection)
                if item == nil || protection == 0 { conflicts.append("rainProtection") }
                else if protection == nil { unknown.append("rainProtection") }
            }
        }
        if (cold || rain) && shoes?.subtype == .sandals { conflicts.append("exposedFootInWeather") }
        if cold {
            if shell == nil { conflicts.append("missingOuterLayer") }
        }
        if thermal.incompleteWarmth { unknown.append("thermalProperties") }
        if longWalk && shoes?.garment.fashionAttributes?.walkingComfort == false { conflicts.append("walkingComfort") }
        if longWalk && shoes?.garment.fashionAttributes?.walkingComfort == nil { unknown.append("walkingComfort") }
        if pieces.filter({ $0.role == .midLayer || $0.role == .outerwear }).contains(where: {
            PFIETaxonomyBridge.fact("layering_capacity", on: $0.garment)?.value == nil
        }) { unknown.append("physicalLayerFit") }
        if targetFormality != nil && core.contains(where: { $0.formality == nil }) { unknown.append("dressCode") }
        let stylePieces = core.filter { !$0.styles.isEmpty }
        let style = stylePieces.isEmpty ? nil : Double(stylePieces.filter { !$0.styles.isDisjoint(with: intent.styles) }.count) / Double(stylePieces.count)
        let proportions = inner.flatMap { a in pieces.first { $0.role == .bottom }.flatMap { FashionCompatibility.proportions(a, $0) } }
        let texture = pieces.indices.flatMap { i in pieces.dropFirst(i + 1).compactMap { FashionCompatibility.materials(pieces[i], $0) } }
        let knownColor = pieces.filter { !$0.palette.isEmpty }.count
        let features = TasteFeatures(pieces: pieces, wearStyles: outfit.activeWearStyles)
        let preference = taste.personalWeight(in: context) > 0 ? taste.preference(features, in: context) : nil
        let rainLevels = rain ? [shell, shoes].compactMap { $0.flatMap(rainProtection) } : []
        let comfort = longWalk ? shoes?.garment.fashionAttributes?.walkingComfort : nil
        let functional = rainLevels.count == 2 ? Double(rainLevels.reduce(0, +)) / 6 : nil
        let color = knownColor >= 2 ? quality.color : nil
        let evidence = Evidence(context: formalityFit(pieces), function: functional, coherence: quality.complementarity.score,
                                proportions: proportions, color: color,
                                texture: texture.isEmpty ? nil : texture.reduce(0, +) / Double(texture.count), style: style,
                                preference: preference, thermal: thermal, walkingComfort: comfort.map { $0 ? 1 : 0 },
                                contextualPreference: taste.contextualPreference(features, in: context), conflicts: conflicts.sorted(), contextConcerns: contextConcerns(pieces),
                                unknown: Array(Set(unknown)).sorted())
        return (conflicts.count, evidence)
    }

    /// Soft deductions for observable construction and use. These do not
    /// turn a category into a claim about dress-code eligibility or weather protection.
    private func contextConcerns(_ pieces: [FashionPiece]) -> [String] {
        let conditions = context.conditions
        let outside = conditions.exposure != .indoor
        let cold = outside && (context.effectiveTemperature.map { $0 <= 5 } ?? false)
        let rain = outside && conditions.rain
        let longWalk = conditions.activity == .longWalk || conditions.activity == .travel
        let shoes = pieces.first { $0.role == .footwear }
        let base = pieces.first { $0.role == .onePiece }
        let bottom = pieces.first { $0.role == .bottom } ?? base
        let top = pieces.first { $0.role == .top } ?? base
        let layers = pieces.filter { $0.role == .midLayer || $0.role == .outerwear }
        let coverage = shoes?.intelligence.level("coverage")
        let lowShoe = shoes?.subtype.map { [.heels, .balletFlats, .loafers].contains($0) } ?? false
        let lowAnkle = shoes?.subtype == .sneakers
        let stormReady = (shoes.flatMap(rainProtection) ?? 0) >= 2
        var concerns: [String] = []
        if conditions.dressCode == .businessFormal || (context.occasion == .office && conditions.dressCode == nil),
           base?.subtype == .eveningDress {
            concerns.append("occasionSpecificDress")
        }
        if longWalk && shoes?.garment.fashionAttributes?.walkingComfort != true && shoes?.subtype == .heels {
            concerns.append("heelsForExtendedWalking")
        }
        if longWalk && base?.subtype == .eveningDress { concerns.append("occasionSpecificDress") }
        if (cold && (coverage.map { $0 < 2 } ?? (lowShoe || lowAnkle))) || (rain && !stormReady && lowShoe) {
            concerns.append("lowFootCoverage")
        }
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
        if cold, let shoes, confirmedWarmth(shoes) == 0 { concerns.append("lightFootwearInCold") }
        if cold && needsLayer, !layers.contains(where: { $0.role == .midLayer }),
           top.flatMap(confirmedWarmth) == 0 {
            concerns.append("lightBaseUnderOuterwear")
        }
        if conditions.exposure == .indoor, (context.effectiveTemperature ?? 20) >= 18, layers.contains(where: {
            $0.role == .outerwear && ($0.subtype == .coat || $0.subtype == .pufferJacket || $0.subtype == .rainShell)
        }) {
            concerns.append("outdoorLayerIndoors")
        }
        if outside && (context.effectiveTemperature.map { $0 >= 25 } ?? false) {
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
        return stableKey(a.pieces) < stableKey(b.pieces)
    }

    func rankReviews(_ reviewed: [Reviewed]) -> [Reviewed] {
        var selectedOutfits = Set<Set<UUID>>()
        return reviewed.filter { $0.severity == 0 }.sorted(by: better)
            .filter { selectedOutfits.insert($0.result.outfit.pieces).inserted }
    }

    func selectedReviews(_ reviewed: [Reviewed]) -> [Reviewed] {
        Array(rankReviews(reviewed).prefix(max(0, min(50, request.limit))))
    }

    private func review(_ input: [FashionPiece], intent: StylingIntent, critic: PFIEExpertExperiment,
                        rotation: FashionRotation, previous: Set<UUID>, oldPieces: [FashionPiece],
                        forbidden: Set<Set<UUID>>, source: String? = nil) -> Reviewed? {
        let ids = Set(input.map(\.id))
        guard request.requiredIDs.isSubset(of: ids), ids != previous, !forbidden.contains(ids),
              let pieces = position(input) else { return nil }
        if let refinement = request.refinement, refinement.improvement(from: oldPieces, to: pieces, warmth: confirmedWarmth) == nil { return nil }
        let baseQuality = FashionScoring.quality(pieces, context: context)
        var outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: pieces.map(\.id))
        if pieces.contains(where: { $0.role == .midLayer || $0.role == .outerwear }) {
            outfit.layering = pieces.map { .init(garmentID: $0.id, role: $0.role) }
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
        if severity > 0 || !evidence.contextConcerns.isEmpty || evidence.thermal.guaranteedGap > 0 {
            reasons.append(.limitedMatch)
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
        if evidence.unknown.contains("physicalLayerFit") {
            reasons.append(.stylingCompromise("Verifică libertatea de mișcare când probezi straturile."))
        }
        let layers = pieces.filter { $0.role == .midLayer || $0.role == .outerwear }.count
        let warmWeather = context.effectiveTemperature.map { $0 >= 18 } ?? false
        let requestedLayers = needsLayer || context.conditions.rain ? 1 : 0
        let verdict = Verdict(evidence: evidence, severity: severity, findingCount: hits.count,
                              retained: ids.intersection(request.preferredIDs).count,
                              extraLayers: warmWeather ? max(0, layers - requestedLayers) : 0,
                              repeatPenalty: taste.repeatPenalty(for: outfit, in: context),
                              rotationPenalty: rotation.penalty(ids), pieceCount: pieces.count)
        let result = OutfitCandidate(outfit: outfit, coreIDs: Set(pieces.filter(\.role.isCore).map(\.id)),
                                     quality: quality, score: quality.score, reasons: reasons, unifiedVerdict: verdict)
        return Reviewed(pieces: pieces, result: result, verdict: verdict, findings: Set(hits.map(\.id)), source: source)
    }

    func reviewExisting(_ candidates: [[FashionPiece]]) -> [Reviewed] {
        let rotation = FashionRotation(records: wear, context: context, avoiding: request.avoiding)
        let previous = request.previous?.pieces ?? []
        let oldPieces = inventory.filter { previous.contains($0.id) }
        let forbidden = request.shown.union(request.excludedOutfits)
        let intent = StylingIntent(request: request, available: inventory, taste: taste)
        let critic = PFIEExpertExperiment(pack: pack)
        return candidates.compactMap { input in
            guard input.allSatisfy({ item in
                item.garment.isAvailable && !request.excludedIDs.contains(item.id) &&
                    (request.poolIDs?.contains(item.id) ?? true) && FashionEligibility.allows(item, in: context)
            }) else { return nil }
            return review(input, intent: intent, critic: critic, rotation: rotation,
                          previous: previous, oldPieces: oldPieces, forbidden: forbidden)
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
        guard locks.allSatisfy({ FashionEligibility.fitsDressCode($0, in: context) }) else { return empty(.strictConstraintConflict) }
        if let season = context.requiredSeason, !locks.allSatisfy({ $0.isSeasonal(season) }) {
            return empty(.strictSeasonConflict(season))
        }
        let classified = usable.filter { $0.role != .unknown }
        let available = classified.filter { FashionEligibility.allows($0, in: context) }.sorted { itemKey($0) < itemKey($1) }
        let roles = Set(classified.map(\.role))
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
                                        verifiedOntology: true, intent: intent, academyOnly: true, sampleLimit: academySamples,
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
            var beam = [[FashionPiece]()]
            for (step, role) in plan.order.enumerated() {
                let later = Set(plan.order.dropFirst(step + 1))
                let options = scope[role] ?? []
                let futureCost = sizes.dropFirst(step + 1).reduce(1, +)
                let availableScans = max(1, (planLimit - trace.operations - futureCost) / max(1, options.count))
                let nextBeam = step + 1 == sizes.count ? min(7, futureCost + quota / 8) : min(7, availableScans)
                var proposals = [(items: [FashionPiece], priority: Double)]()
                if beam.count > availableScans { trace.truncated = true }
                for prefix in beam.prefix(availableScans) {
                    let chosen = Set(prefix.map(\.id))
                    let stillLocked = request.requiredIDs.subtracting(chosen)
                    let vectors = modelVectors[plan.lane] ?? [:]
                    let units = unitVectors[plan.lane] ?? [:]
                    let visible = prefix.compactMap { vectors[$0.id] }
                    var queries = [Int: [Float]]()
                    var extensions = [(item: FashionPiece, neural: Float?, priority: Double)]()
                    for option in options where !chosen.contains(option.id) {
                        let needed = stillLocked.subtracting([option.id])
                        let viable = needed.allSatisfy { id in later.contains { future in scope[future]?.contains { $0.id == id } == true } }
                        guard viable, FashionTemplate.canKeep(prefix + [option], stacked: needsLayer) else { continue }
                        trace.screenedExtensions += 1
                        // Compute an item-local, contextual priority over the
                        // full eligible role catalog before choosing expansions.
                        let direction = option.styles.isDisjoint(with: intent.styles) ? 1.0 : 0.0
                        let formality = option.formality.flatMap { v in targetFormality.map { abs($0 - v) } } ?? 0.25
                        let history = rotation.penalty([option.id])
                        let kind = UnifiedRetrieval.roleIndex(option)
                        let neural: Float?
                        if visible.count == prefix.count, !visible.isEmpty, let item = units[option.id], let head = bank?.models[plan.lane] {
                            if queries[kind] == nil { queries[kind] = head.query(prefix: visible, role: kind, context: contextVector) }
                            neural = queries[kind].map { vDSP.dot($0, item) }
                        } else { neural = nil }
                        extensions.append((option, neural, formality + direction + history))
                    }
                    // Rank retrieval and contextual proposals in separate
                    // beams. Slots with missing vectors use the contextual lane.
                    let share = nextBeam
                    if extensions.count > share { trace.truncated = true }
                    let hasEvidence = extensions.contains { $0.neural != nil }
                    // Do not compare cosine to the contextual priority. An
                    // interleaved shortlist keeps contextual alternatives.
                    let contextual = extensions.sorted {
                        $0.priority != $1.priority ? $0.priority < $1.priority : itemKey($0.item) < itemKey($1.item)
                    }
                    let learned = extensions.compactMap { row -> (item: FashionPiece, neural: Float?, priority: Double)? in
                        row.neural == nil ? nil : row
                    }.sorted {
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
                        proposals.append((prefix + [option.item], Double(retained)))
                    }
                }
                let ranked = proposals.sorted {
                    $0.priority != $1.priority ? $0.priority < $1.priority : stableKey($0.items) < stableKey($1.items)
                }
                if ranked.count > nextBeam { trace.truncated = true }
                beam = Array(ranked.prefix(nextBeam).map(\.items))
                if beam.isEmpty { break }
            }
            for row in beam where row.count == plan.order.count && trace.operations < planLimit {
                if let row = assess(row, source: plan.lane) { reviewed.append(row) }
            }
        }
        let first = reviewed.sorted(by: better).prefix(5)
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
                reviewed.append(child)
                if better(child, parent) { trace.edits += 1 }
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
                reviewed.append(child)
                if child.severity <= parent.severity && (child.findings.isStrictSubset(of: parent.findings) || better(child, parent)) {
                    trace.edits += 1
                }
            }
        }
        guard !Task.isCancelled else { return empty(.cancelled) }
        guard !reviewed.isEmpty else {
            return empty(request.refinement != nil ? .noRefinementMatch :
                            (needsLayer ? .noIntentionalLayering : .searchLimit))
        }
        if trace.operations >= limit { trace.truncated = true }
        let selected = selectedReviews(reviewed)
        if selected.isEmpty {
            return Run(result: .init(issue: .weatherOrActivityConflict, approximate: trace.truncated, operations: trace.operations,
                                     academySeedsRated: trace.academyRecipesRated),
                       generated: reviewed, trace: trace)
        }
        let displayed = selected.map { row in
            let candidate = row.result
            // The documented operations use per-garment construction facts.
            // Retain user-selected actions and offer a verified new action as
            // an explanation, without silently setting it on the outfit.
            let suggestions = critic.stylingAlternatives(candidate.outfit, original: row.pieces, wear: wear, request: request, limit: 1)
            let evidence = critic.diagnostics(row.pieces, request: request, mode: .verifiedOntologyShadow, wearStyles: candidate.outfit.activeWearStyles)
            let reason: [FashionReason] = evidence.first(where: { $0.state == .hit }).map { [.stylingCompromise($0.explanation)] } ?? []
            return OutfitCandidate(outfit: candidate.outfit, coreIDs: candidate.coreIDs, quality: candidate.quality,
                                   score: candidate.score, reasons: candidate.reasons + reason
                                   + suggestions.map { .styling($0.explanation) }, unifiedVerdict: row.verdict)
        }
        return Run(result: .init(candidates: displayed, approximate: trace.truncated, operations: trace.operations,
                                 academySeedsRated: trace.academyRecipesRated, neuralTrace: "unified visual=\(trace.visualExtensions) hybrid=\(trace.hybridExtensions)"),
                   generated: reviewed, trace: trace)
    }
}

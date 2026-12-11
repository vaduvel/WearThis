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
        let conflicts: [String]
        let contextConcerns: [String]
        let unknown: [String]
    }

    struct Trace: Codable, Equatable, Sendable {
        var plans = 0
        var extensions = 0
        var evaluated = 0
        var edits = 0
        var screenedExtensions = 0
        var visualExtensions = 0
        var hybridExtensions = 0
        var operations: Int { screenedExtensions + evaluated }
    }

    struct Reviewed {
        let pieces: [FashionPiece]
        let result: OutfitCandidate
        let evidence: Evidence
        let severity: Int
        let findings: Set<String>
        let retained: Int
        let extraLayers: Int
        let rotationPenalty: Double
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
        let distances = pieces.filter(\.role.isCore).compactMap { $0.formality.map { abs($0 - target) } }
        guard let worst = distances.max() else { return nil }
        // A single highly mismatched core piece carries more weight than the
        // fit of a bag or a second jacket. Retain the ensemble's average fit.
        return FashionRules.clamp(1 - (worst + distances.reduce(0, +) / Double(distances.count)) / 1.5)
    }

    private func plans(scope: [FashionRole: [FashionPiece]], locked: [FashionPiece]) -> [Plan] {
        let mandatoryRoles = locked.map(\.role)
        let protection = context.conditions.exposure != .indoor &&
            (context.conditions.rain || (context.effectiveTemperature.map { $0 <= 5 } ?? false))
        let layerChoices: [[FashionRole]] = [[], [.midLayer], [.outerwear], [.midLayer, .outerwear]]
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
        pieces.map { $0.role.rawValue + ":" + $0.id.uuidString }.sorted().joined(separator: "|")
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
        return StyleLayering.arranged(pieces, placements: pieces.map { .init(garmentID: $0.id, role: $0.role) })
    }

    private func facts(_ pieces: [FashionPiece], quality: FashionQuality, intent: StylingIntent,
                       outfit: Outfit) -> (Int, Evidence) {
        let outdoor = context.conditions.exposure != .indoor
        let cold = outdoor && (context.effectiveTemperature.map { $0 <= 5 } ?? false)
        let hot = outdoor && (context.effectiveTemperature.map { $0 >= 28 } ?? false)
        let rain = outdoor && context.conditions.rain
        let longWalk = context.conditions.activity == .longWalk || context.conditions.activity == .travel
        let shell = pieces.first { $0.role == .outerwear }
        let shoes = pieces.first { $0.role == .footwear }
        let mid = pieces.first { $0.role == .midLayer }
        let inner = pieces.first { $0.role == .top || $0.role == .onePiece }
        let core = pieces.filter(\.role.isCore)
        let warmth = [inner, mid, shell].compactMap { $0?.garment.fashionAttributes?.warmth }
        var conflicts = [String]()
        var unknown = [String]()
        if rain {
            for item in [shell, shoes] {
                if item == nil || item?.garment.fashionAttributes?.rainSuitable == false { conflicts.append("rainProtection") }
                else if item?.garment.fashionAttributes?.rainSuitable == nil { unknown.append("rainProtection") }
            }
        }
        if (cold || rain) && shoes?.subtype == .sandals { conflicts.append("exposedFootInWeather") }
        if cold {
            if shell == nil { conflicts.append("missingOuterLayer") }
            if let shell, shell.garment.fashionAttributes?.warmth == 0 { conflicts.append("verifiedLightOuter") }
            if mid == nil, inner?.garment.fashionAttributes?.warmth == 0 { conflicts.append("verifiedLightBase") }
        }
        if hot && warmth.count >= 2 && warmth.reduce(0, +) >= 4 { conflicts.append("verifiedHeavyLayersInHeat") }
        if outdoor && context.effectiveTemperature != nil && [inner, mid, shell].compactMap({ $0 }).contains(where: {
            $0.garment.fashionAttributes?.warmth == nil
        }) { unknown.append("thermalProperties") }
        if longWalk && shoes?.garment.fashionAttributes?.walkingComfort == false { conflicts.append("walkingComfort") }
        if longWalk && shoes?.garment.fashionAttributes?.walkingComfort == nil { unknown.append("walkingComfort") }
        if (mid != nil || shell != nil) && [mid, shell].compactMap({ $0 }).contains(where: {
            PFIETaxonomyBridge.fact("layering_capacity", on: $0.garment)?.value == nil
        }) { unknown.append("physicalLayerFit") }
        if context.conditions.strictDressCode && core.contains(where: { $0.formality == nil }) { unknown.append("dressCode") }
        let stylePieces = core.filter { !$0.styles.isEmpty }
        let style = stylePieces.isEmpty ? nil : Double(stylePieces.filter { !$0.styles.isDisjoint(with: intent.styles) }.count) / Double(stylePieces.count)
        let proportions = inner.flatMap { a in pieces.first { $0.role == .bottom }.flatMap { FashionCompatibility.proportions(a, $0) } }
        let texture = pieces.indices.flatMap { i in pieces.dropFirst(i + 1).compactMap { FashionCompatibility.materials(pieces[i], $0) } }
        let knownColor = pieces.filter { $0.garment.color != .other }.count
        let preference = taste.personalWeight(in: context) > 0
            ? taste.preference(TasteFeatures(pieces: pieces, wearStyles: outfit.activeWearStyles), in: context) : nil
        let confirmedRain = rain ? [shell, shoes].filter { $0?.garment.fashionAttributes?.rainSuitable == true }.count : 0
        let explicitComfort = longWalk && shoes?.garment.fashionAttributes?.walkingComfort == true
        let functional: Double? = !conflicts.isEmpty ? 0 : (
            rain ? (confirmedRain > 0 ? Double(confirmedRain) / 2 : nil) : (explicitComfort ? 1 : nil))
        let color = knownColor >= 2 ? quality.color : nil
        let evidence = Evidence(context: formalityFit(pieces), function: functional, coherence: quality.complementarity.score,
                                proportions: proportions, color: color,
                                texture: texture.isEmpty ? nil : texture.reduce(0, +) / Double(texture.count), style: style,
                                preference: preference, conflicts: conflicts.sorted(), contextConcerns: contextConcerns(pieces),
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
        let stormReady = shoes?.garment.fashionAttributes?.rainSuitable == true
        var concerns: [String] = []
        if conditions.dressCode == .businessFormal || (context.occasion == .office && conditions.dressCode == nil),
           base?.subtype == .eveningDress {
            concerns.append("occasionSpecificDress")
        }
        if longWalk && shoes?.garment.fashionAttributes?.walkingComfort != true && shoes?.subtype == .heels {
            concerns.append("heelsForExtendedWalking")
        }
        if longWalk && base?.subtype == .eveningDress { concerns.append("occasionSpecificDress") }
        if cold && (coverage.map { $0 < 2 } ?? (lowShoe || lowAnkle)) || rain && !stormReady && lowShoe {
            concerns.append("lowFootCoverage")
        }
        if cold, let bottom {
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
           top?.garment.fashionAttributes?.warmth == 0 || top?.subtype == .tee || top?.subtype == .camisole {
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
            if top?.subtype == .sweater || top?.subtype == .hoodie || (top?.garment.fashionAttributes?.warmth ?? 0) >= 2 {
                concerns.append("heavyBaseInHeat")
            }
        }
        return Array(Set(concerns)).sorted()
    }

    private func band(_ score: Double?) -> Int {
        score.map { Int((FashionRules.clamp($0) * 4).rounded(.down)) } ?? 2
    }

    private func better(_ a: Reviewed, _ b: Reviewed) -> Bool {
        if a.severity != b.severity { return a.severity < b.severity }
        let leftFunction = a.evidence.function ?? 0, rightFunction = b.evidence.function ?? 0
        if leftFunction != rightFunction { return leftFunction > rightFunction }
        // Clear conflicts of purpose or coverage matter more than numerical
        // formality and palette. Otherwise keep the established ordering.
        let leftConcerns = a.evidence.contextConcerns.count, rightConcerns = b.evidence.contextConcerns.count
        if leftConcerns != rightConcerns { return leftConcerns < rightConcerns }
        if a.retained != b.retained { return a.retained > b.retained }
        let leftContext = band(a.evidence.context), rightContext = band(b.evidence.context)
        if leftContext != rightContext { return leftContext > rightContext }
        if a.extraLayers != b.extraLayers { return a.extraLayers < b.extraLayers }
        if a.findings.count != b.findings.count { return a.findings.count < b.findings.count }
        func ranks(_ v: Evidence) -> [Int] {
            [v.style, v.coherence, v.preference, v.proportions, v.color, v.texture].map(band)
        }
        let left = ranks(a.evidence), right = ranks(b.evidence)
        if left != right { return right.lexicographicallyPrecedes(left) }
        if a.rotationPenalty != b.rotationPenalty { return a.rotationPenalty < b.rotationPenalty }
        if a.pieces.count != b.pieces.count { return a.pieces.count < b.pieces.count }
        return stableKey(a.pieces) < stableKey(b.pieces)
    }

    func selectedReviews(_ reviewed: [Reviewed]) -> [Reviewed] {
        var selectedOutfits = Set<Set<UUID>>()
        return Array(reviewed.filter { $0.severity == 0 }.sorted(by: better)
            .filter { selectedOutfits.insert($0.result.outfit.pieces).inserted }
            .prefix(max(0, min(50, request.limit))))
    }

    private func review(_ input: [FashionPiece], intent: StylingIntent, critic: PFIEExpertExperiment,
                        rotation: FashionRotation, previous: Set<UUID>, oldPieces: [FashionPiece],
                        forbidden: Set<Set<UUID>>) -> Reviewed? {
        let ids = Set(input.map(\.id))
        guard request.requiredIDs.isSubset(of: ids), ids != previous, !forbidden.contains(ids),
              let pieces = position(input) else { return nil }
        if let refinement = request.refinement, refinement.improvement(from: oldPieces, to: pieces) == nil { return nil }
        let quality = FashionScoring.quality(pieces, context: context)
        var outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: pieces.map(\.id))
        if pieces.contains(where: { $0.role == .midLayer || $0.role == .outerwear }) {
            outfit.layering = pieces.map { .init(garmentID: $0.id, role: $0.role) }
        }
        if let reference = request.retainedWearStyleSource { outfit.retainWearStyles(from: reference) }
        let diagnostics = critic.diagnostics(pieces, request: request, mode: .verifiedOntologyShadow)
        let hits = diagnostics.filter { $0.state == .hit }
        let (severity, evidence) = facts(pieces, quality: quality, intent: intent, outfit: outfit)
        var reasons = FashionScoring.reasons(pieces, quality: quality, context: context)
        if !request.requiredIDs.isEmpty { reasons.append(.retainedSelection) }
        if severity > 0 || !evidence.contextConcerns.isEmpty || quality.score < request.minimumQuality {
            reasons.append(.limitedMatch)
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
        if evidence.unknown.contains("walkingComfort") {
            reasons.append(.stylingCompromise("Verifică dacă încălțămintea îți este comodă pentru mers îndelungat."))
        }
        if evidence.unknown.contains("physicalLayerFit") {
            reasons.append(.stylingCompromise("Verifică libertatea de mișcare când probezi straturile."))
        }
        let result = OutfitCandidate(outfit: outfit, coreIDs: Set(pieces.filter(\.role.isCore).map(\.id)),
                                     quality: quality, score: quality.score, reasons: reasons)
        let layers = pieces.filter { $0.role == .midLayer || $0.role == .outerwear }.count
        let warmWeather = context.effectiveTemperature.map { $0 >= 18 } ?? false
        let requestedLayers = needsLayer || context.conditions.rain ? 1 : 0
        let excessLayers = warmWeather ? max(0, layers - requestedLayers) : 0
        return Reviewed(pieces: pieces, result: result, evidence: evidence, severity: severity,
                        findings: Set(hits.map(\.id)), retained: ids.intersection(request.preferredIDs).count,
                        extraLayers: excessLayers, rotationPenalty: rotation.penalty(ids))
    }

    #if PFIE_EVALUATION
    func replay(_ candidates: [[FashionPiece]]) -> [Reviewed] {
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
    #endif

    func run() -> Run {
        var trace = Trace()
        func empty(_ issue: RecommendationIssue) -> Run { .init(result: .init(issue: issue), generated: [], trace: trace) }
        let limit = min(FashionRules.operationsLimit, request.operationLimit)
        guard !Task.isCancelled else { return empty(.cancelled) }
        guard request.limit > 0, limit > 0 else { return empty(.searchLimit) }
        let available = inventory.filter { $0.garment.isAvailable && $0.role != .unknown &&
            !request.excludedIDs.contains($0.id) && (request.poolIDs?.contains($0.id) ?? true) &&
            FashionEligibility.allows($0, in: context) }.sorted { itemKey($0) < itemKey($1) }
        let locks = available.filter { request.requiredIDs.contains($0.id) }
        guard locks.count == request.requiredIDs.count else { return empty(.lockedItemUnavailable) }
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
        guard !structures.isEmpty else { return empty(needsLayer ? .noIntentionalLayering : .strictConstraintConflict) }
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
        let generationLimit = limit - limit / 5
        func assess(_ input: [FashionPiece]) -> Reviewed? {
            guard !Task.isCancelled, trace.operations < limit, seen.insert(identity(input)).inserted else { return nil }
            trace.evaluated += 1
            return review(input, intent: intent, critic: critic, rotation: rotation,
                          previous: previous, oldPieces: oldPieces, forbidden: forbidden)
        }
        // Each admissible extension and full review costs one operation.
        // Reserve a full role scan at every remaining stage before widening
        // the beam. A retained prefix never sees a truncated role catalog.
        for (index, plan) in structures.enumerated() where !Task.isCancelled {
            let remainingPlans = structures.count - index
            let remaining = generationLimit - trace.operations
            let sizes = plan.order.map { scope[$0]?.count ?? 0 }
            let minimum = sizes.reduce(1, +)
            guard minimum <= remaining else { continue }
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
                        guard viable, FashionTemplate.canKeep(prefix + [option]) else { continue }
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
                    let queue = hasEvidence ? learned.prefix(max(1, share / 2)) + contextual : contextual[...]
                    for option in queue where retained < share {
                        guard added.insert(option.item.id).inserted else { continue }
                        trace.extensions += 1
                        retained += 1
                        if option.neural != nil && plan.lane == "visual" { trace.visualExtensions += 1 }
                        if option.neural != nil && plan.lane == "hybrid" { trace.hybridExtensions += 1 }
                        proposals.append((prefix + [option.item], Double(retained)))
                    }
                }
                let ranked = proposals.sorted {
                    $0.priority != $1.priority ? $0.priority < $1.priority : stableKey($0.items) < stableKey($1.items)
                }
                beam = Array(ranked.prefix(nextBeam).map(\.items))
                if beam.isEmpty { break }
            }
            for row in beam where row.count == plan.order.count && trace.operations < planLimit {
                if let row = assess(row) { reviewed.append(row) }
            }
        }
        let first = reviewed.sorted(by: better).prefix(5)
        for parent in first where trace.operations < limit && !Task.isCancelled {
            // Reserve capacity for constructive edits rather than spending all
            // of it on a single category or a single parent.
            var edits = [[FashionPiece]]()
            for item in parent.pieces where !request.requiredIDs.contains(item.id) && !item.role.isCore {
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
        let selected = selectedReviews(reviewed)
        if selected.isEmpty {
            return Run(result: .init(issue: .weatherOrActivityConflict, operations: trace.operations),
                       generated: reviewed, trace: trace)
        }
        let displayed = selected.map { row in
            let candidate = row.result
            // The documented operations use per-garment construction facts.
            // Retain user-selected actions and offer a verified new action as
            // an explanation, without silently setting it on the outfit.
            let suggestions = critic.stylingAlternatives(candidate.outfit, original: row.pieces, wear: wear, request: request, limit: 1)
            let evidence = critic.diagnostics(row.pieces, request: request, mode: .verifiedOntologyShadow)
            let reason: [FashionReason] = evidence.first(where: { $0.state == .hit }).map { [.stylingCompromise($0.explanation)] } ?? []
            return OutfitCandidate(outfit: candidate.outfit, coreIDs: candidate.coreIDs, quality: candidate.quality,
                                   score: candidate.score, reasons: candidate.reasons + reason
                                   + suggestions.map { .styling($0.explanation) })
        }
        return Run(result: .init(candidates: displayed, operations: trace.operations,
                                 neuralTrace: "unified visual=\(trace.visualExtensions) hybrid=\(trace.hybridExtensions)"),
                   generated: reviewed, trace: trace)
    }
}

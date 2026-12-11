import Foundation

/// A relative refinement of the visible outfit, not a change to the user's dress code,
/// calendar, forecast, or permanent taste profile.
enum OutfitRefinement: String, CaseIterable, Identifiable, Sendable {
    case elegant, relaxed, warmer, cooler

    var id: String { rawValue }

    var title: String {
        switch self {
        case .elegant: "Mai elegantă"
        case .relaxed: "Mai relaxată"
        case .warmer: "Mai călduroasă"
        case .cooler: "Mai răcoroasă"
        }
    }

    var symbol: String {
        switch self {
        case .elegant: "sparkle"
        case .relaxed: "tshirt"
        case .warmer: "thermometer.sun"
        case .cooler: "thermometer.snowflake"
        }
    }

    private var measuresWarmth: Bool { self == .warmer || self == .cooler }
    private var direction: Double { self == .elegant || self == .warmer ? 1 : -1 }

    private func measures(_ piece: FashionPiece) -> Bool {
        piece.role != .accessory && (!measuresWarmth || piece.role != .footwear)
    }

    private func value(_ piece: FashionPiece) -> Double? {
        measuresWarmth ? piece.warmth.map(Double.init) : piece.formality
    }

    func preliminaryBias(_ piece: FashionPiece) -> Double {
        guard measures(piece), let value = value(piece) else { return 0 }
        return 0.30 * direction * (measuresWarmth ? value / 3 - 0.5 : value - 0.5)
    }

    func improvement(from before: [FashionPiece], to after: [FashionPiece],
                     warmth: ((FashionPiece) -> Int?)? = nil) -> Double? {
        func evidence(_ piece: FashionPiece) -> Double? {
            if measuresWarmth, let warmth { return warmth(piece).map(Double.init) }
            return value(piece)
        }
        let old = before.filter(measures)
        let new = after.filter(measures)
        let oldIDs = Set(old.map(\.id))
        let newIDs = Set(new.map(\.id))
        // Unknown attributes on a piece being added or removed cannot be used as evidence.
        guard old.filter({ !newIDs.contains($0.id) }).allSatisfy({ evidence($0) != nil }),
              new.filter({ !oldIDs.contains($0.id) }).allSatisfy({ evidence($0) != nil }) else { return nil }
        let oldValues = old.compactMap(evidence)
        let newValues = new.compactMap(evidence)
        guard !oldValues.isEmpty, !newValues.isEmpty else { return nil }
        let oldTotal = oldValues.reduce(0, +)
        let newTotal = newValues.reduce(0, +)
        let change = measuresWarmth ? (newTotal - oldTotal) / 3
            : newTotal / Double(newValues.count) - oldTotal / Double(oldValues.count)
        let gain = direction * change
        return gain >= (measuresWarmth ? 0.30 : 0.05) ? gain : nil
    }
}

struct RecommendationRequest: Sendable {
    enum Mode: String, Sendable { case daily, styleItem, calendar, regenerate, optimizer, purchase, packing }

    let context: RecommendationContext
    var requiredIDs: Set<UUID> = []
    var excludedIDs: Set<UUID> = []
    var poolIDs: Set<UUID>?
    var previous: Outfit?
    var avoiding: [Outfit] = []
    var shown: Set<Set<UUID>> = []
    var excludedOutfits: Set<Set<UUID>> = []
    var preferredIDs: Set<UUID> = []
    var limit = 5
    var minimumQuality = FashionRules.qualityFloor
    var mode: Mode = .daily
    var operationLimit = FashionRules.operationsLimit
    var refinement: OutfitRefinement?
    var currentOutfitFeedback: OutfitFeedbackReason?
    var intentionalLayering = false
    // Internal experimental reranking pool; never changes the requested display count.
    var neuralCandidateLimit = 0
    // Unlike previous, this reference neither excludes an outfit nor requests novelty.
    var wearStyleReference: Outfit? = nil
    var retainedWearStyleSource: Outfit? { wearStyleReference ?? previous }
}

enum RecommendationIssue: Equatable, Sendable {
    case insufficientWardrobe([FashionRole], season: WearSeason?)
    case lockedItemUnavailable
    case invalidLockCombination
    case needsCategory
    case strictConstraintConflict
    case weatherOrActivityConflict
    case lockedContextConflict(piece: String, reason: String)
    case layerFitUnconfirmed(StyleLayering.UnverifiedFit)
    case weatherFootwear(unknown: Bool)
    case weatherOuterwear
    case rainProtectionMissing([FashionRole])
    case noQualityMatch
    case strictSeasonConflict(WearSeason)
    case searchLimit
    case storageUnavailable
    case stylistUnavailable
    case exhausted
    case noRefinementMatch
    case noIntentionalLayering
    case cancelled

    var title: String {
        switch self {
        case .insufficientWardrobe(let roles, let season):
            let missing = roles.map(\.title).joined(separator: " și ")
            if let season { return "Pentru \(season.title.lowercased()) mai ai nevoie de \(missing)." }
            return "Pentru o ținută completă mai ai nevoie de \(missing)."
        case .lockedItemUnavailable: return "O piesă păstrată este indisponibilă."
        case .invalidLockCombination: return "Piesele păstrate au roluri care se suprapun."
        case .needsCategory: return "Alege categoria piesei în Dulap ca să o poți folosi într-o ținută."
        case .strictConstraintConflict: return "Codul vestimentar strict nu permite o combinație cu selecția curentă."
        case .weatherOrActivityConflict: return "Piesele disponibile intră în conflict cu vremea sau activitatea aleasă."
        case .lockedContextConflict(let piece, let reason): return "„\(piece)” este păstrată. \(reason)"
        case .layerFitUnconfirmed(let finding): return finding.title
        case .weatherFootwear(let unknown):
            return unknown
                ? "Pentru ieșirea pe frig, verifică dacă ai o pereche închisă, cu acoperire și izolație suficiente. Datele din dulap sunt incomplete."
                : "Pentru ieșirea pe frig ai nevoie de încălțăminte închisă, cu acoperire și izolație."
        case .weatherOuterwear: return "Pentru exterior ai nevoie de un strat care să ofere căldură și protecție la vânt."
        case .rainProtectionMissing(let roles):
            return "Pentru ploaie verifică protecția pentru " + roles.map(\.title).joined(separator: " și ") + "."
        case .noQualityMatch: return "Nu am găsit o combinație care să treacă verificarea pentru cerința aleasă."
        case .strictSeasonConflict(let season): return "Filtrul de \(season.title.lowercased()) exclude o piesă păstrată sau nu lasă o ținută completă."
        case .searchLimit: return "Căutarea s-a oprit la limita de variante. Încearcă altă piesă de pornire."
        case .storageUnavailable: return "Dulapul salvat nu a putut fi deschis."
        case .stylistUnavailable: return "Motorul de stil nu a putut încărca pachetul de reguli."
        case .exhausted: return "Ai parcurs combinațiile disponibile pentru această selecție."
        case .noRefinementMatch: return "Nu am găsit o variantă potrivită pentru această ajustare. Ținuta a rămas neschimbată."
        case .noIntentionalLayering: return "Nu am găsit straturi compatibile cu piesele păstrate și condițiile alese. Poți încerca fără straturi, poți elibera o piesă sau poți alege alt strat."
        case .cancelled: return "Căutarea a fost oprită."
        }
    }

    var gapRoles: [FashionRole] {
        switch self {
        case .insufficientWardrobe(let roles, _): return roles
        case .weatherFootwear: return [.footwear]
        case .weatherOuterwear: return [.outerwear]
        case .rainProtectionMissing(let roles): return roles
        default: return []
        }
    }
}

struct OutfitCandidate: Identifiable, Equatable, Sendable {
    let outfit: Outfit
    let coreIDs: Set<UUID>
    let quality: FashionQuality
    let score: Double
    let reasons: [FashionReason]

    var unifiedVerdict: UnifiedStylist.Verdict? = nil
    var usesGemini = false
    var comparedByGemini = false

    var isGeminiAssisted: Bool { usesGemini || comparedByGemini }

    var hasPracticalConflict: Bool { unifiedVerdict.map { !$0.isEligible } ?? false }

    func meetsQualityFloor(_ minimum: Double) -> Bool {
        if let unifiedVerdict { return unifiedVerdict.isEligible && unifiedVerdict.hasStyleEvidence && quality.aestheticScore >= minimum }
        return quality.score >= minimum
    }

    func isStrongMatch(_ previousFloor: Double) -> Bool {
        if let unifiedVerdict {
            return meetsQualityFloor(previousFloor) && !unifiedVerdict.hasPracticalCompromise && unifiedVerdict.findingCount == 0
        }
        return quality.score >= previousFloor
    }

    func compareStyle(to other: Self) -> ComparisonResult {
        if let lhs = unifiedVerdict, let rhs = other.unifiedVerdict { return lhs.compare(rhs) }
        if unifiedVerdict != nil { return .orderedAscending }
        if other.unifiedVerdict != nil { return .orderedDescending }
        return score == other.score ? .orderedSame : (score > other.score ? .orderedAscending : .orderedDescending)
    }

    var id: String { outfit.feedbackSignature }
    var limited: Bool { reasons.contains(.limitedMatch) }
}

struct RecommendationResult: Equatable, Sendable {
    var candidates: [OutfitCandidate] = []
    var issue: RecommendationIssue?
    var approximate = false
    var operations = 0
    var configVersion = FashionRules.version
    var inputFingerprint: String?
    var stylistTrace: StylistTrace?
    var expertShadow: PFIEExpertShadow?
    var academySeedsRated = 0
    var neuralTrace: String? = nil
    var unifiedStatus: UnifiedRunStatus? = nil
    // Transient, already eligible candidates; empty in ordinary recommendation paths.
    var neuralCandidates: [OutfitCandidate] = []
}

/// Preserve the displayed baseline and alternate between new cores and styling
/// variants. Do not generate new outfits or relax eligibility in this stage.
enum NeuralCandidatePool {
    static let maximum = 12

    static func expanded<T>(baseline: [T], ranked: [T], limit: Int,
                            id: (T) -> String, core: (T) -> Set<UUID>) -> [T] {
        let cap = min(maximum, max(0, limit))
        guard cap > 0, !baseline.isEmpty, baseline.count <= cap else { return [] }
        var result = baseline
        var seen = Set(baseline.map(id))
        var represented = Set(baseline.map(core))
        var remaining = ranked.filter { seen.insert(id($0)).inserted }
        var preferVariant = true
        while result.count < cap && !remaining.isEmpty {
            let index = remaining.firstIndex { represented.contains(core($0)) == preferVariant } ?? 0
            let candidate = remaining.remove(at: index)
            result.append(candidate)
            represented.insert(core(candidate))
            preferVariant.toggle()
        }
        return result
    }
}

protocol OutfitRecommending: Sendable {
    func recommend(_ request: RecommendationRequest) async -> RecommendationResult
}

enum FashionTemplate {
    static let bases: [[FashionRole]] = [[.top, .bottom, .footwear], [.onePiece, .footwear]]

    static let capacity = FashionKnowledgeEngine.outfitCapacity

    static func accessorySlot(_ piece: FashionPiece) -> String? {
        let item = piece.garment
        let ontology = item.resolvedOntology
        let canonical = item.ontology?.typeID != nil && ontology?.typeSource?.isVerified == true ? ontology?.typeID : nil
        let subtype = canonical.flatMap { CanonicalGarmentTaxonomy.shared?.type(id: $0)?.legacySubtype }
        return FashionKnowledgeEngine.accessorySlot(canonical: canonical,
                                                     legacy: canonical == nil ? piece.subtype?.rawValue : subtype?.rawValue)
    }

    static func canKeep(_ pieces: [FashionPiece], stacked: Bool = false) -> Bool {
        guard pieces.count <= capacity, pieces.allSatisfy({ $0.role != .unknown }) else { return false }
        let grouped = Dictionary(grouping: pieces, by: \.role)
        let accessories = grouped[.accessory] ?? []
        return FashionKnowledgeEngine.compatibleAccessories(accessories.map(accessorySlot))
            && grouped.allSatisfy { role, items in
                role == .accessory || items.count == 1 || (stacked && role == .midLayer && items.count == 2)
            }
            && !(grouped[.onePiece] != nil && (grouped[.top] != nil || grouped[.bottom] != nil))
    }

    static func isComplete(_ pieces: [FashionPiece], stacked: Bool = false) -> Bool {
        guard Set(pieces.map(\.id)).count == pieces.count, canKeep(pieces, stacked: stacked) else { return false }
        let roles = Set(pieces.map(\.role))
        return bases.contains { Set($0).isSubset(of: roles) }
    }

    static func sorted(_ pieces: [FashionPiece]) -> [FashionPiece] {
        pieces.sorted {
            let first = FashionRole.allCases.firstIndex(of: $0.role)
            let second = FashionRole.allCases.firstIndex(of: $1.role)
            if first == second { return $0.id.uuidString < $1.id.uuidString }
            return (first ?? 0) < (second ?? 0)
        }
    }
}

private struct RankedFashionOutfit {
    let pieces: [FashionPiece]
    let outfit: Outfit
    let coreIDs: Set<UUID>
    let quality: FashionQuality
    let score: Double
    let preference: TasteSnapshot.Estimate?
    let retained: Int
    let refinementGain: Double?
    let changed: Int
    let order: String
}

private struct FashionSearchBudget {
    let limit: Int
    var spent = 0
    var approximate = false

    mutating func take(through end: Int) -> Bool {
        guard spent < min(end, limit) else { approximate = true; return false }
        if spent.isMultiple(of: 32), Task.isCancelled { return false }
        spent += 1
        return true
    }
}

enum FashionEligibility {
    static func fitsDressCode(_ piece: FashionPiece, in context: RecommendationContext) -> Bool {
        guard context.conditions.strictDressCode, let target = context.targetFormality,
              let formality = piece.formality, piece.role != .accessory else { return true }
        return abs(target - formality) <= 0.30
    }

    static func allows(_ piece: FashionPiece, in context: RecommendationContext) -> Bool {
        fitsDressCode(piece, in: context) && piece.isSeasonal(context.requiredSeason)
    }
}

struct FashionSearch {
    let pieces: [FashionPiece]
    let wear: [WearRecord]
    let taste: TasteSnapshot
    let request: RecommendationRequest
    // Opt-in local replay observer. The app supplies none and never records garment IDs.
    var observeInsertion: ((Set<UUID>, UUID, Double, Double, Bool) -> Void)? = nil
    var academyPack: ExpertKnowledgePack? = nil

    private var context: RecommendationContext {
        if FashionFeatures.pfieEnabled { return request.context }
        return .init(day: request.context.day, timeZoneID: request.context.timeZoneID, occasion: request.context.occasion,
                     conditions: .init(allSeasons: true))
    }

    func run() -> RecommendationResult {
        guard !Task.isCancelled else { return .init(issue: .cancelled) }
        let context = context
        if request.intentionalLayering { return intentionalLayering(context: context) }
        let available = pieces.filter {
            $0.garment.isAvailable && !request.excludedIDs.contains($0.id)
                && (request.poolIDs?.contains($0.id) ?? true)
        }
        let locked = available.filter { request.requiredIDs.contains($0.id) }
        guard locked.count == request.requiredIDs.count else { return .init(issue: .lockedItemUnavailable) }
        guard locked.allSatisfy({ $0.role != .unknown }) else { return .init(issue: .needsCategory) }
        guard FashionTemplate.canKeep(locked) else { return .init(issue: .invalidLockCombination) }
        guard locked.allSatisfy({ FashionEligibility.fitsDressCode($0, in: context) }) else {
            return .init(issue: .strictConstraintConflict)
        }
        if let strictSeason = context.requiredSeason, !locked.allSatisfy({ $0.isSeasonal(strictSeason) }) {
            return .init(issue: .strictSeasonConflict(strictSeason))
        }

        let lockedRoles = Dictionary(grouping: locked, by: \.role)
        let required = Set(lockedRoles.keys.filter(\.isCore))
        let templates = FashionTemplate.bases.filter { required.isSubset(of: Set($0)) }
        let classified = available.filter { $0.role != .unknown }
        let dressed = classified.filter { FashionEligibility.fitsDressCode($0, in: context) }
        let eligible = dressed.filter { $0.isSeasonal(context.requiredSeason) }
        let present = Set(eligible.map(\.role))
        let complete = templates.filter { Set($0).isSubset(of: present) }
        guard !complete.isEmpty else {
            let beforeConstraints = Set(classified.map(\.role))
            guard templates.contains(where: { Set($0).isSubset(of: beforeConstraints) }) else {
                let missing = templates.map { $0.filter { !beforeConstraints.contains($0) } }.min { $0.count < $1.count } ?? []
                return .init(issue: .insufficientWardrobe(missing, season: nil))
            }
            if let strictSeason = context.requiredSeason, templates.contains(where: { Set($0).isSubset(of: Set(dressed.map(\.role))) }) {
                return .init(issue: .strictSeasonConflict(strictSeason))
            }
            return .init(issue: .strictConstraintConflict)
        }

        let rotation = FashionRotation(records: wear, context: context, avoiding: request.avoiding)
        let itemScores = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, preliminary($0, rotation: rotation)) })
        let pools = Dictionary(grouping: eligible, by: \.role).mapValues { options in
            options.sorted { first, second in
                let a = itemScores[first.id, default: 0]
                let b = itemScores[second.id, default: 0]
                return a == b ? first.id.uuidString < second.id.uuidString : a > b
            }
        }
        let templatesWithOptions = complete.map { template in
            template.map { role in lockedRoles[role] ?? pools[role, default: []] }
        }
        let lockedOptions = locked.filter { !$0.role.isCore }
        let layers: [FashionRole] = [.midLayer, .outerwear].filter { role in
            lockedRoles[role, default: []].isEmpty && !pools[role, default: []].isEmpty
        }
        let lockedAccessories = lockedRoles[.accessory, default: []]
        let candidatesForAccessories = pools[.accessory, default: []].filter {
            !request.requiredIDs.contains($0.id) && FashionTemplate.canKeep(lockedAccessories + [$0])
        }
        let accessoryKinds = Set(candidatesForAccessories.compactMap(FashionTemplate.accessorySlot))
        let maximumAdditional = FashionTemplate.capacity - (complete.map(\.count).min() ?? 3) - lockedOptions.count
        let accessoryRounds = min(max(0, maximumAdditional), max(candidatesForAccessories.isEmpty ? 0 : 1, accessoryKinds.count))
        let optionalRoles = layers + Array(repeating: FashionRole.accessory, count: accessoryRounds)
        let old = request.previous?.pieces ?? []
        let originalPieces = request.refinement == nil ? [] : pieces.filter { old.contains($0.id) }
        func canShow(_ row: RankedFashionOutfit, excluding excluded: Set<Set<UUID>>) -> Bool {
            !excluded.contains(row.outfit.pieces)
                && (request.refinement == nil || (row.refinementGain != nil && row.quality.score >= request.minimumQuality))
        }
        let changing = old.subtracting(request.requiredIDs)
        var excluded = request.excludedOutfits.union(request.shown)
        if !old.isEmpty { excluded.insert(old) }

        let limit = max(0, min(request.operationLimit, FashionRules.operationsLimit))
        let recoveryReserve = min(192, limit / 8)
        let accessoryReserve = optionalRoles.isEmpty ? 0 : min(640, limit / 4)
        let baseEnd = limit - recoveryReserve - accessoryReserve
        let optionalEnd = limit - recoveryReserve
        var budget = FashionSearchBudget(limit: limit)
        var seen: Set<Set<UUID>> = []
        var rows: [RankedFashionOutfit] = []
        let weight = FashionFeatures.pfieEnabled ? taste.personalWeight(in: context) : 0
        func rate(_ garments: [FashionPiece], until end: Int) -> RankedFashionOutfit? {
            let ids = Set(garments.map(\.id))
            guard !seen.contains(ids), budget.take(through: end) else { return nil }
            seen.insert(ids)
            let ordered = FashionTemplate.sorted(garments)
            let quality = FashionScoring.quality(ordered, context: context)
            var outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: ordered.map(\.id))
            if let previous = request.retainedWearStyleSource { outfit.retainWearStyles(from: previous) }
            let preference = weight > 0 ? taste.estimate(TasteFeatures(pieces: ordered, wearStyles: outfit.activeWearStyles), in: context) : nil
            let personal = preference?.probability ?? 0.5
            let repeatPenalty = FashionFeatures.pfieEnabled ? taste.repeatPenalty(for: outfit, in: context) : 0
            let casualPenalty = context.occasion == .office
                ? 0.018 * Double(ordered.filter { $0.role.isCore && $0.garment.style == .casual }.count) : 0
            let score = FashionRules.clamp((0.90 - weight) * quality.score + weight * personal + 0.10 * rotation.score(ids)
                - rotation.penalty(ids) - 0.03 * (1 - quality.coverage) - casualPenalty
                - FashionScoring.seasonalPenalty(ordered, context: context) - repeatPenalty)
            return RankedFashionOutfit(
                pieces: ordered,
                outfit: outfit,
                coreIDs: Set(ordered.filter(\.role.isCore).map(\.id)),
                quality: quality, score: score, preference: preference, retained: request.preferredIDs.intersection(ids).count,
                refinementGain: request.refinement?.improvement(from: originalPieces, to: ordered),
                changed: changing.subtracting(ids).count, order: ordered.map { $0.id.uuidString }.joined(separator: "|")
            )
        }

        // Score one base from every feasible template before spending the beam budget.
        for groups in templatesWithOptions {
            if let row = rate(groups.map { $0[0] } + lockedOptions, until: baseEnd) { rows.append(row) }
        }
        // An Academy formula can contribute a candidate to the normal bounded PFIE scoring pass.
        var academySeedsRated = 0
        if let pack = academyPack, pack.academy != nil, request.refinement == nil,
           baseEnd - budget.spent >= 32, !Task.isCancelled {
            let byID = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0) })
            let prioritized = eligible.sorted {
                let a = itemScores[$0.id, default: 0], b = itemScores[$1.id, default: 0]
                return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
            }
            let intent = StylingIntent(request: request, available: prioritized, taste: taste)
            let seeds = PFIEExpertExperiment(pack: pack).recipeCandidates(
                prioritized, context: [:], request: request, taste: taste, verifiedOntology: true,
                intent: intent, academyOnly: true, sampleLimit: 12, reserveSample: { budget.take(through: baseEnd) }
            ) { proposal in
                let ids = Set(proposal.map(\.id))
                return !seen.contains(ids) && !excluded.contains(ids) && request.requiredIDs.isSubset(of: ids)
                    && FashionTemplate.isComplete(proposal)
            }
            for seed in seeds {
                let garments = seed.ids.compactMap { byID[$0] }
                if garments.count == seed.ids.count, let row = rate(garments, until: baseEnd) {
                    rows.append(row)
                    academySeedsRated += 1
                }
            }
        }
        for (index, groups) in templatesWithOptions.enumerated() {
            let remainingTemplates = templatesWithOptions.count - index
            let end = budget.spent + max(0, baseEnd - budget.spent) / remainingTemplates
            let product = productSize(upTo: 500, groups: groups)
            if let product {
                for item in 1..<product {
                    if Task.isCancelled { return .init(issue: .cancelled, operations: budget.spent) }
                    if budget.spent >= end { budget.approximate = true; break }
                    if let row = rate(cartesianBase(groups, at: item) + lockedOptions, until: end) { rows.append(row) }
                }
            } else {
                budget.approximate = true
                let bases = beamBases(groups.map(diversePool), scores: itemScores, budget: &budget, end: end)
                for base in bases {
                    if let row = rate(base + lockedOptions, until: end) { rows.append(row) }
                }
            }
        }

        var optionalNeuralRows: [RankedFashionOutfit] = []
        for (index, role) in optionalRoles.enumerated() {
            let end = budget.spent + max(0, optionalEnd - budget.spent) / (optionalRoles.count - index)
            let availableOptions = pools[role, default: []].filter { !request.requiredIDs.contains($0.id) }
            let options = diversePool(availableOptions)
            let parents = expansionParents(rows, excluded: excluded)
            if availableOptions.count > options.count || parents.count < rows.count { budget.approximate = true }
            var next: [RankedFashionOutfit] = []
            // Preserve the original four-option pass across all bases. Spend
            // remaining budget on additional diverse options, evaluating the
            // actual outfit rather than discarding every option after the fourth.
            for round in [Array(options.prefix(4)), Array(options.dropFirst(4))] where !round.isEmpty {
                for base in parents {
                    if budget.spent >= end { budget.approximate = true; break }
                    for piece in round where !base.outfit.pieces.contains(piece.id) {
                        if budget.spent >= end { budget.approximate = true; break }
                        let expanded = base.pieces + [piece]
                        guard FashionTemplate.canKeep(expanded), let other = rate(expanded, until: end) else { continue }
                        let improves = other.score >= base.score + (role == .accessory ? 0.02 : 0.004)
                        let admitted = improves || other.refinementGain != nil || request.preferredIDs.contains(piece.id) || excluded.contains(base.outfit.pieces)
                        observeInsertion?(base.outfit.pieces, piece.id, base.score, other.score, admitted)
                        if admitted {
                            next.append(other)
                        } else if request.neuralCandidateLimit > 0,
                                  other.quality.score >= request.minimumQuality,
                                  other.quality.score >= base.quality.score - 0.02,
                                  !excluded.contains(other.outfit.pieces) {
                            // Already scored by PFIE. Keep a bounded same-core lane for
                            // the optional model without admitting those rows to the
                            // ordinary PFIE output or charging another search operation.
                            optionalNeuralRows.append(other)
                            if optionalNeuralRows.count > 2 * NeuralCandidatePool.maximum {
                                optionalNeuralRows.sort(by: ranksBefore)
                                optionalNeuralRows.removeLast()
                            }
                        }
                    }
                }
            }
            rows += next
        }

        // A beam cutoff is a work budget. Spend part of the existing recovery
        // reserve on candidates outside it, even when a baseline already exists.
        let broadGroups = templatesWithOptions.filter { groups in groups.contains { $0.count > FashionRules.poolLimit } }
        if budget.approximate, !broadGroups.isEmpty, !Task.isCancelled {
            let count = min(recoveryReserve / 2, limit - budget.spent)
            let phase = context.day.id.utf8.reduce(0) { ($0 &* 31) &+ Int($1) } & Int.max
            for index in 0..<count {
                let groups = broadGroups[index % broadGroups.count]
                let step = (phase % max(1, groups.map(\.count).max() ?? 1)) + index / broadGroups.count
                let base = recoveryBase(groups, at: step)
                let items = base + lockedOptions
                guard !excluded.contains(Set(items.map(\.id))) else { continue }
                if let entry = rate(items, until: limit) { rows.append(entry) }
            }
        }

        let resultLimit = max(1, min(50, request.limit))
        var allowed = rows.filter { canShow($0, excluding: excluded) }
        if allowed.isEmpty && budget.approximate {
            // Relax only the ranked pool. Locked roles and eligibility still come from the original groups.
            let baseProbes = optionalRoles.isEmpty ? recoveryReserve : recoveryReserve / 2
            for index in 0..<baseProbes where allowed.count < resultLimit {
                if budget.spent >= limit || Task.isCancelled { break }
                let groups = templatesWithOptions[index % templatesWithOptions.count]
                let base = recoveryBase(groups, at: index / templatesWithOptions.count)
                if let row = rate(base + lockedOptions, until: limit), canShow(row, excluding: excluded) {
                    allowed.append(row)
                }
            }
            if allowed.isEmpty {
                let parents = expansionParents(rows, excluded: excluded)
                let options = [FashionRole.midLayer, .outerwear, .accessory].filter(optionalRoles.contains).flatMap { role in
                    let items = pools[role, default: []].filter { !request.requiredIDs.contains($0.id) }
                    return Array(items.dropFirst(4)) + items.prefix(4)
                }
                if !parents.isEmpty && !options.isEmpty {
                    for index in 0..<(recoveryReserve - baseProbes) where allowed.count < resultLimit {
                        if budget.spent >= limit || Task.isCancelled { break }
                        let parent = parents[(index / options.count) % parents.count]
                        let item = options[index % options.count]
                        guard !parent.outfit.pieces.contains(item.id) else { continue }
                        let pieces = parent.pieces + [item]
                        guard FashionTemplate.canKeep(pieces),
                              let row = rate(pieces, until: limit), canShow(row, excluding: excluded) else { continue }
                        allowed.append(row)
                    }
                }
            }
        }
        if Task.isCancelled { return .init(issue: .cancelled, approximate: budget.approximate, operations: budget.spent) }
        guard let best = allowed.min(by: ranksBefore) else {
            return .init(issue: budget.approximate ? .searchLimit : (request.refinement == nil ? .exhausted : .noRefinementMatch),
                         approximate: budget.approximate, operations: budget.spent)
        }

        // Keep explicit repair preferences. For ordinary regeneration, a more
        // different but below-floor outfit must not hide a quality-qualified
        // alternative with fewer changes. The gate is independent of learned scores.
        let retained = allowed.filter { $0.retained == best.retained }
        let eligibleForChangeRanking = FashionRegenerationQualityGate.select(
            retained, active: request.mode == .regenerate && request.refinement == nil,
            minimumQuality: request.minimumQuality, quality: { $0.quality.score }
        )
        guard !eligibleForChangeRanking.isEmpty else {
            return .init(issue: .noQualityMatch, approximate: budget.approximate, operations: budget.spent)
        }
        let preferredChange = eligibleForChangeRanking.min(by: ranksBefore)?.changed ?? best.changed
        let feasible = eligibleForChangeRanking.filter { request.refinement != nil || $0.changed == preferredChange }
        let qualifying = feasible.filter { $0.quality.score >= request.minimumQuality }
        let ranked = (qualifying.isEmpty ? feasible : qualifying).sorted(by: ranksBefore)
        let selected = diverse(ranked, limit: resultLimit)
        func candidate(_ row: RankedFashionOutfit) -> OutfitCandidate {
            var reasons = FashionScoring.reasons(row.pieces, quality: row.quality, context: context)
            if !request.requiredIDs.isEmpty { reasons.insert(.retainedSelection, at: 0) }
            if row.preference?.previousChoices == true { reasons.insert(.personalPreference, at: 0) }
            if row.preference?.conditionsFeedback == true { reasons.insert(.personalConditions, at: 0) }
            if qualifying.isEmpty { reasons.append(.limitedMatch) }
            return OutfitCandidate(outfit: row.outfit, coreIDs: row.coreIDs, quality: row.quality, score: row.score, reasons: reasons)
        }
        // Normal search reserves work for recovery but normally spends it only
        // when no result exists. In the neural experiment, use the remaining
        // existing budget to sample beyond the preliminary top-20 pools.
        // Never replace the original selected baseline or raise the work cap.
        var exploration: [RankedFashionOutfit] = []
        if request.neuralCandidateLimit > selected.count, request.refinement == nil,
           budget.approximate, !selected.isEmpty, !Task.isCancelled {
            let distantGroups = templatesWithOptions.filter { groups in
                groups.contains { $0.count > FashionRules.poolLimit }
            }
            let distantOptions = [FashionRole.midLayer, .outerwear, .accessory]
                .filter(optionalRoles.contains).flatMap { role in
                    pools[role, default: []].dropFirst(FashionRules.poolLimit)
                }
            let probeCount = min(recoveryReserve, max(0, limit - budget.spent))
            func accept(_ row: RankedFashionOutfit?) {
                guard let row, canShow(row, excluding: excluded),
                      row.retained == best.retained, row.changed == preferredChange,
                      qualifying.isEmpty || row.quality.score >= request.minimumQuality else { return }
                // Do not mix below-floor and qualifying sets in an all-limited
                // baseline: the protected quality band must not change.
                if qualifying.isEmpty && row.quality.score >= request.minimumQuality { return }
                exploration.append(row)
            }
            for index in 0..<probeCount {
                if Task.isCancelled || budget.spent >= limit { break }
                if !distantGroups.isEmpty && (distantOptions.isEmpty || index.isMultiple(of: 2)) {
                    let step = distantOptions.isEmpty ? index : index / 2
                    let groups = distantGroups[step % distantGroups.count]
                    accept(rate(recoveryBase(groups, at: step / distantGroups.count) + lockedOptions, until: limit))
                } else if !distantOptions.isEmpty {
                    let step = distantGroups.isEmpty ? index : index / 2
                    let parent = selected[step % selected.count]
                    let item = distantOptions[(step / selected.count) % distantOptions.count]
                    let items = parent.pieces + [item]
                    if !parent.outfit.pieces.contains(item.id), FashionTemplate.canKeep(items) {
                        accept(rate(items, until: limit))
                    }
                }
            }
        }
        if Task.isCancelled { return .init(issue: .cancelled, approximate: budget.approximate, operations: budget.spent) }
        let expanded: [RankedFashionOutfit]
        if request.neuralCandidateLimit > 0 {
            let protected = optionalNeuralRows.filter {
                !qualifying.isEmpty && $0.retained == best.retained && $0.changed == preferredChange
            }
            let additional = exploration + protected
            let experimentalRanked = additional.isEmpty ? ranked : (ranked + additional).sorted(by: ranksBefore)
            expanded = NeuralCandidatePool.expanded(baseline: selected, ranked: experimentalRanked,
                limit: request.neuralCandidateLimit, id: { $0.outfit.stylingIdentity }, core: { $0.coreIDs })
        } else { expanded = [] }
        return .init(candidates: selected.map(candidate), approximate: budget.approximate,
                     operations: budget.spent, academySeedsRated: academySeedsRated, neuralCandidates: expanded.map(candidate))
    }

    private func intentionalLayering(context: RecommendationContext) -> RecommendationResult {
        let available = pieces.filter {
            $0.garment.isAvailable && !request.excludedIDs.contains($0.id)
                && (request.poolIDs?.contains($0.id) ?? true)
        }
        let locked = available.filter { request.requiredIDs.contains($0.id) }
        guard locked.count == request.requiredIDs.count else { return .init(issue: .lockedItemUnavailable) }
        guard locked.allSatisfy({ $0.role != .unknown }) else { return .init(issue: .needsCategory) }
        guard locked.allSatisfy({ FashionEligibility.fitsDressCode($0, in: context) }) else {
            return .init(issue: .strictConstraintConflict)
        }
        if let season = context.requiredSeason, !locked.allSatisfy({ $0.isSeasonal(season) }) {
            return .init(issue: .strictSeasonConflict(season))
        }

        let classified = available.filter { $0.role != .unknown }
        let present = Set(classified.map(\.role))
        let requiredCore = Set(locked.map(\.role)).intersection([.bottom, .onePiece, .footwear])
        let bases = FashionTemplate.bases.filter { requiredCore.isSubset(of: Set($0)) }
        guard !bases.isEmpty else { return .init(issue: .invalidLockCombination) }
        guard bases.contains(where: { Set($0).isSubset(of: present) }) else {
            let missing = bases.map { $0.filter { !present.contains($0) } }.min { $0.count < $1.count } ?? []
            return .init(issue: .insufficientWardrobe(missing, season: nil))
        }
        let eligible = classified.filter { FashionEligibility.allows($0, in: context) }
        let roles = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, StyleLayering.roles(for: $0)) })
        let rotation = FashionRotation(records: wear, context: context, avoiding: request.avoiding)
        let scored = eligible.map { (piece: $0, score: preliminary($0, rotation: rotation)) }.sorted {
            if request.requiredIDs.contains($0.piece.id) != request.requiredIDs.contains($1.piece.id) {
                return request.requiredIDs.contains($0.piece.id)
            }
            return $0.score == $1.score ? $0.piece.id.uuidString < $1.piece.id.uuidString : $0.score > $1.score
        }.map(\.piece)
        let accessories = locked.filter { $0.role == .accessory }
        guard FashionTemplate.canKeep(accessories) else { return .init(issue: .invalidLockCombination) }
        let required = request.requiredIDs.subtracting(accessories.map(\.id))
        let marker = request.shown.union(request.excludedOutfits)
        let last = request.previous?.pieces ?? []
        let starting = max(0, min(request.operationLimit, FashionRules.operationsLimit))
        var remaining = starting
        var rows: [OutfitCandidate] = []
        var seen = Set<String>()
        let templates = bases.flatMap { base in
            let canStackMids = eligible.contains { piece in
                guard roles[piece.id]?.contains(.midLayer) == true,
                      case let .level(capacity)? = PFIETaxonomyBridge.fact("layering_capacity", on: piece.garment)?.value else { return false }
                return capacity >= 2
            }
            var stacks: [[FashionRole]] = [[.midLayer], [.outerwear], [.midLayer, .outerwear]]
            if canStackMids { stacks += [[.midLayer, .midLayer], [.midLayer, .midLayer, .outerwear]] }
            return stacks.map { base + $0 }
        }
        for (index, template) in templates.enumerated() {
            if Task.isCancelled { return .init(issue: .cancelled, operations: starting - remaining) }
            guard template.count + accessories.count <= FashionTemplate.capacity else { continue }
            let limit = remaining - remaining / (templates.count - index)
            let slots = template.map { role in (role, scored.filter { roles[$0.id]?.contains(role) == true }) }
            guard !slots.contains(where: { $0.1.isEmpty }) else { continue }
            let byConstraint = slots.sorted {
                if $0.1.count == $1.1.count { return $0.0.rawValue < $1.0.rawValue }
                return $0.1.count < $1.1.count
            }

            func visit(_ depth: Int, entries: [StyleLayering.Placement], ids: Set<UUID>) {
                guard remaining > limit, !Task.isCancelled else { return }
                remaining -= 1
                if depth == byConstraint.count {
                    guard required.isSubset(of: ids) else { return }
                    let all = ids.union(accessories.map(\.id))
                    guard !marker.contains(all) else { return }
                    let placements = entries + accessories.map { StyleLayering.Placement(garmentID: $0.id, role: .accessory) }
                    let originals = eligible.filter { ids.contains($0.id) } + accessories
                    guard let arranged = StyleLayering.arranged(originals, placements: placements, context: context) else { return }
                    let quality = FashionScoring.quality(arranged, context: context)
                    let preserved = Double(last.intersection(all).count) / Double(max(1, last.count))
                    let core = Set(arranged.filter(\.role.isCore).map(\.id))
                    var outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: arranged.map(\.id),
                                        layering: placements)
                    if let previous = request.retainedWearStyleSource { outfit.retainWearStyles(from: previous) }
                    guard outfit.stylingIdentity != request.previous?.stylingIdentity,
                          seen.insert(outfit.stylingIdentity).inserted else { return }
                    let weight = taste.personalWeight(in: context)
                    let personal = weight > 0 ? taste.preference(TasteFeatures(pieces: arranged, wearStyles: outfit.activeWearStyles), in: context) : 0.5
                    let score = (1 - weight) * quality.score + weight * personal
                        - FashionScoring.seasonalPenalty(arranged, context: context) + preserved * 0.06
                    var reasons = FashionScoring.reasons(arranged, quality: quality, context: context)
                    if !request.requiredIDs.isEmpty { reasons.insert(.retainedSelection, at: 0) }
                    if quality.score < request.minimumQuality { reasons.append(.limitedMatch) }
                    rows.append(.init(outfit: outfit, coreIDs: core, quality: quality, score: score, reasons: reasons))
                    return
                }
                let pending = required.subtracting(ids)
                guard pending.count <= byConstraint.count - depth else { return }
                let tail = byConstraint[depth...]
                guard pending.allSatisfy({ id in tail.contains { $0.1.contains { $0.id == id } } }) else { return }
                let (role, options) = byConstraint[depth]
                for piece in options where !ids.contains(piece.id) {
                    if remaining <= limit || Task.isCancelled { return }
                    if pending.count == tail.count, !pending.contains(piece.id) { continue }
                    visit(depth + 1, entries: entries + [.init(garmentID: piece.id, role: role)], ids: ids.union([piece.id]))
                }
            }
            visit(0, entries: [], ids: [])
        }
        if Task.isCancelled { return .init(issue: .cancelled, operations: starting - remaining) }
        let sorted = rows.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.id < $1.id
        }
        let resultLimit = max(1, min(50, request.limit))
        let qualifying = sorted.filter { $0.quality.score >= request.minimumQuality }
        let ranked = qualifying.isEmpty ? sorted : qualifying
        var ensembles = Set<[UUID]>()
        var distinctStacks = ranked.filter { row in
            let layers = row.outfit.layering?.filter { $0.role == .midLayer || $0.role == .outerwear } ?? []
            return ensembles.insert(layers.map(\.garmentID)).inserted
        }
        let first = Set(distinctStacks.map(\.id))
        distinctStacks += ranked.filter { !first.contains($0.id) }
        return .init(candidates: Array(distinctStacks.prefix(resultLimit)),
                     issue: rows.isEmpty ? .noIntentionalLayering : nil,
                     approximate: remaining == 0, operations: starting - remaining)
    }

    private func productSize(upTo limit: Int, groups: [[FashionPiece]]) -> Int? {
        var size = 1
        for group in groups {
            guard !group.isEmpty, size <= limit / group.count else { return nil }
            size *= group.count
        }
        return size
    }

    private func cartesianBase(_ groups: [[FashionPiece]], at index: Int) -> [FashionPiece] {
        var quotient = index
        return groups.map { group in
            let piece = group[quotient % group.count]
            quotient /= group.count
            return piece
        }
    }

    private func recoveryBase(_ groups: [[FashionPiece]], at index: Int) -> [FashionPiece] {
        let pivot = index % groups.count
        let repeatIndex = index / groups.count
        return groups.enumerated().map { slot, group in
            let start = min(FashionRules.poolLimit, group.count - 1)
            let offset = slot == pivot ? (start + repeatIndex) % group.count : (repeatIndex / max(1, groups[pivot].count)) % group.count
            return group[offset]
        }
    }

    private func diversePool(_ options: [FashionPiece]) -> [FashionPiece] {
        guard options.count > FashionRules.poolLimit else { return options }
        let best = Array(options.prefix(14))
        func key(_ piece: FashionPiece) -> String { "\(piece.garment.color.rawValue):\(piece.subtype?.rawValue ?? "")" }
        var represented = Set(best.map(key))
        let diverse = options.dropFirst(14).filter { represented.insert(key($0)).inserted }
        let diverseIDs = Set(diverse.map(\.id))
        let remainder = options.dropFirst(14).filter { !diverseIDs.contains($0.id) }
        return best + (diverse + remainder).prefix(FashionRules.poolLimit - best.count)
    }

    private func beamBases(_ groups: [[FashionPiece]], scores: [UUID: Double], budget: inout FashionSearchBudget,
                           end: Int) -> [[FashionPiece]] {
        struct Partial {
            let pieces: [FashionPiece]
            let value: Double
            let key: String
        }
        var beam = [Partial(pieces: [], value: 0, key: "")]
        for (index, group) in groups.enumerated() {
            let endOfLevel = budget.spent + max(0, end - budget.spent) / (groups.count - index + 1)
            var next: [Partial] = []
            expansion: for item in group {
                for base in beam {
                    guard budget.take(through: endOfLevel) else { break expansion }
                    let harmony = base.pieces.compactMap { FashionColor.harmony($0.palette, item.palette) }
                    let color = harmony.isEmpty ? 0.60 : harmony.reduce(0, +) / Double(harmony.count)
                    next.append(.init(pieces: base.pieces + [item], value: base.value + scores[item.id, default: 0] + 0.25 * color,
                                      key: base.key + item.id.uuidString))
                }
            }
            beam = Array(next.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(FashionRules.beamWidth))
            if beam.isEmpty { break }
        }
        return beam.map(\.pieces)
    }

    private func expansionParents(_ rows: [RankedFashionOutfit], excluded: Set<Set<UUID>>) -> [RankedFashionOutfit] {
        let ranked = rows.sorted {
            let a = excluded.contains($0.outfit.pieces)
            let b = excluded.contains($1.outfit.pieces)
            return a == b ? ranksBefore($0, $1) : !a
        }
        let pair = ranked.filter { $0.coreIDs.count == 3 }
        let single = ranked.filter { $0.coreIDs.count == 2 }
        var result: [RankedFashionOutfit] = []
        for index in 0..<min(FashionRules.completeLimit, max(pair.count, single.count)) {
            if index < pair.count { result.append(pair[index]) }
            if index < single.count { result.append(single[index]) }
            if result.count >= FashionRules.completeLimit { break }
        }
        return Array(result.prefix(FashionRules.completeLimit))
    }

    private func preliminary(_ piece: FashionPiece, rotation: FashionRotation) -> Double {
        let fit: Double
        if let target = context.targetFormality, let formality = piece.formality {
            fit = FashionRules.clamp(1 - abs(target - formality) / 0.75)
        } else {
            fit = 0.60
        }
        let prior = FashionFeatures.pfieEnabled && taste.eventCount > 0
            ? taste.preference(TasteFeatures(pieces: [piece]), in: context) : 0.5
        let preference = request.preferredIDs.contains(piece.id) ? 1.0 : 0
        return 0.4 * fit + 0.4 * prior + 0.2 * rotation.itemRecency(piece.id)
            + preference - FashionScoring.seasonalPenalty([piece], context: context)
            + (request.refinement?.preliminaryBias(piece) ?? 0)
            + 0.15 * ((FashionScoring.directionAffinity([piece], context: context) ?? 0.6) - 0.6)
    }

    private func ranksBefore(_ first: RankedFashionOutfit, _ second: RankedFashionOutfit) -> Bool {
        if first.retained != second.retained { return first.retained > second.retained }
        if request.refinement != nil {
            // Prefer a fitting outfit over a maximal but less appropriate change.
            let a = first.score + 0.12 * min(first.refinementGain ?? 0, 1)
            let b = second.score + 0.12 * min(second.refinementGain ?? 0, 1)
            if a != b { return a > b }
            if first.changed != second.changed { return first.changed < second.changed }
        }
        if first.changed != second.changed { return first.changed > second.changed }
        if first.score != second.score { return first.score > second.score }
        return first.order < second.order
    }

    private func diverse(_ rows: [RankedFashionOutfit], limit: Int) -> [RankedFashionOutfit] {
        var cores: Set<Set<UUID>> = []
        var remaining = rows.filter { cores.insert($0.coreIDs).inserted }
        var chosen: [RankedFashionOutfit] = []
        while !remaining.isEmpty && chosen.count < limit {
            let sorted = remaining.indices.map { index -> (Int, Double) in
                let candidate = remaining[index]
                let overlap = chosen.map {
                    Double(candidate.coreIDs.intersection($0.coreIDs).count) / Double(candidate.coreIDs.union($0.coreIDs).count)
                }.max() ?? 0
                return (index, 0.85 * candidate.score - 0.15 * overlap)
            }
            guard let best = sorted.max(by: { $0.1 == $1.1 ? $0.0 > $1.0 : $0.1 < $1.1 }) else { break }
            chosen.append(remaining.remove(at: best.0))
        }
        return chosen
    }
}


/// A quality floor must take precedence over novelty in a normal regeneration.
/// Retention and hard eligibility have already been resolved by FashionSearch.
enum FashionRegenerationQualityGate {
    static func select<T>(_ eligible: [T], active: Bool, minimumQuality: Double,
                          quality: (T) -> Double) -> [T] {
        guard active else { return eligible }
        return eligible.filter { quality($0) >= minimumQuality }
    }
}

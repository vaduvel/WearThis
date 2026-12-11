import Foundation

/// Development arms. Release builds always use the accepted personal baseline.
enum StylistArm: String, CaseIterable {
    case baseline, recipes, holistic, full

    static let launch: Self = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-wearthis-pfie21"), args.indices.contains(index + 1) {
            return Self(rawValue: args[index + 1]) ?? .baseline
        }
        #endif
        return .baseline
    }()
}

/// A direction is a search prior. An explicit dress code and locked pieces
/// can support a mix, e.g. tailored separates and deliberately sporty shoes.
struct StylingIntent {
    let styles: Set<FashionStyle>
    let dressCode: FashionDressCode?
    let office: Bool
    let allowsSport: Bool

    func officeSportFootwear(_ shoes: FashionPiece) -> Bool {
        guard office, !allowsSport, shoes.subtype == .sneakers else { return false }
        let verifiedRunningShoe = shoes.intelligence.canonicalType == "running_shoes"
        let accent = shoes.garment.color != .other && !shoes.garment.color.isNeutral
        return verifiedRunningShoe || accent || dressCode == .businessFormal
    }

    func matchesRecipeStyle(_ key: String?) -> Bool {
        switch key {
        case "minimal": return styles.contains(.minimalist)
        case "relaxed": return styles.contains(.casual)
        case "sportyChic": return allowsSport
        default: return key.flatMap(FashionStyle.init(rawValue:)).map(styles.contains) ?? false
        }
    }

    init(request: RecommendationRequest, available: [FashionPiece], taste: TasteSnapshot) {
        let context = request.context
        office = context.conditions.dressCode?.professional == true || context.occasion == .office
        let code = context.conditions.dressCode ?? (office ? .smartCasual : nil)
        dressCode = code
        var preferred: Set<FashionStyle>
        switch code {
        case .businessFormal, .conservativeOffice, .interview: preferred = [.business, .formal, .classic]
        case .event, .cocktail, .gala: preferred = [.formal, .classic]
        case .smartCasual, .relaxedOffice, .businessCasual, .restaurant: preferred = [.classic, .smartCasual]
        case .sport: preferred = [.sporty, .casual]
        case .casual: preferred = [.casual, .streetwear]
        case nil: preferred = context.occasion == .event ? [.formal, .classic] : [.casual, .smartCasual]
        }
        let anchors = available.filter { request.requiredIDs.contains($0.id) }
        for item in anchors { preferred.formUnion(item.styles) }
        if taste.personalWeight(in: context) > 0 {
            for item in available where taste.preference(TasteFeatures(pieces: [item]), in: context) > 0.65 {
                preferred.formUnion(item.styles)
            }
        }
        if let explicit = context.conditions.styleDirection { preferred = [explicit] }
        styles = preferred
        allowsSport = code == .sport || code == .casual || context.conditions.styleDirection == .sporty || anchors.contains { $0.role == .footwear && $0.styles.contains(.sporty) }
    }
}

struct StylistAssessment {
    let aesthetic: Double
    let confidence: Double
    let findings: Set<String>
    let reasons: [FashionReason]
    let practical: Double

    init(_ pieces: [FashionPiece], quality: FashionQuality, intent: StylingIntent,
         request: RecommendationRequest, pack: ExpertKnowledgePack?, critique: Bool) {
        let context = request.context
        let top = pieces.first { $0.role == .top || $0.role == .onePiece }
        let bottom = pieces.first { $0.role == .bottom }
        let shoes = pieces.first { $0.role == .footwear }
        let middle = pieces.first { $0.role == .midLayer }
        let outer = pieces.first { $0.role == .outerwear }
        let under = middle ?? top
        let palette = pieces.map(\.garment.color)
        let completePalette = !palette.contains(.other)
        let chromatic = pieces.filter { !$0.garment.color.isNeutral && $0.garment.color != .other }
        let accents = Set(chromatic.map(\.garment.color))
        let garmentColors = Set(palette)
        let core = pieces.filter { $0.role.isCore }
        let knownStyles = core.filter { !$0.styles.isEmpty }
        let coherence = FashionScoring.directionAffinity(pieces, context: context) ?? (knownStyles.isEmpty ? nil : Double(knownStyles.filter { !$0.styles.isDisjoint(with: intent.styles) }.count) / Double(knownStyles.count))
        let silhouette = top.flatMap { upper in bottom.flatMap { FashionCompatibility.proportions(upper, $0) } }
        let knownPalette = pieces.filter { $0.paletteVerified && !$0.palette.isEmpty }.count
        let indoor = context.conditions.exposure == .indoor
        let cold = !indoor && (context.effectiveTemperature ?? 99) < 12
        let rain = !indoor && context.conditions.rain
        let winterTransit = !indoor && context.effectiveTemperature == nil && context.season == .winter
        let knitBase = top?.subtype == .sweater || top?.subtype == .hoodie || top?.texture == .knit
        let duplicateKnit = knitBase && middle?.subtype == .cardigan
        // Cold weather can justify the extra knit only if removing it reduces
        // thermal suitability; winter on its own is insufficient evidence.
        var needsKnit = false
        if duplicateKnit && cold, let middle, let weather = quality.weather {
            let removed = pieces.filter { $0.id != middle.id }
            needsKnit = weather > (FashionScoring.quality(removed, context: context).weather ?? weather) + 0.02
        }
        let officeSport = shoes.map(intent.officeSportFootwear) ?? false
        let hasIndoorOuter = indoor && outer != nil && (outer?.warmth ?? 0) >= 2
        let competingLayers = duplicateKnit && !needsKnit
        let innerConflict = under?.silhouette == .voluminous && outer?.silhouette == .fitted
        var problems = Set<String>()
        var notes = [FashionReason]()
        if critique, let pack {
            let facts = ExpertFeatureAdapter.evidence(pieces, request: request, mode: .verifiedOntologyShadow)
            for rule in pack.critic where rule.evaluate(facts) == .hit { problems.insert(rule.id) }
            if pieces.contains(where: { $0.garment.ontology != nil }),
               PFIETaxonomyLayerPlanner.plan(pieces.map(PFIETaxonomyBridge.layerInput))?.evidence == .verifiedConflict {
                problems.insert("construction")
            }
        }
        if competingLayers { problems.insert("duplicateKnit") }
        if hasIndoorOuter { problems.insert("indoorCoat") }
        if innerConflict { problems.insert("volume") }
        if officeSport { problems.insert("officeFootwear") }

        let layering: Double? = competingLayers || hasIndoorOuter || innerConflict ? 0.20 :
            (top?.subtype != nil && (middle?.subtype != nil || outer?.subtype != nil) ? 0.85 : nil)
        let printed = pieces.filter { $0.pattern != nil && $0.pattern != .solid }
        let competingPrints = printed.count >= 2 && accents.count >= 2 && !intent.allowsSport
        if competingPrints { problems.insert("competingPrints") }
        let hierarchy: Double? = completePalette ? (competingPrints ? 0.40 : accents.count <= 1 ? 0.90 : accents.count == 2 ? 0.70 : 0.48) : nil
        var materials = [Double]()
        for (index, item) in pieces.enumerated() {
            for other in pieces.dropFirst(index + 1) {
                if let score = FashionCompatibility.materials(item, other) { materials.append(score) }
            }
        }
        let material = materials.isEmpty ? nil : materials.reduce(0, +) / Double(materials.count)
        let finish = shoes?.formality.flatMap { value in context.targetFormality.map { target in
            officeSport ? 0.30 : FashionRules.clamp(1 - abs(target - value))
        } }
        let accessories = pieces.filter { $0.role == .accessory && $0.garment.color != .other }
        let repeatedColors = Set(core.map(\.garment.color))
        let accessoryEcho = accessories.isEmpty ? nil : Double(accessories.filter {
            $0.garment.color.isNeutral || repeatedColors.contains($0.garment.color)
        }.count) / Double(accessories.count)
        let finishing = finish.map { shoe in accessoryEcho.map { 0.8 * shoe + 0.2 * $0 } ?? shoe }
        let dimensions: [(Double, Double?)] = [(0.25, coherence), (0.15, silhouette),
            (0.15, knownPalette >= 2 ? quality.color : nil),
            (0.15, core.contains(where: { $0.formality != nil }) ? quality.occasion : nil),
            (0.10, layering), (0.10, hierarchy), (0.05, material), (0.05, finishing)]
        let coverage = dimensions.reduce(0.0) { $0 + ($1.1 == nil ? 0 : $1.0) }
        confidence = coverage
        // Unknowns retain a neutral prior; confidence is evidence coverage, not accuracy.
        aesthetic = dimensions.reduce(0.0) { $0 + $1.0 * ($1.1 ?? 0.60) }
        practical = (quality.weather ?? 0.6) * 0.16
            + (winterTransit && (outer?.warmth ?? 0) >= 2 ? 0.040 : 0)
            + (rain && outer?.garment.fashionAttributes?.rainSuitable == true ? 0.06 : 0)
            - FashionScoring.seasonalPenalty(pieces, context: context)
        findings = problems
        if competingLayers, let top {
            notes.append(.stylingCompromise("„" + top.garment.title + "” și cardiganul au un rol asemănător. Poți păstra doar unul dintre ele."))
        }
        if competingPrints { notes.append(.stylingCompromise("Mai multe imprimeuri și accente atrag atenția. Pentru o variantă mai liniștită, poți păstra unul singur.")) }
        if hasIndoorOuter { notes.append(.stylingCompromise("Piesa groasă de exterior poate rămâne la garderobă în timpul zilei.")) }
        if officeSport { notes.append(.stylingCompromise("Pantofii sport dau ținutei de birou o direcție mai relaxată.")) }
        if problems.contains("construction") { notes.append(.stylingCompromise("Verifică ordinea straturilor. Una dintre piese este marcată ca nepotrivită peste alt strat.")) }
        if innerConflict { notes.append(.stylingCompromise("Un strat amplu sub o piesă cambrată poate limita libertatea de mișcare.")) }
        if completePalette && chromatic.count == 1, let accent = chromatic.first {
            notes.append(.styling("Piesa de accent este „" + accent.garment.title + "”. Celelalte piese au culori de bază neutre."))
        } else if completePalette && garmentColors.count == 1 {
            notes.append(.styling("Piesele repetă aceeași culoare de bază pentru o ținută tonală."))
        } else if completePalette && accents.isEmpty {
            notes.append(.styling("Nuanțele neutre leagă partea de sus de încălțăminte."))
        } else if top?.subtype == .blouse && bottom?.subtype == .wideLegTrousers {
            notes.append(.styling("Bluza și pantalonii largi formează o bază cu o linie relaxată."))
        }
        if needsKnit { notes.append(.styling("Stratul de tricot aduce căldură la temperatura selectată pentru exterior.")) }
        reasons = notes
    }
}

struct StylistTrace: Equatable, Sendable {
    var recipes = 0
    var evaluated = 0
    var editAttempts = 0
    var editPreselectionChecks = 0
    var improvedEdits = 0
    var topFindings: [String] = []
    var topConfidence: Double?
    var topAesthetic: Double?
}

struct HolisticStylist {
    let arm: StylistArm
    let pack: ExpertKnowledgePack
    let request: RecommendationRequest
    let inventory: [FashionPiece]
    let taste: TasteSnapshot
    let wear: [WearRecord]

    private struct Row {
        let items: [FashionPiece]
        let candidate: OutfitCandidate
        let assessment: StylistAssessment?
        let retained: Int
        let qualityPass: Bool
        let conflicts: Int
        let changed: Int
    }

    /// Rank bounded refiner proposals by their relationship to the actual base,
    /// not by the arbitrary ID order of wardrobe records. Full evaluation and
    /// admission still obey the existing edit budget and hard constraints.
    static func rankedEditOptions(_ candidates: [FashionPiece], base: [FashionPiece],
                                  context: RecommendationContext, limit: Int) -> [FashionPiece] {
        let options = candidates.compactMap { candidate -> (FashionPiece, Double)? in
            guard !Task.isCancelled, candidate.garment.isAvailable,
                  FashionEligibility.allows(candidate, in: context),
                  FashionTemplate.isComplete(base + [candidate]) else { return nil }
            let quality = FashionScoring.quality(base + [candidate], context: context)
            return (candidate, quality.score - FashionScoring.seasonalPenalty(base + [candidate], context: context))
        }
        return options.sorted { a, b in
            a.1 == b.1 ? a.0.id.uuidString < b.0.id.uuidString : a.1 > b.1
        }.prefix(max(0, limit)).map { $0.0 }
    }

    func run() -> RecommendationResult {
        let available = inventory.filter { $0.garment.isAvailable && $0.role != .unknown &&
            !request.excludedIDs.contains($0.id) && (request.poolIDs?.contains($0.id) ?? true) &&
            FashionEligibility.allows($0, in: request.context) }.sorted { $0.id.uuidString < $1.id.uuidString }
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        let intent = StylingIntent(request: request, available: available, taste: taste)
        let previous = request.previous?.pieces ?? []
        let history = request.shown.union(request.excludedOutfits)
        func valid(_ items: [FashionPiece]) -> Bool {
            let ids = Set(items.map(\.id))
            return request.requiredIDs.isSubset(of: ids) && ids != previous && !history.contains(ids) &&
                FashionTemplate.isComplete(items) && items.allSatisfy { byID[$0.id] != nil }
        }
        let limit = min(FashionRules.operationsLimit, request.operationLimit)
        // Reduced-budget callers keep their original bounded search contract.
        if request.intentionalLayering && arm != .recipes { return arrangedLayers(intent: intent) }
        if limit < 128 || request.intentionalLayering {
            return FashionSearch(pieces: inventory, wear: wear, taste: taste, request: request).run()
        }
        var recipeContext = ExpertContextFact.context(request.context)
        if let code = intent.dressCode { recipeContext["dressCode"] = code.rawValue }
        let seeds = PFIEExpertExperiment(pack: pack).recipeCandidates(available, context: recipeContext,
            request: request, taste: taste, verifiedOntology: true, intent: intent, validate: valid)
        if arm == .recipes && seeds.isEmpty {
            var unchanged = FashionSearch(pieces: inventory, wear: wear, taste: taste, request: request).run()
            unchanged.stylistTrace = StylistTrace()
            return unchanged
        }
        let editBudget = min(180, limit / 4)
        var search = request
        search.limit = max(search.limit, 8)
        search.operationLimit = limit - editBudget
        var result = FashionSearch(pieces: inventory, wear: wear, taste: taste, request: search).run()
        // Validation errors, cancellation and strict constraints are owned by PFIE.
        if result.candidates.isEmpty, result.issue != .exhausted && result.issue != .searchLimit { return result }
        let baseline = result.candidates
        let baselineScores = Dictionary(uniqueKeysWithValues: baseline.map { ($0.outfit.pieces, $0.score) })
        var trace = StylistTrace()
        let weight = taste.personalWeight(in: request.context)
        let rotation = FashionRotation(records: wear, context: request.context, avoiding: request.avoiding)
        let oldItems = inventory.filter { previous.contains($0.id) }
        let recipeKeys = Set(seeds.map { Set($0.ids) })
        var rows: [Set<UUID>: Row] = [:]
        var evaluated: [Set<UUID>: Row] = [:]
        let context = request.context
        func assess(_ items: [FashionPiece]) -> Row? {
            guard !Task.isCancelled, valid(items) else { return nil }
            let ids = Set(items.map(\.id))
            if let row = evaluated[ids] { return row }
            guard trace.evaluated < editBudget else { return nil }
            trace.evaluated += 1
            let ordered = FashionTemplate.sorted(items)
            let quality = FashionScoring.quality(ordered, context: context)
            let gain = request.refinement?.improvement(from: oldItems, to: ordered)
            guard request.refinement == nil || (gain != nil && quality.score >= request.minimumQuality) else { return nil }
            var outfit = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: ordered.map(\.id))
            if let previous = request.retainedWearStyleSource { outfit.retainWearStyles(from: previous) }
            let assessment = arm == .recipes ? nil : StylistAssessment(ordered, quality: quality, intent: intent,
                request: request, pack: pack, critique: arm == .full)
            let estimate = weight > 0 ? taste.estimate(TasteFeatures(pieces: ordered, wearStyles: outfit.activeWearStyles), in: context) : nil
            let aesthetic = assessment?.aesthetic ?? quality.score
            var score = (0.85 - weight) * aesthetic + weight * (estimate?.probability ?? 0.5)
            score += assessment?.practical ?? (-FashionScoring.seasonalPenalty(ordered, context: context))
            score += 0.10 * rotation.score(ids) - rotation.penalty(ids) - taste.repeatPenalty(for: outfit, in: context)
            score += (recipeKeys.contains(ids) ? 0.035 : 0) + 0.12 * min(gain ?? 0, 1)
            if arm == .recipes {
                let casualPenalty = context.occasion == .office ? 0.018 * Double(ordered.filter { $0.role.isCore && $0.garment.style == .casual }.count) : 0
                let base = (0.90 - weight) * quality.score + weight * (estimate?.probability ?? 0.5) + 0.10 * rotation.score(ids)
                    - rotation.penalty(ids) - 0.03 * (1 - quality.coverage) - casualPenalty
                    - FashionScoring.seasonalPenalty(ordered, context: context) - taste.repeatPenalty(for: outfit, in: context)
                score = (baselineScores[ids] ?? FashionRules.clamp(base)) + (recipeKeys.contains(ids) ? 0.035 : 0)
            }
            if let assessment { score -= 0.025 * (1 - assessment.confidence) }
            if arm == .full {
                // Optional pieces must earn their place, including in directly seeded recipes.
                score -= 0.018 * Double(ordered.filter { !$0.role.isCore && !request.requiredIDs.contains($0.id) }.count)
            }
            var reasons = assessment?.reasons ?? []
            if !request.requiredIDs.isEmpty { reasons.append(.retainedSelection) }
            if estimate?.previousChoices == true { reasons.append(.personalPreference) }
            if estimate?.conditionsFeedback == true { reasons.append(.personalConditions) }
            reasons += FashionScoring.reasons(ordered, quality: quality, context: context)
            if quality.score < request.minimumQuality || reasons.contains(where: {
                if case .stylingCompromise = $0 { return true }; return false
            }) { reasons.append(.limitedMatch) }
            let candidate = OutfitCandidate(outfit: outfit, coreIDs: Set(ordered.filter(\.role.isCore).map(\.id)),
                quality: quality, score: score, reasons: reasons)
            let row = Row(items: ordered, candidate: candidate, assessment: assessment,
                retained: request.preferredIDs.intersection(ids).count, qualityPass: quality.score >= request.minimumQuality,
                conflicts: arm == .full ? assessment?.findings.count ?? 0 : 0,
                changed: previous.subtracting(request.requiredIDs).subtracting(ids).count)
            evaluated[ids] = row
            return row
        }
        func admit(_ row: Row) { rows[row.candidate.outfit.pieces] = row }
        // Never allow recipe seeds to exhaust the evaluation budget before
        // the ordinary PFIE candidates have a chance to enter the comparison.
        for candidate in baseline {
            if let row = assess(candidate.outfit.garmentIDs.compactMap { byID[$0] }) { admit(row) }
        }
        for seed in seeds {
            if let row = assess(seed.ids.compactMap { byID[$0] }) { admit(row); trace.recipes += 1 }
        }
        func better(_ a: Row, _ b: Row) -> Bool {
            if a.retained != b.retained { return a.retained > b.retained }
            if a.qualityPass != b.qualityPass { return a.qualityPass }
            if a.conflicts != b.conflicts { return a.conflicts < b.conflicts }
            if a.candidate.score != b.candidate.score { return a.candidate.score > b.candidate.score }
            if a.changed != b.changed { return a.changed > b.changed }
            return a.candidate.outfit.garmentIDs.lexicographicallyPrecedes(b.candidate.outfit.garmentIDs) { $0.uuidString < $1.uuidString }
        }
        if arm == .full {
            let parents = rows.values.sorted(by: better)
            func consider(_ items: [FashionPiece], from parent: Row) {
                guard trace.evaluated < editBudget else { return }
                trace.editAttempts += 1
                guard let other = assess(items), other.retained >= parent.retained,
                      other.qualityPass || !parent.qualityPass,
                      let before = parent.assessment, let after = other.assessment,
                      after.findings.isSubset(of: before.findings),
                      after.practical >= before.practical - 0.02 else { return }
                let resolved = before.findings != after.findings
                let gain = other.candidate.score - parent.candidate.score
                if (resolved && gain >= -0.02) || gain >= 0.012 {
                    admit(other)
                    trace.improvedEdits += 1
                }
            }
            // One hop only. Test deletion on every seed before replacements use the budget.
            for parent in parents {
                for piece in parent.items where !piece.role.isCore && !request.requiredIDs.contains(piece.id) {
                    consider(parent.items.filter { $0.id != piece.id }, from: parent)
                }
            }
            for parent in parents.prefix(8) where !Task.isCancelled && trace.evaluated < editBudget {
                let unused = available.filter { !parent.candidate.outfit.pieces.contains($0.id) }
                for piece in parent.items where !request.requiredIDs.contains(piece.id) {
                    let remainder = parent.items.filter { $0.id != piece.id }
                    guard trace.evaluated < editBudget, !Task.isCancelled else { break }
                    let swaps = unused.filter { $0.role == piece.role }
                    trace.editPreselectionChecks += swaps.count
                    for swap in Self.rankedEditOptions(swaps, base: remainder, context: context, limit: 5) {
                        consider(remainder + [swap], from: parent)
                    }
                }
                if trace.evaluated < editBudget && !Task.isCancelled {
                    let layers = unused.filter { $0.role == .midLayer || $0.role == .outerwear }
                    trace.editPreselectionChecks += layers.count
                    for layer in Self.rankedEditOptions(layers, base: parent.items, context: context, limit: 6) {
                        consider(parent.items + [layer], from: parent)
                    }
                }
            }
        }
        if Task.isCancelled { return .init(issue: .cancelled) }
        result.neuralCandidates = [] // Never reuse a pool from a different scoring/constraint pass.
        var ordered = rows.values.sorted(by: better)
        if let first = ordered.first {
            ordered = ordered.filter { $0.retained == first.retained && $0.qualityPass == first.qualityPass &&
                $0.conflicts == first.conflicts }
            // Keep a useful alternative for each different base before showing layer variations.
            var represented = Set<Set<UUID>>()
            let distinct = ordered.filter { represented.insert($0.candidate.coreIDs).inserted }
            let firstIDs = Set(distinct.map { $0.candidate.outfit.pieces })
            ordered = distinct + ordered.filter { !firstIDs.contains($0.candidate.outfit.pieces) }
            result.candidates = ordered.prefix(max(1, min(50, request.limit))).map(\.candidate)
            result.neuralCandidates = NeuralCandidatePool.expanded(baseline: result.candidates,
                ranked: ordered.map(\.candidate), limit: request.neuralCandidateLimit,
                id: { $0.id }, core: { $0.coreIDs })
            result.issue = nil
            trace.topFindings = first.assessment?.findings.sorted() ?? []
            trace.topConfidence = first.assessment?.confidence
            trace.topAesthetic = first.assessment?.aesthetic
        }
        result.operations += trace.evaluated
        result.stylistTrace = trace
        return result
    }

    /// The layer planner owns placement. Preserve its base/mid/outer assignments,
    /// even when the same garment has a different default role in the wardrobe.
    private func arrangedLayers(intent: StylingIntent) -> RecommendationResult {
        var search = request
        search.limit = max(5, min(50, request.limit))
        var result = FashionSearch(pieces: inventory, wear: wear, taste: taste, request: search).run()
        let byID = Dictionary(uniqueKeysWithValues: inventory.map { ($0.id, $0) })
        let rows = result.candidates.compactMap { candidate -> (OutfitCandidate, StylistAssessment)? in
            guard let placements = candidate.outfit.layering,
                  let arranged = StyleLayering.arranged(candidate.outfit.garmentIDs.compactMap { byID[$0] },
                                                        placements: placements, context: request.context) else { return nil }
            let assessment = StylistAssessment(arranged, quality: candidate.quality, intent: intent, request: request,
                                               pack: pack, critique: arm == .full)
            let weight = taste.personalWeight(in: request.context)
            let personal = weight > 0 ? taste.preference(TasteFeatures(pieces: arranged, wearStyles: candidate.outfit.activeWearStyles), in: request.context) : 0.5
            let score = (1 - weight) * assessment.aesthetic + weight * personal + assessment.practical
            let row = OutfitCandidate(outfit: candidate.outfit, coreIDs: candidate.coreIDs, quality: candidate.quality,
                score: score, reasons: assessment.reasons + candidate.reasons)
            return (row, assessment)
        }.sorted { a, b in
            if a.1.findings.count != b.1.findings.count { return a.1.findings.count < b.1.findings.count }
            return a.0.score == b.0.score ? a.0.id < b.0.id : a.0.score > b.0.score
        }
        result.candidates = rows.prefix(max(1, request.limit)).map { $0.0 }
        result.stylistTrace = StylistTrace(evaluated: rows.count, topFindings: rows.first?.1.findings.sorted() ?? [],
            topConfidence: rows.first?.1.confidence, topAesthetic: rows.first?.1.aesthetic)
        return result
    }
}

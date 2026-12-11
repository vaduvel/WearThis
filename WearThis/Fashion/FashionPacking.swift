import Foundation

struct PackingRequest: Equatable, Sendable {
    let days: [RecommendationContext]
    var maxItems = 10
    var maxUses: [FashionRole: Int] = [:]
    var mustPack: Set<UUID> = []
    var lockedByDay: [CalendarDay: Set<UUID>] = [:]
    var destination: String?
    var laundryAfterDays: Int?

    func useLimit(_ role: FashionRole) -> Int {
        if let explicit = maxUses[role] { return max(1, explicit) }
        switch role {
        case .top, .onePiece: return 2
        case .bottom: return 3
        case .footwear, .midLayer, .outerwear, .accessory, .unknown: return days.count
        }
    }
}

struct PackingPlan: Sendable {
    enum Gap: Equatable, Sendable {
        case invalidLimits, unavailablePiece, noQualityMatch, recommendation(RecommendationIssue), limits, searchBudget

        var title: String {
            switch self {
            case .invalidLimits: "Verifică durata călătoriei și limita de piese alese."
            case .unavailablePiece: "O piesă obligatorie nu este disponibilă în dulap."
            case .noQualityMatch: "Nu am găsit o combinație suficient de potrivită pentru această zi."
            case .recommendation(let issue): issue.title
            case .limits: "Limita de piese sau de purtări nu permite încă o ținută."
            case .searchBudget: "Căutarea s-a oprit înainte să găsească o combinație pentru această zi."
            }
        }
    }

    let outfits: [CalendarDay: OutfitCandidate]
    let checklist: Set<UUID>
    let gaps: [CalendarDay: Gap]
    let transitions: Int
    let approximate: Bool
    var itemsSavedByRefinement = 0
    var statusByDay: [CalendarDay: UnifiedRunStatus] = [:]

    func plannedLooks(for request: PackingRequest) -> [PlannedLook] {
        let contexts = Dictionary(grouping: request.days, by: \.day)
        return outfits.keys.sorted().compactMap { day in
            outfits[day].map { candidate in
                PlannedLook(day: day, selection: .init(outfit: candidate.outfit, keptIDs: request.lockedByDay[day] ?? []),
                            conditions: contexts[day]?.first?.conditions)
            }
        }
    }
}

enum FashionPacking {
    static let transitionLimit = 5_000

    private struct Bag {
        struct Use: Hashable {
            let item: UUID
            let laundryPeriod: Int
        }

        var items: Set<UUID>
        var uses: [Use: Int] = [:]
        var assignments: [CalendarDay: OutfitCandidate] = [:]
        var sets: Set<Set<UUID>> = []
        var score = 0.0
        var dailyStyleRanks: [CalendarDay: Int] = [:]
        var key = ""
    }

    private static func recommendation(on context: RecommendationContext, for trip: PackingRequest) -> RecommendationRequest {
        .init(context: context, requiredIDs: trip.lockedByDay[context.day] ?? [], limit: 30, mode: .packing)
    }

    static func recommend(_ request: PackingRequest, with engine: OutfitRecommender) async -> PackingPlan {
        var choices: [CalendarDay: RecommendationResult] = [:]
        if engine.usesUnifiedStylist, (1...14).contains(request.days.count), (3...30).contains(request.maxItems),
           WearThisEnhancedSettings.hasStylingConsent {
            for context in request.days where !Task.isCancelled {
                choices[context.day] = await engine.recommend(recommendation(on: context, for: request))
            }
        }
        let prepared = choices
        let worker = Task.detached(priority: .userInitiated) { plan(request, with: engine, prepared: prepared) }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    static func plan(_ request: PackingRequest, with engine: OutfitRecommender, refine: Bool = true,
                     prepared: [CalendarDay: RecommendationResult] = [:]) -> PackingPlan {
        let days = Set(request.days.map(\.day))
        let pieces = Dictionary(uniqueKeysWithValues: engine.wardrobe.map { ($0.id, $0) })
        let available = Set(pieces.values.filter { $0.isAvailable && $0.fashionRole != .unknown }.map(\.id))
        func blocked(_ reason: PackingPlan.Gap) -> PackingPlan {
            PackingPlan(outfits: [:], checklist: [], gaps: Dictionary(uniqueKeysWithValues: days.map { ($0, reason) }),
                        transitions: 0, approximate: false)
        }
        guard days.count == request.days.count, (1...14).contains(days.count), (3...30).contains(request.maxItems),
              request.mustPack.count <= request.maxItems, request.laundryAfterDays.map({ (1...14).contains($0) }) ?? true
        else { return blocked(.invalidLimits) }
        guard request.mustPack.isSubset(of: available) else { return blocked(.unavailablePiece) }
        let limits = Dictionary(uniqueKeysWithValues: engine.wardrobe.map { ($0.id, request.useLimit($0.fashionRole)) })
        let periods = Dictionary(uniqueKeysWithValues: days.sorted().enumerated().map { index, day in
            (day, index / (request.laundryAfterDays ?? days.count))
        })
        let clothingRoles: Set<FashionRole> = [.top, .bottom, .onePiece, .midLayer]
        let washable = Set(pieces.values.filter { clothingRoles.contains($0.fashionRole) }.map(\.id))
        func useKey(_ id: UUID, _ day: CalendarDay) -> Bag.Use {
            Bag.Use(item: id, laundryPeriod: washable.contains(id) ? periods[day, default: 0] : 0)
        }
        var candidates: [CalendarDay: [OutfitCandidate]] = [:]
        var statusByDay: [CalendarDay: UnifiedRunStatus] = [:]
        var styleRanks: [CalendarDay: [String: Int]] = [:]
        var gaps: [CalendarDay: PackingPlan.Gap] = [:]
        for context in request.days {
            if Task.isCancelled { return blocked(.recommendation(.cancelled)) }
            let result = prepared[context.day] ?? engine.result(for: recommendation(on: context, for: request))
            statusByDay[context.day] = result.unifiedStatus
            let eligible = result.candidates.filter { $0.meetsQualityFloor(FashionRules.qualityFloor) }
            candidates[context.day] = eligible
            var previous: OutfitCandidate?
            var rank = 0
            for candidate in eligible where candidate.unifiedVerdict != nil {
                if let previous, candidate.compareStyle(to: previous) != .orderedSame ||
                    (previous.comparedByGemini && candidate.comparedByGemini) { rank += 1 }
                styleRanks[context.day, default: [:]][candidate.id] = rank
                previous = candidate
            }
            if eligible.isEmpty { gaps[context.day] = result.issue.map(PackingPlan.Gap.recommendation) ?? .noQualityMatch }
        }
        let ordering = days.sorted { a, b in
            let first = candidates[a, default: []].count
            let second = candidates[b, default: []].count
            return first == second ? a < b : first < second
        }
        func adding(_ candidate: OutfitCandidate, ids: Set<UUID>, key: String, on day: CalendarDay, to bag: Bag) -> Bag? {
            let merged = bag.items.union(ids)
            guard merged.count <= request.maxItems,
                  ids.allSatisfy({ bag.uses[useKey($0, day), default: 0] < limits[$0, default: 0] }) else { return nil }
            var edited = bag
            edited.items = merged
            edited.assignments[day] = candidate
            for id in ids { edited.uses[useKey(id, day), default: 0] += 1 }
            let isNew = edited.sets.insert(ids).inserted
            if let rank = styleRanks[day]?[candidate.id] {
                edited.dailyStyleRanks[day] = rank
            } else {
                edited.score += candidate.score
            }
            edited.score -= 0.12 * Double(merged.count - bag.items.count) + (isNew ? 0 : 0.08)
            edited.key += key + ";"
            return edited
        }
        var beam = [Bag(items: request.mustPack)]
        var transitions = 0
        for day in ordering {
            let options = candidates[day, default: []].map { (candidate: $0, ids: $0.outfit.pieces, key: $0.id) }
            if options.isEmpty { continue }
            var next: [Bag] = []
            for bag in beam {
                var skip = bag
                skip.key += "~;"
                next.append(skip)
                for outfit in options {
                    if transitions >= transitionLimit { break }
                    if transitions.isMultiple(of: 32), Task.isCancelled { return blocked(.recommendation(.cancelled)) }
                    transitions += 1
                    if let edited = adding(outfit.candidate, ids: outfit.ids, key: outfit.key, on: day, to: bag) {
                        next.append(edited)
                    }
                }
            }
            beam = Array(next.sorted(by: better).prefix(12))
        }
        var best = beam.first ?? Bag(items: request.mustPack)
        let initialCount = best.items.count
        if refine && !best.assignments.isEmpty {
            let protected = request.lockedByDay.values.reduce(request.mustPack) { $0.union($1) }
            func meanQuality(_ bag: Bag) -> Double {
                let values = bag.assignments.keys.sorted().compactMap { bag.assignments[$0]?.quality.score }
                return values.reduce(0, +) / Double(max(1, values.count))
            }
            let minimum = best.dailyStyleRanks.isEmpty ? meanQuality(best) - 0.05 : nil
            let refinedUntil = min(transitionLimit, transitions + 420)
            for _ in 0..<2 {
                let removable = best.items.subtracting(protected).sorted { $0.uuidString < $1.uuidString }
                var improvement: Bag?
                for item in removable {
                    if transitions >= refinedUntil || Task.isCancelled { break }
                    let reduced = best.items.subtracting([item])
                    var trial: Bag? = Bag(items: request.mustPack)
                    for day in ordering {
                        guard let original = best.assignments[day], let previous = trial else { continue }
                        if !original.outfit.pieces.contains(item) {
                            trial = adding(original, ids: original.outfit.pieces, key: original.id, on: day, to: previous)
                        }
                    }
                    for day in ordering {
                        guard let original = best.assignments[day], original.outfit.pieces.contains(item),
                              let previous = trial else { continue }
                        var substitutions: [Bag] = []
                        for option in candidates[day, default: []] {
                            if transitions >= refinedUntil { break }
                            transitions += 1
                            let ids = option.outfit.pieces
                            guard ids.isSubset(of: reduced) else { continue }
                            if let edited = adding(option, ids: ids, key: option.id, on: day, to: previous) {
                                substitutions.append(edited)
                            }
                        }
                        trial = substitutions.min(by: better)
                    }
                    guard let trial, trial.assignments.count == best.assignments.count, trial.items.count < best.items.count else { continue }
                    if let minimum {
                        guard meanQuality(trial) >= minimum else { continue }
                    }
                    if let current = improvement, !better(trial, current) { continue }
                    improvement = trial
                }
                guard let improvement else { break }
                best = improvement
            }
        }
        if Task.isCancelled { return blocked(.recommendation(.cancelled)) }
        for day in days where best.assignments[day] == nil && gaps[day] == nil {
            gaps[day] = transitions >= transitionLimit ? .searchBudget : .limits
        }
        for (day, status) in statusByDay where status.advice == .gemini {
            let selection = best.assignments[day]
            statusByDay[day]?.comparedFinalists = selection?.comparedByGemini == true
            if selection?.isGeminiAssisted != true { statusByDay[day]?.advice = .local }
        }
        return PackingPlan(outfits: best.assignments, checklist: best.items, gaps: gaps, transitions: transitions,
                           approximate: true, itemsSavedByRefinement: initialCount - best.items.count, statusByDay: statusByDay)
    }

    private static func better(_ first: Bag, _ second: Bag) -> Bool {
        if first.assignments.count != second.assignments.count { return first.assignments.count > second.assignments.count }
        let a = first.dailyStyleRanks.values.sorted(by: >)
        let b = second.dailyStyleRanks.values.sorted(by: >)
        // The Unified suitability gate runs before packing. Within the feasible
        // choices, fit the trip into a smaller bag before breaking ties by style.
        if !a.isEmpty || !b.isEmpty {
            if first.items.count != second.items.count { return first.items.count < second.items.count }
        }
        if a != b { return a.lexicographicallyPrecedes(b) }
        if first.score != second.score { return first.score > second.score }
        if first.items.count != second.items.count { return first.items.count < second.items.count }
        return first.key < second.key
    }
}

struct PackingCalendarOutcome: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case ready, added, alreadyPresent, conflict, unavailable, failed

        var title: String {
            switch self {
            case .ready: "Poate fi adăugată"
            case .added: "Adăugată în calendar"
            case .alreadyPresent: "Ținuta este deja în calendar"
            case .conflict: "Ziua are deja altă ținută sau o propunere"
            case .unavailable: "Data a trecut sau o piesă a devenit indisponibilă"
            case .failed: "Salvarea a eșuat. Poți reîncerca."
            }
        }
    }

    let day: CalendarDay
    let state: State
    var id: CalendarDay { day }
}

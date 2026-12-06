import Foundation

struct RecommendationRequest: Sendable {
    enum Mode: String, Sendable { case daily, styleItem, calendar, regenerate, optimizer, purchase, packing }

    let context: RecommendationContext
    var requiredIDs: Set<UUID> = []
    var excludedIDs: Set<UUID> = []
    var poolIDs: Set<UUID>?
    var previous: Outfit?
    var avoiding: [Outfit] = []
    var shown: Set<Set<UUID>> = []
    var preferredIDs: Set<UUID> = []
    var limit = 5
    var minimumQuality = FashionRules.qualityFloor
    var mode: Mode = .daily
}

enum RecommendationIssue: Equatable, Sendable {
    case insufficientWardrobe([FashionRole], season: WearSeason?)
    case lockedItemUnavailable
    case invalidLockCombination
    case needsCategory
    case strictConstraintConflict
    case storageUnavailable
    case exhausted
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
        case .storageUnavailable: return "Dulapul salvat nu a putut fi deschis."
        case .exhausted: return "Ai parcurs combinațiile disponibile pentru această selecție."
        case .cancelled: return "Căutarea a fost oprită."
        }
    }
}

struct OutfitCandidate: Identifiable, Equatable, Sendable {
    let outfit: Outfit
    let coreIDs: Set<UUID>
    let quality: FashionQuality
    let score: Double
    let reasons: [FashionReason]

    var id: String { outfit.fashionSignature }
    var limited: Bool { reasons.contains(.limitedMatch) }
}

struct RecommendationResult: Equatable, Sendable {
    var candidates: [OutfitCandidate] = []
    var issue: RecommendationIssue?
    var approximate = false
    var operations = 0
    var configVersion = FashionRules.version
    var inputFingerprint: String?
}

protocol OutfitRecommending: Sendable {
    func recommend(_ request: RecommendationRequest) async -> RecommendationResult
}

enum FashionTemplate {
    static let bases: [[FashionRole]] = [[.top, .bottom, .footwear], [.onePiece, .footwear]]

    static func canKeep(_ pieces: [FashionPiece]) -> Bool {
        guard pieces.allSatisfy({ $0.role != .unknown }) else { return false }
        let grouped = Dictionary(grouping: pieces, by: \.role)
        let accessories = grouped[.accessory] ?? []
        if accessories.count == 2 && accessories.contains(where: { $0.subtype == nil }) { return false }
        return grouped.allSatisfy { role, items in
            role == .accessory ? items.count <= 2 && Set(items.map(\.subtype)).count == items.count : items.count == 1
        } && !(grouped[.onePiece] != nil && (grouped[.top] != nil || grouped[.bottom] != nil))
    }

    static func isComplete(_ pieces: [FashionPiece]) -> Bool {
        guard Set(pieces.map(\.id)).count == pieces.count, canKeep(pieces) else { return false }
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
    let personal: Double
    let retained: Int
    let changed: Int
    let casualCount: Int
    let order: String
}

struct FashionSearch {
    let pieces: [FashionPiece]
    let wear: [WearRecord]
    let taste: TasteSnapshot
    let request: RecommendationRequest

    private var context: RecommendationContext {
        if FashionFeatures.pfieEnabled { return request.context }
        return .init(day: request.context.day, timeZoneID: request.context.timeZoneID, occasion: request.context.occasion,
                     conditions: .init(allSeasons: true))
    }

    func run() -> RecommendationResult {
        if Task.isCancelled { return RecommendationResult(issue: .cancelled) }
        let palette = pieces.filter { piece in
            piece.garment.isAvailable && !request.excludedIDs.contains(piece.id)
                && (request.poolIDs?.contains(piece.id) ?? true)
        }
        let locked = palette.filter { request.requiredIDs.contains($0.id) }
        guard locked.count == request.requiredIDs.count else { return RecommendationResult(issue: .lockedItemUnavailable) }
        guard locked.allSatisfy({ $0.role != .unknown }) else { return RecommendationResult(issue: .needsCategory) }
        guard FashionTemplate.canKeep(locked) else { return RecommendationResult(issue: .invalidLockCombination) }
        let eligible = palette.filter { $0.role != .unknown && strictEligible($0) }
        guard locked.allSatisfy(strictEligible) else { return RecommendationResult(issue: .strictConstraintConflict) }
        let seasonal = eligible.filter { $0.isSeasonal(context.season) || request.requiredIDs.contains($0.id) }
        let rotation = FashionRotation(records: wear, context: context, avoiding: request.avoiding)
        let itemScores = Dictionary(uniqueKeysWithValues: seasonal.map { piece in
            (piece.id, preliminary(piece, rotation: rotation))
        })
        let lockedRoles = Set(locked.filter(\.role.isCore).map(\.role))
        let templates = FashionTemplate.bases.filter { lockedRoles.isSubset(of: Set($0)) }
        let pools = Dictionary(grouping: seasonal, by: \.role).mapValues { options in
            options.sorted { first, second in
                let firstLocked = request.requiredIDs.contains(first.id)
                let secondLocked = request.requiredIDs.contains(second.id)
                if firstLocked != secondLocked { return firstLocked }
                if officeCasual(first) != officeCasual(second) { return !officeCasual(first) }
                let firstScore = itemScores[first.id, default: 0]
                let secondScore = itemScores[second.id, default: 0]
                return firstScore == secondScore ? first.id.uuidString < second.id.uuidString : firstScore > secondScore
            }
        }
        let present = Set(pools.keys)
        let complete = templates.filter { Set($0).isSubset(of: present) }
        guard !complete.isEmpty else {
            let missing = templates.map { $0.filter { !present.contains($0) } }.min { $0.count < $1.count } ?? []
            let beforeStrict = Set(palette.map(\.role))
            let afterStrict = Set(eligible.map(\.role))
            let eliminatedByStrict = templates.contains { Set($0).isSubset(of: beforeStrict) }
                && !templates.contains { Set($0).isSubset(of: afterStrict) }
            return RecommendationResult(issue: eliminatedByStrict ? .strictConstraintConflict
                : .insufficientWardrobe(missing, season: context.season))
        }

        var operations = 0
        var approximate = false
        func spend() -> Bool {
            guard operations < FashionRules.operationsLimit else { approximate = true; return false }
            if operations.isMultiple(of: 32) && Task.isCancelled { return false }
            operations += 1
            return true
        }
        func options(for role: FashionRole) -> [FashionPiece] {
            let locks = locked.filter { $0.role == role }
            if !locks.isEmpty { return locks }
            let all = pools[role] ?? []
            if all.count <= FashionRules.poolLimit { return all }
            approximate = true
            let best = Array(all.prefix(14))
            var represented = Set(best.map { "\($0.garment.color.rawValue):\($0.subtype?.rawValue ?? "")" })
            let diverse = all.dropFirst(14).filter {
                represented.insert("\($0.garment.color.rawValue):\($0.subtype?.rawValue ?? "")").inserted
            }
            let diverseIDs = Set(diverse.map(\.id))
            let remainder = all.dropFirst(14).filter { !diverseIDs.contains($0.id) }
            return best + (diverse + remainder).prefix(6)
        }

        var bases: [[FashionPiece]] = []
        for template in complete {
            let groups = template.map(options(for:))
            let combinations = groups.reduce(1) { $0 * $1.count }
            if combinations <= 500 {
                bases += groups.reduce([[]]) { partial, group in
                    partial.flatMap { base in group.map { base + [$0] } }
                }
            } else {
                approximate = true
                var beam: [([FashionPiece], Double)] = [([], 0)]
                for group in groups {
                    var next: [([FashionPiece], Double)] = []
                    for (base, score) in beam {
                        for item in group {
                            guard spend() else { break }
                            let harmony = base.compactMap { FashionColor.harmony($0.palette, item.palette) }
                            let color = harmony.isEmpty ? 0.60 : harmony.reduce(0, +) / Double(harmony.count)
                            next.append((base + [item], score + itemScores[item.id, default: 0] + 0.25 * color))
                        }
                    }
                    beam = Array(next.sorted { $0.1 > $1.1 }.prefix(FashionRules.beamWidth))
                }
                bases += beam.map(\.0)
            }
        }

        let lockedOptions = locked.filter { !$0.role.isCore }
        let old = request.previous?.pieces ?? []
        let changing = old.subtracting(request.requiredIDs)
        var fewestCasual = Int.max
        var rows: [RankedFashionOutfit] = []

        func rate(_ garments: [FashionPiece]) -> RankedFashionOutfit? {
            guard spend() else { return nil }
            let ordered = FashionTemplate.sorted(garments)
            let ids = Set(ordered.map(\.id))
            let casual = ordered.filter(officeCasual).count
            fewestCasual = min(fewestCasual, casual)
            let quality = FashionScoring.quality(ordered, context: context)
            let weight = FashionFeatures.pfieEnabled ? taste.personalWeight : 0
            let personal = weight > 0 ? taste.preference(TasteFeatures(pieces: ordered), for: context.occasion) : 0.5
            let score = FashionRules.clamp((0.90 - weight) * quality.score + weight * personal + 0.10 * rotation.score(ids)
                - rotation.penalty(ids) - 0.03 * (1 - quality.coverage))
            return RankedFashionOutfit(
                pieces: ordered,
                outfit: Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: ordered.map(\.id)),
                coreIDs: Set(ordered.filter(\.role.isCore).map(\.id)),
                quality: quality, score: score, personal: personal, retained: request.preferredIDs.intersection(ids).count,
                changed: changing.subtracting(ids).count, casualCount: casual,
                order: ordered.map { $0.id.uuidString }.joined(separator: "|")
            )
        }

        for base in bases {
            if let row = rate(base + lockedOptions) { rows.append(row) }
        }
        let optionalRoles: [FashionRole] = [.midLayer, .outerwear, .accessory, .accessory]
        var parents = Array(rows.sorted(by: ranksBefore).prefix(FashionRules.completeLimit))
        if parents.count < rows.count { approximate = true }
        for role in optionalRoles {
            let options = pools[role, default: []].filter { !request.requiredIDs.contains($0.id) }.prefix(3)
            var next: [RankedFashionOutfit] = []
            for base in parents {
                for piece in options where !base.outfit.pieces.contains(piece.id) {
                    let expanded = base.pieces + [piece]
                    guard FashionTemplate.canKeep(expanded), let other = rate(expanded) else { continue }
                    let improves = other.score >= base.score + (role == .accessory ? 0.02 : 0.004)
                    if improves || request.preferredIDs.contains(piece.id) || !request.shown.isEmpty {
                        next.append(other)
                    }
                }
            }
            rows += next
            parents = Array((parents + next).sorted(by: ranksBefore).prefix(FashionRules.completeLimit))
        }
        if Task.isCancelled { return RecommendationResult(issue: .cancelled, approximate: approximate, operations: operations) }

        rows = rows.filter {
            $0.casualCount == fewestCasual && $0.outfit.pieces != old && !request.shown.contains($0.outfit.pieces)
        }.sorted(by: ranksBefore)
        guard !rows.isEmpty else {
            return RecommendationResult(issue: .exhausted, approximate: approximate, operations: operations)
        }
        if let best = rows.first {
            rows = rows.filter { $0.retained == best.retained && $0.changed == best.changed }
        }
        let qualifying = rows.filter { $0.quality.score >= request.minimumQuality }
        let selected = diverse(qualifying.isEmpty ? rows : qualifying, limit: max(1, min(50, request.limit)))
        return RecommendationResult(candidates: selected.map { row in
            var reasons = FashionScoring.reasons(row.pieces, quality: row.quality, context: context)
            if row.personal > 0.5005 { reasons.insert(.personalPreference, at: 0) }
            if qualifying.isEmpty { reasons.append(.limitedMatch) }
            return OutfitCandidate(outfit: row.outfit, coreIDs: row.coreIDs, quality: row.quality, score: row.score, reasons: reasons)
        }, approximate: approximate, operations: operations)
    }

    private func strictEligible(_ piece: FashionPiece) -> Bool {
        guard context.conditions.strictDressCode, let target = context.targetFormality,
              let formality = piece.formality, piece.role != .accessory else { return true }
        return abs(target - formality) <= 0.30
    }

    private func preliminary(_ piece: FashionPiece, rotation: FashionRotation) -> Double {
        let fit: Double
        if let target = context.targetFormality, let formality = piece.formality {
            fit = FashionRules.clamp(1 - abs(target - formality) / 0.75)
        } else {
            fit = 0.60
        }
        let prior = FashionFeatures.pfieEnabled && taste.eventCount > 0
            ? taste.preference(TasteFeatures(pieces: [piece]), for: context.occasion) : 0.5
        return 0.4 * fit + 0.4 * prior + 0.2 * rotation.itemRecency(piece.id)
            + (request.preferredIDs.contains(piece.id) ? 1 : 0)
    }

    private func officeCasual(_ piece: FashionPiece) -> Bool {
        context.occasion == .office && piece.garment.style == .casual
            && !request.requiredIDs.contains(piece.id) && !request.preferredIDs.contains(piece.id)
    }

    private func ranksBefore(_ first: RankedFashionOutfit, _ second: RankedFashionOutfit) -> Bool {
        if first.casualCount != second.casualCount { return first.casualCount < second.casualCount }
        if first.retained != second.retained { return first.retained > second.retained }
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

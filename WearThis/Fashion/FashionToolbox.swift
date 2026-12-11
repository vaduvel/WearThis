import Foundation

struct ContextualWardrobeGap: Equatable, Sendable {
    let issue: RecommendationIssue
    let context: RecommendationContext
    let requiredIDs: Set<UUID>
}

enum FashionToolbox {
    static let strongMatch = 0.65

    struct WardrobeOpportunity: Identifiable, Sendable {
        enum Signal: Sendable {
            case limitedHistory, noRecordedWear, rarelyRecorded

            var title: String {
                switch self {
                case .limitedHistory: "Istoric de purtare insuficient"
                case .noRecordedWear: "Fără purtări înregistrate în 30 de zile"
                case .rarelyRecorded: "O purtare înregistrată în 30 de zile"
                }
            }
        }

        let garment: Garment
        let signal: Signal
        let recordedDays: Int
        var id: UUID { garment.id }
    }

    struct WardrobeOpportunities: Sendable {
        let items: [WardrobeOpportunity]
        let recordedDays: Int
        let activeCount: Int
        let wornActiveCount: Int
        let sufficientHistory: Bool
    }

    static func opportunities(in wardrobe: [Garment], wear: [WearRecord], on day: CalendarDay, season: WearSeason?) -> WardrobeOpportunities {
        let active = wardrobe.filter { $0.isAvailable && $0.category != .unknown }
        let activeIDs = Set(active.map(\.id))
        let first = day.adding(-29)
        var daysByItem: [UUID: Set<CalendarDay>] = [:]
        var loggedDays: Set<CalendarDay> = []
        for record in wear where record.day >= first && record.day <= day {
            let current = record.outfit.pieces.intersection(activeIDs)
            if !current.isEmpty { loggedDays.insert(record.day) }
            for id in current { daysByItem[id, default: []].insert(record.day) }
        }
        let allDays = Set(wear.lazy.filter { $0.day <= day && !$0.outfit.pieces.isDisjoint(with: activeIDs) }.map(\.day))
        let limited = allDays.count < 5
        let rows = active.compactMap { garment -> WardrobeOpportunity? in
            guard season.map(garment.wearableSeasons.contains) ?? true else { return nil }
            let count = daysByItem[garment.id, default: []].count
            if limited { return WardrobeOpportunity(garment: garment, signal: .limitedHistory, recordedDays: count) }
            guard let added = garment.addedOn, added <= day.adding(-30), count <= 1 else { return nil }
            return WardrobeOpportunity(garment: garment, signal: count == 0 ? .noRecordedWear : .rarelyRecorded, recordedDays: count)
        }.sorted {
            if $0.recordedDays != $1.recordedDays { return $0.recordedDays < $1.recordedDays }
            if $0.garment.wearableSeasons.count != $1.garment.wearableSeasons.count, season != nil {
                return $0.garment.wearableSeasons.count < $1.garment.wearableSeasons.count
            }
            let order = $0.garment.title.localizedCompare($1.garment.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
        return WardrobeOpportunities(items: Array(rows.prefix(20)), recordedDays: loggedDays.count,
                                    activeCount: active.count, wornActiveCount: daysByItem.count, sufficientHistory: !limited)
    }

    struct Versatility: Sendable {
        let count: Int
        let examples: [OutfitCandidate]
        let issue: RecommendationIssue?
        let approximate: Bool
    }

    static func versatility(of id: UUID, in recommender: OutfitRecommender, on day: CalendarDay,
                            conditions: FashionConditions = .init(allSeasons: true)) -> Versatility {
        let context = RecommendationContext(day: day, conditions: conditions)
        let neutral = recommender.neutralSearch(wardrobe: recommender.wardrobe, profiles: recommender.profiles)
        let found = neutral.result(for: .init(context: context, requiredIDs: [id], limit: 30, minimumQuality: strongMatch, mode: .optimizer))
        let qualified = found.candidates.filter { $0.isStrongMatch(strongMatch) }
        return Versatility(count: qualified.count, examples: Array(qualified.prefix(3)), issue: found.issue,
                           approximate: found.approximate || qualified.count == 30)
    }

    struct SimilarPiece: Identifiable, Sendable {
        let garment: Garment
        let similarity: Double
        var id: UUID { garment.id }
    }

    struct PurchaseAssessment: Sendable {
        enum Redundancy: Equatable, Sendable {
            case unknown, noCloseMatch, similar, closelyMatched

            var title: String {
                switch self {
                case .unknown: "Dulapul are prea puține detalii pentru a compara piese similare."
                case .noCloseMatch: "Piesele comparabile din dulap arată diferit."
                case .similar: "Ai deja o piesă asemănătoare."
                case .closelyMatched: "Una dintre piesele tale oferă deja o combinație apropiată de culoare și stil."
                }
            }
        }

        let examples: [OutfitCandidate]
        let combinationCount: Int
        let matchingOwnedIDs: Set<UUID>
        let baselineCount: Int
        let similar: [SimilarPiece]
        let redundancy: Redundancy
        let lowerBound: Bool
        let issue: RecommendationIssue?
        let resolvesGap: Bool?
    }

    static func assess(_ hypothetical: Garment, palette: [FashionSwatch], paletteEstimated: Bool = false, in owner: OutfitRecommender,
                       on day: CalendarDay, visualVectors: [UUID: [Float]] = [:],
                       gap: ContextualWardrobeGap? = nil) -> PurchaseAssessment {
        let context = gap?.context ?? RecommendationContext(day: day, conditions: .init(allSeasons: true))
        let required = gap?.requiredIDs ?? []
        let active = owner.wardrobe.filter(\.isAvailable)
        let baseline = owner.neutralSearch(wardrobe: active, profiles: owner.profiles, visualVectors: visualVectors).result(
            for: .init(context: context, requiredIDs: required, limit: 50, minimumQuality: strongMatch, mode: .purchase)
        )
        var profiles = owner.profiles
        if let photoID = hypothetical.photoID {
            profiles[hypothetical.id] = FashionImageProfile(photoID: photoID, fingerprint: "", palette: palette,
                                                          status: paletteEstimated ? .partial : .ready)
        }
        let search = owner.neutralSearch(wardrobe: active + [hypothetical], profiles: profiles, visualVectors: visualVectors)
        let found = search.result(for: .init(context: context, requiredIDs: required.union([hypothetical.id]),
                                             limit: 50, minimumQuality: strongMatch, mode: .purchase))
        let prospective = FashionPiece(hypothetical, profile: profiles[hypothetical.id])
        let current = active.map { FashionPiece($0, profile: profiles[$0.id]) }
        let pieces = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let matchingCandidates = found.candidates.filter { candidate in
            guard candidate.isStrongMatch(strongMatch) else { return false }
            if prospective.role.isCore { return true }
            if candidate.unifiedVerdict != nil {
                var base = candidate.outfit
                base.garmentIDs.removeAll { $0 == hypothetical.id }
                base.layering?.removeAll { $0.garmentID == hypothetical.id }
                if base.layering?.contains(where: { $0.role == .midLayer || $0.role == .outerwear }) != true {
                    base.layering = nil
                }
                guard let without = search.unifiedAssessment(of: base, context: context) else { return false }
                return candidate.compareStyle(to: without) == .orderedAscending
            }
            let sameBase = candidate.outfit.garmentIDs.compactMap { pieces[$0] }
            let without = FashionScoring.quality(sameBase, context: context)
            return candidate.quality.score - without.score >= 0.02
        }
        let comparable = current.compactMap { item -> SimilarPiece? in
            guard let affinity = similarity(prospective, item, visualVectors: visualVectors) else { return nil }
            return SimilarPiece(garment: item.garment, similarity: affinity)
        }.sorted { a, b in a.similarity == b.similarity ? a.id.uuidString < b.id.uuidString : a.similarity > b.similarity }
        let redundancy: PurchaseAssessment.Redundancy
        switch comparable.first?.similarity {
        case .some(0.86...): redundancy = .closelyMatched
        case .some(0.68...): redundancy = .similar
        case .some: redundancy = .noCloseMatch
        case nil: redundancy = .unknown
        }
        let similar = comparable.filter { $0.similarity >= 0.68 }
        var cores = Set<Set<UUID>>()
        let examples = matchingCandidates.filter { cores.insert($0.coreIDs).inserted }
        let baselineCores = Set(baseline.candidates.filter { $0.isStrongMatch(strongMatch) }.map(\.coreIDs))
        let matching = Set(matchingCandidates.flatMap { $0.outfit.garmentIDs }).subtracting([hypothetical.id])
        let resolvesGap = gap.map { gap in
            !baseline.candidates.contains { $0.isStrongMatch(strongMatch) }
                && !matchingCandidates.isEmpty && gap.issue.gapRoles.contains(prospective.role)
        }
        return PurchaseAssessment(examples: Array(examples.prefix(5)), combinationCount: cores.count,
                                  matchingOwnedIDs: matching, baselineCount: baselineCores.count,
                                  similar: Array(similar.prefix(5)), redundancy: redundancy,
                                  lowerBound: found.approximate || found.candidates.count == 50, issue: found.issue,
                                  resolvesGap: resolvesGap)
    }

    static func similarity(_ first: FashionPiece, _ second: FashionPiece, visualVectors: [UUID: [Float]] = [:]) -> Double? {
        guard first.role == second.role, first.role != .unknown,
              first.garment.category.outfitCategory == second.garment.category.outfitCategory else { return nil }
        var values: [(Double, Double)] = []
        if let a = first.intelligence.canonicalType, let b = second.intelligence.canonicalType {
            values.append((0.45, a == b ? 1 : 0))
        } else if let a = first.subtype, let b = second.subtype { values.append((0.45, a == b ? 1 : 0)) }
        let keys = ["fit", "silhouette", "length", "neckline", "leg_cut", "waist_rise",
                    "fabric", "surface_texture", "heel_shape", "toe_shape", "shaft_height"]
        let comparableFacts = keys.compactMap { key -> Double? in
            let a = first.intelligence.choice(key) ?? first.intelligence.visualChoice(key)
            let b = second.intelligence.choice(key) ?? second.intelligence.visualChoice(key)
            guard let a, let b else { return nil }
            return a == b ? 1 : 0
        }
        if !comparableFacts.isEmpty {
            values.append((0.20, comparableFacts.reduce(0, +) / Double(comparableFacts.count)))
        }
        // Visual similarity is supplemental; never infer identity or fit from cosine alone.
        if let a = visualVectors[first.id], let b = visualVectors[second.id],
           MarqoLocalEmbeddingCache.isValid(a), MarqoLocalEmbeddingCache.isValid(b) {
            let cosine = zip(a, b).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
            values.append((0.20, FashionRules.clamp(cosine)))
        }
        if !first.palette.isEmpty, !second.palette.isEmpty {
            func distance(_ source: [FashionSwatch], _ target: [FashionSwatch]) -> Double {
                source.reduce(0) { result, swatch in
                    let nearest = target.map { sqrt(swatch.lab.squaredDistance(to: $0.lab)) }.min() ?? 0.25
                    return result + swatch.fraction * nearest
                }
            }
            let difference = (distance(first.palette, second.palette) + distance(second.palette, first.palette)) / 2
            values.append((first.paletteVerified && second.paletteVerified ? 0.35 : 0.18,
                           FashionRules.clamp(1 - difference / 0.25)))
        }
        if let style = FashionScoring.similarity(first.styles, second.styles) { values.append((0.20, style)) }
        guard values.count >= 2 else { return nil }
        return values.reduce(0) { $0 + $1.0 * $1.1 } / values.reduce(0) { $0 + $1.0 }
    }
}

struct PurchasePreview: Sendable {
    let saveID = UUID()
    var garment = Garment(category: .shirts, photoID: UUID())
    let photo: PreparedGarmentPhoto

    var imageData: Data { photo.cutout ?? photo.original }

    @MainActor func add(to store: WardrobeStore, evidence: GarmentVisualEvidence? = nil) throws -> Garment? {
        if let saved = store.garments.first(where: { $0.id == saveID }) { return saved }
        var owned = garment
        owned.id = saveID
        owned.photoID = nil
        try store.save(owned, photo: photo.original, palette: photo.palette, paletteEstimated: photo.paletteEstimated,
                       evidence: evidence, cutout: photo.cutout, originalSource: photo.sourceBytes)
        return store.garments.first { $0.id == owned.id }
    }
}

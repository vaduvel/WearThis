#if PFIE_EVALUATION
import Foundation

/// Host-only, typed adapter for real OutfitRecommender output. Never selected by the iOS app.
enum PFIEBridge {
    static func rank(
        _ baseline: RecommendationResult, request: RecommendationRequest, wardrobe: [Garment],
        profiles: [UUID: FashionImageProfile] = [:], experimentalOptIn: Bool = false,
        priorityBand: (OutfitCandidate) -> Int?,
        score: (OutfitCandidate) throws -> Double?
    ) -> PFIENeuralDecision<OutfitCandidate> {
        let items = Dictionary(grouping: wardrobe, by: \.id)
        let unique = items.compactMapValues { $0.count == 1 ? $0[0] : nil }
        let usable = unique.values.filter { $0.isAvailable && (request.poolIDs?.contains($0.id) ?? true) }
        let pieces = Dictionary(uniqueKeysWithValues: usable.map { ($0.id, FashionPiece($0, profile: profiles[$0.id])) })
        let banned = request.excludedOutfits.union(request.shown)
        let available = Set(pieces.keys.map(\.uuidString))
        let requestIDs = PFIENeuralRequest(available: available,
                                           locked: Set(request.requiredIDs.map(\.uuidString)),
                                           excluded: Set(request.excludedIDs.map(\.uuidString)))
        var allBandsKnown = true
        let proposed = baseline.candidates.map { candidate -> NeuralCandidate<OutfitCandidate> in
            let ids = candidate.outfit.garmentIDs
            let picked = ids.compactMap { pieces[$0] }
            let resolved: [FashionPiece]?
            if let placements = candidate.outfit.layering {
                resolved = StyleLayering.arranged(picked, placements: placements, context: request.context)
            } else {
                resolved = !request.intentionalLayering && FashionTemplate.isComplete(picked) ? picked : nil
            }
            let valid = picked.count == ids.count && !banned.contains(Set(ids)) &&
                (resolved?.allSatisfy { FashionEligibility.allows($0, in: request.context) } == true)
            let band = valid ? priorityBand(candidate) : nil
            if valid && band == nil { allBandsKnown = false }
            return .init(id: candidate.id, garmentIDs: ids.map(\.uuidString), verifiedByPFIE: valid,
                         priorityBand: band ?? 0, payload: candidate)
        }
        // No real protection bands means no candidate can move in the experimental route.
        return PFIENeuralReranker.rank(proposed, for: requestIDs,
                                      experimentalOptIn: experimentalOptIn && baseline.issue == nil) { candidate in
            guard allBandsKnown else { return nil }
            return try score(candidate.payload)
        }
    }
}
#endif

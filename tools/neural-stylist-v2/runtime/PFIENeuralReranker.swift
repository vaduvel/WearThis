import Foundation

/// Deliberately standalone; not included in any app target.
struct NeuralCandidate<Payload> {
    let id: String
    let garmentIDs: [String]
    /// Strict constraints must be positively verified by upstream PFIE, including complete roles.
    let verifiedByPFIE: Bool
    /// Optional upstream protection band, e.g. distinct practicality/taste/rotation bands.
    /// Neural ranking only reorders inside a band; it never reweights a PFIE score.
    let priorityBand: Int
    let payload: Payload
}

struct PFIENeuralRequest {
    let available: Set<String>
    let locked: Set<String>
    let excluded: Set<String>
}

enum PFIENeuralRoute: String {
    case fixedPoolReranked, featureOff, missingEvidence, insufficientPool, infeasibleLocks, invalidCandidateIdentity
}

struct PFIENeuralDecision<Payload> {
    let route: PFIENeuralRoute
    let ordered: [NeuralCandidate<Payload>]
    let scores: [String: Double]
    /// Explicitly distinguish upstream candidate recall from reranking; never invent omitted outfits.
    let suppliedCount: Int
    let feasibleCount: Int
}

enum PFIENeuralReranker {
    /// Candidates are in baseline PFIE order. This API has no access to networking, images, or extraction:
    /// pass cached embeddings/verified state in the scorer, or return nil. Entire pool falls back.
    static func rank<Payload>(_ proposed: [NeuralCandidate<Payload>], for req: PFIENeuralRequest,
                              experimentalOptIn: Bool = false,
                              score: (NeuralCandidate<Payload>) throws -> Double?) -> PFIENeuralDecision<Payload> {
        func response(_ route: PFIENeuralRoute, _ list: [NeuralCandidate<Payload>], _ scores: [String: Double] = [:]) -> PFIENeuralDecision<Payload> {
            .init(route: route, ordered: list, scores: scores, suppliedCount: proposed.count, feasibleCount: list.count)
        }
        guard req.locked.isSubset(of: req.available), req.locked.isDisjoint(with: req.excluded) else {
            return response(.infeasibleLocks, [])
        }
        let feasible = proposed.filter {
            let ids = Set($0.garmentIDs)
            return $0.verifiedByPFIE && !ids.isEmpty && ids.count == $0.garmentIDs.count
                && ids.isSubset(of: req.available) && ids.isDisjoint(with: req.excluded) && req.locked.isSubset(of: ids)
        }
        guard Set(feasible.map(\.id)).count == feasible.count else { return response(.invalidCandidateIdentity, feasible) }
        guard experimentalOptIn else { return response(.featureOff, feasible) }
        guard feasible.count >= 2 else { return response(.insufficientPool, feasible) }
        var values: [String: Double] = [:]
        for c in feasible {
            guard let s = try? score(c), s.isFinite else { return response(.missingEvidence, feasible) }
            values[c.id] = s
        }
        // Occupied band positions stay in baseline order even if caller bands are non-contiguous.
        var byBand = Dictionary(grouping: feasible.enumerated(), by: { $0.element.priorityBand })
        for band in byBand.keys {
            byBand[band]?.sort {
                let left = values[$0.element.id]!, right = values[$1.element.id]!
                return left == right ? $0.offset < $1.offset : left > right
            }
        }
        var head: [Int: Int] = [:]
        let out = feasible.map { c -> NeuralCandidate<Payload> in
            let position = head[c.priorityBand, default: 0]
            head[c.priorityBand] = position + 1
            return byBand[c.priorityBand]![position].element
        }
        return response(.fixedPoolReranked, out, values)
    }
}

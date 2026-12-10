#if PFIE_EVALUATION
import Foundation

@main
struct PFIEBridgeTests {
    static func main() throws {
        let shirt = Garment(name: "Tricou alb", category: .shirts, color: .white)
        let trousers = Garment(name: "Pantaloni gri", category: .trousers, color: .gray)
        let alternate = Garment(name: "Pantaloni crem", category: .trousers, color: .beige)
        let shoes = Garment(name: "Mocasini negri", category: .shoes, color: .black)
        let wardrobe = [shirt, trousers, alternate, shoes]
        let engine = OutfitRecommender(wardrobe: wardrobe, expertMode: .off, stylistArm: .baseline)
        let request = RecommendationRequest(context: .init(day: .today, occasion: .errands, conditions: .init(allSeasons: true)),
                                            requiredIDs: [shirt.id], limit: 5)
        let result = engine.result(for: request)
        precondition(result.candidates.count >= 2, "Fixture must have alternatives: \(String(describing: result.issue))")
        let same = PFIEBridge.rank(result, request: request, wardrobe: wardrobe, priorityBand: { _ in 0 }, score: { _ in
            preconditionFailure("Feature off must not invoke scorer")
        })
        precondition(same.route == .featureOff && same.ordered.map(\.payload) == result.candidates)
        let reranked = PFIEBridge.rank(result, request: request, wardrobe: wardrobe, experimentalOptIn: true,
                                      priorityBand: { _ in 0 }, score: { $0 == result.candidates[0] ? 0 : 1 })
        precondition(reranked.route == .fixedPoolReranked && reranked.ordered.first?.payload == result.candidates[1])
        precondition(Set(reranked.ordered.map(\.id)) == Set(result.candidates.map(\.id)))
        let bandMissing = PFIEBridge.rank(result, request: request, wardrobe: wardrobe, experimentalOptIn: true,
                                         priorityBand: { _ in nil }, score: { _ in 1 })
        precondition(bandMissing.route == .missingEvidence && bandMissing.ordered.map(\.payload) == result.candidates)
        var excluded = request
        excluded.excludedOutfits = [result.candidates[0].outfit.pieces]
        let fewer = PFIEBridge.rank(result, request: excluded, wardrobe: wardrobe, experimentalOptIn: true,
                                   priorityBand: { _ in 0 }, score: { _ in preconditionFailure() })
        precondition(fewer.route == .insufficientPool && fewer.ordered.map(\.payload) == [result.candidates[1]])
        let lockUnavailable = PFIEBridge.rank(result, request: request, wardrobe: [trousers, alternate, shoes],
                                             experimentalOptIn: true, priorityBand: { _ in 0 }, score: { _ in 1 })
        precondition(lockUnavailable.route == .infeasibleLocks && lockUnavailable.ordered.isEmpty)
        var described = shirt
        described.fashionAttributes = .init(silhouette: .fitted, length: .cropped)
        let declared = NeuralPFIEInput.declaration(FashionPiece(described))!
        let attrs = declared["attrs"] as! NeuralStylistFeatureEncoder.Object
        precondition(attrs["silhouette"] as? String == "fitted")
        precondition(attrs["length"] as? String == "cropped")
        precondition(attrs["primary_color"] as? String == "white")
        precondition(declared["embedding"] == nil && declared["provenance_kind"] == nil)
        let state = declared["state"] as! NeuralStylistFeatureEncoder.Object
        precondition(state["layer_position"] as? Int == 0 && state["tuck"] == nil)
        precondition(NeuralPFIEInput.context(request.context)["occasion"] as? String == "errands")
        var explicit = request.context
        explicit.conditions.styleDirection = .minimalist
        explicit.conditions.dressCode = .event
        let explicitRow = NeuralPFIEInput.context(explicit)
        precondition(explicitRow["aesthetic_intent"] as? String == "minimalist")
        precondition(explicitRow["dress_code"] as? String == "dressy")
        precondition(NeuralPFIEInput.context(request.context)["aesthetic_intent"] == nil)
        if CommandLine.arguments.count == 4 {
            let model = try PFIECheckpoint(model: URL(fileURLWithPath: CommandLine.arguments[1]),
                                           schema: URL(fileURLWithPath: CommandLine.arguments[2]),
                                           canonicalSchemaSHA256: CommandLine.arguments[3])
            func encoded(_ candidate: OutfitCandidate) throws -> NeuralStylistFeatureEncoder.Side {
                try NeuralPFIEInput.encode(candidate, request: request, wardrobe: wardrobe, using: model.features)
            }
            var successful = 0
            let start = DispatchTime.now().uptimeNanoseconds
            let resultML = PFIEBridge.rank(result, request: request, wardrobe: wardrobe, experimentalOptIn: true,
                                            priorityBand: { _ in 0 }, score: {
                let prediction = try model.score(encoded($0), requireCompleteVisual: false)
                if prediction != nil { successful += 1 }
                return prediction
            })
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            precondition(resultML.route == .fixedPoolReranked && successful == 2 && resultML.scores.values.allSatisfy(\.isFinite))
            precondition(Set(resultML.ordered.map(\.id)) == Set(result.candidates.map(\.id)))
            let missingVisual = PFIEBridge.rank(result, request: request, wardrobe: wardrobe, experimentalOptIn: true,
                                                priorityBand: { _ in 0 }, score: {
                try model.score(encoded($0), requireCompleteVisual: true)
            })
            precondition(missingVisual.route == .missingEvidence && missingVisual.ordered.map(\.payload) == result.candidates)
            print("PASS Core ML checkpoint: \(successful)/\(result.candidates.count) finite scores, same fixed pool, missing visuals returned baseline; CPU-only macOS metadata fixture, total two-candidate encoding+inference+guard \(elapsedMs) ms")
        }
        print("PASS typed bridge: live PFIE baseline emitted \(result.candidates.count) candidates; default, rank, protection, exclusion and lock assertions passed")
    }
}
#endif

import Foundation
import Testing
@testable import WearThis

struct PFIETaxonomyLayerPlannerTests {
    private typealias P = PFIETaxonomyLayerPlanner

    private func piece(_ roles: [FashionRole], prohibitsOverlayer: Bool = false, id: UUID = UUID()) -> P.Item {
        .init(id: id, roles: roles, cannotFitUnderlyingLayer: prohibitsOverlayer)
    }

    @Test func assignsShirtKnitAndCoatButCannotCertifyClearance() throws {
        let shirt = piece([.top])
        let sweater = piece([.top, .midLayer])
        let coat = piece([.outerwear])
        let pants = piece([.bottom])
        let shoes = piece([.footwear])
        let plan = try #require(P.plan([sweater, shirt, coat, pants, shoes]))
        #expect(plan.placements.first?.role == .midLayer)
        #expect(plan.placements.map(\.garmentID).count == 5)
        #expect(plan.evidence == .unverifiedClearance)
    }

    @Test func allowsOpenOvershirtAndCardiganAboveTheRightBase() throws {
        let bottom = piece([.bottom])
        let shoes = piece([.footwear])
        let overshirt = piece([.top, .midLayer, .outerwear])
        let tee = piece([.top])
        let plan = try #require(P.plan([tee, overshirt, bottom, shoes]))
        #expect(plan.placements.first(where: { $0.garmentID == overshirt.id })?.role == .midLayer)
        let dress = piece([.onePiece])
        let cardigan = piece([.top, .midLayer])
        let withDress = try #require(P.plan([dress, cardigan, shoes]))
        #expect(withDress.placements.first(where: { $0.garmentID == cardigan.id })?.role == .midLayer)
        let wornAlone = try #require(P.plan([cardigan, bottom, shoes]))
        #expect(wornAlone.placements.first?.role == .top)
    }

    @Test func refusesDuplicateAndIncompatibleLockedItems() {
        let id = UUID()
        #expect(P.plan([piece([.top], id: id), piece([.bottom], id: id), piece([.footwear])]) == nil)
        #expect(P.plan([piece([.onePiece]), piece([.bottom]), piece([.footwear])]) == nil)
        #expect(P.plan([piece([.unknown]), piece([.bottom]), piece([.footwear])]) == nil)
        #expect(P.plan([piece([.top]), piece([.bottom])]) == nil)
    }

    @Test func surfacesExplicitLayerConflictWithoutGuessing() throws {
        let fitted = piece([.top])
        let jacket = piece([.outerwear], prohibitsOverlayer: true)
        let plan = try #require(P.plan([fitted, jacket, piece([.bottom]), piece([.footwear])]))
        #expect(plan.evidence == .verifiedConflict)
    }

    @Test func verifiedConstructionEnablesContextualRolesWithoutChangingLegacyRole() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        var shirt = Garment(name: "Overshirt", category: .shirts, color: .white)
        shirt.ontology = .init(typeID: "overshirt", typeSource: .userConfirmed, attributes: [
            "opening": .init(value: .choice("front"), source: .modelSuggested),
            "closure": .init(value: .choice("buttons"), source: .modelSuggested)
        ])
        #expect(shirt.fashionRole == .top)
        #expect(PFIETaxonomyBridge.layerInput(FashionPiece(shirt)).roles == [.top])
        shirt.ontology?.attributes["opening"]?.source = .userConfirmed
        shirt.ontology?.attributes["closure"]?.source = .userConfirmed
        #expect(PFIETaxonomyBridge.layerInput(FashionPiece(shirt)).roles == [.top, .midLayer, .outerwear])

        let older = Garment(name: "Cardigan", category: .outerwear, color: .black,
                            fashionAttributes: FashionAttributes(subtype: .cardigan))
        #expect(older.fashionRole == .midLayer)
        #expect(PFIETaxonomyBridge.layerInput(FashionPiece(older)).roles == [.midLayer])
    }

    @Test func specialtyAndReferenceIdentityNeverFillsAnOrdinaryOutfitSlot() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        var swimming = Garment(name: "Costum de baie", category: .dress, color: .navy)
        swimming.ontology = .init(typeID: "swimsuit", typeSource: .userConfirmed)
        #expect(swimming.fashionRole == .unknown)
        #expect(FashionPiece(swimming).role == .unknown)
        #expect(PFIETaxonomyBridge.layerInput(FashionPiece(swimming)).roles.isEmpty)
    }

    @Test func criticCanObserveVerifiedLayerCapacityButNotModelGuess() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        var coat = Garment(name: "Trench", category: .outerwear, color: .beige)
        coat.ontology = .init(typeID: "trench_coat", typeSource: .userConfirmed, attributes: [
            "layering_capacity": .init(value: .level(0), source: .modelSuggested)
        ])
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .white)
        let pants = Garment(name: "Pantaloni", category: .trousers, color: .black)
        let shoes = Garment(name: "Pantofi", category: .shoes, color: .brown)
        let req = RecommendationRequest(context: .init(day: .today))
        func evidence() -> ExpertFact {
            ExpertFeatureAdapter.evidence([shirt, pants, shoes, coat].map { FashionPiece($0) }, request: req)["layer_fit_conflict_verified"]
        }
        #expect(evidence() == .unknown)
        coat.ontology?.attributes["layering_capacity"]?.source = .userConfirmed
        #expect(evidence() == .known(.boolean(true)))
    }

    @Test func verifiedFamilyOnlyChangesRealOutfitRoleWithoutInventingSubtype() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        var tailoring = Garment(name: "Piece A", category: .outerwear, color: .navy)
        tailoring.ontology = .init(familyID: "tailoring", familySource: .userConfirmed)
        var coat = Garment(name: "Piece B", category: .outerwear, color: .black)
        coat.ontology = .init(familyID: "coats", familySource: .measured)
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .white)
        let pants = Garment(name: "Pantaloni", category: .trousers, color: .gray)
        let shoes = Garment(name: "Pantofi", category: .shoes, color: .black)
        #expect(FashionPiece(tailoring).role == .midLayer)
        #expect(FashionPiece(coat).role == .outerwear)
        #expect(FashionPiece(tailoring).subtype == nil)
        #expect(ExpertFeatureAdapter.baselinePiece(FashionPiece(tailoring))["canonicalFamily"] as? String == "tailoring")
        #expect(ExpertFeatureAdapter.baselinePiece(FashionPiece(tailoring))["canonicalType"] == nil)

        func bothLayersWork(with tailoring: Garment) -> Bool {
            let engine = OutfitRecommender(wardrobe: [shirt, pants, shoes, tailoring, coat])
            let request = RecommendationRequest(context: .init(day: .today), requiredIDs: [tailoring.id, coat.id])
            return engine.result(for: request).candidates.contains { candidate in
                Set(candidate.outfit.garmentIDs) == [shirt.id, pants.id, shoes.id, tailoring.id, coat.id]
            }
        }
        #expect(bothLayersWork(with: tailoring))
        tailoring.ontology?.familySource = .modelSuggested
        #expect(FashionPiece(tailoring).role == .outerwear)
        #expect(ExpertFeatureAdapter.baselinePiece(FashionPiece(tailoring))["canonicalFamily"] == nil)
        #expect(!bothLayersWork(with: tailoring))
        tailoring.ontology?.familySource = .userConfirmed
        tailoring.fashionAttributes = .init(subtype: .coat)
        #expect(FashionPiece(tailoring).role == .outerwear)
    }

    @Test func heterogeneousAndSpecialistFamiliesDoNotInventOrdinaryRoles() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        var genericFootwear = Garment(name: "Piece C", category: .shoes, color: .black)
        genericFootwear.ontology = .init(familyID: "footwear", familySource: .userConfirmed)
        #expect(PFIETaxonomyBridge.primary(genericFootwear, legacy: .unknown) == .unknown)
        #expect(genericFootwear.fashionRole == .footwear)

        var coordinatedSet = Garment(name: "Piece D", category: .dress, color: .beige)
        coordinatedSet.ontology = .init(familyID: "sets", familySource: .userConfirmed)
        #expect(coordinatedSet.fashionRole == .unknown)

        var stale = Garment(name: "Piece E", category: .trousers, color: .gray)
        stale.ontology = .init(familyID: "tailoring", familySource: .userConfirmed)
        #expect(stale.fashionRole == .bottom)
        #expect(PFIETaxonomyBridge.verifiedFamilyID(stale) == nil)
    }

}

struct StyleLayeringReleaseTests {
    private let context = RecommendationContext(day: .today, occasion: .goingOut,
                                                conditions: .init(allSeasons: true, exposure: .indoor))

    private func garment(_ name: String, _ bucket: GarmentCategory, _ subtype: FashionSubtype? = nil,
                         type: String? = nil) -> Garment {
        var item = Garment(name: name, category: bucket, color: .navy,
                           fashionAttributes: subtype.map { FashionAttributes(subtype: $0) })
        if let type, let taxonomy = CanonicalGarmentTaxonomy.shared { _ = item.setCanonicalType(type, registry: taxonomy) }
        return item
    }

    private func result(_ wardrobe: [Garment], locked: [Garment], layering: Bool = true,
                        context: RecommendationContext? = nil) -> RecommendationResult {
        FashionSearch(pieces: wardrobe.map { FashionPiece($0) }, wear: [], taste: .empty,
                      request: .init(context: context ?? self.context, requiredIDs: Set(locked.map(\.id)),
                                     mode: .styleItem, intentionalLayering: layering)).run()
    }

    @Test func explicitIntentUsesConstructionToOrderAllRequestedRepresentativeLayerPairs() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        let shirt = garment("Cămașă", .shirts, .dressShirt)
        let sweater = garment("Pulover", .sweaters, .sweater)
        let cardigan = garment("Cardigan", .outerwear, .cardigan)
        let vest = garment("Vestă tricotată", .sweaters, type: "knitted_vest")
        let blazer = garment("Sacou", .outerwear, .blazer)
        let coat = garment("Palton", .outerwear, .coat)
        let dress = garment("Rochie", .dress, .casualDress)
        var turtleneck = garment("Helancă", .sweaters, .sweater, type: "sweater")
        turtleneck.ontology?.attributes["neckline"] = .init(value: .choice("turtleneck"), source: .userConfirmed)
        let tee = garment("Tricou", .shirts, .tee)
        var openShirt = garment("Cămașă purtată deschis", .shirts, type: "overshirt")
        openShirt.ontology?.attributes["opening"] = .init(value: .choice("front"), source: .userConfirmed)
        openShirt.ontology?.attributes["closure"] = .init(value: .choice("buttons"), source: .userConfirmed)
        let trousers = garment("Pantaloni", .trousers, .chinos)
        let shoes = garment("Mocasini", .shoes, .loafers)
        let examples: [(Garment, Garment, Garment?)] = [
            (shirt, sweater, nil), (shirt, vest, nil), (shirt, cardigan, nil),
            (shirt, blazer, nil), (shirt, sweater, coat), (turtleneck, blazer, nil),
            (dress, cardigan, nil), (tee, openShirt, nil)
        ]

        for (base, mid, third) in examples {
            let locked = [base, mid, third].compactMap { $0 }
            let wardrobe = locked + (base.category == .dress ? [] : [trousers]) + [shoes]
            let recommendation = result(wardrobe, locked: locked)
            let outfit = try #require(recommendation.candidates.first?.outfit,
                                      "Missing style combination: \(base.title) and \(mid.title)")
            let placements = try #require(outfit.layering)
            #expect(placements.contains { $0.garmentID == base.id && $0.role == (base.category == .dress ? .onePiece : .top) })
            #expect(placements.contains { $0.garmentID == mid.id && $0.role == .midLayer })
            if let third { #expect(placements.contains { $0.garmentID == third.id && $0.role == .outerwear }) }
            #expect(Set(locked.map(\.id)).isSubset(of: outfit.pieces))
            #expect(outfit.isComplete(in: wardrobe))
            let persisted = try JSONDecoder().decode(Outfit.self, from: JSONEncoder().encode(outfit))
            #expect(persisted == outfit)
        }
    }

    @Test func ordinarySearchIsUnchangedAndUnverifiedOpenShirtIsNotASecondTop() {
        let tee = garment("Tricou", .shirts, .tee)
        var shirt = garment("Cămașă", .shirts, type: "overshirt")
        shirt.ontology?.attributes["opening"] = .init(value: .choice("front"), source: .modelSuggested)
        shirt.ontology?.attributes["closure"] = .init(value: .choice("buttons"), source: .modelSuggested)
        let wardrobe = [tee, shirt, garment("Pantaloni", .trousers, .chinos), garment("Mocasini", .shoes, .loafers)]
        #expect(result(wardrobe, locked: [tee, shirt], layering: false).issue == .invalidLockCombination)
        #expect(result(wardrobe, locked: [tee, shirt]).issue == .noIntentionalLayering)
        #expect(result(wardrobe, locked: [tee], layering: false).candidates.first?.outfit.layering == nil)
    }

    @Test func explicitLayeringRefusesMissingFootwearVerifiedBulkAndHeat() {
        var shirt = garment("Cămașă", .shirts, .dressShirt)
        shirt.fashionAttributes?.silhouette = .voluminous
        var sweater = garment("Pulover", .sweaters, .sweater)
        sweater.fashionAttributes?.silhouette = .fitted
        let pants = garment("Pantaloni", .trousers, .chinos)
        let shoes = garment("Mocasini", .shoes, .loafers)
        #expect(result([shirt, sweater, pants], locked: [shirt, sweater]).issue == .insufficientWardrobe([.footwear], season: nil))
        #expect(result([shirt, sweater, pants, shoes], locked: [shirt, sweater]).issue == .noIntentionalLayering)
        sweater.fashionAttributes?.silhouette = .relaxed
        sweater.fashionAttributes?.warmth = 3
        let summer = RecommendationContext(day: .today, occasion: .goingOut,
                                           conditions: .init(allSeasons: true, exposure: .outdoor, temperatureCelsius: 30))
        #expect(result([shirt, sweater, pants, shoes], locked: [shirt, sweater], context: summer).issue == .noIntentionalLayering)
    }

    @Test func replacingOneLayeredPiecePreservesEverythingElseAndLocks() throws {
        let shirt = garment("Cămașă", .shirts, .dressShirt)
        let mid = garment("Pulover", .sweaters, .sweater)
        let pants = garment("Pantaloni", .trousers, .chinos)
        let skirt = garment("Fustă", .skirts, .flowySkirt)
        let shoes = garment("Mocasini", .shoes, .loafers)
        let wardrobe = [shirt, mid, pants, shoes]
        let outfit = try #require(result(wardrobe, locked: [shirt, mid]).candidates.first?.outfit)
        var selection = OutfitSelection(outfit: outfit, keptIDs: [shirt.id, mid.id])
        selection.replace(mid.id, with: skirt.id)
        #expect(selection.outfit == outfit)
        selection.replace(pants.id, with: skirt.id)
        #expect(selection.outfit.pieces == outfit.pieces.subtracting([pants.id]).union([skirt.id]))
        #expect(selection.outfit.layering?.contains { $0.garmentID == skirt.id && $0.role == .bottom } == true)
        #expect(selection.outfit.isComplete(in: wardrobe + [skirt]))
    }
}

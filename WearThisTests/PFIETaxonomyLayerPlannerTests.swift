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

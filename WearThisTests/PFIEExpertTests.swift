import Foundation
import Testing
@testable import WearThis

struct PFIEExpertTests {
    private static let context = RecommendationContext(
        day: fashionDay("2026-03-19"), occasion: .office,
        conditions: .init(dressCode: .smartCasual)
    )

    private static let wardrobe = [
        Garment(name: "Oxford", category: .shirts, color: .white,
                fashionAttributes: .init(subtype: .dressShirt, pattern: .solid, formality: .smartCasual)),
        Garment(name: "Pantaloni", category: .trousers, color: .navy,
                fashionAttributes: .init(subtype: .tailoredTrousers, pattern: .solid, formality: .smartCasual)),
        Garment(name: "Mocasini", category: .shoes, color: .brown,
                fashionAttributes: .init(subtype: .loafers, pattern: .solid, formality: .smartCasual)),
        Garment(name: "Palton", category: .outerwear, color: .navy,
                fashionAttributes: .init(subtype: .coat, pattern: .solid, warmth: 3, rainSuitable: true)),
        Garment(name: "Geantă", category: .accessory, color: .brown,
                fashionAttributes: .init(subtype: .bag, pattern: .solid)),
        Garment(name: "Pantofi indisponibili", category: .shoes, color: .brown, unavailable: true,
                fashionAttributes: .init(subtype: .formalShoes, pattern: .solid, formality: .formal))
    ]

    @Test func shadowNeverChangesOutfitOrderQualityOrReasons() throws {
        let request = RecommendationRequest(context: Self.context, requiredIDs: [Self.wardrobe[0].id])
        let a = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .off).result(for: request)
        let c = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .knowledgeShadow).result(for: request)
        let d = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .criticRefinerShadow).result(for: request)
        #expect(!a.candidates.isEmpty)
        #expect(a.expertShadow == nil)
        #expect(a.candidates == c.candidates && a.candidates == d.candidates)
        #expect(a.operations == d.operations && a.approximate == d.approximate)
        let knowledge = try #require(c.expertShadow)
        let expert = try #require(d.expertShadow)
        #expect(knowledge.appliedScoreDelta == 0 && expert.appliedScoreDelta == 0)
        #expect(knowledge.outfits.allSatisfy { $0.diagnostics.isEmpty && $0.baselinePrior != nil })
        #expect(expert.outfits.allSatisfy { $0.diagnostics.count == 16 })
        #expect(!knowledge.recipeCandidates.isEmpty)
        for proposal in knowledge.recipeCandidates {
            #expect(proposal.ids.contains(Self.wardrobe[0].id))
            #expect(!proposal.ids.contains(Self.wardrobe[5].id))
            #expect(proposal.pfieQuality >= request.minimumQuality)
            #expect(FashionTemplate.isComplete(Self.wardrobe.filter { proposal.ids.contains($0.id) }.map { FashionPiece($0) }))
        }
    }

    @Test func criticSilenceAndConflictFailClosed() throws {
        let pack = try #require(ExpertKnowledgePack.bundled)
        let rule = try #require(pack.critic.first { $0.id == "C06" })
        var facts = ExpertEvidence()
        facts.record("rain", .boolean(true))
        #expect(rule.evaluate(facts) == .unknown)
        facts.record("outdoor_exposure", .boolean(true))
        facts.record("rain_protection_verified", .boolean(false))
        #expect(rule.evaluate(facts) == .hit)
        facts.record("rain_protection_verified", .boolean(true))
        #expect(rule.evaluate(facts) == .conflicting)
        facts.record("rain_protection_verified", .boolean(false))
        #expect(rule.evaluate(facts) == .conflicting)
        let tux = Garment(name: "Cămașă", category: .shirts, color: .white,
                          fashionAttributes: .init(fit: "slim fit", silhouette: .voluminous))
        let clash = ExpertFeatureAdapter.evidence([FashionPiece(tux)], request: .init(context: Self.context))
        #expect(clash["top_volume"] == .conflicting)
        #expect(clash["wearer_reports_too_cold"] == .unknown)
    }

    @Test func unsupportedSubtypeAndUnverifiedActionAreNotInferred() throws {
        let bad = FashionPiece(Garment(name: "Cămașă", category: .shirts, color: .white, fashionAttributes: .init(subtype: .boots)))
        #expect(ExpertFeatureAdapter.confirmedSubtype(bad) == nil)
        #expect(ExpertFeatureAdapter.baselinePiece(bad)["subtype"] == nil)

        let pack = try #require(ExpertKnowledgePack.bundled)
        let tuck = try #require(pack.actions.first { $0.id == "A01" })
        let removeAccessory = try #require(pack.actions.first { $0.id == "A15" })
        var facts = ExpertEvidence()
        #expect(!tuck.allowed(for: .top, facts: facts))
        facts.record("tuck_feasible", .boolean(true))
        facts.record("waist_accessible", .boolean(true))
        #expect(tuck.allowed(for: .top, facts: facts))
        #expect(!tuck.allowed(for: .outerwear, facts: facts))
        facts.record("waist_accessible", .boolean(false))
        #expect(!tuck.allowed(for: .top, facts: facts))
        let bag = FashionPiece(Self.wardrobe[4])
        let locked = RecommendationRequest(context: Self.context, requiredIDs: [bag.id])
        let unlocked = RecommendationRequest(context: Self.context)
        #expect(!removeAccessory.allowed(for: .accessory, facts: ExpertFeatureAdapter.actionEvidence(bag, request: locked, outfitFacts: .init())))
        #expect(removeAccessory.allowed(for: .accessory, facts: ExpertFeatureAdapter.actionEvidence(bag, request: unlocked, outfitFacts: .init())))
    }

    @Test func neverRestoreUnavailableLockedItemInRecipeOrCounterfactual() {
        let request = RecommendationRequest(context: Self.context, requiredIDs: [Self.wardrobe[5].id])
        let result = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .criticRefinerShadow).result(for: request)
        #expect(result.issue == .lockedItemUnavailable)
        #expect(result.candidates.isEmpty && result.expertShadow == nil)
    }

    @Test func rainLayerCounterfactualMustBeAvailableAndFixWholeOutfit() throws {
        var conditions = Self.context.conditions
        conditions.exposure = .outdoor
        conditions.rain = true
        conditions.temperature = .cold
        var context = Self.context
        context.conditions = conditions
        let core = Array(Self.wardrobe.prefix(3))
        let locked = core[0].id
        let pieces = core.map { FashionPiece($0) }
        let base = Outfit(occasion: .office, garmentIDs: core.map(\.id))
        let quality = FashionScoring.quality(pieces, context: context)
        let result = RecommendationResult(candidates: [.init(outfit: base, coreIDs: base.pieces, quality: quality,
                                                              score: quality.score, reasons: [])])
        let experiment = try PFIEExpertExperiment(pack: #require(ExpertKnowledgePack.bundled))
        let allPieces = Self.wardrobe.map { FashionPiece($0) }
        let request = RecommendationRequest(context: context, requiredIDs: [locked], minimumQuality: 0.1)
        let report = try #require(experiment.run(.criticRefinerShadow, result: result, pieces: allPieces, taste: .empty, request: request))
        #expect(report.outfits.first?.diagnostics.first { $0.id == "C06" }?.state == .hit)
        let layer = try #require(report.counterfactuals.first { $0.edit == .addLayer(Self.wardrobe[3].id) })
        #expect(layer.resolvedDiagnostics.contains("C06"))
        #expect(layer.ids.contains(locked))
        #expect(result.candidates.first?.outfit == base)

        var excludeLayer = request
        excludeLayer.excludedIDs = [Self.wardrobe[3].id]
        let noLayer = experiment.run(.criticRefinerShadow, result: result, pieces: allPieces, taste: .empty, request: excludeLayer)
        #expect(noLayer?.counterfactuals.contains { $0.ids.contains(Self.wardrobe[3].id) } == false)
    }

    @Test func labD65ConversionRequiresActualColorSamples() {
        let white = ExpertColorEvidence.labD65(0xFFFFFF)
        let red = ExpertColorEvidence.labD65(0xFF0000)
        #expect(abs(white[0] - 100) < 0.001 && abs(white[1]) < 0.001)
        #expect(abs(red[0] - 53.24) < 0.02 && abs(red[1] - 80.09) < 0.02 && abs(red[2] - 67.20) < 0.02)
        #expect(ExpertFeatureAdapter.deltaE76([0, 0, 0], [3, 4, 0]) == 5)
        #expect(ExpertFeatureAdapter.deltaE76([Double.nan, 0, 0], red) == nil)
        #expect(ExpertColorEvidence.describe(Self.wardrobe.map { FashionPiece($0) }, profiles: [:]) == nil)
    }

    @Test func loaderRefusesMissingPackAndDoesNotIncludeExternalResearch() throws {
        #expect(ExpertKnowledgePack.bundled != nil)
        #expect(throws: (any Error).self) {
            _ = try ExpertKnowledgePack(resourceDirectory: URL(fileURLWithPath: "/nonexistent-pfie2-resources"))
        }
        let bundle = try #require(Bundle.main.resourceURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: bundle.path)
        #expect(names.filter { $0.hasPrefix("pfie2-") }.count == 6)
        #expect(!names.contains("research_only") && !names.contains("OUTFIT_COMPATIBILITY_GRAPH.json"))
    }
    @Test func verifiedOntologyShadowObservesConstructionWithoutClaimingFitOrActions() throws {
        var shirt = Self.wardrobe[0]
        shirt.ontology = .init(typeID: "button_down_shirt", typeSource: .userConfirmed, attributes: [
            "silhouette": .init(value: .choice("voluminous"), source: .userConfirmed),
            "sleeve_length": .init(value: .choice("long"), source: .modelSuggested)
        ])
        var coat = Self.wardrobe[3]
        coat.ontology = .init(typeID: "trench_coat", typeSource: .userConfirmed, attributes: [
            "opening": .init(value: .choice("front"), source: .userConfirmed),
            "closure": .init(value: .choice("buttons"), source: .measured),
            "layering_capacity": .init(value: .level(0), source: .userConfirmed)
        ])
        var belt = Garment(name: "Curea", category: .accessory, color: .brown)
        belt.ontology = .init(typeID: "belt", typeSource: .userConfirmed)
        var scarf = Garment(name: "Fular", category: .accessory, color: .navy)
        scarf.ontology = .init(typeID: "scarf", typeSource: .modelSuggested)

        let wardrobe = [shirt, Self.wardrobe[1], Self.wardrobe[2], coat, belt, scarf]
        let request = RecommendationRequest(context: Self.context, requiredIDs: [shirt.id, coat.id], minimumQuality: 0.1)
        let baseline = OutfitRecommender(wardrobe: wardrobe, expertMode: .off).result(for: request)
        let experiment = OutfitRecommender(wardrobe: wardrobe, expertMode: .verifiedOntologyShadow).result(for: request)
        #expect(experiment.candidates == baseline.candidates)
        #expect(experiment.operations == baseline.operations)
        let shadow = try #require(experiment.expertShadow)
        #expect(shadow.appliedScoreDelta == 0)
        let row = try #require(shadow.outfits.first)
        #expect(row.verifiedEvidence?["top_volume"] == .known(.text("high")))
        #expect(row.verifiedEvidence?["layer_fit_conflict_verified"] == .unknown)
        #expect(row.verifiedEvidence?["belt_available"] == .known(.boolean(true)))
        #expect(row.verifiedEvidence?["scarf_available"] == .unknown)
        #expect(row.constructionObservations[shirt.id]?["construction_sleeve_length"] == .unknown)
        #expect(row.constructionObservations[coat.id]?["construction_fastener"] == .known(.text("buttons")))
        #expect(row.constructionObservations[coat.id]?["garment_layer_capacity"] == .known(.number(0)))
        #expect(row.diagnostics.first { $0.id == "C03" }?.state == .unknown)
        #expect(Set(row.allowedActions).isSubset(of: ["A15"]))

        var excluded = request
        excluded.excludedIDs.insert(belt.id)
        let filtered = OutfitRecommender(wardrobe: wardrobe, expertMode: .verifiedOntologyShadow).result(for: excluded)
        #expect(filtered.expertShadow?.outfits.first?.verifiedEvidence?["belt_available"] == .unknown)
    }

    @Test func explicitGuidedRecipesDoNotAlterCurrentOutfitOrOrdinaryRanking() async throws {
        let shirt = Self.wardrobe[0]
        var alternativeShirt = shirt
        alternativeShirt.id = UUID()
        let trousers = Self.wardrobe[1]
        let shoes = Self.wardrobe[2]
        let current = OutfitSelection(outfit: .init(occasion: .office, garmentIDs: [shirt.id, trousers.id, shoes.id]),
                                      keptIDs: [trousers.id, shoes.id])
        let wardrobe = [shirt, alternativeShirt, trousers, shoes]
        let engine = OutfitRecommender(wardrobe: wardrobe, expertMode: .off)
        var request = RecommendationRequest(context: Self.context, requiredIDs: current.keptIDs, minimumQuality: 0.1)
        let before = engine.result(for: request)
        let proposals = await engine.guidedAlternatives(for: current, request: request)
        let recipe = try #require(proposals.first { proposal in
            if case .recipe = proposal.source { return true }
            return false
        })
        #expect(recipe.outfit.pieces == [alternativeShirt.id, trousers.id, shoes.id])
        #expect(recipe.outfit.isComplete(in: wardrobe))
        #expect(proposals.count <= 3)
        #expect(engine.result(for: request) == before)
        #expect(current.outfit.pieces.contains(shirt.id))

        request.shown.insert(recipe.outfit.pieces)
        #expect(await engine.guidedAlternatives(for: current, request: request).isEmpty)
        request.shown = []
        request.excludedIDs.insert(alternativeShirt.id)
        #expect(await engine.guidedAlternatives(for: current, request: request).isEmpty)
        request.excludedIDs = []
        request.poolIDs = current.outfit.pieces
        #expect(await engine.guidedAlternatives(for: current, request: request).isEmpty)
    }

    @Test func recipeVocabularyUsesVerifiedExactTypesButNotFamilyOrSuggestedIdentity() {
        var shirt = Garment(name: "Piece A", category: .shirts, color: .white)
        shirt.ontology = .init(typeID: "dress_shirt", typeSource: .userConfirmed)
        #expect(ExpertFeatureAdapter.baselinePiece(FashionPiece(shirt))["subtype"] == nil)
        #expect(ExpertFeatureAdapter.recipePiece(FashionPiece(shirt))["subtype"] as? String == "dressShirt")
        shirt.ontology?.typeSource = .modelSuggested
        #expect(ExpertFeatureAdapter.recipePiece(FashionPiece(shirt))["subtype"] == nil)
        shirt.ontology = .init(familyID: "shirts", familySource: .userConfirmed)
        #expect(ExpertFeatureAdapter.recipePiece(FashionPiece(shirt))["subtype"] == nil)

        var dress = Garment(name: "Piece B", category: .dress, color: .black)
        dress.ontology = .init(typeID: "wrap_dress", typeSource: .userConfirmed)
        #expect(ExpertFeatureAdapter.recipePiece(FashionPiece(dress))["verifiedConcepts"] as? [String] == ["wrap_dress"])
        dress.ontology?.typeSource = .modelSuggested
        #expect(ExpertFeatureAdapter.recipePiece(FashionPiece(dress))["verifiedConcepts"] == nil)
    }

}

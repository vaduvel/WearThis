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
        let a = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .off, usesUnifiedStylist: false).result(for: request)
        let c = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .knowledgeShadow, usesUnifiedStylist: false).result(for: request)
        let d = OutfitRecommender(wardrobe: Self.wardrobe, expertMode: .criticRefinerShadow, usesUnifiedStylist: false).result(for: request)
        #expect(!a.candidates.isEmpty)
        #expect(a.expertShadow == nil)
        #expect(a.candidates == c.candidates && a.candidates == d.candidates)
        #expect(a.operations == d.operations && a.approximate == d.approximate)
        let knowledge = try #require(c.expertShadow)
        let expert = try #require(d.expertShadow)
        #expect(knowledge.appliedScoreDelta == 0 && expert.appliedScoreDelta == 0)
        #expect(knowledge.outfits.allSatisfy { $0.diagnostics.isEmpty && $0.baselinePrior != nil })
        #expect(expert.outfits.allSatisfy { $0.diagnostics.count == ExpertKnowledgePack.bundled?.critic.count })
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

    @Test func eachBundledCriticRuleHandlesVerifiedAbsentAndContradictoryEvidence() throws {
        typealias RuleCase = (
            id: String, pivot: String, triggering: ExpertValue, quiet: ExpertValue,
            otherFacts: [String: ExpertValue], exception: (String, ExpertValue)?
        )
        let cases: [RuleCase] = [
            ("C01", "focal_piece_count", .number(2), .number(1),
             ["intent": .text("minimalist"), "intentional_complexity": .boolean(false)],
             ("intentional_complexity", .boolean(true))),
            ("C02", "optional_layer_count", .number(2), .number(1),
             ["exposure": .text("indoor"), "thermal_need_extra_layer": .boolean(false), "user_requests_layer": .boolean(false)],
             ("user_requests_layer", .boolean(true))),
            ("C03", "layer_fit_conflict_verified", .boolean(true), .boolean(false), [:], nil),
            ("C04", "shoe_allowed_by_explicit_code", .boolean(false), .boolean(true), [:], nil),
            ("C05", "formality_gap", .number(2), .number(1),
             ["contrast_intent": .boolean(false), "dress_code": .text(FashionDressCode.businessFormal.rawValue)],
             ("dress_code", .text("casual"))),
            ("C06", "rain_protection_verified", .boolean(false), .boolean(true),
             ["rain": .boolean(true), "outdoor_exposure": .boolean(true)], nil),
            ("C07", "wearer_reports_too_warm", .boolean(true), .boolean(false), [:], nil),
            ("C08", "wearer_reports_too_cold", .boolean(true), .boolean(false), [:], nil),
            ("C09", "dominant_pattern_count", .number(2), .number(1),
             ["shared_pattern_anchor": .boolean(false), "intentional_complexity": .boolean(false)], nil),
            ("C10", "focal_color_count", .number(3), .number(2),
             ["intent": .text("classic"), "intentional_complexity": .boolean(false)], nil),
            ("C11", "bottom_volume", .text("high"), .text("low"),
             ["top_volume": .text("high"), "intent": .text("defined_waist"), "oversized_intent": .boolean(false)],
             ("oversized_intent", .boolean(true))),
            ("C12", "optional_accessory_count", .number(2), .number(1),
             ["accessory_purpose_verified": .boolean(false), "intentional_complexity": .boolean(false)],
             ("intentional_complexity", .boolean(true))),
            ("C13", "all_garments_available", .boolean(false), .boolean(true), [:], nil),
            ("C14", "coverage_requirement_met", .boolean(false), .boolean(true), [:], nil),
            ("C15", "shoe_comfort_confirmed", .boolean(false), .boolean(true), ["long_walk": .boolean(true)], nil),
            ("C16", "style_intent_supported", .boolean(false), .boolean(true), ["style_intent_known": .boolean(true)], nil),
        ]
        let rules = try #require(ExpertKnowledgePack.bundled).critic
        #expect(Set(rules.map(\.id)).isSuperset(of: cases.map(\.id)))
        for ruleCase in cases {
            let rule = try #require(rules.first { $0.id == ruleCase.id })
            let comment = Comment(rawValue: ruleCase.id)
            var missing = ExpertEvidence()
            for (key, value) in ruleCase.otherFacts { missing.record(key, value) }
            #expect(rule.evaluate(missing) == .unknown, comment)
            var silent = missing
            silent.record(ruleCase.pivot, ruleCase.quiet)
            #expect(rule.evaluate(silent) == .noHit, comment)
            var matched = missing
            matched.record(ruleCase.pivot, ruleCase.triggering)
            #expect(rule.evaluate(matched) == .hit, comment)
            matched.record(ruleCase.pivot, ruleCase.quiet)
            #expect(rule.evaluate(matched) == .conflicting, comment)
            if let (exception, value) = ruleCase.exception {
                var excepted = ExpertEvidence()
                for (key, value) in ruleCase.otherFacts where key != exception { excepted.record(key, value) }
                excepted.record(ruleCase.pivot, ruleCase.triggering)
                excepted.record(exception, value)
                #expect(rule.evaluate(excepted) == .noHit, comment)
            }
        }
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
        let baseline = OutfitRecommender(wardrobe: wardrobe, expertMode: .off, usesUnifiedStylist: false).result(for: request)
        let experiment = OutfitRecommender(wardrobe: wardrobe, expertMode: .verifiedOntologyShadow, usesUnifiedStylist: false).result(for: request)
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
        let filtered = OutfitRecommender(wardrobe: wardrobe, expertMode: .verifiedOntologyShadow,
                                          usesUnifiedStylist: false).result(for: excluded)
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

extension PFIEExpertTests {
    @Test func compoundPredicatePreservesThreeStateEvidence() throws {
        let predicate = try JSONDecoder().decode(ExpertPredicate.self, from: Data("""
        {"all":[{"feature":"formality_gap","op":"between","value":[1,3]},
                {"any":[{"feature":"top_volume","op":"equalsFact","value":"bottom_volume"},
                        {"not":{"feature":"intentional_complexity","op":"eq","value":true}}]}]}
        """.utf8))
        #expect(predicate.isValid)
        var facts = ExpertEvidence()
        #expect(predicate.evaluate(facts) == .unknown)
        facts.record("formality_gap", .number(2))
        facts.record("top_volume", .text("high"))
        facts.record("bottom_volume", .text("high"))
        #expect(predicate.evaluate(facts) == .hit)
        facts.record("bottom_volume", .text("low"))
        #expect(predicate.evaluate(facts) == .conflicting)
        facts.record("intentional_complexity", .boolean(false))
        #expect(predicate.evaluate(facts) == .hit)
        var noMatch = ExpertEvidence()
        noMatch.record("formality_gap", .number(9))
        #expect(predicate.evaluate(noMatch) == .noHit)
    }

    @Test func actualWalkingComfortAndExplicitIntentReachCritic() throws {
        let pack = try #require(ExpertKnowledgePack.bundled)
        let engine = PFIEExpertExperiment(pack: pack)
        let top = Garment(name: "Printed shirt", category: .shirts, color: .blue,
                          fashionAttributes: .init(subtype: .dressShirt, pattern: .stripes, secondaryColors: [.white]))
        let bottom = Garment(name: "Printed trousers", category: .trousers, color: .brown,
                             fashionAttributes: .init(subtype: .tailoredTrousers, pattern: .checks, secondaryColors: [.yellow]))
        var shoe = Garment(name: "Walking shoes", category: .shoes, color: .brown,
                           fashionAttributes: .init(subtype: .loafers))
        var request = RecommendationRequest(context: .init(day: Self.context.day, occasion: .errands,
                                                           conditions: .init(activity: .longWalk, stylingGoal: .simple)))
        func diagnostic(_ id: String) -> ExpertRuleState? {
            engine.diagnostics([top, bottom, shoe].map { FashionPiece($0) }, request: request,
                               mode: .verifiedOntologyShadow).first { $0.id == id }?.state
        }
        #expect(diagnostic("C09") == .hit)
        #expect(diagnostic("C15") == .unknown)
        shoe.fashionAttributes?.walkingComfort = false
        #expect(diagnostic("C15") == .hit)
        var context = request.context
        context.conditions.stylingGoal = .expressive
        request = .init(context: context)
        #expect(diagnostic("C09") == .noHit)
        shoe.fashionAttributes?.walkingComfort = true
        #expect(diagnostic("C15") == .noHit)
    }

    @Test func fourCanonicalAccessoriesStayDistinctThroughGenerator() throws {
        let top = Garment(name: "Top", category: .shirts)
        let bottom = Garment(name: "Pantaloni", category: .trousers)
        let shoes = Garment(name: "Pantofi", category: .shoes)
        func accessory(_ type: String) -> Garment {
            var item = Garment(name: type, category: .accessory)
            item.ontology = .init(typeID: type, typeSource: .userConfirmed)
            return item
        }
        let accessories = ["tote", "belt", "necklace", "earrings"].map(accessory)
        let wardrobe = [top, bottom, shoes] + accessories
        let request = RecommendationRequest(context: Self.context, requiredIDs: Set(accessories.map(\.id)))
        let all = OutfitRecommender(wardrobe: wardrobe, expertMode: .off).result(for: request)
        let result = try #require(all.candidates.first)
        #expect(result.outfit.pieces == Set(wardrobe.map(\.id)))
        #expect(result.outfit.isComplete(in: wardrobe))
        let duplicate = accessories + [accessory("clutch")]
        #expect(!FashionTemplate.canKeep(duplicate.map { FashionPiece($0) }))
        let pack = try #require(ExpertKnowledgePack.bundled)
        let score = try FashionKnowledgeEngine.score(
            pieces: wardrobe.map { ExpertFeatureAdapter.baselinePiece(FashionPiece($0)) },
            context: ExpertContextFact.context(Self.context), rulesData: pack.baselineRules, recipesData: pack.recipes
        )
        #expect(score.delta.isFinite)
    }

    @Test func backfillCursorSurvivesPersistenceAndReachesPast512() throws {
        let ids = (1...1000).compactMap {
            UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))
        }
        var cursor = MarqoBackfillCursor()
        var visited = Set<UUID>()
        for _ in 0..<42 {
            let page = cursor.page(in: Array(ids.reversed()), maximum: 24)
            visited.formUnion(page)
            cursor.lastVisited = page.last
            cursor = try JSONDecoder().decode(MarqoBackfillCursor.self, from: JSONEncoder().encode(cursor))
        }
        #expect(visited.count == 1000)
        let removed = MarqoBackfillCursor(lastVisited: ids[522])
        #expect(removed.page(in: ids.filter { $0 != ids[522] }, maximum: 1) == [ids[523]])
    }

    @MainActor @Test func revisingWearStyleKeepsOneWearAndPersistsAcceptedVariant() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let core = Array(Self.wardrobe.prefix(3))
        for garment in core { try store.save(garment, photo: nil) }
        let initial = Outfit(occasion: .office, garmentIDs: core.map(\.id))
        let day = Self.context.day
        try store.chooseToday(.init(outfit: initial), on: day)
        var alternative = initial
        alternative.setWearStyle(.init(tuck: .halfTucked, innerEdgeVisible: true), for: core[0].id)
        try store.chooseToday(.init(outfit: alternative), on: day)
        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.wearHistory.count == 1)
        #expect(reopened.wearHistory.first?.outfit == alternative)
        #expect(initial.feedbackSignature != alternative.feedbackSignature)
        #expect(initial.fashionSignature == alternative.fashionSignature)
        try reopened.undoWear(alternative, on: day)
        #expect(reopened.wearHistory.isEmpty)
    }

    @Test func measuresSearchOnControlledWardrobeSizes() {
        let configs: [(GarmentCategory, FashionSubtype)] = [(.shirts, .dressShirt), (.trousers, .tailoredTrousers),
            (.shoes, .loafers), (.dress, .tailoredDress), (.outerwear, .blazer), (.accessory, .bag)]
        for size in [25, 50, 100, 250, 500, 1000] {
            let wardrobe = (0..<size).map { index in
                let (category, subtype) = configs[index % configs.count]
                return Garment(name: "QA \(index)", category: category,
                    color: GarmentColor.allCases[index % (GarmentColor.allCases.count - 1)],
                    fashionAttributes: .init(subtype: subtype, formality: .smartCasual))
            }
            let engine = OutfitRecommender(wardrobe: wardrobe, expertMode: .off)
            let request = RecommendationRequest(context: Self.context, limit: 5)
            let start = ContinuousClock.now
            let result = engine.result(for: request)
            let elapsed = start.duration(to: .now).components
            let ms = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            #expect(!result.candidates.isEmpty)
            #expect(result.operations <= FashionRules.operationsLimit)
            #expect(result.candidates.allSatisfy { $0.outfit.isComplete(in: wardrobe) })
            let distinct = Set(result.candidates.map(\.coreIDs)).count
            print("CAPACITY_BENCH n=\(size) ms=\(ms) operations=\(result.operations) cores=\(distinct) outfits=\(result.candidates.count)")
        }
    }
}

extension PFIEExpertTests {
    @Test func aRelevantLastRecipeGetsBudgetAmongHundreds() throws {
        let baseline = try #require(ExpertKnowledgePack.bundled)
        let file = try #require(Bundle.main.resourceURL)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for item in try FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: nil)
            where item.lastPathComponent.hasPrefix("pfie2-") {
            try FileManager.default.copyItem(at: item, to: directory.appendingPathComponent(item.lastPathComponent))
        }
        let source: [String: String] = ["lessonID": "fixture", "imageID": "fixture",
            "sha256": String(repeating: "1", count: 64), "presentation": "fixture", "confidence": "high"]
        let keys = ["top", "bottom", "footwear"]
        var recipes: [[String: Any]] = (1...240).map { number in
            ["id": "academy-first-\(number)", "title": "Synthetic test recipe",
             "required": keys, "optional": [], "sources": [source]]
        }
        recipes.append(["id": "academy-last", "title": "Explicit classic recipe", "required": keys + ["coat"],
                        "optional": [], "style": "classic", "sources": [source]])
        let selectors: [String: [String: String]] = ["top": ["role": "top"], "bottom": ["role": "bottom"],
            "footwear": ["role": "footwear"], "coat": ["role": "outerwear"]]
        let pack: [String: Any] = ["version": 1, "selectors": selectors, "recipes": recipes,
                                    "critic": [], "actions": [], "corrections": []]
        try JSONSerialization.data(withJSONObject: pack).write(to: directory.appendingPathComponent("FashionAcademy.json"))
        let expanded = try ExpertKnowledgePack(resourceDirectory: directory)
        #expect(expanded.critic.filter { !$0.id.hasPrefix("academy-") }.count
            == baseline.critic.filter { !$0.id.hasPrefix("academy-") }.count)
        let pieces = Array(Self.wardrobe.prefix(4)).map { FashionPiece($0) }
        var context = Self.context
        context.conditions.styleDirection = .classic
        let request = RecommendationRequest(context: context, minimumQuality: 0.1)
        let result = PFIEExpertExperiment(pack: expanded).recipeCandidates(
            pieces, context: [:], request: request, taste: .empty, verifiedOntology: true,
            academyOnly: true, sampleLimit: 1
        ) { FashionTemplate.isComplete($0) }
        #expect(result.first?.recipeID == "academy-last")
        #expect(result.first?.ids.contains(Self.wardrobe[3].id) == true)
    }

    @Test func twoMidsRequireVerifiedCapacityAndPersistInOrder() throws {
        let core = Array(Self.wardrobe.prefix(3))
        var first = Garment(name: "Cardigan", category: .outerwear, fashionAttributes: .init(subtype: .cardigan))
        first.ontology = .init(typeID: "cardigan", typeSource: .userConfirmed)
        var second = Garment(name: "Sacou", category: .outerwear, fashionAttributes: .init(subtype: .blazer))
        second.ontology = .init(typeID: "blazer", typeSource: .userConfirmed)
        func outfit(_ middle: [Garment]) -> Outfit {
            let placements = zip(core, [FashionRole.top, .bottom, .footwear]).map {
                StyleLayering.Placement(garmentID: $0.0.id, role: $0.1)
            } + middle.map { StyleLayering.Placement(garmentID: $0.id, role: .midLayer) }
            return Outfit(occasion: .office, garmentIDs: placements.map(\.garmentID), layering: placements)
        }
        #expect(!outfit([first, second]).isComplete(in: core + [first, second]))
        second.ontology?.attributes["layering_capacity"] = .init(value: .level(2), source: .userConfirmed)
        let accepted = outfit([first, second])
        let reversed = outfit([second, first])
        #expect(accepted.isComplete(in: core + [first, second]))
        #expect(!reversed.isComplete(in: core + [first, second]))
        #expect(accepted.stylingIdentity != reversed.stylingIdentity)
        #expect(try JSONDecoder().decode(Outfit.self, from: JSONEncoder().encode(accepted)) == accepted)
    }
}

extension PFIEExpertTests {
    @Test func recallOnSmallWardrobeCanBeComparedWithFullEnumeration() throws {
        let categories: [(GarmentCategory, FashionSubtype)] = [(.shirts, .dressShirt), (.trousers, .tailoredTrousers), (.shoes, .loafers)]
        let palette: [GarmentColor] = [.white, .black, .navy, .beige, .brown]
        let pieces: [FashionPiece] = categories.enumerated().flatMap { categoryIndex, group -> [FashionPiece] in
            let (category, subtype) = group
            return palette.enumerated().map { colorIndex, color in
                let ordinal = categoryIndex * palette.count + colorIndex + 1
                let bytes: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(ordinal))
                let garment = Garment(id: UUID(uuid: bytes), name: color.title, category: category, color: color,
                                      fashionAttributes: .init(subtype: subtype, formality: .smartCasual))
                return FashionPiece(garment)
            }
        }
        let full = FashionSearch(pieces: pieces, wear: [], taste: .empty,
                                 request: .init(context: Self.context, limit: 5)).run()
        let bounded = FashionSearch(pieces: pieces, wear: [], taste: .empty,
                                    request: .init(context: Self.context, limit: 5, operationLimit: 80)).run()
        #expect(!full.approximate && full.operations == 125)
        #expect(bounded.approximate && bounded.operations <= 80)
        let actual = Set(bounded.candidates.map(\.id))
        let reference = Set(full.candidates.map(\.id))
        #expect(actual.count == 5 && reference.count == 5)
        print("CAPACITY_RECALL all=\(full.operations) bounded=\(bounded.operations) top5=\(actual.intersection(reference).count)/\(reference.count)")
    }
}

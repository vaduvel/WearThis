import Foundation
import Testing
@testable import WearThis

@Suite(.enabled(if: Bundle.main.url(forResource: "FashionAcademy", withExtension: "json") != nil,
                "The privately reviewed Academy asset is staged for local integration runs."))
struct FashionAcademyTests {
    private static let context = RecommendationContext(day: fashionDay("2026-03-19"), occasion: .goingOut,
                                                        conditions: .init(styleDirection: .minimalist))

    @Test func loadsAndValidatesDynamicContracts() throws {
        let directory = try #require(Bundle.main.resourceURL)
        let baseline = try ExpertKnowledgePack(resourceDirectory: directory, includeAcademy: false)
        let current = try ExpertKnowledgePack(resourceDirectory: directory)
        let academy = try #require(current.academy)
        #expect(Set(academy.critic.compactMap(\.dimension)) == Set(AcademyDimension.allCases))
        #expect(current.critic.count > baseline.critic.count && current.actions.count > baseline.actions.count)
        #expect(academy.recipes.allSatisfy { !$0.sources.isEmpty })

        let sample = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sample) }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.lastPathComponent.hasPrefix("pfie2-") || file.lastPathComponent == "FashionAcademy.json" {
            try FileManager.default.copyItem(at: file, to: sample.appendingPathComponent(file.lastPathComponent))
        }
        let legacy = sample.appendingPathComponent("pfie2-OUTFIT_CRITIC_KNOWLEDGE.json")
        var data = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: legacy)) as? [String: Any])
        var rules = try #require(data["rules"] as? [[String: Any]])
        rules.removeLast()
        data["rules"] = rules
        try JSONSerialization.data(withJSONObject: data).write(to: legacy)
        #expect(try ExpertKnowledgePack(resourceDirectory: sample).critic.count == current.critic.count - 1)
        rules.append(try #require(rules.first))
        data["rules"] = rules
        try JSONSerialization.data(withJSONObject: data).write(to: legacy)
        #expect(throws: (any Error).self) { _ = try ExpertKnowledgePack(resourceDirectory: sample) }

        _ = rules.removeLast()
        rules[0]["when"] = [["feature": "made_up", "op": "eq", "value": true]]
        data["rules"] = rules
        try JSONSerialization.data(withJSONObject: data).write(to: legacy)
        #expect(throws: (any Error).self) { _ = try ExpertKnowledgePack(resourceDirectory: sample) }
    }

    private func garment(_ subtype: FashionSubtype, _ category: GarmentCategory, _ color: GarmentColor,
                         unavailable: Bool = false, secondary: Set<GarmentColor>? = nil,
                         pattern: FashionPattern? = .solid) -> Garment {
        Garment(name: subtype.rawValue, category: category, color: color, unavailable: unavailable,
                fashionAttributes: .init(subtype: subtype, pattern: pattern, secondaryColors: secondary))
    }

    @Test func nativeGeneratorRatesRealAcademySeedsWithinItsBudget() throws {
        let pack = try #require(ExpertKnowledgePack.bundled)
        let baseline = try ExpertKnowledgePack(resourceDirectory: #require(Bundle.main.resourceURL), includeAcademy: false)
        let tee = garment(.tee, .shirts, .white)
        let jeans = garment(.jeans, .trousers, .blue)
        let shoes = garment(.sneakers, .shoes, .white)
        let blazer = garment(.blazer, .outerwear, .beige)
        let forbidden = garment(.loafers, .shoes, .brown, unavailable: true)
        let extras = [garment(.sweater, .shirts, .beige), garment(.tailoredTrousers, .trousers, .black),
                      garment(.heels, .shoes, .black), garment(.bag, .accessory, .brown)]
        let wardrobe = [tee, jeans, shoes, blazer, forbidden] + extras
        let request = RecommendationRequest(context: Self.context, requiredIDs: [tee.id], operationLimit: 160)
        let old = OutfitRecommender(wardrobe: wardrobe, expertMode: .off, expertPack: baseline, usesUnifiedStylist: false).result(for: request)
        let new = OutfitRecommender(wardrobe: wardrobe, expertMode: .off, expertPack: pack, usesUnifiedStylist: false).result(for: request)
        #expect(!new.candidates.isEmpty && old.academySeedsRated == 0 && new.academySeedsRated > 0)
        #expect(new.operations <= request.operationLimit && new.academySeedsRated <= 8)
        #expect(new.candidates.allSatisfy {
            $0.outfit.pieces.contains(tee.id) && !$0.outfit.pieces.contains(forbidden.id) && $0.outfit.isComplete(in: wardrobe)
        })
    }

    @Test func unifiedRatesAcademyFormulasAndCorrectionsWithinItsBudget() throws {
        let pack = try #require(ExpertKnowledgePack.bundled)
        let tee = garment(.tee, .shirts, .white)
        let wardrobe = [tee, garment(.jeans, .trousers, .blue), garment(.sneakers, .shoes, .white),
                        garment(.blazer, .outerwear, .beige), garment(.sweater, .shirts, .beige),
                        garment(.tailoredTrousers, .trousers, .black), garment(.heels, .shoes, .black),
                        garment(.bag, .accessory, .brown)]
        let request = RecommendationRequest(context: Self.context, requiredIDs: [tee.id], operationLimit: 160)
        let plans = try #require(pack.academy)
        #expect(plans.recipes.count == 105)
        #expect(plans.corrections.count == 25)
        let run = UnifiedStylist(inventory: wardrobe.map { FashionPiece($0) }, request: request,
                                taste: .empty, wear: [], pack: pack, bank: nil, embeddings: [:]).run()
        #expect(run.trace.academyRecipesRated > 0)
        #expect(run.trace.academyRecipeIDs.isSubset(of: Set(try #require(pack.academy).recipes.map(\.id))))
        #expect(run.result.operations <= request.operationLimit)
        #expect(run.result.candidates.allSatisfy { $0.outfit.pieces.contains(tee.id) && $0.unifiedVerdict != nil })

        let dress = garment(.casualDress, .dress, .navy)
        let shoes = garment(.loafers, .shoes, .black)
        let belt = garment(.belt, .accessory, .brown)
        let correctionRequest = RecommendationRequest(context: Self.context, requiredIDs: [dress.id, shoes.id])
        let correction = UnifiedStylist(inventory: [dress, shoes, belt].map { FashionPiece($0) },
                                       request: correctionRequest, taste: .empty, wear: [], pack: pack, bank: nil, embeddings: [:]).run()
        #expect(correction.trace.academyCorrectionIDs.contains("academy-edit-ft001-a01"))
        #expect(correction.generated.contains { $0.result.outfit.pieces == [dress.id, shoes.id, belt.id] })
    }

    @Test func absentAcademyKeepsTheUnifiedVerdictAndReportsDegradation() throws {
        let pack = try ExpertKnowledgePack(resourceDirectory: #require(Bundle.main.resourceURL), includeAcademy: false)
        let dress = garment(.tailoredDress, .dress, .navy)
        let shoes = garment(.loafers, .shoes, .black)
        let engine = OutfitRecommender(wardrobe: [dress, shoes], expertPack: pack, usesUnifiedStylist: true)
        let result = engine.result(for: .init(context: Self.context))
        #expect(result.candidates.first?.unifiedVerdict?.isEligible == true)
        #expect(result.unifiedStatus?.academyAvailable == false)
        #expect(result.unifiedStatus?.title.contains("Academy indisponibilă") == true)
    }

    @Test func unifiedRuntimeReportsCoverageForColdAndPreparedPhotoVectors() throws {
        guard UnifiedRuntime.enabled else { return }
        let pack = try #require(ExpertKnowledgePack.bundled)
        var dress = garment(.tailoredDress, .dress, .navy)
        let shoes = garment(.loafers, .shoes, .black)
        dress.photoID = UUID()
        let wardrobe = [dress, shoes]
        let request = RecommendationRequest(context: Self.context)
        let cold = OutfitRecommender(wardrobe: wardrobe, expertPack: pack).result(for: request)
        let vector = [Float(1)] + Array(repeating: Float(0), count: 767)
        let warm = OutfitRecommender(wardrobe: wardrobe, expertPack: pack, suppliedVectors: [dress.id: vector]).result(for: request)
        #expect(cold.unifiedStatus?.checkpointAvailable == true)
        #expect(cold.unifiedStatus?.analyzedPhotos == 0 && cold.unifiedStatus?.wardrobePhotos == 1)
        #expect(warm.unifiedStatus?.analyzedPhotos == 1 && warm.unifiedStatus?.wardrobePhotos == 1)
        #expect(cold.candidates.first?.unifiedVerdict?.isEligible == true)
        #expect(warm.candidates.first?.unifiedVerdict?.isEligible == true)
    }

    @Test func unifiedAdaptsOnlyAnAvailableNeutralRecipeSlot() throws {
        let pack = try #require(ExpertKnowledgePack.bundled)
        let academy = try #require(pack.academy)
        let sweater = garment(.sweater, .sweaters, .brown)
        let trousers = garment(.tailoredTrousers, .trousers, .navy)
        let sneakers = garment(.sneakers, .shoes, .gray)
        let wardrobe = [sweater, trousers, sneakers]
        let pieces = wardrobe.map { FashionPiece($0) }
        let context = RecommendationContext(day: Self.context.day, occasion: .office)
        let mapped = pieces.map(ExpertFeatureAdapter.recipePiece)
        let formula = "academy-look-ftp-e26-l01-2"
        #expect(!academy.seeds(available: pieces, mapped: mapped, context: context, intent: nil).contains { $0.0 == formula })
        let run = UnifiedStylist(inventory: pieces, request: .init(context: context), taste: .empty,
                                wear: [], pack: pack, bank: nil, embeddings: [:]).run()
        #expect(run.trace.academyRecipeIDs.contains(formula))
        #expect(run.result.candidates.first?.outfit.pieces == Set(wardrobe.map(\.id)))
        let withAccent = [sweater, garment(.tailoredTrousers, .trousers, .red), sneakers].map { FashionPiece($0) }
        #expect(!academy.seeds(available: withAccent, mapped: withAccent.map(ExpertFeatureAdapter.recipePiece),
                               context: context, intent: nil, adaptNeutralPalette: true).contains { $0.0 == formula })
    }

    @Test func criticUsesRecordedPrintColorsAndAbstainsWithUnknownColorsOrIntent() throws {
        let baseline = try ExpertKnowledgePack(resourceDirectory: #require(Bundle.main.resourceURL), includeAcademy: false)
        let expanded = try #require(ExpertKnowledgePack.bundled)
        let solid = garment(.tailoredTrousers, .trousers, .beige)
        var printed = garment(.dressShirt, .shirts, .blue, secondary: [.white], pattern: .stripes)
        let footwear = garment(.loafers, .shoes, .brown)
        var request = RecommendationRequest(context: Self.context)
        func state(_ pack: ExpertKnowledgePack) -> ExpertRuleState? {
            PFIEExpertExperiment(pack: pack).diagnostics([printed, solid, footwear].map { FashionPiece($0) },
                request: request, mode: .verifiedOntologyShadow).first { $0.id == "academy-critic-color-placement" }?.state
        }
        #expect(state(baseline) == nil)
        #expect(state(expanded) == .hit)
        printed.fashionAttributes?.secondaryColors = [.white, .beige]
        #expect(state(expanded) == .noHit)
        printed.fashionAttributes?.secondaryColors = nil
        #expect(state(expanded) == .unknown)
        printed.fashionAttributes?.secondaryColors = [.white]
        var context = request.context
        context.conditions.styleDirection = .streetwear
        request = RecommendationRequest(context: context)
        #expect(state(expanded) == .noHit)
    }

    @Test func wearInstructionsUseActualWearAndDoNotAlterCurrentOrLockedSelections() async throws {
        let wardrobe = [garment(.dressShirt, .shirts, .white), garment(.jeans, .trousers, .blue),
                        garment(.sneakers, .shoes, .white)]
        let top = wardrobe[0].id
        let base = Outfit(occasion: .goingOut, garmentIDs: wardrobe.map(\.id))
        var previous = base
        previous.setWearStyle(.init(tuck: .halfTucked), for: top)
        let wear = WearRecord(day: fashionDay("2026-02-20"), outfit: previous)
        let engine = OutfitRecommender(wardrobe: wardrobe, wear: [wear], expertMode: .off)
        let request = RecommendationRequest(context: Self.context)
        let result = await engine.guidedAlternatives(for: .init(outfit: base), request: request)
        let change = try #require(result.first { $0.source == .stylingAction(id: "academy-wear-halfTuck") })
        #expect(change.outfit.activeWearStyles[top]?.tuck == .halfTucked)
        #expect(change.outfit.pieces == base.pieces && change.id != base.stylingIdentity)
        #expect(base.activeWearStyles.isEmpty)
        let locked = await engine.guidedAlternatives(for: .init(outfit: base, keptIDs: [top]), request: request)
        #expect(!locked.contains { $0.source == .stylingAction(id: "academy-wear-halfTuck") })
        let noEvidence = await OutfitRecommender(wardrobe: wardrobe, expertMode: .off)
            .guidedAlternatives(for: .init(outfit: base), request: request)
        #expect(!noEvidence.contains { $0.source == .stylingAction(id: "academy-wear-halfTuck") })

        var explicit = base
        explicit.setWearStyle(.init(tuck: .untucked), for: top)
        let retained = await engine.guidedAlternatives(for: .init(outfit: explicit), request: request)
        #expect(!retained.contains { $0.source == .stylingAction(id: "academy-wear-halfTuck") })
    }

    @Test func refinerUsesAuthoredReplacementOnlyOnMatchingBaseAndUnlockedItem() async throws {
        let pink = garment(.tee, .shirts, .pink)
        let white = garment(.tee, .shirts, .white)
        let skirt = garment(.flowySkirt, .skirts, .red)
        let shoe = garment(.heels, .shoes, .red)
        let bag = garment(.bag, .accessory, .red)
        let wardrobe = [pink, white, skirt, shoe, bag]
        let current = Outfit(occasion: .goingOut, garmentIDs: [pink.id, skirt.id, shoe.id, bag.id])
        let request = RecommendationRequest(context: Self.context, minimumQuality: 0.1)
        let engine = OutfitRecommender(wardrobe: wardrobe, expertMode: .off)
        let options = await engine.guidedAlternatives(for: .init(outfit: current), request: request)
        #expect(options.contains { option in
            if case .refinement = option.source { return option.outfit.pieces == [white.id, skirt.id, shoe.id, bag.id] }
            return false
        })
        let legacy = try ExpertKnowledgePack(resourceDirectory: #require(Bundle.main.resourceURL), includeAcademy: false)
        let baseline = await OutfitRecommender(wardrobe: wardrobe, expertMode: .off, expertPack: legacy)
            .guidedAlternatives(for: .init(outfit: current), request: request)
        #expect(!baseline.contains { if case .refinement = $0.source { return true }; return false })
        let locked = await engine.guidedAlternatives(for: .init(outfit: current, keptIDs: [pink.id]), request: request)
        #expect(locked.allSatisfy { $0.outfit.pieces.contains(pink.id) })
    }

    @Test func seasonAndExplicitStyleFilterRecipeSeeds() throws {
        let data = Data("""
        {"id":"academy-scope","title":"Exemplu","required":[],"optional":[],
         "occasions":["office"],"seasons":["spring"],"style":"classic","sources":[]}
        """.utf8)
        let recipe = try JSONDecoder().decode(AcademyRecipe.self, from: data)
        var context = RecommendationContext(day: fashionDay("2026-03-19"), occasion: .office)
        #expect(recipe.permits(context))
        context.conditions.seasonOverride = .winter
        #expect(!recipe.permits(context))
        context.conditions.seasonOverride = .spring
        context.conditions.styleDirection = .sporty
        #expect(!recipe.permits(context))
        context.conditions.styleDirection = .classic
        #expect(recipe.permits(context))
    }
    @Test func sameDressUsesDifferentDocumentedRecipesForDifferentOccasions() throws {
        let academy = try #require(ExpertKnowledgePack.bundled?.academy)
        let garments = [garment(.tailoredDress, .dress, .black), garment(.blazer, .outerwear, .black),
                        garment(.loafers, .shoes, .brown), garment(.cardigan, .outerwear, .beige),
                        garment(.sneakers, .shoes, .white)]
        let pieces = garments.map { FashionPiece($0) }
        let mapped = pieces.map(ExpertFeatureAdapter.recipePiece)
        func selected(on occasion: Occasion) -> [(String, [FashionKnowledgeEngine.RecipeSlot])] {
            let context = RecommendationContext(day: Self.context.day, occasion: occasion)
            return academy.seeds(available: pieces, mapped: mapped, context: context, intent: nil)
                .filter { $0.0.hasPrefix("academy-look-ftp-e18-l01") }
        }
        let office = try #require(selected(on: .office).first)
        let errands = try #require(selected(on: .errands).first)
        #expect(office.0 != errands.0)
        #expect(office.1.flatMap(\.candidateIDs).contains(garments[0].id.uuidString))
        #expect(errands.1.flatMap(\.candidateIDs).contains(garments[0].id.uuidString))
        #expect(office.1.flatMap(\.candidateIDs).contains(garments[2].id.uuidString))
        #expect(errands.1.flatMap(\.candidateIDs).contains(garments[4].id.uuidString))
        #expect(selected(on: .vacation).isEmpty)
    }

    @Test func measuresBoundedNativeReplayAcrossSeasonsAndOccasions() throws {
        let baseline = try ExpertKnowledgePack(resourceDirectory: #require(Bundle.main.resourceURL), includeAcademy: false)
        let academy = try #require(ExpertKnowledgePack.bundled)
        let wardrobe = [
            garment(.tee, .shirts, .white), garment(.dressShirt, .shirts, .white),
            garment(.sweater, .sweaters, .beige), garment(.blouse, .shirts, .black),
            garment(.tailoredTrousers, .trousers, .black), garment(.tailoredTrousers, .trousers, .beige),
            garment(.jeans, .trousers, .blue), garment(.flowySkirt, .skirts, .brown),
            garment(.sneakers, .shoes, .white), garment(.loafers, .shoes, .brown),
            garment(.ankleBoots, .shoes, .brown), garment(.blazer, .outerwear, .beige),
            garment(.coat, .outerwear, .beige), garment(.bag, .accessory, .brown),
            garment(.scarf, .accessory, .brown)
        ]
        let old = OutfitRecommender(wardrobe: wardrobe, expertMode: .off, expertPack: baseline)
        let new = OutfitRecommender(wardrobe: wardrobe, expertMode: .off, expertPack: academy)
        let clock = ContinuousClock()
        var oldTimes: [Double] = [], newTimes: [Double] = []
        var changed = 0, sampled = 0, affected = 0
        func measure(_ call: () -> RecommendationResult, times: inout [Double]) -> RecommendationResult {
            let start = clock.now
            let result = call()
            let duration = start.duration(to: clock.now).components
            times.append(Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15)
            return result
        }
        for season in WearSeason.allCases {
            for occasion in [Occasion.office, .goingOut, .errands] {
                let context = RecommendationContext(day: Self.context.day, occasion: occasion,
                    conditions: .init(seasonOverride: season, strictSeason: true))
                let request = RecommendationRequest(context: context, limit: 3, operationLimit: 160)
                let before = measure({ old.result(for: request) }, times: &oldTimes)
                let after = measure({ new.result(for: request) }, times: &newTimes)
                #expect(!before.candidates.isEmpty && !after.candidates.isEmpty)
                #expect(after.operations <= request.operationLimit)
                #expect(after.candidates.allSatisfy { $0.outfit.fashionPieces(in: wardrobe).allSatisfy { $0.isSeasonal(season) } })
                if before.candidates.map(\.id) != after.candidates.map(\.id) { changed += 1 }
                if after.academySeedsRated > 0 { affected += 1 }
                sampled += after.academySeedsRated
            }
        }
        #expect(affected > 0)
        let oldMedian = oldTimes.sorted()[oldTimes.count / 2]
        let newMedian = newTimes.sorted()[newTimes.count / 2]
        print("ACADEMY_REPLAY requests=\(oldTimes.count) seeded=\(affected) seeds=\(sampled) changed_rankings=\(changed) baseline_median_ms=\(oldMedian) academy_median_ms=\(newMedian)")
    }

}

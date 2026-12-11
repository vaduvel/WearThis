import Foundation
import XCTest
@testable import WearThis

final class HolisticStylistTests: XCTestCase {
    private let context = RecommendationContext(day: fashionDay("2026-12-09"), occasion: .office)
    private func item(_ type: FashionSubtype, _ category: GarmentCategory, _ color: GarmentColor) -> Garment {
        Garment(category: category, color: color, fashionAttributes: .init(subtype: type))
    }

    func testUnifiedEvidenceUsesFullPrecisionAndSeparatesMissingValues() {
        XCTAssertEqual(UnifiedStylist.compareEvidence(0.691, 0.690), .orderedAscending)
        XCTAssertEqual(UnifiedStylist.compareEvidence(0.10, nil), .orderedAscending)
        XCTAssertEqual(UnifiedStylist.compareEvidence(nil, 0.10), .orderedDescending)
        XCTAssertEqual(UnifiedStylist.compareEvidence(nil, nil), .orderedSame)
        XCTAssertEqual(UnifiedStylist.compareEvidence(.nan, nil), .orderedSame)
    }

    func testWeatherSourceDoesNotLeakIntoAnotherDaysConditions() {
        let sample = FashionConditions(temperature: .cold, rain: true, weatherAppliedOn: context.day,
                                       weatherRainAppliedOn: context.day)
        let current = RecommendationContext(day: context.day, occasion: .office, conditions: sample)
        let past = RecommendationContext(day: context.day.adding(-1), occasion: .office, conditions: sample)
        XCTAssertEqual(current.conditions.temperatureSource, .appleWeather)
        XCTAssertEqual(past.conditions.temperatureSource, .unspecified)
        XCTAssertNil(past.conditions.currentTemperature)
        XCTAssertFalse(past.conditions.rain)
    }

    func testWinterAtEighteenDegreesCanUseAnEvidenceSupportedSeasonalException() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        var winterTop = item(.sweater, .sweaters, .navy)
        winterTop.seasons = [.winter]
        winterTop.fashionAttributes?.warmth = 3
        var summerTop = item(.blouse, .shirts, .beige)
        summerTop.seasons = [.summer]
        summerTop.fashionAttributes?.warmth = 1
        var trousers = item(.tailoredTrousers, .trousers, .black)
        trousers.fashionAttributes?.warmth = 2
        let shoes = item(.loafers, .shoes, .black)
        let wardrobe = [winterTop, summerTop, trousers, shoes]
        var conditions = FashionConditions(seasonOverride: .winter, exposure: .outdoor)
        let engine = OutfitRecommender(wardrobe: wardrobe, expertPack: pack, usesUnifiedStylist: true)
        let seasonal = try XCTUnwrap(engine.result(for: .init(context: .init(day: context.day, occasion: .office, conditions: conditions))).candidates.first)
        XCTAssertTrue(seasonal.outfit.pieces.contains(winterTop.id))
        conditions.temperatureCelsius = 18
        let adapted = try XCTUnwrap(engine.result(for: .init(context: .init(day: context.day, occasion: .office, conditions: conditions))).candidates.first)
        XCTAssertTrue(adapted.outfit.pieces.contains(summerTop.id))
        XCTAssertEqual(adapted.unifiedVerdict?.evidence.thermal.guaranteedGap, 0)
    }

    func testUnifiedSmallSearchMatchesIndependentEnumerationAndIgnoresRenaming() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let tops = [item(.blouse, .shirts, .beige), item(.tee, .shirts, .red)]
        let bottoms = [item(.tailoredTrousers, .trousers, .navy), item(.jeans, .trousers, .blue)]
        let shoes = [item(.loafers, .shoes, .black), item(.sneakers, .shoes, .white)]
        let context = RecommendationContext(day: context.day, occasion: .office, conditions: .init(exposure: .indoor))
        let request = RecommendationRequest(context: context, limit: 8)
        let wardrobe = tops + bottoms + shoes
        let combinations = tops.flatMap { top in
            bottoms.flatMap { bottom in shoes.map { shoe in [FashionPiece(top), FashionPiece(bottom), FashionPiece(shoe)] } }
        }
        let engine = UnifiedStylist(inventory: wardrobe.map { FashionPiece($0) }, request: request,
                                   taste: .empty, wear: [], pack: pack, bank: nil, embeddings: [:])
        let expected = engine.rankReviews(engine.reviewExisting(combinations)).map { $0.result.outfit.pieces }
        let actual = engine.run().result.candidates.map(\.outfit.pieces)
        XCTAssertEqual(actual, expected)
        var renamed = Array(wardrobe.reversed())
        for index in renamed.indices {
            renamed[index].name = "Articol \(index)"
            renamed[index].id = UUID()
        }
        func types(_ outfit: Outfit, in wardrobe: [Garment]) -> [String] {
            outfit.garments(in: wardrobe).compactMap { $0.fashionSubtype?.rawValue }.sorted()
        }
        let recommender = OutfitRecommender(wardrobe: renamed, expertPack: pack, usesUnifiedStylist: true)
        let best = try XCTUnwrap(recommender.result(for: request).candidates.first)
        let original = try XCTUnwrap(engine.run().result.candidates.first)
        XCTAssertEqual(types(best.outfit, in: renamed), types(original.outfit, in: wardrobe))
    }

    func testEnhancedRejectsUnknownIDsAndClosedKnitStackWithSameReview() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let sweater = item(.sweater, .sweaters, .brown)
        let second = item(.sweater, .sweaters, .beige)
        let pants = item(.tailoredTrousers, .trousers, .black)
        let shoes = item(.loafers, .shoes, .black)
        let pieces = [sweater, second, pants, shoes].map { FashionPiece($0) }
        let request = RecommendationRequest(context: context, requiredIDs: [sweater.id], minimumQuality: 0)
        let inventory = try XCTUnwrap(GeminiStylingInventory(pieces: pieces, request: request, photoURLs: [:]))
        let ids = Dictionary(uniqueKeysWithValues: inventory.byAlias.map { ($0.value.id, $0.key) })
        let base: [GeminiOutfitReply.Proposal.Placement] = [
            .init(id: try XCTUnwrap(ids[sweater.id]), role: .top, action: "open"),
            .init(id: try XCTUnwrap(ids[pants.id]), role: .bottom, action: nil),
            .init(id: try XCTUnwrap(ids[shoes.id]), role: .footwear, action: nil)
        ]
        let unknown = [base[0], base[1], .init(id: 950, role: .footwear, action: nil)]
        let stacked = base + [.init(id: try XCTUnwrap(ids[second.id]), role: .midLayer, action: nil)]
        let proposals = [unknown, stacked, base].map {
            GeminiOutfitReply.Proposal(pieces: $0, explanation: nil, compromises: nil, uncertainties: nil)
        }
        let engine = UnifiedStylist(inventory: pieces, request: request, taste: .empty, wear: [],
                                   pack: pack, bank: nil, embeddings: [:])
        let result = OutfitRecommender.rankEnhanced(proposals, inventory: inventory, engine: engine, local: [])
        XCTAssertEqual(result.map(\.result.outfit.pieces), [[sweater.id, pants.id, shoes.id]])
        XCTAssertEqual(result.first?.result.usesGemini, true)
        XCTAssertTrue(result.first?.result.outfit.activeWearStyles.isEmpty == true)
        XCTAssertFalse(inventory.input.inventory.contains(sweater.id.uuidString))
    }

    func testEnhancedRanksBothSourcesAndKeepsOnlyOneCopyOfAnOutfit() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let top = item(.dressShirt, .shirts, .white)
        let bottom = item(.tailoredTrousers, .trousers, .black)
        let indoor = item(.loafers, .shoes, .black)
        let outdoor = item(.ankleBoots, .shoes, .black)
        let pieces = [top, bottom, indoor, outdoor].map { FashionPiece($0) }
        let context = RecommendationContext(day: context.day, occasion: .office, conditions: .init(allSeasons: true, exposure: .indoor))
        let request = RecommendationRequest(context: context, limit: 3, minimumQuality: 0)
        let engine = UnifiedStylist(inventory: pieces, request: request, taste: .empty, wear: [],
                                    pack: pack, bank: nil, embeddings: [:])
        let onlyTwo = engine.rankReviews(engine.reviewExisting([[pieces[0], pieces[1], pieces[2]],
                                                                  [pieces[0], pieces[1], pieces[3]]]))
        XCTAssertEqual(onlyTwo.count, 2)
        let stronger = try XCTUnwrap(onlyTwo.first)
        let weaker = try XCTUnwrap(onlyTwo.last)
        let inventory = try XCTUnwrap(GeminiStylingInventory(pieces: pieces, request: request, photoURLs: [:]))
        let aliases = Dictionary(uniqueKeysWithValues: inventory.byAlias.map { ($0.value.id, $0.key) })
        func proposal(_ row: UnifiedStylist.Reviewed) throws -> GeminiOutfitReply.Proposal {
            try .init(pieces: row.pieces.map { .init(id: try XCTUnwrap(aliases[$0.id]), role: $0.role, action: nil) },
                      explanation: nil, compromises: nil, uncertainties: nil)
        }
        let strongerProposal = try proposal(stronger)
        let weakerProposal = try proposal(weaker)
        let localWins = OutfitRecommender.rankEnhanced([weakerProposal, weakerProposal], inventory: inventory,
                                                      engine: engine, local: [stronger])
        let cloudWins = OutfitRecommender.rankEnhanced([strongerProposal, weakerProposal], inventory: inventory,
                                                      engine: engine, local: [weaker])
        let expected = [stronger, weaker].map(\.result.outfit.pieces)
        XCTAssertEqual(localWins.map(\.result.outfit.pieces), expected)
        XCTAssertEqual(cloudWins.map(\.result.outfit.pieces), expected)
        XCTAssertFalse(try XCTUnwrap(localWins.first).result.usesGemini)
        XCTAssertTrue(try XCTUnwrap(cloudWins.first).result.usesGemini)
    }

    func testVisualComparisonCanRankALocalFinalistAndCannotPromoteAWeatherCompromise() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let top = item(.dressShirt, .shirts, .white)
        let bottom = item(.tailoredTrousers, .trousers, .black)
        let firstBoot = item(.ankleBoots, .shoes, .black)
        let secondBoot = item(.ankleBoots, .shoes, .brown)
        let pieces = [top, bottom, firstBoot, secondBoot].map { FashionPiece($0) }
        let context = RecommendationContext(day: context.day, occasion: .office, conditions: .init(allSeasons: true, exposure: .indoor))
        let request = RecommendationRequest(context: context, minimumQuality: 0)
        let engine = UnifiedStylist(inventory: pieces, request: request, taste: .empty, wear: [],
                                    pack: pack, bank: nil, embeddings: [:])
        var eligible = engine.rankReviews(engine.reviewExisting([[pieces[0], pieces[1], pieces[2]],
                                                                  [pieces[0], pieces[1], pieces[3]]]))
        XCTAssertEqual(eligible.count, 2)
        guard eligible.count == 2 else { return }
        eligible[0].result.usesGemini = true
        let reverse = eligible.reversed().map(\.result.outfit.pieces)
        let result = OutfitRecommender.applyVisualOrder(reverse, to: eligible, engine: engine)
        XCTAssertEqual(result.map(\.result.outfit.pieces), reverse)
        XCTAssertTrue(result.allSatisfy(\.result.comparedByGemini))
        XCTAssertFalse(try XCTUnwrap(result.first).result.usesGemini)
        let invalid = OutfitRecommender.applyVisualOrder([reverse[0], reverse[0]], to: eligible, engine: engine)
        XCTAssertEqual(invalid.map(\.result), eligible.map(\.result))

        let winter = RecommendationContext(day: context.day, occasion: .office,
                                           conditions: .init(seasonOverride: .winter, temperatureCelsius: -1))
        let winterRequest = RecommendationRequest(context: winter, minimumQuality: 0)
        let closed = item(.pufferJacket, .outerwear, .black)
        let exposed = item(.sandals, .shoes, .brown)
        let coldPieces = [top, bottom, firstBoot, exposed, closed].map { FashionPiece($0) }
        let winterEngine = UnifiedStylist(inventory: coldPieces, request: winterRequest, taste: .empty, wear: [],
                                          pack: pack, bank: nil, embeddings: [:])
        let winterRank = winterEngine.rankReviews(winterEngine.reviewExisting([
            [coldPieces[0], coldPieces[1], coldPieces[2], coldPieces[4]],
            [coldPieces[0], coldPieces[1], coldPieces[3], coldPieces[4]]
        ]))
        XCTAssertFalse(winterRank.contains { $0.result.outfit.pieces.contains(exposed.id) })
        let applicable = OutfitRecommender.applyVisualOrder([[top.id, bottom.id, exposed.id, closed.id],
                                                            [top.id, bottom.id, firstBoot.id, closed.id]],
                                                            to: winterRank, engine: winterEngine)
        XCTAssertEqual(applicable.map(\.result), winterRank.map(\.result))
    }

    func testUnifiedHonorsRepeatFeedbackAndPackingUsesItsVerdict() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let dress = item(.tailoredDress, .dress, .navy)
        let first = item(.loafers, .shoes, .black)
        let second = item(.loafers, .shoes, .black)
        let wardrobe = [dress, first, second]
        let request = RecommendationRequest(context: context, requiredIDs: [dress.id])
        let plain = OutfitRecommender(wardrobe: wardrobe, expertPack: pack, usesUnifiedStylist: true)
        let repeated = try XCTUnwrap(plain.result(for: request).candidates.first)
        var history = TasteHistory(enabled: true)
        let worn = wardrobe.filter { repeated.outfit.pieces.contains($0.id) }.map { FashionPiece($0) }
        history.setVote(.dislike, outfit: repeated.outfit, day: context.day, at: Date(),
                        features: TasteFeatures(pieces: worn), reason: .alreadyWorn)
        let engine = OutfitRecommender(wardrobe: wardrobe, taste: TasteSnapshot(history: history),
                                       expertPack: pack, usesUnifiedStylist: true)
        let options = engine.result(for: request).candidates
        let winner = try XCTUnwrap(options.first)
        let displaced = try XCTUnwrap(options.first { $0.id == repeated.id })
        XCTAssertNotEqual(winner.id, repeated.id)
        XCTAssertEqual(displaced.unifiedVerdict?.repeatPenalty, 0.045)
        XCTAssertEqual(winner.compareStyle(to: displaced), .orderedAscending)
        let packing = FashionPacking.plan(.init(days: [context], lockedByDay: [context.day: [dress.id]]), with: engine)
        XCTAssertEqual(packing.outfits[context.day]?.outfit.pieces, winner.outfit.pieces)
    }

    func testUnifiedAllSeasonsLeavesTheRetrievalSeasonUnspecified() {
        var requestContext = context
        requestContext.conditions.allSeasons = true
        XCTAssertEqual(Array(UnifiedRetrieval.contextVector(requestContext).prefix(WearSeason.allCases.count)),
                       Array(repeating: Float(0), count: WearSeason.allCases.count))
    }

    func testUnifiedReviewsClosedKnitOverClosedKnitBeforeUsingItAsAnExtraLayer() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let first = item(.sweater, .sweaters, .brown)
        var second = item(.sweater, .sweaters, .gray)
        let trousers = item(.tailoredTrousers, .trousers, .black)
        let shoes = item(.loafers, .shoes, .black)
        let coat = item(.coat, .outerwear, .gray)
        let office = RecommendationContext(day: context.day, occasion: .office, conditions: .init(seasonOverride: .winter))
        let outfit = Outfit(occasion: .office, garmentIDs: [first.id, second.id, trousers.id, shoes.id], layering: [
            .init(garmentID: first.id, role: .top), .init(garmentID: second.id, role: .midLayer),
            .init(garmentID: trousers.id, role: .bottom), .init(garmentID: shoes.id, role: .footwear)
        ])
        let engine = OutfitRecommender(wardrobe: [first, second, trousers, shoes, coat], expertPack: pack, usesUnifiedStylist: true)
        let alternatives = engine.result(for: .init(context: office, requiredIDs: [first.id]))
        let chosen = try XCTUnwrap(alternatives.candidates.first)
        XCTAssertTrue(chosen.outfit.pieces.contains(coat.id))
        XCTAssertFalse(alternatives.candidates.contains { $0.outfit.pieces.contains(second.id) })
        XCTAssertEqual(engine.contextualIssue(for: .init(outfit: outfit), in: office), .layerFitUnconfirmed(.pulloverOverPullover))
        XCTAssertEqual(engine.result(for: .init(context: office, requiredIDs: [first.id, second.id])).issue,
                       .layerFitUnconfirmed(.pulloverOverPullover))
        second.ontology = .init(typeID: "sweater", typeSource: .userConfirmed,
                               attributes: ["layering_capacity": .init(value: .level(2), source: .userConfirmed)])
        let confirmed = OutfitRecommender(wardrobe: [first, second, trousers, shoes], expertPack: pack, usesUnifiedStylist: true)
        XCTAssertNil(confirmed.contextualIssue(for: .init(outfit: outfit), in: office))
    }

    func testUnifiedWinterOfficeUsesClosedFootwearAndSkipsUnverifiedPullover() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let jumpsuit = item(.jumpsuit, .dress, .beige)
        let sweater = item(.sweater, .sweaters, .brown)
        let shirt = item(.dressShirt, .shirts, .navy)
        let trousers = item(.tailoredTrousers, .trousers, .navy)
        var coat = item(.coat, .outerwear, .black)
        coat.fashionAttributes?.warmth = 3
        var flats = item(.balletFlats, .shoes, .brown)
        flats.seasons = [.spring, .summer, .autumn]
        flats.fashionAttributes?.warmth = 0
        var sneakers = item(.sneakers, .shoes, .gray)
        sneakers.fashionAttributes?.warmth = 0

        var pinkSneakers = item(.sneakers, .shoes, .pink)
        pinkSneakers.fashionAttributes?.warmth = 0
        let garments = [jumpsuit, sweater, shirt, trousers, coat, flats, sneakers, pinkSneakers]
        let office = RecommendationContext(day: context.day, occasion: .office, conditions: .init(seasonOverride: .winter))
        let engine = OutfitRecommender(wardrobe: garments, expertPack: pack, usesUnifiedStylist: true)
        let result = engine.result(for: .init(context: office))
        let first = try XCTUnwrap(result.candidates.first)
        XCTAssertTrue(first.outfit.pieces.contains(sneakers.id))
        XCTAssertTrue(first.outfit.pieces.contains(coat.id))
        XCTAssertTrue(first.limited)
        XCTAssertFalse(first.reasons.contains(.seasonal(.winter)))
        XCTAssertFalse(result.candidates.contains { $0.outfit.pieces.contains(flats.id) })
        XCTAssertFalse(result.candidates.contains { $0.outfit.pieces.isSuperset(of: [jumpsuit.id, sweater.id]) })

        let outfit = Outfit(occasion: .office, garmentIDs: [jumpsuit.id, sweater.id, coat.id, flats.id],
                            layering: [.init(garmentID: jumpsuit.id, role: .onePiece),
                                       .init(garmentID: sweater.id, role: .midLayer),
                                       .init(garmentID: coat.id, role: .outerwear),
                                       .init(garmentID: flats.id, role: .footwear)])
        let existing = try XCTUnwrap(engine.unifiedAssessment(of: outfit, context: office))
        XCTAssertTrue(existing.limited)
        XCTAssertTrue(existing.reasons.contains(.includesOtherSeason))
        XCTAssertTrue(existing.unifiedVerdict?.evidence.conflicts.contains("jumpsuitPulloverFit") == true)
        let repaired = try XCTUnwrap(engine.repair(.init(outfit: outfit, keptIDs: [coat.id]), context: office))
        XCTAssertTrue(repaired.outfit.pieces.contains(coat.id))
        XCTAssertFalse(repaired.outfit.pieces.contains(flats.id))
        XCTAssertFalse(repaired.outfit.pieces.isSuperset(of: [jumpsuit.id, sweater.id]))

        var boots = item(.ankleBoots, .shoes, .black)
        boots.fashionAttributes?.warmth = 2
        let populated = OutfitRecommender(wardrobe: garments + [boots], expertPack: pack, usesUnifiedStylist: true)
        let replaced = populated.replacements(for: sneakers.id, in: .init(outfit: first.outfit), context: office)
        XCTAssertEqual(replaced.first?.id, boots.id)
        XCTAssertFalse(replaced.contains { $0.id == flats.id })
    }

    func testUnifiedFreezingCommuteAndPurchaseUseTheSameFootwearRequirement() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let taxonomy = try XCTUnwrap(CanonicalGarmentTaxonomy.shared)
        var shirt = item(.dressShirt, .shirts, .white)
        shirt.fashionAttributes?.warmth = 1
        var trousers = item(.tailoredTrousers, .trousers, .navy)
        trousers.fashionAttributes?.warmth = 1
        var coat = item(.coat, .outerwear, .gray)
        coat.fashionAttributes?.warmth = 3
        let flats = item(.balletFlats, .shoes, .brown)
        var sneakers = item(.sneakers, .shoes, .gray)
        sneakers.fashionAttributes?.warmth = 0
        sneakers.attributeProvenance = [.warmth: .init(source: .userConfirmed, updatedAt: Date(),
            original: .init(value: "0", source: .ruleInference, photoRevision: UUID(), modelVersion: nil))]
        XCTAssertNil(FashionPiece(sneakers).intelligence.verifiedWarmth)
        let wardrobe = [shirt, trousers, coat, flats, sneakers]
        var office = context
        office.conditions = .init(seasonOverride: .winter, exposure: .mixed, strictSeason: false, temperatureCelsius: -1)
        let engine = OutfitRecommender(wardrobe: wardrobe, expertPack: pack, usesUnifiedStylist: true)
        let result = engine.result(for: .init(context: office))
        XCTAssertTrue(result.candidates.isEmpty)
        let issue = try XCTUnwrap(result.issue)
        XCTAssertEqual(issue, .weatherFootwear(unknown: true))
        let locked = engine.result(for: .init(context: office, requiredIDs: [flats.id]))
        guard case .lockedContextConflict = locked.issue else { return XCTFail("Expected a reason for the locked piece") }
        let oldOutfit = Outfit(occasion: .office, garmentIDs: [shirt.id, trousers.id, sneakers.id, coat.id])
        XCTAssertEqual(engine.contextualIssue(for: .init(outfit: oldOutfit), in: office), issue)

        var boots = item(.ankleBoots, .shoes, .black)
        XCTAssertTrue(boots.setCanonicalType("ankle_boots", registry: taxonomy))
        let gap = ContextualWardrobeGap(issue: issue, context: office, requiredIDs: [])
        let photoOnly = FashionToolbox.assess(boots, palette: [], in: engine, on: office.day, gap: gap)
        XCTAssertEqual(photoOnly.resolvesGap, false)
        boots.ontology?.attributes["warmth"] = .init(value: .level(2), source: .userConfirmed)
        boots.ontology?.attributes["coverage"] = .init(value: .level(2), source: .userConfirmed)
        let reviewed = FashionToolbox.assess(boots, palette: [], in: engine, on: office.day, gap: gap)
        XCTAssertEqual(reviewed.resolvesGap, true)
        let updated = OutfitRecommender(wardrobe: wardrobe + [boots], expertPack: pack, usesUnifiedStylist: true)
        let best = try XCTUnwrap(updated.result(for: .init(context: office)).candidates.first)
        XCTAssertTrue(best.outfit.pieces.contains(boots.id))
        XCTAssertTrue(best.outfit.pieces.contains(coat.id))
        XCTAssertNil(updated.contextualIssue(for: .init(outfit: best.outfit), in: office))
    }

    func testUnifiedCoolOutdoorExcludesSandalsButIndoorStillAllowsThem() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let dress = item(.casualDress, .dress, .beige)
        let sandals = item(.sandals, .shoes, .brown)
        let shoes = item(.loafers, .shoes, .black)
        let engine = OutfitRecommender(wardrobe: [dress, sandals, shoes], expertPack: pack, usesUnifiedStylist: true)
        let outside = RecommendationContext(day: context.day, occasion: .goingOut,
                                            conditions: .init(allSeasons: true, exposure: .outdoor, temperatureCelsius: 12))
        let options = engine.result(for: .init(context: outside)).candidates
        XCTAssertEqual(options.first?.outfit.pieces, [dress.id, shoes.id])
        XCTAssertFalse(options.contains { $0.outfit.pieces.contains(sandals.id) })
        let sparse = OutfitRecommender(wardrobe: [dress, sandals], expertPack: pack, usesUnifiedStylist: true)
        XCTAssertEqual(sparse.result(for: .init(context: outside)).issue, .weatherOrActivityConflict)
        var indoors = outside
        indoors.conditions.exposure = .indoor
        indoors.conditions.temperatureCelsius = 21
        let indoorOptions = engine.result(for: .init(context: indoors)).candidates
        XCTAssertTrue(indoorOptions.contains { $0.outfit.pieces.contains(sandals.id) })
    }

    func testUnifiedCoherenceDescribesTheCoreAndCannotBeEarnedByAnExtraLayer() throws {
        let sweater = FashionPiece(item(.sweater, .sweaters, .brown)).withRole(.midLayer)
        let coat = FashionPiece(item(.coat, .outerwear, .black))
        let dress = FashionPiece(Garment(category: .dress, color: .beige))
        let shoes = FashionPiece(Garment(category: .shoes, color: .brown))
        let outfit = [dress, shoes, sweater, coat]
        let quality = FashionScoring.quality(outfit, context: context)
        XCTAssertNotNil(quality.complementarity.score)
        XCTAssertNil(quality.complementarity.coreCoherence)
    }

    func testUnifiedManualReviewUsesTheSameSeasonAndLayerEvidence() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let dress = item(.casualDress, .dress, .navy)
        var flats = item(.balletFlats, .shoes, .brown)
        flats.seasons = [.summer]
        let boots = item(.boots, .shoes, .black)
        var office = context
        office.conditions.strictSeason = true
        let engine = OutfitRecommender(wardrobe: [dress, flats, boots], expertPack: pack, usesUnifiedStylist: true)
        let winning = try XCTUnwrap(engine.result(for: .init(context: office)).candidates.first)
        XCTAssertEqual(winning.reasons, engine.explain(winning.outfit, context: office))
        let fromArchive = Outfit(occasion: .office, garmentIDs: [dress.id, flats.id])
        let oldReview = try XCTUnwrap(engine.unifiedAssessment(of: fromArchive, context: office))
        XCTAssertTrue(oldReview.limited)
        XCTAssertTrue(oldReview.reasons.contains(.includesOtherSeason))
        XCTAssertTrue(oldReview.unifiedVerdict?.evidence.conflicts.contains("strictSeason") == true)
        XCTAssertFalse(winning.outfit.pieces.contains(flats.id))
    }

    func testUnifiedThermalEvidenceReconcilesConfirmedFactsAcrossLayers() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        var top = item(.tee, .shirts, .white)
        top.fashionAttributes?.warmth = 1
        var trousers = item(.jeans, .trousers, .gray)
        trousers.fashionAttributes?.warmth = 1
        var jacket = item(.coat, .outerwear, .gray)
        jacket.fashionAttributes?.warmth = 1
        let shoes = item(.boots, .shoes, .black)
        var cold = context
        cold.conditions.exposure = .outdoor
        cold.conditions.temperatureCelsius = 3
        func assess(_ wardrobe: [Garment]) throws -> UnifiedStylist.Evidence {
            let inventory = wardrobe.map { FashionPiece($0) }
            let engine = UnifiedStylist(inventory: inventory, request: .init(context: cold), taste: .empty, wear: [],
                                        pack: pack, bank: nil, embeddings: [:])
            return try XCTUnwrap(engine.reviewExisting([inventory]).first?.evidence)
        }
        let light = try assess([top, trousers, shoes, jacket])
        XCTAssertEqual(light.thermal.guaranteedGap, 2)
        XCTAssertEqual(light.thermal.fit, 0.5)
        jacket.fashionAttributes?.warmth = 3
        let ready = try assess([top, trousers, shoes, jacket])
        XCTAssertEqual(ready.thermal.fit, 1)
        trousers.fashionAttributes?.warmth = nil
        let partial = try assess([top, trousers, shoes, jacket])
        XCTAssertNil(partial.thermal.fit)
        XCTAssertTrue(partial.unknown.contains("thermalProperties"))
        trousers.fashionAttributes?.warmth = 1
        jacket.fashionAttributes?.warmth = nil
        jacket.ontology = .init(typeID: "trench_coat", typeSource: .userConfirmed,
                                attributes: ["warmth": .init(value: .level(3), source: .userConfirmed)])
        XCTAssertEqual(try assess([top, trousers, shoes, jacket]).thermal.fit, 1)
        jacket.fashionAttributes?.warmth = 0
        XCTAssertNil(try assess([top, trousers, shoes, jacket]).thermal.fit)
    }

    func testUnifiedSpecializedPathsUseSameContextualSelection() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let evening = item(.eveningDress, .dress, .black)
        let business = item(.tailoredDress, .dress, .navy)
        let old = item(.tailoredDress, .dress, .beige)
        let shoes = item(.heels, .shoes, .black)
        let recommender = OutfitRecommender(wardrobe: [evening, business, shoes], expertPack: pack, usesUnifiedStylist: true)
        var office = context
        office.conditions.dressCode = .businessFormal
        office.conditions.strictDressCode = true
        let request = RecommendationRequest(context: office, requiredIDs: [shoes.id], mode: .calendar)
        let expected = Set([business.id, shoes.id])
        XCTAssertEqual(recommender.result(for: request).candidates.first?.outfit.pieces, expected)
        let invalid = OutfitSelection(outfit: .init(occasion: .office, garmentIDs: [old.id, shoes.id]), keptIDs: [shoes.id])
        XCTAssertEqual(recommender.repair(invalid, context: office)?.outfit.pieces, expected)
        let editor = OutfitRecommender(wardrobe: [old, evening, business, shoes], expertPack: pack, usesUnifiedStylist: true)
        XCTAssertEqual(editor.replacements(for: old.id, in: invalid, context: office).first?.id, business.id)
        XCTAssertTrue(editor.replacements(for: shoes.id, in: invalid, context: office).isEmpty)
    }

    func testUnifiedSelectionDistinguishesOfficeFromEveningAtSimilarFormality() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let evening = item(.eveningDress, .dress, .black)
        let business = item(.tailoredDress, .dress, .navy)
        let shoes = item(.heels, .shoes, .black)
        var office = context
        office.conditions.dressCode = .businessFormal
        office.conditions.strictDressCode = true
        let inventory = [evening, business, shoes].map { FashionPiece($0) }
        let request = RecommendationRequest(context: office, requiredIDs: [shoes.id])
        let run = UnifiedStylist(inventory: inventory, request: request, taste: .empty, wear: [],
                                pack: pack, bank: nil, embeddings: [:]).run()
        XCTAssertTrue(run.generated.contains { $0.result.outfit.pieces == [evening.id, shoes.id] && $0.severity == 0 })
        XCTAssertEqual(run.result.candidates.first?.outfit.pieces, [business.id, shoes.id])
        XCTAssertTrue(run.result.candidates.contains { $0.outfit.pieces == [evening.id, shoes.id] })
    }

    func testUnifiedSelectionPreservesConfirmedRainProtectionAndExcludesKnownConflict() throws {
        let pack = try XCTUnwrap(ExpertKnowledgePack.bundled)
        let dress = item(.casualDress, .dress, .black)
        var jacket = item(.rainShell, .outerwear, .gray)
        jacket.fashionAttributes?.rainSuitable = true
        var protected = item(.boots, .shoes, .brown)
        protected.fashionAttributes?.rainSuitable = true
        let unknown = item(.ankleBoots, .shoes, .black)
        var unsuitable = item(.loafers, .shoes, .black)
        unsuitable.fashionAttributes?.rainSuitable = false
        var rainy = RecommendationContext(day: context.day, occasion: .errands)
        rainy.conditions.rain = true
        rainy.conditions.exposure = .outdoor
        let request = RecommendationRequest(context: rainy, requiredIDs: [dress.id])
        let inventory = [dress, jacket, protected, unknown, unsuitable].map { FashionPiece($0) }
        let run = UnifiedStylist(inventory: inventory, request: request, taste: .empty, wear: [],
                                pack: pack, bank: nil, embeddings: [:]).run()
        XCTAssertEqual(run.result.candidates.first?.outfit.pieces, [dress.id, jacket.id, protected.id])
        XCTAssertTrue(run.result.candidates.contains { $0.outfit.pieces.contains(unknown.id) })
        XCTAssertFalse(run.result.candidates.contains { $0.outfit.pieces.contains(unsuitable.id) })
    }

    func testWearStyleReferenceDoesNotExcludeOnlyFeasibleOutfit() throws {
        let blouse = item(.blouse, .shirts, .white)
        let pants = item(.tailoredTrousers, .trousers, .gray)
        let shoes = item(.loafers, .shoes, .black)
        let wardrobe = [blouse, pants, shoes]
        var prior = Outfit(occasion: .office, garmentIDs: wardrobe.map(\.id))
        prior.setWearStyle(.init(tuck: .halfTucked), for: blouse.id)
        let request = RecommendationRequest(context: context, requiredIDs: prior.pieces,
                                            wearStyleReference: prior)
        for arm in StylistArm.allCases {
            let engine = OutfitRecommender(wardrobe: wardrobe, stylistArm: arm, usesUnifiedStylist: false)
            let result = try XCTUnwrap(engine.result(for: request).candidates.first)
            XCTAssertEqual(result.outfit.activeWearStyles, prior.activeWearStyles)
            XCTAssertEqual(result.outfit.pieces, prior.pieces)
            XCTAssertEqual(engine.repair(.init(outfit: prior, keptIDs: prior.pieces), context: context)?.outfit.activeWearStyles, prior.activeWearStyles)
        }
        var empty = request
        empty.wearStyleReference = nil
        XCTAssertNotEqual(empty.fingerprint(revision: 0), request.fingerprint(revision: 0))
    }

    func testExplicitStyleDirectionReachesCommonScoringAndFingerprint() throws {
        var top = item(.blouse, .shirts, .white)
        top.fashionAttributes?.styles = [.classic]
        let piece = FashionPiece(top)
        var classic = context
        classic.conditions.styleDirection = .classic
        var sporty = context
        sporty.conditions.styleDirection = .sporty
        XCTAssertGreaterThan(try XCTUnwrap(FashionScoring.directionAffinity([piece], context: classic)),
                             try XCTUnwrap(FashionScoring.directionAffinity([piece], context: sporty)))
        XCTAssertGreaterThan(FashionScoring.quality([piece], context: classic).style,
                             FashionScoring.quality([piece], context: sporty).style)
        XCTAssertNil(FashionScoring.directionAffinity([piece], context: context))
        XCTAssertNotEqual(RecommendationRequest(context: classic).fingerprint(revision: 0),
                          RecommendationRequest(context: sporty).fingerprint(revision: 0))
    }


    func testOptionalSearchUsesRemainingBudgetBeyondFirstFourPieces() throws {
        let blouse = item(.blouse, .shirts, .white)
        let trousers = item(.tailoredTrousers, .trousers, .gray)
        let shoes = item(.loafers, .shoes, .black)
        let base = [blouse, trousers, shoes]
        let layers = (0..<6).map { _ in item(.blazer, .outerwear, .gray) }
        let pieces = (base + layers).map { FashionPiece($0) }
        var conditions = context
        conditions.conditions.allSeasons = true
        let request = RecommendationRequest(context: conditions, requiredIDs: Set(base.map(\.id)))
        var observed = Set<UUID>()
        let result = FashionSearch(pieces: pieces, wear: [], taste: .empty, request: request,
                                  observeInsertion: { _, id, _, _, _ in observed.insert(id) }).run()
        XCTAssertTrue(Set(layers.map(\.id)).isSubset(of: observed))
        XCTAssertLessThanOrEqual(result.operations, request.operationLimit)
        XCTAssertFalse(result.candidates.isEmpty)
        XCTAssertTrue(result.candidates.allSatisfy { request.requiredIDs.isSubset(of: $0.outfit.pieces) })
    }

    func testWinterKnitConflictAndLockException() throws {
        let sweater = item(.sweater, .sweaters, .beige), knit = item(.cardigan, .outerwear, .pink)
        let bottoms = item(.wideLegTrousers, .trousers, .gray), shoe = item(.sneakers, .shoes, .pink)
        let coat = item(.coat, .outerwear, .gray)
        let closet = [sweater, knit, coat, bottoms, shoe]
        let engine = OutfitRecommender(wardrobe: closet, stylistArm: .full, usesUnifiedStylist: false)
        let request = RecommendationRequest(context: context, requiredIDs: [sweater.id, bottoms.id])
        let first = try XCTUnwrap(engine.result(for: request).candidates.first)
        XCTAssertFalse(first.outfit.pieces.contains(knit.id))
        XCTAssertTrue(first.outfit.pieces.isSubset(of: Set(closet.map(\.id))))
        XCTAssertTrue(first.outfit.pieces.contains(shoe.id))
        var locked = request
        locked.requiredIDs = Set(closet.map(\.id))
        let fixed = try XCTUnwrap(engine.result(for: locked).candidates.first)
        XCTAssertEqual(fixed.outfit.pieces, locked.requiredIDs)
        XCTAssertTrue(fixed.limited)
        XCTAssertTrue(fixed.reasons.contains { $0.title.contains("cardiganul") })
    }

    func testColdExposureAndDifferentFootwearDirections() throws {
        let sweater = item(.sweater, .sweaters, .beige), knit = item(.cardigan, .outerwear, .pink)
        let trousers = item(.tailoredTrousers, .trousers, .gray)
        let loafer = item(.loafers, .shoes, .black), runner = item(.sneakers, .shoes, .pink)
        let closet = [sweater, knit, trousers, runner, loafer]
        let engine = OutfitRecommender(wardrobe: closet, stylistArm: .full, usesUnifiedStylist: false)
        var req = RecommendationRequest(context: context, requiredIDs: [sweater.id, trousers.id])
        XCTAssertTrue(try XCTUnwrap(engine.result(for: req).candidates.first).outfit.pieces.contains(loafer.id))
        req.requiredIDs.insert(runner.id)
        XCTAssertTrue(try XCTUnwrap(engine.result(for: req).candidates.first).outfit.pieces.contains(runner.id))
        var outside = context
        outside.conditions.temperatureCelsius = -4
        outside.conditions.exposure = .outdoor
        let cold = engine.result(for: .init(context: outside, requiredIDs: [sweater.id, trousers.id, knit.id]))
        XCTAssertFalse(try XCTUnwrap(cold.stylistTrace).topFindings.contains("duplicateKnit"))
        let strict = engine.result(for: .init(context: context, requiredIDs: [runner.id], excludedIDs: [runner.id]))
        XCTAssertEqual(strict.issue, .lockedItemUnavailable)
    }

    func testOrdinaryRecommendationsAreDeterministicAcrossArmsAndExcludeShown() throws {
        let closet = fashionFixture()
        let req = RecommendationRequest(context: context, requiredIDs: [closet[2].id])
        for arm in StylistArm.allCases {
            let engine = OutfitRecommender(wardrobe: closet, stylistArm: arm, usesUnifiedStylist: false)
            let first = engine.result(for: req)
            let ids = try XCTUnwrap(first.candidates.first).outfit.pieces
            XCTAssertEqual(ids, engine.result(for: req).candidates.first?.outfit.pieces)
            XCTAssertTrue(req.requiredIDs.isSubset(of: ids))
            var next = req
            next.shown.insert(ids)
            XCTAssertFalse(engine.result(for: next).candidates.contains { $0.outfit.pieces == ids })
        }
    }

    func testRefinerPreselectionUsesActualBaseAndNotUUIDPrefix() throws {
        let blouse = item(.blouse, .shirts, .white)
        let pants = item(.tailoredTrousers, .trousers, .gray)
        let base = [FashionPiece(blouse), FashionPiece(pants)]
        var distractors = (1...6).map { _ in item(.sneakers, .shoes, .pink) }
        var best = item(.loafers, .shoes, .black)
        for index in distractors.indices {
            distractors[index].id = try XCTUnwrap(UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1)))
        }
        best.id = try XCTUnwrap(UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"))
        var strict = context
        strict.conditions.dressCode = .businessFormal
        strict.conditions.strictDressCode = true
        let options = HolisticStylist.rankedEditOptions((distractors + [best]).map { FashionPiece($0) },
                                                        base: base, context: strict, limit: 5)
        XCTAssertTrue(options.contains { $0.id == best.id })
        XCTAssertLessThanOrEqual(options.count, 5)
        XCTAssertEqual(options.map(\.id), HolisticStylist.rankedEditOptions(([best] + distractors).map { FashionPiece($0) },
            base: base, context: strict, limit: 5).map(\.id))
    }

    func testReplacementCannotRetainUnavailableCompanion() {
        let top = item(.blouse, .shirts, .white)
        var pants = item(.tailoredTrousers, .trousers, .gray)
        pants.unavailable = true
        let shoes = item(.loafers, .shoes, .black)
        let alternate = item(.loafers, .shoes, .brown)
        let engine = OutfitRecommender(wardrobe: [top, pants, shoes, alternate], stylistArm: .full, usesUnifiedStylist: false)
        let outfit = Outfit(occasion: .office, garmentIDs: [top.id, pants.id, shoes.id])
        XCTAssertTrue(engine.replacements(for: shoes.id, in: OutfitSelection(outfit: outfit), context: context).isEmpty)
    }

    func testRedCardiganWhiteBlouseAndBlazerAreDistinctLayerRoles() throws {
        let blouse = item(.blouse, .shirts, .white), red = item(.cardigan, .sweaters, .red)
        let jacket = item(.blazer, .outerwear, .gray), pants = item(.wideLegTrousers, .trousers, .gray)
        let shoe = item(.sneakers, .shoes, .gray)
        let engine = OutfitRecommender(wardrobe: [blouse, red, jacket, pants, shoe], stylistArm: .full, usesUnifiedStylist: false)
        let row = try XCTUnwrap(engine.result(for: .init(context: context, requiredIDs: [red.id])).candidates.first)
        XCTAssertTrue(row.outfit.pieces.contains(red.id))
        XCTAssertFalse(row.outfit.pieces.contains(jacket.id))
        XCTAssertEqual(engine.result(for: .init(context: context, requiredIDs: [jacket.id, red.id])).issue, .invalidLockCombination)
    }
}

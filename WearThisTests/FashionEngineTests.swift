import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import WearThis

func fashionDay(_ date: String, zone: String = "Europe/Bucharest") -> CalendarDay {
    let instant = ISO8601DateFormatter().date(from: "\(date)T12:00:00Z")!
    return CalendarDay(instant, timeZone: TimeZone(identifier: zone)!)
}

func fashionFixture() -> [Garment] {
    [
        Garment(name: "Cămașă albă", category: .shirts, color: .white, seasons: [.spring, .summer]),
        Garment(name: "Pulover", category: .sweaters, color: .navy, seasons: [.autumn, .winter]),
        Garment(name: "Pantaloni de costum", category: .trousers, color: .gray),
        Garment(name: "Mocasini", category: .shoes, color: .brown),
        Garment(name: "Rochie", category: .dress, color: .black, seasons: [.summer]),
        Garment(name: "Sacou", category: .outerwear, color: .navy),
        Garment(name: "Palton", category: .outerwear, color: .beige),
        Garment(name: "Geantă", category: .accessory, color: .brown),
        Garment(name: "Curea", category: .accessory, color: .brown),
    ]
}

struct FashionEngineTests {

    @Test func yellowTaxonomyDecodesEveryLegacyColorAndRoundTripsPrimaryAndAccents() throws {
        let legacy = ["black", "white", "gray", "beige", "navy", "brown", "blue", "green", "red", "pink", "other"]
        let original = try JSONEncoder().encode(legacy)
        let decoded = try JSONDecoder().decode([GarmentColor].self, from: original)
        #expect(decoded.map(\.rawValue) == legacy)
        #expect(Set(GarmentColor.allCases.map(\.rawValue)) == Set(legacy + ["yellow"]))
        let garment = Garment(category: .shirts, color: .yellow,
                              fashionAttributes: .init(secondaryColors: [.blue]))
        let accent = Garment(category: .skirts, color: .navy,
                             fashionAttributes: .init(secondaryColors: [.yellow]))
        let restored = try JSONDecoder().decode([Garment].self, from: JSONEncoder().encode([garment, accent]))
        #expect(restored == [garment, accent])
        #expect(GarmentColor.yellow.title == "Galben")
        #expect(!GarmentColor.yellow.isNeutral)
        #expect(GarmentDisplayName.make(category: .shirts, subtype: .tee, color: .yellow) == "Tricou galben")
        #expect(GarmentDisplayName.make(category: .shirts, subtype: .blouse, color: .yellow) == "Bluză galbenă")
        #expect(GarmentDisplayName.make(category: .trousers, subtype: .jeans, color: .yellow) == "Blugi galbeni")
        #expect(GarmentDisplayName.make(category: .shoes, subtype: .sandals, color: .yellow) == "Sandale galbene")
    }

    @Test func measuredYellowIsNarrowAndCanBeARealAccentWithoutChangingNeutralTreatment() {
        let yellow = FashionSwatch(rgb: 0xE0B82D, fraction: 0.22)
        let secondShade = FashionSwatch(rgb: 0xFFE44E, fraction: 0.10)
        let navy = FashionSwatch(rgb: 0x243650, fraction: 0.68)
        #expect(yellow.color == .yellow && secondShade.color == .yellow)
        let coverage = FashionColor.labelCoverage([navy, yellow, secondShade])
        #expect(coverage.map(\.color) == [.navy, .yellow])
        #expect(FashionColor.photoColors(from: [navy, yellow, secondShade], estimated: false)?.secondary == [.yellow])
        #expect(FashionColor.photoColors(from: [navy, yellow, secondShade], estimated: true)?.secondary == [])
        #expect(FashionColor.photoColors(from: [yellow], estimated: true)?.primary == .yellow)
        #expect(FashionColor.label(FashionLab(rgb: 0xCFB898)) == .beige)
        #expect(FashionColor.label(FashionLab(rgb: 0x705038)) == .brown)
        #expect(FashionColor.label(FashionLab(rgb: 0x777777)) == .gray)
        #expect(FashionColor.label(FashionLab(rgb: 0x788A2D)) == .green)
        #expect(FashionColor.label(FashionLab(rgb: 0xF9A41A)) != .yellow)
        #expect(FashionColor.baselineLabel(yellow.lab) == .beige)
        #expect(FashionColor.labeled(.yellow).first?.color == .yellow)
        #expect(FashionColor.labeled(.blue, secondaryColors: [.yellow, .other]).map(\.color) == [.blue, .yellow])
        let harmony = FashionColor.outfitHarmony(FashionColor.labeled(.yellow), FashionColor.labeled(.navy), accent: false)
        #expect(harmony.map { $0.isFinite && (0...1).contains($0) } == true)
    }

    @Test func experimentalColorPolicyPreservesMutedColorsWithoutChangingBaseline() {
        let mutedBlue = FashionLab(rgb: 0x60767F)
        let warmBeige = FashionLab(rgb: 0x978D80)
        let softWhite = FashionLab(rgb: 0xD4D0C6)
        let darkLeather = FashionLab(rgb: 0x1E1A16)
        let gray = FashionLab(rgb: 0x777777)
        #expect(FashionColor.baselineLabel(mutedBlue) == .gray)
        #expect(FashionColor.baselineLabel(warmBeige) == .gray)
        #expect(FashionColor.candidateLabel(mutedBlue) == .blue)
        #expect(FashionColor.candidateLabel(warmBeige) == .beige)
        #expect(FashionColor.candidateLabel(softWhite) == .white)
        #expect(FashionColor.candidateLabel(darkLeather) == .black)
        #expect(FashionColor.candidateLabel(gray) == .gray)
        #expect(FashionColor.candidateLabel(FashionLab(rgb: 0xB93639)) == .red)
        #expect(FashionColor.label(gray) == .gray)
        if !FashionCLIPInput.isLabBuild {
            #expect(FashionCLIPInput.prototypeVersion == 2)
            #expect(FashionCLIPInput.labColorPolicy == .baseline)
            #expect(!FashionCLIPInput.experimentalPairPreviewEnabled)
            #expect(FashionColor.label(mutedBlue) == .gray)
        }
    }



    @Test func separatedPrimaryKeepsMeasurableAccentsAndIgnoresMinorityShadows() {
        let palette = [
            FashionSwatch(rgb: 0x60767F, fraction: 0.60, color: .gray),
            FashionSwatch(rgb: 0x677280, fraction: 0.14, color: .gray),
            FashionSwatch(rgb: 0xD64240, fraction: 0.20, color: .red),
            FashionSwatch(rgb: 0x1A1A1A, fraction: 0.06, color: .black)
        ]
        let baseline = FashionColor.photoColors(from: palette, estimated: false, policy: .baseline)
        let separated = FashionColor.photoColors(from: palette, estimated: false, policy: .separated)

        #expect(baseline?.primary == .gray)
        #expect(separated?.primary == .blue)
        #expect(baseline?.secondary == [.red])
        #expect(separated?.secondary == [.red])
        #expect(FashionColor.photoColors(from: palette, estimated: true, policy: .separated)?.primary == .gray)
        #expect(FashionColor.photoColors(from: palette, estimated: true, policy: .separated)?.secondary == [])
        #expect(FashionColor.photoColors(from: [], estimated: false, policy: .separated) == nil)
    }

    @Test func separatedPrimaryDistinguishesWarmGrayBeigeWhiteAndBlack() {
        let warmGray = [
            FashionSwatch(rgb: 0x887E72, fraction: 0.52, color: .gray),
            FashionSwatch(rgb: 0x817B71, fraction: 0.32, color: .gray),
            FashionSwatch(rgb: 0x45433C, fraction: 0.16, color: .gray)
        ]
        let beige = [
            FashionSwatch(rgb: 0x978D80, fraction: 0.58, color: .gray),
            FashionSwatch(rgb: 0x847765, fraction: 0.42, color: .gray)
        ]
        let warmWhite = [
            FashionSwatch(rgb: 0xD4D0C6, fraction: 0.42, color: .gray),
            FashionSwatch(rgb: 0xC9C6BE, fraction: 0.40, color: .gray),
            FashionSwatch(rgb: 0xA29A8E, fraction: 0.18, color: .gray)
        ]
        let black = [
            FashionSwatch(rgb: 0x242424, fraction: 0.58, color: .gray),
            FashionSwatch(rgb: 0x1A1A1A, fraction: 0.30, color: .black),
            FashionSwatch(rgb: 0x565656, fraction: 0.12, color: .gray)
        ]
        let examples: [([FashionSwatch], GarmentColor)] = [
            (warmGray, .gray), (beige, .beige), (warmWhite, .white), (black, .black)
        ]
        for (samples, expected) in examples {
            #expect(FashionColor.photoColors(from: samples, estimated: false, policy: .separated)?.primary == expected)
        }
        let baselineBlack = FashionColor.photoColors(from: black, estimated: false, policy: .baseline)
        let separatedBlack = FashionColor.photoColors(from: black, estimated: false, policy: .separated)
        #expect(baselineBlack?.secondary == [.black])
        #expect(separatedBlack?.secondary == [])
    }

    @Test func separatedPrimaryRequiresCoherentForegroundArea() {
        let conflicting = [
            FashionSwatch(rgb: 0x60767F, fraction: 0.50, color: .gray),
            FashionSwatch(rgb: 0xC5AF9E, fraction: 0.37, color: .gray),
            FashionSwatch(rgb: 0xD64240, fraction: 0.13, color: .red)
        ]
        let result = FashionColor.photoColors(from: conflicting, estimated: false, policy: .separated)
        #expect(result?.primary == .gray)
        #expect(result?.secondary == [.red])
    }

    @Test func measuredShadesRespectConfirmedPhotoAndManualColorOverrides() {
        let photo = UUID()
        let revision = photo
        let color = FashionSwatch(rgb: 0x355D93, fraction: 0.8, color: .blue)
        let accent = FashionSwatch(rgb: 0xF5EFE9, fraction: 0.2, color: .white)
        var item = Garment(category: .shirts, color: .blue, photoID: photo,
                           fashionAttributes: .init(secondaryColors: [.white]))
        let profile = FashionImageProfile(photoID: photo, fingerprint: "fixture",
                                         palette: [color, accent], status: .ready)
        let canonical = FashionColor.labeled(.blue, secondaryColors: [.white])
        #expect(FashionPiece(item, profile: profile).palette == canonical)
        let accepted = GarmentAttributeProposal(value: "blue", source: .colorAnalysis,
                                                photoRevision: revision, modelVersion: nil)
        let acceptedAccents = GarmentAttributeProposal(value: item.attributeValue(.secondaryColors) ?? "",
                                                       source: .colorAnalysis, photoRevision: revision, modelVersion: nil)
        item.attributeProvenance = [
            .color: .init(source: .userConfirmed, updatedAt: .now, original: accepted),
            .secondaryColors: .init(source: .userConfirmed, updatedAt: .now, original: acceptedAccents)
        ]
        let measured = FashionPiece(item, profile: profile).palette
        #expect(measured.map(\.rgb) == [color.rgb, accent.rgb])
        #expect(measured.map(\.fraction) == [0.8, 0.2])
        #expect(FashionPiece(item, profile: profile).intelligence.measuredPalette == measured)
        var staleEvidence = item
        staleEvidence.attributeProvenance?[.color]?.original = .init(value: "blue", source: .colorAnalysis,
            photoRevision: UUID(), modelVersion: nil)
        #expect(FashionPiece(staleEvidence, profile: profile).palette == canonical)
        #expect(FashionPiece(staleEvidence, profile: profile).intelligence.measuredPalette.isEmpty)
        let stale = FashionImageProfile(photoID: UUID(), fingerprint: "fixture",
                                       palette: [color, accent], status: .ready)
        let estimated = FashionImageProfile(photoID: photo, fingerprint: "fixture",
                                           palette: [color, accent], status: .partial)
        #expect(FashionPiece(item, profile: stale).palette == canonical)
        #expect(FashionPiece(item, profile: estimated).palette == canonical)
        item.attributeProvenance?[.color]?.source = .userEdited
        #expect(FashionPiece(item, profile: profile).palette == canonical)
    }

    @Test func expandedStylingPriorsDifferentiateContextsAndKeepUnknownAttributesUnknown() {
        let context = RecommendationContext(day: fashionDay("2027-03-15"), occasion: .office)
        let blouse = FashionPiece(Garment(category: .shirts, fashionAttributes: .init(subtype: .blouse)))
        let trousers = FashionPiece(Garment(category: .trousers, fashionAttributes: .init(subtype: .wideLegTrousers)))
        let leggings = FashionPiece(Garment(category: .trousers, fashionAttributes: .init(subtype: .leggings)))
        let heels = FashionPiece(Garment(category: .shoes, fashionAttributes: .init(subtype: .heels)))
        let puffer = FashionPiece(Garment(category: .outerwear, fashionAttributes: .init(subtype: .pufferJacket)))
        #expect(FashionCompatibility.pair(blouse, trousers, context: context).complementaryRoles)
        #expect((FashionCompatibility.pair(trousers, heels, context: context).score ?? 0) >
                (FashionCompatibility.pair(leggings, heels, context: context).score ?? 1))
        #expect(blouse.warmth == nil)
        #expect(trousers.silhouette == nil)
        #expect(leggings.material == nil)
        #expect(puffer.role == .outerwear)
        #expect(puffer.seasons == [.autumn, .winter])
        #expect(FashionCompatibility.pair(blouse, trousers, context: context) ==
                FashionCompatibility.pair(trousers, blouse, context: context))
    }


    @Test func manualSeasonalReplacementGroupingPreservesOrderAndOverrides() {
        let sandals = Garment(name: "Sandale", category: .shoes, seasons: [.summer])
        let boots = Garment(name: "Ghete", category: .shoes, seasons: [.winter])
        let loafers = Garment(name: "Mocasini", category: .shoes)
        let adjusted = Garment(name: "Sandale pentru interior", category: .shoes,
                               seasons: [.winter], fashionAttributes: .init(subtype: .sandals))
        let items = [sandals, loafers, adjusted, boots]
        let winter = SeasonalReplacementChoices(items, season: .winter)
        #expect(winter.suitable.map(\.id) == [loafers.id, adjusted.id, boots.id])
        #expect(winter.otherSeason.map(\.id) == [sandals.id])
        let unfiltered = SeasonalReplacementChoices(items, season: nil)
        #expect(unfiltered.suitable.map(\.id) == items.map(\.id))
        #expect(unfiltered.otherSeason.isEmpty)
        let onlyOther = SeasonalReplacementChoices([sandals], season: .winter)
        #expect(onlyOther.suitable.isEmpty)
        #expect(onlyOther.otherSeason.map(\.id) == [sandals.id])
    }

    @Test func manualSeasonalReplacementNeverRestoresStrictlyExcludedItems() {
        let shirt = Garment(name: "Cămașă", category: .shirts)
        let pants = Garment(name: "Chinos", category: .trousers)
        let shoes = Garment(name: "Mocasini", category: .shoes)
        let sandals = Garment(name: "Sandale", category: .shoes, seasons: [.summer])
        let boots = Garment(name: "Ghete", category: .shoes, seasons: [.winter])
        let engine = OutfitRecommender(wardrobe: [shirt, pants, shoes, sandals, boots], usesUnifiedStylist: false)
        let selection = OutfitSelection(outfit: Outfit(occasion: .office, garmentIDs: [shirt.id, pants.id, shoes.id]))
        var context = RecommendationContext(day: fashionDay("2027-01-15"), occasion: .office)
        let soft = engine.replacements(for: shoes.id, in: selection, context: context)
        let grouped = SeasonalReplacementChoices(soft, season: context.season)
        #expect(grouped.suitable.map(\.id) == [boots.id])
        #expect(grouped.otherSeason.map(\.id) == [sandals.id])
        context.conditions.strictSeason = true
        let strict = engine.replacements(for: shoes.id, in: selection, context: context)
        #expect(strict.map(\.id) == [boots.id])
        #expect(SeasonalReplacementChoices(strict, season: context.season).otherSeason.isEmpty)
    }


    @Test func regenerationQualityGateOnlyReturnsQualifiedAlternativesWhenActive() {
        // A very different candidate must not conceal a better, less novel one.
        let qualities = [0.42, 0.79, 0.56]
        let normal = FashionRegenerationQualityGate.select(qualities, active: true,
                                                          minimumQuality: 0.55, quality: { $0 })
        #expect(normal == [0.79, 0.56])
        let fallback = FashionRegenerationQualityGate.select(qualities, active: true,
                                                            minimumQuality: 0.90, quality: { $0 })
        #expect(fallback.isEmpty)
        let unchanged = FashionRegenerationQualityGate.select(qualities, active: false,
                                                             minimumQuality: 0.55, quality: { $0 })
        #expect(unchanged == qualities)
    }

    @Test func regenerationDoesNotSacrificeQualityToChangeMorePieces() throws {
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .white, style: .formal)
        let goodShirt = Garment(name: "Cămașă albastră", category: .shirts, color: .navy, style: .formal)
        let tee = Garment(name: "Tricou", category: .shirts, color: .green, style: .casual)
        let trousers = Garment(name: "Pantaloni de costum", category: .trousers, color: .navy, style: .formal)
        let shorts = Garment(name: "Pantaloni scurți", category: .trousers, color: .red, style: .casual)
        let shoes = Garment(name: "Pantofi eleganți", category: .shoes, color: .black, style: .formal)
        let wardrobe = [shirt, goodShirt, tee, trousers, shorts, shoes]
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .office)
        let good = FashionScoring.quality([goodShirt, trousers, shoes].map { FashionPiece($0) }, context: context).score
        let mostChanged = [goodShirt, tee].map { top in
            FashionScoring.quality([top, shorts, shoes].map { FashionPiece($0) }, context: context).score
        }.max()!
        #expect(good > mostChanged)
        let floor = (good + mostChanged) / 2
        let previous = Outfit(occasion: .office, garmentIDs: [shirt.id, trousers.id, shoes.id])
        let request = RecommendationRequest(context: context, requiredIDs: [shoes.id], previous: previous,
                                            minimumQuality: floor, mode: .regenerate)
        let result = OutfitRecommender(wardrobe: wardrobe).result(for: request)
        let candidate = try #require(result.candidates.first)
        #expect(candidate.quality.score >= floor)
        #expect(candidate.outfit.pieces.contains(shoes.id))
        #expect(candidate.outfit.pieces.contains(trousers.id))
        #expect(candidate.outfit.pieces != previous.pieces)
        #expect(!candidate.limited)
    }

    @Test func outfitCanvasRefinementUsesRealAttributesAndPreservesConstraints() throws {
        let baseline = Garment(name: "Cămașă", category: .shirts, color: .white,
                               fashionAttributes: .init(warmth: 1, formality: .smartCasual))
        let refined = Garment(name: "Bluză elegantă", category: .shirts, color: .white,
                              fashionAttributes: .init(warmth: 2, formality: .formal))
        let relaxed = Garment(name: "Tricou", category: .shirts, color: .white,
                              fashionAttributes: .init(warmth: 0, formality: .casual))
        let trousers = Garment(name: "Pantaloni de costum", category: .trousers, color: .gray,
                               fashionAttributes: .init(warmth: 1, formality: .smartCasual))
        let shoes = Garment(name: "Mocasini", category: .shoes, color: .black,
                            fashionAttributes: .init(formality: .smartCasual))
        let outfit = Outfit(occasion: .office, garmentIDs: [baseline.id, trousers.id, shoes.id])
        let wardrobe = [baseline, refined, relaxed, trousers, shoes]
        let recommender = OutfitRecommender(wardrobe: wardrobe)
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .office,
                                            conditions: .init(allSeasons: true, temperature: .mild))
        let alternatives: [(OutfitRefinement, Garment)] = [
            (.elegant, refined), (.relaxed, relaxed), (.warmer, refined), (.cooler, relaxed)
        ]
        for (intent, expected) in alternatives {
            let request = RecommendationRequest(context: context, requiredIDs: [trousers.id, shoes.id],
                                                previous: outfit, limit: 1, mode: .regenerate, refinement: intent)
            let next = try #require(recommender.result(for: request).candidates.first)
            #expect(next.outfit.occasion == .office)
            #expect(next.outfit.pieces == [expected.id, trousers.id, shoes.id])
        }
        let noAlternative = RecommendationRequest(context: context, requiredIDs: outfit.pieces,
                                                   previous: outfit, mode: .regenerate, refinement: .warmer)
        #expect(recommender.result(for: noAlternative).issue == .noRefinementMatch)

        var strict = context
        strict.conditions.dressCode = .businessFormal
        strict.conditions.strictDressCode = true
        let strictlyRelaxed = RecommendationRequest(context: strict, requiredIDs: [trousers.id, shoes.id],
                                                     previous: outfit, mode: .regenerate, refinement: .relaxed)
        #expect(recommender.result(for: strictlyRelaxed).candidates.isEmpty)

        let warm = RecommendationRequest(context: context, previous: outfit, refinement: .warmer)
        let cool = RecommendationRequest(context: context, previous: outfit, refinement: .cooler)
        #expect(warm.fingerprint(revision: 1) != cool.fingerprint(revision: 1))
    }

    @Test func outfitCanvasCanAddOrDropAWarmLayerWithoutReplacingLockedCorePieces() throws {
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .white, fashionAttributes: .init(warmth: 1))
        let pants = Garment(name: "Chinos", category: .trousers, color: .gray, fashionAttributes: .init(warmth: 1))
        let shoe = Garment(name: "Mocasini", category: .shoes, color: .black)
        let coat = Garment(name: "Palton", category: .outerwear, color: .navy, fashionAttributes: .init(warmth: 2))
        let core = [shirt.id, pants.id, shoe.id]
        let engine = OutfitRecommender(wardrobe: [shirt, pants, shoe, coat])
        let weather = RecommendationContext(day: fashionDay("2027-01-15"), occasion: .office,
                                            conditions: .init(temperature: .cool))
        let original = Outfit(occasion: .office, garmentIDs: core)
        let warmer = RecommendationRequest(context: weather, requiredIDs: Set(core), previous: original,
                                           mode: .regenerate, refinement: .warmer)
        let layered = try #require(engine.result(for: warmer).candidates.first)
        #expect(layered.outfit.pieces == Set(core + [coat.id]))
        let cooler = RecommendationRequest(context: weather, requiredIDs: Set(core), previous: layered.outfit,
                                           mode: .regenerate, refinement: .cooler)
        #expect(engine.result(for: cooler).candidates.first?.outfit.pieces == Set(core))
    }

    @Test func outfitCanvasRefinementDoesNotGuessAtUnknownAttributes() {
        let original = FashionPiece(Garment(name: "Cămașă", category: .shirts,
                                           fashionAttributes: .init(warmth: 1, formality: .smartCasual)))
        let unknown = FashionPiece(Garment(name: "Piesă fără atribute", category: .shirts))
        #expect(OutfitRefinement.warmer.improvement(from: [original], to: [unknown]) == nil)
        #expect(OutfitRefinement.relaxed.improvement(from: [original], to: [unknown]) == nil)
    }

    @Test func shownOfficeLookDoesNotHideTheOnlyRemainingCompleteAlternative() throws {
        let shirt = Garment(name: "Cămașă", category: .shirts)
        let tee = Garment(name: "Tricou", category: .shirts, style: .casual)
        let bottom = Garment(name: "Chinos", category: .trousers)
        let shoes = Garment(name: "Mocasini", category: .shoes)
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .office)
        let shown = Set([shirt.id, bottom.id, shoes.id])
        let engine = OutfitRecommender(wardrobe: [shirt, tee, bottom, shoes])
        let result = engine.result(for: .init(context: context, requiredIDs: [shoes.id], shown: [shown]))
        let candidate = try #require(result.candidates.first)
        #expect(candidate.outfit.pieces == [tee.id, bottom.id, shoes.id])
        #expect(result.issue == nil)
    }

    @Test func smallSearchCanReachItemsAfterTheBeamPoolAndExhaustsOnlyAfterAllAreExcluded() throws {
        let tops = (1...25).map { indexedGarment($0, name: "Cămașă", category: .shirts) }
        let bottom = indexedGarment(100, name: "Chinos", category: .trousers)
        let shoe = indexedGarment(200, name: "Mocasini", category: .shoes)
        let engine = OutfitRecommender(wardrobe: tops + [bottom, shoe])
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .errands)
        let shown = Set(tops.dropLast().map { Set([$0.id, bottom.id, shoe.id]) })
        let last = Set([try #require(tops.last).id, bottom.id, shoe.id])
        let result = engine.result(for: .init(context: context, shown: shown, mode: .regenerate))
        #expect(result.candidates.first?.outfit.pieces == last)
        #expect(!result.approximate)
        let exhausted = engine.result(for: .init(context: context, shown: shown, excludedOutfits: [last], mode: .regenerate))
        #expect(exhausted.issue == .exhausted)
        let bounded = engine.result(for: .init(context: context, shown: shown, mode: .regenerate, operationLimit: 1))
        #expect(bounded.issue == .searchLimit)
        #expect(bounded.operations == 1)
    }

    @Test func boundedRecoveryLooksBeyondThePrunedCorePoolAndPreservesLocks() throws {
        let tops = (1...25).map { indexedGarment($0, name: "Cămașă", category: .shirts) }
        let bottoms = (101...125).map { indexedGarment($0, name: "Chinos", category: .trousers) }
        let shoe = indexedGarment(201, name: "Mocasini", category: .shoes)
        let wardrobe = tops + bottoms + [shoe]
        let shown = Set(tops.prefix(20).flatMap { top in bottoms.map { Set([top.id, $0.id, shoe.id]) } })
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .office)
        let request = RecommendationRequest(context: context, requiredIDs: [shoe.id], shown: shown, mode: .regenerate)
        let result = OutfitRecommender(wardrobe: wardrobe, usesUnifiedStylist: false).result(for: request)
        let candidate = try #require(result.candidates.first)
        #expect(!shown.contains(candidate.outfit.pieces))
        #expect(candidate.outfit.pieces.contains(shoe.id))
        #expect(candidate.outfit.isComplete(in: wardrobe))
        #expect(result.approximate)
        #expect(result.operations <= FashionRules.operationsLimit)
        #expect(result == OutfitRecommender(wardrobe: wardrobe.reversed(), usesUnifiedStylist: false).result(for: request))
    }

    @Test func recoveryCanUseAnAccessoryOutsideTheInitialExpansion() throws {
        let dress = indexedGarment(1, name: "Rochie", category: .dress)
        let shoe = indexedGarment(2, name: "Mocasini", category: .shoes)
        let bags = (11...15).map { indexedGarment($0, name: "Geantă", category: .accessory) }
        let base: Set<UUID> = [dress.id, shoe.id]
        let excluded = Set(bags.dropLast().map { base.union([$0.id]) }).union([base])
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .event)
        let engine = OutfitRecommender(wardrobe: [dress, shoe] + bags)
        let result = engine.result(for: .init(context: context, requiredIDs: [dress.id], shown: excluded))
        let last = try #require(bags.last)
        #expect(result.candidates.first?.outfit.pieces == base.union([last.id]))
        #expect(engine.result(for: .init(context: context, requiredIDs: [bags[0].id, bags[1].id])).issue == .invalidLockCombination)
    }

    @MainActor @Test func cancelledSearchDoesNotReturnPartialRecommendations() async {
        let engine = OutfitRecommender(wardrobe: fashionFixture())
        let request = RecommendationRequest(context: .init(day: fashionDay("2027-07-07")))
        let task = Task { @MainActor in engine.result(for: request) }
        task.cancel()
        let result = await task.value
        #expect(result.issue == .cancelled)
        #expect(result.candidates.isEmpty)
    }

    @Test func knownConditionsCanOverrideCalendarBiasWhileStrictSeasonRemainsExplicit() {
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .navy, style: .formal, seasons: [.summer],
                            fashionAttributes: FashionAttributes(warmth: 0))
        let sweater = Garment(name: "Pulover", category: .sweaters, color: .navy, style: .formal, seasons: [.winter],
                              fashionAttributes: FashionAttributes(warmth: 3))
        let bottom = Garment(name: "Pantaloni de costum", category: .trousers, color: .gray,
                             fashionAttributes: FashionAttributes(warmth: 2))
        let shoes = Garment(name: "Mocasini", category: .shoes, color: .brown)
        let engine = OutfitRecommender(wardrobe: [shirt, sweater, bottom, shoes])
        let winter = fashionDay("2027-01-03")
        let summer = fashionDay("2027-08-03")
        func top(_ day: CalendarDay, _ conditions: FashionConditions) -> Set<UUID>? {
            engine.result(for: .init(context: .init(day: day, occasion: .office, conditions: conditions))).candidates.first?.outfit.pieces
        }
        #expect(top(winter, .init())?.contains(sweater.id) == true)
        #expect(top(winter, .init(exposure: .outdoor, temperatureCelsius: 31))?.contains(shirt.id) == true)
        #expect(top(winter, .init(exposure: .outdoor, strictSeason: true, temperatureCelsius: 31))?.contains(sweater.id) == true)
        #expect(top(summer, .init(exposure: .outdoor, temperatureCelsius: 2))?.contains(sweater.id) == true)
        #expect(top(summer, .init(seasonOverride: .winter, strictSeason: true))?.contains(sweater.id) == true)
        let outdoor = RecommendationContext(day: winter, conditions: .init(exposure: .outdoor, temperatureCelsius: 19, warmthPreference: .warmer))
        #expect(outdoor.effectiveTemperature == 16)
        var indoor = outdoor
        indoor.conditions.exposure = .indoor
        #expect(FashionScoring.quality([shirt, bottom, shoes].map { FashionPiece($0) }, context: indoor).weather == nil)
    }

    @Test func seasonsResolveAtLocalMidnightAndAcrossDST() throws {
        let boundary = try #require(ISO8601DateFormatter().date(from: "2027-03-01T00:15:00Z"))
        let bucharest = try #require(TimeZone(identifier: "Europe/Bucharest"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(CalendarDay(boundary, timeZone: bucharest).season == .spring)
        #expect(CalendarDay(boundary, timeZone: losAngeles).season == .winter)
        #expect(fashionDay("2027-03-29").daysSince(fashionDay("2027-03-27"), in: bucharest) == 2)
        #expect(fashionDay("2027-06-01").season == .summer)
        #expect(fashionDay("2027-09-01").season == .autumn)
    }

    @MainActor @Test func multipleSeasonsPersistAcrossImportAndPhotoEdits() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let pixels = try #require(patchImage())
        let bytes = try #require(UIImage(cgImage: pixels).jpegData(compressionQuality: 0.9))
        let batch = GarmentImportBatch()
        await batch.add([GarmentImportSource { PreparedGarmentPhoto(original: bytes, cutout: nil) },
                         GarmentImportSource { PreparedGarmentPhoto(original: bytes, cutout: nil) }],
                        category: .shirts, seasons: [.summer, .autumn])
        let ids = batch.entries.map(\.id)
        try #require(ids.count == 2)
        batch.setSeasons([.winter, .autumn], for: ids[1])
        #expect(try batch.save(to: store) == 2)
        let reopened = WardrobeStore(directory: directory)
        var first = try #require(reopened.garments.first { $0.id == ids[0] })
        #expect(first.seasons == [.summer, .autumn])
        #expect(reopened.garments.first { $0.id == ids[1] }?.seasons == [.autumn, .winter])
        let url = try #require(reopened.photoURL(for: first, thumbnail: false))
        #expect(try Data(contentsOf: url) == bytes)
        first.seasons = WearSeason.all
        try reopened.save(first, photo: nil)
        #expect(try Data(contentsOf: url) == bytes)
        #expect(WardrobeStore(directory: directory).garments.first { $0.id == first.id }?.seasons == WearSeason.all)
    }

    @MainActor @Test func savedOutfitStaysIntactWhileSearchingAlternatives() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let items = fashionFixture()
        for item in items { try store.save(item, photo: nil) }
        let day = fashionDay("2027-01-03")
        let existing = OutfitSelection(outfit: Outfit(occasion: .office, garmentIDs: [items[0].id, items[2].id, items[3].id]))
        try store.saveLooks([PlannedLook(day: day, selection: existing)])
        let data = store.data
        let request = RecommendationRequest(context: .init(day: day, occasion: .office), shown: [existing.outfit.pieces])
        let alternatives = await store.recommender.recommend(request)
        #expect(!alternatives.candidates.isEmpty)
        #expect(alternatives.candidates.allSatisfy { $0.outfit.pieces != existing.outfit.pieces })
        #expect(store.savedToday(.office, on: day) == existing)
        #expect(store.data == data)
    }

    @Test func confirmedRotationUsesOnlyDaysBeforeTheTarget() {
        let items = fashionFixture()
        let outfit = Outfit(occasion: .office, garmentIDs: [items[1].id, items[2].id, items[3].id])
        let day = fashionDay("2027-03-29")
        let context = RecommendationContext(day: day, timeZoneID: "Europe/Bucharest", occasion: .office)
        let past = WearRecord(day: day.adding(-2), outfit: outfit)
        let today = WearRecord(day: day, outfit: outfit)
        let future = WearRecord(day: day.adding(2), outfit: outfit)
        let both = FashionRotation(records: [past, today, future], context: context, avoiding: [])
        let onlyPast = FashionRotation(records: [past], context: context, avoiding: [])
        #expect(both.score(outfit.pieces) == onlyPast.score(outfit.pieces))
        #expect(both.penalty(outfit.pieces) == 0.08)
        #expect(abs(FashionRotation(records: [today, future], context: context, avoiding: []).score(outfit.pieces) - 0.70) < 0.000001)
    }

    @MainActor @Test func oldStoreRetainsCanonicalIDsAndUsesDateForNewPlan() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let items = fashionFixture()
        let summer = fashionDay("2027-07-07")
        let winter = fashionDay("2027-12-07")
        let existing = OutfitSelection(outfit: Outfit(occasion: .office, garmentIDs: [items[0].id, items[2].id, items[3].id]))
        var data = WearThisData()
        data.garments = Array(items.prefix(4))
        data.todayChoice = PlannedLook(day: winter, selection: existing)
        data.plan = [PlannedLook(day: winter, selection: existing)]
        data.wearHistory = [WearRecord(day: winter, outfit: existing.outfit)]
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        old.removeValue(forKey: "fashionProfiles")
        old["garments"] = (try #require(old["garments"] as? [[String: Any]])).map { item in
            var oldItem = item
            oldItem.removeValue(forKey: "seasons")
            oldItem.removeValue(forKey: "fashionAttributes")
            return oldItem
        }
        try JSONSerialization.data(withJSONObject: old).write(to: directory.appending(path: "wardrobe.json"))
        let store = WardrobeStore(directory: directory)
        #expect(store.garments.map(\.id) == data.garments.map(\.id))
        #expect(store.plan == data.plan)
        #expect(store.wearHistory == data.wearHistory)
        #expect(store.garments.allSatisfy { $0.seasons == nil })
        #expect(store.today(.office, on: winter) == existing)
        for item in items.prefix(4) { try store.save(item, photo: nil) }
        let accepted = try store.generateDrafts(for: [summer, winter, winter.adding(1)], today: summer)
        #expect(accepted == [summer, winter.adding(1)])
        #expect(store.drafts.first(where: { $0.day == summer })?.selection.outfit.pieces.contains(items[0].id) == true)
        #expect(store.drafts.first(where: { $0.day == winter.adding(1) })?.selection.outfit.pieces.contains(items[1].id) == true)
        #expect(store.plan == data.plan)
        #expect(WardrobeStore(directory: directory).data == store.data)
    }

    @Test func searchIsStableAndUsesSeasonAvailabilityAndLocks() throws {
        let items = fashionFixture()
        var sold = Garment(name: "Pantofi eleganți", category: .shoes, color: .black)
        sold.sold = true
        var washing = Garment(name: "Tricou", category: .shirts, color: .white)
        washing.unavailable = true
        let wardrobe = items + [sold, washing]
        let context = RecommendationContext(day: fashionDay("2027-12-23"), occasion: .office, conditions: .init(strictSeason: true))
        let request = RecommendationRequest(context: context, requiredIDs: [items[3].id, items[6].id, items[7].id, items[8].id])
        let engine = OutfitRecommender(wardrobe: wardrobe)
        let result = engine.result(for: request)
        try #require(!result.candidates.isEmpty)
        #expect(result == OutfitRecommender(wardrobe: wardrobe.reversed()).result(for: request))
        for candidate in result.candidates {
            #expect(request.requiredIDs.isSubset(of: candidate.outfit.pieces))
            #expect(candidate.outfit.pieces.contains(items[1].id))
            #expect(candidate.outfit.pieces.isDisjoint(with: [items[0].id, items[4].id, sold.id, washing.id]))
            #expect(candidate.outfit.isComplete(in: wardrobe))
        }
        #expect(engine.result(for: RecommendationRequest(context: context, requiredIDs: [sold.id])).issue == .lockedItemUnavailable)
        #expect(engine.result(for: RecommendationRequest(context: context, requiredIDs: [items[0].id, items[1].id])).issue == .invalidLockCombination)
        let strictAnchor = engine.result(for: RecommendationRequest(context: context, requiredIDs: [items[4].id, items[5].id]))
        #expect(strictAnchor.issue == .strictSeasonConflict(.winter))
        var soft = context
        soft.conditions.strictSeason = false
        let anchored = engine.result(for: RecommendationRequest(context: soft, requiredIDs: [items[4].id, items[5].id]))
        let dress = try #require(anchored.candidates.first)
        #expect(Set([items[4].id, items[5].id]).isSubset(of: dress.outfit.pieces))
        #expect(dress.reasons.contains(.includesOtherSeason))
        #expect(!dress.outfit.pieces.contains(items[2].id))
        let selection = OutfitSelection(outfit: result.candidates[0].outfit)
        #expect(!engine.replacements(for: items[1].id, in: selection, context: context).contains(items[0]))
        #expect(engine.replacements(for: items[1].id, in: selection, context: soft).contains(items[0]))
    }

    @Test func savedSecondaryColorsInfluenceHarmonyWithoutOverridingPrimary() {
        let plain = FashionPiece(Garment(category: .shirts, color: .white))
        let striped = FashionPiece(Garment(category: .shirts, color: .white,
                                           fashionAttributes: FashionAttributes(secondaryColors: [.red, .white, .other])))
        let trousers = FashionPiece(Garment(category: .trousers, color: .red))
        let shoes = FashionPiece(Garment(category: .shoes, color: .black))
        let context = RecommendationContext(day: fashionDay("2027-07-07"))
        #expect(striped.palette.map(\.color) == [.white, .red])
        #expect(striped.palette[0].fraction >= 0.72)
        #expect(abs(striped.palette.reduce(0) { $0 + $1.fraction } - 1) < 0.001)
        #expect(FashionScoring.quality([striped, trousers, shoes], context: context).color >
                FashionScoring.quality([plain, trousers, shoes], context: context).color)
        #expect(FashionColor.labeled(.other, secondaryColors: [.red]).isEmpty)
    }

    @Test func missingDataAndQualityFloorAreExplicit() throws {
        let dress = Garment(category: .dress)
        let shoe = Garment(category: .shoes)
        let context = RecommendationContext(day: fashionDay("2027-07-07"))
        let unready = OutfitRecommender(wardrobe: [dress]).result(for: .init(context: context))
        #expect(unready.issue == .insufficientWardrobe([.footwear], season: nil))
        #expect(unready.candidates.isEmpty)
        let result = OutfitRecommender(wardrobe: [dress, shoe, Garment(category: .dress)], usesUnifiedStylist: false)
            .result(for: .init(context: context, minimumQuality: 1))
        let best = try #require(result.candidates.first)
        #expect(best.limited)
        #expect(best.quality.weather == nil)
        #expect(best.quality.occasion == nil)
        #expect(best.quality.coverage == 0)
        #expect(!best.reasons.contains(.coordinatedColors))
        #expect(Set(result.candidates.map(\.coreIDs)).count == result.candidates.count)
        let unsupported = try JSONDecoder().decode(GarmentCategory.self, from: Data("\"future-category\"".utf8))
        let item = Garment(category: unsupported)
        #expect(item.category == .unknown)
        let resultWithUnknown = OutfitRecommender(wardrobe: [dress, shoe, item]).result(for: .init(context: context, requiredIDs: [item.id]))
        #expect(resultWithUnknown.issue == .needsCategory)
    }

    @Test func temperatureAndStrictFormalityUseKnownSignals() throws {
        let shirt = Garment(name: "Cămașă", category: .shirts, color: .white, style: .formal,
                            fashionAttributes: FashionAttributes(warmth: 0))
        let sweater = Garment(name: "Pulover", category: .sweaters, color: .white, style: .formal,
                              fashionAttributes: FashionAttributes(warmth: 3))
        let trousers = Garment(name: "Pantaloni de costum", category: .trousers, color: .gray)
        let shoes = Garment(name: "Pantofi eleganți", category: .shoes, color: .black)
        let casual = Garment(name: "Tricou", category: .shirts, style: .casual)
        let pieces = [trousers, shoes].map { FashionPiece($0) }
        let day = fashionDay("2027-01-03")
        let warm = RecommendationContext(day: day, occasion: .office, conditions: .init(temperature: .hot, exposure: .outdoor))
        let cold = RecommendationContext(day: day, occasion: .office, conditions: .init(temperature: .cold, exposure: .outdoor))
        func weather(_ top: Garment, _ context: RecommendationContext) -> Double {
            FashionScoring.quality([FashionPiece(top)] + pieces, context: context).weather ?? 0
        }
        #expect(weather(shirt, warm) > weather(sweater, warm))
        #expect(weather(sweater, cold) > weather(shirt, cold))
        let strict = RecommendationContext(day: day, occasion: .office, conditions: .init(dressCode: .businessFormal, strictDressCode: true))
        let engine = OutfitRecommender(wardrobe: [shirt, sweater, trousers, shoes, casual])
        #expect(engine.result(for: .init(context: strict, requiredIDs: [casual.id])).issue == .strictConstraintConflict)
        #expect(!engine.result(for: .init(context: strict)).candidates.isEmpty)
    }

    @Test func rainUsesOnlyManualContextAndKnownGarmentProperties() throws {
        let wardrobe = fashionFixture()
        var shoe = wardrobe[3]
        shoe.fashionAttributes = .init(rainSuitable: true)
        let cover = Garment(name: "Geacă de ploaie", category: .outerwear, color: .navy,
                            fashionAttributes: .init(rainSuitable: true))
        let base = [wardrobe[0], wardrobe[2], shoe].map { FashionPiece($0) }
        let day = fashionDay("2027-12-01")
        let rain = RecommendationContext(day: day, occasion: .vacation,
                                         conditions: .init(seasonOverride: .summer, rain: true, exposure: .outdoor, temperatureCelsius: 21))
        let withCover = base + [FashionPiece(cover)]
        let protected = FashionScoring.quality(withCover, context: rain)
        let exposed = FashionScoring.quality(base, context: rain)
        #expect((protected.weather ?? 0) > (exposed.weather ?? 0))
        #expect(FashionScoring.reasons(withCover, quality: protected, context: rain).contains(.suitableRain))
        #expect(FashionScoring.reasons(base, quality: exposed, context: rain).contains(.missingRainLayer))
        var indoor = rain
        indoor.conditions.exposure = .indoor
        let sheltered = FashionScoring.quality(base, context: indoor)
        #expect(sheltered.weather == nil)
        #expect(!FashionScoring.reasons(base, quality: sheltered, context: indoor).contains(.missingRainLayer))
        let defaultFuture = RecommendationContext(day: day.adding(10), occasion: .office)
        #expect(FashionScoring.quality(withCover, context: defaultFuture).weather == nil)
        let roundTrip = try JSONDecoder().decode(RecommendationContext.self, from: JSONEncoder().encode(rain))
        #expect(roundTrip == rain)
    }

    @Test func okLabPaletteRejectsTransparencyAndHandlesNeutrals() throws {
        #expect(abs(FashionLab(rgb: 0xFF0000).lightness - 0.627955) < 0.00001)
        #expect(FashionColor.label(FashionLab(rgb: 0)) == .black)
        #expect(FashionColor.label(FashionLab(rgb: 0xFFFFFF)) == .white)
        #expect(FashionLab(rgb: 0x777777).hue == nil)
        #expect(FashionColor.hueDistance(359, 2) == 3)
        let image = try #require(patchImage())
        let palette = FashionColor.extract(from: image)
        #expect(Set(palette.map(\.rgb)) == [0xFF0000, 0x0000FF])
        #expect(abs(palette.map(\.fraction).reduce(0, +) - 1) < 0.0001)
        let empty = try #require(patchImage(paint: false))
        #expect(FashionColor.extract(from: empty).isEmpty)
    }

    @Test func roleAwareCompatibilitySeparatesFormalCoordinatesAndPracticalCasualCombinations() throws {
        let dress = Garment(name: "Rochie de seară", category: .dress, color: .navy)
        let dayDress = Garment(name: "Rochie de zi", category: .dress, color: .navy)
        let formal = Garment(name: "Pantofi eleganți", category: .shoes, color: .black)
        let sneakers = Garment(name: "Pantofi sport", category: .shoes, color: .black)
        let day = fashionDay("2027-07-07")
        let event = RecommendationContext(day: day, occasion: .event)
        let errands = RecommendationContext(day: day, occasion: .errands)
        let engine = OutfitRecommender(wardrobe: [dress, dayDress, formal, sneakers])
        let evening = try #require(engine.result(for: .init(context: event, requiredIDs: [dress.id])).candidates.first)
        let afternoon = try #require(engine.result(for: .init(context: errands, requiredIDs: [dayDress.id])).candidates.first)
        #expect(evening.outfit.pieces == [dress.id, formal.id])
        #expect(evening.reasons.contains(.complementaryRoles))
        #expect(afternoon.outfit.pieces == [dayDress.id, sneakers.id])
        #expect(FashionCompatibility.pair(FashionPiece(dress), FashionPiece(dayDress), context: event).score == nil)
        let neighbors = try #require(FashionCompatibility.styleAffinity([.classic], [.business]))
        let distant = try #require(FashionCompatibility.styleAffinity([.formal], [.sporty]))
        #expect(neighbors > distant)
    }

    @Test func confirmedSilhouettesTexturesAndLayerLengthsAffectOnlyRelevantPairings() throws {
        let top = Garment(name: "Pulover", category: .sweaters, color: .gray,
                          fashionAttributes: .init(material: "Tricot", fit: "oversized", length: .longline))
        let trousers = Garment(name: "Chinos", category: .trousers, color: .black,
                               fashionAttributes: .init(silhouette: .fitted, texture: .smooth))
        let shoe = Garment(name: "Mocasini", category: .shoes, color: .brown)
        let coat = Garment(name: "Palton", category: .outerwear, color: .black,
                           fashionAttributes: .init(silhouette: .fitted, length: .cropped))
        let relaxedCoat = Garment(name: "Palton", category: .outerwear, color: .black,
                                  fashionAttributes: .init(silhouette: .relaxed, length: .regular))
        let context = RecommendationContext(day: fashionDay("2027-01-03"), occasion: .office)
        let base = [top, trousers, shoe].map { FashionPiece($0) }
        let balanced = FashionScoring.quality(base, context: context)
        #expect(balanced.complementarity.balancedProportions)
        #expect(balanced.complementarity.coordinatedMaterials)
        #expect(FashionScoring.reasons(base, quality: balanced, context: context).contains(.balancedProportions))
        let tight = FashionScoring.quality(base + [FashionPiece(coat)], context: context)
        let room = FashionScoring.quality(base + [FashionPiece(relaxedCoat)], context: context)
        #expect(room.layering > tight.layering)
        let decoded = try JSONDecoder().decode(FashionAttributes.self, from: Data(#"{"material":"lână","fit":"slim"}"#.utf8))
        #expect(decoded.silhouette == nil)
        #expect(FashionSilhouette.confirmed(by: decoded.fit) == .fitted)
        #expect(FashionMaterial.confirmed(by: decoded.material) == .wool)
        #expect(FashionMaterial.confirmed(by: "amestec") == nil)
    }

    @Test func knownNeutralsAndAnEchoedAccentAreRankedWithoutGuessingPatternOrLighting() throws {
        let white = FashionColor.labeled(.white)
        let navy = FashionColor.labeled(.navy)
        let rust = FashionSwatch(rgb: 0xB93639, fraction: 0.20, color: .red)
        let patterned = [FashionSwatch(rgb: 0xF5F5F5, fraction: 0.80, color: .white), rust]
        let red = FashionColor.labeled(.red)
        let green = FashionColor.labeled(.green)
        let neutrals = try #require(FashionColor.outfitHarmony(white, navy, accent: false))
        #expect(neutrals >= 0.90)
        #expect((FashionColor.outfitHarmony(patterned, red, accent: true) ?? 0)
                > (FashionColor.outfitHarmony(patterned, green, accent: true) ?? 0))
        var top = Garment(name: "Cămașă", category: .shirts, color: .red, fashionAttributes: .init(pattern: .stripes))
        let skirt = Garment(name: "Fustă fluidă", category: .skirts, color: .green, fashionAttributes: .init(pattern: .floral))
        let pairPenalty = FashionCompatibility.patternPenalty(FashionPiece(top), FashionPiece(skirt))
        #expect(pairPenalty > 0)
        top.fashionAttributes?.pattern = nil
        #expect(FashionCompatibility.patternPenalty(FashionPiece(top), FashionPiece(skirt)) == 0)
        let photo = UUID()
        top.photoID = photo
        top.color = .other
        let estimated = FashionImageProfile(photoID: photo, fingerprint: "test-palette", palette: white, status: .partial)
        let pieces = [FashionPiece(top, profile: estimated), FashionPiece(skirt)]
        let context = RecommendationContext(day: fashionDay("2027-07-07"), conditions: .init(allSeasons: true))
        let quality = FashionScoring.quality(pieces, context: context)
        #expect(!FashionScoring.reasons(pieces, quality: quality, context: context).contains(.coordinatedColors))
    }

    @MainActor @Test func stalePhotoAnalysisCannotResurrectAnOldRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let image = try #require(patchImage())
        let jpeg = try #require(UIImage(cgImage: image).jpegData(compressionQuality: 0.9))
        let owned = Garment(category: .shirts, color: .green)
        try store.save(owned, photo: jpeg)
        let first = try #require(store.garments.first)
        let oldPhoto = try #require(first.photoID)
        try store.save(first, photo: jpeg)
        let profile = FashionImageProfile(photoID: oldPhoto, fingerprint: "old", palette: FashionColor.labeled(.red), status: .ready)
        try store.recordPhotoProfile(profile, for: owned.id)
        #expect(store.fashionProfiles[owned.id]?.photoID != oldPhoto)
        let current = try #require(store.garments.first)
        #expect(FashionPiece(current, profile: profile).palette.first?.color == .green)
        try store.remove(current)
        try store.recordPhotoProfile(profile, for: owned.id)
        #expect(store.fashionProfiles[owned.id] == nil)
        #expect(store.garments.isEmpty)
    }

    private func patchImage(paint: Bool = true) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if paint {
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 24, height: 64))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 40, y: 0, width: 24, height: 64))
        }
        return context.makeImage()
    }

    private func indexedGarment(_ index: Int, name: String, category: GarmentCategory) -> Garment {
        var item = Garment(name: name, category: category, color: .gray)
        item.id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
        return item
    }
}

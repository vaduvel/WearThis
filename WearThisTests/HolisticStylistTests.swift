import Foundation
import XCTest
@testable import WearThis

final class HolisticStylistTests: XCTestCase {
    private let context = RecommendationContext(day: fashionDay("2026-12-09"), occasion: .office)
    private func item(_ type: FashionSubtype, _ category: GarmentCategory, _ color: GarmentColor) -> Garment {
        Garment(category: category, color: color, fashionAttributes: .init(subtype: type))
    }

    func testWinterKnitConflictAndLockException() throws {
        let sweater = item(.sweater, .sweaters, .beige), knit = item(.cardigan, .outerwear, .pink)
        let bottoms = item(.wideLegTrousers, .trousers, .gray), shoe = item(.sneakers, .shoes, .pink)
        let coat = item(.coat, .outerwear, .gray)
        let closet = [sweater, knit, coat, bottoms, shoe]
        let engine = OutfitRecommender(wardrobe: closet, stylistArm: .full)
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
        let engine = OutfitRecommender(wardrobe: closet, stylistArm: .full)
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
            let engine = OutfitRecommender(wardrobe: closet, stylistArm: arm)
            let first = engine.result(for: req)
            let ids = try XCTUnwrap(first.candidates.first).outfit.pieces
            XCTAssertEqual(ids, engine.result(for: req).candidates.first?.outfit.pieces)
            XCTAssertTrue(req.requiredIDs.isSubset(of: ids))
            var next = req
            next.shown.insert(ids)
            XCTAssertFalse(engine.result(for: next).candidates.contains { $0.outfit.pieces == ids })
        }
    }

    func testRedCardiganWhiteBlouseAndBlazerAreDistinctLayerRoles() throws {
        let blouse = item(.blouse, .shirts, .white), red = item(.cardigan, .sweaters, .red)
        let jacket = item(.blazer, .outerwear, .gray), pants = item(.wideLegTrousers, .trousers, .gray)
        let shoe = item(.sneakers, .shoes, .gray)
        let engine = OutfitRecommender(wardrobe: [blouse, red, jacket, pants, shoe], stylistArm: .full)
        let row = try XCTUnwrap(engine.result(for: .init(context: context, requiredIDs: [red.id])).candidates.first)
        XCTAssertTrue(row.outfit.pieces.contains(red.id))
        XCTAssertFalse(row.outfit.pieces.contains(jacket.id))
        XCTAssertEqual(engine.result(for: .init(context: context, requiredIDs: [jacket.id, red.id])).issue, .invalidLockCombination)
    }
}

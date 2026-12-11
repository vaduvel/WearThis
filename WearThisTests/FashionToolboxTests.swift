import Foundation
import Testing
import UIKit
@testable import WearThis

struct FashionToolboxTests {
    @Test func sparseWardrobeNeverClaimsAnItemWentUnworn() throws {
        let day = fashionDay("2027-01-30")
        var wardrobe = fashionFixture()
        for index in wardrobe.indices { wardrobe[index].addedOn = day.adding(-50) }
        let outfit = Outfit(occasion: .office, garmentIDs: [wardrobe[1].id, wardrobe[2].id, wardrobe[3].id])
        let record = WearRecord(day: day.adding(-1), outfit: outfit)
        let sparse = FashionToolbox.opportunities(in: wardrobe, wear: [record], on: day, season: .winter)
        #expect(sparse.recordedDays == 1)
        #expect(sparse.items.allSatisfy { $0.signal == .limitedHistory })
        #expect(!sparse.items.contains { $0.id == wardrobe[0].id })
        let observed = FashionToolbox.opportunities(in: wardrobe,
            wear: (1...6).map { WearRecord(day: day.adding(-$0), outfit: outfit) }, on: day, season: .winter)
        #expect(observed.recordedDays == 6)
        #expect(observed.wornActiveCount == 3)
        #expect(observed.items.contains { $0.id == wardrobe[6].id && $0.signal == .noRecordedWear })
        #expect(!observed.items.contains { $0.id == wardrobe[1].id })
        let proof = FashionToolbox.versatility(of: wardrobe[1].id, in: OutfitRecommender(wardrobe: wardrobe), on: day)
        #expect(proof.count <= 30)
        #expect(proof.examples.allSatisfy { $0.outfit.pieces.contains(wardrobe[1].id) && $0.quality.score >= 0.65 })
    }

    @MainActor @Test func purchaseIsEphemeralAndExplicitSaveIsIdempotent() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let wardrobe = fashionFixture()
        for item in wardrobe.prefix(4) { try store.save(item, photo: nil) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { canvas in
            UIColor.red.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let jpeg = try #require(image.jpegData(compressionQuality: 0.9))
        let photo = PreparedGarmentPhoto(original: jpeg, cutout: nil, palette: FashionColor.labeled(.red))
        let before = store.data
        do {
            var preview = PurchasePreview(photo: photo)
            preview.garment.name = "Cămașă roșie"
            _ = FashionToolbox.assess(preview.garment, palette: photo.palette, in: store.recommender, on: .today)
        }
        #expect(WardrobeStore(directory: directory).data == before)
        var next = PurchasePreview(photo: photo)
        next.garment.seasons = [.spring, .summer]
        let new = try #require(try next.add(to: store))
        #expect(new.id != next.garment.id)
        #expect(new.seasons == [.spring, .summer])
        #expect(try next.add(to: store) == new)
        #expect(store.garments.count == wardrobe.prefix(4).count + 1)
        #expect(store.tasteHistory.events.isEmpty)
        let full = try #require(store.photoURL(for: new, thumbnail: false))
        #expect(try Data(contentsOf: full) == jpeg)
    }

    @MainActor @Test func analyzedPurchaseReviewPersistsOnlyExplicitlyAcceptedEditsAndPhotoRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let before = store.data
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { canvas in
            UIColor.blue.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let jpeg = try #require(image.jpegData(compressionQuality: 0.9))
        let photo = PreparedGarmentPhoto(original: jpeg, cutout: nil, palette: FashionColor.labeled(.blue))
        let evidence = GarmentVisualEvidence(photoRevision: UUID(), digest: GarmentVisualEvidence.fingerprint(jpeg), vector: nil)
        let assessment = GarmentPhotoAssessment(evidence: evidence, scores: [], palette: photo.palette, paletteEstimated: false)
        var preview = PurchasePreview(photo: photo)
        var draft = GarmentAttributeDraft(garment: Garment(category: .unknown, color: .other))
        draft.updateAssessment(assessment, apply: true)
        var manual = draft.garment
        manual.category = .trousers
        manual.color = .navy
        manual.setAttribute(.subtype, value: FashionSubtype.jeans.rawValue)
        draft.edit(manual)
        #expect(WardrobeStore(directory: directory).data == before)
        #expect(draft.protects(.category))
        #expect(draft.protects(.color))
        #expect(draft.protects(.subtype))
        preview.garment = draft.confirmed()
        let added = try #require(try preview.add(to: store, evidence: evidence))
        #expect(added.photoID == evidence.photoRevision)
        #expect(added.category == .trousers)
        #expect(added.color == .navy)
        #expect(added.fashionAttributes?.subtype == .jeans)
        #expect(added.attributeProvenance?[.color]?.source == .userEdited)
        #expect(try preview.add(to: store, evidence: evidence) == added)
        #expect(WardrobeStore(directory: directory).garments == [added])
    }

    @Test func purchaseCountsDistinctRealCoreSetsAndSimilarOwnedPieces() throws {
        let wardrobe = [
            Garment(name: "Cămașă albă", category: .shirts, color: .white, style: .formal),
            Garment(name: "Pantaloni de costum", category: .trousers, color: .gray, style: .formal),
            Garment(name: "Pantaloni eleganți", category: .trousers, color: .navy, style: .formal),
            Garment(name: "Pantofi eleganți", category: .shoes, color: .black, style: .formal),
            Garment(name: "Curea", category: .accessory, color: .gray),
        ]
        let candidate = Garment(name: "Cămașă albă", category: .shirts, color: .white, style: .formal)
        let engine = OutfitRecommender(wardrobe: wardrobe)
        let assessment = FashionToolbox.assess(candidate, palette: [], in: engine, on: .today)
        #expect(assessment.combinationCount == 2)
        #expect(assessment.baselineCount == 2)
        #expect(assessment.similar.map(\.id) == [wardrobe[0].id])
        #expect(assessment.redundancy == .closelyMatched)
        #expect(Set(assessment.examples.map(\.coreIDs)).count == assessment.examples.count)
        #expect(assessment.examples.allSatisfy { $0.outfit.pieces.contains(candidate.id) && $0.outfit.isComplete(in: wardrobe + [candidate]) })
        #expect(assessment.matchingOwnedIDs.isSubset(of: Set(wardrobe.map(\.id))))
        #expect(assessment.matchingOwnedIDs.contains(wardrobe[3].id))
        let missing = FashionToolbox.assess(candidate, palette: [], in: OutfitRecommender(wardrobe: []), on: .today)
        #expect(missing.combinationCount == 0)
        #expect(missing.examples.isEmpty)
        #expect(missing.issue != nil)
        #expect(missing.redundancy == .unknown)
    }

    @Test func packingCoversSevenDaysWithEightPiecesAndHonorsLocks() throws {
        let wardrobe = packingWardrobe()
        let start = fashionDay("2027-07-07")
        let days = (0..<7).map { RecommendationContext(day: start.adding($0), occasion: .vacation) }
        let request = PackingRequest(days: days, maxItems: 8, lockedByDay: [start: [wardrobe[0].id]])
        let engine = OutfitRecommender(wardrobe: wardrobe)
        let plan = FashionPacking.plan(request, with: engine)
        #expect(plan.outfits.count == 7)
        #expect(plan.checklist.count <= 8)
        #expect(plan.outfits[start]?.outfit.pieces.contains(wardrobe[0].id) == true)
        #expect(plan.gaps.isEmpty)
        #expect(plan.transitions <= FashionPacking.transitionLimit)
        for item in wardrobe {
            let uses = plan.outfits.values.filter { $0.outfit.pieces.contains(item.id) }.count
            #expect(uses <= request.useLimit(item.fashionRole))
        }
        #expect(plan.outfits.values.allSatisfy { $0.outfit.pieces.isSubset(of: plan.checklist) })
        #expect(plan.plannedLooks(for: request).first?.selection.keptIDs == [wardrobe[0].id])
        #expect(plan.outfits == FashionPacking.plan(request, with: engine).outfits)
    }

    @Test func packingReportsImpossibleDaysAndMatchesSmallExhaustiveReference() {
        let wardrobe = Array(packingWardrobe().filter { $0.category != .shirts }.prefix(2)) + [
            Garment(name: "Cămașă", category: .shirts, color: .white),
            Garment(name: "Cămașă bleumarin", category: .shirts, color: .navy),
            Garment(name: "Mocasini", category: .shoes, color: .black),
        ]
        let engine = OutfitRecommender(wardrobe: wardrobe)
        let days = (0..<3).map { RecommendationContext(day: fashionDay("2027-03-27").adding($0), occasion: .vacation) }
        let request = PackingRequest(days: days, maxItems: 3, maxUses: [.top: 1])
        let results = days.map { engine.result(for: .init(context: $0)).candidates.map { $0.outfit.pieces } }
        func exhaustive(_ day: Int, _ items: Set<UUID>, _ counts: [UUID: Int]) -> Int {
            guard day < days.count else { return 0 }
            let skip = exhaustive(day + 1, items, counts)
            let used = results[day].compactMap { ids -> Int? in
                let merged = items.union(ids)
                guard merged.count <= request.maxItems else { return nil }
                var next = counts
                for id in ids { next[id, default: 0] += 1 }
                guard wardrobe.allSatisfy({ next[$0.id, default: 0] <= request.useLimit($0.fashionRole) }) else { return nil }
                return 1 + exhaustive(day + 1, merged, next)
            }
            return max(skip, used.max() ?? 0)
        }
        let plan = FashionPacking.plan(request, with: engine)
        #expect(plan.outfits.count == 1)
        #expect(plan.outfits.count == exhaustive(0, [], [:]))
        #expect(plan.gaps.count == 2)
        #expect(plan.gaps.values.allSatisfy { $0 == .limits })
        #expect(plan.checklist.count == 3)
        let missing = PackingRequest(days: days, mustPack: [UUID()])
        #expect(FashionPacking.plan(missing, with: engine).gaps.values.allSatisfy { $0 == .unavailablePiece })
    }

    @Test func laundryResetsClothingLimitsInDateOrderAndLeavesFootwearLimitsInPlace() {
        let wardrobe = [
            Garment(name: "Cămașă", category: .shirts, color: .white),
            Garment(name: "Chinos", category: .trousers, color: .navy),
            Garment(name: "Mocasini", category: .shoes, color: .brown),
        ]
        let day = fashionDay("2027-07-07")
        let days = (0..<3).reversed().map { RecommendationContext(day: day.adding($0), occasion: .vacation) }
        let engine = OutfitRecommender(wardrobe: wardrobe)
        var request = PackingRequest(days: days, maxItems: 3, maxUses: [.top: 1, .bottom: 1, .footwear: 3],
                                     lockedByDay: [day: [wardrobe[0].id]], destination: "Brașov")
        #expect(FashionPacking.plan(request, with: engine).outfits.count == 1)
        request.laundryAfterDays = 1
        let cleaned = FashionPacking.plan(request, with: engine)
        #expect(cleaned.outfits.count == 3)
        #expect(cleaned.checklist.count == 3)
        #expect(cleaned.plannedLooks(for: request).first?.selection.keptIDs == [wardrobe[0].id])
        request.maxUses[.footwear] = 2
        #expect(FashionPacking.plan(request, with: engine).outfits.count == 2)
    }

    @Test func packingRefinementReducesBagWithoutLosingDaysOrBreakingLocks() {
        let wardrobe = [
            Garment(name: "Cămașă", category: .shirts, color: .white, style: .formal),
            Garment(name: "Tricou polo", category: .shirts, color: .white, style: .casual),
            Garment(name: "Chinos", category: .trousers, color: .navy),
            Garment(name: "Mocasini", category: .shoes, color: .brown),
        ]
        let day = fashionDay("2027-07-07")
        let events = RecommendationContext(day: day, occasion: .event, conditions: .init(dressCode: .businessFormal))
        let errands = RecommendationContext(day: day.adding(1), occasion: .errands, conditions: .init(dressCode: .sport))
        let engine = OutfitRecommender(wardrobe: wardrobe, usesUnifiedStylist: false)
        let request = PackingRequest(days: [events, errands], maxItems: 4, mustPack: [wardrobe[2].id],
                                     lockedByDay: [day: [wardrobe[3].id]])
        let initial = FashionPacking.plan(request, with: engine, refine: false)
        let improved = FashionPacking.plan(request, with: engine)
        let before = initial.outfits.values.reduce(0) { $0 + $1.quality.score } / 2
        let after = improved.outfits.values.reduce(0) { $0 + $1.quality.score } / 2
        #expect(initial.outfits.count == 2)
        #expect(improved.outfits.count == initial.outfits.count)
        #expect(improved.itemsSavedByRefinement == 1)
        #expect(improved.checklist.count == initial.checklist.count - 1)
        #expect(improved.outfits[day]?.outfit.pieces.contains(wardrobe[3].id) == true)
        #expect(improved.checklist.contains(wardrobe[2].id))
        #expect(after >= before - 0.05)
        #expect(improved.transitions <= FashionPacking.transitionLimit)
        print("PFIE_PACK_REFINEMENT before=\(initial.checklist.count) after=\(improved.checklist.count) mean_quality_delta=\(after - before) transitions=\(improved.transitions)")
    }

    @MainActor @Test func packingCalendarHandlesConflictsRetriesAndWriteFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let wardrobe = packingWardrobe()
        for item in wardrobe { try store.save(item, photo: nil) }
        let day = fashionDay("2027-03-28")
        let original = Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[4].id, wardrobe[7].id])
        let proposed = Outfit(occasion: .vacation, garmentIDs: [wardrobe[1].id, wardrobe[4].id, wardrobe[7].id])
        try store.saveLooks([PlannedLook(day: day, selection: .init(outfit: original))])
        let looks = (0..<2).map { PlannedLook(day: day.adding($0), selection: .init(outfit: proposed)) }
        #expect(store.reviewPackingDates(looks, today: day).map(\.state) == [.conflict, .ready])
        let manifest = directory.appending(path: "wardrobe.json")
        let backup = directory.appending(path: "backup.json")
        try FileManager.default.moveItem(at: manifest, to: backup)
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        #expect(store.savePackingDates(looks, today: day).map(\.state) == [.conflict, .failed])
        #expect(store.plan.count == 1)
        try FileManager.default.removeItem(at: manifest)
        try FileManager.default.moveItem(at: backup, to: manifest)
        #expect(store.savePackingDates(looks, today: day).map(\.state) == [.conflict, .added])
        #expect(store.savePackingDates(looks, today: day).map(\.state) == [.conflict, .alreadyPresent])
        #expect(store.plannedLook(on: day)?.selection.outfit == original)
        #expect(store.wearHistory.isEmpty)
        #expect(store.tasteHistory.events.isEmpty)
        let notifications = OfficeReminder.upcoming(plan: store.plan, wardrobe: store.garments, schedule: .init(), now: day.adding(-1).date)
        #expect(notifications.map(\.day) == [day])
    }

    private func packingWardrobe() -> [Garment] {
        (0..<4).map { Garment(name: "Cămașă \($0)", category: .shirts, color: .white) }
            + (0..<3).map { Garment(name: "Chinos \($0)", category: .trousers, color: .gray) }
            + [Garment(name: "Mocasini", category: .shoes, color: .black)]
    }
}

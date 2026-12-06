import Foundation
import Testing
@testable import WearThis

struct FashionTasteTests {
    @Test func logisticLearningMovesInBothDirectionsAndSeparatesOccasions() {
        let pieces = fashionFixture().prefix(4).dropFirst().map { FashionPiece($0) }
        let features = TasteFeatures(pieces: pieces)
        #expect(!features.values.isEmpty)
        #expect(features.values.keys.contains { $0.hasPrefix("itemPair/") })
        #expect(features.values.keys.contains { $0.hasPrefix("colorPair/") })
        #expect(TasteSnapshot.empty.preference(features, for: .office) == 0.5)
        var history = TasteHistory()
        for index in 0..<18 {
            history.record(event("positive-\(index)", index, day: index, occasion: .office, kind: .like, features: features))
        }
        let positive = TasteSnapshot(history: history)
        #expect(positive.preference(features, for: .office) > 0.5)
        #expect(positive.personalWeight > 0)
        for index in 0..<30 {
            history.record(event("negative-\(index)", index + 20, day: index, occasion: .event, kind: .dislike, features: features))
        }
        let mixed = TasteSnapshot(history: history)
        #expect(mixed.preference(features, for: .event) < 0.5)
        #expect(mixed.preference(features, for: .event) < mixed.preference(features, for: .office))
    }

    @Test func capsDuplicatesReplaysAndResets() {
        var history = TasteHistory()
        let features = TasteFeatures(["color/white": 0.5, "style/classic": 0.5])
        let like = event("vote", 0, day: 0, kind: .like, features: features)
        let save = event("save", 1, day: 0, kind: .favorite, features: features)
        let wear = event("wear", 2, day: 0, kind: .worn, features: features)
        for item in [like, save, wear, like, wear] { history.record(item) }
        #expect(history.events.count == 3)
        #expect(abs(TasteSnapshot(history: history).evidenceStrength - 2) < 0.0001)
        history.revoke(like.id)
        var fresh = TasteHistory()
        fresh.record(wear)
        fresh.record(save)
        #expect(TasteSnapshot(history: history) == TasteSnapshot(history: fresh))
        history.enabled = false
        history.record(like)
        #expect(history.events.count == 2)
        #expect(TasteSnapshot(history: history) == .empty)
        history.reset()
        history.enabled = true
        #expect(TasteSnapshot(history: history) == .empty)
    }

    @Test func pairwiseUpdateLearnsTransferableCombination() {
        let items = fashionFixture()
        var warm = items[1]
        warm.color = .green
        let before = TasteFeatures(pieces: [items[0], items[2], items[3]].map { FashionPiece($0) })
        let after = TasteFeatures(pieces: [warm, items[2], items[3]].map { FashionPiece($0) })
        let difference = after.difference(from: before)
        #expect(difference.values.values.contains { $0 < 0 })
        var history = TasteHistory()
        for index in 0..<18 {
            history.record(event("edit-\(index)", index, day: index, kind: .comparison, features: difference))
        }
        let learner = TasteSnapshot(history: history)
        #expect(learner.preference(after, for: .office) > learner.preference(before, for: .office))
        warm.id = UUID()
        let transfer = TasteFeatures(pieces: [warm, items[2], items[3]].map { FashionPiece($0) })
        #expect(learner.preference(transfer, for: .office) > learner.preference(before, for: .office))
    }

    @Test func structuredReasonsLearnOnlyFromAppropriateEvidence() {
        let day = fashionDay("2027-01-03")
        let context = RecommendationContext(day: day, occasion: .office, conditions: .init(temperature: .cool, rain: true, exposure: .outdoor))
        var dry = context
        dry.conditions.rain = false
        var cold = context
        cold.conditions.temperature = .cold
        var indoors = context
        indoors.conditions.exposure = .indoor
        let items = fashionFixture()
        let outfit = Outfit(occasion: .office, garmentIDs: [items[1].id, items[2].id, items[3].id])
        let probe = TasteFeatures([
            "style/classic": 0.14, "color/green": 0.12, "colorPair/top:green|bottom:black": 0.12,
            "item/one": 0.20, "itemPair/top:one|bottom:two": 0.14, "details/top:formality:2": 0.10,
            "thermal/layers": 0.18, "comfort/top:2": 0.18, "weather/footwear:false": 0.16,
        ])
        func learner(_ reason: OutfitFeedbackReason, in context: RecommendationContext? = nil) -> TasteSnapshot {
            var history = TasteHistory()
            history.setVote(.dislike, outfit: outfit, day: day, at: day.date, features: probe, reason: reason,
                            context: context.map(TasteFeedbackContext.init))
            return TasteSnapshot(history: history)
        }
        let style = learner(.style)
        #expect(style.preference(.init(["style/classic": 0.14]), for: .office) < 0.5)
        #expect(style.preference(.init(["color/green": 0.12]), for: .office) == 0.5)
        let color = learner(.color)
        #expect(color.preference(.init(["color/green": 0.12]), for: .office) < 0.5)
        #expect(color.preference(.init(["style/classic": 0.14]), for: .office) == 0.5)
        let combination = learner(.combination)
        #expect(combination.preference(.init(["item/one": 0.20]), for: .office) == 0.5)
        #expect(combination.preference(.init(["itemPair/top:one|bottom:two": 0.14]), for: .office) < 0.5)
        let formality = learner(.formality)
        #expect(formality.preference(probe, for: .office) < 0.5)
        #expect(formality.preference(probe, for: .event) == 0.5)
        #expect(formality.personalWeight == 0)
        #expect(formality.personalWeight(in: context) > 0)
        #expect(learner(.tooWarm, in: context).preference(probe, in: context) < 0.5)
        #expect(learner(.tooWarm, in: context).preference(probe, in: cold) == 0.5)
        #expect(learner(.tooCold, in: context).preference(probe, in: context) > 0.5)
        #expect(learner(.comfort, in: context).preference(probe, in: context) < 0.5)
        #expect(learner(.comfort, in: context).preference(probe, in: indoors) == 0.5)
        #expect(learner(.comfort) == .empty)
        let weather = learner(.weather, in: context)
        #expect(weather.preference(probe, in: context) < 0.5)
        #expect(weather.preference(probe, in: dry) == 0.5)
        #expect(weather.preference(probe, for: .office) == 0.5)
        for reason in [OutfitFeedbackReason.unavailable, .notToday, .other] {
            #expect(learner(reason, in: context) == .empty)
        }
        let rotation = learner(.alreadyWorn, in: context)
        #expect(rotation.preference(probe, in: context) == 0.5)
        #expect(rotation.repeatPenalty(for: outfit, in: context) > 0)
        #expect(rotation.repeatPenalty(for: outfit, in: .init(day: day.adding(4))) == 0)
        #expect(rotation.repeatPenalty(for: outfit, in: .init(day: day.adding(-1))) == 0)
    }

    @MainActor @Test func structuredFeedbackReplacesVotesAndRestoresAcrossRelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let items = fashionFixture()
        for item in items.prefix(4) { try store.save(item, photo: nil) }
        let outfit = Outfit(occasion: .office, garmentIDs: [items[1].id, items[2].id, items[3].id])
        let day = fashionDay("2027-01-03")
        let context = RecommendationContext(day: day, occasion: .office, conditions: .init(temperature: .hot))
        try store.vote(.dislike, for: outfit, on: day, at: day.date)
        let legacy = try #require(store.tasteHistory.vote(for: outfit))
        #expect(legacy.reason == nil)
        #expect(store.tasteSnapshot.personalWeight > 0)
        try store.vote(.dislike, for: outfit, on: day, reason: .unavailable, context: context)
        let replacement = try #require(store.tasteHistory.vote(for: outfit))
        try store.vote(.dislike, for: outfit, on: day, reason: .unavailable, context: context)
        #expect(store.tasteHistory.events == [replacement])
        #expect(legacy.sourceAction == replacement.sourceAction)
        #expect(store.tasteSnapshot == .empty)
        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.tasteHistory.events == [replacement])
        #expect(reopened.availableGarments == reopened.garments)
        #expect(reopened.wearHistory.isEmpty)
        try reopened.revokeTasteEvent(replacement.id)
        #expect(reopened.tasteHistory.events.isEmpty)
        #expect(reopened.tasteSnapshot == .empty)
    }

    @MainActor @Test func actualActionsPersistOnceAndUndoKeepsTheWardrobeIntact() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var store = WardrobeStore(directory: directory)
        let items = fashionFixture()
        for item in items.prefix(4) { try store.save(item, photo: nil) }
        let original = Outfit(occasion: .office, garmentIDs: [items[0].id, items[2].id, items[3].id])
        let chosen = Outfit(occasion: .office, garmentIDs: [items[1].id, items[2].id, items[3].id])
        let day = fashionDay("2027-01-03")
        let look = PlannedLook(day: day, selection: .init(outfit: original))
        try store.saveLooks([look])
        #expect(store.tasteHistory.events.isEmpty)
        #expect(store.wearHistory.isEmpty)
        try store.vote(.like, for: chosen, on: day, at: day.date)
        try store.vote(.like, for: chosen, on: day, at: day.date)
        #expect(store.tasteHistory.events.count == 1)
        try store.vote(.dislike, for: chosen, on: day, at: day.date.addingTimeInterval(1))
        #expect(store.tasteHistory.events.map(\.kind) == [.dislike])
        try store.chooseToday(.init(outfit: chosen), on: day, editedFrom: original, at: day.date.addingTimeInterval(2))
        store = WardrobeStore(directory: directory)
        try store.chooseToday(.init(outfit: chosen), on: day, editedFrom: original)
        #expect(store.tasteHistory.events.map(\.kind) == [.dislike, .worn, .comparison])
        #expect(store.wearHistory.count == 1)
        try store.saveLooks([look])
        #expect(store.wearHistory.first?.outfit == chosen)
        try store.undoWear(chosen, on: day)
        #expect(store.tasteHistory.events.map(\.kind) == [.dislike])
        try store.resetTaste()
        #expect(store.tasteSnapshot == .empty)
        #expect(store.plan == [look])
        try store.setTasteEnabled(false)
        try store.chooseToday(.init(outfit: chosen), on: day)
        try store.vote(.like, for: chosen, on: day)
        #expect(store.wearHistory.count == 1)
        #expect(store.tasteHistory.events.isEmpty)
        #expect(store.tasteSnapshot == .empty)
        try store.setTasteEnabled(true)
        #expect(WardrobeStore(directory: directory).tasteSnapshot == .empty)
    }

    @Test func summariesUseOnlyRealPositiveEvidenceAndRespectPeriod() {
        var history = TasteHistory()
        let features = TasteFeatures(["color/green": 0.12, "style/classic": 0.14])
        history.record(event("negative", 1, day: 1, kind: .dislike, features: features))
        let end = fashionDay("2027-01-08")
        let sparse = StyleObservation(history: history, endingOn: end, windowDays: 30)
        #expect(sparse.outfits == 0)
        #expect(sparse.colors.isEmpty)
        #expect(sparse.styles.isEmpty)
        history.record(event("wear", 2, day: 2, kind: .worn, features: features))
        history.record(event("liked-same-day", 3, day: 2, kind: .like, features: features))
        let summary = StyleObservation(history: history, endingOn: end, windowDays: 30)
        #expect(summary.outfits == 1)
        #expect(summary.wear == 1)
        #expect(summary.colors == [.green])
        #expect(summary.styles == [.classic])
        #expect(StyleObservation(history: history, endingOn: end, windowDays: 2).outfits == 0)
    }

    @Test func repeatedRatingsChangeTheFirstRankedOutfitWithoutChangingCompatibility() throws {
        let fixture = fashionFixture()
        var first = fixture[0]
        first.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        var second = first
        second.id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let wardrobe = [first, second, fixture[2], fixture[3]]
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .office)
        let request = RecommendationRequest(context: context, limit: 2)
        let baseline = OutfitRecommender(wardrobe: wardrobe).result(for: request)
        let original = try #require(baseline.candidates.first)
        #expect(original.outfit.pieces.contains(first.id))

        let features = TasteFeatures(pieces: [second, fixture[2], fixture[3]].map { FashionPiece($0) })
        var history = TasteHistory()
        for index in 0..<18 {
            history.record(event("ranking-like-\(index)", index, day: index, kind: .like, features: features))
        }
        let preferred = OutfitRecommender(wardrobe: wardrobe, taste: TasteSnapshot(history: history)).result(for: request)
        let revised = try #require(preferred.candidates.first)
        #expect(revised.outfit.pieces.contains(second.id))
        #expect(revised.quality == original.quality)
        #expect(revised.reasons.contains(.personalPreference))
        for index in 0..<45 {
            history.record(event("ranking-dislike-\(index)", index + 20, day: index + 20, kind: .dislike, features: features))
        }
        let reconsidered = OutfitRecommender(wardrobe: wardrobe, taste: TasteSnapshot(history: history)).result(for: request)
        #expect(reconsidered.candidates.first?.outfit.pieces.contains(first.id) == true)
    }

    @Test func styleEvolutionUsesRepeatedOwnedPairsAndSeparateOccasionEvidence() {
        let wardrobe = fashionFixture()
        let items = [wardrobe[1], wardrobe[2], wardrobe[3]]
        let features = TasteFeatures(pieces: items.map { FashionPiece($0) })
        let wish = TasteFeatures(["color/pink": 0.3, "style/formal": 0.2])
        var history = TasteHistory()
        for index in 0..<3 {
            history.record(event("office-wear-\(index)", index, day: index, kind: .worn, features: features))
            history.record(event("vacation-not-for-me-\(index)", index + 10, day: index, occasion: .vacation, kind: .dislike, features: wish))
        }
        let owned = Set(items.dropLast().map(\.id))
        let report = StyleObservation(history: history, endingOn: fashionDay("2027-01-08"), windowDays: 30, ownedIDs: owned)
        #expect(report.wear == 3)
        #expect(!report.colors.contains(.pink))
        #expect(!report.colorCombinations.isEmpty)
        #expect(report.garmentCombinations.count == 1)
        #expect(report.byOccasion.map(\.occasion) == [.office])
        #expect(report.byOccasion.first?.outfits == 3)
    }

    private func event(_ source: String, _ sequence: Int, day offset: Int, occasion: Occasion = .office,
                       kind: TasteEvent.Kind, features: TasteFeatures) -> TasteEvent {
        let day = fashionDay("2027-01-01").adding(offset)
        return TasteEvent(sourceAction: source, timestamp: Date(timeIntervalSince1970: Double(sequence)), day: day,
                          occasion: occasion, signature: "test-outfit", kind: kind, features: features)
    }
}

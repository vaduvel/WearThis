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

    private func event(_ source: String, _ sequence: Int, day offset: Int, occasion: Occasion = .office,
                       kind: TasteEvent.Kind, features: TasteFeatures) -> TasteEvent {
        let day = fashionDay("2027-01-01").adding(offset)
        return TasteEvent(sourceAction: source, timestamp: Date(timeIntervalSince1970: Double(sequence)), day: day,
                          occasion: occasion, signature: "test-outfit", kind: kind, features: features)
    }
}

import Foundation
import Testing
import UIKit
@testable import WearThis

@MainActor
struct WearJournalTests {
    @Test func optionalPhotoAndSnapshotSurviveRelaunchAndRemoval() throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = WardrobeStore(directory: path)
        let top = Garment(name: "Top", category: .shirts, color: .white)
        let bottom = Garment(name: "Fustă", category: .skirts, color: .blue)
        let shoes = Garment(name: "Pantofi", category: .shoes, color: .black)
        for item in [top, bottom, shoes] { try store.save(item, photo: nil) }
        let outfit = Outfit(occasion: .office, garmentIDs: [top.id, bottom.id, shoes.id])
        try store.chooseToday(.init(outfit: outfit))
        #expect(store.wearHistory.count == 1)
        #expect(store.wearJournal.isEmpty)
        let first = store.wearJournalDraft(for: try #require(store.wearHistory.first))
        var draft = first
        draft.notes = "La birou"
        draft.isFavorite = true
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 80)).image { _ in
            UIColor.blue.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 50, height: 80))
        }
        let bytes = try #require(photo.jpegData(compressionQuality: 0.9))
        try store.saveWearJournal(draft, initial: first, photo: .replace(bytes))
        try store.remove(top)
        let reopened = WardrobeStore(directory: path)
        let record = try #require(reopened.wearJournal.first)
        #expect(record.garmentNames[top.id] == "Top")
        #expect(record.notes == "La birou")
        #expect(record.isFavorite)
        #expect(record.outfit.garmentIDs.contains(top.id))
        #expect(reopened.wearJournalPhoto(record) != nil)
        #expect(reopened.wearHistory.count == 1)
        try reopened.removeWearJournal(record.id)
        #expect(reopened.wearJournal.isEmpty)
        #expect(reopened.wearHistory.count == 1)
    }
}

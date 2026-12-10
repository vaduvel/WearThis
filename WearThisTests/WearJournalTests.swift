import Foundation
import Testing
import UIKit
@testable import WearThis

@MainActor
struct WearJournalTests {
    @Test func explicitThermalFeedbackIsScopedAndRevokedWithJournal() throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = WardrobeStore(directory: path)
        try store.setTasteEnabled(true)
        let top = Garment(category: .shirts, fashionAttributes: .init(warmth: 2))
        let bottom = Garment(category: .trousers, fashionAttributes: .init(warmth: 1))
        let shoes = Garment(category: .shoes, fashionAttributes: .init(warmth: 1))
        for item in [top, bottom, shoes] { try store.save(item, photo: nil) }
        try store.chooseToday(.init(outfit: .init(occasion: .office, garmentIDs: [top.id, bottom.id, shoes.id])))
        let first = store.wearJournalDraft(for: try #require(store.wearHistory.first))
        var draft = first
        draft.feedback = .init(reaction: .tooWarm)
        try store.saveWearJournal(draft, initial: first, photo: .keep)
        #expect(!store.tasteHistory.events.contains { $0.sourceAction.hasPrefix("journal-feedback/") })
        let initial = try #require(store.wearJournal.first)
        draft = initial
        draft.feedback?.temperature = .mild
        draft.feedback?.exposure = .indoor
        try store.saveWearJournal(draft, initial: initial, photo: .keep)
        let reopened = WardrobeStore(directory: path)
        let events = reopened.tasteHistory.events.filter { $0.sourceAction.hasPrefix("journal-feedback/") }
        #expect(events.count == 1)
        #expect(events.first?.reason == .tooWarm)
        #expect(events.first?.context?.temperature == .mild)
        #expect(events.first?.context?.exposure == .indoor)
        let stored = try #require(reopened.wearJournal.first)
        try reopened.resetTaste()
        var noteEdit = stored
        noteEdit.notes = "Doar o notiță"
        try reopened.saveWearJournal(noteEdit, initial: stored, photo: .keep)
        #expect(reopened.tasteHistory.events.isEmpty)
        try reopened.removeWearJournal(stored.id)
        #expect(reopened.wearHistory.count == 1 && reopened.tasteHistory.events.isEmpty)
    }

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

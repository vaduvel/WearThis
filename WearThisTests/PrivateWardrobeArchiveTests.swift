import Foundation
import Testing
@testable import WearThis

struct PrivateWardrobeArchiveTests {
    private typealias Archive = PrivateWardrobeArchive

    @Test func roundTripWithManagedPhotoAndCollectionsPreservesOtherFiles() throws {
        let d = try temporary()
        defer { try? FileManager.default.removeItem(at: d) }
        let source = roots(d.appending(path: "source"))
        let live = roots(d.appending(path: "destination"))
        let photo = UUID().uuidString + ".jpg"
        try put("wardrobe", "wardrobe.json", .wardrobe, in: source)
        try put("photo-bytes", photo, .wardrobe, in: source)
        try put("collections", "personal-collections.json", .collections, in: source)
        try put("not-in-archive", "other-service-token.json", .wardrobe, in: source)
        try put("keep", "leave-me.txt", .wardrobe, in: live)
        try put("old", "wardrobe.json", .wardrobe, in: live)
        let url = d.appending(path: "sample.wearthis")
        let m = try Archive.export(from: source, to: url)
        #expect(m.entries.count == 3)
        let staged = try Archive.preflight(url, staging: d.appending(path: "staged")) {
            #expect($0.file(Archive.wardrobeManifest) != nil)
        }
        let journal = d.appending(path: "journal")
        try Archive.Restore.apply(staged, roots: live, journal: journal, approved: true)
        #expect(try read(photo, .wardrobe, in: live) == "photo-bytes")
        #expect(try read("wardrobe.json", .wardrobe, in: live) == "wardrobe")
        #expect(try read("personal-collections.json", .collections, in: live) == "collections")
        #expect(try read("leave-me.txt", .wardrobe, in: live) == "keep")
        #expect(!FileManager.default.fileExists(atPath: journal.path))
    }

    @Test func corruptAppendAndTruncationRejectWithoutTouchingLiveData() throws {
        let d = try temporary()
        defer { try? FileManager.default.removeItem(at: d) }
        let live = roots(d.appending(path: "live"))
        try put("keep me", "wardrobe.json", .wardrobe, in: live)
        let url = d.appending(path: "sample.wearthis")
        _ = try Archive.export(from: live, to: url)
        let data = try Data(contentsOf: url)
        var corrupted = data
        let last = try #require(corrupted.indices.last)
        corrupted[last] ^= 0xD5
        for (index, bad) in [corrupted, Data(data.dropLast()), data + Data([1])].enumerated() {
            let input = d.appending(path: "bad-\(index)")
            try bad.write(to: input)
            let stage = d.appending(path: "staged-\(index)")
            #expect(throws: Archive.Failure.self) {
                _ = try Archive.preflight(input, staging: stage) { _ in }
            }
            #expect(!FileManager.default.fileExists(atPath: stage.path))
            #expect(try read("wardrobe.json", .wardrobe, in: live) == "keep me")
        }
    }

    @Test func injectedFailureAcrossRootsRestoresExactPriorValuesAndApprovalIsRequired() throws {
        let d = try temporary()
        defer { try? FileManager.default.removeItem(at: d) }
        let source = roots(d.appending(path: "source"))
        let live = roots(d.appending(path: "live"))
        try put("restored", "wardrobe.json", .wardrobe, in: source)
        try put("restored-collections", "personal-collections.json", .collections, in: source)
        try put("old wardrobe", "wardrobe.json", .wardrobe, in: live)
        try put("old collections", "personal-collections.json", .collections, in: live)
        let url = d.appending(path: "sample.wearthis")
        _ = try Archive.export(from: source, to: url)
        let staged = try Archive.preflight(url, staging: d.appending(path: "staged")) { _ in }
        let journal = d.appending(path: "journal")
        #expect(throws: Archive.Failure.denied) {
            try Archive.Restore.apply(staged, roots: live, journal: journal, approved: false)
        }
        #expect(throws: Archive.Failure.denied) {
            try Archive.Restore.apply(staged, roots: live, journal: journal, approved: true) {
                if $0 == 2 { throw Archive.Failure.denied }
            }
        }
        #expect(try read("wardrobe.json", .wardrobe, in: live) == "old wardrobe")
        #expect(try read("personal-collections.json", .collections, in: live) == "old collections")
        #expect(!FileManager.default.fileExists(atPath: journal.path))
    }

    @Test func startupRecoversInterruptedRestoreWithoutReplayingIt() throws {
        let d = try temporary()
        defer { try? FileManager.default.removeItem(at: d) }
        let live = roots(d.appending(path: "live"))
        try put("some restored bytes", "wardrobe.json", .wardrobe, in: live)
        let journal = d.appending(path: "journal")
        let originals = journal.appending(path: "originals")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        let before = Data("abc".utf8)
        try before.write(to: originals.appending(path: "0"))
        let marker = """
        {"version":1,"originals":[{"location":{"root":"wardrobe","name":"wardrobe.json"},
        "count":3,"sha256":"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}
        """
        try Data(marker.utf8).write(to: journal.appending(path: "intent.json"))
        #expect(try Archive.Restore.recoverIfNeeded(roots: live, journal: journal) == false)
        #expect(try read("wardrobe.json", .wardrobe, in: live) == "abc")
        #expect(!FileManager.default.fileExists(atPath: journal.path))
    }

    @Test func pathPolicyRejectsUnmanagedFilesAndDirectoryTraversal() {
        for name in ["../wardrobe.json", "/wardrobe.json", "sub/../wardrobe.json", "wardrobe.json/.",
                     "wardrobe.json/", "Keychain.sqlite", "foo/.hidden", "other-token.json",
                     "journal-photos//AA.jpg", "journal-photos/../../folder", "wardrobe.json\u{00AD}"] {
            #expect(!Archive.Location(root: .wardrobe, name: name).isAllowed)
        }
        #expect(!Archive.Location(root: .collections, name: "wardrobe.json").isAllowed)
        #expect(Archive.Location(root: .wardrobe, name: UUID().uuidString + "-cutout-v1-adaptive-"
                                  + UUID().uuidString + "-thumb.png").isAllowed)
    }

    @MainActor
    @Test func typedRestorePreservesWearInstructionsAndExplicitFeedback() throws {
        let d = try temporary()
        defer { try? FileManager.default.removeItem(at: d) }
        let source = roots(d.appending(path: "source"))
        let live = roots(d.appending(path: "destination"))
        let store = WardrobeStore(directory: try #require(source[.wardrobe]))
        try store.setTasteEnabled(true)
        let top = Garment(name: "Top", category: .shirts)
        let bottom = Garment(name: "Bottom", category: .trousers)
        let shoes = Garment(name: "Shoes", category: .shoes)
        for item in [top, bottom, shoes] { try store.save(item, photo: nil) }
        var outfit = Outfit(occasion: .office, garmentIDs: [top.id, bottom.id, shoes.id])
        outfit.setWearStyle(.init(tuck: .halfTucked, sleevesRolled: true), for: top.id)
        var personal = PersonalOutfit(name: "Ținuta mea de birou", collection: "Birou", selection: .init(outfit: outfit))
        personal = try store.savePersonalOutfit(personal, draft: false)
        try store.planPersonalOutfit(personal, on: CalendarDay.today.adding(1))
        try store.chooseToday(.init(outfit: outfit), personalOutfitID: personal.id)
        let initial = store.wearJournalDraft(for: try #require(store.wearHistory.first))
        var draft = initial
        draft.feedback = .init(reaction: .tooWarm)
        draft.feedback?.temperature = .mild
        draft.feedback?.exposure = .indoor
        try store.saveWearJournal(draft, initial: initial, photo: .keep)
        let exporter = LocalWardrobeBackup(roots: source, working: d.appending(path: "export"))
        let exported = try exporter.exportCurrent()
        let old = WardrobeStore(directory: try #require(live[.wardrobe]))
        try old.save(Garment(name: "Old", category: .shirts), photo: nil)
        let importer = LocalWardrobeBackup(roots: live, working: d.appending(path: "import"))
        let pending = try importer.prepare(exported)
        #expect(pending.counts.garments == 3)
        try importer.schedule(pending, confirmed: true)
        guard case .restored = importer.completeAtStartup() else {
            Issue.record("Expected a complete typed restore")
            return
        }
        let reopened = WardrobeStore(directory: try #require(live[.wardrobe]))
        #expect(reopened.garments == store.garments)
        #expect(reopened.wearHistory.first?.outfit == outfit)
        #expect(reopened.wearJournal.first?.feedback == store.wearJournal.first?.feedback)
        #expect(reopened.tasteHistory.events == store.tasteHistory.events)
        #expect(reopened.personalOutfits == [personal])
        #expect(reopened.plan.first?.personalOutfitID == personal.id)
        #expect(reopened.plan.first?.selection.outfit == personal.selection.outfit)
        #expect(importer.hasSafetyArchive)
    }

    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "wearthis-archive-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func roots(_ parent: URL) -> Archive.Roots {
        [.wardrobe: parent.appending(path: "wardrobe"), .collections: parent.appending(path: "collections"),
         .drafts: parent.appending(path: "drafts")]
    }

    private func put(_ text: String, _ path: String, _ root: Archive.Root, in roots: Archive.Roots) throws {
        let file = try #require(roots[root]).appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func read(_ path: String, _ root: Archive.Root, in roots: Archive.Roots) throws -> String {
        try String(contentsOf: #require(roots[root]).appending(path: path), encoding: .utf8)
    }
}

import Darwin
import Foundation
import Testing
@testable import WearThis

struct FashionReplayTests {
    @MainActor
    @Test func storeKeepsSnapshotWhileAppendingAndDiscardsItOnRevocation() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        var data = store.data
        let events = fixture(count: TasteReplay.minimumHistorySize + 1)
        data.taste = TasteHistory(events: Array(events.dropLast()))
        try store.commit(data)
        await store.waitForTasteReplay()
        let previous = store.tasteSnapshot
        #expect(previous.eventCount > 0)
        data.taste = TasteHistory(events: events)
        try store.commit(data)
        #expect(store.tasteSnapshot == previous)
        try store.resetTaste()
        await store.waitForTasteReplay()
        #expect(store.tasteSnapshot.eventCount == 0)
    }
    @Test func longHistoriesRecoverIdenticallyAfterRestartEditsAndCorruption() throws {
        let clock = ContinuousClock()
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let initialPeak = usage.ru_maxrss
        let events = fixture(count: 10_001)
        for count in [100, 1_000, 10_000] {
            let history = TasteHistory(events: Array(events.prefix(count)))
            let start = clock.now
            let replay = try #require(TasteReplay.restore(history, archive: nil))
            let cold = clock.now - start
            #expect(replay.snapshot == TasteSnapshot(history: history))
            let warmStart = clock.now
            let warm = try #require(TasteReplay.restore(history, archive: replay.archive))
            let warmDuration = clock.now - warmStart
            #expect(warm.snapshot == replay.snapshot)
            #expect(warm.reusedEvents == (count == 100 ? 0 : count))
            getrusage(RUSAGE_SELF, &usage)
            print("PFIE_TASTE events=\(count) cold_ms=\(milliseconds(cold)) warm_ms=\(milliseconds(warmDuration)) archive_bytes=\(replay.archive?.count ?? 0) process_peak_rss_bytes=\(usage.ru_maxrss) initial_peak_rss_bytes=\(initialPeak)")

            if count == 10_000 {
                let saved = try #require(replay.archive)
                let extensionHistory = TasteHistory(events: events)
                let appended = try #require(TasteReplay.restore(extensionHistory, archive: saved))
                #expect(appended.reusedEvents == 10_000)
                #expect(appended.snapshot == TasteSnapshot(history: extensionHistory))

                var edited = history
                edited.revoke(events[6_500].id)
                let repaired = try #require(TasteReplay.restore(edited, archive: saved))
                #expect(repaired.reusedEvents == 4_096)
                #expect(repaired.snapshot == TasteSnapshot(history: edited))

                var versioned = Array(events.prefix(count))
                versioned[800].featureVersion += 1
                let changed = TasteHistory(events: versioned)
                let partial = try #require(TasteReplay.restore(changed, archive: saved))
                #expect(partial.reusedEvents == 256)
                #expect(partial.snapshot == TasteSnapshot(history: changed))

                let corrupted = try damagedArchive(saved)
                let recovered = try #require(TasteReplay.restore(history, archive: corrupted))
                #expect(recovered.reusedEvents == 4_096)
                #expect(recovered.snapshot == replay.snapshot)
                let unreadable = try #require(TasteReplay.restore(history, archive: Data([0, 1, 2])))
                #expect(unreadable.reusedEvents == 0)
                #expect(unreadable.snapshot == replay.snapshot)
            }
        }
    }

    @Test func duplicateCanonicalActionsDoNotChangeLearnedWeights() throws {
        let events = fixture(count: 260)
        let history = TasteHistory(events: events)
        let initial = try #require(TasteReplay.restore(history, archive: nil))
        var duplicates = events
        duplicates.append(events[11])
        duplicates.append(events[182])
        let restored = try #require(TasteReplay.restore(TasteHistory(events: duplicates), archive: initial.archive))
        #expect(restored.snapshot == initial.snapshot)
    }

    @MainActor @Test func reopeningDisablingAndResettingKeepTheWardrobeAuthoritative() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let events = fixture(count: 620)
        let store = WardrobeStore(directory: directory)
        var canonical = WearThisData()
        canonical.garments = fashionFixture()
        canonical.taste = TasteHistory(events: events)
        try store.commit(canonical)
        await store.waitForTasteReplay()
        let derived = directory.appending(path: "taste-checkpoints.plist")
        #expect(FileManager.default.fileExists(atPath: derived.path))
        #expect(store.tasteSnapshot == TasteSnapshot(history: canonical.taste))

        let reopened = WardrobeStore(directory: directory)
        await reopened.waitForTasteReplay()
        #expect(reopened.tasteSnapshot == store.tasteSnapshot)
        try reopened.revokeTasteEvent(events[10].id)
        try reopened.setTasteEnabled(false)
        await reopened.waitForTasteReplay()
        #expect(reopened.tasteSnapshot == .empty)
        #expect(reopened.tasteHistory.events.count == events.count - 1)
        #expect(!FileManager.default.fileExists(atPath: derived.path))
        try reopened.setTasteEnabled(true)
        try reopened.resetTaste()
        await reopened.waitForTasteReplay()
        #expect(reopened.tasteSnapshot == .empty)
        #expect(reopened.tasteHistory.events.isEmpty)
        #expect(reopened.garments == canonical.garments)
        #expect(!FileManager.default.fileExists(atPath: derived.path))
        #expect(WardrobeStore(directory: directory).data == reopened.data)
    }

    private func damagedArchive(_ data: Data) throws -> Data {
        var archive = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        var checkpoints = try #require(archive["checkpoints"] as? [[String: Any]])
        let last = try #require(checkpoints.indices.last)
        checkpoints[last]["state"] = Data([13, 16, 29])
        archive["checkpoints"] = checkpoints
        return try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
    }

    private func fixture(count: Int) -> [TasteEvent] {
        let start = fashionDay("2027-01-03")
        let days = (0..<140).map(start.adding)
        return (0..<count).map { index in
            let day = days[index / 80]
            let kind: TasteEvent.Kind = [.like, .favorite, .worn, .dislike, .comparison][index % 5]
            let features = TasteFeatures([
                "color/green": 0.12, "style/classic": 0.14, "item/\(index % 350)": 0.20,
                "itemPair/top:\(index % 247)|bottom:\(index % 73)": 0.14,
                "details/top:formality:2": 0.10, "thermal/warmth": 0.15,
            ])
            return TasteEvent(sourceAction: "fixture/\(index)", timestamp: Date(timeIntervalSince1970: Double(index)),
                              day: day, occasion: index.isMultiple(of: 3) ? .office : .vacation,
                              signature: "look-\(index % 37)", kind: kind, features: features)
        }
    }

    private func milliseconds(_ value: Duration) -> Double {
        let components = value.components
        return Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}

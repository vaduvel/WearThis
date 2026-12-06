import CryptoKit
import Foundation

struct TasteReplay {
    static let minimumHistorySize = 256
    private static let maximumArchiveBytes = 24 * 1024 * 1024
    private static let capacity = 5

    struct Result: Sendable {
        let snapshot: TasteSnapshot
        let archive: Data?
        let reusedEvents: Int
    }

    private struct Versions: Codable, Equatable {
        var storage = 1
        var model = TasteSnapshot.modelVersion
        var features = TasteFeatures.version
        var policy = TasteSnapshot.policyVersion
        var configuration = TasteSnapshot.configurationVersion
    }

    private struct State: Codable {
        var snapshot = TasteSnapshot.empty
        var limits = TasteHistory.Evidence()
    }

    private struct Checkpoint: Codable {
        let position: Int
        let prefix: Data
        let state: Data
        let checksum: Data

        init(position: Int, prefix: Data, state: Data) {
            self.position = position
            self.prefix = prefix
            self.state = state
            checksum = Self.checksum(position: position, prefix: prefix, state: state)
        }

        var isIntact: Bool {
            checksum == Self.checksum(position: position, prefix: prefix, state: state)
        }

        private static func checksum(position: Int, prefix: Data, state: Data) -> Data {
            var hash = SHA256()
            var position = Int64(position).bigEndian
            withUnsafeBytes(of: &position) { hash.update(bufferPointer: $0) }
            hash.update(data: prefix)
            hash.update(data: state)
            return Data(hash.finalize())
        }
    }

    private struct Archive: Codable {
        var versions = Versions()
        var checkpoints: [Checkpoint]
    }

    static func restore(_ history: TasteHistory, archive: Data?) -> Result? {
        guard !Task.isCancelled else { return nil }
        guard history.enabled, history.events.count >= minimumHistorySize else {
            return .init(snapshot: TasteSnapshot(history: history), archive: nil, reusedEvents: 0)
        }
        let events = history.orderedEvents
        let decoder = PropertyListDecoder()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let stored = readArchive(archive, decoder: decoder)
        let positions = checkpointPositions(upTo: events.count)
        let wanted = positions.union(stored.map(\.position))
        guard let prefixes = prefixFingerprints(events, positions: wanted) else {
            if Task.isCancelled { return nil }
            return .init(snapshot: TasteSnapshot(history: history), archive: nil, reusedEvents: 0)
        }
        let valid = stored.filter { prefixes[$0.position] == $0.prefix && $0.isIntact }
        var state = State()
        var reused = 0
        for checkpoint in valid.sorted(by: { $0.position > $1.position }) {
            if let restored = try? decoder.decode(State.self, from: checkpoint.state) {
                state = restored
                reused = checkpoint.position
                break
            }
        }
        var checkpoints = valid.filter { $0.position <= reused && positions.contains($0.position) }
        if reused == events.count, checkpoints.count == stored.count {
            return .init(snapshot: state.snapshot, archive: archive, reusedEvents: reused)
        }

        for index in reused..<events.count {
            if index.isMultiple(of: 64), Task.isCancelled { return nil }
            let event = events[index]
            if let strength = state.limits.weight(for: event) { state.snapshot.apply(event, strength: strength) }
            let next = index + 1
            if positions.contains(next), let prefix = prefixes[next], let bytes = try? encoder.encode(state) {
                checkpoints.append(.init(position: next, prefix: prefix, state: bytes))
            }
        }
        guard !Task.isCancelled else { return nil }
        let encoded = try? encoder.encode(Archive(checkpoints: checkpoints.sorted { $0.position < $1.position }))
        return .init(snapshot: state.snapshot, archive: encoded.flatMap { $0.count <= maximumArchiveBytes ? $0 : nil },
                     reusedEvents: reused)
    }

    private static func readArchive(_ data: Data?, decoder: PropertyListDecoder) -> [Checkpoint] {
        guard let data, data.count <= maximumArchiveBytes, let archive = try? decoder.decode(Archive.self, from: data),
              archive.versions == Versions(), archive.checkpoints.count <= capacity else { return [] }
        return archive.checkpoints.filter { $0.position >= minimumHistorySize }
    }

    private static func checkpointPositions(upTo count: Int) -> Set<Int> {
        var positions = [minimumHistorySize]
        while let last = positions.last, last <= count / 4 { positions.append(last * 4) }
        positions.append(count)
        return Set(positions.suffix(capacity))
    }

    private static func prefixFingerprints(_ events: [TasteEvent], positions: Set<Int>) -> [Int: Data]? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var hash = SHA256()
        var result: [Int: Data] = [:]
        for (index, event) in events.enumerated() {
            if index.isMultiple(of: 64), Task.isCancelled { return nil }
            guard let bytes = try? encoder.encode(event) else { return nil }
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { hash.update(bufferPointer: $0) }
            hash.update(data: bytes)
            if positions.contains(index + 1) { result[index + 1] = Data(hash.finalize()) }
        }
        return result
    }
}

import CryptoKit
import Darwin
import Foundation

/// A non-executable, private file format. Digests detect corruption, not
/// authorship; scoped path/shape validation is required even for valid digests.
enum PrivateWardrobeArchive {
    enum Root: String, Codable, CaseIterable, Sendable {
        case wardrobe, collections, drafts
    }

    struct Location: Codable, Equatable, Hashable, Sendable {
        let root: Root
        let name: String

        var components: [String] { name.split(separator: "/", omittingEmptySubsequences: false).map(String.init) }
        var key: String { root.rawValue + "/" + name }

        var isAllowed: Bool {
            let parts = components
            guard name.utf8.count <= 200, (1...2).contains(parts.count),
                  parts.allSatisfy({ part in
                      !part.isEmpty && !part.hasPrefix(".") &&
                          part.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0)
                              || (97...122).contains($0) || [UInt8(45), 46, 95].contains($0) }
                  }) else { return false }
            switch root {
            case .collections:
                return parts == ["personal-collections.json"]
            case .drafts:
                return parts == ["draft-v1.json"] ||
                    (parts.count == 2 && UUID(uuidString: parts[0]) != nil &&
                     ["original.jpg", "original-thumb.jpg", "cutout-v1.png", "cutout-v1-thumb.png",
                      "source-image"].contains(parts[1]))
            case .wardrobe:
                if parts.count == 2, parts[0] == "PrivateWearJournal" {
                    return Self.matches(parts[1], "^" + Self.uuid + #"\.jpg$"#)
                }
                guard parts.count == 1 else { return false }
                if ["wardrobe.json", "signature-looks-v1.json"].contains(name) { return true }
                let id = Self.uuid
                return Self.matches(name, "^" + id + #"(?:-thumb)?\.jpg$"#)
                    || Self.matches(name, "^" + id + #"-source-v1$"#)
                    || Self.matches(name, "^" + id + "(?:-cutout-v1)(?:-adaptive-" + id + #")?(?:-thumb)?\.png$"#)
            }
        }

        private static let uuid = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
        private static func matches(_ name: String, _ pattern: String) -> Bool {
            name.range(of: pattern, options: .regularExpression) != nil
        }
    }

    struct Entry: Codable, Equatable, Sendable {
        let location: Location
        let count: UInt64
        let sha256: String
    }

    struct Manifest: Codable, Equatable, Sendable {
        let version: Int
        let entries: [Entry]
    }

    struct Verified: Sendable {
        fileprivate let manifest: Manifest
        fileprivate let directory: URL
        var entries: [Entry] { manifest.entries }

        func file(_ location: Location) -> URL? {
            guard location.isAllowed, manifest.entries.contains(where: { $0.location == location }) else { return nil }
            return directory.appending(path: location.key)
        }
    }

    typealias Roots = [Root: URL]

    enum Failure: Error, Equatable {
        case unrecognized, invalidManifest, invalidPath, checksumMismatch, missingWardrobe
        case sourceChanged, tooLarge, existingTransaction, denied, emptyArchive
    }

    static let wardrobeManifest = Location(root: .wardrobe, name: "wardrobe.json")
    private static let magic = Data("WTBAK1\r\n".utf8)
    private static let maxManifest = 2 * 1_024 * 1_024
    private static let maxEntry = UInt64(256 * 1_024 * 1_024)
    private static let maxTotal = UInt64(4 * 1_024 * 1_024) * 1_024
    private static let maxFiles = 12_000
    private static let chunkSize = 128 * 1_024

    static func export(from roots: Roots, to destination: URL,
                       including include: (Location) -> Bool = { _ in true }) throws -> Manifest {
        let files = try enumerate(roots).filter { include($0.0) }
        guard !files.isEmpty else { throw Failure.emptyArchive }
        guard files.map(\.0).contains(wardrobeManifest) else { throw Failure.missingWardrobe }
        let entries = try files.map { (location, url) in
            let count = try fileSize(url)
            guard (1...maxEntry).contains(count) else { throw Failure.tooLarge }
            let digest = try hash(url, count: count)
            return Entry(location: location, count: count, sha256: digest.hex)
        }
        let manifest = Manifest(version: 1, entries: entries)
        try validate(manifest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(manifest)
        guard payload.count <= maxManifest else { throw Failure.tooLarge }
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let work = directory.appending(path: UUID().uuidString + ".partial")
        guard FileManager.default.createFile(atPath: work.path, contents: nil) else { throw Failure.denied }
        defer { try? FileManager.default.removeItem(at: work) }
        let output = try FileHandle(forWritingTo: work)
        defer { try? output.close() }
        try output.write(contentsOf: magic)
        var big = UInt64(payload.count).bigEndian
        try output.write(contentsOf: withUnsafeBytes(of: &big) { Data($0) })
        try output.write(contentsOf: Data(SHA256.hash(data: payload)))
        try output.write(contentsOf: payload)
        for (index, (_, url)) in files.enumerated() {
            let entry = entries[index]
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            let hash = try transfer(count: entry.count, from: input, to: output)
            guard hash.hex == entry.sha256, try input.read(upToCount: 1)?.isEmpty ?? true else {
                throw Failure.sourceChanged
            }
        }
        try output.synchronize()
        try FileManager.default.moveItem(at: work, to: destination)
        return manifest
    }

    /// The caller owns a fresh private staging location and deletes it on
    /// dismissal. No file read here ever points into the live wardrobe.
    static func preflight(_ archive: URL, staging: URL,
                          validateData: (Verified) throws -> Void) throws -> Verified {
        let source = try FileHandle(forReadingFrom: archive)
        defer { try? source.close() }
        guard try readExactly(magic.count, source) == magic else { throw Failure.unrecognized }
        let length = try readExactly(8, source).reduce(UInt64.zero) { ($0 << 8) | UInt64($1) }
        guard length > 0, length <= UInt64(maxManifest) else { throw Failure.tooLarge }
        let checksum = try readExactly(32, source)
        let data = try readExactly(Int(length), source)
        guard checksum == Data(SHA256.hash(data: data)) else { throw Failure.checksumMismatch }
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        try validate(manifest)
        guard !FileManager.default.fileExists(atPath: staging.path) else { throw Failure.denied }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: staging) } }
        for entry in manifest.entries {
            let target = staging.appending(path: entry.location.key)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw Failure.denied }
            let file = try FileHandle(forWritingTo: target)
            defer { try? file.close() }
            guard try transfer(count: entry.count, from: source, to: file).hex == entry.sha256 else {
                throw Failure.checksumMismatch
            }
        }
        guard try source.read(upToCount: 1)?.isEmpty ?? true else { throw Failure.invalidManifest }
        let verified = Verified(manifest: manifest, directory: staging)
        try validateData(verified)
        complete = true
        return verified
    }

    private static func validate(_ manifest: Manifest) throws {
        guard manifest.version == 1, !manifest.entries.isEmpty, manifest.entries.count <= maxFiles else {
            throw Failure.invalidManifest
        }
        var total: UInt64 = 0
        var seen = Set<String>()
        for entry in manifest.entries {
            guard entry.location.isAllowed, seen.insert(entry.location.key.lowercased()).inserted else { throw Failure.invalidPath }
            guard (1...maxEntry).contains(entry.count), entry.count <= maxTotal - total else { throw Failure.tooLarge }
            total += entry.count
            guard entry.sha256.utf8.count == 64, entry.sha256.utf8.allSatisfy({
                (48...57).contains($0) || (97...102).contains($0)
            }) else { throw Failure.invalidManifest }
        }
        guard manifest.entries.contains(where: { $0.location == wardrobeManifest }) else { throw Failure.missingWardrobe }
    }

    private static func enumerate(_ roots: Roots) throws -> [(Location, URL)] {
        let manager = FileManager.default
        var result: [(Location, URL)] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        for (root, directory) in roots {
            guard manager.fileExists(atPath: directory.path) else { continue }
            guard try safeDirectory(directory) else { throw Failure.invalidPath }
            let first = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
            for url in first {
                let name = url.lastPathComponent
                let location = Location(root: root, name: name)
                let values = try url.resourceValues(forKeys: Set(keys))
                if location.isAllowed {
                    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.invalidPath }
                    result.append((location, url))
                } else if (root == .drafts && UUID(uuidString: name) != nil)
                            || (root == .wardrobe && name == "PrivateWearJournal") {
                    guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.invalidPath }
                    let children = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
                    for child in children {
                        let location = Location(root: root, name: name + "/" + child.lastPathComponent)
                        guard location.isAllowed else { continue }
                        let v = try child.resourceValues(forKeys: Set(keys))
                        guard v.isRegularFile == true, v.isSymbolicLink != true else { throw Failure.invalidPath }
                        result.append((location, child))
                    }
                }
                guard result.count <= maxFiles else { throw Failure.tooLarge }
            }
        }
        return result.sorted { $0.0.key < $1.0.key }
    }

    fileprivate static func safeDirectory(_ directory: URL) throws -> Bool {
        let v = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return v.isDirectory == true && v.isSymbolicLink != true
    }

    fileprivate static func fileSize(_ url: URL) throws -> UInt64 {
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard v.isRegularFile == true, v.isSymbolicLink != true,
              let count = v.fileSize, count >= 0 else { throw Failure.invalidPath }
        return UInt64(count)
    }

    fileprivate static func hash(_ url: URL, count: UInt64) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let digest = try transfer(count: count, from: file, to: nil)
        guard try file.read(upToCount: 1)?.isEmpty ?? true else { throw Failure.sourceChanged }
        return digest
    }

    private static func transfer(count: UInt64, from input: FileHandle, to output: FileHandle?) throws -> SHA256.Digest {
        var hash = SHA256()
        var pending = count
        while pending > 0 {
            let data = try readExactly(Int(min(pending, UInt64(chunkSize))), input)
            try output?.write(contentsOf: data)
            hash.update(data: data)
            pending -= UInt64(data.count)
        }
        return hash.finalize()
    }

    private static func readExactly(_ count: Int, _ handle: FileHandle) throws -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            guard let data = try handle.read(upToCount: count - result.count), !data.isEmpty else {
                throw Failure.invalidManifest
            }
            result.append(data)
        }
        return result
    }
}

private extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

extension PrivateWardrobeArchive {
    /// Managed files are replaced individually using atomic same-directory
    /// renames. Multiple app directories aren't one atomic filesystem object.
    /// A durable local rollback journal permits recovery before stores load.
    enum Restore {
        fileprivate struct Before: Codable, Equatable, Sendable {
            let location: Location
            let count: UInt64?
            let sha256: String?
        }

        fileprivate struct Intent: Codable, Equatable, Sendable {
            let version: Int
            let originals: [Before]
        }

        /// Call at startup using the same fixed app-owned destination roots,
        /// before any consumer opens wardrobe, collections, or draft data.
        @discardableResult
        static func recoverIfNeeded(roots: Roots, journal: URL) throws -> Bool {
            guard pathExists(journal) else { return false }
            guard try safeDirectory(journal) else { throw Failure.invalidPath }
            let intentURL = journal.appending(path: "intent.json")
            guard pathExists(intentURL) else {
                // Commit records are installed before any live file is changed.
                // A successfully committed marker wins over an interrupted cleanup.
                try retire(journal)
                return false
            }
            if pathExists(journal.appending(path: "complete")) {
                try retire(journal)
                return true
            }
            guard try fileSize(intentURL) <= UInt64(maxManifest) else { throw Failure.invalidManifest }
            let intent = try JSONDecoder().decode(Intent.self, from: Data(contentsOf: intentURL))
            try rollback(intent, roots: roots, journal: journal)
            try retire(journal)
            return false
        }

        /// The confirmation is synchronous and separate from parsing/extraction.
        /// Caller must also quiesce in-memory writers or apply at next startup.
        static func apply(_ archive: Verified, roots: Roots, journal: URL,
                          approved: Bool, afterWrite: ((Int) throws -> Void)? = nil) throws {
            guard approved else { throw Failure.denied }
            guard !pathExists(journal) else { throw Failure.existingTransaction }
            let fm = FileManager.default
            let managed = archive.entries
            for entry in managed {
                let staged = archive.directory.appending(path: entry.location.key)
                guard try fileSize(staged) == entry.count, try hash(staged, count: entry.count).hex == entry.sha256 else {
                    throw Failure.checksumMismatch
                }
                _ = try target(entry.location, roots: roots, create: false)
            }
            try fm.createDirectory(at: journal, withIntermediateDirectories: true)
            let originals = journal.appending(path: "originals", directoryHint: .isDirectory)
            try fm.createDirectory(at: originals, withIntermediateDirectories: false)
            var retained: [Before] = []
            let intentURL = journal.appending(path: "intent.json")
            do {
                for (index, entry) in managed.enumerated() {
                    let destination = try target(entry.location, roots: roots, create: false)
                    if pathExists(destination) {
                        let count = try fileSize(destination)
                        let prior = originals.appending(path: String(index))
                        try fm.copyItem(at: destination, to: prior)
                        let digest = try hash(prior, count: count).hex
                        try sync(prior)
                        retained.append(.init(location: entry.location, count: count, sha256: digest))
                    } else {
                        retained.append(.init(location: entry.location, count: nil, sha256: nil))
                    }
                }
                try syncDirectory(originals)
                let intent = Intent(version: 1, originals: retained)
                let bytes = try JSONEncoder().encode(intent)
                guard bytes.count <= maxManifest else { throw Failure.tooLarge }
                try bytes.write(to: intentURL, options: .atomic)
                try sync(intentURL)
                try syncDirectory(journal)
                try syncDirectory(journal.deletingLastPathComponent())
                for (index, entry) in managed.enumerated() {
                    let staged = archive.directory.appending(path: entry.location.key)
                    let destination = try target(entry.location, roots: roots, create: true)
                    try atomicCopy(staged, destination: destination)
                    try afterWrite?(index + 1)
                }
                let complete = journal.appending(path: "complete")
                try Data([1]).write(to: complete, options: .atomic)
                try sync(complete)
                try syncDirectory(journal)
            } catch {
                if pathExists(intentURL) {
                    // A visible commit marker means recovery retained the newly
                    // installed files, even if its final durability check failed.
                    // Otherwise the originals were restored; propagate the error.
                    if try recoverIfNeeded(roots: roots, journal: journal) { return }
                } else {
                    try? fm.removeItem(at: journal)
                }
                throw error
            }
            // Cleanup is optional once the commit marker is durable (startup
            // will retry). Never report a failed restore after it committed.
            try? retire(journal)
        }

        private static func retire(_ journal: URL) throws {
            // Moving out of the active namespace is one same-volume rename.
            // If cleanup is interrupted, the original marker is never half deleted.
            let folder = journal.deletingLastPathComponent()
            let retired = folder.appending(path: ".wearthis-retired-" + UUID().uuidString)
            try FileManager.default.moveItem(at: journal, to: retired)
            try syncDirectory(folder)
            try? FileManager.default.removeItem(at: retired)
        }

        private static func rollback(_ intent: Intent, roots: Roots, journal: URL) throws {
            guard intent.version == 1, !intent.originals.isEmpty, intent.originals.count <= maxFiles else {
                throw Failure.invalidManifest
            }
            let fm = FileManager.default
            let originals = journal.appending(path: "originals", directoryHint: .isDirectory)
            guard try safeDirectory(originals) else { throw Failure.invalidPath }
            var paths = Set<String>()
            for (index, entry) in intent.originals.enumerated() {
                guard paths.insert(entry.location.key.lowercased()).inserted else { throw Failure.invalidPath }
                _ = try target(entry.location, roots: roots, create: false)
                if let count = entry.count, let digest = entry.sha256 {
                    let data = originals.appending(path: String(index))
                    guard try fileSize(data) == count, try hash(data, count: count).hex == digest else {
                        throw Failure.checksumMismatch
                    }
                } else if entry.sha256 != nil || entry.count != nil {
                    throw Failure.invalidManifest
                }
            }
            for (index, entry) in intent.originals.enumerated() {
                let output = try target(entry.location, roots: roots, create: entry.count != nil)
                if entry.count != nil {
                    try atomicCopy(originals.appending(path: String(index)), destination: output)
                } else if pathExists(output) {
                    // Reject link, directory or device removal.
                    _ = try fileSize(output)
                    try fm.removeItem(at: output)
                    try syncDirectory(output.deletingLastPathComponent())
                }
            }
        }

        private static func target(_ location: Location, roots: Roots, create: Bool) throws -> URL {
            guard location.isAllowed, var target = roots[location.root] else { throw Failure.invalidPath }
            let components = [String?](repeating: nil, count: 1) + location.components.dropLast().map { Optional($0) }
            for component in components {
                if let component { target = target.appending(path: component, directoryHint: .isDirectory) }
                if pathExists(target) {
                    guard try safeDirectory(target) else { throw Failure.invalidPath }
                } else if create {
                    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                    guard try safeDirectory(target) else { throw Failure.invalidPath }
                }
            }
            target = target.appending(path: location.components.last ?? "")
            if pathExists(target) { _ = try fileSize(target) }
            return target
        }

        private static func atomicCopy(_ source: URL, destination: URL) throws {
            let temporary = destination.deletingLastPathComponent().appending(path: ".wearthis-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try FileManager.default.copyItem(at: source, to: temporary)
            try sync(temporary)
            let result = temporary.withUnsafeFileSystemRepresentation { a in
                destination.withUnsafeFileSystemRepresentation { b -> Int32 in
                    guard let a, let b else { return -1 }
                    return Darwin.rename(a, b)
                }
            }
            guard result == 0 else { throw Failure.denied }
            try syncDirectory(destination.deletingLastPathComponent())
        }

        private static func syncDirectory(_ url: URL) throws {
            let handle = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return Darwin.open(path, O_RDONLY)
            }
            guard handle >= 0 else { throw Failure.denied }
            defer { Darwin.close(handle) }
            guard Darwin.fsync(handle) == 0 else { throw Failure.denied }
        }

        private static func sync(_ url: URL) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.synchronize()
        }

        private static func pathExists(_ url: URL) -> Bool {
            var info = stat()
            return url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return false }
                return lstat(path, &info) == 0
            }
        }
    }
}

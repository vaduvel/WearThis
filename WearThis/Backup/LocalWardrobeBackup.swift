import Foundation

/// Fixed app-owned paths; no backup content decides where it is restored.
struct LocalWardrobeBackup: Sendable {
    typealias Archive = PrivateWardrobeArchive
    let roots: Archive.Roots
    let working: URL

    struct Counts: Equatable, Sendable {
        let garments: Int
        let wearRecords: Int
        let files: Int
    }

    struct Pending: Equatable, Sendable {
        let archive: URL
        let counts: Counts
    }

    enum StartupResult: Sendable { case notNeeded, restored, recovered, blocked }

    @MainActor static var forPrivateBuild: Self? {
        #if WEARTHIS_PRIVATE_BETA
        let namespace: String
        if UnifiedRuntime.enabled {
            namespace = "WearThisUnified"
        } else if Bundle.main.bundleIdentifier == "ro.wearthis.ios.beta" {
            namespace = "WearThisPrivateBeta"
        } else {
            return nil
        }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains(where: {
            $0.hasPrefix("-wearthis-qa-") || $0.hasPrefix("-wearthis-taxonomy-qa")
        }), !SmartImportQA.active else { return nil }
        #endif
        let support = URL.applicationSupportDirectory
        return .init(roots: [
            .wardrobe: support.appending(path: namespace, directoryHint: .isDirectory),
            .collections: support.appending(path: "WearThis", directoryHint: .isDirectory),
            .drafts: support.appending(path: namespace + "Import", directoryHint: .isDirectory)
        ], working: support.appending(path: namespace + "Backup", directoryHint: .isDirectory))
        #else
        return nil
        #endif
    }

    var hasStartupWork: Bool {
        exists(pendingArchive) || exists(journal)
    }

    var incomingDirectory: URL { working.appending(path: "prepared", directoryHint: .isDirectory) }
    var exportDirectory: URL { working.appending(path: "exports", directoryHint: .isDirectory) }
    private var pendingArchive: URL { working.appending(path: "pending.wearthis-backup") }
    private var journal: URL { working.appending(path: "restore-journal", directoryHint: .isDirectory) }
    var safetyArchive: URL { working.appending(path: "previous-before-restore.wearthis-backup") }

    func exportCurrent() throws -> URL {
        let folder = exportDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let url = folder.appending(path: "WearThis.wearthis-backup")
        do {
            try exportTypedSnapshot(to: url)
            _ = try inspect(url)
            return url
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func protectBeforeCanonicalEnrichment() throws {
        let recovery = working.appending(path: "before-canonical-enrichment.wearthis-backup")
        if exists(recovery) {
            _ = try inspect(recovery)
            return
        }
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        // Validate the existing export before pointing the recovery path at it.
        let exported = try exportCurrent()
        try FileManager.default.moveItem(at: exported, to: recovery)
        try? FileManager.default.removeItem(at: exported.deletingLastPathComponent())
    }

    func prepare(_ external: URL) throws -> Pending {
        let granted = external.startAccessingSecurityScopedResource()
        defer { if granted { external.stopAccessingSecurityScopedResource() } }
        let metadata = try external.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
              let count = metadata.fileSize, count > 0, Int64(count) <= 4_300_000_000 else {
            throw Archive.Failure.tooLarge
        }
        let folder = incomingDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let local = folder.appending(path: "verified.wearthis-backup")
        do {
            try FileManager.default.copyItem(at: external, to: local)
            return Pending(archive: local, counts: try inspect(local))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Does not touch live files. The app closes its stores on restart; its
    /// boot gate revalidates the private copy and completes the transaction then.
    func schedule(_ pending: Pending, confirmed: Bool) throws {
        guard confirmed, pending.archive.deletingLastPathComponent().deletingLastPathComponent() == incomingDirectory,
              !hasStartupWork else { throw Archive.Failure.denied }
        guard try inspect(pending.archive) == pending.counts else { throw Archive.Failure.checksumMismatch }
        try FileManager.default.moveItem(at: pending.archive, to: pendingArchive)
        try? FileManager.default.removeItem(at: pending.archive.deletingLastPathComponent())
    }

    var hasSafetyArchive: Bool { exists(safetyArchive) }

    func cancelScheduled() throws {
        guard !exists(journal) else { throw Archive.Failure.existingTransaction }
        if exists(pendingArchive) { try FileManager.default.removeItem(at: pendingArchive) }
    }

    func discardPrepared(_ pending: Pending) {
        let parent = pending.archive.deletingLastPathComponent()
        guard parent.deletingLastPathComponent() == incomingDirectory else { return }
        try? FileManager.default.removeItem(at: parent)
    }

    /// Called off the main actor before views that write any managed data mount.
    func completeAtStartup() -> StartupResult {
        let interrupted = exists(journal)
        do {
            let previousCommitted = try Archive.Restore.recoverIfNeeded(roots: roots, journal: journal)
            if interrupted {
                // A previously interrupted request never retries itself.
                if exists(pendingArchive) { try FileManager.default.removeItem(at: pendingArchive) }
                return previousCommitted ? .restored : .recovered
            }
            guard exists(pendingArchive) else { return .notNeeded }
            let stage = working.appending(path: "stage-" + UUID().uuidString, directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: stage) }
            let verified = try Archive.preflight(pendingArchive, staging: stage) { _ = try Self.counts($0) }
            if let wardrobe = roots[.wardrobe], exists(wardrobe.appending(path: "wardrobe.json")) {
                let safety = working.appending(path: UUID().uuidString + ".wearthis-backup")
                defer { try? FileManager.default.removeItem(at: safety) }
                try exportTypedSnapshot(to: safety)
                if exists(safetyArchive) {
                    _ = try FileManager.default.replaceItemAt(safetyArchive, withItemAt: safety)
                } else {
                    try FileManager.default.moveItem(at: safety, to: safetyArchive)
                }
            }
            // Consume the owner's approval before writes. An interruption can
            // recover, but it can never restart the destructive request itself.
            try FileManager.default.removeItem(at: pendingArchive)
            try Archive.Restore.apply(verified, roots: roots, journal: journal, approved: true)
            return .restored
        } catch {
            if exists(journal) { return .blocked }
            if exists(pendingArchive) {
                do { try FileManager.default.removeItem(at: pendingArchive) }
                catch { return .blocked }
            }
            return .recovered
        }
    }

    private func inspect(_ url: URL) throws -> Counts {
        let stage = working.appending(path: "preflight-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: stage) }
        var result: Counts?
        _ = try Archive.preflight(url, staging: stage) { result = try Self.counts($0) }
        guard let result else { throw Archive.Failure.invalidManifest }
        return result
    }

    private func exportTypedSnapshot(to url: URL) throws {
        guard let directory = roots[.wardrobe] else { throw Archive.Failure.missingWardrobe }
        let wardrobe = try Self.rawWardrobe(directory.appending(path: "wardrobe.json"))
        let livePhotos = Set(wardrobe.wearJournal.compactMap(\.photoID).map { "PrivateWearJournal/" + $0.uuidString + ".jpg" })
        _ = try Archive.export(from: roots, to: url) {
            !$0.name.hasPrefix("PrivateWearJournal/") || livePhotos.contains($0.name)
        }
    }

    private static func rawWardrobe(_ url: URL) throws -> WearThisData {
        let attributes = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let count = attributes.fileSize, (1...67_108_864).contains(count) else { throw Archive.Failure.tooLarge }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        struct KnownManifest: Decodable {
            struct Identity: Decodable { let id: UUID }
            let garments: [Identity]
        }
        let decoder = JSONDecoder()
        // Use the same strict decoding contract as WardrobeStore.
        _ = try decoder.decode(KnownManifest.self, from: bytes)
        return try decoder.decode(WearThisData.self, from: bytes)
    }

    private static func counts(_ snapshot: Archive.Verified) throws -> Counts {
        guard let manifest = snapshot.file(Archive.wardrobeManifest) else { throw Archive.Failure.missingWardrobe }
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "+inf", negativeInfinity: "-inf", nan: "nan")
        let wardrobe = try rawWardrobe(manifest)
        guard Set(wardrobe.garments.map(\.id)).count == wardrobe.garments.count,
              Set(wardrobe.wearHistory.map(\.id)).count == wardrobe.wearHistory.count else {
            throw Archive.Failure.invalidManifest
        }
        let files = Set(snapshot.entries.map(\.location))
        for garment in wardrobe.garments {
            let ids = (garment.photoID.map { [$0] } ?? []) + (garment.priorPhotos?.map(\.id) ?? [])
            guard ids.allSatisfy({ files.contains(.init(root: .wardrobe, name: $0.uuidString + ".jpg")) }) else {
                throw Archive.Failure.invalidManifest
            }
        }
        if let source = snapshot.file(.init(root: .collections, name: "personal-collections.json")) {
            try PersonalCollectionsStore.validateBackup(try Data(contentsOf: source, options: .mappedIfSafe))
        }
        if let source = snapshot.file(.init(root: .drafts, name: "draft-v1.json")) {
            try GarmentImportBatch.validateBackup(try Data(contentsOf: source, options: .mappedIfSafe), files: files)
        }
        if let source = snapshot.file(.init(root: .wardrobe, name: "signature-looks-v1.json")) {
            let signatures = try decoder.decode(SignatureLookArchive.self, from: Data(contentsOf: source, options: .mappedIfSafe))
            guard signatures.version == 1, Set(signatures.looks.map(\.id)).count == signatures.looks.count else {
                throw Archive.Failure.invalidManifest
            }
        }
        guard Set(wardrobe.favoriteOutfits.map(\.id)).count == wardrobe.favoriteOutfits.count,
              Set(wardrobe.wearJournal.map(\.id)).count == wardrobe.wearJournal.count,
              wardrobe.wearJournal.compactMap(\.photoID).allSatisfy({
                  files.contains(.init(root: .wardrobe, name: "PrivateWearJournal/" + $0.uuidString + ".jpg"))
              }) else { throw Archive.Failure.invalidManifest }
        return Counts(garments: wardrobe.garments.count, wearRecords: wardrobe.wearHistory.count, files: snapshot.entries.count)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

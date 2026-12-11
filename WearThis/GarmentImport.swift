import PhotosUI
import SwiftUI

struct GarmentFileImport {
    let id: UUID
    let category: GarmentCategory
    let photoURL: URL
    var seasons: Set<WearSeason>?
    var palette: [FashionSwatch]?
    var paletteEstimated = false
    var reviewed: Garment?
    var evidence: GarmentVisualEvidence?
    var cutoutURL: URL?
    var originalSourceURL: URL?
    var showsOriginal = false
}

struct GarmentImportSource {
    let prepare: @MainActor () async throws -> PreparedGarmentPhoto

    static func library(_ item: PhotosPickerItem) -> Self {
        Self {
            guard let input = try await item.loadTransferable(type: ImportedGarmentPhoto.self) else {
                throw GarmentImages.ImageError.unreadable
            }
            let url = input.url
            defer { try? FileManager.default.removeItem(at: url) }
            return try await Task.detached(priority: .userInitiated) {
                try GarmentImages.prepare(at: url)
            }.value
        }
    }

    static func camera(_ data: Data) -> Self {
        Self {
            try await Task.detached(priority: .userInitiated) {
                try GarmentImages.prepare(cameraData: data)
            }.value
        }
    }
}

final class GarmentPhotoWorkspace: Sendable {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: "wearthis-edit-\(UUID().uuidString)", directoryHint: .isDirectory)

    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct StagedGarmentPhoto: Codable, Sendable {
    struct Image: Codable, Sendable {
        let full: URL
        let thumbnail: URL

        fileprivate init(relocating image: Self, to folder: URL) {
            full = folder.appending(path: image.full.lastPathComponent)
            thumbnail = folder.appending(path: image.thumbnail.lastPathComponent)
        }

        init(data: Data, name: String, directory: URL, transparent: Bool = false) throws {
            let suffix = transparent ? "png" : "jpg"
            full = directory.appending(path: "\(name).\(suffix)")
            thumbnail = directory.appending(path: "\(name)-thumb.\(suffix)")
            try data.write(to: full)
            try GarmentImages.thumbnail(from: data, preserveAlpha: transparent).write(to: thumbnail)
        }
    }

    let original: Image
    let cutout: Image?
    let originalSourceURL: URL?
    let directory: URL
    let palette: [FashionSwatch]
    let paletteEstimated: Bool
    let cutoutNeedsReview: Bool
    let revision: UUID
    let digest: String
    let similarity: PhotoSimilaritySignature?

    fileprivate init(relocating photo: Self, to workspace: URL) {
        let folder = workspace.appending(path: photo.directory.lastPathComponent, directoryHint: .isDirectory)
        directory = folder
        original = Image(relocating: photo.original, to: folder)
        cutout = photo.cutout.map { Image(relocating: $0, to: folder) }
        originalSourceURL = photo.originalSourceURL.map { folder.appending(path: $0.lastPathComponent) }
        palette = photo.palette
        paletteEstimated = photo.paletteEstimated
        cutoutNeedsReview = photo.cutoutNeedsReview
        revision = photo.revision
        digest = photo.digest
        similarity = photo.similarity
    }

    init(_ prepared: PreparedGarmentPhoto, in workspace: URL, revision: UUID = UUID()) throws {
        self.revision = revision
        directory = workspace.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        palette = prepared.palette
        paletteEstimated = prepared.paletteEstimated
        cutoutNeedsReview = prepared.cutoutNeedsReview
        digest = GarmentVisualEvidence.fingerprint(prepared.original)
        similarity = PhotoSimilaritySignature.from(prepared.original)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            original = try Image(data: prepared.original, name: "original", directory: directory)
            if let source = prepared.sourceBytes, source != prepared.original {
                let url = directory.appending(path: "source-image")
                try source.write(to: url)
                originalSourceURL = url
            } else {
                originalSourceURL = nil
            }
            if let data = prepared.cutout {
                cutout = try? Image(data: data, name: "cutout-v1", directory: directory, transparent: true)
            } else {
                cutout = nil
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

enum GarmentImportReviewReason: String, CaseIterable, Identifiable {
    case category, primaryColor, subtype, duplicate, multipleGarments
    var id: String { rawValue }
    var label: String {
        switch self {
        case .category: "Categorie"
        case .primaryColor: "Culoare"
        case .subtype: "Tipul piesei"
        case .duplicate: "Posibil duplicat"
        case .multipleGarments: "Posibil mai multe piese"
        }
    }
}

struct GarmentImportEntry: Identifiable {
    var id: UUID { draft.garment.id }
    var category: GarmentCategory { draft.garment.category }
    var seasons: Set<WearSeason>? { draft.garment.seasons }
    var draft: GarmentAttributeDraft
    var photo: StagedGarmentPhoto?
    var useOriginal = false
    var failed = false
    var processing = false
    var allowDuplicate = false
    private(set) var betaReviewed = false
    // A close rank is not proof of an error. Ask only when the item identity
    // is unclear or no primary color can be proposed, not on fine-grained ties.
    var requiredBetaReviewFields: Set<GarmentAttribute> {
        guard !betaReviewed, draft.assessment?.usesBetaPipeline == true else { return [] }
        var result = Set<GarmentAttribute>()
        if draft.betaReviewFields.contains(.category) { result.insert(.category) }
        let ontologyPrimary = draft.garment.resolvedOntology?.colors?.primary
        let confirmedFamily = ontologyPrimary?.source == .userConfirmed && ontologyPrimary?.familyID != "other"
        if draft.garment.color == .other && !draft.protects(.color) && !confirmedFamily { result.insert(.color) }
        return result
    }
    var requiresBetaReview: Bool { !requiredBetaReviewFields.isEmpty }
    fileprivate mutating func setBetaReviewed(_ value: Bool) { betaReviewed = value }
    fileprivate var source: GarmentImportSource?

    var image: StagedGarmentPhoto.Image? {
        useOriginal ? photo?.original : photo?.cutout ?? photo?.original
    }

}

struct GarmentImportContext: Sendable {
    let analyzer: GarmentPhotoAnalysis
    var history = GarmentCorrectionHistory()
    var existingDigests: Set<String> = []
    var existingPhotoURLs: [URL] = []
    var enhanced: WearThisEnhancedImport? = nil

    func assess(_ photo: StagedGarmentPhoto, cached: GarmentVisualEvidence? = nil) async -> GarmentPhotoAssessment {
        await analyzer.assess(at: photo.original.full, revision: photo.revision, digest: photo.digest,
                              palette: photo.palette, estimated: photo.paletteEstimated, cached: cached, history: history)
    }
}

/// Serial import backpressure; the injectable clock/state keep tests free of device heat.
struct ImportThermalBackpressure {
    let thermalState: @MainActor () -> ProcessInfo.ThermalState
    let wait: @MainActor () async throws -> Void
    let maximumWaits: Int

    static let device = Self(thermalState: { ProcessInfo.processInfo.thermalState },
                             wait: { try await Task.sleep(for: .seconds(2)) }, maximumWaits: 15)

    @MainActor var allowsHeavyWork: Bool {
        switch thermalState() {
        case .nominal, .fair: true
        case .serious, .critical: false
        @unknown default: false
        }
    }
}

@MainActor
@Observable
final class GarmentImportBatch {
    static let maximumPhotos = 24

    private(set) var entries: [GarmentImportEntry] = []
    private(set) var isWorking = false
    private(set) var isCooling = false
    private var deferredThermalIDs: Set<UUID> = []
    private var acceptedStudioColorTokens: [UUID: UUID] = [:]
    private var enhancedTasks: [UUID: (UUID, Task<Void, Never>)] = [:]
    private let backpressure: ImportThermalBackpressure
    var canResumeQueuedPhotos: Bool {
        !isWorking && entries.contains { $0.source != nil && deferredThermalIDs.contains($0.id) }
    }
    private var operation = UUID()
    private var existingDigests: Set<String> = []
    private var existingSimilarities: [URL: PhotoSimilaritySignature] = [:]
    private let requiresDuplicateReview: Bool
    private let directory: URL
    private let persistent: Bool
    private(set) var persistenceError = false
    private(set) var savedEntries: [SavedEntry] = []
    private(set) var removedCount = 0
    private(set) var isBatchSession = false
    var savedCount: Int { savedEntries.count }

    struct SavedEntry: Codable, Identifiable {
        let id: UUID
        let category: GarmentCategory
        let subtype: FashionSubtype?
    }

    private struct Snapshot: Codable {
        struct Row: Codable {
            let draft: GarmentAttributeDraft
            let photo: StagedGarmentPhoto?
            let useOriginal: Bool
            let failed: Bool
            let allowDuplicate: Bool
            let reviewed: Bool
        }
        let rows: [Row]
        let saved: [SavedEntry]
        let removed: Int
        let isBatch: Bool
        let digests: Set<String>
    }

    nonisolated static func validateBackup(_ data: Data, files: Set<PrivateWardrobeArchive.Location>) throws {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "+inf", negativeInfinity: "-inf", nan: "nan")
        let snapshot = try decoder.decode(Snapshot.self, from: data)
        guard snapshot.rows.count <= 24, Set(snapshot.rows.map { $0.draft.garment.id }).count == snapshot.rows.count,
              snapshot.removed >= 0 else { throw PrivateWardrobeArchive.Failure.invalidManifest }
        for row in snapshot.rows {
            guard let photo = row.photo else { continue }
            let folder = photo.directory.lastPathComponent
            guard UUID(uuidString: folder) != nil else { throw PrivateWardrobeArchive.Failure.invalidPath }
            let urls = [photo.original.full, photo.original.thumbnail, photo.cutout?.full,
                        photo.cutout?.thumbnail, photo.originalSourceURL].compactMap { $0 }
            guard urls.allSatisfy({ files.contains(.init(root: .drafts, name: folder + "/" + $0.lastPathComponent)) }) else {
                throw PrivateWardrobeArchive.Failure.invalidManifest
            }
        }
    }

    init(requiresDuplicateReview: Bool = false, backpressure: ImportThermalBackpressure = .device,
         persistent: Bool = false, draftDirectory: URL? = nil) {
        self.requiresDuplicateReview = requiresDuplicateReview
        self.backpressure = backpressure
        self.persistent = persistent
        directory = persistent
            ? draftDirectory ?? URL.applicationSupportDirectory.appending(path: "WearThisPrivateBetaImport", directoryHint: .isDirectory)
            : FileManager.default.temporaryDirectory.appending(path: "wearthis-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        if persistent { restore() }
    }

    deinit { if !persistent { try? FileManager.default.removeItem(at: directory) } }

    private var manifest: URL { directory.appending(path: "draft-v1.json") }

    @discardableResult
    func persist() -> Bool {
        guard persistent else { return true }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try? folder.setResourceValues(resourceValues)
            let snapshot = Snapshot(rows: entries.map {
                .init(draft: $0.draft.batchSnapshot(), photo: $0.photo, useOriginal: $0.useOriginal,
                      failed: $0.failed || $0.processing || ($0.photo == nil && $0.source != nil),
                      allowDuplicate: $0.allowDuplicate, reviewed: $0.betaReviewed)
            }, saved: savedEntries, removed: removedCount, isBatch: isBatchSession, digests: existingDigests)
            let encoder = JSONEncoder()
            encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "+inf", negativeInfinity: "-inf", nan: "nan")
            try encoder.encode(snapshot).write(to: manifest, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            persistenceError = false
            return true
        } catch {
            persistenceError = true
            return false
        }
    }

    private func restore() {
        guard FileManager.default.fileExists(atPath: manifest.path) else { return }
        do {
            let decoder = JSONDecoder()
            decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "+inf", negativeInfinity: "-inf", nan: "nan")
            let snapshot = try decoder.decode(Snapshot.self, from: Data(contentsOf: manifest))
            entries = snapshot.rows.map { row in
                let stored = row.photo.map { StagedGarmentPhoto(relocating: $0, to: directory) }
                let photo = stored.flatMap { FileManager.default.isReadableFile(atPath: $0.original.full.path) ? $0 : nil }
                return GarmentImportEntry(draft: row.draft, photo: photo, useOriginal: row.useOriginal,
                    failed: row.failed || photo == nil, allowDuplicate: row.allowDuplicate, betaReviewed: row.reviewed)
            }
            savedEntries = snapshot.saved
            removedCount = snapshot.removed
            isBatchSession = snapshot.isBatch
            existingDigests = snapshot.digests
        } catch {
            persistenceError = true
        }
    }

    /// Reconcile a crash after the Wardrobe transaction but before the draft receipt.
    func reconcile(with store: WardrobeStore) {
        guard persistent else { return }
        let committed = Set(store.garments.map(\.id))
        let recovered = entries.filter { committed.contains($0.id) }
        guard !recovered.isEmpty else { return }
        recordSaved(recovered)
        existingDigests = store.smartImportContext.existingDigests
    }

    private func recordSaved(_ rows: [GarmentImportEntry]) {
        let previous = Set(savedEntries.map(\.id))
        savedEntries += rows.filter { !previous.contains($0.id) }.map {
            .init(id: $0.id, category: $0.category, subtype: $0.draft.garment.fashionAttributes?.subtype)
        }
        for row in rows { drop(row.id, removed: false) }
        persist()
    }

    func finishSession() {
        guard entries.isEmpty else { return }
        savedEntries = []
        removedCount = 0
        isBatchSession = false
        persist()
    }

    var readyCount: Int { entries.count(where: isReady) }

    func isDuplicate(_ entry: GarmentImportEntry) -> Bool {
        guard let digest = entry.photo?.digest else { return false }
        if existingDigests.contains(digest) { return true }
        return entries.prefix(while: { $0.id != entry.id }).contains { $0.photo?.digest == digest }
    }

    /// Advisory only; the exact-duplicate review gate is unchanged.
    func isNearDuplicate(_ entry: GarmentImportEntry) -> Bool {
        guard let signature = entry.photo?.similarity, !entry.allowDuplicate, !isDuplicate(entry) else { return false }
        if existingSimilarities.values.contains(where: { signature.isNearCopy(of: $0) }) { return true }
        return entries.prefix(while: { $0.id != entry.id }).contains {
            $0.photo?.similarity.map { signature.isNearCopy(of: $0) } ?? false
        }
    }

    func reviewReasons(_ entry: GarmentImportEntry) -> [GarmentImportReviewReason] {
        guard entry.photo != nil, !entry.failed, !entry.processing else { return [] }
        let fields = entry.requiredBetaReviewFields
        var reasons: [GarmentImportReviewReason] = []
        if entry.category == .unknown || fields.contains(.category) { reasons.append(.category) }
        if fields.contains(.color) { reasons.append(.primaryColor) }
        if requiresDuplicateReview && !entry.allowDuplicate && isDuplicate(entry) { reasons.append(.duplicate) }
        if entry.draft.enhancedMultiple == true { reasons.append(.multipleGarments) }
        return reasons
    }

    @discardableResult
    func completeReview(_ id: UUID) -> Bool {
        guard !isWorking, let index = index(of: id) else { return false }
        let row = entries[index]
        guard row.photo != nil, !row.failed, !row.processing, row.category != .unknown,
              !requiresDuplicateReview || !isDuplicate(row) || row.allowDuplicate else { return false }
        entries[index].setBetaReviewed(true)
        persist()
        return true
    }

    func isReady(_ entry: GarmentImportEntry) -> Bool {
        entry.image != nil && entry.category != .unknown && !entry.failed && !entry.processing
            && entry.draft.enhancedMultiple != true
            && (!requiresDuplicateReview || !isDuplicate(entry) || entry.allowDuplicate)
            && (!(entries.count > 1 || (persistent && isBatchSession)) || !entry.requiresBetaReview)
    }

    func entry(_ id: UUID) -> GarmentImportEntry? { entries.first { $0.id == id } }

    func add(_ sources: [GarmentImportSource], category: GarmentCategory = .unknown, familyID: String? = nil,
             seasons: Set<WearSeason>? = nil,
             context: GarmentImportContext = .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false)))) async {
        guard !isWorking, !sources.isEmpty, entries.count < Self.maximumPhotos else { return }
        let current = begin(context)
        defer { finish(current) }
        let additions = sources.prefix(Self.maximumPhotos - entries.count).map { source in
            var draft = GarmentAttributeDraft(garment: Garment(category: .unknown))
            var garment = draft.garment
            garment.category = category
            garment.seasons = seasons
            if let familyID, let taxonomy = CanonicalGarmentTaxonomy.shared {
                _ = garment.setCanonicalFamily(familyID, registry: taxonomy)
            }
            draft.edit(garment)
            return GarmentImportEntry(draft: draft, source: source)
        }
        entries += additions
        if entries.count > 1 { isBatchSession = true }
        persist()
        await process(additions.map(\.id), operation: current, context: context)
    }

    func resumeQueuedPhotos(context: GarmentImportContext) async {
        guard canResumeQueuedPhotos else { return }
        let queued = entries.filter { $0.source != nil && deferredThermalIDs.contains($0.id) }.map(\.id)
        let current = begin(context)
        defer { finish(current) }
        await process(queued, operation: current, context: context)
    }

    private func process(_ ids: [UUID], operation current: UUID, context: GarmentImportContext) async {
        // Read small thumbnails away from the main actor, only during a live
        // import. The cache uses current photo URLs (new revisions get new URLs).
        let urls = Set(context.existingPhotoURLs)
        existingSimilarities = existingSimilarities.filter { urls.contains($0.key) }
        let missing = urls.subtracting(existingSimilarities.keys)
        if !missing.isEmpty, backpressure.allowsHeavyWork {
            let worker = Task.detached(priority: .utility) {
                var signatures: [URL: PhotoSimilaritySignature] = [:]
                for url in missing.sorted(by: { $0.path < $1.path }) {
                    if Task.isCancelled { break }
                    if let signature = PhotoSimilaritySignature.from(url) { signatures[url] = signature }
                }
                return signatures
            }
            let found = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard isCurrent(current) else { return }
            existingSimilarities.merge(found) { _, new in new }
        }
        for (index, id) in ids.enumerated() {
            guard isCurrent(current) else { return }
            if !backpressure.allowsHeavyWork { deferredThermalIDs.formUnion(ids[index...]) }
            guard await awaitThermalCapacity(current) else { return }
            deferredThermalIDs.remove(id)
            await load(id, operation: current, context: context)
        }
    }

    /// The bounded wait tracks the same operation token, so resumed old tasks cannot
    /// start work or mark a new batch after interruption or dismissal.
    private func awaitThermalCapacity(_ current: UUID) async -> Bool {
        guard isCurrent(current) else { return false }
        if backpressure.allowsHeavyWork { return true }
        isCooling = true
        defer { if operation == current { isCooling = false } }
        for _ in 0..<max(0, backpressure.maximumWaits) {
            do { try await backpressure.wait() }
            catch { return false }
            guard isCurrent(current) else { return false }
            if backpressure.allowsHeavyWork {
                return true
            }
        }
        // Unprocessed sources and completed photos remain intact for explicit resume.
        return false
    }

    func canRetryPhoto(_ id: UUID) -> Bool {
        guard let row = entry(id) else { return false }
        return row.source != nil || (row.photo != nil && !row.failed && !row.betaReviewed)
    }

    func retry(_ id: UUID, replacingWith source: GarmentImportSource? = nil,
               context: GarmentImportContext = .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false))),
               compareOnly: Bool = false) async {
        guard !isWorking, let index = index(of: id) else { return }
        cancelEnhanced(id)
        if let source { entries[index].source = source }
        else if entries[index].betaReviewed && entries[index].source == nil && !entries[index].failed { return }
        let current = begin(context)
        defer { finish(current) }
        if entries[index].source != nil {
            await process([id], operation: current, context: context)
        } else if let photo = entries[index].photo {
            guard await awaitThermalCapacity(current), let index = self.index(of: id) else { return }
            entries[index].processing = true
            let assessment = await context.assess(photo, cached: entries[index].draft.assessment?.evidence)
            guard isCurrent(current), let index = self.index(of: id) else { return }
            entries[index].draft.updateAssessment(assessment, apply: !compareOnly)
            entries[index].setBetaReviewed(false)
            entries[index].processing = false
        }
    }

    func setDraft(_ draft: GarmentAttributeDraft, for id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].draft = draft
        entries[index].setBetaReviewed(false)
        persist()
    }

    func markBetaReviewed(_ id: UUID) {
        guard !isWorking, let index = index(of: id), entries[index].photo != nil,
              entries[index].category != .unknown, !entries[index].failed, !entries[index].processing else { return }
        entries[index].setBetaReviewed(true)
        persist()
    }

    func setCategory(_ category: GarmentCategory, for id: UUID) {
        guard let index = index(of: id) else { return }
        var garment = entries[index].draft.garment
        garment.category = category
        entries[index].draft.edit(garment)
        entries[index].setBetaReviewed(false)
        persist()
    }

    func setCategory(_ category: GarmentCategory, for selected: Set<UUID>) {
        for id in selected { setCategory(category, for: id) }
    }

    func setFamily(_ familyID: String, for selected: Set<UUID>) {
        guard !isWorking, let taxonomy = CanonicalGarmentTaxonomy.shared else { return }
        var changed = false
        for id in selected {
            guard let index = index(of: id) else { continue }
            var garment = entries[index].draft.garment
            guard garment.setCanonicalFamily(familyID, registry: taxonomy) else { continue }
            entries[index].draft.editDuringBatchReview(garment, field: .category)
            entries[index].setBetaReviewed(false)
            changed = true
        }
        if changed { persist() }
    }

    func setSeasons(_ seasons: Set<WearSeason>?, for id: UUID) {
        guard let index = index(of: id) else { return }
        var garment = entries[index].draft.garment
        garment.seasons = seasons
        entries[index].draft.edit(garment)
        persist()
    }

    func applyCutout(_ candidate: AdaptivePhotoStudio.Candidate, to id: UUID) throws {
        guard AdaptivePhotoStudio.enabled, !isWorking, let index = index(of: id),
              let prior = entries[index].photo else { throw CocoaError(.fileReadNoSuchFile) }
        cancelEnhanced(id)
        let original = try Data(contentsOf: prior.original.full, options: .mappedIfSafe)
        let source = try prior.originalSourceURL.map { try Data(contentsOf: $0, options: .mappedIfSafe) }
        let prepared = PreparedGarmentPhoto(original: original, cutout: candidate.png,
                                            palette: candidate.imageOnly ? prior.palette : candidate.palette,
                                            paletteEstimated: candidate.imageOnly ? prior.paletteEstimated : candidate.palette.isEmpty,
                                            sourceBytes: source)
        let photo = try StagedGarmentPhoto(prepared, in: directory, revision: prior.revision)
        guard photo.cutout != nil else {
            try? FileManager.default.removeItem(at: photo.directory)
            throw CocoaError(.fileWriteUnknown)
        }
        // Keep original-image category evidence and preserve every manual/user-confirmed field.
        if !candidate.imageOnly, let old = entries[index].draft.assessment {
            let updated = GarmentPhotoAssessment(evidence: old.evidence, scores: old.scores, palette: photo.palette,
                paletteEstimated: photo.paletteEstimated, history: old.history,
                correctionPredictions: old.correctionPredictions, modelFailed: old.modelFailed,
                betaObservation: old.betaObservation, betaPipeline: old.betaPipeline)
            entries[index].draft.updateAssessment(updated, apply: true)
        }
        entries[index].photo = photo
        entries[index].useOriginal = false
        if persist() { try? FileManager.default.removeItem(at: prior.directory) }
    }

    func acceptStudioCutout(_ candidate: AdaptivePhotoStudio.Candidate, to id: UUID) throws -> AcceptedMaskColors.Proposal? {
        try applyCutout(candidate, to: id)
        acceptedStudioColorTokens[id] = nil
        guard candidate.imageOnly, let entry = entry(id), let photo = entry.photo else { return nil }
        let token = UUID()
        acceptedStudioColorTokens[id] = token
        return AcceptedMaskColors.evaluate(palette: candidate.palette, current: entry.draft.garment,
            acceptedToken: token, photoRevision: photo.revision, isExisting: false,
            pairedFootwear: entry.category == .shoes && candidate.pairedFootwear)
    }

    func confirmStudioColors(_ proposal: AcceptedMaskColors.Proposal, for id: UUID,
                             approvePrimary: Bool, approveSecondary: Bool) -> Bool {
        guard !isWorking, let i = index(of: id), entries[i].photo?.revision == proposal.photoRevision,
              let resulting = proposal.applying(to: entries[i].draft.garment, acceptedToken: acceptedStudioColorTokens[id],
                                                  approvePrimary: approvePrimary, approveSecondary: approveSecondary)
        else { return false }
        acceptedStudioColorTokens[id] = nil
        entries[i].draft.acceptRefinedColorResult(resulting)
        persist()
        return true
    }

    func setOriginal(_ original: Bool, for id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].useOriginal = original
        persist()
    }

    func keepDuplicate(_ id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].allowDuplicate = true
        persist()
    }

    func keepPriorPhoto(_ id: UUID) {
        guard !isWorking, let index = index(of: id), entries[index].photo != nil else { return }
        entries[index].source = nil
        entries[index].failed = false
        deferredThermalIDs.remove(id)
        persist()
    }

    func remove(_ id: UUID) { drop(id, removed: true) }

    private func drop(_ id: UUID, removed: Bool) {
        guard let index = index(of: id) else { return }
        cancelEnhanced(id)
        let entry = entries.remove(at: index)
        deferredThermalIDs.remove(id)
        acceptedStudioColorTokens[id] = nil
        if removed { removedCount += 1 }
        if persist(), let photo = entry.photo { try? FileManager.default.removeItem(at: photo.directory) }
    }

    func interrupt() {
        stopEnhanced()
        operation = UUID()
        isWorking = false
        isCooling = false
        markInterrupted()
        persist()
    }

    func discard() {
        interrupt()
        for id in entries.map(\.id) { drop(id, removed: false) }
        finishSession()
    }

    func save(to store: WardrobeStore) throws -> Int {
        try commit(to: store, reviewedID: nil)
    }

    /// The explicit review action writes one garment, never the rest of the batch.
    /// A failed transaction leaves the user's edits and review state available to retry.
    func saveReviewed(_ id: UUID, to store: WardrobeStore) throws -> Int {
        try commit(to: store, reviewedID: id)
    }

    func canSaveAfterReview(_ row: GarmentImportEntry) -> Bool {
        guard !isWorking, row.image != nil, !row.failed, !row.processing, row.category != .unknown,
              row.draft.enhancedMultiple != true,
              !requiresDuplicateReview || !isDuplicate(row) || row.allowDuplicate else { return false }
        return !row.requiredBetaReviewFields.contains(.color)
    }

    private func commit(to store: WardrobeStore, reviewedID: UUID?) throws -> Int {
        guard !isWorking else { return 0 }
        reconcile(with: store)
        existingDigests = store.smartImportContext.existingDigests
        let candidates: [GarmentImportEntry]
        if let reviewedID {
            guard let row = entry(reviewedID), canSaveAfterReview(row) else { return 0 }
            candidates = [row]
        } else {
            candidates = entries.filter(isReady)
        }
        let ready = candidates.compactMap { entry -> GarmentFileImport? in
            guard let photo = entry.photo else { return nil }
            let evidence = entry.draft.assessment?.evidence
                ?? GarmentVisualEvidence(photoRevision: photo.revision, digest: photo.digest, vector: nil)
            return GarmentFileImport(
                id: entry.id, category: entry.category, photoURL: photo.original.full, seasons: entry.seasons,
                palette: photo.palette, paletteEstimated: photo.paletteEstimated,
                reviewed: entry.draft.confirmed(keepEstimates: UnifiedRuntime.enabled), evidence: evidence, cutoutURL: photo.cutout?.full,
                originalSourceURL: photo.originalSourceURL, showsOriginal: entry.useOriginal
            )
        }
        let saved = try store.importGarments(ready)
        let committed = Set(store.garments.map(\.id))
        existingDigests = store.smartImportContext.existingDigests
        recordSaved(entries.filter { row in ready.contains { $0.id == row.id } && committed.contains(row.id) })
        return saved
    }

    private func index(of id: UUID) -> Int? { entries.firstIndex { $0.id == id } }

    private func begin(_ context: GarmentImportContext) -> UUID {
        isWorking = true
        operation = UUID()
        existingDigests = context.existingDigests
        return operation
    }

    private func finish(_ current: UUID) {
        guard operation == current else { return }
        isWorking = false
        isCooling = false
        if Task.isCancelled { markInterrupted() }
        deferredThermalIDs.formIntersection(entries.filter { $0.source != nil }.map(\.id))
        persist()
    }

    private func markInterrupted() {
        for index in entries.indices {
            if entries[index].processing || entries[index].source != nil { entries[index].failed = true }
            entries[index].processing = false
        }
    }

    private func isCurrent(_ current: UUID) -> Bool { operation == current && !Task.isCancelled }

    func confirmSingleForeground(_ id: UUID) {
        guard !isWorking, let index = index(of: id) else { return }
        entries[index].draft.confirmSingleForeground()
        persist()
    }

    func stopEnhanced() {
        for (_, task) in enhancedTasks.values { task.cancel() }
        enhancedTasks.removeAll()
    }

    private func cancelEnhanced(_ id: UUID) {
        enhancedTasks.removeValue(forKey: id)?.1.cancel()
    }

    private func launchEnhanced(_ runtime: WearThisEnhancedImport, cutout: URL, photo: StagedGarmentPhoto, id: UUID) {
        guard enhancedTasks.count < Self.maximumPhotos, runtime.authorizationIsCurrent() else { return }
        let stamp = UUID()
        let revision = photo.revision
        let task = Task { [weak self] in
            defer { if self?.enhancedTasks[id]?.0 == stamp { self?.enhancedTasks[id] = nil } }
            let lane = WearThisEnhancedLane.shared
            guard await lane.enter() else { return }
            defer { Task { await lane.leave() } }
            guard !Task.isCancelled, self?.enhancedTasks[id]?.0 == stamp, runtime.authorizationIsCurrent() else { return }
            let worker = Task.detached(priority: .utility) {
                (try? Data(contentsOf: cutout, options: .mappedIfSafe)).flatMap(WearThisEnhancedImport.sanitizedImage)
            }
            guard let image = await worker.value, !Task.isCancelled else { return }
            let flash = await runtime.flash(image)
            guard !Task.isCancelled, flash?.rateLimited != true else { return }
            // Flash started in parallel with Marqo. A quick cloud response waits
            // outside the import path for the exact local draft to be published.
            for _ in 0..<120 {
                guard !Task.isCancelled, self?.enhancedTasks[id]?.0 == stamp, runtime.authorizationIsCurrent(),
                      let observed = self?.entry(id) else { return }
                if observed.photo?.revision == revision, !observed.processing {
                    guard !observed.betaReviewed, !observed.failed,
                          !(self?.isDuplicate(observed) ?? true),
                          let result = await runtime.resolve(flash, image: image, local: observed.draft),
                          !Task.isCancelled, self?.enhancedTasks[id]?.0 == stamp, runtime.authorizationIsCurrent()
                    else { return }
                    self?.applyEnhanced(result, revision: revision, id: id)
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        enhancedTasks[id] = (stamp, task)
    }

    private func applyEnhanced(_ proposal: WearThisEnhancedProposal, revision: UUID, id: UUID) {
        guard let index = index(of: id), entries[index].photo?.revision == revision,
              !entries[index].processing, !entries[index].failed, !entries[index].betaReviewed else { return }
        entries[index].draft.applyEnhanced(proposal, revision: revision)
        persist()
    }

    private func load(_ id: UUID, operation: UUID, context: GarmentImportContext) async {
        guard let index = index(of: id), let source = entries[index].source else { return }
        entries[index].failed = false
        entries[index].processing = true
        let workspace = directory
        do {
            let data = try await source.prepare()
            guard isCurrent(operation) else { return }
            let photo = try await Task.detached(priority: .userInitiated) {
                try StagedGarmentPhoto(data, in: workspace)
            }.value
            if let runtime = context.enhanced, let cutout = photo.cutout?.full, !photo.cutoutNeedsReview,
               !existingDigests.contains(photo.digest),
               !entries.prefix(while: { $0.id != id }).contains(where: { $0.photo?.digest == photo.digest }),
               isCurrent(operation) {
                launchEnhanced(runtime, cutout: cutout, photo: photo, id: id)
            }
            let assessment = await context.assess(photo)
            guard isCurrent(operation), let index = self.index(of: id) else {
                try? FileManager.default.removeItem(at: photo.directory)
                return
            }
            let previous = entries[index].photo
            if previous != nil { entries[index].draft.replacePhoto() }
            entries[index].draft.updateAssessment(assessment, apply: true)
            entries[index].photo = photo
            if photo.cutoutNeedsReview { entries[index].useOriginal = true }
            entries[index].allowDuplicate = false
            entries[index].setBetaReviewed(false)
            entries[index].source = nil
            entries[index].processing = false
            if persist(), let previous { try? FileManager.default.removeItem(at: previous.directory) }
        } catch {
            guard isCurrent(operation), let index = self.index(of: id) else { return }
            entries[index].failed = true
            entries[index].processing = false
        }
    }
}

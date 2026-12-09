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

struct StagedGarmentPhoto: Sendable {
    struct Image: Sendable {
        let full: URL
        let thumbnail: URL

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

    init(_ prepared: PreparedGarmentPhoto, in workspace: URL, revision: UUID = UUID()) throws {
        self.revision = revision
        directory = workspace.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        palette = prepared.palette
        paletteEstimated = prepared.paletteEstimated
        cutoutNeedsReview = prepared.cutoutNeedsReview
        digest = GarmentVisualEvidence.fingerprint(prepared.original)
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
    var requiresBetaReview: Bool { !betaReviewed && !draft.betaReviewFields.isEmpty }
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
    private let backpressure: ImportThermalBackpressure
    var canResumeQueuedPhotos: Bool {
        !isWorking && entries.contains { $0.source != nil && deferredThermalIDs.contains($0.id) }
    }
    private var operation = UUID()
    private var existingDigests: Set<String> = []
    private let requiresDuplicateReview: Bool
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "wearthis-import-\(UUID().uuidString)", directoryHint: .isDirectory)

    init(requiresDuplicateReview: Bool = false, backpressure: ImportThermalBackpressure = .device) {
        self.requiresDuplicateReview = requiresDuplicateReview
        self.backpressure = backpressure
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    var readyCount: Int { entries.count(where: isReady) }

    func isDuplicate(_ entry: GarmentImportEntry) -> Bool {
        guard let digest = entry.photo?.digest else { return false }
        if existingDigests.contains(digest) { return true }
        return entries.prefix(while: { $0.id != entry.id }).contains { $0.photo?.digest == digest }
    }

    func isReady(_ entry: GarmentImportEntry) -> Bool {
        entry.image != nil && entry.category != .unknown && !entry.failed && !entry.processing
            && (!requiresDuplicateReview || !isDuplicate(entry) || entry.allowDuplicate)
            && (entries.count == 1 || !entry.requiresBetaReview)
    }

    func entry(_ id: UUID) -> GarmentImportEntry? { entries.first { $0.id == id } }

    func add(_ sources: [GarmentImportSource], category: GarmentCategory = .unknown, seasons: Set<WearSeason>? = nil,
             context: GarmentImportContext = .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false)))) async {
        guard !isWorking, !sources.isEmpty, entries.count < Self.maximumPhotos else { return }
        let current = begin(context)
        defer { finish(current) }
        let additions = sources.prefix(Self.maximumPhotos - entries.count).map { source in
            var draft = GarmentAttributeDraft(garment: Garment(category: .unknown))
            var garment = draft.garment
            garment.category = category
            garment.seasons = seasons
            draft.edit(garment)
            return GarmentImportEntry(draft: draft, source: source)
        }
        entries += additions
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

    func retry(_ id: UUID, replacingWith source: GarmentImportSource? = nil,
               context: GarmentImportContext = .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false))),
               compareOnly: Bool = false) async {
        guard !isWorking, let index = index(of: id) else { return }
        if let source { entries[index].source = source }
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
    }

    func markBetaReviewed(_ id: UUID) {
        guard !isWorking, let index = index(of: id), entries[index].photo != nil,
              entries[index].category != .unknown, !entries[index].failed, !entries[index].processing else { return }
        entries[index].setBetaReviewed(true)
    }

    func setCategory(_ category: GarmentCategory, for id: UUID) {
        guard let index = index(of: id) else { return }
        var garment = entries[index].draft.garment
        garment.category = category
        entries[index].draft.edit(garment)
        entries[index].setBetaReviewed(false)
    }

    func setCategory(_ category: GarmentCategory, for selected: Set<UUID>) {
        for id in selected { setCategory(category, for: id) }
    }

    func setSeasons(_ seasons: Set<WearSeason>?, for id: UUID) {
        guard let index = index(of: id) else { return }
        var garment = entries[index].draft.garment
        garment.seasons = seasons
        entries[index].draft.edit(garment)
    }

    func applyCutout(_ candidate: AdaptivePhotoStudio.Candidate, to id: UUID) throws {
        guard AdaptivePhotoStudio.enabled, !isWorking, let index = index(of: id),
              let prior = entries[index].photo else { throw CocoaError(.fileReadNoSuchFile) }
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
        try? FileManager.default.removeItem(at: prior.directory)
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
        return true
    }

    func setOriginal(_ original: Bool, for id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].useOriginal = original
    }

    func keepDuplicate(_ id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].allowDuplicate = true
    }

    func keepPriorPhoto(_ id: UUID) {
        guard !isWorking, let index = index(of: id), entries[index].photo != nil else { return }
        entries[index].source = nil
        entries[index].failed = false
        deferredThermalIDs.remove(id)
    }

    func remove(_ id: UUID) {
        guard let index = index(of: id) else { return }
        let entry = entries.remove(at: index)
        deferredThermalIDs.remove(id)
        acceptedStudioColorTokens[id] = nil
        if let photo = entry.photo { try? FileManager.default.removeItem(at: photo.directory) }
    }

    func interrupt() {
        operation = UUID()
        isWorking = false
        isCooling = false
        markInterrupted()
    }

    func discard() {
        interrupt()
        for id in entries.map(\.id) { remove(id) }
    }

    func save(to store: WardrobeStore) throws -> Int {
        guard !isWorking else { return 0 }
        existingDigests = store.smartImportContext.existingDigests
        let ready = entries.filter(isReady).compactMap { entry -> GarmentFileImport? in
            guard let photo = entry.photo else { return nil }
            let evidence = entry.draft.assessment?.evidence
                ?? GarmentVisualEvidence(photoRevision: photo.revision, digest: photo.digest, vector: nil)
            return GarmentFileImport(
                id: entry.id, category: entry.category, photoURL: photo.original.full, seasons: entry.seasons,
                palette: photo.palette, paletteEstimated: photo.paletteEstimated,
                reviewed: entry.draft.confirmed(), evidence: evidence, cutoutURL: photo.cutout?.full,
                originalSourceURL: photo.originalSourceURL, showsOriginal: entry.useOriginal
            )
        }
        let saved = try store.importGarments(ready)
        for item in ready { remove(item.id) }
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
    }

    private func markInterrupted() {
        for index in entries.indices {
            if entries[index].processing || entries[index].source != nil { entries[index].failed = true }
            entries[index].processing = false
        }
    }

    private func isCurrent(_ current: UUID) -> Bool { operation == current && !Task.isCancelled }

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
            let assessment = await context.assess(photo)
            guard isCurrent(operation), let index = self.index(of: id) else {
                try? FileManager.default.removeItem(at: photo.directory)
                return
            }
            if let previous = entries[index].photo {
                try? FileManager.default.removeItem(at: previous.directory)
                entries[index].draft.replacePhoto()
            }
            entries[index].draft.updateAssessment(assessment, apply: true)
            entries[index].photo = photo
            if photo.cutoutNeedsReview { entries[index].useOriginal = true }
            entries[index].allowDuplicate = false
            entries[index].setBetaReviewed(false)
            entries[index].source = nil
            entries[index].processing = false
        } catch {
            guard isCurrent(operation), let index = self.index(of: id) else { return }
            entries[index].failed = true
            entries[index].processing = false
        }
    }
}

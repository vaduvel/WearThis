import PhotosUI
import SwiftUI

struct GarmentFileImport {
    let id: UUID
    let category: GarmentCategory
    let photoURL: URL
    var seasons: Set<WearSeason>?
    var palette: [FashionSwatch]?
    var paletteEstimated = false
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

struct StagedGarmentPhoto: Sendable {
    struct Image: Sendable {
        let full: URL
        let thumbnail: URL

        init(data: Data, name: String, directory: URL) throws {
            full = directory.appending(path: "\(name).jpg")
            thumbnail = directory.appending(path: "\(name)-thumb.jpg")
            try data.write(to: full)
            try GarmentImages.thumbnail(from: data).write(to: thumbnail)
        }
    }

    let original: Image
    let cutout: Image?
    let directory: URL
    let palette: [FashionSwatch]
    let paletteEstimated: Bool

    init(_ prepared: PreparedGarmentPhoto, in workspace: URL) throws {
        directory = workspace.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        palette = prepared.palette
        paletteEstimated = prepared.paletteEstimated
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            original = try Image(data: prepared.original, name: "original", directory: directory)
            if let data = prepared.cutout {
                cutout = try? Image(data: data, name: "cutout", directory: directory)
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
    let id = UUID()
    var category: GarmentCategory
    var seasons: Set<WearSeason>?
    var photo: StagedGarmentPhoto?
    var useOriginal = false
    var failed = false
    fileprivate var source: GarmentImportSource?

    var image: StagedGarmentPhoto.Image? {
        useOriginal ? photo?.original : photo?.cutout ?? photo?.original
    }
}

@MainActor
@Observable
final class GarmentImportBatch {
    private(set) var entries: [GarmentImportEntry] = []
    private(set) var isWorking = false
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "wearthis-import-\(UUID().uuidString)", directoryHint: .isDirectory)

    deinit { try? FileManager.default.removeItem(at: directory) }

    var readyCount: Int { entries.lazy.filter { $0.image != nil }.count }

    func add(_ sources: [GarmentImportSource], category: GarmentCategory, seasons: Set<WearSeason>? = nil) async {
        guard !isWorking, !sources.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        let additions = sources.map { GarmentImportEntry(category: category, seasons: seasons, source: $0) }
        entries += additions
        for entry in additions { await load(entry.id) }
    }

    func retry(_ id: UUID, replacingWith source: GarmentImportSource? = nil) async {
        guard !isWorking, let index = index(of: id) else { return }
        if let source { entries[index].source = source }
        isWorking = true
        defer { isWorking = false }
        await load(id)
    }

    func setCategory(_ category: GarmentCategory, for id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].category = category
    }

    func setSeasons(_ seasons: Set<WearSeason>?, for id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].seasons = seasons
    }

    func setOriginal(_ original: Bool, for id: UUID) {
        guard let index = index(of: id) else { return }
        entries[index].useOriginal = original
    }

    func remove(_ id: UUID) {
        guard !isWorking, let index = index(of: id) else { return }
        let entry = entries.remove(at: index)
        if let photo = entry.photo { try? FileManager.default.removeItem(at: photo.directory) }
    }

    func save(to store: WardrobeStore) throws -> Int {
        guard !isWorking else { return 0 }
        let ready = entries.compactMap { entry -> GarmentFileImport? in
            guard let url = entry.image?.full else { return nil }
            return GarmentFileImport(
                id: entry.id, category: entry.category, photoURL: url,
                seasons: entry.seasons, palette: entry.photo?.palette, paletteEstimated: entry.photo?.paletteEstimated ?? false
            )
        }
        let saved = try store.importGarments(ready)
        for item in ready { remove(item.id) }
        return saved
    }

    private func index(of id: UUID) -> Int? { entries.firstIndex { $0.id == id } }

    private func load(_ id: UUID) async {
        guard let index = index(of: id), let source = entries[index].source else { return }
        entries[index].failed = false
        let workspace = directory
        do {
            let data = try await source.prepare()
            let photo = try await Task.detached(priority: .userInitiated) {
                try StagedGarmentPhoto(data, in: workspace)
            }.value
            if let previous = entries[index].photo { try? FileManager.default.removeItem(at: previous.directory) }
            entries[index].photo = photo
            entries[index].source = nil
        } catch {
            entries[index].failed = true
        }
    }
}

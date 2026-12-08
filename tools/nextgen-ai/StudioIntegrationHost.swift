// Scratch entry only. Never compiled in the normal app; install only into authorized Lab.
import SwiftUI
import CryptoKit

@main
struct WearThisApp: App {
    var body: some Scene {
        WindowGroup {
            if let fixture = arg("-wearthis-phase2-studio="),
               ["WT005","WT021"].contains(fixture),
               let id = arg("-wearthis-phase2-fixture-id=").flatMap(UUID.init(uuidString:)) {
                StudioIntegrationHost(fixture:fixture, id:id)
            } else if let id = arg("-wearthis-phase2-clean=").flatMap(UUID.init(uuidString:)) {
                StudioFixtureCleanup(id:id)
            } else { Text("WearThis • isolated research probe") }
        }
    }
    private func arg(_ value:String) -> String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(value) }.map { String($0.dropFirst(value.count)) }
    }
}

private enum StudioFixtureNamespace {
    static var root:URL { .applicationSupportDirectory.appending(path:"WearThisPhase2Fixtures", directoryHint:.isDirectory) }
    static func forID(_ id:UUID) -> URL { root.appending(path:id.uuidString, directoryHint:.isDirectory) }
    static func rm(_ id: UUID) throws {
        let path=forID(id)
        let fm=FileManager.default
        if fm.fileExists(atPath:path.path) {
            for p in [root,path] {
                let v=try p.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
                guard v.isDirectory == true, v.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
            }
            try fm.removeItem(at:path)
            if try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).isEmpty { try fm.removeItem(at:root) }
        }
    }
}

private struct StudioFixtureCleanup: View {
    let id:UUID
    @State private var status="Verificăm datele de test"
    var body: some View {
        Text(status).task {
            do {
                try StudioFixtureNamespace.rm(id)
                status="Verified isolated fixture removed"
            } catch { status = "Fixture cleanup blocked" }
        }
    }
}

@MainActor private struct StudioIntegrationHost: View {
    let fixture:String
    @State private var store:WardrobeStore
    @State private var batch=GarmentImportBatch(requiresDuplicateReview:true)
    private enum Presentation: String, Identifiable {
        case draft, saved
        var id: String { rawValue }
    }
    @State private var presentation: Presentation?
    @State private var status=""

    init(fixture:String,id:UUID) {
        self.fixture=fixture
        _store = State(initialValue: WardrobeStore(directory:StudioFixtureNamespace.forID(id)))
    }

    var body: some View {
        NavigationStack {
            List {
                Text("Fixture \(fixture) • active: \(AdaptivePhotoStudio.guidedRefinementEnabled ? "yes" : "no")")
                Text("Saved garments: \(store.garments.count)")
                Text(status)
                if let entry=batch.entries.first, entry.photo != nil, store.garments.isEmpty {
                    Text("Draft: \(entry.draft.garment.title) / \(entry.draft.garment.color.rawValue)")
                    Button("Open Photo Studio") { presentation = .draft }
                    Button("Save draft") {
                        do { status="Saved \(try batch.save(to:store))" }
                        catch { status="Could not save: \(error.localizedDescription)" }
                    }
                    SmartImportPreview(url:entry.image?.full,label:"Draft preview").frame(height:175)
                }
                if let saved=store.garments.first {
                    Text("Saved: \(saved.title) / \(saved.color.rawValue)")
                    Button("Refine saved garment") { presentation = .saved }
                    SmartImportPreview(url:store.photoDisplayURL(for:saved,thumbnail:false),label:"Saved garment").frame(height:175)
                }
            }
            .navigationTitle("Phase 2 Photo QA")
            .sheet(item:$presentation) { item in
                if item == .saved, let garment=store.garments.first, let resource=store.exactPhotoSource(for:garment) {
                    AdaptivePhotoStudioSheet(source:resource,
                        previousCutout:store.hasPhotoCutout(for:garment) ? store.photoDisplayURL(for:garment,thumbnail:false,showsOriginal:false) : nil,
                        canPair:garment.category == .shoes) { option in
                        try store.applyPhotoRefinement(option,to:garment)
                        status="Refined saved garment, original unchanged"
                    }
                } else if let entry=batch.entries.first, let photo=entry.photo {
                    AdaptivePhotoStudioSheet(source:photo.originalSourceURL ?? photo.original.full,
                                             previousCutout:photo.cutout?.full,canPair:fixture=="WT021") { option in
                        try batch.applyCutout(option,to:entry.id)
                        status="Applied to draft only"
                    }
                }
            }
        }
        .task {
            guard store.garments.isEmpty,batch.entries.isEmpty,
                  let photo=Bundle.main.url(forResource:"StudioFixture-\(fixture)",withExtension:"jpg") else { return }
            await batch.add([GarmentImportSource { try await Task.detached { try GarmentImages.prepare(at:photo) }.value }],
                            context:store.smartImportContext)
            guard let entry=batch.entries.first else { status="No isolated fixture"; return }
            var draft=entry.draft
            var item=draft.garment
            item.name="Phase 2 manual garment"
            item.color = .green
            item.category = fixture=="WT021" ? .shoes : .shirts
            draft.edit(item)
            batch.setDraft(draft,for:entry.id)
        }
    }
}

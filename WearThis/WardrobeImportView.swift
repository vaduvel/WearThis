import Accessibility
import PhotosUI
import SwiftUI

struct WardrobeImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(WardrobeStore.self) private var store
    @State private var batch = GarmentImportBatch()
    @State private var category: GarmentCategory?
    @State private var seasons: Set<WearSeason>?
    @State private var photos: [PhotosPickerItem] = []
    @State private var editing: GarmentImportEntry?
    @State private var takingPhoto = false
    @State private var confirmClose = false
    @State private var savedCount = 0
    @State private var storageMessage: String?

    private var finished: Bool { savedCount > 0 && batch.entries.isEmpty }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if finished {
                        WearConfirmation(sticker: .memojiPeace) {
                            Text(savedTitle)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("import-saved-confirmation")
                        }
                    } else if let category {
                        batchContent(for: category)
                    } else {
                        categoryPicker
                    }
                }
                .padding(WearStyle.gutter)
            }
            .background(WearStyle.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle("Adaugă haine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Închide", action: close)
                        .disabled(batch.isWorking)
                }
            }
            .alert("Renunți la pozele rămase în lot?", isPresented: $confirmClose) {
                Button("Continuă importul", role: .cancel) {}
                Button("Renunță", role: .destructive) { dismiss() }
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                GarmentCamera { captured in
                    takingPhoto = false
                    if let captured, let category {
                        let initialSeasons = seasons
                        Task { await batch.add([.camera(captured)], category: category, seasons: initialSeasons) }
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $editing) { entry in
                ImportEntryEditor(batch: batch, id: entry.id)
            }
            .onChange(of: photos) { _, selected in
                guard let category, !selected.isEmpty else { return }
                photos = []
                let initialSeasons = seasons
                Task { await batch.add(selected.map(GarmentImportSource.library), category: category, seasons: initialSeasons) }
            }
        }
        .interactiveDismissDisabled(batch.isWorking || !batch.entries.isEmpty)
    }

    private var categoryPicker: some View {
        VStack(alignment: .leading, spacing: 20) {
            WearHeader(title: "Alege categoria")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(GarmentCategory.importCategories) { category in
                    Button {
                        self.category = category
                        seasons = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: category.symbol)
                                .font(.title2)
                                .foregroundStyle(WearStyle.accent)
                                .accessibilityHidden(true)
                            Text(category.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WearStyle.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
                        .padding(14)
                        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border).allowsHitTesting(false) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("import-category-\(category.rawValue)")
                }
            }
        }
    }

    private func batchContent(for category: GarmentCategory) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if batch.entries.isEmpty {
                WearHeader(title: category.title)
                Text("O poză pentru fiecare piesă.")
                    .foregroundStyle(WearStyle.secondary)
                seasonLink(for: category)
                sourceButtons
                Button("Schimbă categoria") { self.category = nil }
                    .frame(minHeight: 44)
                    .disabled(batch.isWorking)
            } else {
                WearHeader(title: "Verifică pozele", detail: category.title)
                    .accessibilityIdentifier("import-review")
                if savedCount > 0 {
                    Text(savedTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WearStyle.ink)
                }
                if batch.isWorking {
                    ProgressView("Se pregătesc pozele…")
                        .font(.footnote)
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Array(batch.entries.enumerated()), id: \.element.id) { index, entry in
                        Button { editing = entry } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                ImportPreview(url: entry.image?.thumbnail)
                                    .aspectRatio(1, contentMode: .fit)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.category.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(WearStyle.ink)
                                    Text(WearSeason.label(for: entry.seasons ?? Garment(category: entry.category).suggestedSeasons))
                                        .font(.caption)
                                        .foregroundStyle(WearStyle.secondary)
                                    Label(
                                        entry.failed ? "Verifică poza" : "Editează",
                                        systemImage: entry.failed ? "exclamationmark.circle" : "pencil"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(WearStyle.accent)
                                }
                                .padding(10)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 14))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(WearStyle.border).allowsHitTesting(false) }
                        }
                        .buttonStyle(.plain)
                        .disabled(batch.isWorking)
                        .accessibilityLabel("Poza \(index + 1), \(entry.category.title)")
                        .accessibilityValue(entry.failed ? "Necesită reîncercare" : WearSeason.label(for: entry.seasons ?? Garment(category: entry.category).suggestedSeasons))
                        .accessibilityHint("Deschide opțiunile pentru această piesă")
                        .accessibilityIdentifier("import-item-\(index + 1)")
                    }
                }
                seasonLink(for: category)
                sourceButtons
            }
        }
    }

    private func seasonLink(for category: GarmentCategory) -> some View {
        GarmentSeasonLink(title: batch.entries.isEmpty ? "Sezoanele lotului" : "Sezoane pentru poze noi",
                          suggested: Garment(category: category).suggestedSeasons, seasons: $seasons)
            .padding(.horizontal, 12)
            .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 12))
            .disabled(batch.isWorking)
    }

    private var sourceButtons: some View {
        VStack(spacing: 8) {
            PhotosPicker(selection: $photos, maxSelectionCount: 16, selectionBehavior: .ordered,
                         matching: .images, preferredItemEncoding: .compatible) {
                Label("Alege poze", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(WearButton(primary: batch.entries.isEmpty))
            .accessibilityIdentifier("import-select-photos")
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Fotografiază", systemImage: "camera") { takingPhoto = true }
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("import-camera")
            }
        }
        .disabled(batch.isWorking)
    }

    @ViewBuilder
    private var footer: some View {
        if finished || !batch.entries.isEmpty {
            VStack(spacing: 8) {
                if finished {
                    Button("Adaugă altă categorie") {
                        savedCount = 0
                        category = nil
                        seasons = nil
                        storageMessage = nil
                    }
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("import-another-category")
                    Button("Mergi la Dulap") { dismiss() }
                        .buttonStyle(WearButton())
                        .accessibilityIdentifier("import-done")
                } else {
                    let count = batch.readyCount
                    if let storageMessage {
                        Text(storageMessage)
                            .font(.footnote)
                            .foregroundStyle(WearStyle.secondary)
                    }
                    Button(addTitle(count), action: save)
                        .buttonStyle(WearButton())
                        .disabled(count == 0 || batch.isWorking)
                        .accessibilityIdentifier("import-confirm")
                }
            }
            .padding(.horizontal, WearStyle.gutter)
            .padding(.vertical, 12)
            .background(WearStyle.canvas)
        }
    }

    private var savedTitle: String {
        savedCount == 1 ? "Ai adăugat o piesă" : "Ai adăugat \(savedCount) piese"
    }

    private func addTitle(_ count: Int) -> String {
        switch count {
        case 0: "Nicio piesă gata de adăugat"
        case 1: "Adaugă 1 piesă"
        default: "Adaugă \(count) piese"
        }
    }

    private func close() {
        if batch.entries.isEmpty { dismiss() } else { confirmClose = true }
    }

    private func save() {
        do {
            let count = try batch.save(to: store)
            savedCount += count
            storageMessage = nil
            if count > 0 {
                AccessibilityNotification.Announcement(savedTitle).post()
            }
        } catch {
            storageMessage = "Lotul nu a putut fi salvat. Pozele sunt încă aici. Încearcă din nou."
        }
    }
}

private struct ImportPreview: View {
    let url: URL?

    var body: some View {
        WearStyle.photo.overlay {
            if let url, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "photo")
                    .font(.title2)
                    .foregroundStyle(WearStyle.secondary)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct ImportEntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    let batch: GarmentImportBatch
    let id: UUID
    @State private var replacement: PhotosPickerItem?
    @State private var takingPhoto = false

    var body: some View {
        NavigationStack {
            Form {
                if let entry = batch.entries.first(where: { $0.id == id }) {
                    Section {
                        ImportPreview(url: entry.image?.full)
                            .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Picker("Categorie", selection: Binding(
                            get: { entry.category }, set: { batch.setCategory($0, for: id) }
                        )) {
                            ForEach(GarmentCategory.importCategories) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("import-item-category")
                        GarmentSeasonLink(title: "Sezoane", suggested: Garment(category: entry.category).suggestedSeasons,
                                          seasons: Binding(get: { entry.seasons }, set: { batch.setSeasons($0, for: id) }))
                        if entry.photo?.cutout != nil {
                            Toggle("Păstrează fundalul", isOn: Binding(
                                get: { entry.useOriginal }, set: { batch.setOriginal($0, for: id) }
                            ))
                        }
                    }
                    Section {
                        if batch.isWorking {
                            ProgressView("Pregătim poza…")
                        } else if entry.failed {
                            Text(entry.photo == nil
                                 ? "Poza nu a putut fi încărcată."
                                 : "Poza nouă nu a putut fi încărcată. Am păstrat fotografia anterioară.")
                                .foregroundStyle(WearStyle.secondary)
                            Button("Reîncearcă această poză") { Task { await batch.retry(id) } }
                                .accessibilityIdentifier("import-retry-photo")
                        }
                        PhotosPicker("Înlocuiește poza", selection: $replacement, matching: .images,
                                     preferredItemEncoding: .compatible)
                            .accessibilityIdentifier("import-replace-photo")
                            .disabled(batch.isWorking)
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button("Fotografiază din nou", systemImage: "camera") { takingPhoto = true }
                                .disabled(batch.isWorking)
                        }
                    }
                    Section {
                        Button("Scoate din lot", role: .destructive) {
                            batch.remove(id)
                            dismiss()
                        }
                        .disabled(batch.isWorking)
                        .accessibilityIdentifier("import-remove-photo")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle("Editează piesa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gata") { dismiss() }.disabled(batch.isWorking)
                }
            }
            .onChange(of: replacement) { _, new in
                guard let new else { return }
                replacement = nil
                Task { await batch.retry(id, replacingWith: .library(new)) }
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                GarmentCamera { capture in
                    takingPhoto = false
                    if let capture { Task { await batch.retry(id, replacingWith: .camera(capture)) } }
                }
                .ignoresSafeArea()
            }
        }
        .interactiveDismissDisabled(batch.isWorking)
    }
}

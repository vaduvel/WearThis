import PhotosUI
import SwiftUI

struct WardrobeView: View {
    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editedGarment: Garment?
    @State private var adding = false
    @State private var category: GarmentCategory?

    private var displayedGarments: [Garment] {
        store.garments.filter { category == nil || $0.category == category }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                WearHeader(title: "Dulapul tău", detail: wardrobeCount)
                if store.storageUnavailable {
                    Label("Dulapul salvat nu a putut fi deschis.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(WearStyle.secondary)
                } else if store.garments.isEmpty {
                    emptyWardrobe
                } else {
                    Button("Adaugă haine", systemImage: "plus") { adding = true }
                        .buttonStyle(WearButton())
                        .accessibilityIdentifier("wardrobe-add")
                    categoryFilter
                    if displayedGarments.isEmpty {
                        Text("Nu ai piese în această categorie.")
                            .foregroundStyle(WearStyle.secondary)
                    }
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2),
                        spacing: 12
                    ) {
                        ForEach(displayedGarments) { garment in
                            Button {
                                editedGarment = garment
                            } label: {
                                garmentCard(garment)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("garment-\(garment.title)")
                        }
                    }
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .sheet(isPresented: $adding) { GarmentEditor() }
        .sheet(item: $editedGarment) { GarmentEditor(garment: $0) }
    }

    private var wardrobeCount: String? {
        if store.garments.isEmpty { return nil }
        if store.garments.count == 1 { return "1 piesă în dulap" }
        return "\(store.garments.count) piese în dulap"
    }

    private var emptyWardrobe: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "hanger")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(WearStyle.accent)
                .accessibilityHidden(true)
            Text("Adaugă primele piese")
                .font(WearStyle.title)
                .foregroundStyle(WearStyle.ink)
            Text("Începe cu un top, pantaloni sau fustă și încălțăminte. Poți adăuga și o rochie.")
                .font(.body)
                .foregroundStyle(WearStyle.secondary)
            Button("Adaugă haine", systemImage: "plus") { adding = true }
                .buttonStyle(WearButton())
                .accessibilityIdentifier("wardrobe-add")
        }
        .padding(24)
        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    private var categoryFilter: some View {
        Menu {
            Picker("Categorie", selection: $category) {
                Text("Toate piesele").tag(GarmentCategory?.none)
                ForEach(GarmentCategory.allCases) { category in
                    Text(category.title).tag(Optional(category))
                }
            }
        } label: {
            Label(category?.title ?? "Toate piesele", systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .foregroundStyle(WearStyle.accent)
        }
    }

    private func garmentCard(_ garment: Garment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GarmentPhoto(garment: garment)
                .aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 4) {
                Text(garment.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WearStyle.ink)
                Text(garment.category.title)
                    .font(.caption)
                    .foregroundStyle(WearStyle.secondary)
                if !garment.isAvailable {
                    Label("Indisponibilă", systemImage: "pause.circle")
                        .font(.caption)
                        .foregroundStyle(WearStyle.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .background(WearStyle.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(WearStyle.border)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GarmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store

    let existing: Garment?
    @State private var garment: Garment
    @State private var category: GarmentCategory?
    @State private var available: Bool
    @State private var selection: [PhotosPickerItem] = []
    @State private var queue: [PhotosPickerItem] = []
    @State private var photo: PreparedGarmentPhoto?
    @State private var original = false
    @State private var working = false
    @State private var camera = false
    @State private var confirmDeletion = false
    @State private var confirmClose = false
    @State private var message: String?

    init(garment: Garment? = nil) {
        existing = garment
        _garment = State(initialValue: garment ?? Garment())
        _category = State(initialValue: garment?.category)
        _available = State(initialValue: garment?.isAvailable ?? true)
    }

    private var imageData: Data? {
        guard let photo else { return nil }
        return original ? photo.original : (photo.cutout ?? photo.original)
    }

    private var hasUnsavedChanges: Bool {
        photo != nil || !queue.isEmpty
            || existing.map { $0 != garment || $0.category != category || $0.isAvailable != available } == true
    }

    var body: some View {
        NavigationStack {
            Form {
                if existing != nil {
                    Section {
                        Toggle("Disponibilă pentru ținute", isOn: $available)
                            .accessibilityIdentifier("garment-available")
                    } footer: {
                        Text("O poți lăsa în dulap, fără să apară în sugestii cât timp e la spălat.")
                    }
                }
                Section {
                    photoSection
                }
                Section("Detalii") {
                    TextField("Denumire (opțional)", text: $garment.name)
                        .submitLabel(.done)
                        .accessibilityIdentifier("garment-name")
                    Picker("Categorie", selection: $category) {
                        Text("Alege categoria").tag(GarmentCategory?.none)
                        ForEach(GarmentCategory.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    .accessibilityIdentifier("garment-category")
                    Picker("Culoare", selection: $garment.color) {
                        ForEach(GarmentColor.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Stil", selection: $garment.style) {
                        ForEach(GarmentStyle.allCases) { Text($0.title).tag($0) }
                    }
                }
                if let message {
                    Section {
                        Label(message, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                    }
                }
                if existing != nil {
                    Section {
                        Button("Șterge piesa", role: .destructive) { confirmDeletion = true }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle(existing == nil ? "Adaugă o piesă" : "Editează piesa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Închide") {
                        if hasUnsavedChanges { confirmClose = true } else { dismiss() }
                    }
                    .disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvează", action: save)
                        .disabled(working || category == nil || (existing == nil && photo == nil))
                        .accessibilityIdentifier("garment-save")
                }
            }
            .confirmationDialog("Ștergi această piesă?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Șterge piesa", role: .destructive, action: delete)
            } message: {
                Text("Piesa va dispărea din dulap și din sugestiile disponibile.")
            }
            .alert("Renunți la ce nu ai salvat?", isPresented: $confirmClose) {
                Button("Continuă editarea", role: .cancel) {}
                Button("Renunță", role: .destructive) { dismiss() }
            }
            .onChange(of: selection) { _, selected in
                guard let first = selected.first else { return }
                selection = []
                if selected.count > 1 { queue = Array(selected.dropFirst()) }
                Task { await loadPhoto(first) }
            }
            .fullScreenCover(isPresented: $camera) {
                GarmentCamera { captured in
                    camera = false
                    if let captured {
                        Task { await loadCameraPhoto(captured) }
                    }
                }
                .ignoresSafeArea()
            }
        }
        .interactiveDismissDisabled(working || hasUnsavedChanges)
    }

    @ViewBuilder
    private var photoSection: some View {
        if working {
            ProgressView("Pregătim poza…")
                .frame(maxWidth: .infinity, minHeight: 152)
        } else if let imageData, let image = UIImage(data: imageData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 200)
                .accessibilityLabel("Poza piesei")
        } else if let existing {
            GarmentPhoto(garment: existing, fullSize: true)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        if photo?.cutout != nil {
            Toggle("Păstrează fundalul", isOn: $original)
        }
        if !queue.isEmpty, !working {
            if photo == nil {
                Button("Încearcă următoarea poză") { Task { await loadNextPhoto() } }
            } else {
                Text("\(queue.count) în așteptare. Salvează piesa pentru a continua.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
            }
        }
        let isStartingBatch = photo == nil && existing == nil && queue.isEmpty
        if isStartingBatch {
            Text("Folosește câte o poză pentru fiecare piesă.")
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
        }
        PhotosPicker(
            selection: $selection, maxSelectionCount: isStartingBatch ? 16 : 1,
            matching: .images, preferredItemEncoding: .compatible
        ) {
            Label(isStartingBatch ? "Alege poze" : "Schimbă poza", systemImage: "photo.on.rectangle")
        }
        .disabled(working)
        .accessibilityIdentifier("garment-photos-picker")
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button("Fotografiază", systemImage: "camera") { camera = true }
                .disabled(working)
        }
    }

    private func loadNextPhoto() async {
        guard !queue.isEmpty else { return }
        let next = queue.removeFirst()
        photo = nil
        await loadPhoto(next)
    }

    private func loadPhoto(_ selected: PhotosPickerItem) async {
        working = true
        message = nil
        defer { working = false }
        do {
            guard let input = try await selected.loadTransferable(type: ImportedGarmentPhoto.self) else {
                throw GarmentImages.ImageError.unreadable
            }
            let url = input.url
            defer { try? FileManager.default.removeItem(at: url) }
            photo = try await Task.detached(priority: .userInitiated) {
                try GarmentImages.prepare(at: url)
            }.value
            original = false
        } catch {
            message = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private func loadCameraPhoto(_ data: Data) async {
        working = true
        message = nil
        defer { working = false }
        do {
            photo = try await Task.detached(priority: .userInitiated) {
                try GarmentImages.prepare(cameraData: data)
            }.value
            original = false
        } catch {
            message = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private func save() {
        guard let category, !working, existing != nil || photo != nil else { return }
        var saved = garment
        saved.category = category
        saved.unavailable = available ? nil : true
        do {
            try store.save(saved, photo: imageData)
            if queue.isEmpty {
                dismiss()
            } else {
                garment = Garment()
                self.category = nil
                Task { await loadNextPhoto() }
            }
        } catch {
            message = "Piesa nu a putut fi salvată. Verifică spațiul liber și încearcă din nou."
        }
    }

    private func delete() {
        guard let existing else { return }
        do {
            try store.remove(existing)
            dismiss()
        } catch {
            message = "Piesa nu a putut fi ștearsă. Încearcă din nou."
        }
    }
}

private struct GarmentCamera: UIViewControllerRepresentable {
    let onFinish: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onFinish: (Data?) -> Void

        init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let image = info[.originalImage] as? UIImage else {
                onFinish(nil)
                return
            }
            let ratio = min(1, 1280 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let reduced = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            onFinish(reduced.jpegData(compressionQuality: 0.9))
        }
    }
}

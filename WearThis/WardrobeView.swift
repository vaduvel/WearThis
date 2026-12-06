import PhotosUI
import SwiftUI

struct WardrobeView: View {
    let onBuildOutfit: (Garment) -> Void

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editedGarment: Garment?
    @State private var adding = false
    @State private var category: GarmentCategory?
    @State private var wearFilter: GarmentWearFilter = .all

    private var displayedGarments: [Garment] {
        let summaries = store.wearByGarment
        let today = CalendarDay.today
        return store.garments.filter { garment in
            (category == nil || garment.category == category)
                && wearFilter.includes(garment, summary: summaries[garment.id] ?? WearSummary(), today: today)
        }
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
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { categoryFilter; wearMenu }
                        VStack(alignment: .leading, spacing: 4) { categoryFilter; wearMenu }
                    }
                    if displayedGarments.isEmpty {
                        Text(wearFilter == .all ? "Nu ai piese în această categorie." : "Filtrul nu găsește piese în categoria aleasă.")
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
        .sheet(isPresented: $adding) { WardrobeImportView() }
        .sheet(item: $editedGarment) { GarmentEditor(garment: $0, onBuildOutfit: onBuildOutfit) }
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
                ForEach(GarmentCategory.allCases.filter { option in
                    store.garments.contains { $0.category == option }
                }) { category in
                    Text(category.title).tag(Optional(category))
                }
            }
        } label: {
            Label(category?.title ?? "Toate piesele", systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .foregroundStyle(WearStyle.accent)
        }
        .accessibilityIdentifier("wardrobe-category-filter")
    }

    private var wearMenu: some View {
        Menu {
            Picker("Purtare", selection: $wearFilter) {
                ForEach(GarmentWearFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
        } label: {
            Label(wearFilter == .all ? "Purtare" : wearFilter.title, systemImage: "clock")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .foregroundStyle(WearStyle.accent)
        }
        .accessibilityIdentifier("wardrobe-wear-filter")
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
                if garment.isSold {
                    Label("Vândută", systemImage: "tag")
                        .font(.caption)
                        .foregroundStyle(WearStyle.secondary)
                } else if !garment.isAvailable {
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

    let existing: Garment
    let onBuildOutfit: (Garment) -> Void
    @State private var garment: Garment
    @State private var selection: PhotosPickerItem?
    @State private var photo: PreparedGarmentPhoto?
    @State private var original = false
    @State private var working = false
    @State private var camera = false
    @State private var confirmDeletion = false
    @State private var confirmClose = false
    @State private var message: String?

    init(garment: Garment, onBuildOutfit: @escaping (Garment) -> Void) {
        existing = garment
        self.onBuildOutfit = onBuildOutfit
        _garment = State(initialValue: garment)
    }

    private var imageData: Data? {
        guard let photo else { return nil }
        return original ? photo.original : (photo.cutout ?? photo.original)
    }

    private var hasUnsavedChanges: Bool {
        photo != nil || existing != garment
    }

    private var categories: [GarmentCategory] {
        let choices = GarmentCategory.importCategories
        return choices.contains(existing.category) ? choices : [existing.category] + choices
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    photoSection
                }
                Section {
                    if garment.isAvailable {
                        Button(hasUnsavedChanges ? "Salvează și fă o ținută" : "Fă-mi o ținută cu asta", systemImage: "pin") { buildOutfit() }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(working)
                            .accessibilityIdentifier("garment-build-outfit")
                    }
                    if !garment.isSold {
                        Toggle("Disponibilă pentru ținute", isOn: Binding(
                            get: { garment.unavailable != true }, set: { garment.unavailable = $0 ? nil : true }
                        ))
                        .accessibilityIdentifier("garment-available")
                    }
                    Toggle("Vândută", isOn: Binding(
                        get: { garment.isSold }, set: { garment.sold = $0 ? true : nil }
                    ))
                    .accessibilityIdentifier("garment-sold")
                } footer: {
                    if garment.isSold {
                        Text("Piesa va rămâne în istoricul de purtare.")
                    }
                }
                Section("Istoric de purtare") {
                    Text((store.wearByGarment[existing.id] ?? WearSummary()).detail)
                        .accessibilityIdentifier("garment-wear-summary")
                    NavigationLink("Vezi ținutele purtate") {
                        WearHistoryView(garment: store.garments.first(where: { $0.id == existing.id }) ?? existing)
                    }
                    .accessibilityIdentifier("garment-history")
                }
                Section("Detalii") {
                    TextField("Denumire (opțional)", text: $garment.name)
                        .submitLabel(.done)
                        .accessibilityIdentifier("garment-name")
                    Picker("Categorie", selection: $garment.category) {
                        ForEach(categories) { Text($0.title).tag($0) }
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
                Section {
                    Button("Șterge piesa", role: .destructive) { confirmDeletion = true }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle("Piesă din dulap")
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
                        .disabled(working || !hasUnsavedChanges)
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
                guard let selected else { return }
                selection = nil
                Task { await loadPhoto(.library(selected)) }
            }
            .fullScreenCover(isPresented: $camera) {
                GarmentCamera { captured in
                    camera = false
                    if let captured {
                        Task { await loadPhoto(.camera(captured)) }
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
        } else {
            GarmentPhoto(garment: existing, fullSize: true)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        if photo?.cutout != nil {
            Toggle("Păstrează fundalul", isOn: $original)
        }
        PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .compatible) {
            Label("Schimbă poza", systemImage: "photo.on.rectangle")
        }
        .disabled(working)
        .accessibilityIdentifier("garment-photos-picker")
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button("Fotografiază", systemImage: "camera") { camera = true }
                .disabled(working)
        }
    }

    private func loadPhoto(_ source: GarmentImportSource) async {
        working = true
        message = nil
        defer { working = false }
        do {
            photo = try await source.prepare()
            original = false
        } catch {
            message = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private func save() {
        do {
            try store.save(garment, photo: imageData)
            dismiss()
        } catch {
            message = "Piesa nu a putut fi salvată. Verifică spațiul liber și încearcă din nou."
        }
    }

    private func buildOutfit() {
        do {
            if hasUnsavedChanges { try store.save(garment, photo: imageData) }
            dismiss()
            onBuildOutfit(garment)
        } catch {
            message = "Modificările piesei nu au putut fi salvate. Încearcă din nou."
        }
    }

    private func delete() {
        do {
            try store.remove(existing)
            dismiss()
        } catch {
            message = "Piesa nu a putut fi ștearsă. Încearcă din nou."
        }
    }
}

struct GarmentCamera: UIViewControllerRepresentable {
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

import PhotosUI
import SwiftUI

struct WardrobeOptimizerView: View {
    let styleGarment: (Garment) -> Void
    @Environment(WardrobeStore.self) private var store
    @State private var seasonal = true
    @State private var hidden: Set<UUID> = []
    @State private var pinned: Set<UUID> = []

    var body: some View {
        let day = CalendarDay.today
        let summary = FashionToolbox.opportunities(in: store.garments, wear: store.wearHistory, on: day, season: seasonal ? day.season : nil)
        let visible = summary.items.filter { !hidden.contains($0.id) }
        let suggestions = visible.filter { pinned.contains($0.id) } + visible.filter { !pinned.contains($0.id) }
        List {
            Section {
                Toggle("Doar piese de \(day.season.title.lowercased())", isOn: $seasonal)
                LabeledContent("Zile cu purtări înregistrate în ultima lună", value: summary.recordedDays.formatted())
                if summary.sufficientHistory {
                    Text("Ai înregistrat purtări pentru \(summary.wornActiveCount) din \(summary.activeCount) piese disponibile.")
                        .foregroundStyle(WearStyle.secondary)
                }
            }
            Section(summary.sufficientHistory ? "Piese de redescoperit" : "Încearcă altceva") {
                if suggestions.isEmpty {
                    Text("Nu sunt sugestii pentru selecția ta.").foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("optimizer-empty")
                }
                ForEach(suggestions) { item in
                    NavigationLink {
                        VersatilityView(item: item, day: day, seasonal: seasonal, styleGarment: styleGarment)
                    } label: {
                        HStack(spacing: 10) {
                            GarmentPhoto(garment: item.garment).frame(width: 42, height: 55).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.garment.title)
                                Text(item.signal.title).font(.footnote).foregroundStyle(WearStyle.secondary)
                            }
                            if pinned.contains(item.id) { Image(systemName: "pin.fill").accessibilityLabel("Fixată") }
                        }
                        .frame(minHeight: 44)
                    }
                    .contextMenu {
                        Button(pinned.contains(item.id) ? "Anulează fixarea" : "Fixează sugestia", systemImage: "pin") {
                            if pinned.remove(item.id) == nil { pinned.insert(item.id) }
                        }
                        Button("Ascunde din această sesiune", systemImage: "eye.slash") { hidden.insert(item.id) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle("Redescoperă piese")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct VersatilityView: View {
    let item: FashionToolbox.WardrobeOpportunity
    let day: CalendarDay
    let seasonal: Bool
    let styleGarment: (Garment) -> Void
    @Environment(WardrobeStore.self) private var store
    @State private var result: FashionToolbox.Versatility?
    @State private var choosingConditions = false
    @State private var override: FashionConditions?

    private var conditions: FashionConditions { override ?? .init(allSeasons: !seasonal) }

    var body: some View {
        List {
            Section {
                if let result {
                    if result.count == 0 {
                        Text(result.issue?.title ?? "Nu am găsit combinații suficient de potrivite.")
                    } else {
                        Text(result.approximate
                             ? "Cel puțin \(result.count) combinații potrivite găsite"
                             : "\(result.count) combinații potrivite găsite")
                            .accessibilityIdentifier("optimizer-combinations")
                        ForEach(result.examples) { FashionLookRow(candidate: $0, wardrobe: store.garments) }
                    }
                } else {
                    ProgressView("Căutăm combinații…")
                }
                Button("Pornește de la această piesă", systemImage: "pin") { styleGarment(item.garment) }
                    .frame(minHeight: 44)
                Button("Condiții pentru combinații", systemImage: "slider.horizontal.3") { choosingConditions = true }
                    .frame(minHeight: 44)
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle(item.garment.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosingConditions) {
            FashionConditionsSheet(day: day, onApply: { override = $0 }, conditions: conditions)
        }
        .task(id: conditions) {
            result = nil
            let engine = store.recommender
            let selection = conditions
            let worker = Task.detached(priority: .userInitiated) { FashionToolbox.versatility(of: item.id, in: engine, on: day, conditions: selection) }
            let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { result = value }
        }
    }
}

struct PurchasePreviewView: View {
    @Environment(WardrobeStore.self) private var store
    @State private var picker: PhotosPickerItem?
    @State private var preview: PurchasePreview?
    @State private var previewImage: UIImage?
    @State private var capture = false
    @State private var result: FashionToolbox.PurchaseAssessment?
    @State private var loading: Task<Void, Never>?
    @State private var comparing: Task<Void, Never>?
    @State private var added = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                if let previewImage {
                    Image(uiImage: previewImage).resizable().scaledToFit().frame(maxHeight: 190)
                        .frame(maxWidth: .infinity).accessibilityLabel("Poza piesei pe care o verifici")
                }
                PhotosPicker(preview == nil ? "Alege o poză" : "Alege altă poză", selection: $picker,
                             matching: .images, preferredItemEncoding: .compatible)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("purchase-photo")
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Fotografiază", systemImage: "camera") { capture = true }.frame(minHeight: 44)
                }
                if loading != nil { ProgressView("Pregătim poza…") }
            } footer: {
                Text("Poza rămâne în această previzualizare până alegi să o adaugi în Dulap.")
            }
            if let current = preview {
                let garment = previewBinding(for: current)
                Section("Detalii") {
                    Picker("Categorie", selection: garment.category) {
                        ForEach(GarmentCategory.importCategories) { Text($0.title).tag($0) }
                    }
                    TextField("Denumire (opțional)", text: garment.name)
                    Picker("Culoare", selection: garment.color) {
                        ForEach(GarmentColor.allCases) { Text($0.title).tag($0) }
                    }
                    GarmentSeasonLink(title: "Sezoane", suggested: garment.wrappedValue.suggestedSeasons, seasons: garment.seasons)
                    Button("Compară cu dulapul", systemImage: "sparkles", action: compare)
                        .frame(minHeight: 44)
                        .disabled(loading != nil || comparing != nil)
                        .accessibilityIdentifier("purchase-compare")
                }
                .disabled(added)
            }
            if comparing != nil { ProgressView("Verificăm ce se potrivește…") }
            if let result, let garment = preview?.garment { results(result, garment: garment) }
            if preview != nil {
                Section {
                    if added {
                        Label("Piesa a fost adăugată în Dulap", systemImage: "checkmark.circle")
                            .accessibilityIdentifier("purchase-added")
                    } else {
                        Button("Adaugă în dulap", systemImage: "plus", action: add)
                            .frame(minHeight: 44)
                            .disabled(loading != nil || comparing != nil)
                            .accessibilityIdentifier("purchase-add")
                        Button("Șterge previzualizarea", systemImage: "xmark", action: discard)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("purchase-discard")
                    }
                }
            }
            if let message { Text(message).foregroundStyle(WearStyle.secondary) }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle("Înainte să cumperi")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: picker) { _, selected in
            if let selected { picker = nil; prepare(.library(selected)) }
        }
        .onChange(of: preview?.garment) { _, _ in invalidateComparison() }
        .onChange(of: store.garments) { _, _ in invalidateComparison() }
        .onDisappear {
            loading?.cancel()
            loading = nil
            comparing?.cancel()
            comparing = nil
        }
        .fullScreenCover(isPresented: $capture) {
            GarmentCamera { photo in
                capture = false
                if let photo { prepare(.camera(photo)) }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private func results(_ result: FashionToolbox.PurchaseAssessment, garment: Garment) -> some View {
        Section("Previzualizare cu piesa nouă") {
            if result.combinationCount == 0 {
                Text("Nu am găsit combinații potrivite cu dulapul actual.").accessibilityIdentifier("purchase-count")
                if let issue = result.issue { Text(issue.title).font(.footnote).foregroundStyle(WearStyle.secondary) }
            } else {
                Text(result.lowerBound
                     ? "Cel puțin \(result.combinationCount) combinații găsite cu \(result.matchingOwnedIDs.count) piese din dulapul tău"
                     : "\(result.combinationCount) combinații găsite cu \(result.matchingOwnedIDs.count) piese din dulapul tău")
                    .accessibilityIdentifier("purchase-count")
                ForEach(result.examples) { candidate in
                    FashionLookRow(candidate: candidate, wardrobe: store.garments + [garment], previewID: garment.id, previewImage: previewImage)
                }
            }
        }
        Section {
            Text(result.redundancy.title)
                .accessibilityIdentifier("purchase-redundancy")
        }
        if !result.similar.isEmpty {
            Section("Piese asemănătoare pe care le ai") {
                ForEach(result.similar) { similar in
                    HStack {
                        GarmentPhoto(garment: similar.garment).frame(width: 38, height: 48).accessibilityHidden(true)
                        Text(similar.garment.title)
                    }
                }
            }
        }
    }

    private func previewBinding(for current: PurchasePreview) -> Binding<Garment> {
        Binding {
            guard let preview, preview.saveID == current.saveID else { return current.garment }
            return preview.garment
        } set: { edited in
            if preview?.saveID == current.saveID { preview?.garment = edited }
        }
    }

    private func discard() {
        loading?.cancel()
        loading = nil
        invalidateComparison()
        preview = nil
        previewImage = nil
        message = nil
        added = false
    }

    private func prepare(_ source: GarmentImportSource) {
        loading?.cancel()
        invalidateComparison()
        message = nil
        loading = Task {
            do {
                let photo = try await source.prepare()
                guard !Task.isCancelled else { return }
                let newPreview = PurchasePreview(photo: photo)
                preview = newPreview
                previewImage = UIImage(data: newPreview.imageData)
                added = false
            } catch {
                guard !Task.isCancelled else { return }
                message = "Poza nu a putut fi deschisă. Alege alta sau încearcă din nou."
            }
            loading = nil
        }
    }

    private func compare() {
        guard let preview else { return }
        invalidateComparison()
        let engine = store.recommender
        let day = CalendarDay.today
        comparing = Task {
            let worker = Task.detached(priority: .userInitiated) {
                FashionToolbox.assess(preview.garment, palette: preview.photo.palette, paletteEstimated: preview.photo.paletteEstimated,
                                      in: engine, on: day)
            }
            let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            result = value
            comparing = nil
        }
    }

    private func invalidateComparison() {
        comparing?.cancel()
        comparing = nil
        result = nil
    }

    private func add() {
        do {
            added = try preview?.add(to: store) != nil
            message = nil
        } catch { message = "Piesa nu a putut fi adăugată. Încearcă din nou." }
    }
}

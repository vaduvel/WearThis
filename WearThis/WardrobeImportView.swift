import Accessibility
import PhotosUI
import SwiftUI

struct WardrobeImportView: View {
    var onFirstOutfit: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var importLocale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(WardrobeStore.self) private var store
    @State private var batch: GarmentImportBatch
    @State private var category: GarmentCategory?
    @State private var presetFamilyID: String?
    @State private var seasons: Set<WearSeason>?
    @State private var photos: [PhotosPickerItem] = []
    // Present the selected entry and its mode atomically. Reading a separate
    // @State mode from the sheet closure can capture the previous presentation.
    private struct EntryPresentation: Identifiable {
        enum Mode {
            case edit
            case sequentialReview
        }

        let id: UUID
        let mode: Mode
    }

    @State private var entryPresentation: EntryPresentation?
    @State private var takingPhoto = false
    @State private var confirmClose = false
    @State private var showingBatchSummary = false
    @State private var selectingRows = false
    @State private var marked: Set<UUID> = []
    @State private var work: Task<Void, Never>?
    @State private var savedCount = 0
    @State private var storageMessage: String?

    init(onFirstOutfit: (() -> Void)? = nil) {
        self.onFirstOutfit = onFirstOutfit
        let unified = UnifiedRuntime.enabled
        let persistent = unified || Bundle.main.bundleIdentifier == MarqoBetaProvider.betaBundleIdentifier
        let unifiedDrafts = unified
            ? URL.applicationSupportDirectory.appending(path: "WearThisUnifiedImport", directoryHint: .isDirectory)
            : nil
        let qa = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-wearthis-qa-") }
        _batch = State(initialValue: GarmentImportBatch(
            requiresDuplicateReview: true,
            persistent: persistent && (!unified || !qa || Self.qaDraftDirectory != nil),
            draftDirectory: Self.qaDraftDirectory ?? unifiedDrafts
        ))
    }

    private static var qaDraftDirectory: URL? {
        #if DEBUG
        let prefix = "-wearthis-qa-wardrobe="
        if SmartImportQA.active,
           let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(prefix) }),
           let id = UUID(uuidString: String(argument.dropFirst(prefix.count))) {
            return URL.temporaryDirectory.appending(path: "wearthis-ui-test-import-\(id.uuidString)", directoryHint: .isDirectory)
        }
        #endif
        return nil
    }

    private var totalSaved: Int { betaImport ? batch.savedCount : savedCount }
    private var finished: Bool { batch.entries.isEmpty && (totalSaved > 0 || (betaImport && batch.isBatchSession && batch.removedCount > 0)) }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if finished {
                            WearConfirmation(sticker: .memojiPeace) {
                                Text(savedTitle)
                                    .accessibilityAddTraits(.isHeader)
                                    .accessibilityIdentifier("import-saved-confirmation")
                                if betaImport && batch.isBatchSession {
                                    Text("\(totalSaved) salvate · \(batch.removedCount) scoase · 0 rămase")
                                        .font(.subheadline)
                                        .accessibilityIdentifier("import-batch-final-summary")
                                }
                            }
                        } else if batch.entries.isEmpty {
                            start
                        } else if let single = batch.entries.first, batch.entries.count == 1,
                                  !betaImport || !batch.isBatchSession {
                            SmartImportEntryReview(batch: batch, id: single.id) { batch.remove(single.id) }
                            if !batch.isWorking { sourceButtons }
                        } else {
                            if betaImport { betaBatchOverview } else { batchReview }
                        }
                        thermalBackpressureControls
                    }
                    .padding(WearStyle.gutter)
                }
                .contentMargins(.top, 8, for: .scrollContent)
                .scrollDismissesKeyboard(.interactively)
                footer
            }
            .foregroundStyle(WearStyle.editorialInk)
            .background(WearStyle.editorialCanvas.ignoresSafeArea())
            .navigationTitle("Adaugă haine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(WearStyle.editorialCanvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Închide", action: close)
                }
            }
            .alert("Renunți la pozele rămase în lot?", isPresented: $confirmClose) {
                Button("Continuă importul", role: .cancel) {}
                if betaImport {
                    Button("Păstrează lotul pentru mai târziu") {
                        work?.cancel()
                        batch.interrupt()
                        if batch.persist() { dismiss() }
                    }
                }
                Button("Renunță", role: .destructive) {
                    work?.cancel()
                    batch.discard()
                    dismiss()
                }
            }
            .alert("Rezumatul lotului", isPresented: $showingBatchSummary) {
                Button("Înapoi la lot", role: .cancel) {}
            } message: {
                Text("\(totalSaved) salvate · \(batch.removedCount) scoase · \(batch.entries.count(where: \.failed)) nereușite · \(batch.entries.count) rămase")
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                GarmentCamera { captured in
                    takingPhoto = false
                    if let captured { load([.camera(captured)]) }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $entryPresentation) { presentation in
                if betaImport {
                    BetaBatchReviewSheet(
                        batch: batch,
                        startingID: presentation.id,
                        reviewRemaining: presentation.mode == .sequentialReview
                    )
                } else {
                    SmartImportEntrySheet(batch: batch, id: presentation.id)
                }
            }
            .onAppear {
                if betaImport { batch.reconcile(with: store) }
            }
            .onChange(of: photos) { _, selected in
                guard !selected.isEmpty else { return }
                photos = []
                load(selected.map(GarmentImportSource.library))
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    batch.stopEnhanced()
                    if batch.isWorking {
                        work?.cancel()
                        batch.interrupt()
                    }
                }
            }
        }
        .tint(WearStyle.editorialAccent)
        .interactiveDismissDisabled(!batch.entries.isEmpty)
    }

    @ViewBuilder private var thermalBackpressureControls: some View {
        if batch.isCooling {
            Label("Telefonul e prea cald. Importul se reia când se răcește.", systemImage: "thermometer")
                .font(.subheadline)
                .accessibilityIdentifier("import-thermal-wait")
            Button("Oprește așteptarea") {
                work?.cancel()
                batch.interrupt()
            }
            .accessibilityIdentifier("import-thermal-cancel")
        } else if batch.canResumeQueuedPhotos {
            Text("Pozele rămase sunt aici. Reia importul după ce se răcește telefonul.")
                .font(.subheadline)
            Button("Reia importul") {
                let context = store.smartImportContext
                work = Task { await batch.resumeQueuedPhotos(context: context) }
            }
            .accessibilityIdentifier("import-thermal-resume")
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 24) {
            SmartImportHeading(title: "Adaugă în dulap",
                               detail: "O fotografie pentru fiecare piesă. Verifică sugestiile, apoi salvează.")
            sourcePanel
            #if DEBUG
            if SmartImportQA.active {
                Button("Încarcă fotografiile de test") { load(SmartImportQA.sources()) }
                    .buttonStyle(WearButton(primary: false, editorial: true))
                    .accessibilityIdentifier("smart-import-qa-photos")
            }
            #endif
            VStack(alignment: .leading, spacing: 12) {
                Text(importLocale.language.languageCode?.identifier == "en" ? "Optional category" : "Categorie opțională")
                    .font(WearStyle.editorialTitle)
                    .accessibilityAddTraits(.isHeader)
                categoryPicker
            }
            if let category {
                SmartImportCard {
                    GarmentSeasonLink(title: "Sezoanele lotului", suggested: Garment(category: category).suggestedSeasons, seasons: $seasons)
                }
            }
        }
    }

    private var sourcePanel: some View {
        VStack(spacing: 16) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "tshirt")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(WearStyle.editorialAccent)
                    .accessibilityHidden(true)
            }
            Text("Fotografiază o piesă")
                .font(WearStyle.editorialTitle)
                .accessibilityAddTraits(.isHeader)
            sourceButtons
            GuidedCaptureTips()
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(WearStyle.editorialSurface, in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(WearStyle.editorialStrongBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }


    @ViewBuilder private var categoryPicker: some View {
        if let taxonomy = CanonicalGarmentTaxonomy.shared {
            let english = importLocale.language.languageCode?.identifier == "en"
            let selected = presetFamilyID.flatMap(taxonomy.family(for:))
            let title = english ? "Category" : "Categorie"
            Menu {
                Button(english ? "Automatic" : "Automată") {
                    presetFamilyID = nil
                    category = nil
                    seasons = nil
                }
                ForEach(GarmentCategory.importCategories) { bucket in
                    let options = taxonomy.families.filter { $0.displayCategory == bucket }
                    if !options.isEmpty {
                        Section(GarmentOntologyUI.categoryLabel(bucket, english: english)) {
                            ForEach(options) { family in
                                Button {
                                    presetFamilyID = family.id
                                    category = family.displayCategory
                                    seasons = nil
                                } label: {
                                    if selected?.id == family.id {
                                        Label(english ? family.labels.en : family.labels.ro, systemImage: "checkmark")
                                    } else {
                                        Text(english ? family.labels.en : family.labels.ro)
                                    }
                                }
                                .accessibilityIdentifier("import-preset-family-\(family.id)")
                            }
                        }
                    }
                }
            } label: {
                SmartAttributeRow(title: title,
                                  value: selected.map { english ? $0.labels.en : $0.labels.ro } ?? (english ? "Automatic" : "Automată"))
            }
            .accessibilityLabel(title)
            .accessibilityIdentifier("import-category-family-preset")
        } else {
            legacyCategoryPicker
        }
    }

    private var legacyCategoryPicker: some View {
        ImportChipLayout() {
            ForEach(GarmentCategory.importCategories) { option in
                let selected = option == category
                Button {
                    category = selected ? nil : option
                    seasons = nil
                } label: {
                    Text(chipTitle(option))
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .foregroundStyle(selected ? WearStyle.editorialOnPrimary : WearStyle.editorialSecondary)
                        .background(selected ? WearStyle.editorialPrimary : WearStyle.editorialSurface, in: Capsule())
                        .overlay { Capsule().strokeBorder(WearStyle.editorialBorder).allowsHitTesting(false) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityHint("Setează categoria pentru fotografiile pe care urmează să le alegi")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("import-category-\(option.rawValue)")
            }
        }
    }

    private func chipTitle(_ category: GarmentCategory) -> String {
        switch category {
        case .shirts: "Bluze"
        case .sweaters: "Pulovere"
        case .trousers: "Pantaloni"
        case .skirts: "Fuste"
        case .dress: "Rochii"
        case .outerwear: "Geci și paltoane"
        case .shoes: "Pantofi"
        case .accessory: "Accesorii"
        default: category.title
        }
    }

    private var betaImport: Bool { Bundle.main.bundleIdentifier == MarqoBetaProvider.betaBundleIdentifier }

    private var betaBatchOverview: some View {
        let ready = batch.entries.filter { batch.isReady($0) }
        let failed = batch.entries.filter(\.failed)
        let attention = batch.entries.filter { !$0.failed && !batch.isReady($0) }
        return VStack(alignment: .leading, spacing: 16) {
            SmartImportHeading(title: "Lotul de fotografii",
                               detail: "\(batch.entries.count) fotografii în lot",
                               identifier: "import-review")
            if batch.isWorking {
                ProgressView(value: Double(batch.entries.filter { !$0.processing && ($0.photo != nil || $0.failed) }.count),
                             total: Double(max(1, batch.entries.count))) {
                    Text("Se pregătesc fotografiile…")
                }
                .tint(WearStyle.editorialAccent)
                .accessibilityIdentifier("import-batch-progress")
            }
            if totalSaved > 0 {
                Label("\(totalSaved) piese salvate în dulap", systemImage: "checkmark.seal")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("import-batch-saved")
            }
            if batch.removedCount > 0 {
                Text("\(batch.removedCount) fotografii scoase din lot")
                    .font(.footnote).foregroundStyle(WearStyle.editorialSecondary)
            }
            if batch.persistenceError {
                Label("Lotul nu a putut fi păstrat. Lasă importul deschis și încearcă din nou.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .accessibilityIdentifier("import-batch-persistence-error")
                Button("Încearcă să păstrezi lotul din nou") { _ = batch.persist() }
                    .frame(minHeight: 44)
            }
            batchActions
            if !batch.isWorking, !attention.isEmpty || !failed.isEmpty {
                let pending = attention.count(where: { !batch.reviewReasons($0).isEmpty })
                Text(batchStatusSummary(ready: ready.count, pending: pending, failed: failed.count))
                    .font(.subheadline)
                    .foregroundStyle(WearStyle.editorialSecondary)
                    .accessibilityIdentifier("import-batch-needs-review")
            }
            betaRows(batch.entries)
            if !batch.isWorking && batch.entries.count < GarmentImportBatch.maximumPhotos { sourceButtons }
        }
    }

    private func batchStatusSummary(ready: Int, pending: Int, failed: Int) -> String {
        var parts = ["\(ready) gata de adăugat"]
        if pending > 0 { parts.append("\(pending) de verificat") }
        if failed > 0 { parts.append("\(failed) nereușite") }
        return parts.joined(separator: " · ")
    }

    private func betaRows(_ entries: [GarmentImportEntry]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(entries, id: \.id) { entry in
                let position = (batch.entries.firstIndex { $0.id == entry.id } ?? 0) + 1
                Button {
                    if selectingRows {
                        if marked.remove(entry.id) == nil { marked.insert(entry.id) }
                    } else {
                        entryPresentation = EntryPresentation(
                            id: entry.id,
                            mode: batch.reviewReasons(entry).isEmpty ? .edit : .sequentialReview
                        )
                    }
                } label: {
                    entryTile(entry)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Poza \(position), \(entry.draft.garment.title)")
                .accessibilityValue(batchAccessibilityValue(entry))
                .accessibilityAddTraits(marked.contains(entry.id) ? .isSelected : [])
                .accessibilityIdentifier("import-item-\(position)")
            }
        }
    }

    private var batchReview: some View {
        VStack(alignment: .leading, spacing: 16) {
            SmartImportHeading(title: "Verifică pozele",
                               detail: "\(batch.readyCount) din \(batch.entries.count) piese gata de adăugat",
                               identifier: "import-review")
            if betaImport {
                let reviewCount = batch.entries.count(where: { $0.requiresBetaReview })
                if reviewCount > 0 {
                    Label("\(reviewCount) fotografii de verificat", systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .accessibilityIdentifier("import-batch-needs-review")
                }
            }
            if batch.isWorking {
                ProgressView(value: Double(batch.entries.filter { !$0.processing && ($0.photo != nil || $0.failed) }.count),
                             total: Double(max(1, batch.entries.count))) {
                    Text(batch.isCooling ? "Așteptăm să se răcească telefonul…" : "Se pregătesc pozele…")
                }
                .tint(WearStyle.editorialAccent)
                .accessibilityIdentifier("import-batch-progress")
            }
            if savedCount > 0 {
                Text(savedTitle).font(.subheadline.weight(.semibold))
            }
            batchActions
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(betaImport && !selectingRows && !batch.isWorking
                        ? Array(batch.entries.enumerated()).sorted {
                            if $0.element.requiresBetaReview != $1.element.requiresBetaReview {
                                return $0.element.requiresBetaReview
                            }
                            return $0.offset < $1.offset
                        }
                        : Array(batch.entries.enumerated()), id: \.element.id) { index, entry in
                    Button {
                        if selectingRows {
                            if marked.remove(entry.id) == nil { marked.insert(entry.id) }
                        } else {
                            entryPresentation = EntryPresentation(id: entry.id, mode: .edit)
                        }
                    } label: {
                        entryTile(entry)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Poza \(index + 1), \(entry.category.title)")
                    .accessibilityValue(batchAccessibilityValue(entry))
                    .accessibilityHint(selectingRows ? "Selectează această piesă pentru lot" : "Editează detaliile piesei")
                    .accessibilityAddTraits(marked.contains(entry.id) ? .isSelected : [])
                    .accessibilityIdentifier("import-item-\(index + 1)")
                }
            }
            if !batch.isWorking && batch.entries.count < GarmentImportBatch.maximumPhotos { sourceButtons }
        }
    }

    private var batchActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { bulkButtons }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 0) { bulkButtons }
        }
        .disabled(batch.isWorking)
    }

    @ViewBuilder private var bulkButtons: some View {
        Button(selectingRows ? "Gata" : "Selectează piese") {
            selectingRows.toggle()
            marked = []
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("import-select-rows")
        if selectingRows {
            Group {
                if CanonicalGarmentTaxonomy.shared != nil {
                    NavigationLink("Categorie pentru \(marked.count) piese") {
                        GarmentFamilyPicker(title: "Categorie pentru lot", selectedID: nil,
                                            preferredCategories: GarmentCategory.importCategories) { family in
                            guard let family, !batch.isWorking else { return }
                            batch.setFamily(family.id, for: marked)
                            selectingRows = false
                            marked = []
                        }
                    }
                } else {
                    Menu("Categorie pentru \(marked.count) piese") {
                        ForEach(GarmentCategory.importCategories) { option in
                            Button(option.title) {
                                batch.setCategory(option, for: marked)
                                selectingRows = false
                                marked = []
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 44)
            .disabled(marked.isEmpty)
            .accessibilityIdentifier("import-bulk-category")
        }
    }

    private func entryTile(_ entry: GarmentImportEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SmartImportPreview(url: entry.image?.thumbnail, fullSize: false, fallbackURL: entry.photo?.original.thumbnail)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if selectingRows {
                        Image(systemName: marked.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(WearStyle.editorialPrimary)
                            .padding(8)
                            .background(WearStyle.editorialSurface, in: Circle())
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.draft.garment.title)
                    .font(WearStyle.editorialTitle)
                    .foregroundStyle(WearStyle.editorialInk)
                if betaImport {
                    if entry.photo != nil {
                        let garment = entry.draft.garment
                        Text(garment.category == .unknown ? "Categorie de ales" : GarmentOntologyUI.garmentCategoryLabel(
                            garment, english: importLocale.language.languageCode?.identifier == "en"))
                            .font(.caption)
                        if !FashionSubtype.importOptions(for: garment.category).isEmpty {
                            Text(garment.fashionAttributes?.subtype?.definition.title ?? "Tip necompletat")
                                .font(.caption)
                        }
                        Text(garment.color == .other ? "Culoare necompletată" : garment.color.title)
                            .font(.caption)
                    }
                    let reasons = reviewLabels(entry)
                    if reasons.isEmpty {
                        Text(status(entry)).font(.caption).foregroundStyle(WearStyle.editorialSecondary)
                    } else {
                        Label(reasons.joined(separator: " · "), systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(WearStyle.editorialAccent)
                    }
                } else {
                    if let subtype = entry.draft.garment.fashionAttributes?.subtype,
                       subtype.definition.title != entry.draft.garment.title {
                        Text(subtype.definition.title).font(.caption)
                    }
                    Text(status(entry)).font(.caption).foregroundStyle(WearStyle.editorialAccent)
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WearStyle.editorialSurface, in: RoundedRectangle(cornerRadius: 20))
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(WearStyle.editorialBorder).allowsHitTesting(false) }
    }

    private func reviewLabels(_ entry: GarmentImportEntry) -> [String] {
        let garment = entry.draft.garment
        return batch.reviewReasons(entry).map { reason in
            switch reason {
            case .category:
                if garment.category == .unknown { return "Lipsește categoria" }
                return "Categorie incertă"
            case .primaryColor: return garment.color == .other ? "Lipsește culoarea" : "Culoare nesigură"
            case .subtype: return garment.fashionAttributes?.subtype == nil ? "Tip necompletat" : "Verifică tipul"
            case .duplicate, .multipleGarments: return reason.label
            }
        }
    }

    private func batchAccessibilityValue(_ entry: GarmentImportEntry) -> String {
        guard betaImport, entry.photo != nil else { return status(entry) }
        let garment = entry.draft.garment
        var labels = [status(entry)] + reviewLabels(entry)
        if !FashionSubtype.importOptions(for: garment.category).isEmpty {
            labels.append(garment.fashionAttributes?.subtype?.definition.title ?? "Tip necompletat")
        }
        labels.append(garment.color == .other ? "Culoare necompletată" : garment.color.title)
        return labels.joined(separator: ", ")
    }

    private func status(_ entry: GarmentImportEntry) -> String {
        if entry.processing { return "Se analizează" }
        if entry.failed { return "Poza necesită reîncercare" }
        if entry.photo == nil { return "În așteptare" }
        if batch.isDuplicate(entry) && !entry.allowDuplicate { return "Posibil duplicat" }
        if entry.category == .unknown { return "Alege categoria" }
        if betaImport && entry.requiresBetaReview { return "De verificat" }
        if batch.isNearDuplicate(entry) { return "Gata de adăugat · Fotografie asemănătoare" }
        return "Gata de adăugat"
    }

    private var sourceButtons: some View {
        VStack(spacing: 8) {
            PhotosPicker(selection: $photos, maxSelectionCount: max(1, GarmentImportBatch.maximumPhotos - batch.entries.count),
                         selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .compatible) {
                Label("Alege din Fotografii", systemImage: "plus")
            }
            .buttonStyle(WearButton(primary: batch.entries.isEmpty, editorial: true))
            .accessibilityIdentifier("import-select-photos")
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Deschide camera", systemImage: "camera") { takingPhoto = true }
                    .buttonStyle(WearButton(primary: false, editorial: true))
                    .accessibilityIdentifier("import-camera")
            }
        }
        .disabled(batch.isWorking)
    }

    @ViewBuilder private var footer: some View {
        if finished || !batch.entries.isEmpty {
            VStack(spacing: 8) {
                if finished {
                    Button("Adaugă alte piese") {
                        if betaImport { batch.finishSession() }
                        savedCount = 0
                        category = nil
                        presetFamilyID = nil
                        seasons = nil
                        storageMessage = nil
                    }
                    .buttonStyle(WearButton(primary: false, editorial: true))
                    .accessibilityIdentifier("import-another-category")
                    if let onFirstOutfit, store.canDress {
                        Button("Vezi prima ținută", systemImage: "sparkles") {
                            if betaImport { batch.finishSession() }
                            dismiss()
                            onFirstOutfit()
                        }
                        .buttonStyle(WearButton())
                        .accessibilityIdentifier("import-first-outfit")
                    }
                    Button(onFirstOutfit == nil ? "Mergi la Dulap" : "Închide") {
                        if betaImport { batch.finishSession() }
                        dismiss()
                    }
                        .buttonStyle(WearButton(primary: onFirstOutfit == nil || !store.canDress))
                        .accessibilityIdentifier("import-done")
                } else {
                    if batch.persistenceError {
                        Button("Reîncearcă păstrarea lotului") { batch.persist() }
                            .frame(minHeight: 44)
                        Text("Ciorna nu s-a putut salva pe telefon. Lasă importul deschis.")
                            .foregroundStyle(WearStyle.editorialSecondary)
                            .font(.footnote)
                    }
                    if let storageMessage {
                        Text(storageMessage)
                            .font(.footnote)
                            .foregroundStyle(WearStyle.editorialSecondary)
                    }
                    if betaImport && batch.isBatchSession && !batch.isWorking && !selectingRows,
                       batch.readyCount > 0 {
                        Button(confirmTitle, action: save)
                            .buttonStyle(WearButton(editorial: true))
                            .accessibilityIdentifier("import-confirm")
                    } else if betaImport && batch.isBatchSession && !batch.isWorking && !selectingRows,
                              let first = batch.entries.first(where: { !batch.reviewReasons($0).isEmpty }) {
                        let count = batch.entries.count(where: { !batch.reviewReasons($0).isEmpty })
                        Button(count == 1 ? "Verifică o piesă" : "Verifică cele \(count) piese") {
                            entryPresentation = EntryPresentation(id: first.id, mode: .sequentialReview)
                        }
                        .buttonStyle(WearButton(editorial: true))
                        .accessibilityIdentifier("import-batch-primary-review")
                    } else if betaImport && batch.isBatchSession && !batch.isWorking && !selectingRows,
                              batch.readyCount == 0, let failed = batch.entries.first(where: \.failed) {
                        Button("Rezolvă fotografiile nereușite") {
                            entryPresentation = EntryPresentation(id: failed.id, mode: .edit)
                        }
                        .buttonStyle(WearButton(editorial: true))
                        .accessibilityIdentifier("import-batch-primary-recover")
                        Button("Vezi rezumatul") { showingBatchSummary = true }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("import-batch-recovery-summary")
                    } else {
                    Button(confirmTitle, action: save)
                        .buttonStyle(WearButton(editorial: true))
                        .disabled(batch.readyCount == 0 || batch.isWorking || selectingRows)
                        .accessibilityIdentifier("import-confirm")
                    }
                }
            }
            .padding(.horizontal, WearStyle.gutter)
            .padding(.vertical, 8)
            .background(WearStyle.editorialCanvas)
        }
    }

    private var savedTitle: String {
        switch totalSaved {
        case 0: "Lot încheiat fără piese adăugate"
        case 1: "Ai adăugat o piesă"
        default: "Ai adăugat \(totalSaved) piese"
        }
    }

    private var confirmTitle: String {
        if batch.entries.count == 1 && (!betaImport || !batch.isBatchSession) { return "Adaugă în dulap" }
        let count = batch.readyCount
        if count == 0 { return "Nicio piesă gata de adăugat" }
        return count == 1 ? "Adaugă o piesă" : "Adaugă \(count) piese"
    }

    private func load(_ sources: [GarmentImportSource]) {
        let selectedCategory = category ?? .unknown
        let selectedSeasons = seasons
        let family = presetFamilyID
        let context = store.smartImportContext
        work = Task {
            #if DEBUG
            await SmartImportQA.measureImport {
                await batch.add(sources, category: selectedCategory, familyID: family, seasons: selectedSeasons, context: context)
                return batch.entries.count(where: { $0.photo != nil })
            }
            #else
            await batch.add(sources, category: selectedCategory, familyID: family, seasons: selectedSeasons, context: context)
            #endif
        }
    }

    private func close() {
        if batch.entries.isEmpty {
            batch.stopEnhanced()
            work?.cancel()
            dismiss()
        } else {
            confirmClose = true
        }
    }

    private func save() {
        do {
            let count = try batch.save(to: store)
            if count > 0 && !reduceMotion {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            }
            savedCount += count
            storageMessage = nil
            if count > 0 { AccessibilityNotification.Announcement(savedTitle).post() }
        } catch {
            storageMessage = "Piesele nu au putut fi salvate. Pozele sunt încă aici. Încearcă din nou."
        }
    }
}

private struct ImportChipLayout: Layout {
    private let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + gap }
        let frames = frames(for: subviews, width: width)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, subview) in zip(frames(for: subviews, width: bounds.width), subviews) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var offset = CGPoint.zero
        var rowHeight: CGFloat = 0
        return subviews.map { item in
            let ideal = item.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : item.sizeThatFits(.init(width: width, height: nil))
            if offset.x > 0 && offset.x + size.width > width {
                offset = CGPoint(x: 0, y: offset.y + rowHeight + gap)
                rowHeight = 0
            }
            let frame = CGRect(origin: offset, size: size)
            offset.x += size.width + gap
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}

struct SmartImportHeading: View {
    let title: String
    var detail: String?
    var identifier = "smart-import-heading"
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 38

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: titleSize, weight: .regular, design: .serif))
                .tracking(-0.9)
                .foregroundStyle(WearStyle.editorialInk)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(identifier)
            if let detail {
                Text(detail).foregroundStyle(WearStyle.editorialSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SmartImportPreview: View {
    let url: URL?
    var label: String?
    var fullSize = true
    var framing: GarmentPhotoFraming?
    var fallbackURL: URL?
    var fallbackFraming: GarmentPhotoFraming?

    var body: some View {
        let preview = WearStudioPhoto(url: url, placeholder: "photo", fullSize: fullSize, framing: framing,
                                      fallbackURL: fallbackURL, fallbackFraming: fallbackFraming)
        if let label {
            preview.accessibilityLabel(label).accessibilityAddTraits(.isImage)
        } else {
            preview.accessibilityHidden(true)
        }
    }
}

private struct BetaBatchReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store
    let batch: GarmentImportBatch
    let reviewRemaining: Bool
    @State private var currentID: UUID
    @State private var initialReasons: [GarmentImportReviewReason]
    @State private var showAll = false
    @State private var saveError: String?

    init(batch: GarmentImportBatch, startingID: UUID, reviewRemaining: Bool) {
        self.batch = batch
        self.reviewRemaining = reviewRemaining
        self._currentID = State(initialValue: startingID)
        self._initialReasons = State(initialValue: batch.entry(startingID).map(batch.reviewReasons) ?? [])
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let position = batch.entries.firstIndex(where: { $0.id == currentID }) {
                    Text("Poza \(position + 1) din \(batch.entries.count)")
                        .font(.subheadline)
                        .accessibilityIdentifier("import-sequential-position")
                        .padding(.top, 8)
                }
                SmartImportEntryReview(batch: batch, id: currentID,
                                       focusedBatchReview: reviewRemaining && !showAll,
                                       initialFocus: initialReasons) {
                    let later = laterIDs
                    batch.remove(currentID)
                    advance(in: later)
                }
                .id(currentID)
                .padding(WearStyle.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WearStyle.editorialCanvas.ignoresSafeArea())
            .navigationTitle(reviewRemaining ? "Verifică piesa" : "Editează piesa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(WearStyle.editorialCanvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Înapoi la lot") { dismiss() } }
                if reviewRemaining {
                    ToolbarItem(placement: .primaryAction) {
                        Button(showAll ? "Doar de verificat" : "Toate detaliile") { showAll.toggle() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 4) {
                    if reviewRemaining, let entry = batch.entry(currentID) {
                        if let saveError {
                            Text(saveError).font(.footnote).foregroundStyle(WearStyle.editorialSecondary)
                        }
                        Button("Confirmă și adaugă", action: save)
                            .buttonStyle(WearButton(editorial: true))
                            .accessibilityIdentifier("import-sequential-confirm")
                            .disabled(!batch.canSaveAfterReview(entry))
                        Button("Verific mai târziu") { advance(in: laterIDs) }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("import-sequential-next")
                    } else {
                        Button("Înapoi la lot") { dismiss() }
                            .buttonStyle(WearButton(editorial: true))
                            .accessibilityIdentifier("import-entry-return-to-batch")
                    }
                }
                .padding(.horizontal, WearStyle.gutter)
                .padding(.vertical, 8)
                .background(WearStyle.editorialCanvas)
            }
        }
    }

    private var laterIDs: [UUID] {
        let ids = batch.entries.map(\.id)
        guard let current = ids.firstIndex(of: currentID) else { return [] }
        return Array(ids.dropFirst(current + 1))
    }

    private func save() {
        let later = laterIDs
        do {
            let count = try batch.saveReviewed(currentID, to: store)
            guard count > 0 || batch.entry(currentID) == nil else {
                saveError = "Verifică detaliile sau posibilul duplicat."
                return
            }
            AccessibilityNotification.Announcement("Piesa a fost adăugată în dulap.").post()
            advance(in: later)
        } catch {
            saveError = "Piesa nu s-a putut salva. Modificările sunt păstrate. Încearcă din nou."
        }
    }

    private func advance(in later: [UUID]) {
        guard reviewRemaining,
              let next = later.lazy.compactMap({ self.batch.entry($0) }).first(where: { !self.batch.reviewReasons($0).isEmpty })
        else { dismiss(); return }
        currentID = next.id
        initialReasons = batch.reviewReasons(next)
        showAll = false
        saveError = nil
    }
}

private struct SmartImportEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    let batch: GarmentImportBatch
    let id: UUID

    var body: some View {
        NavigationStack {
            ScrollView {
                SmartImportEntryReview(batch: batch, id: id) {
                    batch.remove(id)
                    dismiss()
                }
                .padding(WearStyle.gutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WearStyle.editorialCanvas.ignoresSafeArea())
            .navigationTitle("Editează piesa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Gata") { dismiss() } }
            }
        }
    }
}

/// Guidance is optional; the native camera and Photos picker work independently.
private struct GuidedCaptureTips: View {
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                tip("O singură haină, întreagă. Lasă puțin spațiu în jurul ei.", symbol: "viewfinder")
                tip("Folosește un umeraș; pentru pantaloni sau fuste, unul cu cleme.", symbol: "hanger")
                tip("Alege un fundal neutru care contrastează cu haina și lumină uniformă, fără umbre dure.", symbol: "sun.max")
                tip("Pune ambii pantofi din aceeași pereche în cadru, unul lângă altul.", symbol: "shoeprints.fill")
            }
            .padding(.top, 8)
            .accessibilityIdentifier("import-capture-tips-content")
        } label: {
            Text("Sfaturi pentru o poză mai clară")
                .frame(minHeight: 44, alignment: .leading)
        }
        .font(.subheadline)
        .foregroundStyle(WearStyle.editorialSecondary)
        .accessibilityIdentifier("import-capture-tips")
    }

    private func tip(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(WearStyle.editorialAccent)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SmartImportEntryReview: View {
    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var taxonomyLocale
    let batch: GarmentImportBatch
    let id: UUID
    var focusedBatchReview = false
    var initialFocus: [GarmentImportReviewReason] = []
    let remove: () -> Void
    @State private var replacement: PhotosPickerItem?
    @State private var takingPhoto = false
    @State private var showComparison = false
    @State private var adaptiveStudio = false
    @State private var pendingStudioColors: AcceptedMaskColors.Proposal?
    @State private var studioColors: AcceptedMaskColors.Proposal?

    @State private var captureQuality: CaptureQualitySignal?

    var body: some View {
        if let entry = batch.entry(id) {
            VStack(alignment: .leading, spacing: 16) {
                SmartImportHeading(title: "Noua ta piesă", detail: typeSize.isAccessibilitySize ? nil : detail(entry),
                                   identifier: "import-review")
                if let image = entry.image {
                    SmartImportPreview(url: image.full, label: "Fotografia piesei", fallbackURL: entry.photo?.original.full)
                        .frame(height: typeSize.isAccessibilitySize ? 184 : 288)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .accessibilityIdentifier("import-garment-photo")
                    if Bundle.main.bundleIdentifier == MarqoBetaProvider.betaBundleIdentifier {
                        betaDraft(entry)
                    }
                    if let captureQuality {
                        Label(captureQuality.advice, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(WearStyle.editorialSecondary)
                            .accessibilityIdentifier("import-photo-quality-advice")
                    }
                    if entry.photo?.cutout != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            WearEyebrow(text: "Photo Studio")
                            Picker("Prezentarea fotografiei", selection: Binding(
                                get: { batch.entry(id)?.useOriginal ?? false },
                                set: { batch.setOriginal($0, for: id) }
                            )) {
                                Text("Decupată").tag(false)
                                Text("Originală").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("import-photo-presentation")
                            .disabled(batch.isWorking)
                            Text(entry.photo?.cutoutNeedsReview == true
                                 ? "Decupare de probă. Verifică dacă vezi haina întreagă, fără bucăți de fundal. Poți păstra originalul."
                                 : "Alege cum apare piesa în dulap. Fotografia originală rămâne disponibilă.")
                                .font(.footnote)
                                .foregroundStyle(WearStyle.secondary)
                        }
                    } else if entry.photo != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Am păstrat fotografia originală", systemImage: "photo")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(WearStyle.ink)
                            Text("Poți salva piesa cu poza originală. Pentru a încerca din nou, pune haina întreagă pe un fundal simplu, contrastant, fără alte obiecte.")
                                .font(.footnote)
                                .foregroundStyle(WearStyle.secondary)
                        }
                        .accessibilityIdentifier("import-original-fallback")
                    }
                } else if !entry.failed {
                    ProgressView(entry.processing ? "Analizăm fotografia…" : "Poza este în așteptare…")
                        .frame(maxWidth: .infinity, minHeight: 144)
                        .accessibilityIdentifier("import-single-progress")
                }
                if AdaptivePhotoStudio.enabled, entry.photo != nil {
                    Button("Îmbunătățește decupajul", systemImage: "viewfinder") { adaptiveStudio = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("import-adaptive-photo")
                        .disabled(batch.isWorking)
                }
                if entry.image != nil {
                    if entry.category == .unknown {
                        Text("Alege categoria ca să poți adăuga piesa.")
                            .foregroundStyle(WearStyle.editorialAccent)
                            .accessibilityIdentifier("smart-import-missing-category")
                    }
                    if entry.draft.enhancedMultiple == true {
                        SmartImportCard {
                            Text("În fotografie par să fie mai multe piese.")
                            Button("Confirmă că fotografia arată o singură piesă") {
                                batch.confirmSingleForeground(id)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                    if batch.isDuplicate(entry) && !entry.allowDuplicate {
                        SmartImportCard {
                            Text("Aceeași fotografie apare deja în lot sau în dulap.")
                                .foregroundStyle(WearStyle.editorialSecondary)
                            Button("Păstrează și această piesă") { batch.keepDuplicate(id) }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("import-keep-duplicate")
                        }
                    }
                    if batch.isNearDuplicate(entry) {
                        SmartImportCard {
                            Text("O fotografie asemănătoare există deja. Verifică dacă este aceeași piesă; poți continua fără să elimini nimic.")
                                .foregroundStyle(WearStyle.editorialSecondary)
                                .accessibilityIdentifier("import-near-duplicate-advice")
                        }
                    }
                    if showComparison {
                        GarmentSuggestionComparison(draft: draftBinding(entry))
                    }
                    if Bundle.main.bundleIdentifier == MarqoBetaProvider.betaBundleIdentifier {
                        if !focusedBatchReview {
                            betaAlternatives(entry)
                            DisclosureGroup("Detaliile piesei") {
                                GarmentAttributeFields(draft: draftBinding(entry))
                            }
                        }
                    } else {
                        Text("Detaliile piesei").font(WearStyle.editorialTitle).accessibilityAddTraits(.isHeader)
                        GarmentAttributeFields(draft: draftBinding(entry))
                        betaAlternatives(entry)
                    }
                }
                photoActions(entry)
            }
            .task(id: entry.photo?.originalSourceURL ?? entry.photo?.original.full) {
                captureQuality = nil
                guard let url = entry.photo?.originalSourceURL ?? entry.photo?.original.full else { return }
                let signal = await Task.detached(priority: .utility) { CaptureQualitySignal.inspect(url) }.value
                guard !Task.isCancelled else { return }
                captureQuality = signal
            }
            .sheet(isPresented: $adaptiveStudio, onDismiss: {
                studioColors = pendingStudioColors
                pendingStudioColors = nil
            }) {
                if let current = batch.entry(id), let photo = current.photo {
                    AdaptivePhotoStudioSheet(source: photo.originalSourceURL ?? photo.original.full,
                                             previousCutout: photo.cutout?.full, canPair: current.category == .shoes) {
                        pendingStudioColors = try batch.acceptStudioCutout($0, to: id)
                    }
                }
            }
            .sheet(item: $studioColors) { proposal in
                AcceptedMaskColorsReview(proposal: proposal) { primary, secondary in
                    guard studioColors?.id == proposal.id else { return false }
                    return batch.confirmStudioColors(proposal, for: id, approvePrimary: primary, approveSecondary: secondary)
                }
            }
            .onChange(of: replacement) { _, new in
                guard let new else { return }
                replacement = nil
                analyze(replacingWith: .library(new))
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                GarmentCamera { capture in
                    takingPhoto = false
                    if let capture { analyze(replacingWith: .camera(capture)) }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func betaDraft(_ entry: GarmentImportEntry) -> some View {
        let garment = entry.draft.garment
        let review = entry.draft.betaReviewFields
        let reasons = batch.reviewReasons(entry)
        let allSubtypes = FashionSubtype.importOptions(for: garment.category)
        let assessment = entry.draft.assessment
        let categories = orderedChoices(assessment?.betaCategoryAlternatives ?? [], available: GarmentCategory.importCategories)
        let subtypes = orderedChoices(assessment?.betaSubtypeAlternatives(for: garment.category) ?? [], available: allSubtypes)
        let colors = orderedChoices(assessment?.betaRawColorAlternatives ?? [],
                                    available: GarmentColor.allCases.filter { !focusedBatchReview || $0 != .other })
        let focus = Set(reasons + initialFocus)
        return SmartImportCard {
            Text("Verifică piesa")
                .font(WearStyle.editorialTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("import-beta-draft")
            if !focusedBatchReview || focus.contains(.category) {
                if CanonicalGarmentTaxonomy.shared != nil {
                    familyDraftField(garment: garment, categories: assessment?.betaCategoryAlternatives ?? [],
                                     needsReview: review.contains(.category))
                } else {
                    betaDraftField(.category, garment: garment, needsReview: review.contains(.category),
                                   choices: categories.map { (Optional($0.rawValue), $0.title) })
                }
            }
            if !focusedBatchReview || focus.contains(.primaryColor) {
                betaDraftField(.color, garment: garment, needsReview: review.contains(.color),
                               choices: colors.map { (Optional($0.rawValue), $0 == .other ? "Necunoscută" : $0.title) })
                if focusedBatchReview {
                    GarmentOntologyColorLink(draft: draftBinding(entry), focusedReview: true)
                        .disabled(batch.isWorking)
                }
            }
            if !focusedBatchReview || focus.contains(.subtype) {
                if let familyID = garment.resolvedOntology?.familyID,
                   let taxonomy = CanonicalGarmentTaxonomy.shared,
                   !taxonomy.types(inFamily: familyID).isEmpty {
                    familyTypeDraftField(entry, familyID: familyID, taxonomy: taxonomy)
                } else if !subtypes.isEmpty {
                    betaDraftField(.subtype, garment: garment, needsReview: review.contains(.subtype),
                                   choices: [(nil, "Necunoscut")] + subtypes.map { (Optional($0.rawValue), $0.definition.title) })
                }
            }
            Text(focusedBatchReview
                 ? "Confirmă valorile afișate ca să adaugi piesa. Restul detaliilor se păstrează."
                 : "Poți edita acum. Adaugă în dulap salvează valorile afișate.")
                .font(.footnote)
                .foregroundStyle(WearStyle.editorialSecondary)
        }
    }

    private func familyDraftField(garment: Garment, categories: [GarmentCategory], needsReview: Bool) -> some View {
        let english = taxonomyLocale.language.languageCode?.identifier == "en"
        let title = english ? "Category" : "Categorie"
        let name = garment.category == .unknown ? (english ? "Choose" : "Alege")
            : GarmentOntologyUI.garmentCategoryLabel(garment, english: english)
        let label = needsReview && garment.category != .unknown ? name + (english ? " · Review" : " · De verificat") : name
        return NavigationLink {
            GarmentFamilyPicker(title: title, selectedID: garment.resolvedOntology?.familyID,
                                preferredCategories: categories) { family in
                guard let family, let taxonomy = CanonicalGarmentTaxonomy.shared,
                      !batch.isWorking, var draft = batch.entry(id)?.draft else { return }
                var item = draft.garment
                guard item.setCanonicalFamily(family.id, registry: taxonomy) else { return }
                if batch.isBatchSession { draft.editDuringBatchReview(item, field: .category) }
                else { draft.edit(item) }
                batch.setDraft(draft, for: id)
            }
        } label: {
            SmartAttributeRow(title: title, value: label)
        }
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityIdentifier(focusedBatchReview ? "import-sequential-field-category" : "import-item-category")
        .disabled(batch.isWorking)
    }

    private func familyTypeDraftField(_ entry: GarmentImportEntry, familyID: String,
                                      taxonomy: CanonicalGarmentTaxonomy) -> some View {
        let english = taxonomyLocale.language.languageCode?.identifier == "en"
        let title = english ? "Garment type" : "Tipul piesei"
        let selected = entry.draft.garment.resolvedOntology?.typeID
        let label = selected.flatMap(taxonomy.type(id:)).map { english ? $0.labels.en : $0.labels.ro }
            ?? (entry.draft.garment.fashionAttributes?.subtype?.definition.title ?? (english ? "Optional" : "Opțional"))
        return NavigationLink {
            GarmentOntologyPicker(
                title: title, types: taxonomy.types(inFamily: familyID),
                familyTitle: { GarmentOntologyUI.familyLabel($0, english: english) },
                selectedID: selected, suggestionIDs: Set(entry.draft.taxonomySuggestedTypeIDs),
                clearLabel: english ? "Skip garment type" : "Lasă tipul necompletat"
            ) { choice in
                guard !batch.isWorking, var draft = batch.entry(id)?.draft else { return }
                var item = draft.garment
                if let choice {
                    guard item.setCanonicalType(choice.id, registry: taxonomy) else { return }
                } else {
                    item.ontology?.typeID = nil
                    item.ontology?.typeSource = nil
                    item.ontology?.setMemberIDs = []
                    item.setAttribute(.subtype, value: nil)
                }
                if batch.isBatchSession { draft.editDuringBatchReview(item, field: .subtype) }
                else { draft.edit(item) }
                batch.setDraft(draft, for: id)
            }
        } label: {
            SmartAttributeRow(title: title, value: label)
        }
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityIdentifier(focusedBatchReview ? "import-sequential-field-subtype" : "garment-subtype")
        .disabled(batch.isWorking)
    }

    @ViewBuilder private func betaDraftField(_ field: GarmentAttribute, garment: Garment, needsReview: Bool,
                                choices: [(String?, String)]) -> some View {
        let current = garment.attributeValue(field)
        let ontologyLabel = currentOntologyLabel(field, garment: garment)
        let missing = ontologyLabel == nil && (current == nil || (field == .category && garment.category == .unknown)
            || (field == .color && garment.color == .other))
        let title = ontologyLabel ?? (missing ? "Alege" : (choices.first(where: { $0.0 == current })?.1 ?? current ?? "Alege"))
        let assessment = batch.entry(id)?.draft.assessment
        let ranked: [String] = switch field {
        case .category: assessment?.betaCategoryAlternatives.map(\.rawValue) ?? []
        case .subtype: assessment?.betaSubtypeAlternatives(for: garment.category).map(\.rawValue) ?? []
        case .color: assessment?.betaRawColorAlternatives.map(\.rawValue) ?? []
        default: []
        }
        let sorted = ranked.compactMap { key in choices.first { $0.0 == key } }
            + choices.filter { choice in !ranked.contains(choice.0 ?? "") }
        if focusedBatchReview {
            VStack(alignment: .leading, spacing: 6) {
                Text(field.title).font(.headline)
                ImportChipLayout {
                    ForEach(choices, id: \.0) { choice in
                        let selected = choice.0 == current
                        Button {
                            updateDraftField(field, value: choice.0)
                        } label: {
                            HStack(spacing: 5) {
                                if field == .color,
                                   let color = choice.0.flatMap(GarmentColor.init(rawValue:)),
                                   let rgb = FashionColor.labeled(color).first?.rgb {
                                    Circle().fill(Color(red: Double((rgb >> 16) & 255) / 255,
                                                        green: Double((rgb >> 8) & 255) / 255,
                                                        blue: Double(rgb & 255) / 255))
                                        .overlay { Circle().strokeBorder(WearStyle.editorialBorder, lineWidth: 1) }
                                        .frame(width: 14, height: 14)
                                        .accessibilityHidden(true)
                                }
                                Text(choice.1)
                                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(WearStyle.editorialCanvas, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("import-sequential-choice-\(field.rawValue)-\(choice.0 ?? "unknown")")
                        .disabled(batch.isWorking)
                    }
                }
            }
            .accessibilityIdentifier("import-sequential-field-\(field.rawValue)")
        } else {
        NavigationLink {
            WearSingleSelection(title: field.title, choices: sorted, selected: Binding(
                get: { batch.entry(id)?.draft.garment.attributeValue(field) },
                set: { updateDraftField(field, value: $0) }
            ), proposed: Set(ranked.map(Optional.some)))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(field.title)
                    .foregroundStyle(WearStyle.editorialInk)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(title).multilineTextAlignment(.trailing)
                    if needsReview && !missing {
                        Text("De verificat").font(.caption)
                    }
                }
                .foregroundStyle(WearStyle.editorialSecondary)
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .frame(minHeight: 44)
        }
        .accessibilityLabel(field.title)
        .accessibilityValue(needsReview && !missing ? "\(title), de verificat" : title)
        .accessibilityIdentifier("import-beta-draft-\(field.rawValue)")
        .disabled(batch.isWorking)
        }
    }

    private func currentOntologyLabel(_ field: GarmentAttribute, garment: Garment) -> String? {
        let english = taxonomyLocale.language.languageCode?.identifier == "en"
        switch field {
        case .subtype: return GarmentOntologyUI.confirmedTypeLabel(for: garment, english: english)
        case .color: return GarmentOntologyUI.confirmedColorLabel(for: garment, english: english)
        default: return nil
        }
    }

    private func orderedChoices<Value: Hashable>(_ suggested: [Value], available: [Value]) -> [Value] {
        let eligible = Set(available)
        var used = Set<Value>()
        return (suggested + available).filter { eligible.contains($0) && used.insert($0).inserted }
    }

    private func updateDraftField(_ field: GarmentAttribute, value: String?) {
        guard !batch.isWorking, var draft = batch.entry(id)?.draft else { return }
        var garment = draft.garment
        garment.setAttribute(field, value: value)
        if let taxonomy = CanonicalGarmentTaxonomy.shared {
            if field == .category, let id = garment.ontology?.typeID, let type = taxonomy.type(id: id),
               !taxonomy.isCompatible(type, category: garment.category) {
                garment.ontology?.typeID = nil
                garment.ontology?.typeSource = nil
            } else if field == .subtype, let id = garment.ontology?.typeID, let type = taxonomy.type(id: id),
                      garment.fashionAttributes?.subtype != type.legacySubtype {
                garment.ontology?.typeID = nil
                garment.ontology?.typeSource = nil
            }
            if field == .color, let primary = garment.ontology?.colors?.primary,
               taxonomy.legacyColor(for: primary.familyID) != garment.color {
                garment.ontology?.colors?.primary = nil
            }
        }
        if field == .color, let choice = value.flatMap(GarmentColor.init(rawValue:)) {
            garment.fashionAttributes?.secondaryColors?.remove(choice)
        }
        if batch.isBatchSession {
            draft.editDuringBatchReview(garment, field: field)
        } else {
            draft.edit(garment)
        }
        batch.setDraft(draft, for: id)
    }

    @ViewBuilder private func betaAlternatives(_ entry: GarmentImportEntry) -> some View {
        if let assessment = entry.draft.assessment {
            let garment = entry.draft.garment
            let categories = assessment.betaCategoryAlternatives.filter {
                $0 != .unknown && $0 != garment.category
            }
            let subtypes = assessment.betaSubtypeAlternatives(for: garment.category).filter {
                $0.rawValue != garment.attributeValue(.subtype)
            }
            let colors = assessment.betaRawColorAlternatives.filter {
                $0.rawValue != garment.attributeValue(.color)
            }
            if !categories.isEmpty || !subtypes.isEmpty || !colors.isEmpty {
                SmartImportCard {
                    DisclosureGroup("Alte opțiuni pentru această fotografie") {
                        Text("Sunt doar sugestii. Alege o opțiune sau păstrează detaliile introduse de tine.")
                            .font(.footnote)
                            .foregroundStyle(WearStyle.editorialSecondary)
                        ForEach(categories, id: \.self) { value in
                            alternative("Alege categoria: \(value.title)", field: .category, value: value.rawValue)
                        }
                        ForEach(subtypes, id: \.self) { value in
                            alternative("Alege tipul: \(value.definition.title)", field: .subtype, value: value.rawValue)
                        }
                        ForEach(colors, id: \.self) { value in
                            alternative("Alege culoarea principală: \(value.title)", field: .color, value: value.rawValue)
                        }
                    }
                    .accessibilityIdentifier("import-beta-alternatives")
                    .disabled(batch.isWorking)
                }
            }
        }
    }

    private func alternative(_ title: String, field: GarmentAttribute, value: String) -> some View {
        Button(title) {
            updateDraftField(field, value: value)
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityIdentifier("import-beta-\(field.rawValue)-\(value)")
    }

    private func draftBinding(_ entry: GarmentImportEntry) -> Binding<GarmentAttributeDraft> {
        Binding { batch.entry(id)?.draft ?? entry.draft } set: { batch.setDraft($0, for: id) }
    }

    private func detail(_ entry: GarmentImportEntry) -> String? {
        guard let assessment = entry.draft.assessment else { return nil }
        if assessment.hasClassification { return "Am analizat fotografia. Verifică detaliile propuse." }
        if !assessment.palette.isEmpty { return "Am extras culorile. Poți completa detaliile piesei." }
        return nil
    }

    private func photoActions(_ entry: GarmentImportEntry) -> some View {
        SmartImportCard {
            if entry.failed || entry.draft.assessment?.modelFailed == true {
                Text(entry.failed ? "Poza nu a putut fi pregătită." : "Poți alege categoria sau poți reîncerca analiza.")
                    .foregroundStyle(WearStyle.editorialSecondary)
                if batch.canRetryPhoto(id) {
                    Button("Reîncearcă fotografia") { analyze() }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("import-retry-photo")
                } else if entry.photo == nil {
                    Text("Alege din nou fotografia sau scoate această piesă din lot.")
                        .font(.footnote)
                        .foregroundStyle(WearStyle.editorialSecondary)
                }
                if entry.photo != nil && entry.failed {
                    Button("Păstrează fotografia anterioară") { batch.keepPriorPhoto(id) }
                        .frame(minHeight: 44)
                }
            } else if entry.photo != nil && !(Bundle.main.bundleIdentifier == MarqoBetaProvider.betaBundleIdentifier && batch.isBatchSession && batch.isReady(entry)) {
                Button("Regenerează sugestiile", systemImage: "viewfinder") { analyze(compareOnly: true) }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("import-reanalyze")
            }
            PhotosPicker(selection: $replacement, matching: .images, preferredItemEncoding: .compatible) {
                Label("Înlocuiește poza", systemImage: "photo.on.rectangle").frame(minHeight: 44)
            }
            .accessibilityIdentifier("import-replace-photo")
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Fotografiază din nou", systemImage: "camera") { takingPhoto = true }.frame(minHeight: 44)
            }
            Button("Scoate fotografia", role: .destructive, action: remove)
                .frame(minHeight: 44)
                .accessibilityIdentifier("import-remove-photo")
        }
        .disabled(batch.isWorking)
    }

    private func analyze(replacingWith source: GarmentImportSource? = nil, compareOnly: Bool = false) {
        let context = store.smartImportContext
        Task {
            await batch.retry(id, replacingWith: source, context: context, compareOnly: compareOnly)
            showComparison = compareOnly
        }
    }
}

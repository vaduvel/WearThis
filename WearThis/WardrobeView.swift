import PhotosUI
import SwiftUI

struct WardrobeView: View {
    let onBuildOutfit: (Garment) -> Void
    let onReviewPlan: (CalendarDay) -> Void

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editedGarment: Garment?
    @State private var adding = false
    @State private var category: GarmentCategory?
    @State private var collection: SmartCollection = .all
    @State private var wearFilter: GarmentWearFilter = .all
    @State private var seasonFilter: WearSeason?
    @State private var search = ""
    @State private var alphabetical = false
    @AppStorage("wearthis.editorial.wardrobe.layout") private var layout: GalleryLayout = .editorial

    // These are derived collections, never duplicated wardrobe records.
    private enum SmartCollection: String, CaseIterable, Identifiable {
        case all, seasonal, available, casual, elegant
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "Toate piesele"
            case .seasonal: "De sezon"
            case .available: "Disponibile"
            case .casual: "Casual"
            case .elegant: "Elegante"
            }
        }

        func includes(_ garment: Garment, day: CalendarDay) -> Bool {
            switch self {
            case .all: true
            case .seasonal: garment.isAvailable && garment.wearableSeasons.contains(day.season)
            case .available: garment.isAvailable
            case .casual: garment.isAvailable && garment.style == .casual
            case .elegant: garment.isAvailable && garment.style == .formal
            }
        }
    }

    private enum GalleryLayout: String, CaseIterable, Identifiable {
        case editorial, compact, list
        var id: String { rawValue }
        var title: String {
            switch self {
            case .editorial: "Editorial"
            case .compact: "Compact"
            case .list: "Listă"
            }
        }
        var symbol: String {
            switch self {
            case .editorial: "square.grid.2x2"
            case .compact: "square.grid.3x3"
            case .list: "list.bullet"
            }
        }
    }

    private var effectiveLayout: GalleryLayout { typeSize.isAccessibilitySize ? .list : layout }
    @State private var showingFashionTools = false
    @FocusState private var searching: Bool

    private var searchTerms: [Substring] { search.split(whereSeparator: \.isWhitespace) }
    private var isFiltering: Bool { category != nil || collection != .all || wearFilter != .all || seasonFilter != nil || !searchTerms.isEmpty }

    private var displayedGarments: [Garment] {
        let summaries = wearFilter == .all ? [:] : store.wearByGarment
        let today = CalendarDay.today
        let terms = searchTerms
        let filtered = store.garments.filter { garment in
            (category == nil || garment.category == category)
                && collection.includes(garment, day: today)
                && wearFilter.includes(garment, summary: summaries[garment.id] ?? WearSummary(), today: today)
                && garment.matchesSearch(terms)
                && (seasonFilter.map(garment.wearableSeasons.contains) ?? true)
        }
        if alphabetical {
            return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return Array(filtered.reversed())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 8) {
                    WearHeader(title: "Dulapul meu", detail: wardrobeCount ?? "Garderoba ta începe aici.", eyebrow: "The Collection")
                    if !store.storageUnavailable && !store.garments.isEmpty {
                        WearCircleAction(symbol: "plus", label: "Adaugă haine") {
                            searching = false
                            adding = true
                        }
                        .accessibilityIdentifier("wardrobe-add")
                    }
                }
                if store.storageUnavailable {
                    Label("Dulapul salvat nu a putut fi deschis.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(WearStyle.secondary)
                } else if store.garments.isEmpty {
                    emptyWardrobe
                }
                if !store.garments.isEmpty, !store.storageUnavailable { wardrobeBrowser }
                if !store.storageUnavailable, FashionFeatures.pfieEnabled {
                    Button { showingFashionTools = true } label: {
                        WearToolRow(title: "Stilul meu", detail: "Profilul și instrumentele tale.", symbol: "sparkles")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wardrobe-fashion-tools")
                }
            }
            .padding(WearStyle.gutter)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(WearStyle.canvas.ignoresSafeArea())
        .sheet(isPresented: $adding) { WardrobeImportView() }
        .sheet(item: $editedGarment) { GarmentEditor(garment: $0, onBuildOutfit: onBuildOutfit, onReviewPlan: onReviewPlan) }
        .sheet(isPresented: $showingFashionTools) {
            FashionToolsHome(styleGarment: { garment in
                showingFashionTools = false
                onBuildOutfit(garment)
            }, reviewPlan: { day in
                showingFashionTools = false
                onReviewPlan(day)
            })
        }
    }

    private var wardrobeBrowser: some View {
        let garments = displayedGarments

        return VStack(alignment: .leading, spacing: 12) {
            searchField
            categoryChips
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { collectionMenu; wearMenu; seasonMenu }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) { collectionMenu; wearMenu; seasonMenu }
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    WearEyebrow(text: "\(garments.count) piese")
                    Spacer(minLength: 8)
                    sortMenu
                    layoutMenu
                }
                VStack(alignment: .leading, spacing: 4) {
                    WearEyebrow(text: "\(garments.count) piese")
                    HStack { sortMenu; layoutMenu }
                }
            }
            if isFiltering {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        resultCount(garments.count).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        resetFilters.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        resultCount(garments.count)
                        resetFilters
                    }
                }
            }
            if garments.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nicio piesă găsită")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WearStyle.ink)
                    Text("Încearcă alt termen sau schimbă filtrele.")
                        .font(.footnote)
                        .foregroundStyle(WearStyle.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("wardrobe-no-results")
            } else {
                if effectiveLayout == .list {
                    LazyVStack(spacing: 0) {
                        ForEach(garments) { garment in
                            garmentLink(garment, list: true)
                            Divider()
                        }
                    }
                } else {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: effectiveLayout == .compact ? 3 : 2),
                        spacing: 12
                    ) {
                        ForEach(garments) { garment in
                            garmentLink(garment, list: false)
                        }
                    }
                }
            }
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                categoryChip("Toate", option: nil)
                ForEach(GarmentCategory.allCases.filter { option in
                    store.garments.contains { $0.category == option }
                }) { option in
                    categoryChip(option.title, option: option)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func categoryChip(_ title: String, option: GarmentCategory?) -> some View {
        Button {
            category = option
        } label: {
            WearChipLabel(title: title, selected: category == option)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(category == option ? .isSelected : [])
    }

    private var sortMenu: some View {
        Menu {
            Picker("Ordine", selection: $alphabetical) {
                Text("Cele mai recente").tag(false)
                Text("Alfabetic").tag(true)
            }
        } label: {
            Label(alphabetical ? "Alfabetic" : "Cele mai recente", systemImage: "chevron.down")
                .font(.footnote.weight(.medium))
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("wardrobe-sort")
    }

    private var layoutMenu: some View {
        Menu {
            ForEach(GalleryLayout.allCases) { mode in
                Button {
                    layout = mode
                } label: {
                    Label(mode.title, systemImage: mode == layout ? "checkmark" : mode.symbol)
                }
                .accessibilityIdentifier("wardrobe-layout-\(mode.rawValue)")
            }
        } label: {
            Image(systemName: effectiveLayout.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(width: 44, height: 44)
                .background(WearStyle.surface, in: Circle())
                .overlay { Circle().strokeBorder(WearStyle.editorialStrongBorder) }
        }
        .disabled(typeSize.isAccessibilitySize)
        .accessibilityLabel("Mod de afișare")
        .accessibilityValue(effectiveLayout.title)
        .accessibilityIdentifier("wardrobe-layout")
    }

    private func garmentLink(_ garment: Garment, list: Bool) -> some View {
        Button {
            searching = false
            editedGarment = garment
        } label: {
            if list {
                HStack(spacing: 12) {
                    GarmentPhoto(garment: garment)
                        .frame(width: 74, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    garmentLabels(garment)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(WearStyle.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            } else {
                garmentCard(garment)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("garment-\(garment.title)")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(WearStyle.secondary)
                .accessibilityHidden(true)
            TextField("Caută în dulap", text: $search)
                .foregroundStyle(WearStyle.ink)
                .focused($searching)
                .submitLabel(.search)
                .onSubmit { searching = false }
                .accessibilityIdentifier("wardrobe-search")
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(WearStyle.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Șterge căutarea")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, search.isEmpty ? 14 : 2)
        .frame(minHeight: 48)
        .background(WearStyle.surface, in: Capsule())
        .overlay {
            Capsule().strokeBorder(WearStyle.editorialStrongBorder)
                .allowsHitTesting(false)
        }
    }

    private func resultCount(_ count: Int) -> some View {
        let total = store.garments.count
        return Text("\(count) din \(total) \(total == 1 ? "piesă" : "piese")")
            .font(.footnote.weight(.medium))
            .foregroundStyle(WearStyle.secondary)
            .accessibilityIdentifier("wardrobe-result-count")
    }

    private var resetFilters: some View {
        Button {
            search = ""
            category = nil
            collection = .all
            wearFilter = .all
            seasonFilter = nil
            searching = false
        } label: {
            Text("Arată toate")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(WearStyle.accent)
        .accessibilityIdentifier("wardrobe-reset-filters")
    }

    private var seasonMenu: some View {
        Menu {
            Picker("Sezon", selection: $seasonFilter) {
                Text("Toate sezoanele").tag(WearSeason?.none)
                ForEach(WearSeason.allCases) { Text($0.title).tag(Optional($0)) }
            }
        } label: {
            Label(seasonFilter?.title ?? "Sezon", systemImage: "leaf")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .foregroundStyle(WearStyle.accent)
        }
        .accessibilityIdentifier("wardrobe-season-filter")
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

    private var collectionMenu: some View {
        let today = CalendarDay.today
        return Menu {
            Section("Colecții inteligente") {
                ForEach(SmartCollection.allCases) { group in
                    let count = store.garments.filter { group.includes($0, day: today) }.count
                    Button {
                        collection = group
                    } label: {
                        Label("\(group.title) · \(count)", systemImage: group == collection ? "checkmark" : "folder")
                    }
                    .accessibilityIdentifier("wardrobe-collection-\(group.rawValue)")
                }
            }
            Section("Categorii") {
                Picker("Categorie", selection: $category) {
                    Text("Toate piesele").tag(GarmentCategory?.none)
                    ForEach(GarmentCategory.allCases.filter { option in
                        store.garments.contains { $0.category == option }
                    }) { option in
                        Text(option.title).tag(Optional(option))
                    }
                }
            }
        } label: {
            Label(collection == .all ? "Colecții" : collection.title, systemImage: "square.stack")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .foregroundStyle(WearStyle.editorialAccent)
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
                .aspectRatio(1.05, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            garmentLabels(garment)
                .padding(.vertical, 8)
        }
        .accessibilityElement(children: .combine)
    }

    private func garmentLabels(_ garment: Garment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(garment.title)
                .font(effectiveLayout == .compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(WearStyle.ink)
                .lineLimit(effectiveLayout == .compact ? 2 : nil)
            Text(garment.category.title)
                .font(.caption)
                .foregroundStyle(WearStyle.secondary)
            if effectiveLayout != .compact, garment.seasons != nil || garment.wearableSeasons != WearSeason.all {
                Text(garment.seasonLabel)
                    .font(.caption)
                    .foregroundStyle(WearStyle.secondary)
            }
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
    }

}

struct GarmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store

    let existing: Garment
    let onBuildOutfit: (Garment) -> Void
    let onReviewPlan: (CalendarDay) -> Void
    let startAnalysis: Bool
    @State private var draft: GarmentAttributeDraft
    @State private var selection: PhotosPickerItem?
    @State private var photo: StagedGarmentPhoto?
    @State private var original = false
    @State private var working = false
    @State private var camera = false
    @State private var confirmDeletion = false
    @State private var confirmClose = false
    @State private var showComparison = false
    @State private var showPhotoActions = false
    @State private var showDetails = false
    @State private var message: String?
    @State private var analysisMessage: String?
    @State private var workspace = GarmentPhotoWorkspace()

    init(garment: Garment, onBuildOutfit: @escaping (Garment) -> Void,
         onReviewPlan: @escaping (CalendarDay) -> Void, startAnalysis: Bool = false) {
        existing = garment
        self.onBuildOutfit = onBuildOutfit
        self.onReviewPlan = onReviewPlan
        self.startAnalysis = startAnalysis
        _draft = State(initialValue: GarmentAttributeDraft(garment: garment, existing: true))
    }

    private var garment: Garment { draft.garment }

    private var hasUnsavedChanges: Bool {
        photo != nil || existing != garment
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    photoSection
                    WearHeader(title: garment.title, detail: garment.category.title + " · " + garment.style.title, eyebrow: "Piesă din dulap")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { detailChips }
                        VStack(alignment: .leading, spacing: 8) { detailChips }
                    }
                    if garment.isAvailable {
                        Button(hasUnsavedChanges ? "Salvează și fă o ținută" : "Creează o ținută cu asta",
                               systemImage: "sparkles", action: buildOutfit)
                            .buttonStyle(WearButton())
                            .disabled(working)
                            .accessibilityIdentifier("garment-build-outfit")
                    }
                    if showComparison {
                        GarmentSuggestionComparison(draft: $draft)
                    }
                    if let analysisMessage {
                        Text(analysisMessage).font(.subheadline).foregroundStyle(WearStyle.secondary)
                    }
                    HStack {
                        Text("Detalii").font(WearStyle.title).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button(showDetails ? "Restrânge" : "Editează") { showDetails.toggle() }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("garment-edit-details")
                    }
                    if showDetails || showComparison {
                        GarmentAttributeFields(draft: $draft, importing: false)
                            .disabled(working)
                    } else {
                        detailSummary
                    }
                    calendarReview
                    actions
                    history
                    if let message {
                        Label(message, systemImage: "exclamationmark.circle").foregroundStyle(WearStyle.editorialAccent)
                    }
                    Button("Șterge piesa", role: .destructive) { confirmDeletion = true }.frame(minHeight: 44)
                }
                .padding(WearStyle.gutter)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(WearStyle.editorialInk)
            .scrollDismissesKeyboard(.interactively)
            .background(WearStyle.editorialCanvas.ignoresSafeArea())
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
            .task {
                if startAnalysis {
                    await reanalyze()
                } else if let cached = await store.cachedAssessment(for: existing),
                          !Task.isCancelled, draft.assessment == nil, photo == nil, !working {
                    draft.updateAssessment(cached, apply: false)
                }
            }
            .onChange(of: selection) { _, selected in
                guard let selected else { return }
                selection = nil
                Task { await loadPhoto(.library(selected)) }
            }
            .fullScreenCover(isPresented: $camera) {
                GarmentCamera { captured in
                    camera = false
                    if let captured { Task { await loadPhoto(.camera(captured)) } }
                }
                .ignoresSafeArea()
            }
        }
        .tint(WearStyle.editorialAccent)
        .interactiveDismissDisabled(working || hasUnsavedChanges)
    }

    @ViewBuilder private var detailChips: some View {
        WearChipLabel(title: garment.isAvailable ? "Disponibilă" : (garment.isSold ? "Vândută" : "Indisponibilă"),
                      symbol: garment.isAvailable ? "checkmark" : nil, selected: garment.isAvailable)
        WearChipLabel(title: garment.seasonLabel)
    }

    private var detailSummary: some View {
        VStack(spacing: 12) {
            LabeledContent("Culoare", value: garment.color.title)
            Divider()
            LabeledContent("Stil", value: garment.style.title)
            Divider()
            LabeledContent("Sezoane", value: garment.seasonLabel)
        }
        .font(.subheadline)
        .foregroundStyle(WearStyle.ink)
    }

    @ViewBuilder private var photoSection: some View {
        if let photo {
            SmartImportPreview(url: (original ? photo.original : photo.cutout ?? photo.original).full,
                               label: "Fotografia piesei")
                .frame(height: 288)
                .clipShape(RoundedRectangle(cornerRadius: 24))
            if photo.cutout != nil {
                VStack(alignment: .leading, spacing: 8) {
                    WearEyebrow(text: "Photo Studio")
                    Picker("Prezentarea fotografiei", selection: $original) {
                        Text("Decupată").tag(false)
                        Text("Originală").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("garment-photo-presentation")
                    .disabled(working)
                }
            }
        } else if let url = store.photoURL(for: existing, thumbnail: false) {
            SmartImportPreview(url: url, label: "Fotografia piesei")
                .frame(height: 288)
                .clipShape(RoundedRectangle(cornerRadius: 24))
        } else {
            GarmentPhoto(garment: existing, fullSize: true)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .accessibilityLabel("Piesă fără fotografie")
        }
        Button {
            showPhotoActions.toggle()
        } label: {
            Label(showPhotoActions ? "Ascunde opțiunile foto" : "Opțiuni fotografie", systemImage: "ellipsis.circle")
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("garment-photo-actions")
        if showPhotoActions || working || startAnalysis {
        SmartImportCard {
            if working { ProgressView("Analizăm fotografia…").frame(minHeight: 44) }
            PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .compatible) {
                Label(existing.photoID == nil ? "Adaugă o poză" : "Schimbă poza", systemImage: "photo.on.rectangle")
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("garment-photos-picker")
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Fotografiază", systemImage: "camera") { camera = true }.frame(minHeight: 44)
            }
            if existing.photoID != nil || photo != nil {
                Button("Reanalizează poza", systemImage: "viewfinder") { Task { await reanalyze() } }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("garment-reanalyze")
            }
        }
        .disabled(working)
        }
    }

    @ViewBuilder private var calendarReview: some View {
        if garment.category != existing.category {
            let dates = store.affectedPlannedDates(for: garment)
            if let first = dates.first {
                SmartImportCard {
                    Text("Ținute de verificat").font(WearStyle.editorialTitle).accessibilityAddTraits(.isHeader)
                    Text(dates.map(\.shortLabel).joined(separator: ", ")).foregroundStyle(WearStyle.secondary)
                    Button("Salvează și verifică în Plan") {
                        if persist() {
                            dismiss()
                            onReviewPlan(first)
                        }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("garment-review-plan")
                }
            }
        }
    }

    private var actions: some View {
        SmartImportCard {
            if !garment.isSold {
                Toggle("Disponibilă pentru ținute", isOn: Binding(
                    get: { garment.isAvailable },
                    set: { available in
                        var updated = garment
                        updated.unavailable = available ? nil : true
                        draft.edit(updated)
                    }
                ))
                .frame(minHeight: 44)
                .accessibilityIdentifier("garment-available")
            }
            Toggle("Vândută", isOn: Binding(
                get: { garment.isSold },
                set: { sold in
                    var updated = garment
                    updated.sold = sold ? true : nil
                    draft.edit(updated)
                }
            ))
            .frame(minHeight: 44)
            .accessibilityIdentifier("garment-sold")
            if garment.isSold { Text("Piesa va rămâne în istoricul de purtare.").foregroundStyle(WearStyle.secondary) }
        }
        .disabled(working)
    }

    private var history: some View {
        SmartImportCard {
            Text("Istoric de purtare").font(WearStyle.editorialTitle)
            Text((store.wearByGarment[existing.id] ?? WearSummary()).detail)
                .accessibilityIdentifier("garment-wear-summary")
            NavigationLink("Vezi ținutele purtate") {
                WearHistoryView(garment: store.garments.first(where: { $0.id == existing.id }) ?? existing)
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("garment-history")
        }
    }

    private func reanalyze() async {
        guard !working else { return }
        working = true
        analysisMessage = nil
        defer { working = false }
        do {
            let assessment: GarmentPhotoAssessment?
            if let photo {
                assessment = await store.smartImportContext.assess(photo, cached: draft.assessment?.evidence)
            } else {
                assessment = try await store.assessSavedPhoto(existing)
            }
            if let assessment {
                draft.updateAssessment(assessment, apply: false)
                showComparison = true
                if assessment.modelFailed { analysisMessage = "Identificarea piesei nu a reușit. Poți edita detaliile." }
            }
        } catch is CancellationError {
            return
        } catch {
            analysisMessage = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private func loadPhoto(_ source: GarmentImportSource) async {
        guard !working else { return }
        working = true
        message = nil
        defer { working = false }
        do {
            let prepared = try await source.prepare()
            let directory = workspace.directory
            let staged = try await Task.detached(priority: .userInitiated) {
                try StagedGarmentPhoto(prepared, in: directory)
            }.value
            let assessment = await store.smartImportContext.assess(staged)
            if let photo { try? FileManager.default.removeItem(at: photo.directory) }
            photo = staged
            original = false
            draft.replacePhoto()
            draft.updateAssessment(assessment, apply: false)
            showComparison = true
        } catch {
            message = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private func persist() -> Bool {
        do {
            var bytes: Data?
            if let photo { bytes = try Data(contentsOf: (original ? photo.original : photo.cutout ?? photo.original).full) }
            try store.save(draft.confirmed(), photo: bytes, palette: photo?.palette, paletteEstimated: photo?.paletteEstimated ?? false,
                           evidence: draft.assessment?.evidence)
            return true
        } catch {
            message = "Piesa nu a putut fi salvată. Încearcă din nou."
            return false
        }
    }

    private func save() {
        if persist() { dismiss() }
    }

    private func buildOutfit() {
        if hasUnsavedChanges && !persist() { return }
        dismiss()
        onBuildOutfit(store.garments.first { $0.id == garment.id } ?? garment)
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

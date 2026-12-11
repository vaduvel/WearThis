import PhotosUI
import SwiftUI

struct WardrobeView: View {
    let onBuildOutfit: (Garment) -> Void
    let onReviewPlan: (CalendarDay) -> Void

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var wardrobeLocale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editedGarment: Garment?
    @State private var adding = false
    @State private var category: GarmentCategory?
    @State private var canonicalTypeFilter: String?
    @State private var canonicalFamilyFilter: String?
    @State private var choosingCanonicalTypeFilter = false
    @State private var collection: SmartCollection = .all
    @Environment(PersonalCollectionsStore.self) private var personalCollections
    @State private var personalSelection: UUID?
    @State private var showingPersonalCollections = false
    @State private var collectionError: String?
    @State private var wearFilter: GarmentWearFilter = .all
    @State private var seasonFilter: WearSeason?
    @State private var search = ""
    @State private var alphabetical = false
    @AppStorage("wearthis.editorial.wardrobe.layout") private var layout: GalleryLayout = .editorial

    // These are derived collections, never duplicated wardrobe records.
    private enum SmartCollection: String, CaseIterable, Identifiable {
        case all, seasonal, available, casual, elegant, needsCare
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "Toate piesele"
            case .seasonal: "De sezon"
            case .available: "Disponibile"
            case .casual: "Casual"
            case .elegant: "Elegante"
            case .needsCare: "De pregătit"
            }
        }

        func includes(_ garment: Garment, day: CalendarDay) -> Bool {
            switch self {
            case .all: true
            case .seasonal: garment.isAvailable && garment.wearableSeasons.contains(day.season)
            case .available: garment.isAvailable
            case .casual: garment.isAvailable && garment.style == .casual
            case .elegant: garment.isAvailable && garment.style == .formal
            case .needsCare: !garment.careBlockers.isEmpty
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
    private var selectedPersonalCollection: PersonalGarmentCollection? {
        personalCollections.collections.first { $0.id == personalSelection }
    }
    private var isFiltering: Bool {
        category != nil || collection != .all || selectedPersonalCollection != nil ||
        wearFilter != .all || seasonFilter != nil || canonicalTypeFilter != nil || canonicalFamilyFilter != nil || !searchTerms.isEmpty
    }

    private var displayedGarments: [Garment] {
        let summaries = wearFilter == .all ? [:] : store.wearByGarment
        let today = CalendarDay.today
        let terms = searchTerms
        let personalIDs = selectedPersonalCollection?.garmentIDs
        let filtered = store.garments.filter { garment in
            (category == nil || garment.category == category)
                && collection.includes(garment, day: today)
                && (personalIDs?.contains(garment.id) ?? true)
                && wearFilter.includes(garment, summary: summaries[garment.id] ?? WearSummary(), today: today)
                && (canonicalFamilyFilter == nil || garment.resolvedOntology?.familyID == canonicalFamilyFilter)
                && (canonicalTypeFilter == nil || garment.resolvedOntology?.typeID == canonicalTypeFilter)
                && matchesWardrobeSearch(garment, terms: terms)
                && (seasonFilter.map(garment.wearableSeasons.contains) ?? true)
        }
        if alphabetical {
            return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return Array(filtered.reversed())
    }

    private var wardrobeEnglish: Bool { wardrobeLocale.language.languageCode?.identifier == "en" }

    private func matchesWardrobeSearch(_ garment: Garment, terms: [Substring]) -> Bool {
        guard !terms.isEmpty, let taxonomy = CanonicalGarmentTaxonomy.shared,
              let ontology = garment.resolvedOntology,
              let family = ontology.familyID.flatMap(taxonomy.family(for:)) else {
            return garment.matchesSearch(terms)
        }
        let type = ontology.typeID.flatMap(taxonomy.type(id:))
        let canonicalTerms = [family.labels.ro, family.labels.en, type?.labels.ro, type?.labels.en].compactMap { $0 }
            .joined(separator: " ")
        return terms.allSatisfy {
            garment.matchesSearch([$0]) || canonicalTerms.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private var ownedCanonicalTypes: [CanonicalGarmentType] {
        let ids = Set(store.garments.compactMap { garment in
            guard category == nil || category == garment.category else { return nil as String? }
            let ontology = garment.resolvedOntology
            guard canonicalFamilyFilter == nil || canonicalFamilyFilter == ontology?.familyID else { return nil }
            return ontology?.typeID
        })
        return CanonicalGarmentTaxonomy.shared?.types.filter { ids.contains($0.id) } ?? []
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
                    Button { showingPersonalCollections = true } label: {
                        WearToolRow(title: "Colecțiile mele", detail: "Organizează-ți piesele așa cum îți place.", symbol: "square.stack")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wardrobe-personal-collections")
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
        .sheet(isPresented: $choosingCanonicalTypeFilter) {
            NavigationStack {
                GarmentOntologyPicker(
                    title: wardrobeEnglish ? "Garment type" : "Tipul piesei",
                    types: ownedCanonicalTypes,
                    familyTitle: { GarmentOntologyUI.familyLabel($0, english: wardrobeEnglish) },
                    selectedID: canonicalTypeFilter,
                    clearLabel: wardrobeEnglish ? "All types" : "Toate tipurile"
                ) { canonicalTypeFilter = $0?.id }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(wardrobeEnglish ? "Close" : "Închide") { choosingCanonicalTypeFilter = false }
                    }
                }
            }
            .tint(WearStyle.editorialAccent)
        }
        .onChange(of: category) { _, value in
            if value != nil { canonicalFamilyFilter = nil }
            if let value, let id = canonicalTypeFilter,
               CanonicalGarmentTaxonomy.shared?.type(id: id)?.displayCategory != value {
                canonicalTypeFilter = nil
            }
        }
        .sheet(item: $editedGarment) { GarmentEditor(garment: $0, onBuildOutfit: onBuildOutfit, onReviewPlan: onReviewPlan) }
        .sheet(isPresented: $showingPersonalCollections) {
            PersonalCollectionsSheet(collections: personalCollections) { selected in
                collection = .all
                personalSelection = selected
                showingPersonalCollections = false
            }
            .environment(store)
        }
        .alert("Colecțiile mele", isPresented: Binding(
            get: { collectionError != nil },
            set: { if !$0 { collectionError = nil } }
        )) {
            Button("OK") { collectionError = nil }
        } message: {
            Text(collectionError ?? "")
        }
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
            wardrobeShortcuts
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
                    Text(selectedPersonalCollection?.garmentIDs.isEmpty == true
                         ? "Adaugă piese din Colecțiile mele."
                         : "Încearcă alt termen sau schimbă filtrele.")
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

    private var wardrobeShortcuts: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Button { searching = false; showingPersonalCollections = true } label: {
                    WearChipLabel(title: "Colecțiile mele", symbol: "square.stack")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wardrobe-open-collections")
                if let favorite = personalCollections.collections.first(where: { $0.isFavorites }) {
                    Button {
                        resetShortcutFilters()
                        personalSelection = favorite.id
                    } label: {
                        WearChipLabel(title: "Favorite", symbol: "heart", selected: personalSelection == favorite.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("wardrobe-open-favorites")
                }
                Button {
                    let already = collection == .needsCare
                    resetShortcutFilters()
                    collection = already ? .all : .needsCare
                } label: {
                    WearChipLabel(title: "De pregătit · \(store.garments.filter { !$0.careBlockers.isEmpty }.count)",
                                  symbol: "washer", selected: collection == .needsCare)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("wardrobe-care-shortcut")
            }
        }
        .scrollIndicators(.hidden)
    }

    private func resetShortcutFilters() {
        search = ""
        category = nil
        collection = .all
        personalSelection = nil
        wearFilter = .all
        seasonFilter = nil
        canonicalTypeFilter = nil
        canonicalFamilyFilter = nil
        searching = false
    }

    private var categoryChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if let taxonomy = CanonicalGarmentTaxonomy.shared {
                    familyChip(wardrobeEnglish ? "All" : "Toate", id: nil)
                    ForEach(taxonomy.families) { family in
                        familyChip(wardrobeEnglish ? family.labels.en : family.labels.ro, id: family.id)
                    }
                } else {
                    categoryChip("Toate", option: nil)
                    ForEach(GarmentCategory.allCases.filter { option in
                        store.garments.contains { $0.category == option }
                    }) { option in
                        categoryChip(option.title, option: option)
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("wardrobe-category-rail")
    }

    private func familyChip(_ title: String, id: String?) -> some View {
        let selected = canonicalFamilyFilter == id && category == nil
        return Button {
            category = nil
            canonicalFamilyFilter = id
            canonicalTypeFilter = nil
        } label: {
            WearChipLabel(title: title, selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("wardrobe-family-\(id ?? "all")")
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
                    guard layout != mode else { return }
                    layout = mode
                    if !reduceMotion { UISelectionFeedbackGenerator().selectionChanged() }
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
        .contextMenu {
            if !personalCollections.storageUnavailable {
                ForEach(personalCollections.collections) { group in
                    let contains = group.garmentIDs.contains(garment.id)
                    Button {
                        do { try personalCollections.toggle(garment.id, in: group.id) }
                        catch { collectionError = "Modificarea nu a putut fi salvată. Încearcă din nou." }
                    } label: {
                        Label(contains ? "Scoate din \(group.name)" : "Adaugă în \(group.name)",
                              systemImage: contains ? "minus.circle" : "plus.circle")
                    }
                }
            }
        }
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
            personalSelection = nil
            wearFilter = .all
            seasonFilter = nil
            canonicalTypeFilter = nil
            canonicalFamilyFilter = nil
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
        let wardrobeIDs = Set(store.garments.map(\.id))
        return Menu {
            Section("Colecții inteligente") {
                ForEach(SmartCollection.allCases) { group in
                    let count = store.garments.filter { group.includes($0, day: today) }.count
                    Button {
                        collection = group
                        personalSelection = nil
                    } label: {
                        Label("\(group.title) · \(count)", systemImage: group == collection ? "checkmark" : "folder")
                    }
                    .accessibilityIdentifier("wardrobe-collection-\(group.rawValue)")
                }
            }
            Section("Colecțiile mele") {
                if !personalCollections.storageUnavailable {
                    ForEach(personalCollections.collections) { group in
                        Button {
                            personalSelection = group.id
                            collection = .all
                        } label: {
                            Label("\(group.name) · \(group.garmentIDs.intersection(wardrobeIDs).count)",
                                  systemImage: group.id == personalSelection ? "checkmark" : (group.isFavorites ? "heart" : "folder"))
                        }
                        .accessibilityIdentifier(group.isFavorites ? "wardrobe-collection-favorites" : "wardrobe-collection-personal-\(group.id)")
                    }
                }
                Button("Gestionează colecțiile", systemImage: "slider.horizontal.3") {
                    searching = false
                    showingPersonalCollections = true
                }
                .accessibilityIdentifier("wardrobe-personal-collections")
            }
            if !ownedCanonicalTypes.isEmpty {
                Button {
                    searching = false
                    choosingCanonicalTypeFilter = true
                } label: {
                    let type = canonicalTypeFilter.flatMap { CanonicalGarmentTaxonomy.shared?.type(id: $0) }
                    Label(type.map { wardrobeEnglish ? $0.labels.en : $0.labels.ro }
                          ?? (wardrobeEnglish ? "Filter by type" : "Filtrează după tip"), systemImage: "tag")
                }
                .accessibilityIdentifier("wardrobe-ontology-filter")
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
            Label(selectedPersonalCollection?.name ?? (collection == .all ? "Colecții" : collection.title), systemImage: "square.stack")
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
            Text(GarmentOntologyUI.confirmedTypeLabel(for: garment, english: wardrobeEnglish)
                 ?? GarmentOntologyUI.garmentCategoryLabel(garment, english: wardrobeEnglish))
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
                Label(garment.availabilityTitle(english: wardrobeEnglish), systemImage: "pause.circle")
                    .font(.caption)
                    .foregroundStyle(WearStyle.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

struct GarmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var editorLocale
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
    @State private var analysisReviewSequence = 0
    @State private var pendingCategory: GarmentCategory?
    @State private var showPhotoActions = false
    @State private var adaptiveStudio = false
    @State private var pendingStudioColors: AcceptedMaskColors.Proposal?
    @State private var studioColors: AcceptedMaskColors.Proposal?
    @State private var studioRefinementSaved = false
    @State private var framingSession: PhotoFramingSession?
    @State private var showDetails = false
    @State private var showLabelReview = false
    @State private var message: String?
    @State private var outfitBlocker: String?
    @State private var analysisMessage: String?
    @State private var workspace = GarmentPhotoWorkspace()

    init(garment: Garment, onBuildOutfit: @escaping (Garment) -> Void,
         onReviewPlan: @escaping (CalendarDay) -> Void, startAnalysis: Bool = false) {
        existing = garment
        self.onBuildOutfit = onBuildOutfit
        self.onReviewPlan = onReviewPlan
        self.startAnalysis = startAnalysis
        _draft = State(initialValue: GarmentAttributeDraft(garment: garment, existing: true))
        _original = State(initialValue: garment.photoShowsOriginal ?? false)
    }

    private var garment: Garment { draft.garment }

    private var hasUnsavedChanges: Bool {
        photo != nil || existing != garment
            || (store.hasPhotoCutout(for: existing) && original != (existing.photoShowsOriginal ?? false))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                editorContent
                    .onChange(of: analysisReviewSequence) { _, _ in
                        reader.scrollTo("garment-photo-analysis-review", anchor: .top)
                    }
            }
        }
        .tint(WearStyle.editorialAccent)
        .interactiveDismissDisabled(working || hasUnsavedChanges)
    }

    private var editorContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                photoSection
                if showComparison || analysisMessage != nil {
                    VStack(alignment: .leading, spacing: 12) { photoAnalysisReview }
                        .id("garment-photo-analysis-review")
                }
                photoControls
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
                    if GarmentSetLinks.isSet(garment) {
                        setComponentLink
                            .disabled(working || store.storageUnavailable)
                    }
                } else {
                    detailSummary
                }
                garmentLabelSection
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
        .alert("Nu putem crea încă o ținută", isPresented: Binding(
            get: { outfitBlocker != nil },
            set: { if !$0 { outfitBlocker = nil } }
        ), presenting: outfitBlocker) { _ in
            Button("Am înțeles", role: .cancel) {}
        } message: { explanation in
            Text(explanation)
        }
        .alert("Renunți la ce nu ai salvat?", isPresented: $confirmClose) {
            Button("Continuă editarea", role: .cancel) {}
            Button("Renunță", role: .destructive) { dismiss() }
        }
        .alert("Schimbi categoria și tipul piesei?", isPresented: Binding(
            get: { pendingCategory != nil },
            set: { if !$0 { pendingCategory = nil } }
        ), presenting: pendingCategory) { category in
            Button("Schimbă categoria") {
                selectPhotoAlternative(.category, value: category.rawValue)
            }
            Button("Anulează", role: .cancel) {}
        } message: { category in
            Text("Tipul actual nu se potrivește cu categoria „\(category.title)”. Va fi eliminat din editare, iar schimbarea se aplică doar când salvezi.")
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
        .sheet(isPresented: $adaptiveStudio, onDismiss: {
            if let pendingStudioColors {
                studioColors = pendingStudioColors
                self.pendingStudioColors = nil
            } else if studioRefinementSaved {
                dismiss()
            }
        }) {
            if let source = store.exactPhotoSource(for: existing) {
                AdaptivePhotoStudioSheet(source: source,
                    previousCutout: store.hasPhotoCutout(for: existing)
                        ? store.photoDisplayURL(for: existing, thumbnail: false, showsOriginal: false) : nil,
                    canPair: existing.category == .shoes) { candidate in
                        pendingStudioColors = try store.acceptStudioRefinement(candidate, to: existing)
                        studioRefinementSaved = true
                    }
            }
        }
        .sheet(item: $studioColors, onDismiss: { dismiss() }) { proposal in
            AcceptedMaskColorsReview(proposal: proposal) { primary, secondary in
                guard studioColors?.id == proposal.id else { return false }
                return try store.confirmStudioColors(proposal, for: existing.id, approvePrimary: primary, approveSecondary: secondary)
            }
        }
        .sheet(item: $framingSession) { session in
            PhotoFramingEditor(session: session) { updated in
                var edited = garment
                let framing = updated.isIdentity ? nil : updated
                if session.isCutout { edited.cutoutPhotoFraming = framing }
                else { edited.originalPhotoFraming = framing }
                draft.edit(edited)
            }
        }
        .sheet(isPresented: $showLabelReview) {
            GarmentLabelReview(previous: garment.labelEvidence) { confirmed in
                var edited = garment
                edited.labelEvidence = confirmed
                draft.edit(edited)
            }
        }
        .fullScreenCover(isPresented: $camera) {
            GarmentCamera { captured in
                camera = false
                if let captured { Task { await loadPhoto(.camera(captured)) } }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private var detailChips: some View {
        WearChipLabel(title: garment.availabilityTitle(english: editorLocale.language.languageCode?.identifier == "en"),
                      symbol: garment.isAvailable ? "checkmark" : nil, selected: garment.isAvailable)
        WearChipLabel(title: garment.seasonLabel)
    }

    private var garmentLabelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(garment.labelEvidence == nil ? "Citește eticheta" : "Vezi sau editează eticheta",
                   systemImage: "tag") { showLabelReview = true }
                .buttonStyle(WearButton())
                .disabled(working || store.storageUnavailable)
                .accessibilityIdentifier("garment-label-open")
            if let evidence = garment.labelEvidence {
                if let brand = evidence.brand { Text(brand).font(.subheadline.weight(.semibold)) }
                if let size = evidence.size { Text("Mărime: \(size)").font(.subheadline) }
                if !evidence.careInstructions.isEmpty {
                    Text("Îngrijire · de pe etichetă").font(.subheadline.weight(.semibold))
                    ForEach(Array(evidence.careInstructions.enumerated()), id: \.offset) { _, value in
                        Text(value).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var detailSummary: some View {
        let english = editorLocale.language.languageCode?.identifier == "en"
        return VStack(spacing: 12) {
            if let type = GarmentOntologyUI.confirmedTypeLabel(for: garment, english: english) {
                LabeledContent(english ? "Garment type" : "Tipul piesei", value: type)
                Divider()
            }
            LabeledContent(english ? "Color" : "Culoare",
                           value: GarmentOntologyUI.confirmedColorLabel(for: garment, english: english) ?? garment.color.title)
            Divider()
            LabeledContent("Stil", value: garment.style.title)
            Divider()
            LabeledContent("Sezoane", value: garment.seasonLabel)
        }
        .font(.subheadline)
        .foregroundStyle(WearStyle.ink)
    }

    private var displayedPhotoURL: URL? {
        photo.map { (original ? $0.original : $0.cutout ?? $0.original).full }
            ?? store.photoDisplayURL(for: existing, thumbnail: false, showsOriginal: original)
    }

    @ViewBuilder private var photoSection: some View {
        let savedCutout = photo == nil && store.hasPhotoCutout(for: existing)
        if let url = displayedPhotoURL {
            let cutout = url.pathExtension == "png"
            let frame = cutout ? garment.cutoutPhotoFraming : garment.originalPhotoFraming
            let fallbackURL = cutout ? (photo?.original.full ?? store.photoURL(for: existing, thumbnail: false)) : nil
            SmartImportPreview(url: url, label: "Fotografia piesei", framing: frame, fallbackURL: fallbackURL,
                               fallbackFraming: cutout ? garment.originalPhotoFraming : nil)
                .frame(height: 288)
                .clipShape(RoundedRectangle(cornerRadius: 24))
            if photo?.cutout != nil || savedCutout {
                VStack(alignment: .leading, spacing: 8) {
                    WearEyebrow(text: "Photo Studio")
                    Picker("Prezentarea fotografiei", selection: $original) {
                        Text("Decupată").tag(false)
                        Text("Originală").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("garment-photo-presentation")
                    .disabled(working)
                    if photo?.cutoutNeedsReview == true {
                        Text("Decupare de probă. Verifică marginile și detaliile înainte să o alegi.")
                            .font(.footnote)
                            .foregroundStyle(WearStyle.secondary)
                    }
                }
            }
        } else {
            GarmentPhoto(garment: existing, fullSize: true)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .accessibilityLabel("Piesă fără fotografie")
        }
    }

    @ViewBuilder private var photoAnalysisReview: some View {
        if let analysisMessage {
            Text(analysisMessage)
                .font(.subheadline)
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("garment-analysis-message")
        }
        if showComparison {
            if let assessment = draft.assessment, assessment.usesBetaPipeline {
                rankedPhotoAlternatives(assessment)
                let rankedFields: Set<GarmentAttribute> = rankedFields(for: assessment)
                if draft.suggestions.contains(where: {
                    !rankedFields.contains($0.key) && garment.attributeValue($0.key) != $0.value.value
                }) {
                    GarmentSuggestionComparison(draft: $draft, excluding: rankedFields)
                        .disabled(working)
                }
            } else {
                GarmentSuggestionComparison(draft: $draft)
                    .disabled(working)
            }
        }
    }

    private func rankedFields(for assessment: GarmentPhotoAssessment) -> Set<GarmentAttribute> {
        var fields: Set<GarmentAttribute> = []
        if !assessment.betaCategoryAlternatives.isEmpty { fields.insert(.category) }
        if !assessment.betaSubtypeAlternatives(for: garment.category).isEmpty { fields.insert(.subtype) }
        if !assessment.betaRawColorAlternatives.isEmpty { fields.insert(.color) }
        return fields
    }

    private func rankedPhotoAlternatives(_ assessment: GarmentPhotoAssessment) -> some View {
        let categories = assessment.betaCategoryAlternatives.filter { $0 != .unknown }
        let subtypes = assessment.betaSubtypeAlternatives(for: garment.category)
        let colors = assessment.betaRawColorAlternatives.filter { $0 != .other }
        let review = assessment.betaReviewFields(for: garment.category == .unknown ? nil : garment.category)
        return SmartImportCard {
            Text("Propuneri AI din fotografie")
                .font(WearStyle.editorialTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("garment-beta-alternatives")
            Text("Alege doar ce vrei să schimbi. Detaliile din dulap rămân neschimbate până când salvezi.")
                .font(.footnote)
                .foregroundStyle(WearStyle.editorialSecondary)
            if categories.isEmpty && subtypes.isEmpty && colors.isEmpty {
                Text("Nu sunt propuneri pentru această fotografie. Poți edita manual.")
                    .font(.subheadline)
                    .foregroundStyle(WearStyle.editorialSecondary)
            }
            rankedSection(.category, options: categories.map { ($0.rawValue, $0.title) }, needsReview: review.contains(.category))
            rankedSection(.subtype, options: subtypes.map { ($0.rawValue, $0.definition.title) }, needsReview: review.contains(.subtype))
            rankedSection(.color, options: colors.map { ($0.rawValue, $0.title) }, needsReview: review.contains(.color))
        }
        .disabled(working)
    }

    @ViewBuilder private func rankedSection(
        _ field: GarmentAttribute, options: [(String, String)], needsReview: Bool
    ) -> some View {
        if !options.isEmpty {
            Text(field.title)
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 6)
            if needsReview {
                Text("Sugestii incerte. Verifică fotografia.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.editorialSecondary)
                    .accessibilityIdentifier("garment-beta-review-\(field.rawValue)")
            }
            ForEach(Array(options.enumerated()), id: \.element.0) { index, option in
                let selected = garment.attributeValue(field) == option.0
                Button {
                    if field == .category, let category = GarmentCategory(rawValue: option.0),
                       let subtype = garment.fashionAttributes?.subtype,
                       !FashionSubtype.importOptions(for: category).contains(subtype) {
                        pendingCategory = category
                    } else {
                        selectPhotoAlternative(field, value: option.0)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").monospacedDigit()
                        Text(option.1)
                        if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .disabled(selected)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityLabel("Propunerea \(index + 1) pentru \(field.title.lowercased()): \(option.1)")
                .accessibilityValue(selected ? "Alegerea actuală" : "")
                .accessibilityIdentifier("garment-beta-\(field.rawValue)-\(option.0)")
            }
        }
    }

    private func selectPhotoAlternative(_ field: GarmentAttribute, value: String) {
        guard !working, garment.attributeValue(field) != value else { return }
        var updated = garment
        updated.setAttribute(field, value: value)
        draft.edit(updated)
    }

    @ViewBuilder private var photoControls: some View {
        Button {
            showPhotoActions.toggle()
        } label: {
            Label(showPhotoActions ? "Ascunde opțiunile foto" : "Opțiuni fotografie", systemImage: "ellipsis.circle")
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("garment-photo-actions")
        if AdaptivePhotoStudio.enabled, showPhotoActions, existing.photoID != nil {
            Button("Îmbunătățește decupajul", systemImage: "viewfinder") { adaptiveStudio = true }
                .frame(minHeight: 44)
                .accessibilityIdentifier("wardrobe-adaptive-photo")
                .disabled(working || hasUnsavedChanges)
        }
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
            if let url = displayedPhotoURL {
                Button("Ajustează încadrarea", systemImage: "crop") {
                    let isCutout = url.pathExtension == "png"
                    let framing = isCutout ? garment.cutoutPhotoFraming : garment.originalPhotoFraming
                    framingSession = PhotoFramingSession(url: url, isCutout: isCutout, initial: framing ?? .init())
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("garment-photo-framing")
            }
            if !hasUnsavedChanges && store.canRestorePriorPhoto(for: existing) {
                Button("Restaurează poza precedentă", systemImage: "arrow.uturn.backward") {
                    do {
                        try store.restorePriorPhoto(for: existing)
                        dismiss()
                    } catch {
                        message = "Poza precedentă nu a putut fi restaurată. Încearcă din nou."
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("garment-restore-photo")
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
        let english = editorLocale.language.languageCode?.identifier == "en"
        return SmartImportCard {
            if !garment.isSold {
                Text(english ? "Garment care" : "Îngrijirea piesei")
                    .font(WearStyle.editorialTitle).accessibilityAddTraits(.isHeader)
                Picker(english ? "Laundry" : "Spălare", selection: Binding(
                    get: { (garment.care ?? GarmentCare()).laundry },
                    set: { changeCare(laundry: $0) }
                )) {
                    ForEach(GarmentCare.Laundry.allCases) { state in
                        Text(state.title(english: english)).tag(state)
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                .accessibilityIdentifier("garment-laundry")
                Toggle(english ? "Needs ironing" : "De călcat", isOn: Binding(
                    get: { garment.care?.needsIroning == true },
                    set: { changeCare(ironing: $0) }
                ))
                .frame(minHeight: 44)
                .accessibilityIdentifier("garment-ironing")
                Toggle(english ? "Temporarily unavailable" : "Temporar indisponibilă", isOn: Binding(
                    get: { garment.unavailable == true },
                    set: { hold in
                        var updated = garment
                        updated.unavailable = hold ? true : nil
                        draft.edit(updated)
                    }
                ))
                .frame(minHeight: 44)
                .accessibilityIdentifier("garment-care-hold")
                if !garment.isAvailable {
                    Button(english ? "Mark ready to wear" : "Marchează gata de purtat", systemImage: "checkmark",
                           action: markReady)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("garment-care-ready")
                }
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

    private func changeCare(laundry: GarmentCare.Laundry? = nil, ironing: Bool? = nil) {
        var garment = self.garment
        var state = garment.care ?? GarmentCare()
        if let laundry { state.laundry = laundry }
        if let ironing { state.needsIroning = ironing }
        garment.setCare(state)
        draft.edit(garment)
    }

    private func markReady() {
        if hasUnsavedChanges {
            var updated = garment
            updated.markReadyToWear()
            draft.edit(updated)
            return
        }
        do {
            try store.markGarmentReady(garment.id)
            dismiss()
        } catch {
            message = "Starea piesei nu a putut fi salvată. Încearcă din nou."
        }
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
            try Task.checkCancellation()
            if let assessment {
                draft.updateAssessment(assessment, apply: false)
                showComparison = true
                if assessment.usesBetaPipeline { analysisReviewSequence += 1 }
                if assessment.modelFailed { analysisMessage = "Identificarea piesei nu a reușit. Poți edita detaliile." }
            } else {
                showComparison = false
                analysisMessage = "Fotografia nu mai este disponibilă pentru analiză."
            }
        } catch is CancellationError {
            return
        } catch {
            showComparison = false
            analysisMessage = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private func loadPhoto(_ source: GarmentImportSource) async {
        guard !working else { return }
        working = true
        message = nil
        analysisMessage = nil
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
            original = staged.cutoutNeedsReview
            draft.replacePhoto()
            var reset = garment
            reset.originalPhotoFraming = nil
            reset.cutoutPhotoFraming = nil
            draft.edit(reset)
            draft.updateAssessment(assessment, apply: false)
            showComparison = true
            if assessment.usesBetaPipeline { analysisReviewSequence += 1 }
        } catch {
            message = GarmentImages.ImageError.unreadable.errorDescription
        }
    }

    private var setComponentLink: some View {
        let english = editorLocale.language.languageCode?.identifier == "en"
        let title = english ? "Set pieces" : "Piesele setului"
        let selected = garment.resolvedOntology?.setMemberIDs ?? []
        let count = GarmentSetLinks.validated(selected, for: garment, in: store.garments).count
        let label = count == 0 ? (english ? "Optional" : "Opțional") : String(count)

        return SmartImportCard {
            NavigationLink {
                GarmentSetMemberPicker(parent: garment, selected: selected) { selection in
                    var item = draft.garment
                    guard GarmentSetLinks.isSet(item), !store.storageUnavailable else { return }
                    let safe = GarmentSetLinks.validated(selection, for: item, in: store.garments)
                    guard (item.ontology?.setMemberIDs ?? []) != safe else { return }
                    item.ontology?.setMemberIDs = safe
                    draft.edit(item)
                }
            } label: {
                SmartAttributeRow(title: title, value: label)
            }
            .accessibilityLabel(title)
            .accessibilityValue(label)
            .accessibilityIdentifier("garment-set-pieces")
        }
    }

    private func persist() -> Bool {
        do {
            let bytes = try photo.map { try Data(contentsOf: $0.original.full) }
            let cutout = try photo?.cutout.map { try Data(contentsOf: $0.full) }
            let source = try photo?.originalSourceURL.map { try Data(contentsOf: $0, options: .mappedIfSafe) }
            var confirmed = draft.confirmed()
            if var ontology = confirmed.ontology, ontology.setMemberIDs != existing.ontology?.setMemberIDs {
                ontology.setMemberIDs = GarmentSetLinks.validated(ontology.setMemberIDs, for: confirmed, in: store.garments)
                confirmed.ontology = ontology
            }
            try store.save(confirmed, photo: bytes, palette: photo?.palette, paletteEstimated: photo?.paletteEstimated ?? false,
                           evidence: draft.assessment?.evidence, cutout: cutout, originalSource: source, showsOriginal: original)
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
        if let need = store.wardrobeNeed(with: garment) {
            outfitBlocker = need
            return
        }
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

enum GarmentSetLinks {
    static func isSet(_ item: Garment) -> Bool {
        item.resolvedOntology?.familyID == "sets"
    }

    static func eligible(_ item: Garment, parent: Garment) -> Bool {
        item.id != parent.id && item.isAvailable && item.category != .unknown && !isSet(item)
    }

    static func validated(_ ids: [UUID], for parent: Garment, in wardrobe: [Garment]) -> [UUID] {
        guard isSet(parent), !ids.isEmpty else { return [] }
        let eligibleIDs = Set(wardrobe.lazy.filter { eligible($0, parent: parent) }.map(\.id))
        var seen = Set<UUID>()
        return ids.filter { eligibleIDs.contains($0) && seen.insert($0).inserted }
    }
}

private struct GarmentSetMemberPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(WardrobeStore.self) private var store

    let parent: Garment
    let apply: ([UUID]) -> Void
    @State private var selected: [UUID]
    @State private var query = ""

    init(parent: Garment, selected: [UUID], apply: @escaping ([UUID]) -> Void) {
        self.parent = parent
        self.apply = apply
        _selected = State(initialValue: selected)
    }

    private func label(_ ro: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "en" ? en : ro
    }

    var body: some View {
        let eligible = store.garments.filter { GarmentSetLinks.eligible($0, parent: parent) }
        let terms = query.split(whereSeparator: \.isWhitespace)
        let visible = eligible.filter { $0.matchesSearch(terms) }
        List {
            Section {
                if visible.isEmpty {
                    Text(eligible.isEmpty
                         ? label("Nicio piesă disponibilă în dulap.", "No eligible pieces in your wardrobe.")
                         : label("Nicio piesă găsită.", "No matching pieces."))
                        .foregroundStyle(WearStyle.editorialSecondary)
                }
                ForEach(visible) { item in
                    let linked = selected.contains(item.id)
                    Button {
                        if linked { selected.removeAll { $0 == item.id } }
                        else { selected.append(item.id) }
                    } label: {
                        HStack {
                            Text(item.title)
                            Spacer()
                            Image(systemName: linked ? "checkmark.circle.fill" : "circle")
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(linked ? .isSelected : [])
                    .accessibilityIdentifier("garment-set-piece-\(item.id.uuidString)")
                }
            } footer: {
                Text(label("Piesele rămân separat în dulap și pot fi purtate și în alte ținute.",
                           "Pieces stay in your wardrobe and can still be worn in other outfits."))
            }
        }
        .searchable(text: $query, prompt: Text(label("Caută în dulap", "Search wardrobe")))
        .navigationTitle(label("Piesele setului", "Set pieces"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(label("Aplică", "Apply")) {
                    apply(selected)
                    dismiss()
                }
                .accessibilityIdentifier("garment-set-apply")
            }
        }
    }
}

private struct PhotoFramingSession: Identifiable {
    let id = UUID()
    let url: URL
    let isCutout: Bool
    let initial: GarmentPhotoFraming
}

private struct PhotoFramingEditor: View {
    let session: PhotoFramingSession
    let apply: (GarmentPhotoFraming) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var framing: GarmentPhotoFraming

    init(session: PhotoFramingSession, apply: @escaping (GarmentPhotoFraming) -> Void) {
        self.session = session
        self.apply = apply
        _framing = State(initialValue: session.initial)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SmartImportPreview(url: session.url, label: "Previzualizarea încadrării", framing: framing)
                        .frame(height: 256)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    SmartImportCard {
                        slider("Apropiere", value: $framing.zoom, range: 1...3)
                        slider("Poziție orizontală", value: $framing.horizontal, range: 0...1)
                            .disabled(framing.isIdentity)
                        slider("Poziție verticală", value: $framing.vertical, range: 0...1)
                            .disabled(framing.isIdentity)
                        Button("Resetează încadrarea") { framing = .init() }
                            .frame(minHeight: 44)
                    }
                    Text("Încadrarea schimbă doar afișarea. Fotografia rămâne neschimbată.")
                        .font(.footnote)
                        .foregroundStyle(WearStyle.secondary)
                }
                .padding(WearStyle.gutter)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(WearStyle.canvas.ignoresSafeArea())
            .navigationTitle("Încadrează fotografia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anulează") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplică") { apply(framing); dismiss() }
                }
            }
        }
        .tint(WearStyle.editorialAccent)
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.subheadline)
                .accessibilityHidden(true)
            Slider(value: value, in: range, step: 0.05) { Text(label) }
                .frame(minHeight: 44)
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

struct PersonalGarmentCollection: Identifiable, Codable, Equatable {
    static let favoritesID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    let id: UUID
    var name: String
    var garmentIDs: Set<UUID>

    var isFavorites: Bool { id == Self.favoritesID }

    static var favorites: Self { .init(id: favoritesID, name: "Favorite", garmentIDs: []) }
}

/// A versioned, local-only sidecar. It stores identifiers, not garment copies, and never modifies wardrobe.json.
@MainActor
@Observable
final class PersonalCollectionsStore {
    enum Failure: Error, Equatable { case invalidName, duplicateName, missingCollection, unavailable }
    private struct Archive: Codable {
        var version = 1
        var collections: [PersonalGarmentCollection]
    }

    nonisolated static func validateBackup(_ data: Data) throws {
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.version == 1, Set(archive.collections.map(\.id)).count == archive.collections.count else {
            throw PrivateWardrobeArchive.Failure.invalidManifest
        }
    }

    private(set) var collections: [PersonalGarmentCollection] = [.favorites]
    private(set) var storageUnavailable = false
    private let file: URL

    init(file: URL? = nil) {
        self.file = file ?? Self.defaultFile()
        do {
            let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: self.file))
            guard archive.version == 1, Set(archive.collections.map(\.id)).count == archive.collections.count else {
                throw Failure.unavailable
            }
            var restored = archive.collections
            if let index = restored.firstIndex(where: \.isFavorites) {
                restored[index].name = PersonalGarmentCollection.favorites.name
            } else {
                restored.insert(.favorites, at: 0)
            }
            collections = restored
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // An existing wardrobe needs no data migration until the first collection edit.
        } catch {
            // Never replace a file whose contents we could not read or understand.
            storageUnavailable = true
        }
    }

    @discardableResult
    func save(id: UUID? = nil, name: String, garmentIDs: Set<UUID>) throws -> UUID {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 40, cleaned.rangeOfCharacter(from: .newlines) == nil else {
            throw Failure.invalidName
        }
        if collections.contains(where: {
            $0.id != id && $0.name.compare(cleaned, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) { throw Failure.duplicateName }

        var next = collections
        if let id {
            guard let index = next.firstIndex(where: { $0.id == id }) else { throw Failure.missingCollection }
            if !next[index].isFavorites { next[index].name = cleaned }
            next[index].garmentIDs = garmentIDs
            try persist(next)
            return id
        }
        let created = PersonalGarmentCollection(id: UUID(), name: cleaned, garmentIDs: garmentIDs)
        next.append(created)
        try persist(next)
        return created.id
    }

    func delete(_ id: UUID) throws {
        guard id != PersonalGarmentCollection.favoritesID, collections.contains(where: { $0.id == id }) else {
            throw Failure.missingCollection
        }
        try persist(collections.filter { $0.id != id })
    }

    func toggle(_ garment: UUID, in collection: UUID) throws {
        guard var group = collections.first(where: { $0.id == collection }) else { throw Failure.missingCollection }
        if group.garmentIDs.remove(garment) == nil { group.garmentIDs.insert(garment) }
        try save(id: group.id, name: group.name, garmentIDs: group.garmentIDs)
    }

    private func persist(_ next: [PersonalGarmentCollection]) throws {
        guard !storageUnavailable else { throw Failure.unavailable }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Archive(collections: next)).write(to: file, options: .atomic)
        collections = next
    }

    private static func defaultFile() -> URL {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if SmartImportQA.active || arguments.contains("-wearthis-qa-empty") || arguments.contains("-wearthis-qa-seasonal-fixture") {
            let prefix = "-wearthis-qa-wardrobe="
            let sessionID = arguments.first { $0.hasPrefix(prefix) }
                .flatMap { UUID(uuidString: String($0.dropFirst(prefix.count))) } ?? UUID()
            return URL.temporaryDirectory.appending(path: "wearthis-ui-test-collections-\(sessionID.uuidString).json")
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "WearThis/personal-collections.json")
    }
}

private struct PersonalCollectionsSheet: View {
    private struct Edit: Identifiable {
        var id = UUID()
        var existing: PersonalGarmentCollection?
        var name = ""
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store
    let collections: PersonalCollectionsStore
    let onSelect: (UUID) -> Void
    @State private var edit: Edit?

    var body: some View {
        NavigationStack {
            List {
                if collections.storageUnavailable {
                    Label("Colecțiile salvate nu au putut fi deschise. Fișierul nu a fost modificat.",
                          systemImage: "exclamationmark.triangle")
                } else {
                    Section {
                        ForEach(collections.collections) { group in
                            collectionRow(group)
                        }
                    } footer: {
                        Text("O piesă poate face parte din mai multe colecții. Ștergerea unei colecții nu șterge hainele din dulap.")
                    }
                    Menu("Colecție nouă", systemImage: "plus") {
                        Button("Nume personalizat") { edit = Edit() }
                        ForEach(["Birou", "Vacanță", "Capsulă de sezon", "Evenimente"], id: \.self) { name in
                            if !collections.collections.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                                Button(name) { edit = Edit(name: name) }
                            }
                        }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("personal-collection-new")
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle("Colecțiile mele")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } } }
            .sheet(item: $edit) { item in
                PersonalCollectionEditor(collections: collections, existing: item.existing, name: item.name)
                    .environment(store)
            }
        }
        .tint(WearStyle.editorialAccent)
    }

    private func collectionRow(_ group: PersonalGarmentCollection) -> some View {
        let count = store.garments.lazy.filter { group.garmentIDs.contains($0.id) }.count
        return HStack(spacing: 12) {
            Button { onSelect(group.id) } label: {
                Label("\(group.name) · \(count)", systemImage: group.isFavorites ? "heart" : "folder")
                    .foregroundStyle(WearStyle.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.borderless)
            Button {
                edit = Edit(existing: group, name: group.name)
            } label: {
                Image(systemName: "pencil")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Editează \(group.name)")
        }
    }
}

private struct PersonalCollectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store
    let collections: PersonalCollectionsStore
    let existing: PersonalGarmentCollection?
    @State private var name: String
    @State private var selected: Set<UUID>
    @State private var search = ""
    @State private var confirmDelete = false
    @State private var error: String?

    init(collections: PersonalCollectionsStore, existing: PersonalGarmentCollection?, name: String) {
        self.collections = collections
        self.existing = existing
        _name = State(initialValue: name)
        _selected = State(initialValue: existing?.garmentIDs ?? [])
    }

    var body: some View {
        NavigationStack {
            List {
                if existing?.isFavorites != true {
                    Section("Nume") {
                        TextField("Numele colecției", text: $name)
                            .accessibilityIdentifier("personal-collection-name")
                    }
                }
                Section("Piese din dulap") {
                    if store.garments.isEmpty {
                        Text("Adaugă mai întâi o piesă în dulap.")
                            .foregroundStyle(WearStyle.secondary)
                    } else {
                        TextField("Caută o piesă", text: $search)
                        ForEach(store.garments.filter { $0.matchesSearch(search.split(whereSeparator: \.isWhitespace)) }) { garment in
                            Button {
                                if selected.remove(garment.id) == nil { selected.insert(garment.id) }
                            } label: {
                                Label(garment.title, systemImage: selected.contains(garment.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(WearStyle.ink)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected.contains(garment.id) ? .isSelected : [])
                        }
                    }
                }
                if let existing, !existing.isFavorites {
                    Button("Șterge colecția", role: .destructive) { confirmDelete = true }
                        .frame(minHeight: 44)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(WearStyle.editorialAccent)
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle(existing?.name ?? "Colecție nouă")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Renunță") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salvează", action: save) }
            }
            .confirmationDialog("Ștergi această colecție?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Șterge colecția", role: .destructive) {
                    guard let existing else { return }
                    do { try collections.delete(existing.id); dismiss() }
                    catch { self.error = "Colecția nu a putut fi ștearsă." }
                }
            } message: { Text("Piesele din dulap nu vor fi șterse.") }
        }
        .tint(WearStyle.editorialAccent)
    }

    private func save() {
        do {
            try collections.save(id: existing?.id, name: name,
                                 garmentIDs: selected.intersection(Set(store.garments.map(\.id))))
            dismiss()
        } catch PersonalCollectionsStore.Failure.invalidName {
            error = "Alege un nume între 1 și 40 de caractere, pe un singur rând."
        } catch PersonalCollectionsStore.Failure.duplicateName {
            error = "Ai deja o colecție cu acest nume."
        } catch {
            self.error = "Colecția nu a putut fi salvată. Încearcă din nou."
        }
    }
}

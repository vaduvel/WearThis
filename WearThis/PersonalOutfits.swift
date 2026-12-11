import SwiftUI

/// Editorial metadata for the wardrobe's existing outfit representation.
struct PersonalOutfit: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var collection = ""
    var selection = OutfitSelection(outfit: .init(occasion: .office, garmentIDs: []))
    var conditions = FashionConditions()
    var isDraft = true
    var updatedAt = Date()
}

extension WardrobeStore {
    var personalOutfits: [PersonalOutfit] { data.personalOutfits ?? [] }

    @discardableResult
    func savePersonalOutfit(_ outfit: PersonalOutfit, draft: Bool) throws -> PersonalOutfit {
        var saved = outfit
        saved.name = String(outfit.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        saved.collection = String(outfit.collection.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        if saved.name.isEmpty { saved.name = draft ? "Ciornă de ținută" : "Ținuta mea" }
        saved.isDraft = draft
        saved.updatedAt = Date()
        var next = data
        next.personalOutfits = [saved] + personalOutfits.filter { $0.id != saved.id }
        try commit(next)
        return saved
    }

    func planPersonalOutfit(_ outfit: PersonalOutfit, on day: CalendarDay) throws {
        guard day >= .today, plannedLook(on: day) == nil, !drafts.contains(where: { $0.day == day }) else {
            throw SelectionError.dateUnavailable
        }
        try saveLooks([.init(day: day, selection: outfit.selection, conditions: outfit.conditions, personalOutfitID: outfit.id)])
    }
}

struct PersonalOutfitsView: View {
    @Environment(WardrobeStore.self) private var store
    @State private var draft: PersonalOutfit?
    @State private var collection = ""

    init(initial: PersonalOutfit? = nil) {
        _draft = State(initialValue: initial)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WearHeader(title: "Ținutele mele.", detail: "Compune și salvează combinațiile tale.", eyebrow: "Dulapul tău")
                Button("Compune o ținută", systemImage: "plus") { draft = .init() }
                    .buttonStyle(WearButton())
                    .accessibilityIdentifier("personal-outfit-new")
                let collections = Set(store.personalOutfits.map(\.collection).filter { !$0.isEmpty }).sorted()
                if !collections.isEmpty {
                    Picker("Colecție", selection: $collection) {
                        Text("Toate colecțiile").tag("")
                        ForEach(collections, id: \.self) { Text($0).tag($0) }
                    }
                    .tint(WearStyle.editorialAccent)
                }
                ForEach(store.personalOutfits.filter { collection.isEmpty || $0.collection == collection }) { outfit in
                    Button { draft = outfit } label: {
                        WearToolRow(title: outfit.name,
                                    detail: [outfit.isDraft ? "Ciornă" : outfit.selection.outfit.occasion.title,
                                             outfit.collection].filter { !$0.isEmpty }.joined(separator: " · "),
                                    symbol: outfit.isDraft ? "pencil" : "hanger")
                    }
                    .buttonStyle(.plain)
                    .wearEditorialCard()
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .sheet(item: $draft) { item in NavigationStack { PersonalOutfitEditor(draft: item) } }
    }
}

private struct PersonalOutfitEditor: View {
    private struct PickerTarget: Identifiable {
        let id = UUID()
        var replacing: Garment?
    }

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var draft: PersonalOutfit
    @State private var picker: PickerTarget?
    @State private var wearStyle: Garment?
    @State private var showingContext = false
    @State private var showingPlan = false
    @State private var planDate = CalendarDay.today.date
    @State private var request: Task<Void, Never>?
    @State private var assessment: [FashionReason] = []
    @State private var proposals: [OutfitCandidate] = []
    @State private var message: String?

    private var outfit: Outfit { draft.selection.outfit }
    private var garments: [Garment] { outfit.garments(in: store.garments) }
    private var context: RecommendationContext { .init(day: .today, occasion: outfit.occasion, conditions: draft.conditions) }
    private var complete: Bool { outfit.isComplete(in: store.garments) }

    var body: some View {
        Form {
            Section("Ținuta mea") {
                TextField("Denumire", text: $draft.name)
                TextField("Colecție", text: $draft.collection)
                Picker("Ocazie", selection: Binding(get: { outfit.occasion }, set: changeOccasion)) {
                    ForEach(Occasion.allCases) { Text($0.title).tag($0) }
                }
                Button("Condiții pentru ținută", systemImage: "slider.horizontal.3") { showingContext = true }
            }
            if !garments.isEmpty {
                WearOutfitBoard(garments: garments, occasion: outfit.occasion.title,
                                layering: outfit.layering, onTap: { picker = .init(replacing: $0) }, compact: true)
                    .listRowBackground(Color.clear)
            }
            Section("Piese și ordinea straturilor") {
                if outfit.pieces.count > garments.count {
                    Label("Unele piese salvate nu mai sunt în dulap.", systemImage: "exclamationmark.circle")
                    Button("Elimină piesele lipsă") {
                        for id in outfit.garmentIDs where !garments.contains(where: { $0.id == id }) { remove(id) }
                    }
                }
                ForEach(garments) { item in pieceRow(item) }
                .onMove { from, to in
                    var ids = outfit.garmentIDs
                    // Preserve any orphaned references until explicitly removed.
                    guard ids.count == garments.count else { return }
                    ids.move(fromOffsets: from, toOffset: to)
                    let roles = placements
                    draft.selection.outfit.garmentIDs = ids
                    applyPlacements(ids.compactMap { id in roles.first { $0.garmentID == id } })
                }
                Button("Adaugă din dulap", systemImage: "plus") { picker = .init() }
                    .accessibilityIdentifier("personal-outfit-add")
            }
            Section("Ajutor opțional") {
                Button("Analizează ținuta", systemImage: "sparkle") {
                    let engine = store.recommender
                    assessment = engine.explain(outfit, context: context, keeping: draft.selection.keptIDs)
                    if let issue = engine.contextualIssue(for: draft.selection, in: context) { message = issue.title }
                    else { message = nil }
                }
                .disabled(!complete)
                Menu("Propune o variantă", systemImage: "sparkles") {
                    Button("Pentru vremea aleasă") { propose(context) }
                    Button("Pentru birou") { propose(.init(day: .today, occasion: .office, conditions: draft.conditions)) }
                    if let footwear = garments.first(where: { $0.fashionRole == .footwear }),
                       !draft.selection.keptIDs.contains(footwear.id) {
                        Button("Cu altă încălțăminte") {
                            propose(context, preserving: outfit.pieces.subtracting([footwear.id]), excluding: [footwear.id])
                        }
                    }
                    if complete {
                        Button("Cu un accesoriu în plus") {
                            propose(context, preserving: outfit.pieces, needsNewAccessory: true)
                        }
                    }
                    ForEach(OutfitRefinement.allCases) { direction in
                        Button(direction.title) { propose(context, refinement: direction) }
                    }
                }
                .disabled(garments.isEmpty || request != nil)
                if request != nil { ProgressView("Verificăm variantele…") }
                ForEach(Array(assessment.enumerated()), id: \.offset) { _, reason in Text(reason.title) }
                ForEach(proposals, id: \.outfit.stylingIdentity) { proposal in
                    FashionLookRow(candidate: proposal, wardrobe: store.garments)
                    Button("Folosește această variantă") {
                        draft.selection.outfit = proposal.outfit
                        if let proposedConditions { draft.conditions = proposedConditions }
                    }
                }
                if let message { Text(message).foregroundStyle(WearStyle.warning) }
            }
            Section("Salvează și folosește") {
                Button("Salvează ciorna") { save(draft: true) }
                    .accessibilityIdentifier("personal-outfit-save-draft")
                Button("Salvează ținuta") { save(draft: false) }
                    .accessibilityIdentifier("personal-outfit-save")
                if complete { OutfitFavoriteToggle(outfit: outfit) }
                Button("Duplică") {
                    draft.id = UUID()
                    draft.name = draft.name.isEmpty ? "Ținuta mea" : draft.name + " (copie)"
                    save(draft: draft.isDraft)
                }
                .disabled(garments.isEmpty)
                Button("Planifică", systemImage: "calendar") { showingPlan = true }.disabled(!complete)
                Button("Confirmă purtarea", systemImage: "checkmark") {
                    perform {
                        try store.chooseToday(draft.selection, conditions: draft.conditions, personalOutfitID: draft.id)
                        message = "Purtare înregistrată pentru azi."
                    }
                }
                .disabled(!complete || store.isWearing(draft.selection))
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .tint(WearStyle.editorialAccent)
        .navigationTitle(draft.name.isEmpty ? "Compune o ținută" : draft.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
        .sheet(item: $picker) { target in
            PersonalOutfitPicker(excluding: outfit.pieces, onPick: { put($0, replacing: target.replacing) })
        }
        .sheet(item: $wearStyle) { item in
            WearStyleEditor(garment: item, role: role(of: item), initial: outfit.activeWearStyles[item.id] ?? .init()) {
                draft.selection.outfit.setWearStyle($0, for: item.id)
            }
        }
        .sheet(isPresented: $showingContext) {
            FashionConditionsSheet(day: .today, onApply: { draft.conditions = $0 }, conditions: draft.conditions)
        }
        .sheet(isPresented: $showingPlan) {
            NavigationStack {
                Form {
                    DatePicker("Data", selection: $planDate, in: CalendarDay.today.date...Date.distantFuture, displayedComponents: .date)
                    Button("Adaugă în plan") {
                        perform {
                            try store.planPersonalOutfit(draft, on: CalendarDay(planDate))
                            showingPlan = false
                            message = "Ținuta a fost adăugată în plan."
                        }
                    }
                    if let message { Text(message).foregroundStyle(WearStyle.secondary) }
                }
                .navigationTitle("Planifică ținuta")
                .toolbar { Button("Închide") { showingPlan = false } }
            }
            .tint(WearStyle.editorialAccent)
        }
        .onChange(of: draft.selection) { _, _ in clearReview() }
        .onChange(of: draft.conditions) { _, _ in clearReview() }
        .onDisappear { request?.cancel() }
    }

    private var placements: [StyleLayering.Placement] {
        outfit.layering ?? garments.map { .init(garmentID: $0.id, role: $0.fashionRole) }
    }

    private func role(of item: Garment) -> FashionRole {
        placements.first { $0.garmentID == item.id }?.role ?? item.fashionRole
    }

    private func pieceRow(_ item: Garment) -> some View {
        let roles = StyleLayering.roles(for: FashionPiece(item))
        return HStack {
            GarmentPhoto(garment: item).frame(width: 42, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                if roles.count > 1 {
                    Picker("Rol", selection: Binding(get: { role(of: item) }, set: { role in
                        applyPlacements(placements.map { $0.garmentID == item.id ? .init(garmentID: item.id, role: role) : $0 })
                    })) {
                        ForEach(roles, id: \.self) { Text($0.title.capitalizedFirst).tag($0) }
                    }
                    .labelsHidden()
                } else {
                    Text(role(of: item).title.capitalizedFirst).font(.caption).foregroundStyle(WearStyle.secondary)
                }
            }
            Spacer()
            Menu("Acțiuni pentru piesă", systemImage: "ellipsis.circle") {
                Button("Înlocuiește") { picker = .init(replacing: item) }
                Button("Cum o porți") { wearStyle = item }
                Button(draft.selection.keptIDs.contains(item.id) ? "Eliberează piesa" : "Păstrează în variante") {
                    draft.selection.toggleKeeping(item.id)
                }
                Button("Elimină din ținută", role: .destructive) { remove(item.id) }
            }
            .labelStyle(.iconOnly)
        }
    }

    private func applyPlacements(_ values: [StyleLayering.Placement]) {
        draft.selection.outfit.layering = values.contains { $0.role == .midLayer || $0.role == .outerwear } ? values : nil
        // A hand-arranged layer is part of the edit, not a requirement for every future variant.
        draft.selection.outfit.requestedLayering = nil
    }

    private func remove(_ id: UUID) {
        let remaining = placements.filter { $0.garmentID != id }
        draft.selection.outfit.setWearStyle(.init(), for: id)
        draft.selection.outfit.garmentIDs.removeAll { $0 == id }
        draft.selection.keptIDs.remove(id)
        applyPlacements(remaining)
    }

    private func put(_ item: Garment, replacing old: Garment?) {
        let oldIndex = old.flatMap { outfit.garmentIDs.firstIndex(of: $0.id) }
        let oldRole = old.map(role)
        let preferredRole = oldRole.flatMap { StyleLayering.roles(for: FashionPiece(item)).contains($0) ? $0 : nil }
        if let old { remove(old.id) }
        var next = placements
        let index = min(oldIndex ?? outfit.garmentIDs.count, outfit.garmentIDs.count)
        draft.selection.outfit.garmentIDs.insert(item.id, at: index)
        next.insert(.init(garmentID: item.id, role: preferredRole ?? item.fashionRole), at: min(index, next.count))
        applyPlacements(next)
    }

    private func changeOccasion(_ occasion: Occasion) {
        draft.selection.outfit = Outfit(occasion: occasion, garmentIDs: outfit.garmentIDs, layering: outfit.layering,
                                        wearStyles: outfit.wearStyles)
    }

    @State private var proposedConditions: FashionConditions?

    private func propose(_ context: RecommendationContext, refinement: OutfitRefinement? = nil,
                         preserving: Set<UUID> = [], excluding: Set<UUID> = [], needsNewAccessory: Bool = false) {
        clearReview()
        let engine = store.recommender
        let originals = outfit.pieces
        let input = RecommendationRequest(context: context, requiredIDs: draft.selection.keptIDs.union(preserving), excludedIDs: excluding,
                                          previous: outfit, preferredIDs: originals, limit: 5, mode: .styleItem, refinement: refinement)
        request = Task {
            let result = await engine.recommend(input)
            guard !Task.isCancelled else { return }
            request = nil
            guard engine.revision == store.recommendationRevision else {
                message = "Dulapul s-a schimbat. Cere o variantă nouă."
                return
            }
            proposals = Array(result.candidates.filter { candidate in
                !needsNewAccessory || candidate.outfit.garments(in: store.garments).contains {
                    $0.fashionRole == .accessory && !originals.contains($0.id)
                }
            }.prefix(3))
            proposedConditions = context.conditions
            message = result.issue?.title ?? (proposals.isEmpty ? "Dulapul nu oferă o variantă potrivită pentru ajustarea aleasă." : result.unifiedStatus?.title)
        }
    }

    private func clearReview() {
        request?.cancel()
        request = nil
        assessment = []
        proposals = []
        proposedConditions = nil
        message = nil
    }

    private func save(draft isDraft: Bool) {
        perform {
            draft = try store.savePersonalOutfit(draft, draft: isDraft)
            message = isDraft ? "Ciornă salvată." : "Ținută salvată."
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { message = error.localizedDescription }
    }
}

private struct PersonalOutfitPicker: View {
    let excluding: Set<UUID>
    let onPick: (Garment) -> Void
    @Environment(WardrobeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var category: GarmentCategory?
    @State private var subtype: FashionSubtype?
    @State private var favorites = false
    @State private var notRecentlyWorn = false
    @State private var query = ""
    @Environment(PersonalCollectionsStore.self) private var collections

    var body: some View {
        let available = store.availableGarments.filter { !excluding.contains($0.id) }
        let categories = GarmentCategory.allCases.filter { key in available.contains { $0.category == key } }
        let eligibleCategory = available.filter { category == nil || $0.category == category }
        let subtypes = FashionSubtype.allCases.filter { key in eligibleCategory.contains { $0.fashionSubtype == key } }
        let loved = collections.collections.first(where: \.isFavorites)?.garmentIDs ?? []
        let recentlyWorn = Set(store.wearHistory.filter { $0.day >= CalendarDay.today.adding(-30) }.flatMap { $0.outfit.garmentIDs })
        let matches = eligibleCategory.filter {
            (subtype == nil || $0.fashionSubtype == subtype) && (!favorites || loved.contains($0.id))
                && (!notRecentlyWorn || !recentlyWorn.contains($0.id)) && $0.matchesSearch(query.split(whereSeparator: \.isWhitespace))
        }
        NavigationStack {
            List {
                Section("Filtre") {
                    Picker("Categorie", selection: $category) {
                        Text("Toate").tag(nil as GarmentCategory?)
                        ForEach(categories) { Text($0.title).tag(Optional($0)) }
                    }
                    Picker("Subcategorie", selection: $subtype) {
                        Text("Toate").tag(nil as FashionSubtype?)
                        ForEach(subtypes) { Text($0.definition.title).tag(Optional($0)) }
                    }
                    Toggle("Favorite", isOn: $favorites)
                    Toggle("Nepurtate în ultimele 30 de zile", isOn: $notRecentlyWorn)
                }
                Section("Piese disponibile") {
                    if matches.isEmpty { Text("Nicio piesă pentru filtrele alese.").foregroundStyle(WearStyle.secondary) }
                    ForEach(matches) { item in
                        Button {
                            onPick(item)
                            dismiss()
                        } label: {
                            Label {
                                Text(item.title).foregroundStyle(WearStyle.ink)
                            } icon: {
                                GarmentPhoto(garment: item).frame(width: 42, height: 50)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Caută în dulap")
            .onChange(of: category) { _, _ in subtype = nil }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .tint(WearStyle.editorialAccent)
            .navigationTitle("Alege o piesă")
            .toolbar { Button("Închide") { dismiss() } }
        }
    }
}

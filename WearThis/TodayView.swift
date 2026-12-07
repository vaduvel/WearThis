import SwiftUI

struct TodayView: View {
    @Binding var requestedGarment: UUID?
    let openWardrobe: () -> Void
    let openPlan: (CalendarDay) -> Void

    @Environment(WardrobeStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var occasion: Occasion = .office
    @State private var selection: OutfitSelection?
    @State private var choosingAnchor = false
    @State private var choosingWithAI = false
    @State private var showingHistory = false
    @State private var date = CalendarDay.today
    @State private var message: String?
    @State private var editorID = UUID()
    @State private var conditions = FashionConditions()
    @State private var showingConditions = false
    @State private var showingAlternatives = false
    @State private var alternatives: [OutfitCandidate] = []
    @State private var pendingRequest: Task<Void, Never>?
    @State private var comparison: Outfit?
    @State private var pendingAction: SuggestionAction?

    private struct SuggestionAction {
        var kept: Set<UUID> = []
        var preferred: Set<UUID> = []
        var preserveOnFailure = false
        var fallbackToUnpinned = false
        var previewOnly = false
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Bună dimineața."
        case 12..<18: "Bună ziua."
        default: "Bună seara."
        }
    }

    private var context: RecommendationContext { .init(day: date, occasion: occasion, conditions: conditions) }

    private var calendarLook: PlannedLook? {
        guard let look = store.plannedLook(on: date), look.selection.outfit.occasion == occasion else { return nil }
        return look
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 8) {
                    WearHeader(title: greeting, detail: "O ținută care se simte ca tine.", eyebrow: date.label.capitalizedFirst)
                    WearCircleAction(symbol: "clock", label: "Istoric") { showingHistory = true }
                        .accessibilityIdentifier("today-wear-history")
                }
                if let calendarLook, !calendarLook.selection.outfit.isComplete(in: store.garments) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ținuta din plan are piese care nu mai sunt disponibile.")
                            .font(.subheadline)
                            .foregroundStyle(WearStyle.secondary)
                        Button("Ajustează planul", systemImage: "calendar.badge.exclamationmark") {
                            openPlan(date)
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("today-repair-plan")
                    }
                }
                outfitOptions
                if pendingRequest != nil {
                    ProgressView("Căutăm în dulap…")
                }
                if selection == nil && pendingRequest == nil {
                    setupCard
                } else {
                    if let visibleSelection = selection {
                        if let calendarLook, calendarLook.selection.outfit == visibleSelection.outfit {
                            Label(occasion == .office ? "Din planul de birou" : "Din calendar", systemImage: "calendar")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(WearStyle.secondary)
                        }
                        OutfitEditor(selection: editorBinding(for: visibleSelection, id: editorID),
                                     choosingWithAI: $choosingWithAI, context: context, comparison: $comparison,
                                     editorialBoard: true)
                            .id(editorID)
                            .disabled(pendingRequest != nil)
                    }
                    if alternatives.count > 1, pendingRequest == nil {
                        Button("Vezi \(alternatives.count) combinații", systemImage: "rectangle.stack") { showingAlternatives = true }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("today-alternatives")
                    } else if pendingRequest == nil, let selection, store.savedToday(occasion, on: date) == selection {
                        Button("Caută alte combinații", systemImage: "rectangle.stack") {
                            suggest(SuggestionAction(kept: selection.keptIDs, preserveOnFailure: true, previewOnly: true))
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("today-find-alternatives")
                    }
                }
                if let message {
                    Text(message)
                        .foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("today-message")
                }
            }
            .padding(WearStyle.gutter)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selection, pendingRequest == nil {
                WearActionBar {
                    OutfitWearControl(selection: selection, day: date, choosingWithAI: choosingWithAI) {
                        try store.chooseToday(selection, on: date, editedFrom: comparison)
                        comparison = nil
                        message = nil
                    }
                }
            }
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .onAppear { updateIfNeeded() }
        .onChange(of: occasion) { _, _ in changeOccasion() }
        .onChange(of: store.recommendationRevision) { _, _ in
            if let pendingAction { suggest(pendingAction) }
            else {
                alternatives = []
                updateIfNeeded()
            }
        }
        .onChange(of: store.plannedLook(on: date)) { _, _ in
            if calendarLook != nil || occasion == .office { reset() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updateIfNeeded() }
        }
        .onDisappear {
            pendingRequest?.cancel()
            pendingRequest = nil
            pendingAction = nil
        }
        .task(id: requestedGarment) {
            guard let requestedGarment else { return }
            updateIfNeeded()
            if let garment = store.garments.first(where: { $0.id == requestedGarment }) {
                anchor(garment)
            }
            self.requestedGarment = nil
        }
        .sheet(isPresented: $choosingAnchor) {
            GarmentChoiceSheet(
                title: "Pornește de la o piesă", garments: store.availableGarments,
                emptyMessage: "Adaugă sau fă disponibilă o piesă din Dulap."
            ) {
                anchor($0)
            }
        }
        .sheet(isPresented: $showingHistory) {
            NavigationStack {
                WearHistoryView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Închide") { showingHistory = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showingConditions) {
            FashionConditionsSheet(day: date, onApply: { updated in
                conditions = updated
                if store.savedToday(occasion, on: date) == nil {
                    suggest(SuggestionAction(kept: selection?.keptIDs ?? []))
                }
            }, conditions: conditions)
        }
        .sheet(isPresented: $showingAlternatives) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        WearHeader(title: "Alte combinații", detail: "Alege varianta care ți se potrivește.", eyebrow: "The Daily Edit")
                        ForEach(alternatives) { candidate in
                            Button {
                                guard candidate.outfit.isComplete(in: store.garments) else { return }
                                let kept = selection?.keptIDs ?? []
                                guard kept.isSubset(of: candidate.outfit.pieces) else { return }
                                selection = OutfitSelection(outfit: candidate.outfit, keptIDs: kept)
                                comparison = nil
                                editorID = UUID()
                                alternatives = []
                                showingAlternatives = false
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    WearOutfitBoard(garments: candidate.outfit.garments(in: store.garments),
                                                   occasion: candidate.outfit.occasion.title)
                                    ForEach(candidate.reasons.prefix(2).map(\.title), id: \.self) { reason in
                                        Text(reason).font(.footnote).foregroundStyle(WearStyle.secondary)
                                    }
                                    HStack {
                                        Text("Alege această ținută")
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Image(systemName: "arrow.right")
                                    }
                                    .foregroundStyle(WearStyle.editorialAccent)
                                    .frame(minHeight: 44)
                                }
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(WearStyle.gutter)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
                .background(WearStyle.canvas)
                .navigationTitle("Combinații")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Închide") { showingAlternatives = false } }
            }
        }
        .onChange(of: selection?.keptIDs) { _, kept in
            if let kept, alternatives.contains(where: { !kept.isSubset(of: $0.outfit.pieces) }) { alternatives = [] }
        }
    }

    private var outfitOptions: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { occasionPicker; conditionsChip }
                VStack(alignment: .leading, spacing: 8) { occasionPicker; conditionsChip }
            }
            anchorButton
                .foregroundStyle(WearStyle.editorialAccent)
        }
        .disabled(choosingWithAI)
    }

    @ViewBuilder private var conditionsChip: some View {
        if FashionFeatures.pfieEnabled {
            Button {
                showingConditions = true
            } label: {
                WearChipLabel(title: context.season?.title ?? "Toate sezoanele", symbol: "slider.horizontal.3")
            }
            .buttonStyle(.plain)
            .accessibilityHint("Setează anotimpul, vremea și codul vestimentar")
            .accessibilityIdentifier("today-conditions")
        }
    }

    private func editorBinding(for visibleSelection: OutfitSelection, id: UUID) -> Binding<OutfitSelection> {
        Binding {
            // SwiftUI can still read the outgoing editor while a new occasion loads.
            guard editorID == id, let selection else { return visibleSelection }
            return selection
        } set: { edited in
            guard editorID == id, selection != nil else { return }
            selection = edited
        }
    }

    private var anchorButton: some View {
        Button {
            choosingAnchor = true
        } label: {
            Label("Pornește de la o piesă", systemImage: "pin")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("outfit-anchor")
    }

    private var occasionPicker: some View {
        Menu {
            Picker("Ocazie", selection: $occasion) {
                ForEach(Occasion.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            WearChipLabel(title: occasion.title, symbol: "chevron.down", selected: true)
        }
        .accessibilityLabel("Ocazie, \(occasion.title)")
        .accessibilityIdentifier("today-occasion")
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ForEach(["tshirt", "hanger", "shoe"], id: \.self) { symbol in
                    Image(systemName: symbol)
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(WearStyle.accent)
                        .frame(maxWidth: .infinity, minHeight: 76)
                        .background(WearStyle.photo, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
            }
            Text("Ținute din hainele tale")
                .font(WearStyle.title)
                .foregroundStyle(WearStyle.ink)
            Text(store.wardrobeNeed ?? "Verifică piesele disponibile în Dulap.")
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("today-wardrobe-need")
            Button("Mergi la dulap", systemImage: "arrow.right", action: openWardrobe)
                .buttonStyle(WearButton())
                .accessibilityIdentifier("today-open-wardrobe")
        }
        .padding(24)
        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    private func updateIfNeeded() {
        let today = CalendarDay.today
        if date != today || (pendingRequest == nil && selection?.outfit.isComplete(in: store.garments) != true) {
            date = today
            reset()
        }
    }

    private func reset() {
        pendingRequest?.cancel()
        pendingRequest = nil
        pendingAction = nil
        alternatives = []
        comparison = nil
        message = nil
        editorID = UUID()
        selection = store.savedToday(occasion, on: date)
        if selection == nil {
            let available = Set(store.availableGarments.map(\.id))
            let preferred = calendarLook?.selection.outfit.pieces.intersection(available) ?? []
            let kept = calendarLook?.selection.keptIDs ?? []
            suggest(SuggestionAction(kept: kept, preferred: preferred))
        }
    }

    private func changeOccasion() {
        guard let pinned = selection?.keptIDs, !pinned.isEmpty else {
            reset()
            return
        }
        suggest(SuggestionAction(kept: pinned, fallbackToUnpinned: true))
    }

    private func anchor(_ garment: Garment) {
        suggest(SuggestionAction(kept: [garment.id], preserveOnFailure: true))
    }

    private func suggest(_ action: SuggestionAction) {
        pendingRequest?.cancel()
        if store.storageUnavailable {
            pendingRequest = nil
            pendingAction = nil
            message = RecommendationIssue.storageUnavailable.title
            return
        }
        pendingAction = action
        alternatives = []
        message = nil
        let recommender = store.recommender
        let hidden = action.previewOnly ? selection.map { Set([$0.outfit.pieces]) } ?? [] : []
        let request = RecommendationRequest(context: context, requiredIDs: action.kept, avoiding: store.recent, shown: hidden,
                                            preferredIDs: action.preferred, limit: action.previewOnly ? 4 : 5,
                                            mode: action.kept.isEmpty ? .daily : .styleItem)
        pendingRequest = Task {
            let result = await recommender.recommend(request)
            guard !Task.isCancelled else { return }
            guard recommender.revision == store.recommendationRevision else { suggest(action); return }
            pendingRequest = nil
            pendingAction = nil
            let available = result.candidates.filter { $0.outfit.isComplete(in: store.garments) }
            if let outfit = available.first?.outfit {
                alternatives = available
                if action.previewOnly {
                    showingAlternatives = true
                } else {
                    selection = OutfitSelection(outfit: outfit, keptIDs: action.kept)
                    comparison = nil
                    editorID = UUID()
                }
            } else if action.fallbackToUnpinned {
                reset()
            } else {
                if !action.preserveOnFailure { selection = nil }
                message = result.issue?.title ?? "Piesele disponibile nu formează o ținută completă."
            }
        }
    }
}

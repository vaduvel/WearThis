import SwiftUI

struct TodayView: View {
    @Binding var requestedGarment: UUID?
    let openWardrobe: () -> Void
    let openPlan: (CalendarDay) -> Void

    @Environment(WardrobeStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmedOutfitFeedback = 0
    @State private var selectedAlternativeFeedback = 0
    @State private var occasion: Occasion = .office
    @State private var choosingOccasion = false
    @State private var selection: OutfitSelection?
    @State private var choosingAnchor = false
    @State private var choosingWithAI = false
    @State private var showingHistory = false
    @State private var showingFavoriteOutfits = false
    @State private var showingStarterImport = false
    @State private var date = CalendarDay.today
    @State private var message: String?
    @State private var editorID = UUID()
    @State private var conditions = FashionConditions()
    @State private var showingConditions = false
    @State private var showingAlternatives = false
    @State private var guidedTask: Task<Void, Never>?
    @State private var guidedPreview: GuidedPreview?

    private struct GuidedPreview {
        let selection: OutfitSelection
        let context: RecommendationContext
        let revision: UInt64
        let alternatives: [GuidedFashionAlternative]
    }

    @State private var alternatives: [OutfitCandidate] = []
    @State private var pendingRequest: Task<Void, Never>?
    @State private var comparison: Outfit?
    @State private var pendingAction: SuggestionAction?

    private struct SuggestionAction {
        var kept: Set<UUID> = []
        var preferred: Set<UUID> = []
        var preserveOnFailure = false
        var intentionalLayering = false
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

    private var comparisonAlternatives: [OutfitCandidate] {
        guard let selection else { return [] }
        return alternatives.filter {
            $0.outfit.pieces != selection.outfit.pieces
                && selection.keptIDs.isSubset(of: $0.outfit.pieces)
                && $0.outfit.isComplete(in: store.garments)
        }
    }

    var body: some View {
        // Reserve actual layout space for the footer instead of overlaying
        // a scrollable action with another tappable surface.
        VStack(spacing: 0) {
            todayScroll
            if let selection, pendingRequest == nil {
                WearActionBar {
                    OutfitWearControl(selection: selection, day: date, choosingWithAI: choosingWithAI) {
                        try store.chooseToday(selection, on: date, editedFrom: comparison)
                        if !reduceMotion { confirmedOutfitFeedback &+= 1 }
                        comparison = nil
                        message = nil
                    }
                }
            }
        }
        // Respect the tab's safe region with a small visual clearance.
        .padding(.bottom, 12)
        .background(WearStyle.canvas.ignoresSafeArea())
        .sensoryFeedback(.success, trigger: confirmedOutfitFeedback)
        .sensoryFeedback(.selection, trigger: selectedAlternativeFeedback)
        .sheet(isPresented: $showingStarterImport, onDismiss: { updateIfNeeded() }) {
            WardrobeImportView(onFirstOutfit: { updateIfNeeded() })
        }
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
            if calendarLook != nil || occasion == .office { changeOccasion() }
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
            StyleBuilderPicker(garments: store.availableGarments,
                               existingLocks: selection?.keptIDs ?? []) { ids, layering in
                suggest(SuggestionAction(kept: ids, preserveOnFailure: true, intentionalLayering: layering))
            }
        }
        .sheet(isPresented: $showingFavoriteOutfits) {
            FavoriteOutfitsView { day in
                showingFavoriteOutfits = false
                openPlan(day)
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
        .sheet(isPresented: $choosingOccasion) {
            NavigationStack {
                WearSingleSelection(title: "Ocazie", choices: Occasion.allCases.map { ($0, $0.title) },
                                    selected: $occasion, proposed: [])
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Închide") { choosingOccasion = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingConditions) {
            FashionConditionsSheet(day: date, onApply: { updated in
                conditions = updated
                alternatives = []
                if store.savedToday(occasion, on: date) == nil {
                    suggest(SuggestionAction(kept: selection?.keptIDs ?? [], preserveOnFailure: selection != nil,
                                             intentionalLayering: selection?.outfit.layering != nil))
                }
            }, conditions: conditions)
        }
        .sheet(isPresented: $showingAlternatives, onDismiss: dismissComparisonPreview) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        WearHeader(title: "Compară variantele", detail: "Ținuta de acum rămâne neschimbată până alegi alta.", eyebrow: "The Daily Edit")
                        if FashionFeatures.pfieEnabled, FashionFeatures.guidedFashionAlternativesEnabled,
                           let selection, selection.outfit.layering == nil {
                            Button("Caută alternative stilizate", systemImage: "sparkle.magnifyingglass") { loadGuidedPreview() }
                                .frame(minHeight: 44)
                                .disabled(guidedTask != nil)
                                .accessibilityIdentifier("today-guided-load")
                            if guidedTask != nil {
                                ProgressView("Căutăm formule în dulap…")
                            }
                            if let preview = currentGuidedPreview {
                                Text(preview.alternatives.isEmpty
                                     ? "Nu am găsit o alternativă stilizată pentru selecția actuală."
                                     : "Alternative stilizate din dulapul tău")
                                    .font(.footnote)
                                    .foregroundStyle(WearStyle.secondary)
                                    .accessibilityIdentifier("today-guided-result")
                            }
                        }
                        if pendingAction?.previewOnly == true {
                            ProgressView("Căutăm alte combinații…")
                                .accessibilityIdentifier("today-comparison-loading")
                        } else if comparisonAlternatives.isEmpty {
                            Text("Nu mai sunt alte variante pentru selecția actuală.")
                                .foregroundStyle(WearStyle.secondary)
                        }
                        ForEach(comparisonAlternatives) { candidate in
                            Button {
                                selectComparisonOutfit(candidate.outfit)
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    WearOutfitBoard(garments: candidate.outfit.garments(in: store.garments),
                                                   occasion: candidate.outfit.occasion.title, layering: candidate.outfit.layering)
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
                            .accessibilityIdentifier("today-choose-alternative")
                        }
                        if let preview = currentGuidedPreview {
                            ForEach(preview.alternatives) { proposal in
                                Button {
                                    guard currentGuidedPreview?.alternatives.contains(proposal) == true else { return }
                                    selectComparisonOutfit(proposal.outfit)
                                } label: {
                                    VStack(alignment: .leading, spacing: 12) {
                                        WearOutfitBoard(garments: proposal.outfit.garments(in: store.garments),
                                                       occasion: proposal.outfit.occasion.title, layering: proposal.outfit.layering)
                                        Text(guidedSourceLabel(proposal.source)).font(.subheadline.weight(.semibold))
                                        Text(proposal.explanation).font(.footnote).foregroundStyle(WearStyle.secondary)
                                        Label("Alege această ținută", systemImage: "arrow.right")
                                            .foregroundStyle(WearStyle.editorialAccent)
                                            .frame(minHeight: 44)
                                    }
                                    .contentShape(Rectangle())
                                    .accessibilityElement(children: .combine)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("today-choose-guided-alternative")
                            }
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

    private var currentGuidedPreview: GuidedPreview? {
        guard let guidedPreview, guidedPreview.revision == store.recommendationRevision,
              guidedPreview.selection == selection, guidedPreview.context == context else { return nil }
        return guidedPreview
    }

    private func dismissComparisonPreview() {
        clearGuidedPreview()
        if pendingAction?.previewOnly == true {
            pendingRequest?.cancel()
            pendingRequest = nil
            pendingAction = nil
        }
    }

    private func clearGuidedPreview() {
        guidedTask?.cancel()
        guidedTask = nil
        guidedPreview = nil
    }

    private func loadGuidedPreview() {
        guard let original = selection, original.outfit.layering == nil else { return }
        clearGuidedPreview()
        let recommender = store.recommender
        let conditions = context
        let shown = Set(comparisonAlternatives.map { $0.outfit.pieces })
        let request = RecommendationRequest(context: conditions, requiredIDs: original.keptIDs,
                                            avoiding: store.recent, shown: shown, limit: 3, mode: .styleItem, wearStyleReference: original.outfit)
        guidedTask = Task {
            let proposals = await recommender.guidedAlternatives(for: original, request: request)
            guard !Task.isCancelled else { return }
            guidedTask = nil
            guard showingAlternatives, selection == original, conditions == context,
                  recommender.revision == store.recommendationRevision else { return }
            guidedPreview = .init(selection: original, context: conditions, revision: recommender.revision,
                                  alternatives: proposals)
        }
    }

    private func guidedSourceLabel(_ source: GuidedFashionAlternative.Source) -> String {
        switch source {
        case .recipe(_, let title): title.map { "Formulă · \($0)" } ?? "Formulă de ținută"
        case .refinement: "Ajustare pentru condițiile alese"
        }
    }

    private func selectComparisonOutfit(_ proposed: Outfit) {
        var outfit = proposed
        if let previous = selection?.outfit { outfit.retainWearStyles(from: previous) }
        guard outfit.isComplete(in: store.garments) else { return }
        let kept = selection?.keptIDs ?? []
        guard kept.isSubset(of: outfit.pieces) else { return }
        selection = OutfitSelection(outfit: outfit, keptIDs: kept)
        if !reduceMotion { selectedAlternativeFeedback &+= 1 }
        comparison = nil
        editorID = UUID()
        alternatives = []
        showingAlternatives = false
    }

    private var todayScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 8) {
                    WearHeader(title: greeting, detail: "O ținută care se simte ca tine.", eyebrow: date.label.capitalizedFirst)
                    WearCircleAction(symbol: "heart", label: "Ținute favorite") { showingFavoriteOutfits = true }
                        .accessibilityIdentifier("today-favorite-outfits")
                    WearCircleAction(symbol: "clock", label: "Istoric") { showingHistory = true }
                        .accessibilityIdentifier("today-wear-history")
                }
                if let calendarLook, !calendarLook.selection.outfit.isComplete(in: store.garments) {
                    VStack(alignment: .leading, spacing: 4) {
                        let blockers = store.careBlockedGarments(in: calendarLook.selection.outfit)
                        if blockers.isEmpty {
                            Text("Ținuta din plan are piese care nu mai sunt disponibile.")
                                .font(.subheadline)
                                .foregroundStyle(WearStyle.secondary)
                        } else {
                            ForEach(blockers) { garment in
                                Text("\(garment.title) · \(garment.availabilityTitle())")
                                    .font(.subheadline)
                                    .foregroundStyle(WearStyle.secondary)
                                    .accessibilityIdentifier("today-care-issue-\(garment.id.uuidString)")
                            }
                        }
                        Button("Ajustează planul", systemImage: "calendar.badge.exclamationmark") {
                            openPlan(date)
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("today-repair-plan")
                    }
                }
                if store.canDress { outfitOptions }
                else if !store.storageUnavailable && !store.availableGarments.isEmpty {
                    anchorButton.foregroundStyle(WearStyle.editorialAccent)
                }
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
                }
                if let message {
                    Text(message)
                        .foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("today-message")
                }
            }
            .padding(.horizontal, WearStyle.gutter)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .accessibilityIdentifier("today-scroll")
    }

    @ViewBuilder private var comparisonAction: some View {
        if let current = selection,
           !comparisonAlternatives.isEmpty || !current.outfit.pieces.isSubset(of: current.keptIDs) {
            Button("Compară variantele", systemImage: "rectangle.stack") {
                showingAlternatives = true
                if comparisonAlternatives.isEmpty {
                    suggest(SuggestionAction(kept: current.keptIDs, preserveOnFailure: true,
                                             intentionalLayering: current.outfit.layering != nil, previewOnly: true))
                }
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .disabled(pendingRequest != nil)
            .accessibilityIdentifier("today-alternatives")
        }
    }

    private var outfitOptions: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { occasionPicker; conditionsChip }
                VStack(alignment: .leading, spacing: 8) { occasionPicker; conditionsChip }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    anchorButton.fixedSize(horizontal: true, vertical: false)
                    comparisonAction.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 4) {
                    anchorButton
                    comparisonAction
                }
            }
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
            Label("Pornește de la piese", systemImage: "pin")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("outfit-anchor")
    }

    private var occasionPicker: some View {
        Button {
            choosingOccasion = true
        } label: {
            WearChipLabel(title: occasion.title, symbol: "chevron.down", selected: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ocazie, \(occasion.title)")
        .accessibilityIdentifier("today-occasion")
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.storageUnavailable {
                WearEyebrow(text: "Garderoba ta")
                Text("Dulapul nu a putut fi deschis.")
                    .font(WearStyle.title)
                Text("Verifică accesul la datele salvate înainte să adaugi alte piese.")
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("today-wardrobe-need")
            } else if !store.canDress {
                let roles = Set(store.availableGarments.map(\.fashionRole))
                let hasDress = roles.contains(.onePiece)
                let hasTop = roles.contains(.top)
                let hasBottom = roles.contains(.bottom)
                let hasShoes = roles.contains(.footwear)
                WearEyebrow(text: "Prima ta ținută")
                Text("Începe cu piesele pe care le iubești.")
                    .font(WearStyle.title)
                    .foregroundStyle(WearStyle.ink)
                Text("Nu ai nevoie de tot dulapul. Ajung o rochie și pantofi sau un top, pantaloni ori fustă și pantofi.")
                    .font(.subheadline)
                    .foregroundStyle(WearStyle.secondary)
                Button("Fotografiază primele piese", systemImage: "camera") {
                    showingStarterImport = true
                }
                .buttonStyle(WearButton())
                .accessibilityIdentifier("today-starter-import")
                Button("Mergi la dulap", systemImage: "arrow.right", action: openWardrobe)
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("today-open-wardrobe")
                if hasDress {
                    starterRole("Rochie", symbol: "hanger", ready: true)
                } else {
                    starterRole("Top sau bluză", symbol: "tshirt", ready: hasTop)
                    starterRole("Pantaloni sau fustă", symbol: "figure.stand", ready: hasBottom)
                }
                starterRole("Încălțăminte", symbol: "shoe", ready: hasShoes)
                Text(store.wardrobeNeed ?? "Verifică piesele disponibile în Dulap.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("today-wardrobe-need")
            } else {
                WearEyebrow(text: "The Daily Edit")
                Text("Hai să găsim o ținută.")
                    .font(WearStyle.title)
                    .foregroundStyle(WearStyle.ink)
                Text(message ?? "Încearcă altă ocazie sau verifică disponibilitatea hainelor.")
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("today-wardrobe-need")
                Button("Încearcă din nou", systemImage: "sparkles") {
                    reset()
                }
                .buttonStyle(WearButton())
                .accessibilityIdentifier("today-retry-outfit")
                Button("Mergi la dulap", systemImage: "arrow.right", action: openWardrobe)
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("today-open-wardrobe")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 24))
    }

    private func starterRole(_ title: String, symbol: String, ready: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.light))
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(width: 44, height: 44)
                .background(WearStyle.photo, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(WearStyle.ink)
            Spacer(minLength: 4)
            Image(systemName: ready ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ready ? WearStyle.success : WearStyle.secondary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(ready ? "Disponibilă" : "De adăugat")
    }

    private func updateIfNeeded() {
        let today = CalendarDay.today
        if date != today {
            date = today
            reset()
        } else if pendingRequest == nil && selection?.outfit.isComplete(in: store.garments) != true {
            changeOccasion()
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
        suggest(SuggestionAction(kept: pinned, preserveOnFailure: true,
                                 intentionalLayering: selection?.outfit.layering != nil))
    }

    private func anchor(_ garment: Garment) {
        suggest(SuggestionAction(kept: (selection?.keptIDs ?? []).union([garment.id]), preserveOnFailure: true,
                                 intentionalLayering: selection?.outfit.layering != nil))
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
                                            mode: action.kept.isEmpty ? .daily : .styleItem,
                                            intentionalLayering: action.intentionalLayering, wearStyleReference: selection?.outfit)
        pendingRequest = Task {
            let result = await recommender.recommend(request)
            guard !Task.isCancelled else { return }
            guard recommender.revision == store.recommendationRevision else { suggest(action); return }
            pendingRequest = nil
            pendingAction = nil
            let available = result.candidates.filter {
                action.kept.isSubset(of: $0.outfit.pieces) && $0.outfit.isComplete(in: store.garments)
            }
            if let outfit = available.first?.outfit {
                alternatives = available
                if !action.previewOnly {
                    selection = OutfitSelection(outfit: outfit, keptIDs: action.kept)
                    comparison = nil
                    editorID = UUID()
                }
            } else {
                if !action.preserveOnFailure { selection = nil }
                message = result.issue?.title ?? "Piesele disponibile nu formează o ținută completă."
            }
        }
    }
}

private struct StyleBuilderPicker: View {
    @Environment(\.dismiss) private var dismiss
    let garments: [Garment]
    let existingLocks: Set<UUID>
    let onBuild: (Set<UUID>, Bool) -> Void
    @State private var selected: Set<UUID>
    @State private var layering = false
    @State private var query = ""

    init(garments: [Garment], existingLocks: Set<UUID>, onBuild: @escaping (Set<UUID>, Bool) -> Void) {
        self.garments = garments
        self.existingLocks = existingLocks
        self.onBuild = onBuild
        _selected = State(initialValue: existingLocks)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Creează o ținută în straturi", isOn: $layering)
                        .accessibilityIdentifier("style-builder-layering")
                } footer: {
                    Text("Alege una sau mai multe piese pe care vrei să le porți. Cele deja păstrate rămân selectate.")
                }
                Section("Din dulap") {
                    let terms = query.split(whereSeparator: \.isWhitespace)
                    let matches = garments.filter { $0.fashionRole != .unknown && $0.matchesSearch(terms) }
                    if matches.isEmpty {
                        Text("Nu sunt piese disponibile pentru această căutare.")
                            .foregroundStyle(WearStyle.secondary)
                    }
                    ForEach(matches) { garment in
                        let kept = selected.contains(garment.id)
                        let locked = existingLocks.contains(garment.id)
                        Button {
                            if selected.remove(garment.id) == nil { selected.insert(garment.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(garment.title)
                                    Text(garment.category.title).font(.caption).foregroundStyle(WearStyle.secondary)
                                }
                                Spacer()
                                Image(systemName: locked ? "lock.fill" : (kept ? "checkmark.circle.fill" : "circle"))
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(locked)
                        .accessibilityAddTraits(kept ? .isSelected : [])
                        .accessibilityIdentifier("style-builder-garment-\(garment.id.uuidString)")
                    }
                }
            }
            .searchable(text: $query, prompt: Text("Caută în dulap"))
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle("Pornește de la piese")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anulează") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Creează ținuta") {
                        onBuild(selected, layering)
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("style-builder-generate")
                }
            }
        }
        .tint(WearStyle.editorialAccent)
    }
}

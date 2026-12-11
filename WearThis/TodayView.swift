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
    @State private var generatedSelection: OutfitSelection?
    @State private var choosingAnchor = false
    @State private var choosingWithAI = false
    @State private var showingHistory = false
    @State private var showingFavoriteOutfits = false
    @State private var showingStarterImport = false
    @State private var date = CalendarDay.today
    @State private var message: String?
    @State private var showingWardrobeGap = false
    @State private var showingPersonalOutfits = false
    @State private var runStatus: UnifiedRunStatus?
    @State private var editorID = UUID()
    @State private var conditions = FashionConditions()
    @State private var showingConditions = false
    @State private var showingAlternatives = false
    @State private var guidedTask: Task<Void, Never>?
    @State private var guidedPreview: GuidedPreview?
    @State private var comparisonIssue: String?
    @State private var guidedOnly = false

    private struct GuidedPreview {
        let selection: OutfitSelection
        let context: RecommendationContext
        let revision: UInt64
        let alternatives: [GuidedFashionAlternative]
        let findings: [ExpertDiagnostic]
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

    private var selectionIssue: RecommendationIssue? {
        guard UnifiedRuntime.enabled, let selection else { return nil }
        return store.recommender.contextualIssue(for: selection, in: context)
    }

    private var calendarLook: PlannedLook? {
        guard let look = store.plannedLook(on: date), look.selection.outfit.occasion == occasion else { return nil }
        return look
    }

    private var personalOutfitID: UUID? {
        guard let saved = store.savedLook(occasion, on: date), saved.selection.outfit == selection?.outfit else { return nil }
        return saved.personalOutfitID
    }

    private var comparisonAlternatives: [OutfitCandidate] {
        guard let selection else { return [] }
        return alternatives.filter {
            $0.outfit.stylingIdentity != selection.outfit.stylingIdentity
                && selection.keptIDs.isSubset(of: $0.outfit.pieces)
                && $0.outfit.isComplete(in: store.garments)
        }
    }

    var body: some View {
        // Reserve actual layout space for the footer instead of overlaying
        // a scrollable action with another tappable surface.
        VStack(spacing: 0) {
            todayScroll
            if let selection, pendingRequest == nil, selectionIssue == nil || personalOutfitID != nil || store.isWearing(selection, on: date) {
                WearActionBar {
                    OutfitWearControl(selection: selection, day: date, choosingWithAI: choosingWithAI) {
                        try store.chooseToday(selection, on: date, editedFrom: comparison,
                                              conditions: UnifiedRuntime.enabled ? conditions : nil, personalOutfitID: personalOutfitID)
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
        .sheet(isPresented: $showingWardrobeGap) {
            NavigationStack {
                WardrobeOptimizerView(styleGarment: { garment in
                    showingWardrobeGap = false
                    anchor(garment)
                })
                .toolbar { Button("Închide") { showingWardrobeGap = false } }
            }
        }
        .sheet(isPresented: $showingPersonalOutfits) {
            NavigationStack {
                PersonalOutfitsView()
                    .toolbar { Button("Închide") { showingPersonalOutfits = false } }
            }
        }
        .onAppear { updateIfNeeded() }
        .onChange(of: store.recommendationRevision) { _, _ in
            if let pendingAction { suggest(pendingAction) }
            else {
                alternatives = []
                if UnifiedRuntime.enabled, !showingAlternatives, let selection, selection == generatedSelection,
                   store.savedToday(occasion, on: date) == nil {
                    suggest(.init(kept: selection.keptIDs, preserveOnFailure: true,
                                  intentionalLayering: selection.outfit.requiresLayer()))
                } else {
                    updateIfNeeded()
                }
            }
        }
        .onChange(of: store.plannedLook(on: date)) { _, _ in
            if calendarLook != nil || occasion == .office { changeOccasion() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updateIfNeeded() }
        }
        .onReceive(NotificationCenter.default.publisher(for: WearThisEnhancedSettings.configurationDidChange)) { _ in
            guard UnifiedRuntime.enabled else { return }
            if let pendingAction { suggest(pendingAction) }
            else if selection == generatedSelection { changeOccasion() }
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
                               existingLocks: selection?.keptIDs ?? [], context: context,
                               initiallyLayered: selection?.outfit.requiresLayer() == true) { ids, layering, draft in
                occasion = draft.occasion ?? occasion
                conditions = draft.conditions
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
                                    selected: Binding(get: { occasion }, set: { updated in
                                        guard updated != occasion else { return }
                                        occasion = updated
                                        changeOccasion()
                                    }), proposed: [])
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
                applyConditions(updated)
            }, conditions: conditions)
        }
        .sheet(isPresented: $showingAlternatives, onDismiss: dismissComparisonPreview) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        WearHeader(title: guidedOnly ? "Un alt fel de a o purta." : "Alegerea ta.",
                                   detail: "Ținuta de acum rămâne neschimbată până alegi alta.",
                                   eyebrow: guidedOnly ? "Fashion Intelligence" : "The Daily Edit")
                        if let current = selection {
                            VStack(alignment: .leading, spacing: 12) {
                                WearEyebrow(text: "Ținuta actuală")
                                WearOutfitBoard(garments: current.outfit.garments(in: store.garments),
                                               occasion: current.outfit.occasion.title, keptIDs: current.keptIDs,
                                               layering: current.outfit.layering, compact: true)
                                if !current.keptIDs.isEmpty {
                                    Label("\(current.keptIDs.count) piese păstrate", systemImage: "lock")
                                        .font(.footnote.weight(.medium)).foregroundStyle(WearStyle.secondary)
                                }
                                Button("Păstrează ținuta") { showingAlternatives = false }
                                    .buttonStyle(WearButton(primary: false))
                            }
                            .wearEditorialCard()
                            .accessibilityIdentifier("today-comparison-current")
                        }
                        if FashionFeatures.pfieEnabled, FashionFeatures.guidedFashionAlternativesEnabled,
                           let selection, UnifiedRuntime.enabled || selection.outfit.layering == nil {
                            Button("Caută alternative stilizate", systemImage: "sparkle.magnifyingglass") { loadGuidedPreview() }
                                .buttonStyle(WearButton(primary: false))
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
                                if !preview.findings.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("De verificat la ținuta actuală").font(.subheadline.weight(.semibold))
                                        ForEach(Array(preview.findings.prefix(3)), id: \.id) { finding in
                                            Text(finding.localizedExplanation).font(.footnote)
                                        }
                                    }
                                    .accessibilityIdentifier("today-guided-findings")
                                }
                            }
                        }
                        if pendingAction?.previewOnly == true {
                            ProgressView("Căutăm alte combinații…")
                                .accessibilityIdentifier("today-comparison-loading")
                        } else if !guidedOnly && comparisonAlternatives.isEmpty {
                            Text(comparisonIssue ?? "Nu mai sunt alte variante pentru selecția actuală.")
                                .foregroundStyle(WearStyle.secondary)
                        }
                        ForEach(guidedOnly ? [] : comparisonAlternatives) { candidate in
                            Button {
                                selectComparisonOutfit(candidate.outfit)
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    WearEyebrow(text: candidate.limited ? "Potrivire limitată" : "Alternativă din dulap")
                                    WearOutfitBoard(garments: candidate.outfit.garments(in: store.garments),
                                                   occasion: candidate.outfit.occasion.title, keptIDs: selection?.keptIDs ?? [],
                                                   layering: candidate.outfit.layering, compact: true)
                                    comparisonChanges(candidate.outfit)
                                    ForEach(Array(candidate.reasons.enumerated()), id: \.offset) { _, reason in
                                        Text(reason.title).font(.footnote).foregroundStyle(WearStyle.secondary)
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
                            .wearEditorialCard()
                            .accessibilityIdentifier("today-choose-alternative")
                        }
                        if let preview = currentGuidedPreview {
                            ForEach(preview.alternatives) { proposal in
                                Button {
                                    guard currentGuidedPreview?.alternatives.contains(proposal) == true else { return }
                                    selectComparisonOutfit(proposal.outfit)
                                } label: {
                                    VStack(alignment: .leading, spacing: 12) {
                                        WearEyebrow(text: "Propunere stilizată")
                                        WearOutfitBoard(garments: proposal.outfit.garments(in: store.garments),
                                                       occasion: proposal.outfit.occasion.title, keptIDs: selection?.keptIDs ?? [],
                                                       layering: proposal.outfit.layering, compact: true)
                                        comparisonChanges(proposal.outfit)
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
                                .wearEditorialCard()
                                .accessibilityIdentifier("today-choose-guided-alternative")
                            }
                        }
                    }
                    .padding(WearStyle.gutter)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
                .background(WearStyle.canvas)
                .navigationTitle(guidedOnly ? "Alternative stilizate" : "Combinații")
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
        guidedOnly = false
        comparisonIssue = nil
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
        guard let original = selection, UnifiedRuntime.enabled || original.outfit.layering == nil else { return }
        clearGuidedPreview()
        let recommender = store.recommender
        let conditions = context
        let shown = Set(comparisonAlternatives.map { $0.outfit.pieces })
        let feedback = store.tasteHistory.enabled
            ? store.tasteHistory.contextFeedback(for: original.outfit, in: conditions)?.reason : nil
        let request = RecommendationRequest(context: conditions, requiredIDs: original.keptIDs,
                                            avoiding: store.recent, shown: shown, limit: 3, mode: .styleItem,
                                            currentOutfitFeedback: feedback, wearStyleReference: original.outfit)
        guidedTask = Task {
            let review = await recommender.guidedReview(for: original, request: request)
            guard !Task.isCancelled else { return }
            guidedTask = nil
            guard showingAlternatives, selection == original, conditions == context,
                  recommender.revision == store.recommendationRevision else { return }
            guidedPreview = .init(selection: original, context: conditions, revision: recommender.revision,
                                  alternatives: review.alternatives, findings: review.findings)
        }
    }

    private func guidedSourceLabel(_ source: GuidedFashionAlternative.Source) -> String {
        switch source {
        case .construction: "Combinație din dulap"
        case .gemini: "Gemini · validare locală"
        case .recipe(_, let title): title.map { "Formulă · \($0)" } ?? "Formulă de ținută"
        case .refinement: "Ajustare pentru condițiile alese"
        case .stylingAction: "Sugestie de purtare"
        }
    }

    private func selectComparisonOutfit(_ proposed: Outfit) {
        var outfit = proposed
        if let previous = selection?.outfit { outfit.retainWearStyles(from: previous) }
        guard outfit.isComplete(in: store.garments) else { return }
        let kept = selection?.keptIDs ?? []
        guard kept.isSubset(of: outfit.pieces) else { return }
        selection = OutfitSelection(outfit: outfit, keptIDs: kept)
        generatedSelection = nil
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
                if let runStatus, pendingRequest == nil {
                    Label(runStatus.title, systemImage: runStatus.rulesAvailable ? "sparkle" : "exclamationmark.circle")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(runStatus.rulesAvailable ? WearStyle.secondary : WearStyle.warning)
                        .accessibilityIdentifier("today-engine-status")
                }
                if selection == nil && pendingRequest == nil {
                    setupCard
                } else {
                    if let visibleSelection = selection {
                        if let issue = selectionIssue {
                            Label(issue.title, systemImage: "exclamationmark.circle")
                                .foregroundStyle(WearStyle.warning)
                                .wearEditorialCard()
                                .accessibilityIdentifier("today-context-conflict")
                        }
                        if let calendarLook, calendarLook.selection.outfit == visibleSelection.outfit {
                            Label(occasion == .office ? "Din planul de birou" : "Din calendar", systemImage: "calendar")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(WearStyle.secondary)
                        }
                        OutfitEditor(selection: editorBinding(for: visibleSelection, id: editorID),
                                     choosingWithAI: $choosingWithAI, context: context, comparison: $comparison,
                                     editorialBoard: true,
                                     onCompare: canCompare ? { openComparison(guided: false) } : nil,
                                     onGuided: canGuide ? { openComparison(guided: true) } : nil)
                            .id(editorID)
                            .disabled(pendingRequest != nil)
                    }
                }
                if let message, selection != nil {
                    Label(message, systemImage: "info.circle")
                        .foregroundStyle(WearStyle.secondary)
                        .wearEditorialCard()
                        .accessibilityIdentifier("today-message")
                }
                if let gap = store.contextualWardrobeGap, gap.context == context, pendingRequest == nil {
                    Button("Vezi ce lipsește din dulap", systemImage: "hanger") { showingWardrobeGap = true }
                        .buttonStyle(WearButton(primary: false))
                        .accessibilityIdentifier("today-wardrobe-gap")
                }
                if UnifiedRuntime.enabled {
                    Button("Compune ținuta ta", systemImage: "plus.circle") { showingPersonalOutfits = true }
                        .buttonStyle(WearButton(primary: false))
                        .accessibilityIdentifier("today-personal-outfits")
                }
                if let tomorrow = store.plannedLook(on: date.adding(1)) {
                    tomorrowCard(tomorrow)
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

    private func tomorrowCard(_ look: PlannedLook) -> some View {
        let blockers = store.careBlockedGarments(in: look.selection.outfit)
        let complete = look.selection.outfit.isComplete(in: store.garments)
        return VStack(alignment: .leading, spacing: 10) {
            WearEyebrow(text: "The Weekly Edit")
            Text("Pregătire pentru mâine").font(WearStyle.title).accessibilityAddTraits(.isHeader)
            if blockers.isEmpty {
                Text(complete ? "Ținuta este planificată și piesele sunt disponibile." : "Ținuta planificată necesită ajustare.")
                    .font(.footnote).foregroundStyle(complete ? WearStyle.secondary : WearStyle.warning)
            } else {
                ForEach(blockers) { garment in
                    Label(garment.title + " · " + garment.availabilityTitle(), systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(WearStyle.warning)
                }
            }
            Button(complete ? "Vezi planul" : "Ajustează planul", systemImage: "calendar") { openPlan(look.day) }
                .buttonStyle(WearButton(primary: false))
                .accessibilityIdentifier("today-tomorrow-plan")
        }
        .wearEditorialCard()
    }

    private var canCompare: Bool {
        guard let current = selection else { return false }
        return !comparisonAlternatives.isEmpty || !current.outfit.pieces.isSubset(of: current.keptIDs)
    }

    private var canGuide: Bool {
        FashionFeatures.pfieEnabled && FashionFeatures.guidedFashionAlternativesEnabled
            && selection != nil && (UnifiedRuntime.enabled || selection?.outfit.layering == nil)
    }

    private func openComparison(guided: Bool) {
        guard pendingRequest == nil, !choosingWithAI, let current = selection else { return }
        guidedOnly = guided
        comparisonIssue = nil
        showingAlternatives = true
        if guided {
            loadGuidedPreview()
        } else if comparisonAlternatives.isEmpty {
            suggest(SuggestionAction(kept: current.keptIDs, preserveOnFailure: true,
                                     intentionalLayering: current.outfit.requiresLayer(), previewOnly: true))
        }
    }

    private func comparisonChanges(_ proposed: Outfit) -> some View {
        let old = selection?.outfit.pieces ?? []
        let added = proposed.garments(in: store.garments).filter { !old.contains($0.id) }
        let removed = store.garments.filter { old.contains($0.id) && !proposed.pieces.contains($0.id) }
        return VStack(alignment: .leading, spacing: 4) {
            if !added.isEmpty {
                Label("Adaugă: " + added.map(\.title).joined(separator: ", "), systemImage: "plus.circle")
            }
            if !removed.isEmpty {
                Label("Înlocuiește: " + removed.map(\.title).joined(separator: ", "), systemImage: "minus.circle")
            }
        }
        .font(.footnote)
        .foregroundStyle(WearStyle.secondary)
    }

    private func applyConditions(_ updated: FashionConditions) {
        guard updated != conditions else { return }
        conditions = updated
        alternatives = []
        suggest(SuggestionAction(kept: selection?.keptIDs ?? [], preserveOnFailure: selection != nil,
                                 intentionalLayering: selection?.outfit.requiresLayer() == true))
    }

    private var outfitOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { occasionPicker; conditionsChip; directionChip }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { occasionPicker; conditionsChip }
                    directionChip
                }
                VStack(alignment: .leading, spacing: 8) { occasionPicker; conditionsChip; directionChip }
            }
            anchorButton
                .foregroundStyle(WearStyle.editorialAccent)
        }
        .disabled(choosingWithAI || pendingRequest != nil)
    }

    @ViewBuilder private var directionChip: some View {
        if FashionFeatures.pfieEnabled {
            Menu {
                Button("Automat") {
                    var updated = conditions
                    updated.styleDirection = nil
                    applyConditions(updated)
                }
                ForEach(FashionStyle.allCases) { style in
                    Button {
                        var updated = conditions
                        updated.styleDirection = style
                        applyConditions(updated)
                    } label: {
                        if conditions.styleDirection == style {
                            Label(style.title, systemImage: "checkmark")
                        } else { Text(style.title) }
                    }
                }
            } label: {
                WearChipLabel(title: conditions.styleDirection?.title ?? "Stil", symbol: "sparkles",
                              selected: conditions.styleDirection != nil)
            }
            .accessibilityLabel("Direcție stilistică, " + (conditions.styleDirection?.title ?? "Automat"))
            .accessibilityIdentifier("today-style-direction")
        }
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
            generatedSelection = nil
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
        generatedSelection = nil
        let saved = store.savedLook(occasion, on: date)
        selection = saved?.selection
        if UnifiedRuntime.enabled, let savedContext = saved?.conditions ?? calendarLook?.conditions {
            conditions = savedContext
        }
        if let issue = selectionIssue, let selection, saved?.personalOutfitID == nil, !store.isWearing(selection, on: date) {
            suggest(SuggestionAction(kept: selection.keptIDs, preserveOnFailure: true,
                                     intentionalLayering: selection.outfit.requiresLayer()))
            store.recordWardrobeGap(issue, in: context, keeping: selection.keptIDs)
            return
        }
        if selection == nil {
            let available = Set(store.availableGarments.map(\.id))
            let preferred = calendarLook?.selection.outfit.pieces.intersection(available) ?? []
            let kept = calendarLook?.selection.keptIDs ?? []
            suggest(SuggestionAction(kept: kept, preferred: preferred))
        } else {
            store.recordWardrobeGap(nil, in: context, keeping: [])
        }
    }

    private func changeOccasion() {
        guard let pinned = selection?.keptIDs, !pinned.isEmpty else {
            reset()
            return
        }
        suggest(SuggestionAction(kept: pinned, preserveOnFailure: true,
                                 intentionalLayering: selection?.outfit.requiresLayer() == true))
    }

    private func anchor(_ garment: Garment) {
        suggest(SuggestionAction(kept: (selection?.keptIDs ?? []).union([garment.id]), preserveOnFailure: true,
                                 intentionalLayering: selection?.outfit.requiresLayer() == true))
    }

    private func suggest(_ action: SuggestionAction) {
        pendingRequest?.cancel()
        if store.storageUnavailable {
            pendingRequest = nil
            pendingAction = nil
            runStatus = nil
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
            if !action.previewOnly { runStatus = result.unifiedStatus }
            let available = result.candidates.filter {
                action.kept.isSubset(of: $0.outfit.pieces) && $0.outfit.isComplete(in: store.garments)
            }
            if let outfit = available.first?.outfit {
                alternatives = available
                if !action.previewOnly {
                    store.recordWardrobeGap(nil, in: request.context, keeping: [])
                    selection = OutfitSelection(outfit: outfit, keptIDs: action.kept)
                    generatedSelection = selection
                    comparison = nil
                    editorID = UUID()
                }
            } else {
                if UnifiedRuntime.enabled, !action.previewOnly, let current = selection,
                   current == generatedSelection, selectionIssue != nil, current.keptIDs.isEmpty,
                   !store.isWearing(current, on: date) {
                    selection = nil
                    generatedSelection = nil
                }
                if !action.preserveOnFailure { selection = nil }
                let issue = result.issue?.title ?? "Piesele disponibile nu formează o ținută completă."
                if action.previewOnly { comparisonIssue = issue }
                else {
                    store.recordWardrobeGap(result.issue, in: request.context, keeping: action.kept)
                    message = issue
                }
            }
        }
    }
}

private struct StyleBuilderPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let garments: [Garment]
    let existingLocks: Set<UUID>
    let onBuild: (Set<UUID>, Bool, RecommendationContext) -> Void
    @State private var selected: Set<UUID>
    @State private var layering: Bool
    @State private var draft: RecommendationContext
    @State private var query = ""
    @State private var showingContext = false

    init(garments: [Garment], existingLocks: Set<UUID>, context: RecommendationContext,
         initiallyLayered: Bool, onBuild: @escaping (Set<UUID>, Bool, RecommendationContext) -> Void) {
        self.garments = garments
        self.existingLocks = existingLocks
        self.onBuild = onBuild
        _selected = State(initialValue: existingLocks)
        _layering = State(initialValue: initiallyLayered)
        _draft = State(initialValue: context)
    }

    private var matches: [Garment] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return garments.filter { $0.fashionRole != .unknown && $0.matchesSearch(terms) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        WearHeader(title: "Pornește de la tine.", detail: "Alege piesele pe care vrei să le porți. Restul îl găsim în dulap.", eyebrow: "Style Builder")
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ce vrei să obții?").font(WearStyle.title)
                            Toggle("Creează o ținută în straturi", isOn: $layering)
                                .tint(WearStyle.editorialAccent)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("style-builder-layering")
                            Text(layering ? "Construim ordinea straturilor, păstrând selecția ta." : "Completăm o ținută din piesele pe care le alegi.")
                                .font(.footnote).foregroundStyle(WearStyle.secondary)
                        }
                        .wearEditorialCard()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Context").font(WearStyle.title)
                            Picker("Ocazie", selection: Binding(get: { draft.occasion ?? .office }, set: { draft.occasion = $0 })) {
                                ForEach(Occasion.allCases) { Text($0.title).tag($0) }
                            }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("style-builder-occasion")
                            Button {
                                showingContext = true
                            } label: {
                                WearToolRow(title: "Vreme și stil", detail: [draft.season?.title ?? "Toate sezoanele", draft.conditions.styleDirection?.title ?? "Automat"].joined(separator: " · "), symbol: "slider.horizontal.3")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("style-builder-context")
                        }
                        .wearEditorialCard()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Din dulapul tău").font(WearStyle.title).accessibilityAddTraits(.isHeader)
                            Text("\(selected.count) piese selectate · vor rămâne în toate propunerile.")
                                .font(.footnote).foregroundStyle(WearStyle.secondary)
                                .accessibilityIdentifier("style-builder-selected-count")
                            if matches.isEmpty {
                                ContentUnavailableView("Nicio piesă găsită", systemImage: "hanger", description: Text("Încearcă altă căutare."))
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 14) {
                                ForEach(matches) { garment in
                                    let kept = selected.contains(garment.id)
                                    let locked = existingLocks.contains(garment.id)
                                    Button {
                                        if selected.remove(garment.id) == nil { selected.insert(garment.id) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            GarmentPhoto(garment: garment)
                                                .frame(height: 148)
                                                .frame(maxWidth: .infinity)
                                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                                .overlay(alignment: .topTrailing) {
                                                    Image(systemName: locked ? "lock.fill" : (kept ? "checkmark.circle.fill" : "circle"))
                                                        .foregroundStyle(WearStyle.editorialAccent)
                                                        .padding(9)
                                                        .background(WearStyle.surface, in: Circle())
                                                        .padding(7)
                                                        .accessibilityHidden(true)
                                                }
                                                .overlay {
                                                    RoundedRectangle(cornerRadius: 14)
                                                        .strokeBorder(kept ? WearStyle.editorialAccent : WearStyle.border, lineWidth: kept ? 2 : 1)
                                                }
                                            Text(garment.title).font(.subheadline.weight(.semibold))
                                            Text(locked ? "Deja păstrată" : garment.category.title)
                                                .font(.caption).foregroundStyle(WearStyle.secondary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(locked)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityAddTraits(kept ? .isSelected : [])
                                    .accessibilityIdentifier("style-builder-garment-\(garment.id.uuidString)")
                                }
                            }
                        }
                    }
                    .padding(WearStyle.gutter)
                    .frame(maxWidth: 600).frame(maxWidth: .infinity)
                }
                WearActionBar {
                    Button("Creează ținuta", systemImage: "sparkles") {
                        onBuild(selected, layering, draft)
                        dismiss()
                    }
                    .buttonStyle(WearButton())
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("style-builder-generate")
                }
            }
            .searchable(text: $query, prompt: Text("Caută în dulap"))
            .background(WearStyle.canvas)
            .foregroundStyle(WearStyle.ink)
            .navigationTitle("Pornește de la piese")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Anulează") { dismiss() } } }
            .sheet(isPresented: $showingContext) {
                FashionConditionsSheet(day: draft.day, onApply: { draft.conditions = $0 }, conditions: draft.conditions)
            }
        }
        .tint(WearStyle.editorialAccent)
    }
}

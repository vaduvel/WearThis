import Accessibility
import SwiftUI

struct OutfitEditor: View {
    @Binding var selection: OutfitSelection
    @Binding var choosingWithAI: Bool
    var avoiding: [Outfit] = []
    var context: RecommendationContext?
    var comparison: Binding<Outfit?>?
    var editorialBoard = false
    var allowsFavorite = true
    var onCompare: (() -> Void)? = nil
    var onGuided: (() -> Void)? = nil

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lockFeedback = 0
    @State private var showingPieces = false
    @State private var showingAllReasons = false
    @State private var showingQuickAdjustments = false
    @State private var afterQuickSheet: QuickSheetDestination?

    private enum QuickSheetDestination {
        case replacement(Garment)
        case locks
    }
    @State private var showingCanvasHelp = false
    @State private var choosingLocks = false
    @State private var draftLocks: Set<UUID> = []
    @State private var replacing: Garment?
    @State private var enhancedReplacement: UUID?
    @State private var editingWearStyle: Garment?
    @State private var lockedAction: Garment?
    @State private var message: String?
    @State private var previous: OutfitSelection?
    @State private var previousComparison: Outfit?
    @State private var shown: Set<Set<UUID>> = []
    @State private var exhausted = false
    @State private var regeneration: Task<Void, Never>?

    private var currentGarments: [Garment] { selection.outfit.garments(in: store.garments) }

    private var everythingKept: Bool {
        selection.outfit.pieces.isSubset(of: selection.keptIDs)
    }

    var body: some View {
        let reasons = context.map {
            store.recommender.explain(selection.outfit, context: $0, keeping: selection.keptIDs)
        } ?? []
        let needsReview = UnifiedRuntime.enabled && reasons.contains(.limitedMatch)
        VStack(alignment: .leading, spacing: 16) {
            if editorialBoard {
                WearOutfitBoard(garments: currentGarments, occasion: selection.outfit.occasion.title,
                                keptIDs: selection.keptIDs, layering: selection.outfit.layering, onTap: { garment in
                    if selection.keptIDs.contains(garment.id) {
                        lockedAction = garment
                    } else {
                        replacing = garment
                    }
                }, onToggleLock: toggleLock)
                .disabled(choosingWithAI || regeneration != nil)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        WearEyebrow(text: needsReview ? "Condiții de verificat" : "Aleasă pentru tine")
                        Text(needsReview ? "Variantă cu compromis" : editorialTitle)
                            .font(WearStyle.title)
                            .foregroundStyle(WearStyle.ink)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 4)
                    if allowsFavorite { OutfitFavoriteToggle(outfit: selection.outfit, compact: true) }
                    WearCircleAction(symbol: "questionmark", label: "Cum ajustezi ținuta") {
                        showingCanvasHelp = true
                    }
                }
            } else {
                garmentGrid
            }
            if let layering = selection.outfit.layering { layerOrder(layering) }
            if editorialBoard { outfitAlternatives }
            stylingInstructions
            if !reasons.isEmpty {
                reasonSummary(reasons)
            }
            if let context, FashionFeatures.pfieEnabled {
                OutfitFeedback(outfit: selection.outfit, context: context)
            }
            if !editorialBoard { outfitAlternatives }
            if allowsFavorite && !editorialBoard { OutfitFavoriteToggle(outfit: selection.outfit) }
            Text(store.wearSummary(for: selection.outfit).detail)
                .font(.caption)
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("outfit-wear-summary")
            if editorialBoard {
                Button {
                    showingPieces.toggle()
                } label: {
                    Label(showingPieces ? "Ascunde piesele" : "Vezi toate piesele", systemImage: "square.grid.2x2")
                }
                .buttonStyle(WearButton(primary: false))
                .accessibilityValue(showingPieces ? "Deschis" : "Închis")
                .accessibilityIdentifier("outfit-adjust")
                if showingPieces { garmentGrid }
            }
        }
        .confirmationDialog("Piesa este păstrată", isPresented: Binding(
            get: { lockedAction != nil },
            set: { if !$0 { lockedAction = nil } }
        ), titleVisibility: .visible, presenting: lockedAction) { garment in
            Button("Eliberează piesa") { toggleLock(garment) }
            Button("Anulează", role: .cancel) {}
        } message: { garment in
            Text(garment.title)
        }
        .sheet(item: $replacing, onDismiss: { enhancedReplacement = nil }) { current in
            GarmentChoiceSheet(
                title: "Schimbă piesa",
                garments: store.recommender.replacements(for: current.id, in: selection, context: context),
                emptyMessage: "Adaugă o altă piesă din această categorie în Dulap.",
                preferredSeason: context?.season, enhancedPick: enhancedReplacement
            ) { replacement in
                guard store.recommender.replacements(for: current.id, in: selection, context: context)
                    .contains(where: { $0.id == replacement.id }) else {
                    message = "Piesa aleasă nu se mai potrivește ținutei. Celelalte piese au rămas neschimbate."
                    return
                }
                var updated = selection
                updated.replace(current.id, with: replacement.id)
                change(to: updated.outfit, manual: true)
            }
            .task(id: current.id) {
                let original = selection
                let engine = store.recommender
                let id = await engine.recommendReplacement(for: current.id, in: original, context: context)
                guard !Task.isCancelled, original == selection, engine.revision == store.recommendationRevision else { return }
                enhancedReplacement = id
            }
        }
        .sheet(item: $editingWearStyle) { garment in
            WearStyleEditor(garment: garment,
                role: selection.outfit.layering?.first(where: { $0.garmentID == garment.id })?.role ?? garment.fashionRole,
                initial: selection.outfit.activeWearStyles[garment.id] ?? .init()) { value in
                guard selection.outfit.pieces.contains(garment.id) else { return }
                var outfit = selection.outfit
                outfit.setWearStyle(value, for: garment.id)
                change(to: outfit, manual: true, preserveStyles: false)
            }
        }
        .sheet(isPresented: $choosingLocks) { lockPicker }
        .sheet(isPresented: $showingQuickAdjustments, onDismiss: openQuickDestination) {
            quickAdjustmentSheet
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .alert("Ajustează ținuta", isPresented: $showingCanvasHelp) {
            Button("Am înțeles", role: .cancel) {}
        } message: {
            Text("Atinge o piesă pentru a o înlocui. Ține apăsat pentru a o păstra sau elibera. Poți folosi și Ajustări rapide.")
        }
        .sensoryFeedback(.selection, trigger: lockFeedback) { _, _ in !reduceMotion }
        .onDisappear { regeneration?.cancel(); regeneration = nil }
        .onChange(of: context) { _, _ in
            regeneration?.cancel()
            regeneration = nil
            shown = []
            exhausted = false
            message = nil
        }
    }

    private var stylingInstructions: some View {
        DisclosureGroup {
            Text("Alege cum porți fiecare piesă. Instrucțiunile sunt salvate împreună cu ținuta.")
                .font(.footnote).foregroundStyle(WearStyle.secondary)
                .padding(.vertical, 6)
            ForEach(currentGarments.filter { ($0.fashionRole != .accessory && $0.fashionRole != .footwear && $0.fashionRole != .unknown) || $0.fashionSubtype == .scarf }) { garment in
                Button {
                    editingWearStyle = garment
                } label: {
                    HStack {
                        GarmentPhoto(garment: garment).frame(width: 48, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(garment.title).font(.subheadline.weight(.medium))
                            Text(wearStyleSummary(selection.outfit.activeWearStyles[garment.id]))
                                .font(.caption).foregroundStyle(WearStyle.secondary)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mod de purtare: " + garment.title)
                .accessibilityIdentifier("wear-style-" + garment.id.uuidString)
            }
            Text("Fotografia piesei nu simulează rezultatul pe corp.")
                .font(.caption).foregroundStyle(WearStyle.secondary)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Cum porți piesele").font(WearStyle.title)
                Text(selection.outfit.activeWearStyles.isEmpty ? "Tuck, nasturi, mâneci și talie" : "\(selection.outfit.activeWearStyles.count) piese cu instrucțiuni")
                    .font(.footnote).foregroundStyle(WearStyle.secondary)
            }
            .frame(minHeight: 44, alignment: .leading)
        }
        .wearEditorialCard()
        .disabled(choosingWithAI || regeneration != nil)
        .accessibilityIdentifier("outfit-styling-instructions")
    }

    private func wearStyleSummary(_ style: OutfitWearStyle?) -> String {
        guard let style else { return "Nespecificat" }
        var values: [String] = []
        if let tuck = style.tuck { values.append(tuck.title) }
        if let closure = style.closure { values.append(closure.title) }
        if style.sleevesPushed == true { values.append("Mâneci ridicate") }
        if style.draped == true { values.append("Purtată pe umeri") }
        if style.innerEdgeVisible == true { values.append("Marginea stratului la vedere") }
        if style.scarfLooselyWrapped == true { values.append("Eșarfă înfășurată lejer") }
        if let rolled = style.sleevesRolled { values.append(rolled ? "Mâneci rulate" : "Mâneci nerulate") }
        if let cuffs = style.trouserCuffs { values.append(cuffs ? "Tiv întors" : "Tiv normal") }
        if let belted = style.belted { values.append(belted ? "Cu centură" : "Fără centură") }
        return values.isEmpty ? "Nespecificat" : values.joined(separator: " · ")
    }

    private func isCaution(_ reason: FashionReason) -> Bool {
        switch reason {
        case .stylingCompromise, .includesOtherSeason, .unknownWeatherAttributes, .unknownDressCodeAttributes,
             .missingColdLayer, .limitedMatch, .missingRainLayer:
            return true
        default:
            return false
        }
    }

    private func reasonSummary(_ reasons: [FashionReason]) -> some View {
        let cautions = reasons.filter { isCaution($0) }
        let positives = reasons.filter { !isCaution($0) }
        let visible = editorialBoard && !showingAllReasons
            ? cautions + Array(positives.prefix(2)) : reasons
        return VStack(alignment: .leading, spacing: 8) {
            Text("De ce această ținută?").font(WearStyle.title).accessibilityAddTraits(.isHeader)
            ForEach(Array(visible.enumerated()), id: \.offset) { _, reason in
                Label(editorialBoard ? editorialReason(reason) : reason.title,
                      systemImage: isCaution(reason) ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(isCaution(reason) ? WearStyle.warning : WearStyle.secondary)
            }
            if editorialBoard && positives.count > 2 {
                Button(showingAllReasons ? "Arată mai puțin" : "De ce această ținută?") {
                    showingAllReasons.toggle()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(minHeight: 44)
                .accessibilityValue(showingAllReasons ? "Extins" : "Restrâns")
                .accessibilityIdentifier("outfit-reasons-expand")
            }
        }
        .wearEditorialCard()
        .accessibilityIdentifier("outfit-reasons")
    }

    private var editorialTitle: String {
        let colors = Set(currentGarments.map(\.color).filter { $0 != .other })
        let hasLayer = currentGarments.contains { $0.fashionRole == .outerwear || $0.fashionRole == .midLayer }
        if colors.count == 1, let color = colors.first {
            return "Accente de " + color.title.lowercased()
        }
        if colors.count >= 2 && colors.allSatisfy(\.isNeutral) {
            return "Echilibru în nuanțe neutre"
        }
        if hasLayer { return "Ținută în straturi" }
        return "O combinație pentru " + selection.outfit.occasion.title.lowercased()
    }

    private func editorialReason(_ reason: FashionReason) -> String {
        // Only elaborate a reason already returned by PFIE, using stored attributes.
        switch reason {
        case .coordinatedColors:
            let colors = GarmentColor.allCases.filter { color in
                color != .other && currentGarments.contains { $0.color == color }
            }
            if colors.count >= 2 {
                return "Paleta de " + colors.prefix(3).map { $0.title.lowercased() }.joined(separator: ", ")
                    + " creează o combinație coerentă."
            }
        case .addedLayer:
            if let layer = currentGarments.first(where: { $0.fashionRole == .outerwear || $0.fashionRole == .midLayer }) {
                return "Include " + layer.title.lowercased() + " ca strat suplimentar."
            }
        case .seasonal(let season):
            return "Piesele se potrivesc sezonului selectat: " + season.title.lowercased() + "."
        default: break
        }
        return reason.title
    }

    private var quickAdjustments: some View {
        Button {
            showingQuickAdjustments = true
        } label: {
            if regeneration != nil {
                ProgressView().accessibilityLabel("Căutăm altă combinație")
                    .frame(minHeight: 44)
            } else {
                Label("Ajustează", systemImage: "slider.horizontal.3")
            }
        }
        .buttonStyle(WearButton(primary: false))
        .disabled(choosingWithAI || regeneration != nil)
        .accessibilityIdentifier("outfit-quick-adjustments")
    }

    private var quickAdjustmentSheet: some View {
        let shoes = currentGarments.first { $0.fashionRole == .footwear }
        let trousers = currentGarments.first { $0.category == .trousers }
        let bottom = currentGarments.first { $0.fashionRole == .bottom }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    WearHeader(title: "Adaptează ținuta", detail: "Schimbă direcția, păstrează ce îți place.", eyebrow: "The Daily Edit")
                    ForEach(OutfitRefinement.allCases) { intent in
                        adjustmentRow(intent.title, symbol: intent.symbol) {
                            showingQuickAdjustments = false
                            refine(intent)
                        }
                        .disabled(everythingKept)
                        .accessibilityIdentifier("outfit-intent-\(intent.rawValue)")
                    }
                    adjustmentRow("Creează straturi potrivite", symbol: "square.3.layers.3d") {
                        showingQuickAdjustments = false
                        createLayers()
                    }
                    .accessibilityIdentifier("outfit-intent-layer")
                    Divider()
                    Text("Alege piesele").font(WearStyle.title)
                    if let shoes {
                        adjustmentRow("Schimbă încălțămintea", symbol: "shoe") {
                            afterQuickSheet = .replacement(shoes)
                            showingQuickAdjustments = false
                        }
                        .disabled(selection.keptIDs.contains(shoes.id))
                        .accessibilityIdentifier("outfit-intent-swap-shoes")
                    }
                    if let bottom {
                        adjustmentRow("Găsește pantaloni sau fustă potrivită", symbol: "arrow.left.arrow.right") {
                            afterQuickSheet = .replacement(bottom)
                            showingQuickAdjustments = false
                        }
                        .disabled(selection.keptIDs.contains(bottom.id))
                        .accessibilityIdentifier("outfit-intent-swap-bottom")
                    }
                    if let trousers {
                        let kept = selection.keptIDs.contains(trousers.id)
                        adjustmentRow(kept ? "Eliberează pantalonii" : "Păstrează pantalonii",
                                      symbol: kept ? "lock.open" : "lock") {
                            keepQuickly(trousers)
                            showingQuickAdjustments = false
                        }
                        .accessibilityIdentifier("outfit-intent-keep-trousers")
                    }
                    adjustmentRow("Alege piesele de păstrat", symbol: "lock") {
                        afterQuickSheet = .locks
                        showingQuickAdjustments = false
                    }
                    .accessibilityIdentifier("outfit-intent-select-pieces")
                }
                .padding(WearStyle.gutter)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(WearStyle.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Închide") { showingQuickAdjustments = false }
                }
            }
        }
    }

    private func openQuickDestination() {
        let destination = afterQuickSheet
        afterQuickSheet = nil
        guard !choosingWithAI, regeneration == nil else { return }
        switch destination {
        case .replacement(let garment):
            guard selection.outfit.pieces.contains(garment.id), !selection.keptIDs.contains(garment.id) else { return }
            replacing = garment
        case .locks:
            draftLocks = selection.keptIDs
            choosingLocks = true
        case nil: break
        }
    }

    private func adjustmentRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(WearStyle.editorialAccent)
                    .frame(width: 40, height: 40)
                    .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(title).font(.body.weight(.medium)).foregroundStyle(WearStyle.ink)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption)
                    .foregroundStyle(WearStyle.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var lockPicker: some View {
        NavigationStack {
            List(currentGarments) { garment in
                let kept = draftLocks.contains(garment.id)
                Button {
                    if draftLocks.remove(garment.id) == nil { draftLocks.insert(garment.id) }
                } label: {
                    HStack {
                        Text(garment.title)
                        Spacer()
                        if kept { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(kept ? .isSelected : [])
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle("Păstrează piesele")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anulează") { choosingLocks = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gata") {
                        choosingLocks = false
                        applyQuickLocks(draftLocks)
                    }
                }
            }
        }
    }

    private func keepQuickly(_ garment: Garment) {
        var kept = selection.keptIDs
        if kept.remove(garment.id) == nil { kept.insert(garment.id) }
        applyQuickLocks(kept)
    }

    private func applyQuickLocks(_ ids: Set<UUID>) {
        guard !choosingWithAI, regeneration == nil else { return }
        let kept = ids.intersection(selection.outfit.pieces)
        guard selection.keptIDs != kept else { return }
        previous = selection
        previousComparison = comparison?.wrappedValue
        selection.keptIDs = kept
        lockFeedback &+= 1
        shown.removeAll()
        exhausted = false
        message = nil
    }

    private func layerOrder(_ layering: [StyleLayering.Placement]) -> some View {
        let garments = Dictionary(uniqueKeysWithValues: currentGarments.map { ($0.id, $0) })
        let items = [FashionRole.top, .onePiece, .midLayer, .outerwear].flatMap { role in
            layering.filter { $0.role == role }.compactMap { garments[$0.garmentID] }
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text("Ordinea straturilor").font(.subheadline.weight(.semibold))
            Text(items.map(\.title).joined(separator: " → "))
                .font(.footnote).foregroundStyle(WearStyle.secondary)
            Text("Din interior spre exterior. Verifică lejeritatea la probă.")
                .font(.caption).foregroundStyle(WearStyle.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("outfit-layer-order")
    }

    private func createLayers() {
        guard regeneration == nil, !choosingWithAI else { return }
        let original = selection
        let base = context ?? RecommendationContext(day: .today, occasion: original.outfit.occasion,
                                                    conditions: .init(allSeasons: true))
        let core = Set(currentGarments.filter {
            let id = $0.id
            let role = original.outfit.layering?.first(where: { $0.garmentID == id })?.role ?? $0.fashionRole
            return role.isCore
        }.map(\.id))
        let required = original.keptIDs.union(core)
        let request = RecommendationRequest(context: base, requiredIDs: required, previous: original.outfit,
                                            avoiding: store.recent + avoiding, limit: 3, mode: .styleItem,
                                            intentionalLayering: true)
        let engine = store.recommender
        message = nil
        regeneration = Task {
            let result = await engine.recommend(request)
            guard !Task.isCancelled else { return }
            regeneration = nil
            guard selection == original, engine.revision == store.recommendationRevision else { return }
            if let next = result.candidates.first?.outfit, next.isComplete(in: store.garments),
               required.isSubset(of: next.pieces) {
                change(to: next, manual: true)
            } else {
                message = result.issue?.title ?? RecommendationIssue.noIntentionalLayering.title
            }
        }
    }

    private func refine(_ intent: OutfitRefinement) {
        guard regeneration == nil, !choosingWithAI, !everythingKept else { return }
        let original = selection
        let base = context ?? RecommendationContext(day: .today, occasion: original.outfit.occasion,
                                                      conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: base, requiredIDs: original.keptIDs,
                                            previous: original.outfit, avoiding: store.recent + avoiding,
                                            limit: 1, mode: .regenerate, refinement: intent,
                                            intentionalLayering: UnifiedRuntime.enabled && original.outfit.requiresLayer())
        let engine = store.recommender
        message = nil
        regeneration = Task {
            let result = await engine.recommend(request)
            guard !Task.isCancelled else { return }
            regeneration = nil
            guard selection == original, engine.revision == store.recommendationRevision else { return }
            if let next = result.candidates.first?.outfit, next.isComplete(in: store.garments),
               original.keptIDs.isSubset(of: next.pieces) {
                change(to: next, manual: true)
            } else {
                let explanation = result.issue?.title ?? RecommendationIssue.noRefinementMatch.title
                message = explanation
                AccessibilityNotification.Announcement(explanation).post()
            }
        }
    }

    private var garmentGrid: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2),
            spacing: 12
        ) {
            ForEach(currentGarments) { item in
                pieceCard(item)
            }
        }
    }

    private var outfitAlternatives: some View {
        let kept = selection.keptIDs.count
        let stackActions = typeSize.isAccessibilitySize || kept > 0 || exhausted
        let layout = stackActions
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        return VStack(alignment: .leading, spacing: 8) {
            if kept > 0 {
                let summary = kept == 1 ? "O piesă păstrată" : "\(kept) piese păstrate"
                Label(summary, systemImage: "lock.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("outfit-kept-summary")
            }
            if let onCompare {
                Button("Compară variantele", systemImage: "rectangle.stack", action: onCompare)
                    .buttonStyle(WearButton(primary: false))
                    .disabled(choosingWithAI || regeneration != nil)
                    .accessibilityIdentifier("today-alternatives")
            }
            layout {
                Button(action: regenerate) {
                    if regeneration != nil {
                        ProgressView().accessibilityLabel("Căutăm altă combinație")
                    } else {
                        Label(regenerationTitle, systemImage: "shuffle")
                    }
                }
                .buttonStyle(WearButton(primary: false))
                .disabled(choosingWithAI || regeneration != nil || everythingKept)
                .accessibilityIdentifier("outfit-regenerate")
                if editorialBoard && FashionFeatures.pfieEnabled {
                    quickAdjustments
                }
                if !UnifiedRuntime.enabled && !editorialBoard && (AppleOutfitChoice.isAvailable || choosingWithAI) {
                    Button {
                        Task { await pickWithAI() }
                    } label: {
                        if choosingWithAI {
                            ProgressView().accessibilityLabel("Apple Intelligence alege ținuta")
                        } else {
                            Label("Alege cu AI", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(WearButton(primary: false))
                    .disabled(choosingWithAI || regeneration != nil || everythingKept)
                }
            }
            if let onGuided {
                Button("Alternative stilizate", systemImage: "sparkle.magnifyingglass", action: onGuided)
                    .buttonStyle(WearButton(primary: false))
                    .disabled(choosingWithAI || regeneration != nil)
                    .accessibilityIdentifier("today-guided-entry")
            }
            if !UnifiedRuntime.enabled && editorialBoard && (AppleOutfitChoice.isAvailable || choosingWithAI) {
                Button {
                    Task { await pickWithAI() }
                } label: {
                    if choosingWithAI {
                        ProgressView().accessibilityLabel("Apple Intelligence alege ținuta")
                    } else {
                        Label("Alege cu Apple Intelligence", systemImage: "sparkles")
                            .font(.footnote.weight(.medium))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(minHeight: 44)
                .disabled(choosingWithAI || regeneration != nil || everythingKept)
            }
            if everythingKept {
                Text("Eliberează o piesă pentru a încerca altă combinație.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("outfit-message")
            }
            if let previous {
                Button {
                    shown.insert(selection.outfit.pieces)
                    selection = previous
                    comparison?.wrappedValue = previousComparison
                    self.previous = nil
                    exhausted = false
                    message = nil
                } label: {
                    Label("Revino la varianta anterioară", systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(choosingWithAI || regeneration != nil || !previous.outfit.isComplete(in: store.garments))
                .accessibilityIdentifier("outfit-undo")
            }
        }
    }

    private func toggleLock(_ garment: Garment) {
        guard !choosingWithAI, regeneration == nil, selection.outfit.pieces.contains(garment.id) else { return }
        selection.toggleKeeping(garment.id)
        lockFeedback &+= 1
        shown.removeAll()
        previous = nil
        exhausted = false
        message = nil
    }

    private func pieceCard(_ garment: Garment) -> some View {
        let kept = selection.keptIDs.contains(garment.id)
        let category = garment.category.outfitCategory
        let slot = currentGarments.filter { $0.category.outfitCategory == category }.count > 1
            ? "\(category.rawValue)-\(garment.id.uuidString)" : category.rawValue
        return VStack(spacing: 0) {
            if kept {
                pieceDetails(garment, kept: true)
                    .accessibilityElement(children: .combine)
            } else {
                Button {
                    replacing = garment
                } label: {
                    pieceDetails(garment, kept: false)
                }
                .buttonStyle(.plain)
                .disabled(choosingWithAI || regeneration != nil)
                .accessibilityLabel("\(garment.title), Schimbă piesa")
                .accessibilityIdentifier("swap-\(slot)")
            }

            Button {
                toggleLock(garment)
            } label: {
                Label(kept ? "Păstrată" : "Păstrează", systemImage: kept ? "lock.fill" : "lock.open")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(kept ? WearStyle.onAccent : WearStyle.accent)
                    .background(kept ? WearStyle.accent : WearStyle.surface)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(WearStyle.border)
                            .frame(height: 1)
                            .accessibilityHidden(true)
                    }
            }
            .buttonStyle(.plain)
            .disabled(choosingWithAI || regeneration != nil)
            .accessibilityLabel(kept ? "Eliberează \(garment.title)" : "Păstrează \(garment.title)")
            .accessibilityAddTraits(kept ? .isSelected : [])
            .accessibilityIdentifier("keep-\(slot)")
        }
        .background(WearStyle.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(kept ? WearStyle.accent : WearStyle.border)
                .allowsHitTesting(false)
        }
    }

    private func pieceDetails(_ garment: Garment, kept: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            GarmentPhoto(garment: garment)
                .aspectRatio(0.9, contentMode: .fit)
            VStack(alignment: .leading, spacing: 4) {
                Text(garment.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WearStyle.ink)
                    .lineLimit(2, reservesSpace: true)
                if kept {
                    Text("Piesă păstrată")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(WearStyle.secondary)
                } else {
                    Label("Schimbă", systemImage: "arrow.left.arrow.right")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(WearStyle.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private var regenerationTitle: String {
        if exhausted { return "Reia combinațiile" }
        return selection.keptIDs.isEmpty ? (editorialBoard ? "Altă ținută" : "Alte combinații") : "Înlocuiește piesele libere"
    }

    private func candidates(for original: OutfitSelection, excluding shown: Set<Set<UUID>>) async -> RecommendationResult? {
        let context = context ?? RecommendationContext(day: .today, occasion: original.outfit.occasion, conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: context, requiredIDs: original.keptIDs, previous: original.outfit,
                                            avoiding: store.recent + avoiding, shown: shown, mode: .regenerate,
                                            intentionalLayering: original.outfit.requiresLayer())
        let engine = store.recommender
        var result = await engine.recommend(request)
        guard !Task.isCancelled, selection == original, engine.revision == store.recommendationRevision else { return nil }
        result.candidates.removeAll {
            !original.keptIDs.isSubset(of: $0.outfit.pieces) || !$0.outfit.isComplete(in: store.garments)
        }
        return result
    }

    private func nextOptions() async -> [Outfit] {
        let original = selection
        let revision = store.recommendationRevision
        if exhausted { shown.removeAll() }
        guard let result = await candidates(for: original, excluding: shown) else { return [] }
        if let issue = result.issue {
            exhausted = issue == .exhausted && !shown.isEmpty
            if issue == .searchLimit && !shown.isEmpty {
                guard let retry = await candidates(for: original, excluding: []),
                      !Task.isCancelled, selection == original, revision == store.recommendationRevision else { return [] }
                exhausted = !retry.candidates.isEmpty
            }
            message = issue.title
        }
        return result.candidates.map(\.outfit)
    }

    private func regenerate() {
        guard regeneration == nil else { return }
        regeneration = Task {
            let next = await nextOptions().first
            guard !Task.isCancelled else { return }
            regeneration = nil
            if let next { change(to: next) }
        }
    }

    private func change(to proposed: Outfit, manual: Bool = false, preserveStyles: Bool = true) {
        var outfit = proposed
        if preserveStyles { outfit.retainWearStyles(from: selection.outfit) }
        guard outfit != selection.outfit, selection.keptIDs.isSubset(of: outfit.pieces),
              outfit.isComplete(in: store.garments) else { return }
        previous = selection
        previousComparison = comparison?.wrappedValue
        if manual {
            let original = previousComparison ?? selection.outfit
            comparison?.wrappedValue = SignatureLook.combination(original) == SignatureLook.combination(outfit) ? nil : original
        } else {
            comparison?.wrappedValue = nil
        }
        shown.insert(Set(selection.outfit.garmentIDs))
        selection.outfit = outfit
        exhausted = false
        message = nil
    }

    private func pickWithAI() async {
        choosingWithAI = true
        let original = selection
        defer { choosingWithAI = false }
        let options = await nextOptions()
        guard !options.isEmpty, selection == original else { return }
        do {
            if let choice = try await AppleOutfitChoice.choose(from: options, wardrobe: store.garments),
               selection == original, choice.isComplete(in: store.garments) {
                change(to: choice)
            }
        } catch {
            if selection == original, options[0].isComplete(in: store.garments) {
                change(to: options[0])
                message = "Am ales o variantă din dulap. Apple Intelligence este indisponibil momentan."
            }
        }
    }
}

struct WearStyleEditor: View {
    let garment: Garment
    let role: FashionRole
    let onSave: (OutfitWearStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: OutfitWearStyle

    init(garment: Garment, role: FashionRole, initial: OutfitWearStyle, onSave: @escaping (OutfitWearStyle) -> Void) {
        self.garment = garment
        self.role = role
        self.onSave = onSave
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(garment.title) {
                    if role == .top {
                        Picker("Talie", selection: $draft.tuck) {
                            Text("Nespecificat").tag(nil as OutfitWearStyle.Tuck?)
                            ForEach(OutfitWearStyle.Tuck.allCases) { Text($0.title).tag(Optional($0)) }
                        }
                    }
                    if role == .top || role == .midLayer || role == .outerwear || role == .onePiece {
                        Picker("Închidere, dacă este posibil", selection: $draft.closure) {
                            Text("Nespecificat").tag(nil as OutfitWearStyle.Closure?)
                            ForEach(OutfitWearStyle.Closure.allCases) { Text($0.title).tag(Optional($0)) }
                        }
                        choice("Mâneci suflecate, dacă există", value: $draft.sleevesRolled)
                        choice("Mâneci ridicate fără rulare", value: $draft.sleevesPushed)
                        if role == .top || role == .midLayer {
                            choice("Marginea stratului la vedere", value: $draft.innerEdgeVisible)
                        }
                        if role == .midLayer || role == .outerwear {
                            choice("Purtată pe umeri", value: $draft.draped)
                        }
                    }
                    if role == .accessory && garment.fashionSubtype == .scarf {
                        choice("Eșarfă înfășurată lejer", value: $draft.scarfLooselyWrapped)
                    }
                    if role == .bottom { choice("Tiv suflecat, dacă este posibil", value: $draft.trouserCuffs) }
                    if role == .bottom || role == .onePiece || role == .outerwear || role == .midLayer { choice("Cu curea", value: $draft.belted) }
                }
                Text("Alege doar acțiunile pe care le poți realiza cu piesa ta. Nicio opțiune nu este obligatorie.")
                    .font(.footnote)
                Button("Șterge instrucțiunile", role: .destructive) { draft = .init() }
            }
            .onChange(of: draft.sleevesRolled) { _, value in
                if value == true { draft.sleevesPushed = false }
            }
            .onChange(of: draft.sleevesPushed) { _, value in
                if value == true { draft.sleevesRolled = false }
            }
            .navigationTitle("Mod de purtare")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Anulează") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Aplică") { onSave(draft); dismiss() }.accessibilityIdentifier("wear-style-apply")
                }
            }
        }
    }

    private func choice(_ label: String, value: Binding<Bool?>) -> some View {
        Picker(label, selection: value) {
            Text("Nespecificat").tag(nil as Bool?)
            Text("Da").tag(Optional(true))
            Text("Nu").tag(Optional(false))
        }
    }
}

struct OutfitWearControl: View {
    let selection: OutfitSelection
    let day: CalendarDay
    let choosingWithAI: Bool
    let onConfirm: () throws -> Void

    @Environment(WardrobeStore.self) private var store
    @State private var message: String?
    @State private var editingJournal: WearJournalEntry?

    private static let savedTitle = "Purtare salvată în istoric"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.isWearing(selection, on: day) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { savedStatus; Spacer(minLength: 4); undoButton }
                    VStack(alignment: .leading, spacing: 4) { savedStatus; undoButton }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 16))
            } else {
                Button("Port ținuta", systemImage: "checkmark", action: confirmWear)
                    .buttonStyle(WearButton())
                    .disabled(choosingWithAI)
                    .accessibilityIdentifier("wear-today")
            }
            if let record = store.wearHistory.first(where: { $0.day == day && $0.outfit.pieces == selection.outfit.pieces }) {
                Button("Adaugă o amintire", systemImage: "photo.badge.plus") {
                    editingJournal = store.wearJournalDraft(for: record)
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("wear-today-journal")
            }
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("wear-action-message")
            }
        }
        .onChange(of: selection.outfit) { _, _ in message = nil }
        .sheet(item: $editingJournal) { WearJournalEditor(entry: $0) }
    }

    private var savedStatus: some View {
        Label(Self.savedTitle, systemImage: "checkmark.circle")
            .font(.footnote.weight(.medium))
            .foregroundStyle(WearStyle.ink)
            .accessibilityIdentifier("wear-confirmed")
    }

    private var undoButton: some View {
        Button(action: undoWear) {
            Text("Anulează")
                .font(.footnote.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(WearStyle.editorialAccent)
        .accessibilityLabel("Anulează purtarea de azi")
        .accessibilityIdentifier("undo-wear-today")
    }

    private func confirmWear() {
        do {
            try onConfirm()
            message = nil
            AccessibilityNotification.Announcement(Self.savedTitle).post()
        } catch WardrobeStore.SelectionError.contextual(let issue) {
            message = issue.title
        } catch {
            message = "Alegerea nu a putut fi salvată. Încearcă din nou."
        }
    }

    private func undoWear() {
        do {
            try store.undoWear(selection.outfit, on: day)
            message = nil
            AccessibilityNotification.Announcement("Purtare anulată").post()
        } catch {
            message = "Purtarea nu a putut fi anulată. Încearcă din nou."
        }
    }
}

struct GarmentChoiceSheet: View {
    let title: String
    let garments: [Garment]
    let emptyMessage: String
    var preferredSeason: WearSeason? = nil
    var enhancedPick: UUID? = nil
    let onPick: (Garment) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var pendingSeasonOverride: Garment?

    private var matches: [Garment] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        var picked = garments.filter { $0.matchesSearch(terms) }
        if let index = picked.firstIndex(where: { $0.id == enhancedPick }), index > 0 {
            picked.insert(picked.remove(at: index), at: 0)
        }
        return picked
    }

    var body: some View {
        let results = matches

        NavigationStack {
            List {
                if garments.isEmpty {
                    Text(emptyMessage).foregroundStyle(WearStyle.secondary)
                } else if results.isEmpty {
                    Text("Nicio piesă găsită. Încearcă alt termen.")
                        .foregroundStyle(WearStyle.secondary)
                }
                if let season = preferredSeason, !results.isEmpty {
                    let groups = SeasonalReplacementChoices(results, season: season)
                    let suitable = groups.suitable
                    let outside = groups.otherSeason
                    if !suitable.isEmpty {
                        Section("Potrivite pentru " + season.title.lowercased()) {
                            ForEach(suitable) { garment in choiceRow(garment, outsideSeason: false) }
                        }
                    } else {
                        Text("Nu ai alte piese potrivite sezonului selectat.")
                            .foregroundStyle(WearStyle.secondary)
                            .accessibilityIdentifier("replacement-no-seasonal-options")
                    }
                    if !outside.isEmpty {
                        Section {
                            ForEach(outside) { garment in choiceRow(garment, outsideSeason: true) }
                        } header: {
                            Text("Din alte sezoane")
                        } footer: {
                            Text("Le poți alege manual dacă se potrivesc planurilor tale.")
                        }
                    }
                } else {
                    ForEach(results) { garment in choiceRow(garment, outsideSeason: false) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Caută o piesă")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } } }
            .confirmationDialog("Piesa este din alt sezon", isPresented: Binding(
                get: { pendingSeasonOverride != nil },
                set: { if !$0 { pendingSeasonOverride = nil } }
            ), titleVisibility: .visible, presenting: pendingSeasonOverride) { garment in
                Button("Alege oricum") {
                    onPick(garment)
                    dismiss()
                }
                .accessibilityIdentifier("replacement-confirm-season-override")
                Button("Anulează", role: .cancel) {}
            } message: { garment in
                Text(garment.title + " · " + garment.seasonLabel)
            }
        }
    }

    private func choiceRow(_ garment: Garment, outsideSeason: Bool) -> some View {
        Button {
            if outsideSeason {
                pendingSeasonOverride = garment
            } else {
                onPick(garment)
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                GarmentPhoto(garment: garment)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(garment.title).foregroundStyle(WearStyle.ink)
                    Text(garment.category.title)
                        .font(.caption).foregroundStyle(WearStyle.secondary)
                    if outsideSeason {
                        Label(garment.seasonLabel, systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(WearStyle.warning)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WearStyle.accent)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(outsideSeason ? "Necesită confirmare, piesa este din alt sezon" : "Înlocuiește piesa")
        .accessibilityIdentifier("choose-\(garment.title)")
    }
}


// A real outfit board, not a generated try-on: all pieces come from the wardrobe.
// Editing remains in the same OutfitEditor, with its original lock and swap actions.
struct WearOutfitBoard: View {
    let garments: [Garment]
    let occasion: String
    var keptIDs: Set<UUID> = []
    var layering: [StyleLayering.Placement]? = nil
    var onTap: ((Garment) -> Void)? = nil
    var onToggleLock: ((Garment) -> Void)? = nil
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: Int { typeSize.isAccessibilitySize ? 1 : 2 }

    private var composition: WearOutfitComposition {
        WearOutfitComposition(garments: garments, placements: layering)
    }

    private var left: [Garment] { composition.left }
    private var right: [Garment] { composition.right }

    private func visualWeight(_ garment: Garment) -> CGFloat { CGFloat(composition.weight(garment)) }

    private func boardColumn(_ pieces: [Garment], height: CGFloat) -> some View {
        let gap: CGFloat = 6
        let available = max(0, height - gap * CGFloat(max(0, pieces.count - 1)))
        let base: CGFloat = min(44, available / CGFloat(max(1, pieces.count)))
        let remaining = max(0, available - base * CGFloat(pieces.count))
        let weight = max(1, pieces.reduce(CGFloat.zero) { $0 + visualWeight($1) })
        return VStack(spacing: gap) {
            ForEach(pieces) { garment in
                boardPiece(garment)
                    .frame(height: base + remaining * visualWeight(garment) / weight)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func boardImage(_ garment: Garment) -> some View {
        GarmentPhoto(garment: garment, seamless: true)
            .overlay(alignment: .topTrailing) {
                if onTap != nil || keptIDs.contains(garment.id) {
                    Image(systemName: keptIDs.contains(garment.id) ? "lock.fill" : "arrow.left.arrow.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WearStyle.editorialAccent)
                        .padding(5)
                        .background(WearStyle.surface, in: Circle())
                        .padding(3)
                        .accessibilityHidden(true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func boardPiece(_ garment: Garment) -> some View {
        if let onTap {
            Button {
                onTap(garment)
            } label: {
                boardImage(garment)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(garment.title)
            .accessibilityValue(keptIDs.contains(garment.id) ? "Păstrată" : "Poate fi schimbată")
            .accessibilityHint(keptIDs.contains(garment.id) ? "Deschide opțiunea de eliberare" : "Alege o piesă înlocuitoare")
            .accessibilityIdentifier("board-piece-\(garment.id.uuidString)")
            .contextMenu {
                if let onToggleLock {
                    Button(keptIDs.contains(garment.id) ? "Eliberează piesa" : "Păstrează piesa",
                           systemImage: keptIDs.contains(garment.id) ? "lock.open" : "lock") {
                        onToggleLock(garment)
                    }
                }
            }
            .accessibilityAction(named: Text(keptIDs.contains(garment.id) ? "Eliberează piesa" : "Păstrează piesa")) {
                onToggleLock?(garment)
            }
        } else {
            boardImage(garment).accessibilityHidden(true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                WearEyebrow(text: "The Daily Edit")
                Spacer(minLength: 4)
                Text("\(garments.count) piese")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WearStyle.secondary)
            }
            if typeSize.isAccessibilitySize || garments.count > 5 || right.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                    ForEach(composition.ordered) { garment in
                        boardPiece(garment)
                            .aspectRatio(1.04, contentMode: .fit)
                    }
                }
            } else {
                // Compact two-column editorial arrangement with no obscured garments.
                GeometryReader { proxy in
                    HStack(spacing: 8) {
                        boardColumn(left, height: proxy.size.height)
                        boardColumn(right, height: proxy.size.height)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .aspectRatio(compact && onTap == nil ? 1.65 : 1.25, contentMode: .fit)
            }
            Text(occasion)
                .font(.caption.weight(.medium))
                .foregroundStyle(WearStyle.secondary)
        }
        .padding(12)
        .background(WearStyle.photo, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: onTap == nil ? .ignore : .contain)
        .accessibilityLabel(onTap == nil ? "Ținută: " + garments.map(\.title).joined(separator: ", ") : "Ținută interactivă")
        .accessibilityIdentifier("editorial-outfit-board")
    }
}

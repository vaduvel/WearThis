import Accessibility
import SwiftUI

struct OutfitEditor: View {
    @Binding var selection: OutfitSelection
    @Binding var choosingWithAI: Bool
    var avoiding: [Outfit] = []
    var context: RecommendationContext?
    var comparison: Binding<Outfit?>?
    var editorialBoard = false

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lockFeedback = 0
    @State private var showingPieces = false
    @State private var choosingLocks = false
    @State private var draftLocks: Set<UUID> = []
    @State private var replacing: Garment?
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
        VStack(alignment: .leading, spacing: 16) {
            if editorialBoard {
                WearOutfitBoard(garments: currentGarments, occasion: selection.outfit.occasion.title,
                                keptIDs: selection.keptIDs, onTap: { garment in
                    if selection.keptIDs.contains(garment.id) {
                        lockedAction = garment
                    } else {
                        replacing = garment
                    }
                }, onToggleLock: toggleLock)
                .disabled(choosingWithAI || regeneration != nil)
                Text("Atinge o piesă pentru a o schimba. Ține apăsat pentru a o păstra.")
                    .font(.footnote).foregroundStyle(WearStyle.secondary)
                VStack(alignment: .leading, spacing: 6) {
                    WearEyebrow(text: "Aleasă pentru tine")
                    Text(selection.outfit.occasion.title)
                        .font(WearStyle.title)
                        .foregroundStyle(WearStyle.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                if FashionFeatures.pfieEnabled { quickAdjustments }
            } else {
                garmentGrid
            }
            Text(store.wearSummary(for: selection.outfit).detail)
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("outfit-wear-summary")
            if let context {
                let reasons = store.recommender.explain(selection.outfit, context: context, keeping: selection.keptIDs)
                if !reasons.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(reasons.prefix(3).map(\.title), id: \.self) { reason in
                            Text(reason)
                                .font(.footnote)
                                .foregroundStyle(WearStyle.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("outfit-reasons")
                }
            }
            if let context, FashionFeatures.pfieEnabled {
                OutfitFeedback(outfit: selection.outfit, context: context)
            }
            outfitAlternatives
            if editorialBoard {
                Button {
                    showingPieces.toggle()
                } label: {
                    Label(showingPieces ? "Închide ajustările" : "Ajustează", systemImage: "slider.horizontal.3")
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
        .sheet(item: $replacing) { current in
            GarmentChoiceSheet(
                title: "Schimbă piesa",
                garments: store.recommender.replacements(for: current.id, in: selection, context: context),
                emptyMessage: "Adaugă o altă piesă din această categorie în Dulap."
            ) { replacement in
                var updated = selection
                updated.replace(current.id, with: replacement.id)
                change(to: updated.outfit, manual: true)
            }
        }
        .sheet(isPresented: $choosingLocks) { lockPicker }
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

    private var quickAdjustments: some View {
        let shoes = currentGarments.first { $0.fashionRole == .footwear }
        let trousers = currentGarments.first { $0.category == .trousers }
        return Menu {
            Section("Adaptează ținuta") {
                ForEach(OutfitRefinement.allCases) { intent in
                    Button(intent.title, systemImage: intent.symbol) { refine(intent) }
                        .disabled(everythingKept)
                        .accessibilityIdentifier("outfit-intent-\(intent.rawValue)")
                }
            }
            Section("Alege piesele") {
                if let shoes {
                    Button("Schimbă încălțămintea", systemImage: "shoe") { replacing = shoes }
                        .disabled(selection.keptIDs.contains(shoes.id))
                        .accessibilityIdentifier("outfit-intent-swap-shoes")
                }
                if let trousers {
                    let kept = selection.keptIDs.contains(trousers.id)
                    Button(kept ? "Eliberează pantalonii" : "Păstrează pantalonii",
                           systemImage: kept ? "lock.open" : "lock") {
                        keepQuickly(trousers)
                    }
                    .accessibilityIdentifier("outfit-intent-keep-trousers")
                }
                Button("Alege piesele de păstrat", systemImage: "lock") {
                    draftLocks = selection.keptIDs
                    choosingLocks = true
                }
                .accessibilityIdentifier("outfit-intent-select-pieces")
            }
        } label: {
            if regeneration != nil {
                ProgressView().accessibilityLabel("Căutăm altă combinație")
                    .frame(minHeight: 44)
            } else {
                Label("Ajustări rapide", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
                    .foregroundStyle(WearStyle.accent)
                    .background(WearStyle.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(WearStyle.border).allowsHitTesting(false) }
            }
        }
        .disabled(choosingWithAI || regeneration != nil)
        .accessibilityIdentifier("outfit-quick-adjustments")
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

    private func refine(_ intent: OutfitRefinement) {
        guard regeneration == nil, !choosingWithAI, !everythingKept else { return }
        let original = selection
        let base = context ?? RecommendationContext(day: .today, occasion: original.outfit.occasion,
                                                      conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: base, requiredIDs: original.keptIDs,
                                            previous: original.outfit, avoiding: store.recent + avoiding,
                                            limit: 1, mode: .regenerate, refinement: intent)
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
                if AppleOutfitChoice.isAvailable || choosingWithAI {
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
        return selection.keptIDs.isEmpty ? "Alte combinații" : "Înlocuiește piesele libere"
    }

    private func candidates(for original: OutfitSelection, excluding shown: Set<Set<UUID>>) async -> RecommendationResult? {
        let context = context ?? RecommendationContext(day: .today, occasion: original.outfit.occasion, conditions: .init(allSeasons: true))
        let request = RecommendationRequest(context: context, requiredIDs: original.keptIDs, previous: original.outfit,
                                            avoiding: store.recent + avoiding, shown: shown, mode: .regenerate)
        let engine = store.recommender
        var result = await engine.recommend(request)
        guard !Task.isCancelled, selection == original, engine.revision == store.recommendationRevision else { return nil }
        result.candidates.removeAll { !$0.outfit.isComplete(in: store.garments) }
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

    private func change(to outfit: Outfit, manual: Bool = false) {
        guard outfit != selection.outfit else { return }
        previous = selection
        previousComparison = comparison?.wrappedValue
        if manual {
            let original = previousComparison ?? selection.outfit
            comparison?.wrappedValue = original.pieces == outfit.pieces ? nil : original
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

struct OutfitWearControl: View {
    let selection: OutfitSelection
    let day: CalendarDay
    let choosingWithAI: Bool
    let onConfirm: () throws -> Void

    @Environment(WardrobeStore.self) private var store
    @State private var message: String?

    private static let savedTitle = "Purtare salvată în istoric"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.isWearing(selection, on: day) {
                WearConfirmation(sticker: .memojiThumbsUp) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Self.savedTitle)
                            .accessibilityIdentifier("wear-confirmed")
                        Button(action: undoWear) {
                            Text("Anulează purtarea de azi")
                                .multilineTextAlignment(.leading)
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(WearStyle.accent)
                        .accessibilityIdentifier("undo-wear-today")
                    }
                }
            } else {
                Button("Port ținuta", systemImage: "checkmark", action: confirmWear)
                    .buttonStyle(WearButton())
                    .disabled(choosingWithAI)
                    .accessibilityIdentifier("wear-today")
            }
            if let message {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("wear-action-message")
            }
        }
        .onChange(of: selection.outfit) { _, _ in message = nil }
    }

    private func confirmWear() {
        do {
            try onConfirm()
            message = nil
            AccessibilityNotification.Announcement(Self.savedTitle).post()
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
    let onPick: (Garment) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var matches: [Garment] {
        let terms = search.split(whereSeparator: \.isWhitespace)
        return garments.filter { $0.matchesSearch(terms) }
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
                ForEach(results) { garment in
                    Button {
                        onPick(garment)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            GarmentPhoto(garment: garment)
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(garment.title).foregroundStyle(WearStyle.ink)
                                Text(garment.category.title)
                                    .font(.caption)
                                    .foregroundStyle(WearStyle.secondary)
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
                    .accessibilityIdentifier("choose-\(garment.title)")
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Caută o piesă")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } } }
        }
    }
}


// A real outfit board, not a generated try-on: all pieces come from the wardrobe.
// Editing remains in the same OutfitEditor, with its original lock and swap actions.
struct WearOutfitBoard: View {
    let garments: [Garment]
    let occasion: String
    var keptIDs: Set<UUID> = []
    var onTap: ((Garment) -> Void)? = nil
    var onToggleLock: ((Garment) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: Int { typeSize.isAccessibilitySize ? 1 : 2 }

    private var left: [Garment] {
        let editorial = garments.filter {
            $0.category.outfitCategory == .layer || $0.category.outfitCategory == .dress
                || $0.category == .accessory || $0.category.outfitCategory == .shoes
        }
        // Keep a balanced board when a category is absent or every piece belongs to one column.
        if editorial.isEmpty || editorial.count == garments.count || editorial.count > 3 {
            return Array(garments.prefix((garments.count + 1) / 2))
        }
        return editorial.sorted { boardPriority($0) < boardPriority($1) }
    }

    private var right: [Garment] {
        let leftIDs = Set(left.map(\.id))
        return garments.filter { !leftIDs.contains($0.id) }
            .sorted { boardPriority($0) < boardPriority($1) }
    }

    private func boardPriority(_ garment: Garment) -> Int {
        switch garment.category.outfitCategory {
        case .layer, .dress: 0
        case .top: 1
        case .bottom: 2
        case .accessory: 3
        case .shoes: 4
        default: 5
        }
    }

    private func boardColumn(_ pieces: [Garment]) -> some View {
        VStack(spacing: 8) {
            ForEach(pieces) { garment in
                boardPiece(garment)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func boardImage(_ garment: Garment) -> some View {
        GarmentPhoto(garment: garment, seamless: true)
            .overlay(alignment: .topTrailing) {
                if onTap != nil {
                    Image(systemName: keptIDs.contains(garment.id) ? "lock.fill" : "arrow.left.arrow.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WearStyle.editorialAccent)
                        .padding(8)
                        .background(WearStyle.surface, in: Circle())
                        .padding(4)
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
                    ForEach(garments) { garment in
                        boardPiece(garment)
                            .aspectRatio(1.04, contentMode: .fit)
                    }
                }
            } else {
                // Compact two-column editorial arrangement with no obscured garments.
                GeometryReader { proxy in
                    HStack(spacing: 8) {
                        boardColumn(left)
                        boardColumn(right)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .aspectRatio(1.16, contentMode: .fit)
            }
            WearEyebrow(text: occasion)
        }
        .padding(16)
        .background(WearStyle.photo, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: onTap == nil ? .ignore : .contain)
        .accessibilityLabel(onTap == nil ? "Ținută: " + garments.map(\.title).joined(separator: ", ") : "Ținută interactivă")
        .accessibilityIdentifier("editorial-outfit-board")
    }
}

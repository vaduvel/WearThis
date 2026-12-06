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
    @State private var showingHistory = false
    @State private var date = CalendarDay.today
    @State private var message: String?
    @State private var editorID = UUID()

    private var officeLook: PlannedLook? {
        occasion == .office ? store.plannedLook(on: date) : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 8) {
                    WearHeader(title: "Ținuta de azi", detail: date.label.capitalizedFirst)
                    Button("Istoric", systemImage: "clock") { showingHistory = true }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("today-wear-history")
                }
                if let officeLook, !officeLook.selection.outfit.isComplete(in: store.garments) {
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
                if selection == nil {
                    setupCard
                } else {
                    HStack(spacing: 8) {
                        occasionPicker
                        Spacer(minLength: 4)
                        Button {
                            choosingAnchor = true
                        } label: {
                            Label("Alege o piesă", systemImage: "pin")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("outfit-anchor")
                    }
                    if let selection = Binding($selection) {
                        if let officeLook, officeLook.selection.outfit == selection.wrappedValue.outfit {
                            Label("Din planul de birou", systemImage: "calendar")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(WearStyle.secondary)
                        }
                        OutfitEditor(selection: selection, wearDay: date) {
                            try store.chooseToday(selection.wrappedValue, on: date)
                            message = nil
                        }
                        .id(editorID)
                    }
                }
                if let message {
                    Text(message)
                        .foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("today-message")
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .onAppear { updateIfNeeded() }
        .onChange(of: occasion) { _, _ in changeOccasion() }
        .onChange(of: store.garments) { _, _ in updateIfNeeded() }
        .onChange(of: store.plannedLook(on: date)) { _, _ in
            if occasion == .office { reset() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { updateIfNeeded() }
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
    }

    private var occasionPicker: some View {
        Menu {
            Picker("Ocazie", selection: $occasion) {
                ForEach(Occasion.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(occasion.title)
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(WearStyle.accent)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(WearStyle.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(WearStyle.border) }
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
        if date != today || selection?.outfit.isComplete(in: store.garments) != true {
            date = today
            reset()
        }
    }

    private func reset() {
        selection = store.today(occasion, on: date)
        message = nil
        editorID = UUID()
    }

    private func changeOccasion() {
        guard let pinned = selection?.keptIDs, !pinned.isEmpty,
              let outfit = store.recommender.suggestions(for: occasion, keeping: pinned, avoiding: store.recent, limit: 1).first
        else {
            reset()
            return
        }
        selection = OutfitSelection(outfit: outfit, keptIDs: pinned)
        message = nil
        editorID = UUID()
    }

    private func anchor(_ garment: Garment) {
        let kept = Set([garment.id])
        guard let outfit = store.recommender.suggestions(for: occasion, keeping: kept, avoiding: store.recent, limit: 1).first else {
            message = store.wardrobeNeed(with: garment) ?? "Piesele disponibile nu formează o ținută completă cu această piesă."
            return
        }
        selection = OutfitSelection(outfit: outfit, keptIDs: kept)
        message = nil
        editorID = UUID()
    }
}

extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

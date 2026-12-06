import Accessibility
import SwiftUI

struct OutfitEditor: View {
    @Binding var selection: OutfitSelection
    var avoiding: [Outfit] = []
    var wearDay: CalendarDay?
    var confirmWear: (() throws -> Void)?

    @Environment(WardrobeStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var replacing: Garment?
    @State private var choosingWithAI = false
    @State private var message: String?
    @State private var previous: OutfitSelection?
    @State private var shown: Set<Set<UUID>> = []
    @State private var exhausted = false

    private var currentGarments: [Garment] { selection.outfit.garments(in: store.garments) }
    private static let wearSavedTitle = "Purtare salvată în istoric"

    private var everythingKept: Bool {
        Set(selection.outfit.garmentIDs).isSubset(of: selection.keptIDs)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 3),
                spacing: 8
            ) {
                ForEach(currentGarments) { item in
                    pieceCard(item)
                }
            }
            Text(store.wearSummary(for: selection.outfit).detail)
                .font(.footnote)
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("outfit-wear-summary")
            if let confirmWear {
                wearControl(confirmWear)
            }
            Button(action: regenerate) {
                Label(regenerationTitle, systemImage: "shuffle")
            }
            .buttonStyle(WearButton(primary: false))
            .disabled(choosingWithAI || everythingKept)
            .accessibilityIdentifier("outfit-regenerate")

            if AppleOutfitChoice.isAvailable {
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
                .disabled(choosingWithAI || everythingKept)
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
                Button("Revino la varianta anterioară", systemImage: "arrow.uturn.backward") {
                    shown.insert(Set(selection.outfit.garmentIDs))
                    selection = previous
                    self.previous = nil
                    exhausted = false
                    message = nil
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .disabled(choosingWithAI || !previous.outfit.isComplete(in: store.garments))
                .accessibilityIdentifier("outfit-undo")
            }
        }
        .sheet(item: $replacing) { current in
            GarmentChoiceSheet(
                title: "Schimbă piesa",
                garments: store.recommender.replacements(for: current.id, in: selection),
                emptyMessage: "Adaugă o altă piesă din această categorie în Dulap."
            ) { replacement in
                var updated = selection
                updated.replace(current.id, with: replacement.id)
                change(to: updated.outfit)
            }
        }
    }

    @ViewBuilder
    private func wearControl(_ confirmWear: @escaping () throws -> Void) -> some View {
        if let wearDay, store.isWearing(selection, on: wearDay) {
            WearConfirmation(sticker: .memojiThumbsUp) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.wearSavedTitle)
                        .accessibilityIdentifier("wear-confirmed")
                    Button {
                        undoWear(on: wearDay)
                    } label: {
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
            Button("Port ținuta", systemImage: "checkmark") {
                do {
                    try confirmWear()
                    message = nil
                    AccessibilityNotification.Announcement(Self.wearSavedTitle).post()
                } catch {
                    message = "Alegerea nu a putut fi salvată. Încearcă din nou."
                }
            }
            .buttonStyle(WearButton())
            .disabled(choosingWithAI)
            .accessibilityIdentifier("wear-today")
        }
    }

    private func pieceCard(_ garment: Garment) -> some View {
        let kept = selection.keptIDs.contains(garment.id)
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
                .disabled(choosingWithAI)
                .accessibilityLabel("\(garment.title), Schimbă piesa")
                .accessibilityIdentifier("swap-\(garment.category.outfitCategory.rawValue)")
            }

            Button {
                selection.toggleKeeping(garment.id)
                shown.removeAll()
                previous = nil
                exhausted = false
                message = nil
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
            .disabled(choosingWithAI)
            .accessibilityLabel(kept ? "Eliberează \(garment.title)" : "Păstrează \(garment.title)")
            .accessibilityAddTraits(kept ? .isSelected : [])
            .accessibilityIdentifier("keep-\(garment.category.outfitCategory.rawValue)")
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
        return selection.keptIDs.isEmpty ? "Altă ținută" : "Înlocuiește piesele libere"
    }

    private func candidates(excluding shown: Set<Set<UUID>>) -> [Outfit] {
        let options = store.recommender.suggestions(
            for: selection.outfit.occasion, keeping: selection.keptIDs,
            changing: selection.outfit, avoiding: store.recent + avoiding, excluding: shown
        )
        guard let best = options.first else { return [] }
        let free = Set(selection.outfit.garmentIDs).subtracting(selection.keptIDs)
        let replaced = free.subtracting(best.garmentIDs).count
        return options.filter { free.subtracting($0.garmentIDs).count == replaced }
    }

    private func nextOptions() -> [Outfit] {
        if exhausted { shown.removeAll() }
        let options = candidates(excluding: shown)
        if options.isEmpty {
            exhausted = !shown.isEmpty && !candidates(excluding: []).isEmpty
            if exhausted {
                message = "Ai parcurs variantele disponibile pentru selecția ta."
            } else if selection.keptIDs.isEmpty {
                message = "Dulapul are o singură combinație disponibilă pentru această ocazie."
            } else {
                message = "Aceasta este singura combinație cu piesele păstrate. Eliberează una ca să cauți alta."
            }
        }
        return options
    }

    private func regenerate() {
        guard let next = nextOptions().first else { return }
        change(to: next)
    }

    private func undoWear(on day: CalendarDay) {
        do {
            try store.undoWear(selection.outfit, on: day)
            message = nil
        } catch {
            message = "Purtarea nu a putut fi anulată. Încearcă din nou."
        }
    }

    private func change(to outfit: Outfit) {
        guard outfit != selection.outfit else { return }
        previous = selection
        shown.insert(Set(selection.outfit.garmentIDs))
        selection.outfit = outfit
        exhausted = false
        message = nil
    }

    private func pickWithAI() async {
        let options = nextOptions()
        guard !options.isEmpty else { return }
        choosingWithAI = true
        let original = selection
        defer { choosingWithAI = false }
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

struct GarmentChoiceSheet: View {
    let title: String
    let garments: [Garment]
    let emptyMessage: String
    let onPick: (Garment) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if garments.isEmpty {
                    Text(emptyMessage).foregroundStyle(WearStyle.secondary)
                }
                ForEach(garments) { garment in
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
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } } }
        }
    }
}

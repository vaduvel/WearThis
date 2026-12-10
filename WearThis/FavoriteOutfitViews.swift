import SwiftUI

struct OutfitFavoriteToggle: View {
    let outfit: Outfit
    var english = false
    var compact = false
    @Environment(WardrobeStore.self) private var store
    @State private var failed = false

    var body: some View {
        let saved = store.favoriteOutfit(matching: outfit)
        Button {
            do {
                if let saved { try store.removeFavoriteOutfit(saved.id) }
                else { try store.saveFavoriteOutfit(outfit) }
            } catch { failed = true }
        } label: {
            if compact {
                Image(systemName: saved == nil ? "heart" : "heart.fill")
                    .foregroundStyle(WearStyle.editorialAccent)
                    .frame(width: 44, height: 44)
                    .background(WearStyle.surface, in: Circle())
                    .overlay { Circle().strokeBorder(WearStyle.editorialStrongBorder) }
            } else {
                Label(saved == nil ? (english ? "Save outfit to favorites" : "Salvează ținuta la favorite")
                                  : (english ? "Remove outfit from favorites" : "Scoate ținuta de la favorite"),
                      systemImage: saved == nil ? "heart" : "heart.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(WearStyle.editorialAccent)
                    .background(WearStyle.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(WearStyle.editorialStrongBorder) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved == nil ? (english ? "Save outfit to favorites" : "Salvează ținuta la favorite") : (english ? "Remove outfit from favorites" : "Scoate ținuta de la favorite"))
        .accessibilityIdentifier("outfit-toggle-favorite")
        .disabled(saved == nil && !outfit.isComplete(in: store.garments))
        .alert(english ? "Favorites couldn’t be updated." : "Favoritele nu au putut fi actualizate.", isPresented: $failed) { Button("OK") {} }
    }
}

struct FavoriteOutfitsView: View {
    var english = false
    var openPlan: ((CalendarDay) -> Void)? = nil
    @Environment(WardrobeStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.favoriteOutfits.isEmpty {
                    ContentUnavailableView(english ? "No favorite outfits" : "Nicio ținută favorită", systemImage: "heart",
                                           description: Text(english ? "Save complete outfits from Today or Calendar."
                                                             : "Poți salva ținute complete din Azi sau din Calendar."))
                }
                ForEach(store.favoriteOutfits) { favorite in
                    NavigationLink {
                        FavoriteOutfitDetail(favorite: favorite, openPlan: openPlan)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            let garments = favorite.outfit.garments(in: store.garments)
                            if !garments.isEmpty {
                                WearOutfitBoard(garments: garments, occasion: favorite.outfit.occasion.title,
                                               layering: favorite.outfit.layering, compact: true)
                            }
                            Text(favorite.outfit.occasion.title).font(.headline)
                            Text(favorite.pieces.map(\.title).joined(separator: " · ")).font(.footnote)
                            if !favorite.outfit.isComplete(in: store.garments) {
                                Label(english ? "Needs adjustment" : "Necesită ajustare", systemImage: "exclamationmark.circle").font(.caption)
                            }
                        }
                    }
                    .accessibilityIdentifier("favorite-outfit-row")
                }
            }
            .scrollContentBackground(.hidden)
            .background(WearStyle.canvas)
            .navigationTitle(english ? "Favorite outfits" : "Ținute favorite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(english ? "Close" : "Închide") { dismiss() } } }
        }
    }
}

private struct FavoriteOutfitDetail: View {
    let favorite: FavoriteOutfit
    var openPlan: ((CalendarDay) -> Void)? = nil
    @Environment(WardrobeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selection: OutfitSelection
    @State private var choosingWithAI = false
    @State private var showingSchedule = false
    @State private var proposedDay = CalendarDay.today.adding(1).date
    @State private var confirmingRemoval = false
    @State private var message: String?

    init(favorite: FavoriteOutfit, openPlan: ((CalendarDay) -> Void)?) {
        self.favorite = favorite
        self.openPlan = openPlan
        _selection = State(initialValue: OutfitSelection(outfit: favorite.outfit))
    }

    private var complete: Bool { selection.outfit.isComplete(in: store.garments) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ajustările se aplică unei copii. Originalul rămâne salvat.")
                    .font(.subheadline)
                originalWarnings
                OutfitEditor(selection: $selection, choosingWithAI: $choosingWithAI, editorialBoard: true, allowsFavorite: false)
                if selection.outfit != favorite.outfit || !selection.keptIDs.isEmpty {
                    Button("Revino la original") { selection = OutfitSelection(outfit: favorite.outfit) }
                        .buttonStyle(WearButton(primary: false))
                }
                OutfitWearControl(selection: selection, day: .today, choosingWithAI: choosingWithAI || !complete) {
                    try store.chooseToday(selection)
                }
                Button("Planifică ținuta", systemImage: "calendar.badge.plus") { showingSchedule = true }
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("favorite-outfit-plan")
                    .disabled(!complete)
                if !complete {
                    Text("Alege o combinație disponibilă înainte să o porți sau să o planifici.")
                        .font(.footnote)
                }
                Button("Scoate de la favorite", role: .destructive) { confirmingRemoval = true }
                    .accessibilityIdentifier("favorite-outfit-remove")
            }
            .padding(20)
        }
        .accessibilityIdentifier("favorite-outfit-detail-scroll")
        .background(WearStyle.canvas)
        .navigationTitle(favorite.outfit.occasion.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Scoți ținuta din favorite?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Scoate de la favorite", role: .destructive) {
                do { try store.removeFavoriteOutfit(favorite.id); dismiss() }
                catch { message = "Ținuta nu a putut fi scoasă din favorite." }
            }
        }
        .sheet(isPresented: $showingSchedule) { scheduling }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }

    @ViewBuilder private var originalWarnings: some View {
        let affected = favorite.pieces.filter { favorite.availability(of: $0.id, in: store.garments) != .available }
        if !affected.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Piese din ținuta originală").font(.headline)
                ForEach(affected) { piece in
                    if let warning = favorite.availability(of: piece.id, in: store.garments).warning {
                        Label("\(piece.title) · \(warning)", systemImage: "exclamationmark.circle")
                            .font(.footnote)
                    }
                }
            }
            .foregroundStyle(WearStyle.secondary)
            .accessibilityIdentifier("favorite-outfit-unavailable")
        }
    }

    private var scheduling: some View {
        NavigationStack {
            Form {
                DatePicker("Data", selection: $proposedDay, in: CalendarDay.today.adding(1).date...,
                           displayedComponents: .date)
            }
            .navigationTitle("Planifică ținuta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Anulează") { showingSchedule = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvează") {
                        let day = CalendarDay(proposedDay)
                        showingSchedule = false
                        do {
                            try store.planFavoriteOutfit(selection, on: day)
                            if let openPlan { openPlan(day) }
                            else { message = "Ținuta a fost adăugată în Calendar pentru \(day.label)." }
                        } catch WardrobeStore.FavoritePlanError.occupiedDate {
                            message = "Există deja o ținută sau o ciornă pentru această zi. Alege altă zi."
                        } catch {
                            message = "Ținuta nu a putut fi planificată. Verifică data și disponibilitatea pieselor."
                        }
                    }
                }
            }
        }
    }
}

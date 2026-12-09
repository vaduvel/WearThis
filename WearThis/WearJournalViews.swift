import PhotosUI
import SwiftUI
import UIKit

struct WearJournalView: View {
    @Environment(WardrobeStore.self) private var store
    @State private var selected: WearJournalEntry?
    @State private var favoritesOnly = false

    var body: some View {
        List {
            Toggle("Doar favorite", isOn: $favoritesOnly)
            ForEach(store.wearJournal.sorted { $0.day > $1.day }.filter { !favoritesOnly || $0.isFavorite }) { entry in
                Button {
                    selected = entry
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(entry.day.historyLabel, systemImage: entry.isFavorite ? "heart.fill" : "photo.on.rectangle")
                        Text(entry.occasion.title + (entry.location.isEmpty ? "" : " · " + entry.location))
                            .font(.subheadline)
                        Text(entry.outfit.garmentIDs.compactMap { entry.garmentNames[$0] }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(WearStyle.secondary)
                    }.frame(minHeight: 44, alignment: .leading)
                }.accessibilityIdentifier("wear-journal-entry")
            }
            if store.wearJournal.isEmpty {
                Text("Adaugă o amintire din ecranul unei ținute purtate sau din istoricul de purtare.")
                    .foregroundStyle(WearStyle.secondary)
            }
        }
        .navigationTitle("Cum arăt")
        .sheet(item: $selected) { WearJournalEditor(entry: $0) }
    }
}

struct WearJournalEditor: View {
    @Environment(WardrobeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WearJournalEntry
    @State private var picker: PhotosPickerItem?
    @State private var photoChange: WearJournalPhotoChange = .keep
    @State private var camera = false
    @State private var busy = false
    @State private var failureText: String?
    @State private var deleteConfirmation = false
    let initial: WearJournalEntry

    init(entry: WearJournalEntry) {
        initial = entry
        _draft = State(initialValue: entry)
    }

    private var bytes: Data? {
        switch photoChange {
        case .keep: store.wearJournalPhoto(initial)
        case .replace(let data): data
        case .remove: nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Fotografie privată") {
                    if let bytes, let uiImage = UIImage(data: bytes) {
                        Image(uiImage: uiImage).resizable().scaledToFit()
                            .frame(maxHeight: 340)
                            .accessibilityLabel("Fotografia ținutei purtate")
                        Button("Elimină fotografia", role: .destructive) {
                            picker = nil
                            photoChange = .remove
                        }
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("Fotografiază ținuta", systemImage: "camera") { camera = true }
                    }
                    PhotosPicker(selection: $picker, matching: .images) {
                        Label("Alege din Fotografii", systemImage: "photo")
                    }
                    Text("Opțional. Fotografia rămâne pe iPhone și nu este trimisă către AI.")
                        .font(.footnote)
                }
                Section("Amintire") {
                    DatePicker("Data", selection: Binding(
                        get: { draft.day.date }, set: { draft.day = CalendarDay($0) }
                    ), in: ...Date(), displayedComponents: .date)
                    Picker("Ocazie", selection: $draft.occasion) {
                        ForEach(Occasion.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Loc, opțional", text: $draft.location)
                    TextField("Notițe, opțional", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5)
                    Toggle("Amintire favorită", isOn: $draft.isFavorite)
                }
                Section("Piese purtate") {
                    ForEach(draft.outfit.garmentIDs, id: \.self) { id in
                        Text(draft.garmentNames[id] ?? "Piesă din garderobă")
                    }
                }
                if let failureText {
                    Text(failureText).foregroundStyle(WearStyle.danger)
                        .accessibilityIdentifier("wear-journal-error")
                }
                if store.wearJournal.contains(where: { $0.id == initial.id }) {
                    Button("Șterge amintirea", role: .destructive) { deleteConfirmation = true }
                }
            }
            .navigationTitle("Cum arăt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvează", action: save).disabled(busy)
                        .accessibilityIdentifier("wear-journal-save")
                }
            }
            .sheet(isPresented: $camera) {
                GarmentCamera { raw in
                    camera = false
                    if let raw { accept(raw) }
                }
            }
            .task(id: picker) {
                guard let selected = picker else { busy = false; return }
                busy = true
                defer { if picker == selected { busy = false } }
                do {
                    let raw = try await selected.loadTransferable(type: Data.self)
                    guard !Task.isCancelled, picker == selected else { return }
                    if let raw { accept(raw) }
                    else { failureText = "Fotografia nu poate fi deschisă." }
                } catch {
                    if !Task.isCancelled, picker == selected { self.failureText = "Fotografia nu poate fi deschisă." }
                }
            }
            .confirmationDialog("Ștergi această amintire?", isPresented: $deleteConfirmation) {
                Button("Șterge doar amintirea", role: .destructive) {
                    do { try store.removeWearJournal(initial.id); dismiss() }
                    catch { self.failureText = "Amintirea nu a putut fi ștearsă." }
                }
                Button("Anulează", role: .cancel) {}
            } message: { Text("Purtarea rămâne în istoric.") }
        }
    }

    private func accept(_ raw: Data) {
        do { photoChange = .replace(try PrivateWearJournalPhoto.prepare(raw)); failureText = nil }
        catch { self.failureText = "Fotografia nu poate fi folosită. Poți continua fără ea." }
    }

    private func save() {
        do { try store.saveWearJournal(draft, initial: initial, photo: photoChange); dismiss() }
        catch { self.failureText = "Amintirea nu a putut fi salvată. Verifică fotografia și notițele sau încearcă din nou." }
    }
}

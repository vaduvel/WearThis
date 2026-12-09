import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

/// Label camera and Photos are intentionally separate from garment photos.
/// Nothing is sent outside the device and the label image is not persisted.
struct GarmentLabelReview: View {
    @Environment(\.dismiss) private var dismiss
    let apply: (GarmentLabelEvidence?) -> Void
    @State private var draft: GarmentLabelDraft
    @State private var selected: PhotosPickerItem?
    @State private var camera = false
    @State private var busy = false
    @State private var status: String?
    @State private var activeRevision = UUID()

    init(previous: GarmentLabelEvidence?, apply: @escaping (GarmentLabelEvidence?) -> Void) {
        self.apply = apply
        _draft = State(initialValue: GarmentLabelDraft(previous: previous))
    }

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
            && ![AVAuthorizationStatus.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if cameraAvailable {
                        Button("Fotografiază eticheta", systemImage: "camera") { camera = true }
                            .accessibilityIdentifier("garment-label-camera")
                    } else {
                        Text("Camera nu este disponibilă. Poți alege o fotografie sau completa manual.")
                            .foregroundStyle(.secondary)
                    }
                    PhotosPicker(selection: $selected, matching: .images, photoLibrary: .shared()) {
                        Label("Alege poza etichetei", systemImage: "photo")
                    }
                    .accessibilityIdentifier("garment-label-photos")
                    if busy { ProgressView("Citim eticheta…") }
                    if let status { Text(status).foregroundStyle(.secondary) }
                } footer: {
                    Text("Citirea se face pe telefon. Poza nu se trimite și nu se păstrează în dulap.")
                }
                .disabled(busy)

                Section("Verifică ce scrie pe etichetă") {
                    TextField("Marcă", text: $draft.brand).accessibilityIdentifier("garment-label-brand")
                    TextField("Mărime", text: $draft.size)
                    TextField("Cod articol", text: $draft.reference)
                    TextField("Compoziție, de ex. 100% bumbac", text: $draft.composition, axis: .vertical)
                        .accessibilityIdentifier("garment-label-composition")
                    if draft.hasInvalidComposition {
                        Text("Procentele trebuie să fie explicite, să însumeze 100% și să descrie un singur amestec. Dacă nu le poți confirma, lasă câmpul gol.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Instrucțiuni exact cum apar pe etichetă", text: $draft.care, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("garment-label-care")
                } header: {
                    Text("Îngrijire")
                } footer: {
                    Text("Dacă un simbol sau un cuvânt nu este clar, nu îl confirma. Instrucțiunile nu schimbă disponibilitatea piesei.")
                }
                if draft.hasInvalidText {
                    Section {
                        Text("Scurtează marca, mărimea sau referința. Pentru îngrijire folosește cel mult 12 rânduri a câte 160 de caractere.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(Array(draft.identifiers.enumerated()), id: \.offset) { index, id in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(id.value)
                                Text(id.kind.rawValue.uppercased()).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) { draft.identifiers.remove(at: index) } label: {
                                Image(systemName: "minus.circle").accessibilityLabel("Elimină codul \(id.value)")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    TextField("Adresă produs (HTTPS, opțional)", text: $draft.productURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("garment-label-url")
                    if draft.hasInvalidURL {
                        Text("Folosește o adresă HTTPS simplă, fără parametri, fragment sau parolă.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Coduri și referință de produs")
                } footer: {
                    Text("Un cod scanat nu confirmă produsul. Nu căutăm automat într-un catalog și nu deschidem adresa. Poți adăuga în continuare o fotografie normală a hainei.")
                }
            }
            .navigationTitle("Etichetă")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anulează") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirmă eticheta") {
                        guard let evidence = draft.confirmed() else { return }
                        apply(evidence.isEmpty ? nil : evidence)
                        dismiss()
                    }
                    .disabled(busy || draft.hasInvalidComposition || draft.hasInvalidURL || draft.hasInvalidText)
                    .accessibilityIdentifier("garment-label-confirm")
                }
            }
            .onChange(of: selected) { _, value in
                guard let value else { return }
                selected = nil
                startScan { try await value.loadTransferable(type: Data.self) }
            }
            .fullScreenCover(isPresented: $camera) {
                if cameraAvailable {
                    GarmentCamera { data in
                        camera = false
                        guard let data else { return }
                        startScan { data }
                    }
                    .ignoresSafeArea()
                }
            }
            .onDisappear {
                // A late local scan must not leak into a later review.
                activeRevision = UUID()
                busy = false
            }
        }
        .tint(WearStyle.editorialAccent)
    }

    private func startScan(_ read: @escaping () async throws -> Data?) {
        guard !busy else { return }
        busy = true
        status = nil
        let revision = UUID()
        activeRevision = revision
        Task { @MainActor in
            defer { if activeRevision == revision { busy = false } }
            do {
                guard let data = try await read() else { throw GarmentLabelScanner.Failure.unreadable }
                let candidate = try await GarmentLabelScanner.scan(data)
                guard !Task.isCancelled, activeRevision == revision else { return }
                let previous = draft
                draft.addScan(candidate)
                status = draft == previous
                    ? "Nu am găsit date clare noi. Apropie camera sau completează manual."
                    : "Am completat câmpurile libere. Verifică fiecare valoare înainte de confirmare."
            } catch {
                guard !Task.isCancelled, activeRevision == revision else { return }
                status = "Nu am putut citi poza. Încearcă alta sau completează manual."
            }
        }
    }
}

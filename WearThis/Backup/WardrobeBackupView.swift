import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

private struct BackupTransferFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { SentTransferredFile($0.url) }
    }
}

struct WardrobeBackupView: View {
    let service: LocalWardrobeBackup
    @State private var filePicker = false
    @State private var exporting: URL?
    @State private var prepared: LocalWardrobeBackup.Pending?
    @State private var waiting = false
    @State private var confirming = false
    @State private var scheduled = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WearHeader(title: "Copie de siguranță", detail: "Exportă și restaurează datele locale WearThis.",
                           eyebrow: "Dulapul tău")
                Text("Copia poate conține fotografiile private din jurnal. Alege tu unde o păstrezi. Nu o trimitem automat și nu includem chei API.")
                    .foregroundStyle(WearStyle.secondary)
                if waiting { ProgressView("Verificăm copia…") }
                SmartImportCard {
                    Button("Pregătește copia", systemImage: "externaldrive.badge.plus", action: prepareExport)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("wardrobe-backup-export")
                    if let exporting {
                        ShareLink(item: BackupTransferFile(url: exporting),
                                  preview: SharePreview("Copie WearThis")) {
                            Label("Salvează copia în Fișiere", systemImage: "square.and.arrow.up")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("wardrobe-backup-share")
                    }
                    if service.hasSafetyArchive {
                        ShareLink(item: BackupTransferFile(url: service.safetyArchive),
                                  preview: SharePreview("Copia anterioară restaurării")) {
                            Label("Salvează copia anterioară restaurării", systemImage: "clock.arrow.circlepath")
                                .frame(minHeight: 44)
                        }
                    }
                }
                SmartImportCard {
                    if scheduled {
                        Text("Restaurarea este pregătită. Închide complet WearThis și deschide din nou aplicația.")
                        Button("Anulează restaurarea", role: .cancel, action: cancelScheduled)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("wardrobe-backup-cancel")
                    } else {
                        Button("Alege o copie de verificat", systemImage: "folder", action: { filePicker = true })
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("wardrobe-backup-import")
                        if let prepared {
                            Text("\(prepared.counts.garments) piese · \(prepared.counts.wearRecords) purtări · \(prepared.counts.files) fișiere")
                                .accessibilityIdentifier("wardrobe-backup-preflight-counts")
                            Button("Restaurează copia verificată", role: .destructive) { confirming = true }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("wardrobe-backup-restore")
                        }
                    }
                }
                if let message { Text(message).foregroundStyle(WearStyle.secondary).accessibilityIdentifier("wardrobe-backup-message") }
            }
            .padding(WearStyle.gutter)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .navigationTitle("Copie de siguranță")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(waiting)
        .onAppear { scheduled = service.hasStartupWork }
        .onDisappear {
            if let prepared { service.discardPrepared(prepared) }
        }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: [.data]) { selection in
            if case let .success(url) = selection {
                verify(url)
            } else {
                message = "Fișierul nu a putut fi deschis."
            }
        }
        .confirmationDialog("Restaurezi această copie?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Confirmă pentru următoarea deschidere", role: .destructive, action: scheduleRestore)
            Button("Anulează", role: .cancel) {}
        } message: {
            Text("Datele incluse în copie le vor înlocui pe cele curente la redeschidere. Mai întâi păstrăm local o copie a datelor de acum.")
        }
    }

    private func prepareExport() {
        waiting = true
        message = nil
        let worker = service
        Task {
            let result = await Task.detached { Result { try worker.exportCurrent() } }.value
            waiting = false
            switch result {
            case .success(let url): exporting = url
            case .failure: message = "Nu am putut crea o copie completă. Datele tale au rămas neschimbate."
            }
        }
    }

    private func verify(_ url: URL) {
        if let prepared { service.discardPrepared(prepared) }
        prepared = nil
        message = nil
        waiting = true
        let worker = service
        Task {
            let result = await Task.detached { Result { try worker.prepare(url) } }.value
            waiting = false
            switch result {
            case .success(let incoming): prepared = incoming
            case .failure: message = "Copia este incompatibilă sau incompletă. Nu am modificat datele tale."
            }
        }
    }

    private func scheduleRestore() {
        guard let prepared else { return }
        waiting = true
        let worker = service
        Task {
            let result = await Task.detached { Result { try worker.schedule(prepared, confirmed: true) } }.value
            waiting = false
            switch result {
            case .success:
                self.prepared = nil
                scheduled = true
                message = nil
            case .failure:
                message = "Nu am putut pregăti restaurarea. Nu am modificat datele tale."
            }
        }
    }

    private func cancelScheduled() {
        do { try service.cancelScheduled(); scheduled = false }
        catch { message = "Nu am putut anula restaurarea." }
    }
}

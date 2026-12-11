import SwiftUI

struct ClassificationSettings: View {
    let styleGarment: (Garment) -> Void
    let reviewPlan: (CalendarDay) -> Void
    @Environment(WardrobeStore.self) private var store
    @State private var editing: Garment?
    @State private var reset = false
    @State private var clear = false
    @State private var error = false
    @State private var vectorTask: Task<Void, Never>?
    @State private var vectorReport: WardrobeStore.MarqoBackfillReport?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SmartImportHeading(title: "Clasificare inteligentă")
                if WearThisEnhancedSettings.availableInBuild,
                   !UnifiedRuntime.enabled || WearThisEnhancedSettings.hasTrustedIssuer {
                    WearThisEnhancedSettingsCard()
                }
                SmartImportCard {
                    Toggle("Înregistrează corecturile", isOn: Binding {
                        store.classificationHistory.enabled
                    } set: { enabled in
                        update { try store.setClassificationLearning(enabled) }
                    })
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("classification-learning")
                    Text(FashionFeatures.importCorrectionPredictionsEnabled
                         ? "Corecturile pot ajuta la identificarea hainelor similare."
                         : "Corecturile se păstrează pe telefon. Sugestiile din fotografii folosesc clasificarea de bază.")
                        .font(.subheadline)
                        .foregroundStyle(WearStyle.secondary)
                    LabeledContent("Corecturi înregistrate", value: "\(store.classificationHistory.events.count)")
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("classification-count")
                    if let last = store.classificationHistory.events.last {
                        Button("Anulează ultima corectură pentru clasificare", systemImage: "arrow.uturn.backward") {
                            update { try store.undoClassificationCorrection(last.id) }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("classification-undo")
                    }
                    Button("Resetează corecturile", role: .destructive) { reset = true }
                        .frame(minHeight: 44)
                        .disabled(store.classificationHistory.events.isEmpty)
                        .accessibilityIdentifier("classification-reset")
                }
                SmartImportCard {
                    NavigationLink {
                        reanalysisList
                    } label: {
                        Label("Reanalizează fotografii", systemImage: "photo.on.rectangle")
                            .frame(minHeight: 44)
                    }
                    .disabled(!store.garments.contains { $0.photoID != nil })
                    .accessibilityIdentifier("classification-reanalyze")
                    Button("Șterge analiza pentru clasificare", role: .destructive) { clear = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("classification-clear")
                }
                #if WEARTHIS_PRIVATE_BETA
                SmartImportCard {
                    Text("Analiză vizuală locală").font(.headline)
                    Text("Pregătește vectorii pentru fotografiile deja salvate, fără să schimbi detaliile hainelor. Maximum 24 de analize noi pe sesiune.")
                        .font(.subheadline).foregroundStyle(WearStyle.secondary)
                    if vectorTask != nil {
                        ProgressView("Pregătim analiza…")
                        Button("Oprește") { vectorTask?.cancel() }
                            .frame(minHeight: 44)
                    } else {
                        Button("Pregătește analiza", systemImage: "cpu") {
                            vectorReport = nil
                            vectorTask = Task {
                                let report = await store.prepareWardrobeEmbeddings()
                                vectorReport = report
                                vectorTask = nil
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("classification-backfill-marqo")
                    }
                    if let report = vectorReport {
                        if report.eligible == 0 {
                            Text("Nu sunt fotografii eligibile sau modelul local nu este disponibil.")
                        } else {
                            Text("Verificate: \(report.inspected)/\(report.eligible) · existente: \(report.cached) · noi: \(report.prepared)")
                            Text("Indisponibile: \(report.unavailable) · amânate: \(report.deferred)")
                            if report.cancelled { Text("Analiza a fost oprită.") }
                        }
                    }
                }
                #endif
                if error {
                    Text("Modificarea nu a putut fi salvată. Încearcă din nou.")
                        .foregroundStyle(WearStyle.editorialAccent)
                }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.editorialCanvas.ignoresSafeArea())
        .navigationTitle("Clasificare")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { vectorTask?.cancel() }
        .confirmationDialog("Resetezi corecturile?", isPresented: $reset, titleVisibility: .visible) {
            Button("Resetează", role: .destructive) { update { try store.resetClassificationLearning() } }
        } message: {
            Text("Detaliile pe care le-ai salvat rămân în dulap.")
        }
        .confirmationDialog("Ștergi analiza pentru clasificare?", isPresented: $clear, titleVisibility: .visible) {
            Button("Șterge analiza", role: .destructive) { update { try store.clearClassificationAnalysis() } }
        } message: {
            Text("Ștergi datele folosite pentru clasificare și exemplele de corecturi. Fotografiile și detaliile confirmate rămân în dulap.")
        }
    }

    private var reanalysisList: some View {
        List(store.garments.filter { $0.photoID != nil }) { garment in
            Button {
                editing = garment
            } label: {
                HStack(spacing: 12) {
                    GarmentPhoto(garment: garment)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(garment.title)
                    Spacer()
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .frame(minHeight: 44)
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.editorialCanvas)
        .navigationTitle("Alege o fotografie")
        .sheet(item: $editing) { garment in
            GarmentEditor(garment: garment, onBuildOutfit: styleGarment, onReviewPlan: reviewPlan, startAnalysis: true)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func update(_ action: () throws -> Void) {
        do { try action(); error = false } catch { self.error = true }
    }
}

import PhotosUI
import SwiftUI

struct WardrobeOptimizerView: View {
    let styleGarment: (Garment) -> Void
    @Environment(WardrobeStore.self) private var store
    @State private var seasonal = true
    @State private var hidden: Set<UUID> = []
    @State private var pinned: Set<UUID> = []

    var body: some View {
        let day = CalendarDay.today
        let summary = FashionToolbox.opportunities(in: store.garments, wear: store.wearHistory, on: day, season: seasonal ? day.season : nil)
        let visible = summary.items.filter { !hidden.contains($0.id) }
        let suggestions = visible.filter { pinned.contains($0.id) } + visible.filter { !pinned.contains($0.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                WearHeader(title: "Redescoperă piese", detail: "O garderobă cu mai multe posibilități.", eyebrow: "Wardrobe Optimizer")
                if let gap = store.contextualWardrobeGap {
                    SmartImportCard {
                        Text("Ce lipsește pentru ținuta cerută").font(.headline)
                            .accessibilityIdentifier("optimizer-wardrobe-gap")
                        WardrobeGapSummary(gap: gap)
                        NavigationLink(destination: PurchasePreviewView(gap: gap)) {
                            Label("Verifică o piesă înainte să o cumperi", systemImage: "bag")
                                .frame(minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("optimizer-check-gap-purchase")
                    }
                }
                SmartImportCard {
                    WearEyebrow(text: "Ultimele 30 de zile")
                    Text("\(summary.recordedDays) zile")
                        .font(WearStyle.display)
                        .foregroundStyle(WearStyle.ink)
                    Text("cu purtări înregistrate")
                        .font(.subheadline)
                        .foregroundStyle(WearStyle.secondary)
                    if summary.sufficientHistory {
                        Text("Ai înregistrat purtări pentru \(summary.wornActiveCount) din \(summary.activeCount) piese disponibile.")
                            .foregroundStyle(WearStyle.secondary)
                    } else {
                        Text("Istoricul este încă scurt. Îți propunem idei fără să presupunem că piesele nu au fost purtate.")
                            .foregroundStyle(WearStyle.secondary)
                    }
                    Toggle("Doar piese de \(day.season.title.lowercased())", isOn: $seasonal)
                        .frame(minHeight: 44)
                }
                Text(summary.sufficientHistory ? "Piese de redescoperit" : "Încearcă altceva")
                    .font(WearStyle.title).accessibilityAddTraits(.isHeader)
                if suggestions.isEmpty {
                    Text("Nu sunt sugestii pentru selecția ta.").foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("optimizer-empty")
                }
                ForEach(suggestions) { item in
                    NavigationLink {
                        VersatilityView(item: item, day: day, seasonal: seasonal, styleGarment: styleGarment)
                    } label: {
                        HStack(spacing: 16) {
                            GarmentPhoto(garment: item.garment)
                                .frame(width: 92, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.garment.title).font(WearStyle.title).foregroundStyle(WearStyle.ink)
                                Text(item.signal.title).font(.footnote).foregroundStyle(WearStyle.secondary)
                                Label("Vezi combinațiile", systemImage: "arrow.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(WearStyle.editorialAccent)
                                if pinned.contains(item.id) {
                                    Label("Fixată", systemImage: "pin.fill")
                                        .font(.caption.weight(.medium)).foregroundStyle(WearStyle.editorialAccent)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(pinned.contains(item.id) ? "Anulează fixarea" : "Fixează sugestia", systemImage: "pin") {
                            if pinned.remove(item.id) == nil { pinned.insert(item.id) }
                        }
                        Button("Ascunde din această sesiune", systemImage: "eye.slash") { hidden.insert(item.id) }
                    }
                    Divider()
                }
            }
            .padding(WearStyle.gutter)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .navigationTitle("Redescoperă piese")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WardrobeGapSummary: View {
    let gap: ContextualWardrobeGap

    var body: some View {
        let context = gap.context
        let temperature = context.conditions.temperatureCelsius.map { "\($0) °C" }
            ?? context.conditions.temperature?.title
        let labels = [context.occasion?.title, context.season?.title, temperature, context.conditions.exposure.title]
            .compactMap { $0 }
        VStack(alignment: .leading, spacing: 6) {
            Text(labels.joined(separator: " · ")).font(.footnote.weight(.semibold))
            Text(gap.issue.title).font(.subheadline)
        }
        .foregroundStyle(WearStyle.secondary)
    }
}

private struct VersatilityView: View {
    let item: FashionToolbox.WardrobeOpportunity
    let day: CalendarDay
    let seasonal: Bool
    let styleGarment: (Garment) -> Void
    @Environment(WardrobeStore.self) private var store
    @State private var result: FashionToolbox.Versatility?
    @State private var enhancedExample: OutfitCandidate?
    @State private var choosingConditions = false
    @State private var override: FashionConditions?

    private struct SearchInput: Equatable {
        let conditions: FashionConditions
        let revision: UInt64
    }

    private var conditions: FashionConditions { override ?? .init(allSeasons: !seasonal) }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    GarmentPhoto(garment: item.garment, fullSize: true)
                        .aspectRatio(1.25, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    WearHeader(title: item.garment.title, detail: item.signal.title, eyebrow: "O piesă, mai multe ținute")
                }
            }
            .listRowBackground(WearStyle.canvas)
            Section {
                if let result {
                    if result.count == 0 {
                        Text(result.issue?.title ?? "Nu am găsit combinații suficient de potrivite.")
                    } else {
                        Text(result.approximate
                             ? "Cel puțin \(result.count) combinații potrivite găsite"
                             : "\(result.count) combinații potrivite găsite")
                            .accessibilityIdentifier("optimizer-combinations")
                        ForEach(result.examples) { FashionLookRow(candidate: $0, wardrobe: store.garments) }
                    }
                } else {
                    ProgressView("Căutăm combinații…")
                }
                if let enhancedExample {
                    FashionLookRow(candidate: enhancedExample, wardrobe: store.garments)
                }
                Button("Pornește de la această piesă", systemImage: "pin") { styleGarment(item.garment) }
                    .buttonStyle(WearButton())
                Button("Condiții pentru combinații", systemImage: "slider.horizontal.3") { choosingConditions = true }
                    .frame(minHeight: 44)
            }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle(item.garment.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosingConditions) {
            FashionConditionsSheet(day: day, onApply: { override = $0 }, conditions: conditions)
        }
        .task(id: SearchInput(conditions: conditions, revision: store.recommendationRevision)) {
            result = nil
            enhancedExample = nil
            let engine = store.recommender
            let selection = conditions
            let worker = Task.detached(priority: .userInitiated) { FashionToolbox.versatility(of: item.id, in: engine, on: day, conditions: selection) }
            let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            result = value
            if engine.usesUnifiedStylist, WearThisEnhancedSettings.hasStylingConsent {
                let context = RecommendationContext(day: day, conditions: selection)
                let response = await engine.recommend(.init(context: context, requiredIDs: [item.id],
                    shown: Set(value.examples.map(\.outfit.pieces)), limit: 1, mode: .optimizer))
                if !Task.isCancelled, engine.revision == store.recommendationRevision {
                    enhancedExample = response.candidates.first { $0.usesGemini && $0.isStrongMatch(FashionRules.qualityFloor) }
                }
            }
        }
    }
}

struct PurchasePreviewView: View {
    var gap: ContextualWardrobeGap?
    @Environment(WardrobeStore.self) private var store
    @State private var picker: PhotosPickerItem?
    @State private var preview: PurchasePreview?
    #if WEARTHIS_PRIVATE_BETA
    @State private var purchaseDraft: GarmentAttributeDraft?
    @State private var activeLoadID: UUID?
    #endif
    @State private var previewImage: UIImage?
    @State private var capture = false
    @State private var result: FashionToolbox.PurchaseAssessment?
    @State private var enhancedExample: OutfitCandidate?
    @State private var loading: Task<Void, Never>?
    @State private var comparing: Task<Void, Never>?
    @State private var added = false
    @State private var message: String?

    private var targetGap: ContextualWardrobeGap? { gap ?? store.contextualWardrobeGap }

    var body: some View {
        let photoPickerTitle = preview == nil ? "Alege o poză" : "Alege altă poză"
        return Form {
            Section {
                WearHeader(title: "Înainte să cumperi", detail: "O piesă nouă. Se potrivește garderobei tale?", eyebrow: "Before You Buy")
            }
            .listRowBackground(WearStyle.canvas)
            if let targetGap {
                Section("Ce verificăm") {
                    WardrobeGapSummary(gap: targetGap)
                }
                .accessibilityIdentifier("purchase-wardrobe-gap")
            }
            Section {
                if let previewImage {
                    Image(uiImage: previewImage).resizable().scaledToFit().frame(maxHeight: 260)
                        .frame(maxWidth: .infinity)
                        .background(WearStyle.photo, in: RoundedRectangle(cornerRadius: 24))
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .accessibilityLabel("Poza piesei pe care o verifici")
                    #if WEARTHIS_PRIVATE_BETA
                    if let preview, let purchaseDraft {
                        betaPhotoDetails(preview: preview, draft: purchaseDraft)
                            .disabled(added || loading != nil)
                        if let targetGap, targetGap.issue.gapRoles.contains(preview.garment.fashionRole) {
                            verifiedFitDetails(preview: preview)
                                .disabled(added || loading != nil)
                        }
                    }
                    #endif
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "bag").font(.system(size: 42, weight: .light))
                            .foregroundStyle(WearStyle.editorialAccent)
                            .accessibilityHidden(true)
                        Text("Adaugă fotografia piesei")
                            .font(WearStyle.title)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 150)
                    .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 24))
                }
                PhotosPicker(selection: $picker, matching: .images, preferredItemEncoding: .compatible) {
                    Label(photoPickerTitle, systemImage: "photo.on.rectangle")
                }
                    .buttonStyle(WearButton(primary: false))
                    .accessibilityIdentifier("purchase-photo")
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Fotografiază", systemImage: "camera") { capture = true }.frame(minHeight: 44)
                }
                if loading != nil { ProgressView("Pregătim poza…") }
            } footer: {
                Text("Poza rămâne în această previzualizare până alegi să o adaugi în Dulap.")
            }
            if let current = preview {
                let garment = previewBinding(for: current)
                Section("Detalii") {
                    #if !WEARTHIS_PRIVATE_BETA
                    Picker("Categorie", selection: garment.category) {
                        ForEach(GarmentCategory.importCategories) { Text($0.title).tag($0) }
                    }
                    #endif
                    TextField("Denumire (opțional)", text: garment.name)
                    #if !WEARTHIS_PRIVATE_BETA
                    Picker("Culoare", selection: garment.color) {
                        ForEach(GarmentColor.allCases) { Text($0.title).tag($0) }
                    }
                    #endif
                    GarmentSeasonLink(title: "Sezoane", suggested: garment.wrappedValue.suggestedSeasons, seasons: garment.seasons)
                    Button("Compară cu dulapul", systemImage: "sparkles", action: compare)
                        .buttonStyle(WearButton())
                        .disabled(loading != nil || comparing != nil || needsCategory)
                        .accessibilityIdentifier("purchase-compare")
                }
                .disabled(added)
            }
            if comparing != nil { ProgressView("Verificăm ce se potrivește…") }
            if let result, let garment = preview?.garment { results(result, garment: garment) }
            if preview != nil {
                Section {
                    if added {
                        Label("Piesa a fost adăugată în Dulap", systemImage: "checkmark.circle")
                            .accessibilityIdentifier("purchase-added")
                    } else {
                        Button("Adaugă în dulap", systemImage: "plus", action: add)
                            .buttonStyle(WearButton())
                            .disabled(loading != nil || comparing != nil || needsCategory)
                            .accessibilityIdentifier("purchase-add")
                        Button("Șterge previzualizarea", systemImage: "xmark", action: discard)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("purchase-discard")
                    }
                }
            }
            if let message { Text(message).foregroundStyle(WearStyle.secondary) }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle("Înainte să cumperi")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: picker) { _, selected in
            if let selected { picker = nil; prepare(.library(selected)) }
        }
        .onChange(of: preview?.garment) { _, _ in invalidateComparison() }
        .onChange(of: store.recommendationRevision) { _, _ in invalidateComparison() }
        .onChange(of: targetGap) { _, _ in invalidateComparison() }
        .onDisappear {
            loading?.cancel()
            loading = nil
            #if WEARTHIS_PRIVATE_BETA
            activeLoadID = nil
            #endif
            comparing?.cancel()
            comparing = nil
        }
        .fullScreenCover(isPresented: $capture) {
            GarmentCamera { photo in
                capture = false
                if let photo { prepare(.camera(photo)) }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private func results(_ result: FashionToolbox.PurchaseAssessment, garment: Garment) -> some View {
        Section("Previzualizare cu piesa nouă") {
            if let resolves = result.resolvesGap {
                Label(resolves ? "Piesa permite o combinație pentru cerința de mai sus."
                      : "Comparația nu a demonstrat că piesa rezolvă lipsa din dulap.",
                      systemImage: resolves ? "checkmark.circle" : "info.circle")
                    .accessibilityIdentifier("purchase-gap-verdict")
            }
            if result.combinationCount == 0 {
                Text("Nu am găsit combinații potrivite cu dulapul actual.").accessibilityIdentifier("purchase-count")
                if let issue = result.issue { Text(issue.title).font(.footnote).foregroundStyle(WearStyle.secondary) }
            } else {
                Text(result.lowerBound
                     ? "Cel puțin \(result.combinationCount) combinații găsite cu \(result.matchingOwnedIDs.count) piese din dulapul tău"
                     : "\(result.combinationCount) combinații găsite cu \(result.matchingOwnedIDs.count) piese din dulapul tău")
                    .accessibilityIdentifier("purchase-count")
                ForEach(result.examples) { candidate in
                    FashionLookRow(candidate: candidate, wardrobe: store.garments + [garment], previewID: garment.id, previewImage: previewImage)
                }
            }
            if let enhancedExample {
                FashionLookRow(candidate: enhancedExample, wardrobe: store.garments + [garment], previewID: garment.id, previewImage: previewImage)
            }
        }
        Section {
            Text(result.redundancy.title)
                .accessibilityIdentifier("purchase-redundancy")
        }
        if !result.similar.isEmpty {
            Section("Piese asemănătoare pe care le ai") {
                ForEach(result.similar) { similar in
                    HStack {
                        GarmentPhoto(garment: similar.garment).frame(width: 38, height: 48).accessibilityHidden(true)
                        Text(similar.garment.title)
                    }
                }
            }
        }
    }

    private var needsCategory: Bool {
        #if WEARTHIS_PRIVATE_BETA
        preview?.garment.category == .unknown
        #else
        false
        #endif
    }

    #if WEARTHIS_PRIVATE_BETA
    @ViewBuilder private func verifiedFitDetails(preview: PurchasePreview) -> some View {
        if UnifiedRuntime.enabled, let taxonomy = CanonicalGarmentTaxonomy.shared,
           let metadata = preview.garment.resolvedOntology, let type = metadata.typeID {
            let keys: Set<String> = ["coverage", "warmth", "wind_protection", "rain_protection", "shaft_height"]
            let attributes = taxonomy.applicableAttributes(for: type).filter { keys.contains($0.id) }
            if !attributes.isEmpty {
                Text("Completează doar detaliile pe care le poți verifica la probă sau din descrierea produsului.")
                    .font(.footnote).foregroundStyle(WearStyle.secondary)
                GarmentOntologyAttributesView(attributes: attributes, value: { metadata.attributes[$0] }) { key, evidence in
                    let binding = previewBinding(for: preview)
                    var edited = binding.wrappedValue
                    guard var facts = edited.resolvedOntology, facts.typeID == type else { return }
                    facts.attributes[key] = evidence
                    facts.conflictingPhotoFields?.remove(key)
                    edited.ontology = facts
                    binding.wrappedValue = edited
                }
            }
        }
    }

    @ViewBuilder private func betaPhotoDetails(preview: PurchasePreview, draft: GarmentAttributeDraft) -> some View {
        let garment = previewBinding(for: preview)
        let category = draft.garment.category
        let fields = draft.betaReviewFields
        let categories = ordered(draft.categoryAlternatives, allowed: GarmentCategory.importCategories)
        let colors = ordered(draft.assessment?.betaRawColorAlternatives ?? [], allowed: GarmentColor.allCases)
        let subtypes = ordered(draft.subtypeAlternatives, allowed: FashionSubtype.importOptions(for: category))
        let subtype: Binding<FashionSubtype?> = Binding {
            garment.wrappedValue.fashionAttributes?.subtype
        } set: { value in
            var adjusted = garment.wrappedValue
            adjusted.setAttribute(.subtype, value: value?.rawValue)
            garment.wrappedValue = adjusted
        }
        betaPicker(.category, selected: garment.category, choices: [(.unknown, "Alege categoria")] +
            categories.map { ($0, $0.title) }, id: "purchase-category", needsReview: fields.contains(.category))
        betaPicker(.color, selected: garment.color, choices: colors.map { ($0, $0 == .other ? "Necunoscută / altă culoare" : $0.title) },
            id: "purchase-primary-color", needsReview: fields.contains(.color))
        if subtypes.isEmpty {
            LabeledContent("Tipul piesei", value: "Necunoscut")
                .foregroundStyle(WearStyle.secondary)
                .accessibilityIdentifier("purchase-subtype")
        } else {
            betaPicker(.subtype, selected: subtype, choices: [(nil, "Necunoscut")] + subtypes.map { (Optional($0), $0.definition.title) },
                id: "purchase-subtype", needsReview: fields.contains(.subtype))
        }
    }

    private func ordered<Value: Hashable>(_ preferred: [Value], allowed: [Value]) -> [Value] {
        var seen = Set<Value>()
        let allowedSet = Set(allowed)
        return (preferred + allowed).filter { allowedSet.contains($0) && seen.insert($0).inserted }
    }

    private func betaPicker<Value: Hashable>(
        _ field: GarmentAttribute, selected: Binding<Value>, choices: [(Value, String)], id: String, needsReview: Bool
    ) -> some View {
        let value = choices.first { $0.0 == selected.wrappedValue }?.1 ?? "Necunoscut"
        return NavigationLink {
            WearSingleSelection(title: field.title, choices: choices, selected: selected, proposed: [])
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack { Text(field.title); Spacer(minLength: 8); Text(value).foregroundStyle(WearStyle.secondary) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading) { Text(field.title); Text(value).foregroundStyle(WearStyle.secondary) }
                }
                if needsReview {
                    Text("De verificat").font(.caption).foregroundStyle(WearStyle.editorialAccent)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(needsReview ? "Verifică valoarea și alege alta dacă este nevoie." : "")
        .accessibilityIdentifier(id)
    }
    #endif

    private func previewBinding(for current: PurchasePreview) -> Binding<Garment> {
        Binding {
            guard let preview, preview.saveID == current.saveID else { return current.garment }
            return preview.garment
        } set: { edited in
            guard preview?.saveID == current.saveID else { return }
            #if WEARTHIS_PRIVATE_BETA
            if var draft = purchaseDraft {
                draft.edit(edited)
                purchaseDraft = draft
                preview?.garment = draft.garment
                invalidateComparison()
                return
            }
            #endif
            preview?.garment = edited
        }
    }

    private func discard() {
        loading?.cancel()
        loading = nil
        #if WEARTHIS_PRIVATE_BETA
        activeLoadID = nil
        purchaseDraft = nil
        #endif
        invalidateComparison()
        preview = nil
        previewImage = nil
        message = nil
        added = false
    }

    private func prepare(_ source: GarmentImportSource) {
        loading?.cancel()
        invalidateComparison()
        message = nil
        #if WEARTHIS_PRIVATE_BETA
        let loadID = UUID()
        activeLoadID = loadID
        let context = store.smartImportContext
        #endif
        loading = Task {
            do {
                let photo = try await source.prepare()
                guard !Task.isCancelled else { return }
                #if WEARTHIS_PRIVATE_BETA
                guard activeLoadID == loadID else { return }
                var newPreview = PurchasePreview(photo: photo)
                var manual = newPreview.garment
                manual.category = .unknown
                manual.color = .other
                var draft = GarmentAttributeDraft(garment: manual)
                let workspace = GarmentPhotoWorkspace()
                defer { withExtendedLifetime(workspace) {} }
                if let staged = try? await Task.detached(priority: .userInitiated, operation: {
                    try StagedGarmentPhoto(photo, in: workspace.directory)
                }).value, !Task.isCancelled, activeLoadID == loadID {
                    let assessment = await context.assess(staged)
                    guard !Task.isCancelled, activeLoadID == loadID else { return }
                    if UnifiedRuntime.enabled {
                        var revised = draft.garment
                        revised.photoID = assessment.evidence.photoRevision
                        draft.edit(revised)
                    }
                    draft.updateAssessment(assessment, apply: true)
                    if assessment.modelFailed {
                        message = "Recunoașterea automată nu e disponibilă pentru această poză. Poți completa detaliile manual."
                    }
                } else if !Task.isCancelled, activeLoadID == loadID {
                    message = "Nu am putut analiza poza. Poți completa detaliile manual."
                }
                guard !Task.isCancelled, activeLoadID == loadID else { return }
                purchaseDraft = draft
                newPreview.garment = draft.garment
                #else
                let newPreview = PurchasePreview(photo: photo)
                #endif
                preview = newPreview
                previewImage = UIImage(data: newPreview.imageData)
                added = false
            } catch {
                guard !Task.isCancelled else { return }
                #if WEARTHIS_PRIVATE_BETA
                guard activeLoadID == loadID else { return }
                #endif
                message = "Poza nu a putut fi deschisă. Alege alta sau încearcă din nou."
            }
            #if WEARTHIS_PRIVATE_BETA
            guard activeLoadID == loadID else { return }
            activeLoadID = nil
            #endif
            loading = nil
        }
    }

    private func compare() {
        guard let preview else { return }
        invalidateComparison()
        let engine = store.recommender
        let day = CalendarDay.today
        let revision = store.recommendationRevision
        let gap = targetGap
        comparing = Task {
            let vectors = await store.cachedPurchaseVectors(for: preview)
            guard !Task.isCancelled else { return }
            guard revision == store.recommendationRevision else { comparing = nil; return }
            let worker = Task.detached(priority: .userInitiated) {
                FashionToolbox.assess(preview.garment, palette: preview.photo.palette, paletteEstimated: preview.photo.paletteEstimated,
                                      in: engine, on: day, visualVectors: vectors, gap: gap)
            }
            let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            guard revision == store.recommendationRevision else { comparing = nil; return }
            result = value
            if engine.usesUnifiedStylist, WearThisEnhancedSettings.hasStylingConsent {
                var profiles = engine.profiles
                if let id = preview.garment.photoID {
                    profiles[preview.garment.id] = .init(photoID: id, fingerprint: "", palette: preview.photo.palette,
                                                       status: preview.photo.paletteEstimated ? .partial : .ready)
                }
                let prospective = engine.neutralSearch(wardrobe: engine.wardrobe + [preview.garment], profiles: profiles, visualVectors: vectors)
                let context = gap?.context ?? .init(day: day, conditions: .init(allSeasons: true))
                let locks = (gap?.requiredIDs ?? []).union([preview.garment.id])
                let advice = await prospective.recommend(.init(context: context, requiredIDs: locks,
                    shown: Set(value.examples.map(\.outfit.pieces)), limit: 1, mode: .purchase))
                if !Task.isCancelled, revision == store.recommendationRevision {
                    enhancedExample = advice.candidates.first { $0.usesGemini && $0.isStrongMatch(FashionRules.qualityFloor) }
                }
            }
            guard !Task.isCancelled else { return }
            comparing = nil
        }
    }

    private func invalidateComparison() {
        comparing?.cancel()
        comparing = nil
        result = nil
        enhancedExample = nil
    }

    private func add() {
        do {
            #if WEARTHIS_PRIVATE_BETA
            guard var confirmed = preview, !needsCategory, loading == nil, !added else { return }
            if let purchaseDraft { confirmed.garment = purchaseDraft.confirmed() }
            added = try confirmed.add(to: store, evidence: purchaseDraft?.assessment?.evidence) != nil
            #else
            added = try preview?.add(to: store) != nil
            #endif
            message = nil
        } catch { message = "Piesa nu a putut fi adăugată. Încearcă din nou." }
    }
}

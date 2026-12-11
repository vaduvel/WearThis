import SwiftUI

struct OutfitFeedback: View {
    let outfit: Outfit
    let context: RecommendationContext
    @Environment(WardrobeStore.self) private var store
    @State private var failed = false
    @State private var choosingReason = false

    var body: some View {
        Group {
            if store.tasteHistory.enabled {
                feedback
            } else {
                Label("Personalizarea este oprită. O poți activa din Stilul meu.", systemImage: "pause.circle")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
                    .accessibilityIdentifier("outfit-personalization-off")
            }
        }
        .sheet(isPresented: $choosingReason) {
            NavigationStack {
                List {
                    Section("Ținuta în general") {
                        Button("Fără motiv") { dislike(because: nil) }
                            .accessibilityIdentifier("feedback-no-reason")
                        ForEach(OutfitFeedbackReason.allCases.filter { !$0.isContextual }, content: reasonButton)
                    }
                    Section("Pentru această zi și condițiile ei") {
                        ForEach(OutfitFeedbackReason.allCases.filter(\.isContextual), content: reasonButton)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(WearStyle.canvas)
                .navigationTitle("Ce ai schimba?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Închide") { choosingReason = false } } }
            }
        }
        .onChange(of: outfit) { _, _ in clearTransientFeedback() }
        .onChange(of: context) { _, _ in clearTransientFeedback() }
        .onChange(of: store.tasteHistory.enabled) { _, _ in clearTransientFeedback() }
    }

    private var feedback: some View {
        let vote = store.tasteHistory.vote(for: outfit)
        let contextFeedback = store.tasteHistory.contextFeedback(for: outfit, in: context)
        return VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { votes(vote, hasContextFeedback: contextFeedback != nil) }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) { votes(vote, hasContextFeedback: contextFeedback != nil) }
            }
            if let vote {
                if let reason = vote.reason {
                    feedbackReason(reason.title, identifier: "outfit-feedback-reason")
                }
                undo(vote, title: "Anulează votul", identifier: "outfit-undo-feedback")
            }
            if let contextFeedback, let reason = contextFeedback.reason {
                feedbackReason("Pentru această zi · \(reason.title)", identifier: "outfit-context-feedback-reason")
                undo(contextFeedback, title: "Anulează feedbackul zilei", identifier: "outfit-undo-context-feedback")
            }
            if failed {
                Text("Feedbackul nu a putut fi salvat. Încearcă din nou.")
                    .font(.footnote)
                    .foregroundStyle(WearStyle.secondary)
            }
        }
    }

    private func reasonButton(_ reason: OutfitFeedbackReason) -> some View {
        Button(reason.title) { dislike(because: reason) }
            .accessibilityIdentifier("feedback-reason-\(reason.rawValue)")
    }

    private func feedbackReason(_ title: String, identifier: String) -> some View {
        Text(title)
            .font(.footnote)
            .foregroundStyle(WearStyle.secondary)
            .accessibilityIdentifier(identifier)
    }

    private func undo(_ event: TasteEvent, title: String, identifier: String) -> some View {
        Button {
            update { try store.revokeTasteEvent(event.id) }
        } label: {
            Label(title, systemImage: "arrow.uturn.backward")
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private func votes(_ current: TasteEvent?, hasContextFeedback: Bool) -> some View {
        vote(.like, selected: current?.kind == .like, symbol: "hand.thumbsup")
        vote(.dislike, selected: current?.kind == .dislike || hasContextFeedback, symbol: "hand.thumbsdown")
    }

    private func clearTransientFeedback() {
        choosingReason = false
        failed = false
    }

    private func vote(_ vote: TasteVote, selected: Bool, symbol: String) -> some View {
        Button {
            if vote == .dislike {
                choosingReason = true
            } else {
                update { try store.vote(vote, for: outfit, on: context.day) }
            }
        } label: {
            Label(vote.title, systemImage: selected ? symbol + ".fill" : symbol)
                .font(.subheadline.weight(.semibold))
                // Margin above the accessibility minimum also survives fractional layout frames.
                .frame(minHeight: 46)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("outfit-vote-\(vote.rawValue)")
    }

    private func dislike(because reason: OutfitFeedbackReason?) {
        choosingReason = false
        update { try store.vote(.dislike, for: outfit, on: context.day, reason: reason, context: context) }
    }

    private func update(_ action: () throws -> Void) {
        do { try action(); failed = false }
        catch { failed = true }
    }
}

struct FashionToolsHome: View {
    let styleGarment: (Garment) -> Void
    let reviewPlan: (CalendarDay) -> Void
    var presentedAsSheet = true
    @Environment(\.dismiss) private var dismiss
    @Environment(WardrobeStore.self) private var store
    @State private var clearing = false
    @State private var clearFailed = false
    @State private var showingFavoriteOutfits = false

    private var observation: StyleObservation {
        StyleObservation(history: store.tasteHistory, endingOn: .today, windowDays: 30,
                         ownedIDs: Set(store.garments.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    WearHeader(title: "Stilul meu.", detail: "Stilul rămâne. Trendurile sunt opționale.", eyebrow: "Personal Fashion Intelligence")
                    NavigationLink(destination: StyleEvolutionView()) {
                        profileCard
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("fashion-style-profile")
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Colecțiile tale").font(WearStyle.title)
                            .foregroundStyle(WearStyle.ink)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.bottom, 8)
                        NavigationLink(destination: TimelessLooksView()) {
                            TimelessToolEntry()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-timeless")
                        Divider()
                        NavigationLink(destination: TimelessLooksView(section: .signature)) {
                            WearToolRow(title: "Ținutele tale semnătură", detail: "Descoperă combinațiile care te reprezintă.", symbol: "person.crop.circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-signature")
                        Divider()
                        Button { showingFavoriteOutfits = true } label: {
                            WearToolRow(title: "Ținute favorite", detail: "\(store.favoriteOutfits.count) ținute salvate", symbol: "heart")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-favorites")
                        if UnifiedRuntime.enabled {
                            Divider()
                            NavigationLink(destination: PersonalOutfitsView()) {
                                WearToolRow(title: "Ținutele mele", detail: "Compune, salvează și planifică.", symbol: "square.on.square")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("fashion-personal-outfits")
                        }
                        Divider()
                        NavigationLink(destination: WearJournalView()) {
                            WearToolRow(title: "Cum arăt", detail: "Amintiri private din ținutele purtate.", symbol: "photo.on.rectangle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-wear-journal")
                    }
                    .wearEditorialCard()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Instrumentele tale").font(WearStyle.title)
                            .accessibilityAddTraits(.isHeader)
                        NavigationLink(destination: WardrobeOptimizerView(styleGarment: styleGarment)) {
                            WearToolRow(title: "Redescoperă piese", detail: "Mai multe idei din dulapul tău.", symbol: "hanger")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-optimizer")
                        Divider()
                        NavigationLink(destination: PurchasePreviewView()) {
                            WearToolRow(title: "Înainte să cumperi", detail: "Vezi ce combinații deblochează.", symbol: "bag")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-purchase")
                        Divider()
                        NavigationLink(destination: PackingView()) {
                            WearToolRow(title: "Bagaj de călătorie", detail: "Mai puține piese, mai multe ținute.", symbol: "suitcase.rolling")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("fashion-packing")
                        if UnifiedRuntime.enabled {
                            Divider()
                            NavigationLink(destination: PackingView(capsule: true)) {
                                WearToolRow(title: "Garderobă capsulă", detail: "Salvează o selecție de piese și combinațiile ei.", symbol: "square.grid.2x2")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("fashion-capsule")
                        }
                    }
                    .wearEditorialCard()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Date și analiză").font(WearStyle.title)
                            .accessibilityAddTraits(.isHeader)
                        if UnifiedRuntime.enabled {
                            NavigationLink(destination: UnifiedProductSettings()) {
                                WearToolRow(title: "Setările tale", detail: "Aspect, inteligență și confidențialitate.", symbol: "gearshape")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("wearthis-settings")
                            Divider()
                        }
                        NavigationLink {
                            ClassificationSettings(styleGarment: styleGarment, reviewPlan: reviewPlan)
                        } label: {
                            WearToolRow(title: "Clasificare inteligentă", detail: "Fotografii și corecturile tale.", symbol: "viewfinder")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("classification-settings")
                        if let backup = LocalWardrobeBackup.forPrivateBuild {
                            Divider()
                            NavigationLink {
                                WardrobeBackupView(service: backup)
                            } label: {
                                WearToolRow(title: "Copie de siguranță", detail: "Exportă sau restaurează dulapul și jurnalul privat.",
                                            symbol: "externaldrive")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("wardrobe-backup")
                        }
                    }
                    .wearEditorialCard()
                    if !store.fashionProfiles.isEmpty {
                        Button("Șterge analiza pozelor", role: .destructive) { clearing = true }
                            .frame(minHeight: 44)
                    }
                    if clearFailed {
                        Text("Analiza nu a putut fi ștearsă. Încearcă din nou.")
                            .foregroundStyle(WearStyle.danger)
                    }
                }
                .padding(WearStyle.gutter)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .background(WearStyle.canvas.ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if presentedAsSheet {
                    ToolbarItem(placement: .cancellationAction) { Button("Închide") { dismiss() } }
                }
            }
            .sheet(isPresented: $showingFavoriteOutfits) {
                FavoriteOutfitsView(openPlan: { day in
                    showingFavoriteOutfits = false
                    reviewPlan(day)
                })
            }
            .confirmationDialog("Ștergi analiza pozelor?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Șterge analiza", role: .destructive) {
                    do { try store.clearPhotoAnalysis(); clearFailed = false }
                    catch { clearFailed = true }
                }
            } message: {
                Text("Pozele și detaliile tale rămân în Dulap. Aplicația poate analiza din nou pozele când revii.")
            }
        }
    }

    private var profileCard: some View {
        let observed = observation
        return VStack(alignment: .leading, spacing: 14) {
            WearEyebrow(text: "Profilul tău · ultimele 30 de zile")
            if !store.tasteHistory.enabled {
                Text("Profilul tău, în pauză.")
                    .font(WearStyle.display).foregroundStyle(WearStyle.ink)
                Text("Poți reactiva personalizarea oricând.")
                    .font(.subheadline).foregroundStyle(WearStyle.secondary)
            } else if observed.outfits >= 5 {
                Text("Stilul tău,")
                    .font(WearStyle.display).foregroundStyle(WearStyle.ink)
                if !observed.styles.isEmpty {
                    Text(observed.styles.prefix(2).map(\.title).joined(separator: " · "))
                        .font(WearStyle.title.italic()).foregroundStyle(WearStyle.editorialAccent)
                } else {
                    Text("în evoluție.").font(WearStyle.title.italic()).foregroundStyle(WearStyle.editorialAccent)
                }
                if !observed.colors.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { profileColors(observed.colors) }
                        VStack(alignment: .leading, spacing: 8) { profileColors(observed.colors) }
                    }
                    Text("Culori observate în alegerile tale")
                        .font(.footnote).foregroundStyle(WearStyle.secondary)
                }
                Text("\(observed.outfits) alegeri observate")
                    .font(.footnote).foregroundStyle(WearStyle.secondary)
            } else {
                Text("Stilul tău, în devenire.")
                    .font(WearStyle.display).foregroundStyle(WearStyle.ink)
                Text("Confirmă ținutele pe care le porți și spune-ne ce îți place. Profilul se construiește din alegerile tale.")
                    .font(.subheadline).foregroundStyle(WearStyle.secondary)
            }
            Label("Explorează profilul", systemImage: "arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WearStyle.editorialAccent)
                .frame(minHeight: 44)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .combine)
    }

    private func profileColors(_ colors: [GarmentColor]) -> some View {
        ForEach(Array(colors.prefix(5))) { color in
            if let swatch = FashionColor.labeled(color).first {
                Circle()
                    .fill(Color(red: Double((swatch.rgb >> 16) & 255) / 255,
                                green: Double((swatch.rgb >> 8) & 255) / 255,
                                blue: Double(swatch.rgb & 255) / 255))
                    .frame(width: 40, height: 40)
                    .overlay { Circle().strokeBorder(WearStyle.editorialStrongBorder) }
                    .accessibilityLabel(color.title)
            }
        }
    }
}

private struct UnifiedProductSettings: View {
    @AppStorage(WearThisAppearance.preferenceKey) private var appearance: WearThisAppearance = .system

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WearHeader(title: "Setările tale.", detail: "Alege cum folosești WearThis.", eyebrow: "WearThis")
                Picker("Aspect", selection: $appearance) {
                    ForEach(WearThisAppearance.allCases) { Text($0.title).tag($0) }
                }
                .tint(WearStyle.editorialAccent)
                .wearEditorialCard()
                WearThisEnhancedSettingsCard()
                if let backup = LocalWardrobeBackup.forPrivateBuild {
                    NavigationLink(destination: WardrobeBackupView(service: backup)) {
                        WearToolRow(title: "Copie de siguranță", detail: "Exportă sau restaurează datele locale.", symbol: "externaldrive")
                    }
                    .buttonStyle(.plain)
                    .wearEditorialCard()
                }
                NavigationLink(destination: StyleEvolutionView()) {
                    WearToolRow(title: "Preferințe de stil", detail: "Alege ce învață aplicația.", symbol: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                .wearEditorialCard()
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StyleEvolutionView: View {
    @Environment(WardrobeStore.self) private var store
    @State private var period = 30
    @State private var resetConfirmation = false
    @State private var failed = false

    var body: some View {
        let history = store.tasteHistory
        let today = CalendarDay.today
        let wardrobes = Dictionary(uniqueKeysWithValues: store.garments.map { ($0.id, $0.title) })
        let current = StyleObservation(history: history, endingOn: today, windowDays: period, ownedIDs: Set(wardrobes.keys))
        let previous = StyleObservation(history: history, endingOn: today, windowDays: period, before: period)
        let records = store.wearHistory.filter { $0.day >= today.adding(1 - period) && $0.day <= today }
        Form {
            Section {
                WearHeader(title: "Jurnalul tău de stil", detail: "Descoperă ce se conturează din alegerile tale.", eyebrow: "Fashion DNA")
                VStack(alignment: .leading, spacing: 10) {
                    WearEyebrow(text: "Ultimele \(period) de zile")
                    if !history.enabled {
                        Text("Personalizarea este în pauză.")
                            .font(WearStyle.title).foregroundStyle(WearStyle.ink)
                    } else if current.outfits >= 5 && !current.styles.isEmpty {
                        Text(current.styles.prefix(2).map(\.title).joined(separator: " · "))
                            .font(WearStyle.display).foregroundStyle(WearStyle.ink)
                    } else {
                        Text("Stilul tău se conturează.")
                            .font(WearStyle.title).foregroundStyle(WearStyle.ink)
                    }
                    if current.outfits >= 5 && !current.colors.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { observedColors(current.colors) }
                            VStack(alignment: .leading, spacing: 8) { observedColors(current.colors) }
                        }
                    }
                    Text("\(current.outfits) alegeri pozitive în perioada selectată")
                        .font(.footnote).foregroundStyle(WearStyle.secondary)
                    if current.outfits >= 5 {
                        let insight = journalInsight(current: current, previous: previous)
                        if let insight {
                            Divider()
                            WearEyebrow(text: "Observația perioadei")
                            Text(insight)
                                .font(.body)
                                .foregroundStyle(WearStyle.ink)
                                .accessibilityIdentifier("style-journal-insight")
                        }
                    } else {
                        ProgressView(value: Double(min(5, current.outfits)), total: 5)
                            .tint(WearStyle.editorialAccent)
                        Text("Rezumat disponibil după 5 alegeri pozitive.")
                            .font(.footnote).foregroundStyle(WearStyle.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WearStyle.muted, in: RoundedRectangle(cornerRadius: 24))
            }
            .listRowBackground(WearStyle.canvas)
            Section {
                Toggle("Sugestii personalizate", isOn: Binding(get: { store.tasteHistory.enabled }, set: { enabled in
                    update { try store.setTasteEnabled(enabled) }
                }))
                .accessibilityIdentifier("style-personalization")
            } footer: {
                Text("WearThis învață pe telefon din feedbackul și purtările confirmate. Poți opri învățarea oricând.")
            }
            Section("Alegeri recente") {
                Picker("Perioadă", selection: $period) {
                    Text("30 de zile").tag(30)
                    Text("90 de zile").tag(90)
                }
                .pickerStyle(.segmented)
                Text("\(history.events.count) alegeri înregistrate pentru profil")
                    .accessibilityIdentifier("style-evidence-count")
                LabeledContent("Ținute purtate în perioadă", value: records.count.formatted())
                if current.outfits < 5 {
                    Text("Încă învățăm ce îți place. Rezumatul apare după cinci alegeri pozitive în perioada selectată.")
                        .foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("style-sparse")
                } else {
                    if !current.colors.isEmpty { LabeledContent("Culori observate", value: current.colors.map(\.title).joined(separator: ", ")) }
                    if !current.styles.isEmpty { LabeledContent("Stiluri observate", value: current.styles.map(\.title).joined(separator: ", ")) }
                    if let occasion = current.occasion { LabeledContent("Ocazia întâlnită cel mai des", value: occasion.title) }
                    if !current.colorCombinations.isEmpty {
                        LabeledContent("Culori purtate sau apreciate împreună",
                                       value: current.colorCombinations.map { "\($0.first.title) și \($0.second.title)" }.joined(separator: ", "))
                    }
                    ForEach(current.garmentCombinations, id: \.self) { pair in
                        if let first = wardrobes[pair.first], let second = wardrobes[pair.second] {
                            LabeledContent("Piese alese împreună", value: "\(first) și \(second)")
                        }
                    }
                    ForEach(current.byOccasion, id: \.occasion) { evidence in
                        LabeledContent(evidence.occasion.title, value: "\(evidence.style.title) · \(evidence.outfits) alegeri")
                    }
                    if previous.outfits >= 5 {
                        LabeledContent("Alegeri în perioada anterioară", value: previous.outfits.formatted())
                        if let previousColor = previous.colors.first, let currentColor = current.colors.first, previousColor != currentColor {
                            Text("Culoarea cea mai frecventă a trecut de la \(previousColor.title.lowercased()) la \(currentColor.title.lowercased()).")
                        }
                    }
                }
            }
            if !history.events.isEmpty {
                Section("Feedback salvat") {
                    NavigationLink("Vezi și șterge feedbackul") {
                        List(history.events.reversed()) { event in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(event.kind.title)
                                if let reason = event.reason { Text(reason.title).font(.footnote) }
                                Text(event.timestamp.formatted(date: .abbreviated, time: .omitted))
                                    .font(.footnote).foregroundStyle(WearStyle.secondary)
                            }
                            .swipeActions {
                                Button("Șterge feedbackul", role: .destructive) { update { try store.revokeTasteEvent(event.id) } }
                            }
                            .accessibilityAction(named: Text("Șterge feedbackul")) { update { try store.revokeTasteEvent(event.id) } }
                        }
                        .navigationTitle("Feedback salvat")
                    }
                    Button("Resetează profilul", role: .destructive) { resetConfirmation = true }
                        .accessibilityIdentifier("style-reset")
                }
            }
            if failed { Text("Modificarea nu a putut fi salvată. Încearcă din nou.") }
        }
        .scrollContentBackground(.hidden)
        .background(WearStyle.canvas)
        .navigationTitle("Stilul tău")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Resetezi profilul de stil?", isPresented: $resetConfirmation, titleVisibility: .visible) {
            Button("Resetează", role: .destructive) { update { try store.resetTaste() } }
        } message: {
            Text("Profilul va învăța din alegerile pe care le faci după resetare. Purtările rămân în istoricul dulapului.")
        }
    }

    private func journalInsight(current: StyleObservation, previous: StyleObservation) -> String? {
        if previous.outfits >= 5, let old = previous.colors.first,
           let new = current.colors.first, old != new {
            return "În perioada aceasta, culoarea observată cel mai des este \(new.title.lowercased()), față de \(old.title.lowercased()) în perioada anterioară."
        }
        if let pair = current.colorCombinations.first {
            return "Ai ales împreună \(pair.first.title.lowercased()) și \(pair.second.title.lowercased()). Încearcă să redescoperi această asociere în dulapul tău."
        }
        if let style = current.styles.first {
            return "Stilul \(style.title.lowercased()) apare cel mai des în alegerile tale pozitive din perioada selectată."
        }
        return nil
    }

    private func observedColors(_ colors: [GarmentColor]) -> some View {
        ForEach(Array(colors.prefix(5))) { color in
            if let swatch = FashionColor.labeled(color).first {
                Circle()
                    .fill(Color(red: Double((swatch.rgb >> 16) & 255) / 255,
                                green: Double((swatch.rgb >> 8) & 255) / 255,
                                blue: Double(swatch.rgb & 255) / 255))
                    .frame(width: 40, height: 40)
                    .overlay { Circle().strokeBorder(WearStyle.editorialStrongBorder) }
                    .accessibilityLabel(color.title)
            }
        }
    }

    private func update(_ action: () throws -> Void) {
        do { try action(); failed = false }
        catch { failed = true }
    }
}

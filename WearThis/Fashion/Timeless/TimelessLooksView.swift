import SwiftUI

struct TimelessToolEntry: View {
    @Environment(\.locale) private var locale

    var body: some View {
        let english = locale.language.languageCode?.identifier == "en"
        WearToolRow(title: english ? "Timeless Classics" : "Clasice atemporale",
                    detail: english ? "Collections and your signature looks." : "Colecții și ținutele tale semnătură.",
                    symbol: "square.grid.2x2")
    }
}

struct TimelessLooksView: View {
    enum SectionMode { case all, signature }
    var section: SectionMode = .all
    @Environment(WardrobeStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var archive = SignatureLookArchive()
    @State private var showHidden = false
    @State private var showingFavoriteOutfits = false
    @State private var showError = false
    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private func local(_ ro: String, _ en: String) -> String { english ? en : ro }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                WearHeader(title: section == .signature ? local("Ținutele tale semnătură", "Your Signature Looks") : local("Clasice atemporale", "Timeless Classics"),
                           detail: section == .signature ? local("Combinații care se conturează din alegerile tale.", "Outfits that reflect your choices.") : local("Combinații din hainele tale, verificate în funcție de context.", "Outfits from your own wardrobe, checked for the occasion."),
                           eyebrow: "WearThis")
                Button {
                    showingFavoriteOutfits = true
                } label: {
                    WearToolRow(title: local("Ținute favorite", "Favorite outfits"),
                                detail: local("Deschide ținutele complete pe care le-ai salvat.",
                                              "Open complete outfits you’ve saved."),
                                symbol: "heart")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeless-favorite-outfits")

                if let catalog = TimelessCatalog.bundled {
                    signatureLooks
                    if section == .all { collections(catalog) }
                } else {
                    Text(local("Colecțiile nu sunt disponibile.", "Collections are unavailable."))
                }
                if showError { Text(local("Ținutele salvate nu au putut fi deschise.", "Saved looks could not be opened.")) }
            }
            .padding(WearStyle.gutter)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            do { archive = try SignatureLookFile(url: store.signatureLookFileURL).read(); showError = false }
            catch { showError = true }
        }
        .sheet(isPresented: $showingFavoriteOutfits) { FavoriteOutfitsView(english: english) }
        .accessibilityIdentifier("timeless-home")
    }

    private func collections(_ catalog: TimelessCatalog) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let collections = catalog.collections.filter { showHidden || !archive.hiddenCollections.contains($0.id) }
                .sorted { first, second in
                    let a = archive.suggestions[first.id]?.isPresent(in: store.garments) == true
                    let b = archive.suggestions[second.id]?.isPresent(in: store.garments) == true
                    return a != b ? a : first.display_name < second.display_name
                }
            ForEach(collections) { collection in
                NavigationLink {
                    TimelessCollectionView(collection: collection, catalog: catalog)
                } label: {
                    WearToolRow(title: collection.display_name,
                                detail: english ? "Explore this wardrobe collection" : collection.description_ro,
                                symbol: "square.grid.2x2")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeless-collection-\(collection.id)")
                Divider()
            }
            if !archive.hiddenCollections.isEmpty {
                Toggle(local("Afișează colecțiile ascunse", "Show hidden collections"), isOn: $showHidden)
            }
        }
    }

    private var signatureLooks: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(local("Ținutele tale semnătură", "Your Signature Looks"))
                .font(WearStyle.title).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("signature-looks")
            NavigationLink {
                SignaturePersonalView()
            } label: {
                WearToolRow(title: local("Generează o ținută semnătură", "Generate a signature look"),
                            detail: local("Alege ce vrei să porți mai des.", "Choose what you'd like to wear more often."),
                            symbol: "person.crop.circle")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("signature-generate-link")
            let existing = Set(archive.looks.map(\.combination))
            let recurring = SignatureLookArchive.recurring(from: store.wearHistory).filter {
                !existing.contains(SignatureLook.combination($0)) && $0.isComplete(in: store.garments)
            }
            let personallyMade = UnifiedRuntime.enabled ? store.personalOutfits.filter { !$0.isDraft } : []
            if archive.looks.isEmpty && recurring.isEmpty && personallyMade.isEmpty {
                Text(local("Fixează o ținută care te reprezintă. Aici apar și combinațiile purtate în cel puțin trei zile diferite.",
                           "Pin a look that feels like you. Outfits worn on at least three different days also appear here."))
                    .foregroundStyle(WearStyle.secondary)
            }
            ForEach(personallyMade) { authored in
                NavigationLink {
                    PersonalOutfitsView(initial: authored)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        SignatureLookImages(outfit: authored.selection.outfit)
                        Text(authored.name)
                        Text("Compusă de tine").font(.caption).foregroundStyle(WearStyle.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            ForEach(archive.looks.sorted { first, second in
                first.pinned != second.pinned ? first.pinned : first.id < second.id
            }) { look in
                NavigationLink {
                    TimelessSavedLookView(look: look)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        SignatureLookImages(outfit: look.outfit)
                        Text(look.isPresent(in: store.garments)
                             ? (look.pinned ? local("Fixată", "Pinned") : local("Arhivată", "Archived"))
                             : local("Arhivată · lipsesc piese", "Archived · garments unavailable"))
                    }
                }
                .buttonStyle(.plain)
            }
            ForEach(recurring, id: \.fashionSignature) { outfit in
                let look = SignatureLook(id: "recurrence:" + SignatureLook.combination(outfit), outfit: outfit,
                                         collectionID: nil, recipeIDs: [], knowledgeVersion: TimelessCatalog.bundled?.version ?? "",
                                         createdContext: .init(day: .today, occasion: outfit.occasion), origin: .recurrence,
                                         pinned: false, favorite: false, fingerprint: "")
                NavigationLink {
                    TimelessSavedLookView(look: look)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        SignatureLookImages(outfit: outfit)
                        Text(local("Purtată în zile diferite · propunere", "Worn on different days · suggestion"))
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(WearStyle.ink)
    }
}

private struct TimelessCollectionView: View {
    let collection: TimelessCatalog.Collection
    let catalog: TimelessCatalog
    @Environment(WardrobeStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var occasion: Occasion = .office
    @State private var selectedSeason: WearSeason = CalendarDay.today.season
    @State private var results: [SignatureLook] = []
    @State private var uncertainResults: [TimelessEngine.Match] = []
    @State private var status: TimelessEngine.Status?
    @State private var activeFingerprint: String?
    @State private var running: Task<Void, Never>?
    @State private var showError = false
    @State private var hidden = false
    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private func local(_ ro: String, _ en: String) -> String { english ? en : ro }

    private var context: RecommendationContext {
        .init(day: .today, occasion: occasion, conditions: .init(seasonOverride: selectedSeason, strictSeason: true))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                WearHeader(title: collection.display_name, detail: english ? nil : collection.description_ro, eyebrow: "Timeless")
                Picker(local("Ocazie", "Occasion"), selection: $occasion) {
                    ForEach(Occasion.allCases) { Text(english ? $0.rawValue : $0.title).tag($0) }
                }
                Picker(local("Sezon", "Season"), selection: $selectedSeason) {
                    ForEach(WearSeason.allCases) { Text(english ? $0.rawValue.capitalized : $0.title).tag($0) }
                }
                Button(local("Caută în dulap", "Find in my wardrobe"), systemImage: "magnifyingglass", action: search)
                    .buttonStyle(WearButton()).disabled(running != nil || store.storageUnavailable)
                    .accessibilityIdentifier("timeless-discover")
                if running != nil { ProgressView(local("Verific dulapul", "Checking wardrobe")) }
                if let status {
                    Text(statusLabel(status)).foregroundStyle(WearStyle.secondary)
                        .accessibilityIdentifier("timeless-result-status")
                }
                ForEach(results) { look in
                    NavigationLink {
                        TimelessSavedLookView(look: look)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            SignatureLookImages(outfit: look.outfit)
                            Text(local("Vezi ținuta", "View look")).foregroundStyle(WearStyle.ink)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if !uncertainResults.isEmpty {
                    Text(local("Combinații posibile", "Possible combinations"))
                        .font(.headline)
                    Text(local("Verifică detaliile pieselor în Dulap. Aceste combinații nu sunt încă validate pentru colecție.",
                               "Review garment details in your wardrobe. These combinations are not yet verified for this collection."))
                        .foregroundStyle(WearStyle.secondary)
                    ForEach(uncertainResults, id: \.identity) { match in
                        VStack(alignment: .leading, spacing: 8) {
                            SignatureLookImages(outfit: match.candidate.outfit)
                            Text(local("Necesită confirmare", "Needs confirmation"))
                                .foregroundStyle(WearStyle.secondary)
                        }
                    }
                    .accessibilityIdentifier("timeless-unverified-preview")
                }
                Button(hidden ? local("Afișează colecția", "Show collection") : local("Ascunde colecția", "Hide collection")) {
                    do {
                        let wasHidden = hidden
                        let archive = try SignatureLookFile(url: store.signatureLookFileURL).update {
                            if wasHidden { $0.hiddenCollections.remove(collection.id) }
                            else { $0.hiddenCollections.insert(collection.id) }
                        }
                        hidden = archive.hiddenCollections.contains(collection.id)
                    } catch { showError = true }
                }.frame(minHeight: 44)
                if showError { Text(local("Rezultatul nu a putut fi salvat.", "The look could not be saved.")) }
            }
            .padding(WearStyle.gutter)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onDisappear { running?.cancel(); running = nil }
        .onChange(of: context) { _, _ in load() }
        .onChange(of: store.recommendationRevision) { _, _ in load() }
    }

    private func fingerprint(_ context: RecommendationContext) -> String {
        SignatureLookFingerprint.make(wardrobe: store.garments, context: context, locks: [],
                                      taste: store.tasteHistory, version: catalog.version)
    }

    private func load() {
        running?.cancel(); running = nil
        activeFingerprint = nil; results = []; uncertainResults = []; status = nil
        do {
            let archive = try SignatureLookFile(url: store.signatureLookFileURL).read()
            hidden = archive.hiddenCollections.contains(collection.id)
            let current = fingerprint(context)
            if let prior = archive.suggestions[collection.id], prior.fingerprint == current,
               prior.isPresent(in: store.garments) {
                results = [prior]; status = .supported; activeFingerprint = current
            }
        } catch { showError = true }
    }

    private func search() {
        let context = context
        let key = fingerprint(context)
        // Reopening, changing dates within the same season, or repeated taps
        // never cause an arbitrary reroll.
        guard key != activeFingerprint else { return }
        let recommender = store.recommender
        let existing = (try? SignatureLookFile(url: store.signatureLookFileURL).read())?.suggestions[collection.id]
        running = Task {
            let engine = TimelessEngine(catalog: catalog)
            if let existing, await engine.stillSupports(existing.outfit, collectionID: collection.id,
                                                       recommender: recommender, context: context) {
                guard !Task.isCancelled, fingerprint(self.context) == key else { return }
                var stable = existing; stable.fingerprint = key
                results = [stable]; status = .supported; activeFingerprint = key
                do { try SignatureLookFile(url: store.signatureLookFileURL).update { $0.suggestions[collection.id] = stable } }
                catch { showError = true }
                running = nil
                return
            }
            let result = await engine.discover(collectionID: collection.id, recommender: recommender,
                                               request: .init(context: context, limit: 3))
            guard !Task.isCancelled, fingerprint(self.context) == key else { return }
            status = result.status
            activeFingerprint = key
            let proposed = result.matches.map { match in
                SignatureLook(id: SignatureLook.combination(match.candidate.outfit), outfit: match.candidate.outfit,
                              collectionID: collection.id, recipeIDs: match.recipeIDs.sorted(), knowledgeVersion: catalog.version,
                              createdContext: context, origin: .collection, pinned: false, favorite: false, fingerprint: key)
            }
            results = proposed
            uncertainResults = result.uncertainMatches
            if let first = proposed.first {
                do { try SignatureLookFile(url: store.signatureLookFileURL).update { $0.suggestions[collection.id] = first } }
                catch { showError = true }
            }
            running = nil
        }
    }

    private func statusLabel(_ status: TimelessEngine.Status) -> String {
        switch status {
        case .supported: local("Ținută disponibilă", "Outfit available")
        case .partial: local("Dulapul nu are toate rolurile necesare.", "Your wardrobe is missing required pieces.")
        case .uncertain: local("Lipsesc detalii confirmate despre piese.", "Some garment details haven't been confirmed.")
        case .unavailable: local("Nicio combinație verificată pentru acest context.", "No verified combination for this context.")
        }
    }
}

private struct TimelessSavedLookView: View {
    let look: SignatureLook
    @Environment(WardrobeStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var retained: SignatureLook?
    @State private var editable: OutfitSelection?
    @State private var editingAI = false
    @State private var validatedWear: Outfit?
    private enum WearFailure: Error { case noLongerEligible }
    @State private var showError = false
    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private func local(_ ro: String, _ en: String) -> String { english ? en : ro }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                WearHeader(title: local("Ținuta ta", "Your look"), detail: nil, eyebrow: "Timeless")
                WearOutfitBoard(garments: look.outfit.garments(in: store.garments),
                                occasion: look.outfit.occasion.title, layering: look.outfit.layering)
                if let retained, retained.pinned {
                    Button(local("Anulează fixarea", "Unpin"), systemImage: "pin.slash") { unpin(retained.id) }
                        .frame(minHeight: 44)
                } else {
                    Button(local("Fixează ținuta", "Pin look"), systemImage: "pin") { pinLook() }
                        .frame(minHeight: 44)
                }
                OutfitFavoriteToggle(outfit: look.outfit, english: english)
                if look.isPresent(in: store.garments) {
                    Button(local("Deschide în editor", "Open in outfit editor"), systemImage: "slider.horizontal.3") {
                        editable = .init(outfit: look.outfit)
                    }.buttonStyle(WearButton())
                } else {
                    Text(local("Piesele lipsă nu au fost înlocuite. Ținuta rămâne în arhivă.",
                               "Missing garments haven't been replaced. The look stays in your archive."))
                }
                if showError { Text(local("Modificarea nu a fost salvată.", "The change couldn't be saved.")) }
            }.padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .onAppear { reload() }
        .sheet(isPresented: Binding(get: { editable != nil }, set: { if !$0 { editable = nil } })) {
            if let editable {
                let current = RecommendationContext(day: .today, occasion: editable.outfit.occasion,
                                                    conditions: look.createdContext.conditions)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        OutfitEditor(selection: Binding(get: { self.editable ?? editable }, set: { self.editable = $0 }),
                                     choosingWithAI: $editingAI, context: current, editorialBoard: true)
                        // A manual edit does not mutate the original Signature archive.
                        OutfitWearControl(selection: editable, day: current.day,
                                          choosingWithAI: editingAI || validatedWear != editable.outfit) {
                            guard validatedWear == editable.outfit else { throw WearFailure.noLongerEligible }
                            try store.chooseToday(editable, on: current.day, editedFrom: look.outfit,
                                                  conditions: UnifiedRuntime.enabled ? current.conditions : nil)
                        }
                        .task(id: [editable.outfit.fashionSignature, String(store.recommendationRevision)]) {
                            validatedWear = nil
                            if await TimelessEngine.canWear(editable.outfit, in: store.recommender, context: current),
                               !Task.isCancelled { validatedWear = editable.outfit }
                        }
                        if validatedWear != editable.outfit {
                            Text(local("Verific dacă ținuta poate fi purtată în acest context.",
                                       "The look must pass the occasion and wardrobe checks before wearing."))
                                .font(.footnote).foregroundStyle(WearStyle.secondary)
                        }
                    }.padding(WearStyle.gutter)
                }
                .background(WearStyle.canvas.ignoresSafeArea())
            }
        }
    }

    private func reload() {
        do { retained = try SignatureLookFile(url: store.signatureLookFileURL).read().looks.first { $0.combination == look.combination } }
        catch { showError = true }
    }

    private func pinLook() {
        do {
            // Pinning a signature look retains collection context without writing a second favorite.
            try SignatureLookFile(url: store.signatureLookFileURL).update { $0.save(look, pinned: true, favorite: false) }
            reload()
        } catch { showError = true }
    }

    private func unpin(_ id: String) {
        do {
            try SignatureLookFile(url: store.signatureLookFileURL).update { $0.setPinned(id, to: false) }
            reload()
        } catch { showError = true }
    }
}

private struct SignatureLookImages: View {
    let outfit: Outfit
    @Environment(WardrobeStore.self) private var store

    var body: some View {
        let garments = outfit.garments(in: store.garments)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 4)], spacing: 4) {
            ForEach(garments) { item in
                GarmentPhoto(garment: item)
                    .frame(height: 75)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(garments.map(\.title).joined(separator: ", "))
    }
}

private struct SignaturePersonalView: View {
    @Environment(WardrobeStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var preferences = SignaturePreferences()
    @State private var occasion: Occasion = .office
    @State private var proposal: SignatureLook?
    @State private var summary: String?
    @State private var running: Task<Void, Never>?
    private var english: Bool { locale.language.languageCode?.identifier == "en" }
    private func local(_ ro: String, _ en: String) -> String { english ? en : ro }
    private var context: RecommendationContext {
        .init(day: .today, occasion: occasion,
              conditions: .init(dressCode: preferences.formality, strictSeason: true))
    }
    private var fingerprint: String {
        SignatureLookFingerprint.make(wardrobe: store.garments, context: context, locks: [],
                                      taste: store.tasteHistory, version: TimelessCatalog.bundled?.version ?? "",
                                      preferences: preferences)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WearHeader(title: local("Ținută semnătură", "Signature look"),
                           detail: local("Doar piese din dulapul tău.", "Only garments from your wardrobe."), eyebrow: "Timeless")
                Picker(local("Ocazie", "Occasion"), selection: $occasion) {
                    ForEach(Occasion.allCases) { Text(english ? $0.rawValue : $0.title).tag($0) }
                }
                Picker(local("Stil preferat", "Preferred style"), selection: $preferences.style) {
                    Text(local("Fără preferință", "No preference")).tag(nil as FashionStyle?)
                    ForEach(FashionStyle.allCases) { Text(english ? $0.rawValue.capitalized : $0.title).tag(Optional($0)) }
                }
                Picker(local("Culoare preferată", "Preferred color"), selection: $preferences.color) {
                    Text(local("Fără preferință", "No preference")).tag(nil as GarmentColor?)
                    ForEach(GarmentColor.allCases.filter { $0 != .other }) {
                        Text(english ? $0.rawValue.capitalized : $0.title).tag(Optional($0))
                    }
                }
                Picker(local("Siluetă preferată", "Preferred silhouette"), selection: $preferences.silhouette) {
                    Text(local("Fără preferință", "No preference")).tag(nil as FashionSilhouette?)
                    ForEach(FashionSilhouette.allCases) { Text(english ? $0.rawValue.capitalized : $0.title).tag(Optional($0)) }
                }
                Picker(local("Grad de eleganță preferat", "Preferred formality"), selection: $preferences.formality) {
                    Text(local("Fără preferință", "No preference")).tag(nil as FashionDressCode?)
                    ForEach(FashionDressCode.allCases) { Text(english ? $0.rawValue : $0.title).tag(Optional($0)) }
                }
                Button(local("Găsește ținuta", "Find my look"), systemImage: "magnifyingglass") { generate() }
                    .buttonStyle(WearButton()).disabled(running != nil || store.storageUnavailable)
                    .accessibilityIdentifier("signature-generate")
                if running != nil { ProgressView() }
                if let proposal {
                    NavigationLink {
                        TimelessSavedLookView(look: proposal)
                    } label: {
                        VStack(alignment: .leading) {
                            SignatureLookImages(outfit: proposal.outfit)
                            Text(local("Vezi ținuta", "View look")).foregroundStyle(WearStyle.ink)
                        }
                    }.buttonStyle(.plain)
                    .accessibilityIdentifier("signature-personal-look")
                    Button(local("Caută altă combinație", "Find a different combination")) { generate(alternate: true) }
                        .frame(minHeight: 44).disabled(running != nil)
                }
                if let summary { Text(summary).foregroundStyle(WearStyle.secondary) }
            }
            .padding(WearStyle.gutter)
        }
        .background(WearStyle.canvas.ignoresSafeArea())
        .onAppear {
            let existing = try? SignatureLookFile(url: store.signatureLookFileURL).read()
            if let choice = existing?.preferences { preferences = choice }
            if let cached = existing?.personalSuggestion { occasion = cached.outfit.occasion }
            reload()
        }
        .onChange(of: preferences) { _, value in
            do { try SignatureLookFile(url: store.signatureLookFileURL).update { $0.preferences = value } }
            catch { summary = local("Preferințele nu au fost salvate.", "Preferences were not saved.") }
            reload()
        }
        .onChange(of: occasion) { _, _ in reload() }
        .onChange(of: store.recommendationRevision) { _, _ in reload() }
        .onDisappear { running?.cancel(); running = nil }
    }

    private func reload() {
        running?.cancel(); running = nil
        let cached = (try? SignatureLookFile(url: store.signatureLookFileURL).read())?.personalSuggestion
        proposal = cached?.fingerprint == fingerprint && cached?.isPresent(in: store.garments) == true ? cached : nil
    }

    private func generate(alternate: Bool = false) {
        let context = context
        let key = fingerprint
        let previous = (try? SignatureLookFile(url: store.signatureLookFileURL).read())?.personalSuggestion
        if !alternate, proposal?.fingerprint == key { return }
        let recommender = store.recommender
        let preferred = preferences.preferredIDs(in: recommender.wardrobe)
        running = Task {
            let result = await recommender.recommend(.init(context: context, previous: alternate ? previous?.outfit : nil,
                                                           preferredIDs: preferred, limit: 3))
            guard !Task.isCancelled, fingerprint == key else { return }
            defer { running = nil }
            if !alternate, var previous, await TimelessEngine.canWear(previous.outfit, in: recommender, context: context),
               preferred.isEmpty || !previous.outfit.pieces.isDisjoint(with: preferred) {
                guard !Task.isCancelled, fingerprint == key else { return }
                previous.fingerprint = key
                persist(previous)
                return
            }
            guard let first = result.candidates.first else {
                summary = local("Nicio ținută completă pentru acest context.", "No complete outfit for this occasion.")
                return
            }
            let look = SignatureLook(id: SignatureLook.combination(first.outfit), outfit: first.outfit,
                                     collectionID: nil, recipeIDs: [], knowledgeVersion: TimelessCatalog.bundled?.version ?? "",
                                     createdContext: context, origin: .personal, pinned: false, favorite: false, fingerprint: key)
            persist(look)
        }
    }

    private func persist(_ look: SignatureLook) {
        do {
            try SignatureLookFile(url: store.signatureLookFileURL).update { $0.personalSuggestion = look }
            proposal = look; summary = nil
        } catch { summary = local("Ținuta nu a fost salvată.", "The look was not saved.") }
    }
}

import SwiftUI

@main
struct WearThisApp: App {
    @UIApplicationDelegateAdaptor(WearThisDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(WearThisAppearance.preferenceKey) private var appearance: WearThisAppearance = .system
    @State private var store: WardrobeStore
    @State private var collections = PersonalCollectionsStore()
    @State private var reminders = OfficeReminders()
    @State private var tab: Tab = .today
    @State private var requestedDay: String?
    @State private var requestedGarment: UUID?
    @State private var restoringBackup: Bool
    @State private var backupBlocked = false
    @State private var backupResult: String?

    private enum Tab { case today, wardrobe, plan, style }

    @MainActor init() {
        let pending = LocalWardrobeBackup.forPrivateBuild?.hasStartupWork == true
        _restoringBackup = State(initialValue: pending)
        // Do not open the active store while a queued restore or rollback is
        // being checked; its initializer can refresh and write its taste cache.
        if pending {
            let placeholder = URL.temporaryDirectory.appending(path: "wearthis-restore-placeholder-" + UUID().uuidString)
            _store = State(initialValue: WardrobeStore(directory: placeholder,
                semanticProvider: .init(enabled: false), importProvider: .init(enabled: false)))
        } else {
            _store = State(initialValue: Self.makeStore())
        }
    }

    private static func makeStore() -> WardrobeStore {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if FashionCLIPInput.isLabBuild {
            let variant = "v3-color-\(FashionCLIPInput.labColorPolicy.rawValue)-pair-\(FashionCLIPInput.experimentalPairPreviewEnabled ? "candidate" : "baseline")"
            let prefix = "-wearthis-adaptive-test-store="
            let testID = AdaptivePhotoStudio.enabled ? arguments.first { $0.hasPrefix(prefix) }
                .flatMap { UUID(uuidString: String($0.dropFirst(prefix.count))) } : nil
            let namespace = testID.map { "adaptive-qa-\($0.uuidString)" } ?? variant
            let directory = URL.applicationSupportDirectory.appending(path: "WearThisLab", directoryHint: .isDirectory)
                .appending(path: namespace, directoryHint: .isDirectory)
            return WardrobeStore(directory: directory,
                                 importProvider: FashionCLIPProvider(enabled: true, reclaimModelWhenIdle: true))
        }
        if arguments.contains("-wearthis-qa-empty") || arguments.contains("-wearthis-qa-seasonal-fixture") || arguments.contains("-wearthis-qa-anchor-fixture") || arguments.contains("-wearthis-qa-anchor-sparse")
            || arguments.contains("-wearthis-qa-academy-fixture") || SmartImportQA.active {
            let prefix = "-wearthis-qa-wardrobe="
            let sessionID = arguments.first { $0.hasPrefix(prefix) }
                .flatMap { UUID(uuidString: String($0.dropFirst(prefix.count))) } ?? UUID()
            let directory = URL.temporaryDirectory.appending(path: "wearthis-ui-test-\(sessionID.uuidString)", directoryHint: .isDirectory)
            let importProvider = FashionCLIPProvider(enabled: arguments.contains("-wearthis-smart-import-model"),
                                                     reclaimModelWhenIdle: true)
            // Measure the real Beta recognizer in an isolated QA sandbox. Normal
            // model-free UI fixtures and the owner's stored wardrobe are unchanged.
            #if WEARTHIS_PRIVATE_BETA
            let qaBetaProvider: MarqoBetaProvider? = SmartImportQA.active
                && arguments.contains("-wearthis-taxonomy-qa-native-marqo")
                && Bundle.main.bundleIdentifier == MarqoBetaProvider.betaBundleIdentifier
                ? MarqoBetaProvider(expectedBundleIdentifier: MarqoBetaProvider.betaBundleIdentifier) : nil
            #else
            let qaBetaProvider: MarqoBetaProvider? = nil
            #endif
            let store = WardrobeStore(directory: directory, importProvider: importProvider, betaProvider: qaBetaProvider)
            if arguments.contains("-wearthis-qa-academy-fixture"), store.garments.isEmpty {
                let fixture = [
                    Garment(name: "Cămașă albă", category: .shirts, color: .white,
                            fashionAttributes: .init(subtype: .dressShirt, formality: .smartCasual)),
                    Garment(name: "Pantaloni bleumarin", category: .trousers, color: .navy,
                            fashionAttributes: .init(subtype: .tailoredTrousers, formality: .smartCasual)),
                    Garment(name: "Mocasini maro", category: .shoes, color: .brown,
                            fashionAttributes: .init(subtype: .loafers, formality: .smartCasual))
                ]
                for garment in fixture { try? store.save(garment, photo: nil) }
                var worn = Outfit(occasion: .office, garmentIDs: fixture.map(\.id))
                worn.setWearStyle(.init(tuck: .halfTucked), for: fixture[0].id)
                try? store.chooseToday(.init(outfit: worn), on: CalendarDay.today.adding(-7))
            }
            if arguments.contains("-wearthis-qa-seasonal-fixture") {
                let fixture: [Garment] = [
                    Garment(name: "Pulover bleumarin", category: .sweaters, color: .navy, seasons: [.autumn, .winter, .spring]),
                    Garment(name: "Cămașă albă", category: .shirts, color: .white),
                    Garment(name: "Tricou crem", category: .shirts, color: .beige),
                    Garment(name: "Chinos gri", category: .trousers, color: .gray),
                    Garment(name: "Pantaloni de costum", category: .trousers, color: .navy),
                    Garment(name: "Mocasini negri", category: .shoes, color: .black),
                    Garment(name: "Sandale", category: .shoes, color: .brown, seasons: [.summer]),
                ]
                for garment in fixture { try? store.save(garment, photo: nil) }
            }
            if arguments.contains("-wearthis-qa-anchor-fixture") || arguments.contains("-wearthis-qa-anchor-sparse") {
                var fixture = [Garment(name: "Fustă roșie fluidă", category: .skirts, color: .red,
                                        fashionAttributes: FashionAttributes(subtype: .flowySkirt))]
                if arguments.contains("-wearthis-qa-anchor-fixture") {
                    fixture += [
                        Garment(name: "Cămașă albă", category: .shirts, color: .white),
                        Garment(name: "Mocasini negri", category: .shoes, color: .black)
                    ]
                }
                if arguments.contains("-wearthis-qa-layering-fixture") {
                    fixture.append(Garment(name: "Pulover de probă", category: .sweaters, color: .beige,
                                           fashionAttributes: FashionAttributes(subtype: .sweater)))
                }
                for garment in fixture { try? store.save(garment, photo: nil) }
            }
            return store
        }
        #endif
        #if WEARTHIS_UNIFIED
        if UnifiedRuntime.enabled {
            return WardrobeStore(directory: URL.applicationSupportDirectory.appending(path: "WearThisUnified", directoryHint: .isDirectory),
                                 importProvider: FashionCLIPProvider(enabled: false),
                                 betaProvider: MarqoBetaProvider(expectedBundleIdentifier: UnifiedRuntime.bundleID,
                                     embeddingCacheDirectory: URL.cachesDirectory.appending(path: "WearThisUnifiedVectors", directoryHint: .isDirectory)))
        }
        #endif
        #if WEARTHIS_PRIVATE_BETA
        if Bundle.main.bundleIdentifier == "ro.wearthis.ios.beta" {
            let store = URL.applicationSupportDirectory.appending(path: "WearThisPrivateBeta", directoryHint: .isDirectory)
            return WardrobeStore(directory: store,
                                 importProvider: FashionCLIPProvider(enabled: false),
                                 betaProvider: MarqoBetaProvider(expectedBundleIdentifier: "ro.wearthis.ios.beta",
                                     embeddingCacheDirectory: URL.cachesDirectory.appending(path: "WearThisMarqoVectors-v1", directoryHint: .isDirectory)))
        }
        #endif
        return WardrobeStore()
    }

    var body: some Scene {
        WindowGroup {
            if restoringBackup {
                ProgressView("Verificăm copia și restaurăm datele…")
                    .accessibilityIdentifier("wardrobe-backup-startup")
                    .task { await completeStartupBackup() }
            } else if backupBlocked {
                ContentUnavailableView {
                    Label("Restaurare întreruptă", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text("Am păstrat copia de revenire. Nu deschidem dulapul până la recuperare.")
                } actions: {
                    Button("Încearcă recuperarea") { restoringBackup = true }
                        .buttonStyle(WearButton())
                }
            } else {
                #if DEBUG
                tabs.preferredColorScheme(SmartImportQA.requestedAppearance ?? (UnifiedRuntime.enabled ? appearance.scheme : nil))
                #else
                tabs.preferredColorScheme(UnifiedRuntime.enabled ? appearance.scheme : nil)
                #endif
            }
        }
    }

    private func completeStartupBackup() async {
        guard let backup = LocalWardrobeBackup.forPrivateBuild else {
            store = Self.makeStore()
            restoringBackup = false
            return
        }
        let result = await Task.detached(priority: .userInitiated) { backup.completeAtStartup() }.value
        switch result {
        case .restored:
            // Derived vectors from the previous wardrobe are not part of backup.
            let vectors = UnifiedRuntime.enabled ? "WearThisUnifiedVectors" : "WearThisMarqoVectors-v1"
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: vectors, directoryHint: .isDirectory))
            store = Self.makeStore()
            collections = PersonalCollectionsStore()
            backupResult = "Copia a fost restaurată."
            backupBlocked = false
        case .recovered:
            store = Self.makeStore()
            collections = PersonalCollectionsStore()
            backupResult = "Restaurarea nu s-a încheiat. Am revenit la datele dinainte."
            backupBlocked = false
        case .blocked:
            backupBlocked = true
        case .notNeeded:
            store = Self.makeStore()
            collections = PersonalCollectionsStore()
            backupBlocked = false
        }
        restoringBackup = false
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            TodayView(requestedGarment: $requestedGarment) {
                tab = .wardrobe
            } openPlan: { day in
                showPlan(for: day.id)
            }
                .tabItem { Label("Azi", systemImage: "sun.max") }
                .tag(Tab.today)
            WardrobeView(onBuildOutfit: { garment in
                requestedGarment = garment.id
                tab = .today
            }, onReviewPlan: { day in
                showPlan(for: day.id)
            })
                .tabItem { Label("Dulap", systemImage: "tshirt") }
                .tag(Tab.wardrobe)
            PlanView(requestedDay: $requestedDay)
                .tabItem { Label("Plan", systemImage: "calendar") }
                .tag(Tab.plan)
            if FashionFeatures.pfieEnabled {
                FashionToolsHome(styleGarment: { garment in
                    requestedGarment = garment.id
                    tab = .today
                }, reviewPlan: { day in
                    showPlan(for: day.id)
                }, presentedAsSheet: false)
                    .tabItem { Label("Stilul meu", systemImage: "sparkles") }
                    .tag(Tab.style)
            }
        }
        .toolbarBackground(WearStyle.surface, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .environment(store)
        .environment(collections)
        .environment(reminders)
        .alert("Copie de siguranță", isPresented: Binding(
            get: { backupResult != nil },
            set: { if !$0 { backupResult = nil } }
        )) {
            Button("Am înțeles") { backupResult = nil }
        } message: { Text(backupResult ?? "") }
        .tint(WearStyle.editorialAccent)
        .task {
            refreshRecurringPlan()
            store.queuePhotoAnalysis()
            if UnifiedRuntime.enabled { _ = try? await store.enrichWardrobeFromPhotos(useEnhanced: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshRecurringPlan()
                store.queuePhotoAnalysis()
            } else if phase == .background {
                store.pausePhotoAnalysis()
            }
        }
        .onChange(of: store.plan) { _, _ in synchronizeReminders() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            store.releaseFashionMemory()
            WearPhotoCache.clear()
        }
        .onChange(of: store.garments) { _, _ in
            synchronizeReminders()
            store.queuePhotoAnalysis()
        }
        .onChange(of: delegate.openDay, initial: true) { _, day in
            if let day {
                showPlan(for: day)
                delegate.openDay = nil
            }
        }
    }

    private func showPlan(for day: String) {
        requestedDay = day
        tab = .plan
    }

    private func refreshRecurringPlan() {
        try? store.refreshSchedule()
        synchronizeReminders()
    }

    private func synchronizeReminders() {
        reminders.update(plan: store.plan, wardrobe: store.garments, schedule: store.schedule)
    }
}

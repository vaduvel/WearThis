import Foundation
import Observation

struct WearThisData: Codable, Equatable {
    var garments: [Garment] = []
    var plan: [PlannedLook] = []
    var drafts: [PlannedLook] = []
    var skippedDays: Set<CalendarDay> = []
    var schedule = OfficeSchedule()
    var todayChoice: PlannedLook?
    var recent: [Outfit] = []
    var wearHistory: [WearRecord] = []
    var wearJournal: [WearJournalEntry] = []
    var favoriteOutfits: [FavoriteOutfit] = []
    var personalOutfits: [PersonalOutfit]? = nil
    var fashionProfiles: [UUID: FashionImageProfile] = [:]
    var taste = TasteHistory()
    var classification = GarmentCorrectionHistory()

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        garments = try container.decodeIfPresent([Garment].self, forKey: .garments) ?? []
        plan = try container.decodeIfPresent([PlannedLook].self, forKey: .plan) ?? []
        drafts = try container.decodeIfPresent([PlannedLook].self, forKey: .drafts) ?? []
        skippedDays = try container.decodeIfPresent(Set<CalendarDay>.self, forKey: .skippedDays) ?? []
        schedule = try container.decodeIfPresent(OfficeSchedule.self, forKey: .schedule) ?? OfficeSchedule()
        todayChoice = try container.decodeIfPresent(PlannedLook.self, forKey: .todayChoice)
        recent = try container.decodeIfPresent([Outfit].self, forKey: .recent) ?? []
        fashionProfiles = try container.decodeIfPresent([UUID: FashionImageProfile].self, forKey: .fashionProfiles) ?? [:]
        favoriteOutfits = try container.decodeIfPresent([FavoriteOutfit].self, forKey: .favoriteOutfits) ?? []
        personalOutfits = try container.decodeIfPresent([PersonalOutfit].self, forKey: .personalOutfits)
        taste = try container.decodeIfPresent(TasteHistory.self, forKey: .taste) ?? TasteHistory()
        classification = try container.decodeIfPresent(GarmentCorrectionHistory.self, forKey: .classification) ?? .init()
        guard Set(garments.map(\.id)).count == garments.count else {
            throw DecodingError.dataCorruptedError(forKey: .garments, in: container, debugDescription: "Duplicate wardrobe IDs")
        }
        if let personalOutfits, Set(personalOutfits.map(\.id)).count != personalOutfits.count {
            throw DecodingError.dataCorruptedError(forKey: .personalOutfits, in: container, debugDescription: "Duplicate personal outfits")
        }
        classification.recover(garments: garments)
        wearJournal = try container.decodeIfPresent([WearJournalEntry].self, forKey: .wearJournal) ?? []
        if let recorded = try container.decodeIfPresent([WearRecord].self, forKey: .wearHistory) {
            wearHistory = recorded
        } else if let choice = todayChoice {
            wearHistory = [WearRecord(day: choice.day, outfit: choice.selection.outfit)]
            // The older store appended today's dated choice to its undated suggestions history as well.
            if recent.last == choice.selection.outfit { recent.removeLast() }
        }
    }

    var recentOutfits: [Outfit] {
        Array((recent + wearHistory.sorted { $0.day < $1.day }.map(\.outfit)).suffix(16))
    }
}

struct MarqoBackfillCursor: Codable, Equatable, Sendable {
    var lastVisited: UUID?

    func page(in ids: [UUID], maximum: Int) -> [UUID] {
        let sorted = ids.sorted { $0.uuidString < $1.uuidString }
        guard !sorted.isEmpty, maximum > 0 else { return [] }
        let start = lastVisited.flatMap { last in sorted.firstIndex { $0.uuidString > last.uuidString } } ?? 0
        return Array((sorted[start...] + sorted[..<start]).prefix(maximum))
    }
}

@MainActor
@Observable
final class WardrobeStore: TasteLearning {
    enum SelectionError: LocalizedError, Equatable {
        case incomplete, dateUnavailable
        case contextual(RecommendationIssue)

        var errorDescription: String? {
            switch self {
            case .incomplete: "Ținuta are piese lipsă sau indisponibile."
            case .dateUnavailable: "Data aleasă este indisponibilă."
            case .contextual(let issue): issue.title
            }
        }
    }

    private(set) var data = WearThisData()
    private(set) var storageUnavailable = false
    private(set) var tasteSnapshot = TasteSnapshot.empty
    private(set) var recommendationRevision: UInt64 = 0
    private(set) var contextualWardrobeGap: ContextualWardrobeGap?
    private let directory: URL
    private let manifest: URL
    private let tasteArchive: URL
    @ObservationIgnored private var tasteReplay: Task<Void, Never>?
    @ObservationIgnored private var appliedTasteHistory: TasteHistory?
    @ObservationIgnored private var photoAnalysis: Task<Void, Never>?
    @ObservationIgnored private var photoAnalysisRequested = false
    @ObservationIgnored private var preparingWardrobeEmbeddings = false
    @ObservationIgnored private let semanticProvider: FashionCLIPProvider
    @ObservationIgnored private let importProvider: FashionCLIPProvider
    @ObservationIgnored private let betaProvider: MarqoBetaProvider?
    private(set) var enrichingCanonicalWardrobe = false
    private(set) var canonicalBackfillReport: CanonicalBackfillReport?
    private(set) var canonicalBackfillFailed = false
    @ObservationIgnored private let recommendationCache = RecommendationCache()

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "WearThis", directoryHint: .isDirectory),
         semanticProvider: FashionCLIPProvider = FashionCLIPProvider(), importProvider: FashionCLIPProvider? = nil,
         betaProvider: MarqoBetaProvider? = nil) {
        self.directory = directory
        self.betaProvider = betaProvider
        // Beta recognition is import/review only. Do not initialize a second
        // image encoder or reuse legacy undo/correction evidence.
        if betaProvider != nil {
            self.semanticProvider = FashionCLIPProvider(enabled: false)
            self.importProvider = FashionCLIPProvider(enabled: false)
        } else {
            self.semanticProvider = semanticProvider
            self.importProvider = importProvider ?? (FashionFeatures.fashionCLIPEnabled
                                                     ? semanticProvider : FashionCLIPProvider(enabled: true, reclaimModelWhenIdle: true))
        }
        manifest = directory.appending(path: "wardrobe.json")
        tasteArchive = directory.appending(path: "taste-checkpoints.plist")
        do {
            data = try JSONDecoder().decode(WearThisData.self, from: Data(contentsOf: manifest))
            refreshTaste()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The first save creates the local wardrobe.
        } catch {
            storageUnavailable = true
        }
    }

    var signatureLookFileURL: URL { directory.appending(path: "signature-looks-v1.json") }

    var garments: [Garment] { data.garments }
    var availableGarments: [Garment] { garments.filter(\.isAvailable) }
    var plan: [PlannedLook] { data.plan }
    var drafts: [PlannedLook] { data.drafts }
    var schedule: OfficeSchedule { data.schedule }
    var recent: [Outfit] { data.recentOutfits }
    var wearHistory: [WearRecord] { data.wearHistory }
    var fashionProfiles: [UUID: FashionImageProfile] { data.fashionProfiles }
    var wearByGarment: [UUID: WearSummary] {
        let days = wearHistory.reduce(into: [UUID: Set<CalendarDay>]()) { days, record in
            for id in record.outfit.pieces { days[id, default: []].insert(record.day) }
        }
        return days.mapValues { WearSummary(days: $0) }
    }
    var recommender: OutfitRecommender {
        var includesVisuals = UnifiedRuntime.enabled
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        includesVisuals = includesVisuals || NeuralAppRuntime.enabled
        #endif
        let urls: [UUID: URL] = includesVisuals ? Dictionary(uniqueKeysWithValues:
            garments.compactMap { item in photoURL(for: item, thumbnail: false).map { (item.id, $0) } }) : [:]
        let foregrounds: [UUID: URL] = UnifiedRuntime.enabled && WearThisEnhancedSettings.hasStylingConsent
            ? Dictionary(uniqueKeysWithValues: garments.compactMap { item in
                guard let id = item.photoID, item.photoShowsOriginal == false, hasPhotoCutout(for: item) else { return nil }
                let url = cutoutURL(id: id, thumbnail: false, revision: item.cutoutRevision)
                return (item.id, url)
            }) : [:]
        return OutfitRecommender(wardrobe: garments, profiles: fashionProfiles, wear: wearHistory, taste: tasteSnapshot,
                                cache: recommendationCache, revision: recommendationRevision, betaProvider: betaProvider,
                                neuralPhotoURLs: urls, enhancedPhotoURLs: foregrounds)
    }

    var tasteHistory: TasteHistory { data.taste }

    var canDress: Bool { wardrobeNeed == nil }

    func recordWardrobeGap(_ issue: RecommendationIssue?, in context: RecommendationContext, keeping: Set<UUID>) {
        guard UnifiedRuntime.enabled else { return }
        contextualWardrobeGap = issue.flatMap {
            $0.gapRoles.isEmpty ? nil : .init(issue: $0, context: context, requiredIDs: keeping)
        }
    }

    var wardrobeNeed: String? {
        let categories = Set(availableGarments.map(\.fashionRole))
        let hasClothes = categories.contains(.onePiece) || (categories.contains(.top) && categories.contains(.bottom))
        if !categories.contains(.footwear) {
            return categories.isDisjoint(with: [.top, .bottom, .onePiece])
                ? "Începe cu o rochie și o pereche de pantofi sau cu un top, pantaloni ori fustă și pantofi."
                : "Adaugă o pereche de pantofi sau marchează una ca disponibilă."
        }
        if hasClothes { return nil }
        if categories.contains(.top) { return "Adaugă pantaloni sau o fustă. Poți adăuga și o rochie." }
        if categories.contains(.bottom) { return "Adaugă un top sau o cămașă. Poți adăuga și o rochie." }
        return "Adaugă o rochie sau un top și pantaloni ori fustă."
    }

    func wardrobeNeed(with garment: Garment) -> String? {
        guard garment.isAvailable else {
            return garment.isSold ? "Piesa aleasă este vândută."
                : "\(garment.title) · \(garment.availabilityTitle()). O poți marca gata de purtat în Dulap."
        }
        let categories = Set(availableGarments.filter { $0.id != garment.id }.map(\.fashionRole) + [garment.fashionRole])
        var missing: [String] = []
        if !categories.contains(.footwear) { missing.append("încălțăminte") }
        switch garment.fashionRole {
        case .top:
            if !categories.contains(.bottom) { missing.append("pantaloni sau o fustă") }
        case .bottom:
            if !categories.contains(.top) { missing.append("o bluză sau o cămașă") }
        case .onePiece:
            break
        case .unknown:
            return RecommendationIssue.needsCategory.title
        default:
            if !categories.contains(.onePiece) && !(categories.contains(.top) && categories.contains(.bottom)) {
                missing.append("o rochie sau un top cu pantaloni ori fustă")
            }
        }
        guard !missing.isEmpty else { return nil }
        return "Ca să pornești de la această piesă, adaugă în Dulap \(missing.joined(separator: " și "))."
    }

    func today(_ occasion: Occasion, on day: CalendarDay = .today, conditions: FashionConditions = .init()) -> OutfitSelection? {
        let context = RecommendationContext(day: day, occasion: occasion, conditions: conditions)
        if let saved = savedToday(occasion, on: day),
           recommender.contextualIssue(for: saved, in: context) == nil { return saved }
        if occasion == .office, let planned = plannedLook(on: day),
           let repaired = recommender.repair(planned.selection, context: context, avoiding: recent) { return repaired }
        return recommender.suggestions(for: occasion, context: context, avoiding: recent, limit: 1).first
            .map { OutfitSelection(outfit: $0) }
    }

    func savedLook(_ occasion: Occasion, on day: CalendarDay) -> PlannedLook? {
        if let choice = data.todayChoice, choice.day == day,
           choice.selection.outfit.occasion == occasion, choice.selection.outfit.isComplete(in: garments) {
            return choice
        }
        if let planned = plannedLook(on: day), planned.selection.outfit.occasion == occasion,
           planned.selection.outfit.isComplete(in: garments),
           !UnifiedRuntime.enabled || planned.requiresCategoryReview != true {
            return planned
        }
        return nil
    }

    func savedToday(_ occasion: Occasion, on day: CalendarDay) -> OutfitSelection? {
        savedLook(occasion, on: day)?.selection
    }

    func isWearing(_ selection: OutfitSelection, on day: CalendarDay = .today) -> Bool {
        wearHistory.contains { $0.day == day && $0.outfit.pieces == selection.outfit.pieces }
    }

    func wearSummary(for outfit: Outfit) -> WearSummary {
        let pieces = outfit.pieces
        return WearSummary(days: Set(wearHistory.lazy.filter { $0.outfit.pieces == pieces }.map(\.day)))
    }

    func chooseToday(_ selection: OutfitSelection, on day: CalendarDay = .today, editedFrom original: Outfit? = nil,
                     conditions: FashionConditions? = nil, at timestamp: Date = Date(), personalOutfitID: UUID? = nil) throws {
        guard selection.outfit.isComplete(in: garments) else { throw SelectionError.incomplete }
        var updated = data
        let sameLook = data.todayChoice?.day == day && data.todayChoice?.selection.outfit == selection.outfit
        let savedConditions = conditions ?? (sameLook ? data.todayChoice?.conditions : nil)
        if UnifiedRuntime.enabled, personalOutfitID == nil, let issue = recommender.contextualIssue(for: selection,
            in: .init(day: day, occasion: selection.outfit.occasion, conditions: savedConditions ?? .init())) {
            throw SelectionError.contextual(issue)
        }
        updated.todayChoice = PlannedLook(day: day, selection: selection, conditions: savedConditions,
                                          personalOutfitID: personalOutfitID)
        let outfit = selection.outfit
        let record = updated.wearHistory.firstIndex { $0.day == day && $0.outfit.pieces == outfit.pieces }
        let previouslyWorn = record.map { updated.wearHistory[$0].outfit }
        if previouslyWorn != outfit {
            let wearRecord = WearRecord(day: day, outfit: outfit)
            if let record { updated.wearHistory[record] = wearRecord }
            else { updated.wearHistory.append(wearRecord) }
            if updated.taste.enabled {
                if let previouslyWorn { updated.taste.removeWear(previouslyWorn, on: day) }
                let source = TasteHistory.wearSource(for: outfit, day: day)
                let features = tasteFeatures(outfit)
                updated.taste.record(TasteEvent(sourceAction: source, timestamp: timestamp, day: day,
                                                occasion: outfit.occasion, signature: outfit.fashionSignature, kind: .worn, features: features))
                recordComparison(from: original ?? previouslyWorn, to: outfit, on: day, at: timestamp,
                                 source: source + "/edit", history: &updated.taste)
            }
        }
        if selection.outfit.occasion == .office,
           let index = updated.plan.firstIndex(where: { $0.day == day }),
           careBlockedGarments(in: updated.plan[index].selection.outfit).isEmpty {
            let planConditions = conditions ?? updated.plan[index].conditions
            updated.plan[index] = PlannedLook(day: day, selection: selection, conditions: planConditions,
                                             personalOutfitID: personalOutfitID)
        }
        if updated != data { try commit(updated) }
    }

    func undoWear(_ outfit: Outfit, on day: CalendarDay) throws {
        let pieces = outfit.pieces
        var updated = data
        updated.wearHistory.removeAll { $0.day == day && $0.outfit.pieces == pieces }
        updated.taste.removeWear(outfit, on: day)
        if let choice = updated.todayChoice, choice.day == day, choice.selection.outfit.pieces == pieces {
            updated.todayChoice = nil
        }
        if updated != data { try commit(updated) }
    }

    func vote(_ vote: TasteVote, for outfit: Outfit, on day: CalendarDay, at timestamp: Date = Date(),
              reason: OutfitFeedbackReason? = nil, context: RecommendationContext? = nil) throws {
        guard tasteHistory.enabled else { return }
        guard outfit.isComplete(in: garments) else { throw SelectionError.incomplete }
        var updated = data
        if reason?.isContextual != true { Self.clearFavoriteTaste(for: outfit, in: &updated.taste) }
        updated.taste.setVote(vote, outfit: outfit, day: day, at: timestamp, features: tasteFeatures(outfit),
                             reason: reason, context: context.map(TasteFeedbackContext.init))
        if updated != data { try commit(updated) }
    }

    func revokeTasteEvent(_ id: UUID) throws {
        var updated = data
        updated.taste.revoke(id)
        if updated != data { try commit(updated) }
    }

    func resetTaste() throws {
        var updated = data
        updated.taste.reset()
        if updated != data { try commit(updated) }
    }

    func setTasteEnabled(_ enabled: Bool) throws {
        var updated = data
        updated.taste.enabled = enabled
        if updated != data { try commit(updated) }
    }

    private func tasteFeatures(_ outfit: Outfit) -> TasteFeatures {
        TasteFeatures(pieces: outfit.fashionPieces(in: garments, profiles: fashionProfiles), wearStyles: outfit.activeWearStyles)
    }

    private func recordComparison(from before: Outfit?, to after: Outfit, on day: CalendarDay, at timestamp: Date,
                                  source: String, history: inout TasteHistory) {
        guard history.enabled, let before, SignatureLook.combination(before) != SignatureLook.combination(after), before.occasion == after.occasion,
              before.isComplete(in: garments) else { return }
        let features = tasteFeatures(after).difference(from: tasteFeatures(before))
        history.record(TasteEvent(sourceAction: source, timestamp: timestamp, day: CalendarDay(timestamp), occasion: after.occasion,
                                  signature: after.fashionSignature, kind: .comparison, features: features, targetDay: day))
    }

    func plannedLook(on day: CalendarDay) -> PlannedLook? {
        plan.first { $0.day == day }
    }

    func draftLooks(for days: Set<CalendarDay>, conditions: FashionConditions = .init()) -> [PlannedLook] {
        draftSnapshot(for: days, conditions: conditions).generate()
    }

    func draftSnapshot(for days: Set<CalendarDay>, conditions: FashionConditions) -> FashionDrafts {
        FashionDrafts(days: days, conditions: conditions, plan: plan, drafts: drafts, history: recent, generator: recommender)
    }

    @discardableResult
    func generateDrafts(
        for days: Set<CalendarDay>, today: CalendarDay = .today, conditions: FashionConditions = .init()
    ) throws -> Set<CalendarDay> {
        let occupied = Set((plan + drafts).map(\.day))
        let dates = Set(days.filter { $0 >= today && !occupied.contains($0) })
        return try storeDraftProposals(draftLooks(for: dates, conditions: conditions), today: today)
    }

    func storeDraftProposals(_ proposals: [PlannedLook], today: CalendarDay = .today) throws -> Set<CalendarDay> {
        var occupied = Set((plan + drafts).map(\.day))
        let engine = recommender
        let suggestions = proposals.filter { look in
            look.day >= today && look.selection.outfit.isComplete(in: garments)
                && engine.contextualIssue(for: look.selection, in: .init(day: look.day, occasion: look.selection.outfit.occasion,
                    conditions: look.conditions ?? .init())) == nil && occupied.insert(look.day).inserted
        }
        guard !suggestions.isEmpty else { return [] }
        var updated = data
        updated.drafts = (drafts + suggestions).sorted { $0.day < $1.day }
        try commit(updated)
        return Set(suggestions.map(\.day))
    }

    func saveDraft(_ look: PlannedLook, editedFrom original: Outfit? = nil) throws {
        guard look.selection.outfit.isComplete(in: garments) else { throw SelectionError.incomplete }
        var updated = data
        guard let index = updated.drafts.firstIndex(where: { $0.day == look.day }) else {
            throw SelectionError.dateUnavailable
        }
        updated.drafts[index] = look
        recordCalendarComparison(look, original: original, history: &updated.taste)
        try commit(updated)
    }

    func discardDraft(on day: CalendarDay, today: CalendarDay = .today) throws {
        var updated = data
        updated.drafts.removeAll { $0.day == day }
        updated.plan = recurringPlan(for: updated, today: today)
        try commit(updated)
    }

    func publishableDrafts(today: CalendarDay = .today) -> [PlannedLook] {
        let engine = recommender
        return drafts.filter { look in
            look.day >= today && look.selection.outfit.isComplete(in: garments)
                && engine.contextualIssue(for: look.selection, in: .init(day: look.day, occasion: look.selection.outfit.occasion,
                                                                         conditions: look.conditions ?? .init())) == nil
        }
    }

    @discardableResult
    func publishDrafts(today: CalendarDay = .today) throws -> Int {
        let upcoming = publishableDrafts(today: today)
        guard !upcoming.isEmpty else { return 0 }
        try saveLooks(upcoming, clearingDrafts: true)
        return upcoming.count
    }

    func saveLooks(_ looks: [PlannedLook]) throws {
        try saveLooks(looks, clearingDrafts: false)
    }

    func editLook(_ look: PlannedLook, editedFrom original: Outfit?) throws {
        try saveLooks([look], clearingDrafts: false, editedFrom: original)
    }

    private func saveLooks(_ looks: [PlannedLook], clearingDrafts: Bool, editedFrom original: Outfit? = nil) throws {
        guard looks.allSatisfy({ $0.selection.outfit.isComplete(in: garments) }) else {
            throw SelectionError.incomplete
        }
        if UnifiedRuntime.enabled {
            let engine = recommender
            for look in looks where look.personalOutfitID == nil {
                if let issue = engine.contextualIssue(for: look.selection,
                    in: .init(day: look.day, occasion: look.selection.outfit.occasion, conditions: look.conditions ?? .init())) {
                    throw SelectionError.contextual(issue)
                }
            }
        }
        var updated = data
        for look in looks {
            updated.plan.removeAll { $0.day == look.day }
            var saved = look
            saved.recurring = false
            updated.plan.append(saved)
            updated.skippedDays.remove(look.day)
            recordCalendarComparison(look, original: original, history: &updated.taste)
        }
        if clearingDrafts {
            let days = Set(looks.map(\.day))
            updated.drafts.removeAll { days.contains($0.day) }
        }
        updated.plan.sort { $0.day < $1.day }
        try commit(updated)
    }

    func reviewPackingDates(_ looks: [PlannedLook], today: CalendarDay = .today) -> [PackingCalendarOutcome] {
        let calendar = Dictionary(grouping: plan, by: \.day)
        let draftDays = Set(drafts.map(\.day))
        let repeatedDays = Dictionary(grouping: looks, by: \.day).filter { $0.value.count > 1 }.keys
        let engine = recommender
        return Dictionary(grouping: looks, by: \.day).values.compactMap(\.first).sorted { $0.day < $1.day }.map { look in
            let state: PackingCalendarOutcome.State
            if look.day < today || !look.selection.outfit.isComplete(in: garments)
                || engine.contextualIssue(for: look.selection, in: .init(day: look.day, occasion: look.selection.outfit.occasion,
                                                                         conditions: look.conditions ?? .init())) != nil {
                state = .unavailable
            } else if draftDays.contains(look.day) || repeatedDays.contains(look.day) {
                state = .conflict
            } else if let saved = calendar[look.day]?.first {
                let same = saved.selection.outfit.pieces == look.selection.outfit.pieces
                    && saved.selection.outfit.occasion == look.selection.outfit.occasion
                state = same ? .alreadyPresent : .conflict
            } else {
                state = .ready
            }
            return PackingCalendarOutcome(day: look.day, state: state)
        }
    }

    func savePackingDates(_ looks: [PlannedLook], today: CalendarDay = .today) -> [PackingCalendarOutcome] {
        let review = reviewPackingDates(looks, today: today)
        let open = Set(review.filter { $0.state == .ready }.map(\.day))
        guard !open.isEmpty else { return review }
        let result: PackingCalendarOutcome.State
        do {
            try saveLooks(looks.filter { open.contains($0.day) })
            result = .added
        } catch {
            result = .failed
        }
        return review.map { open.contains($0.day) ? PackingCalendarOutcome(day: $0.day, state: result) : $0 }
    }

    private func recordCalendarComparison(_ look: PlannedLook, original: Outfit?, history: inout TasteHistory) {
        guard let original else { return }
        let outfit = look.selection.outfit
        let source = "calendar-edit/\(look.day.id)/\(original.feedbackSignature)/\(outfit.feedbackSignature)"
        recordComparison(from: original, to: outfit, on: look.day, at: Date(), source: source, history: &history)
    }

    func moveLook(
        from source: CalendarDay, to destination: CalendarDay, selection: OutfitSelection? = nil,
        today: CalendarDay = .today
    ) throws {
        guard let look = plannedLook(on: source), destination >= today, source != destination,
              plannedLook(on: destination) == nil,
              !drafts.contains(where: { $0.day == destination }) else { throw SelectionError.dateUnavailable }
        let movedSelection = selection ?? look.selection
        guard movedSelection == look.selection || movedSelection.outfit.isComplete(in: garments) else {
            throw SelectionError.incomplete
        }
        var updated = data
        updated.plan.removeAll { $0.day == source }
        updated.plan.append(PlannedLook(day: destination, selection: movedSelection, conditions: look.conditions,
                                       requiresCategoryReview: look.requiresCategoryReview, personalOutfitID: look.personalOutfitID))
        updated.plan.sort { $0.day < $1.day }
        updated.skippedDays.insert(source)
        updated.skippedDays.remove(destination)
        try commit(updated)
    }

    func removeLook(on day: CalendarDay) throws {
        var updated = data
        updated.plan.removeAll { $0.day == day }
        if schedule.weekdays.contains(day.weekday) { updated.skippedDays.insert(day) }
        try commit(updated)
    }

    func updateSchedule(_ schedule: OfficeSchedule, today: CalendarDay = .today) throws {
        var updated = data
        updated.schedule = schedule
        updated.plan = recurringPlan(for: updated, today: today)
        try commit(updated)
    }

    func refreshSchedule(today: CalendarDay = .today) throws {
        guard !data.schedule.weekdays.isEmpty else { return }
        var updated = data
        updated.skippedDays = updated.skippedDays.filter { $0 >= today }
        updated.plan = recurringPlan(for: updated, today: today)
        if updated != data { try commit(updated) }
    }

    func photoURL(for garment: Garment, thumbnail: Bool = true) -> URL? {
        garment.photoID.map { photoURL(id: $0, thumbnail: thumbnail) }
    }

    func photoDisplayURL(for garment: Garment, thumbnail: Bool = true, showsOriginal: Bool? = nil) -> URL? {
        guard let id = garment.photoID else { return nil }
        if (showsOriginal ?? garment.photoShowsOriginal) == false {
            let derived = cutoutURL(id: id, thumbnail: thumbnail, revision: garment.cutoutRevision)
            if FileManager.default.fileExists(atPath: derived.path) { return derived }
        }
        return photoURL(id: id, thumbnail: thumbnail)
    }

    func hasPhotoCutout(for garment: Garment) -> Bool {
        guard let id = garment.photoID, garment.photoShowsOriginal != nil else { return false }
        return FileManager.default.fileExists(atPath: cutoutURL(id: id, thumbnail: false, revision: garment.cutoutRevision).path)
    }

    func exactPhotoSource(for garment: Garment) -> URL? {
        guard let id = garment.photoID else { return nil }
        let source = originalSourceURL(id: id)
        if FileManager.default.fileExists(atPath: source.path) { return source }
        return photoURL(for: garment, thumbnail: false)
    }

    /// New immutable derivative URLs prevent cached views from showing stale cutouts.
    /// The manifest switches only after both derivatives exist.
    func applyPhotoRefinement(_ candidate: AdaptivePhotoStudio.Candidate, to garment: Garment) throws {
        var next = data
        guard let index = next.garments.firstIndex(where: { $0.id == garment.id && $0.photoID == garment.photoID
            && $0.cutoutRevision == garment.cutoutRevision }),
              let photoID = next.garments[index].photoID else { throw CocoaError(.fileReadNoSuchFile) }
        let revision = UUID()
        let full = cutoutURL(id: photoID, thumbnail: false, revision: revision)
        let small = cutoutURL(id: photoID, thumbnail: true, revision: revision)
        let thumbnail = try GarmentImages.thumbnail(from: candidate.png, preserveAlpha: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try candidate.png.write(to: full, options: .atomic)
            try thumbnail.write(to: small, options: .atomic)
            next.garments[index].cutoutRevision = revision
            next.garments[index].cutoutPhotoFraming = nil
            next.garments[index].photoShowsOriginal = false
            // The classifier and manually confirmed fields still refer to the unchanged original.
            if !candidate.imageOnly,
               let original = try? Data(contentsOf: photoURL(id: photoID, thumbnail: false), options: .mappedIfSafe) {
                next.fashionProfiles[garment.id] = GarmentImages.profile(photoID: photoID, data: original,
                    palette: candidate.palette, estimated: candidate.palette.isEmpty)
            }
            try commit(next)
        } catch {
            for file in [small, full] { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        for isSmall in [true, false] {
            let outdated = cutoutURL(id: photoID, thumbnail: isSmall, revision: garment.cutoutRevision)
            try? FileManager.default.removeItem(at: outdated)
        }
    }

    func acceptStudioRefinement(_ candidate: AdaptivePhotoStudio.Candidate,
                                to garment: Garment) throws -> AcceptedMaskColors.Proposal? {
        try applyPhotoRefinement(candidate, to: garment)
        guard candidate.imageOnly, let updated = data.garments.first(where: { $0.id == garment.id }),
              let photoID = updated.photoID else { return nil }
        return AcceptedMaskColors.evaluate(palette: candidate.palette, current: updated, acceptedToken: UUID(),
            photoRevision: photoID, isExisting: true, pairedFootwear: updated.category == .shoes && candidate.pairedFootwear)
    }

    func confirmStudioColors(_ proposal: AcceptedMaskColors.Proposal, for id: UUID,
                             approvePrimary: Bool, approveSecondary: Bool) throws -> Bool {
        var next = data
        guard let i = next.garments.firstIndex(where: { $0.id == id && $0.photoID == proposal.photoRevision }),
              let resulting = proposal.applying(to: next.garments[i], acceptedToken: proposal.acceptedToken,
                                                  approvePrimary: approvePrimary, approveSecondary: approveSecondary)
        else { return false }
        next.garments[i] = resulting
        try commit(next)
        return true
    }

    func canRestorePriorPhoto(for garment: Garment) -> Bool {
        guard let id = garment.priorPhotos?.last?.id else { return false }
        return FileManager.default.fileExists(atPath: photoURL(id: id, thumbnail: false).path)
    }

    // Restore the previous revision without rewriting either photo or reusing its
    // invalidated classification evidence. A subsequent analysis uses the restored original.
    func restorePriorPhoto(for garment: Garment) throws {
        var updated = data
        guard let index = updated.garments.firstIndex(where: { $0.id == garment.id && $0.photoID == garment.photoID }),
              let oldID = updated.garments[index].photoID,
              var prior = updated.garments[index].priorPhotos,
              let restored = prior.popLast(), restored.id != oldID,
              !updated.garments.contains(where: { $0.id != garment.id && $0.photoID == restored.id })
        else { throw CocoaError(.fileReadNoSuchFile) }
        let canonical = photoURL(id: restored.id, thumbnail: false)
        let bytes = try Data(contentsOf: canonical, options: .mappedIfSafe)
        prior.append(archivedPhoto(updated.garments[index], id: oldID))
        updated.garments[index].priorPhotos = prior
        updated.garments[index].photoID = restored.id
        updated.garments[index].photoDigest = restored.digest ?? GarmentVisualEvidence.fingerprint(bytes)
        updated.garments[index].photoShowsOriginal = restored.showsOriginal
        updated.garments[index].originalPhotoFraming = restored.originalFraming
        updated.garments[index].cutoutPhotoFraming = restored.cutoutFraming
        updated.garments[index].cutoutRevision = restored.cutoutRevision
        for field in (updated.garments[index].attributeProvenance ?? [:]).keys {
            updated.garments[index].attributeProvenance?[field]?.original = nil
        }
        updated.fashionProfiles.removeValue(forKey: garment.id)
        updated.classification.invalidate(oldID)
        updated.classification.invalidate(restored.id)
        updated.plan = recurringPlan(for: updated, today: .today)
        try commit(updated)
    }

    var smartImportContext: GarmentImportContext {
        let digests = Set(data.garments.compactMap { $0.photoDigest ?? data.fashionProfiles[$0.id]?.fingerprint })
        return .init(analyzer: .init(provider: importProvider, betaProvider: betaProvider), history: data.classification, existingDigests: digests,
                     existingPhotoURLs: garments.compactMap { photoURL(for: $0, thumbnail: false) },
                     enhanced: WearThisEnhancedImport.configured())
    }

    var classificationHistory: GarmentCorrectionHistory { data.classification }

    func setClassificationLearning(_ enabled: Bool) throws {
        var updated = data
        updated.classification.enabled = enabled
        if updated != data { try commit(updated) }
    }

    func undoClassificationCorrection(_ id: String) throws {
        var updated = data
        updated.classification.revoke(id)
        if updated != data { try commit(updated) }
    }

    func resetClassificationLearning() throws {
        var updated = data
        updated.classification.reset()
        if updated != data { try commit(updated) }
    }

    func clearClassificationAnalysis() throws {
        var updated = data
        updated.classification.clearDerived()
        for index in updated.garments.indices {
            if UnifiedRuntime.enabled, var ontology = updated.garments[index].ontology {
                ontology.discardPhotoEstimates()
                updated.garments[index].ontology = ontology.hasContent ? ontology : nil
            }
            guard var records = updated.garments[index].attributeProvenance else { continue }
            for (field, record) in records where record.original != nil {
                if record.source.isUserValue {
                    if UnifiedRuntime.enabled && record.source == .userConfirmed { continue }
                    records[field]?.original = nil
                } else {
                    updated.garments[index].setAttribute(field, value: nil)
                    records.removeValue(forKey: field)
                }
            }
            updated.garments[index].attributeProvenance = records
        }
        if updated != data { try commit(updated) }
        Task {
            await importProvider.unload()
            await betaProvider?.clearEmbeddingCache()
            await betaProvider?.unload()
        }
    }

    struct MarqoBackfillReport: Sendable {
        var eligible = 0
        var inspected = 0
        var cached = 0
        var prepared = 0
        var unavailable = 0
        var deferred = 0
        var cancelled = false
    }

    /// Optional work keeps its own cursor. It is not wardrobe data and does not
    /// overwrite an owner's records or rely on derived vectors being backed up.
    func prepareWardrobeEmbeddings() async -> MarqoBackfillReport {
        var report = MarqoBackfillReport()
        guard !storageUnavailable, !preparingWardrobeEmbeddings, let betaProvider else { return report }
        preparingWardrobeEmbeddings = true
        defer { preparingWardrobeEmbeddings = false }
        guard await betaProvider.isConfigured else { return report }
        let targets = availableGarments.compactMap { item -> (UUID, UUID, URL)? in
            guard let revision = item.photoID, let url = photoURL(for: item, thumbnail: false) else { return nil }
            return (item.id, revision, url)
        }
        let lookup = Dictionary(uniqueKeysWithValues: targets.map { ($0.0, ($0.1, $0.2)) })
        let progressURL = directory.appending(path: "marqo-backfill-cursor.json")
        var cursor = (try? Data(contentsOf: progressURL)).flatMap {
            try? JSONDecoder().decode(MarqoBackfillCursor.self, from: $0)
        } ?? .init()
        func checkpoint() {
            if let bytes = try? JSONEncoder().encode(cursor) {
                try? bytes.write(to: progressURL, options: [.atomic, .completeFileProtection])
            }
        }

        report.eligible = targets.count
        var attempts = 0
        for id in cursor.page(in: targets.map(\.0), maximum: 96) {
            guard !Task.isCancelled, !storageUnavailable,
                  ProcessInfo.processInfo.thermalState != .serious,
                  ProcessInfo.processInfo.thermalState != .critical else { report.cancelled = true; break }
            guard let (photo, url) = lookup[id],
                  garments.contains(where: { $0.id == id && $0.photoID == photo && $0.isAvailable }) else {
                cursor.lastVisited = id
                continue
            }
            // Reaching the compute budget leaves the next miss at the head of
            // the next page. A failed photo advances like any completed attempt.
            let status = await betaProvider.prepareCachedEmbedding(at: url, permitInference: attempts < 24)
            guard !Task.isCancelled else { report.cancelled = true; break }
            if case .deferred = status { break }
            cursor.lastVisited = id
            report.inspected += 1
            if !garments.contains(where: { $0.id == id && $0.photoID == photo && $0.isAvailable }) {
                if case .cached = status {} else { attempts += 1 }
            } else {
                switch status {
                case .cached: report.cached += 1
                case .prepared: report.prepared += 1; attempts += 1
                case .unavailable: report.unavailable += 1; attempts += 1
                case .deferred: break
                }
            }
            if report.inspected.isMultiple(of: 8) { checkpoint() }
            await Task.yield()
        }
        report.deferred = max(0, report.eligible - report.inspected)
        checkpoint()
        await betaProvider.unload()
        if UnifiedRuntime.enabled, report.prepared > 0 { recommendationRevision &+= 1 }
        return report
    }

    /// Only reuses existing pinned vectors. Missing/changed photos stay unknown.
    func cachedPurchaseVectors(for preview: PurchasePreview) async -> [UUID: [Float]] {
        guard let betaProvider else { return [:] }
        let revision = recommendationRevision
        var result: [UUID: [Float]] = [:]
        let photoDigest = MarqoLocalEmbeddingCache.digest(preview.photo.original)
        if let vector = await betaProvider.cachedEmbedding(photoDigest: photoDigest) {
            result[preview.garment.id] = vector
        } else { return [:] }
        let role = preview.garment.fashionRole
        let comparable = garments.filter { $0.isAvailable && $0.fashionRole == role }
        for item in comparable {
            guard !Task.isCancelled, recommendationRevision == revision else { return [:] }
            guard let url = photoURL(for: item, thumbnail: false) else { continue }
            let digest = await Task.detached(priority: .utility) { () -> String? in
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size > 0, size <= 30 * 1024 * 1024,
                      let bytes = try? Data(contentsOf: url, options: .mappedIfSafe), bytes.count == size else { return nil }
                return MarqoLocalEmbeddingCache.digest(bytes)
            }.value
            if let digest, let vector = await betaProvider.cachedEmbedding(photoDigest: digest) {
                result[item.id] = vector
            }
        }
        return !Task.isCancelled && revision == recommendationRevision ? result : [:]
    }

    func cachedAssessment(for garment: Garment) async -> GarmentPhotoAssessment? {
        guard let revision = garment.photoID,
              let evidence = data.classification.evidence(for: revision),
              let scores = await importProvider.rank(evidence),
              garments.contains(where: { $0.id == garment.id && $0.photoID == revision }) else { return nil }
        let profile = fashionProfiles[garment.id]
        return .init(evidence: evidence, scores: scores, palette: profile?.palette ?? [],
                     paletteEstimated: profile?.status != .ready, history: data.classification)
    }

    func assessSavedPhoto(_ garment: Garment) async throws -> GarmentPhotoAssessment? {
        guard let photoID = garment.photoID, let url = photoURL(for: garment, thumbnail: false) else { return nil }
        let snapshot = smartImportContext
        let profile: FashionImageProfile
        if let stored = fashionProfiles[garment.id], stored.photoID == photoID, !stored.palette.isEmpty {
            profile = stored
        } else {
            profile = try await Task.detached(priority: .userInitiated) { try GarmentImages.profile(at: url, photoID: photoID) }.value
        }
        try Task.checkCancellation()
        let cached = snapshot.history.evidence(for: photoID)
        let assessment = await snapshot.analyzer.assess(at: url, revision: photoID,
                                                        digest: garment.photoDigest ?? profile.fingerprint,
                                                        palette: profile.palette, estimated: profile.status != .ready,
                                                        cached: cached, history: snapshot.history)
        try Task.checkCancellation()
        guard garments.contains(where: { $0.id == garment.id && $0.photoID == photoID }) else { return nil }
        return assessment
    }

    struct CanonicalBackfillReport {
        var inspected = 0
        var enriched = 0
        var enhanced = 0
        var unavailable = 0
        var withMarqoEvidence = 0
        var cloudAvailable = false
        var alreadyRunning = false
    }

    /// Keep confirmed fields and re-read the item after asynchronous photo work.
    /// Committed batches survive an interrupted backfill without reprocessing.
    func enrichWardrobeFromPhotos(useEnhanced: Bool) async throws -> CanonicalBackfillReport {
        var report = CanonicalBackfillReport()
        guard UnifiedRuntime.enabled, !storageUnavailable, let taxonomy = CanonicalGarmentTaxonomy.shared else { return report }
        guard !enrichingCanonicalWardrobe else {
            report.alreadyRunning = true
            return report
        }
        enrichingCanonicalWardrobe = true
        canonicalBackfillReport = nil
        canonicalBackfillFailed = false
        defer { enrichingCanonicalWardrobe = false }
        let runtime = useEnhanced ? WearThisEnhancedImport.configured() : nil
        report.cloudAvailable = runtime != nil
        let eligible = garments.filter { item in
            guard let revision = item.photoID else { return false }
            return !item.isSold && item.category != .unknown &&
                ((item.ontology?.marqoAnalyzedPhotoID != revision && betaProvider != nil) ||
                 item.ontology?.analyzedPhotoID != revision ||
                 (runtime != nil && item.ontology?.cloudAnalyzedPhotoID != revision))
        }
        guard !eligible.isEmpty else { canonicalBackfillReport = report; return report }
        let backup = LocalWardrobeBackup.forPrivateBuild
        do {
            if let backup, backup.roots[.wardrobe] == directory { try backup.protectBeforeCanonicalEnrichment() }
        } catch {
            canonicalBackfillFailed = true
            throw error
        }
        var observations: [UUID: (UUID, MarqoBetaObservation?, GarmentOntologyMetadata?)] = [:]
        func publishBatch() throws {
            var next = data
            var updatedReport = report
            let cloudStillAuthorized = runtime?.authorizationIsCurrent() == true
            for index in next.garments.indices {
                let item = next.garments[index]
                guard let (revision, local, cloud) = observations[item.id], item.photoID == revision, !item.isSold else { continue }
                let enhanced = cloudStillAuthorized ? cloud : nil
                guard let ontology = taxonomy.mergingPhotoEvidence(for: item, revision: revision, local: local, cloud: enhanced)
                else { updatedReport.unavailable += 1; continue }
                guard ontology != item.ontology else { continue }
                next.garments[index].ontology = ontology
                updatedReport.enriched += 1
                if ontology.typeSource == .marqo || ontology.colors?.primary?.source == .marqo
                    || ontology.attributes.values.contains(where: { $0.source == .marqo }) { updatedReport.withMarqoEvidence += 1 }
                if enhanced != nil { updatedReport.enhanced += 1 }
            }
            do {
                if next != data { try commit(next) }
                observations.removeAll(keepingCapacity: true)
                report = updatedReport
                canonicalBackfillReport = updatedReport
            } catch {
                canonicalBackfillFailed = true
                throw error
            }
        }
        for item in eligible {
            if Task.isCancelled { break }
            guard let revision = item.photoID, let url = photoURL(for: item, thumbnail: false) else { continue }
            report.inspected += 1
            let local = await betaProvider?.observe(at: url)
            var cloud: GarmentOntologyMetadata?
            if let runtime, item.ontology?.cloudAnalyzedPhotoID != revision, runtime.authorizationIsCurrent() {
                let worker = Task.detached(priority: .utility) { () -> Data? in
                    guard let photo = try? GarmentImages.prepare(at: url), !photo.cutoutNeedsReview,
                          let bytes = photo.cutout else { return nil }
                    return WearThisEnhancedImport.sanitizedImage(bytes)
                }
                let image = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                if let image, !Task.isCancelled, runtime.authorizationIsCurrent(), await WearThisEnhancedLane.shared.enter() {
                    if let response = await runtime.flash(image), !response.rateLimited,
                       let proposal = await runtime.resolve(response, image: image,
                                                            local: GarmentAttributeDraft(garment: item, existing: true)),
                       !proposal.multiple {
                        cloud = proposal.taxonomyEvidence
                    }
                    await WearThisEnhancedLane.shared.leave()
                }
            }
            guard !Task.isCancelled else { break }
            observations[item.id] = (revision, local, cloud)
            if observations.count == 4 { try publishBatch() }
        }
        try publishBatch()
        return report
    }

    func affectedPlannedDates(for garment: Garment) -> [CalendarDay] {
        let wardrobe = garments.map { $0.id == garment.id ? garment : $0 }
        return plan.filter {
            $0.day >= .today && $0.selection.outfit.pieces.contains(garment.id)
                && !$0.selection.outfit.isComplete(in: wardrobe)
        }.map(\.day)
    }

    func importGarments(_ pieces: [GarmentFileImport], today: CalendarDay = .today) throws -> Int {
        var known = Set(garments.map(\.id))
        var updated = data
        var photoIDs: [UUID] = []
        do {
            for piece in pieces where piece.category != .unknown && known.insert(piece.id).inserted {
                let photoID = piece.evidence?.photoRevision ?? UUID()
                try ensureNewPhotoID(photoID)
                photoIDs.append(photoID)
                let photo = try Data(contentsOf: piece.photoURL)
                let cutout = try piece.cutoutURL.map { try Data(contentsOf: $0) }
                let source = try piece.originalSourceURL.map { try Data(contentsOf: $0, options: .mappedIfSafe) }
                try writePhoto(photo, id: photoID, cutout: cutout, originalSource: source)
                var garment = piece.reviewed ?? Garment(id: piece.id, category: piece.category, seasons: piece.seasons)
                garment.id = piece.id
                garment.category = piece.category
                garment.photoID = photoID
                garment.photoShowsOriginal = cutout == nil ? nil : piece.showsOriginal
                garment.priorPhotos = nil
                garment.addedOn = today
                garment.photoDigest = piece.evidence?.digest ?? GarmentVisualEvidence.fingerprint(photo)
                updated.garments.append(garment)
                if let evidence = piece.evidence { updated.classification.register(evidence) }
                updated.classification.recordCommittedEdits(garment, previous: nil, at: Date())
                if let palette = piece.palette {
                    updated.fashionProfiles[piece.id] = GarmentImages.profile(photoID: photoID, data: photo, palette: palette,
                                                                           estimated: piece.paletteEstimated)
                }
            }
            if !photoIDs.isEmpty {
                updated.plan = recurringPlan(for: updated, today: today)
                try commit(updated)
            }
        } catch {
            for id in photoIDs { removePhotos(id: id) }
            throw error
        }
        return photoIDs.count
    }

    func save(_ garment: Garment, photo: Data?, palette: [FashionSwatch]? = nil, paletteEstimated: Bool = false,
              evidence: GarmentVisualEvidence? = nil, cutout: Data? = nil, originalSource: Data? = nil,
              showsOriginal: Bool? = nil) throws {
        var updatedGarment = garment
        let previous = garments.first { $0.id == garment.id }
        let photoID = photo == nil ? previous?.photoID : (evidence?.photoRevision ?? UUID())
        updatedGarment.photoID = photoID
        updatedGarment.priorPhotos = previous?.priorPhotos
        if let previous, let oldID = previous.photoID, oldID != photoID {
            updatedGarment.priorPhotos = (previous.priorPhotos ?? []) + [archivedPhoto(previous, id: oldID)]
        }
        if photo != nil {
            if let photoID { try ensureNewPhotoID(photoID) }
            updatedGarment.cutoutRevision = nil
            updatedGarment.photoShowsOriginal = cutout == nil ? nil : (showsOriginal ?? false)
        } else {
            updatedGarment.photoShowsOriginal = previous?.photoShowsOriginal.map { showsOriginal ?? $0 }
        }
        updatedGarment.photoDigest = photo.map { evidence?.digest ?? GarmentVisualEvidence.fingerprint($0) } ?? previous?.photoDigest
        if let previous, previous.category != updatedGarment.category,
           let subtype = updatedGarment.fashionAttributes?.subtype,
           !FashionSubtype.importOptions(for: updatedGarment.category).contains(subtype) {
            updatedGarment.setAttribute(.subtype, value: nil)
            updatedGarment.attributeProvenance?.removeValue(forKey: .subtype)
        }
        if let previous, previous.photoID != photoID {
            for (field, record) in updatedGarment.attributeProvenance ?? [:] where record.original?.photoRevision == previous.photoID {
                if UnifiedRuntime.enabled && record.source == .userConfirmed { continue }
                updatedGarment.attributeProvenance?[field]?.original = nil
            }
        }
        updatedGarment.addedOn = previous == nil ? (garment.addedOn ?? .today) : previous?.addedOn

        do {
            if let photo, let photoID {
                try writePhoto(photo, id: photoID, cutout: cutout, originalSource: originalSource)
            }
            var updated = data
            if let index = updated.garments.firstIndex(where: { $0.id == garment.id }) {
                updated.garments[index] = updatedGarment
            } else {
                updated.garments.append(updatedGarment)
            }
            if let photo, let photoID {
                updated.fashionProfiles[garment.id] = palette.map {
                    GarmentImages.profile(photoID: photoID, data: photo, palette: $0, estimated: paletteEstimated)
                }
            }
            if let oldID = previous?.photoID, oldID != photoID { updated.classification.invalidate(oldID) }
            if let evidence, evidence.photoRevision == photoID { updated.classification.register(evidence) }
            updated.classification.recordCommittedEdits(updatedGarment, previous: previous, at: Date())
            if let previous, previous.category != updatedGarment.category {
                let affected = Set(affectedPlannedDates(for: updatedGarment))
                for index in updated.plan.indices where affected.contains(updated.plan[index].day) {
                    updated.plan[index].requiresCategoryReview = true
                }
            }
            updated.plan = recurringPlan(for: updated, today: .today)
            try commit(updated)
        } catch {
            if photo != nil, let photoID { removePhotos(id: photoID) }
            throw error
        }
    }

    func careBlockedGarments(in outfit: Outfit) -> [Garment] {
        outfit.garments(in: garments).filter { !$0.careBlockers.isEmpty }
    }

    /// Preview only. Care is not consent to remove a user's lock. After the
    /// caller explicitly unlocks unavailable items, retain every ready lock.
    func previewCareRepair(_ selection: OutfitSelection, context: RecommendationContext, avoiding: [Outfit],
                           allowingUnavailableLocks: Bool = false) -> OutfitSelection? {
        guard !careBlockedGarments(in: selection.outfit).isEmpty else { return nil }
        let unavailable = selection.keptIDs.subtracting(availableGarments.map(\.id))
        var permitted = selection
        if allowingUnavailableLocks { permitted.keptIDs.subtract(unavailable) }
        guard permitted.keptIDs.isDisjoint(with: unavailable),
              let repaired = recommender.repair(permitted, context: context, avoiding: avoiding),
              repaired.keptIDs == permitted.keptIDs,
              repaired.outfit.isComplete(in: garments) else { return nil }
        return repaired
    }

    /// Care edits update the same wardrobe manifest and recommendation
    /// revision as garment editing, never photo files or classification.
    func markGarmentReady(_ id: UUID) throws {
        var updated = data
        guard let index = updated.garments.firstIndex(where: { $0.id == id }),
              !updated.garments[index].isSold else { throw SelectionError.incomplete }
        guard !updated.garments[index].isAvailable else { return }
        updated.garments[index].markReadyToWear()
        // The existing plan now reads the ready garment; no need to rebuild
        // unrelated recurring dates just to perform the quick status change.
        try commit(updated)
    }

    func remove(_ garment: Garment) throws {
        var updated = data
        let retiredGarment = updated.garments.first { $0.id == garment.id }
        let retiredPhoto = retiredGarment?.photoID
        updated.garments.removeAll { $0.id == garment.id }
        updated.fashionProfiles.removeValue(forKey: garment.id)
        updated.classification.invalidate(retiredPhoto)
        updated.plan = recurringPlan(for: updated, today: .today)
        try commit(updated)
        let retainedPhotoIDs = Set(updated.garments.flatMap { ($0.priorPhotos ?? []).map(\.id) + [$0.photoID].compactMap { $0 } })
        let retiredIDs = (retiredGarment?.priorPhotos ?? []).map(\.id) + [retiredPhoto].compactMap { $0 }
        for id in retiredIDs where !retainedPhotoIDs.contains(id) { removePhotos(id: id) }
        if let betaProvider { Task { await betaProvider.clearEmbeddingCache() } }
    }

    func commit(_ updated: WearThisData) throws {
        guard !storageUnavailable else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: manifest, options: .atomic)
        let tasteChanged = updated.taste != data.taste
        if updated.garments != data.garments || updated.fashionProfiles != data.fashionProfiles || tasteChanged
            || updated.wearHistory != data.wearHistory || updated.recent != data.recent {
            recommendationRevision &+= 1
        }
        data = updated
        if tasteChanged { refreshTaste() }
    }

    private func refreshTaste() {
        tasteReplay?.cancel()
        tasteReplay = nil
        let history = data.taste
        let file = tasteArchive
        guard history.enabled, history.events.count >= TasteReplay.minimumHistorySize else {
            tasteSnapshot = TasteSnapshot(history: history)
            appliedTasteHistory = history
            try? FileManager.default.removeItem(at: file)
            return
        }

        // A replay can take time. Appending evidence leaves the previous
        // snapshot usable, while removal or replacement revokes it immediately.
        if appliedTasteHistory?.enabled != true || !history.events.starts(with: appliedTasteHistory?.events ?? []) {
            tasteSnapshot = .empty
            appliedTasteHistory = nil
        }
        tasteReplay = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                TasteReplay.restore(history, archive: try? Data(contentsOf: file, options: .mappedIfSafe))
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self else { return }
            self.tasteReplay = nil
            guard let result else { return }
            self.tasteSnapshot = result.snapshot
            self.appliedTasteHistory = history
            self.recommendationRevision &+= 1
            if let archive = result.archive {
                try? archive.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                var location = file
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? location.setResourceValues(values)
            }
        }
    }

    func waitForTasteReplay() async {
        await tasteReplay?.value
    }

    func queuePhotoAnalysis() {
        photoAnalysisRequested = true
        guard photoAnalysis == nil, !storageUnavailable else { return }
        photoAnalysis = Task { [weak self] in await self?.analyzePendingPhotos() }
    }

    func pausePhotoAnalysis() {
        photoAnalysisRequested = false
        photoAnalysis?.cancel()
        Task {
            await semanticProvider.unload()
            await importProvider.unload()
            await betaProvider?.unload()
        }
    }

    func releaseFashionMemory() {
        Task {
            await semanticProvider.unload()
            await importProvider.unload()
            await betaProvider?.unload()
            await recommendationCache.clear()
        }
    }

    func clearPhotoAnalysis() throws {
        var updated = data
        updated.fashionProfiles.removeAll()
        if updated != data { try commit(updated) }
        pausePhotoAnalysis()
        if let betaProvider { Task { await betaProvider.clearEmbeddingCache() } }
    }

    func retryPhotoAnalysis(_ garment: Garment) throws {
        guard garments.contains(where: { $0.id == garment.id && $0.photoID != nil }) else { return }
        var updated = data
        updated.fashionProfiles.removeValue(forKey: garment.id)
        try commit(updated)
        queuePhotoAnalysis()
    }

    func recordPhotoProfile(_ profile: FashionImageProfile, for id: UUID) throws {
        guard let garment = garments.first(where: { $0.id == id && $0.photoID == profile.photoID }),
              profile.analysisCategory.map({ $0 == garment.category }) ?? true else { return }
        var updated = data
        updated.fashionProfiles[id] = profile
        if updated != data { try commit(updated) }
    }

    private func analyzePendingPhotos() async {
        defer {
            photoAnalysis = nil
            if photoAnalysisRequested && Task.isCancelled { queuePhotoAnalysis() }
        }
        while photoAnalysisRequested && !Task.isCancelled {
            let semanticEnabled = await semanticProvider.isConfigured
            let pending = garments.filter { garment in
                guard let photoID = garment.photoID else { return false }
                return FashionImageProfile.needsAnalysis(fashionProfiles[garment.id], photoID: photoID,
                                                        category: garment.category, semanticEnabled: semanticEnabled)
            }.prefix(12)
            if pending.isEmpty { return }
            for garment in pending {
                guard !Task.isCancelled, let photoID = garment.photoID, let url = photoURL(for: garment, thumbnail: false) else { return }
                let provider = LocalGarmentEnrichment(semanticProvider: semanticProvider)
                let input = GarmentAnalysisInput(url: url, photoID: photoID, category: garment.category)
                let work = Task.detached(priority: .utility) { try await provider.enrich(input) }
                var profile = await withTaskCancellationHandler {
                    (try? await work.value) ?? FashionImageProfile(photoID: photoID, fingerprint: "", palette: [], status: .failed)
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled else { return }
                profile.analysisCategory = garment.category
                if semanticEnabled { profile.semanticRevision = FashionCLIPInput.semanticRevision }
                do {
                    try recordPhotoProfile(profile, for: garment.id)
                } catch {
                    return
                }
            }
            await Task.yield()
        }
    }

    private func photoURL(id: UUID, thumbnail: Bool) -> URL {
        directory.appending(path: "\(id.uuidString)\(thumbnail ? "-thumb" : "").jpg")
    }

    private func archivedPhoto(_ garment: Garment, id: UUID) -> GarmentPhotoArchive {
        .init(id: id, digest: garment.photoDigest, showsOriginal: garment.photoShowsOriginal,
              originalFraming: garment.originalPhotoFraming, cutoutFraming: garment.cutoutPhotoFraming, cutoutRevision: garment.cutoutRevision)
    }

    private func cutoutURL(id: UUID, thumbnail: Bool, revision: UUID? = nil) -> URL {
        let identity = revision.map { "-adaptive-\($0.uuidString)" } ?? ""
        return directory.appending(path: "\(id.uuidString)-cutout-v1\(identity)\(thumbnail ? "-thumb" : "").png")
    }

    private func originalSourceURL(id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString)-source-v1")
    }

    private func allPhotoURLs(id: UUID) -> [URL] {
        [photoURL(id: id, thumbnail: false), photoURL(id: id, thumbnail: true),
         cutoutURL(id: id, thumbnail: false), cutoutURL(id: id, thumbnail: true), originalSourceURL(id: id)]
    }

    private func ensureNewPhotoID(_ id: UUID) throws {
        guard !data.garments.contains(where: { $0.photoID == id || $0.priorPhotos?.contains(where: { $0.id == id }) == true }),
              !allPhotoURLs(id: id).contains(where: { FileManager.default.fileExists(atPath: $0.path) })
        else { throw CocoaError(.fileWriteFileExists) }
    }

    private func writePhoto(_ photo: Data, id: UUID, cutout: Data?, originalSource: Data?) throws {
        let thumbnail = try GarmentImages.thumbnail(from: photo)
        let cutoutThumbnail = try cutout.map { try GarmentImages.thumbnail(from: $0, preserveAlpha: true) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try photo.write(to: photoURL(id: id, thumbnail: false), options: .atomic)
        try thumbnail.write(to: photoURL(id: id, thumbnail: true), options: .atomic)
        if let cutout, let cutoutThumbnail {
            try cutout.write(to: cutoutURL(id: id, thumbnail: false), options: .atomic)
            try cutoutThumbnail.write(to: cutoutURL(id: id, thumbnail: true), options: .atomic)
        }
        if let originalSource, originalSource != photo {
            try originalSource.write(to: originalSourceURL(id: id), options: .atomic)
        }
    }

    private func removePhotos(id: UUID) {
        let variants = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in allPhotoURLs(id: id) + variants.filter({ $0.lastPathComponent.hasPrefix("\(id.uuidString)-cutout-v1-adaptive-") && $0.pathExtension == "png" }) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func recurringPlan(for updated: WearThisData, today: CalendarDay) -> [PlannedLook] {
        let taste: TasteSnapshot
        if updated.taste == data.taste {
            taste = tasteSnapshot
        } else if !updated.taste.enabled || updated.taste.events.count < TasteReplay.minimumHistorySize {
            taste = TasteSnapshot(history: updated.taste)
        } else if appliedTasteHistory?.enabled == true, updated.taste.events.starts(with: appliedTasteHistory?.events ?? []) {
            taste = tasteSnapshot
        } else {
            taste = .empty
        }
        let vectors: [UUID: [Float]]
        if UnifiedRuntime.enabled, let betaProvider {
            let urls = Dictionary(uniqueKeysWithValues: updated.garments.compactMap { item in
                photoURL(for: item, thumbnail: false).map { (item.id, $0) }
            })
            vectors = betaProvider.persistedUnifiedVectors(for: updated.garments.filter(\.isAvailable), urls: urls)
        } else {
            vectors = [:]
        }
        let generator = OutfitRecommender(wardrobe: updated.garments, profiles: updated.fashionProfiles,
                                          wear: updated.wearHistory, taste: taste, suppliedVectors: vectors)
        var planned = updated.plan.filter { !$0.recurring }
        let manualByDay = Dictionary(uniqueKeysWithValues: planned.map { ($0.day, $0) })
        let automatic = Dictionary(uniqueKeysWithValues: updated.plan.filter(\.recurring).map { ($0.day, $0) })
        let draftDays = Set(updated.drafts.map(\.day))
        var history = updated.recentOutfits
        let soldIDs = Set(updated.garments.filter(\.isSold).map(\.id))
        let careBlockedIDs = Set(updated.garments.filter { !$0.careBlockers.isEmpty }.map(\.id))
        for offset in 0..<28 {
            let day = today.adding(offset)
            if let manual = manualByDay[day] {
                if manual.selection.outfit.isComplete(in: updated.garments) { history.append(manual.selection.outfit) }
                continue
            }
            guard updated.schedule.weekdays.contains(day.weekday),
                  !updated.skippedDays.contains(day), !draftDays.contains(day) else { continue }
            if var existing = automatic[day] {
                let context = RecommendationContext(day: day, occasion: .office, conditions: existing.conditions ?? .init())
                let needsReevaluation = !existing.selection.outfit.isComplete(in: updated.garments)
                    || generator.contextualIssue(for: existing.selection, in: context) != nil
                if existing.requiresCategoryReview != true, needsReevaluation,
                   soldIDs.isDisjoint(with: existing.selection.outfit.pieces),
                   careBlockedIDs.isDisjoint(with: existing.selection.outfit.pieces),
                   let repaired = generator.repair(
                       existing.selection, context: context, avoiding: history
                   ) {
                    existing.selection = repaired
                }
                planned.append(existing)
                if existing.selection.outfit.isComplete(in: updated.garments) { history.append(existing.selection.outfit) }
            } else if let new = generator.suggestions(
                for: .office, context: RecommendationContext(day: day, occasion: .office), avoiding: history, limit: 1
            ).first {
                planned.append(PlannedLook(day: day, selection: OutfitSelection(outfit: new), recurring: true))
                history.append(new)
            }
        }
        return planned.sorted { $0.day < $1.day }
    }
}


extension WardrobeStore {
    var wearJournal: [WearJournalEntry] { data.wearJournal }

    func wearJournalDraft(for record: WearRecord) -> WearJournalEntry {
        if let existing = wearJournal.first(where: { $0.wearID == record.id }) { return existing }
        let names = Dictionary(uniqueKeysWithValues: record.outfit.garments(in: garments).map { ($0.id, $0.title) })
        return WearJournalEntry(record: record, garmentNames: names)
    }

    private var wearJournalDirectory: URL {
        directory.appending(path: "PrivateWearJournal", directoryHint: .isDirectory)
    }

    private func wearJournalPhotoURL(_ id: UUID) -> URL {
        wearJournalDirectory.appending(path: id.uuidString + ".jpg", directoryHint: .notDirectory)
    }

    func wearJournalPhoto(_ entry: WearJournalEntry) -> Data? {
        guard let persisted = wearJournal.first(where: { $0.id == entry.id }),
              let id = persisted.photoID else { return nil }
        return try? Data(contentsOf: wearJournalPhotoURL(id), options: .mappedIfSafe)
    }

    func saveWearJournal(_ draft: WearJournalEntry, initial: WearJournalEntry, photo: WearJournalPhotoChange) throws {
        guard draft.id == initial.id, draft.wearID == initial.wearID, draft.outfit == initial.outfit,
              draft.garmentNames == initial.garmentNames else { throw WearJournalError.competingEdit }
        let existing = wearJournal.first(where: { $0.id == draft.id })
        if let existing {
            guard existing == initial else { throw WearJournalError.competingEdit }
        } else {
            guard !wearJournal.contains(where: { $0.wearID == draft.wearID }),
                  let original = wearHistory.first(where: { $0.id == draft.wearID }),
                  original.outfit == draft.outfit else { throw WearJournalError.unknownWear }
        }
        let location = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard location.count <= 120, notes.count <= 4_000 else { throw WearJournalError.textTooLong }
        var revised = draft
        revised.location = location
        revised.notes = notes
        revised.photoID = existing?.photoID
        var newPhotoURL: URL?
        switch photo {
        case .keep: break
        case .remove: revised.photoID = nil
        case .replace(let bytes):
            let prepared = try PrivateWearJournalPhoto.prepare(bytes)
            let id = UUID()
            let destination = wearJournalPhotoURL(id)
            var directory = wearJournalDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try prepared.write(to: destination, options: [.atomic, .completeFileProtection])
            newPhotoURL = destination
            revised.photoID = id
        }
        var updated = data
        if let i = updated.wearJournal.firstIndex(where: { $0.id == revised.id }) {
            updated.wearJournal[i] = revised
        } else {
            updated.wearJournal.append(revised)
        }
        // Unrelated note/photo edits must not resurrect reset or revoked feedback.
        if existing?.feedback != revised.feedback || (revised.feedback != nil &&
            revised.feedback?.reaction == .wrongFormality && existing?.occasion != revised.occasion) {
            let source = "journal-feedback/" + revised.id.uuidString
            for event in updated.taste.events.filter({ $0.sourceAction == source }) { updated.taste.revoke(event.id) }
            if updated.taste.enabled, let feedback = revised.feedback, feedback.usable, let reaction = feedback.reaction,
               revised.outfit.pieces.isSubset(of: Set(garments.map(\.id))) {
                let features = tasteFeatures(revised.outfit)
                updated.taste.record(TasteEvent(sourceAction: source, timestamp: Date(), day: revised.day,
                    occasion: revised.occasion, signature: revised.outfit.fashionSignature,
                    kind: reaction == .likedStyle ? .like : .dislike, features: features,
                    targetDay: revised.day, reason: reaction.reason, context: feedback.recordedContext))
            }
        }
        do { try commit(updated) }
        catch {
            if let newPhotoURL { try? FileManager.default.removeItem(at: newPhotoURL) }
            throw error
        }
        if let old = existing?.photoID, old != revised.photoID {
            try? FileManager.default.removeItem(at: wearJournalPhotoURL(old))
        }
    }

    func removeWearJournal(_ id: UUID) throws {
        guard let entry = wearJournal.first(where: { $0.id == id }) else { return }
        var updated = data
        updated.wearJournal.removeAll { $0.id == id }
        for event in updated.taste.events.filter({ $0.sourceAction == "journal-feedback/" + id.uuidString }) {
            updated.taste.revoke(event.id)
        }
        try commit(updated)
        if let photoID = entry.photoID { try? FileManager.default.removeItem(at: wearJournalPhotoURL(photoID)) }
    }
}

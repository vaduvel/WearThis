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

@MainActor
@Observable
final class WardrobeStore {
    enum SelectionError: Error { case incomplete, dateUnavailable }

    private(set) var data = WearThisData()
    private(set) var storageUnavailable = false
    private let directory: URL
    private let manifest: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "WearThis", directoryHint: .isDirectory)) {
        self.directory = directory
        manifest = directory.appending(path: "wardrobe.json")
        do {
            data = try JSONDecoder().decode(WearThisData.self, from: Data(contentsOf: manifest))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The first save creates the local wardrobe.
        } catch {
            storageUnavailable = true
        }
    }

    var garments: [Garment] { data.garments }
    var availableGarments: [Garment] { garments.filter(\.isAvailable) }
    var plan: [PlannedLook] { data.plan }
    var drafts: [PlannedLook] { data.drafts }
    var schedule: OfficeSchedule { data.schedule }
    var recent: [Outfit] { data.recentOutfits }
    var wearHistory: [WearRecord] { data.wearHistory }
    var wearByGarment: [UUID: WearSummary] {
        let days = wearHistory.reduce(into: [UUID: Set<CalendarDay>]()) { days, record in
            for id in record.outfit.pieces { days[id, default: []].insert(record.day) }
        }
        return days.mapValues { WearSummary(days: $0) }
    }
    var recommender: OutfitRecommender { OutfitRecommender(wardrobe: garments) }

    var canDress: Bool { wardrobeNeed == nil }

    var wardrobeNeed: String? {
        let categories = Set(availableGarments.map(\.category.outfitCategory))
        let hasClothes = categories.contains(.dress) || (categories.contains(.top) && categories.contains(.bottom))
        if !categories.contains(.shoes) {
            return categories.isDisjoint(with: [.top, .bottom, .dress])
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
            return garment.isSold ? "Piesa aleasă este vândută." : "Marchează piesa aleasă ca disponibilă în Dulap."
        }
        let categories = Set(availableGarments.map(\.category.outfitCategory))
        var missing: [String] = []
        if !categories.contains(.shoes) { missing.append("încălțăminte") }
        switch garment.category.outfitCategory {
        case .top:
            if !categories.contains(.bottom) { missing.append("pantaloni sau o fustă") }
        case .bottom:
            if !categories.contains(.top) { missing.append("o bluză sau o cămașă") }
        case .dress:
            break
        default:
            if !categories.contains(.dress) && !(categories.contains(.top) && categories.contains(.bottom)) {
                missing.append("o rochie sau un top cu pantaloni ori fustă")
            }
        }
        guard !missing.isEmpty else { return nil }
        return "Ca să pornești de la această piesă, adaugă în Dulap \(missing.joined(separator: " și "))."
    }

    func today(_ occasion: Occasion, on day: CalendarDay = .today) -> OutfitSelection? {
        if let choice = data.todayChoice, choice.day == day,
           choice.selection.outfit.occasion == occasion, choice.selection.outfit.isComplete(in: garments) {
            return choice.selection
        }
        if occasion == .office, let planned = plannedLook(on: day) {
            if planned.selection.outfit.isComplete(in: garments) { return planned.selection }
            if let repaired = recommender.repair(planned.selection, avoiding: recent) { return repaired }
        }
        return recommender.suggestions(for: occasion, avoiding: recent, limit: 1).first
            .map { OutfitSelection(outfit: $0) }
    }

    func isWearing(_ selection: OutfitSelection, on day: CalendarDay = .today) -> Bool {
        wearHistory.contains { $0.day == day && $0.outfit.pieces == selection.outfit.pieces }
    }

    func wearSummary(for outfit: Outfit) -> WearSummary {
        let pieces = outfit.pieces
        return WearSummary(days: Set(wearHistory.lazy.filter { $0.outfit.pieces == pieces }.map(\.day)))
    }

    func chooseToday(_ selection: OutfitSelection, on day: CalendarDay = .today) throws {
        guard selection.outfit.isComplete(in: garments) else { throw SelectionError.incomplete }
        var updated = data
        updated.todayChoice = PlannedLook(day: day, selection: selection)
        if !isWearing(selection, on: day) {
            updated.wearHistory.append(WearRecord(day: day, outfit: selection.outfit))
        }
        if selection.outfit.occasion == .office,
           let index = updated.plan.firstIndex(where: { $0.day == day }) {
            updated.plan[index] = PlannedLook(day: day, selection: selection)
        }
        if updated != data { try commit(updated) }
    }

    func undoWear(_ outfit: Outfit, on day: CalendarDay) throws {
        let pieces = outfit.pieces
        var updated = data
        updated.wearHistory.removeAll { $0.day == day && $0.outfit.pieces == pieces }
        if let choice = updated.todayChoice, choice.day == day, choice.selection.outfit.pieces == pieces {
            updated.todayChoice = nil
        }
        if updated != data { try commit(updated) }
    }

    func plannedLook(on day: CalendarDay) -> PlannedLook? {
        plan.first { $0.day == day }
    }

    func draftLooks(for days: Set<CalendarDay>) -> [PlannedLook] {
        let weeks = Set(days.map(\.weekStart))
        let otherLooks = (plan + drafts).filter { look in
            weeks.contains(look.day.weekStart) && !days.contains(look.day)
                && look.selection.outfit.isComplete(in: garments)
        }.sorted { $0.day < $1.day }
        var history = recent + otherLooks.map(\.selection.outfit)
        var drafts: [PlannedLook] = []
        for day in days.sorted() {
            if let planned = plannedLook(on: day), planned.selection.outfit.isComplete(in: garments) {
                drafts.append(planned)
                history.append(planned.selection.outfit)
            } else if let outfit = recommender.suggestions(for: .office, avoiding: history, limit: 1).first {
                drafts.append(PlannedLook(day: day, selection: OutfitSelection(outfit: outfit)))
                history.append(outfit)
            }
        }
        return drafts
    }

    func generateDrafts(for days: Set<CalendarDay>, today: CalendarDay = .today) throws {
        let occupied = Set((plan + drafts).map(\.day))
        let dates = Set(days.filter { $0 >= today && !occupied.contains($0) })
        let suggestions = draftLooks(for: dates)
        guard !suggestions.isEmpty else { return }
        var updated = data
        updated.drafts = (drafts + suggestions).sorted { $0.day < $1.day }
        try commit(updated)
    }

    func saveDraft(_ look: PlannedLook) throws {
        guard look.selection.outfit.isComplete(in: garments) else { throw SelectionError.incomplete }
        var updated = data
        guard let index = updated.drafts.firstIndex(where: { $0.day == look.day }) else {
            throw SelectionError.dateUnavailable
        }
        updated.drafts[index] = look
        try commit(updated)
    }

    func discardDraft(on day: CalendarDay, today: CalendarDay = .today) throws {
        var updated = data
        updated.drafts.removeAll { $0.day == day }
        updated.plan = recurringPlan(for: updated, today: today)
        try commit(updated)
    }

    @discardableResult
    func publishDrafts(today: CalendarDay = .today) throws -> Int {
        let upcoming = drafts.filter { $0.day >= today && $0.selection.outfit.isComplete(in: garments) }
        guard !upcoming.isEmpty else { return 0 }
        try saveLooks(upcoming, clearingDrafts: true)
        return upcoming.count
    }

    func saveLooks(_ looks: [PlannedLook]) throws {
        try saveLooks(looks, clearingDrafts: false)
    }

    private func saveLooks(_ looks: [PlannedLook], clearingDrafts: Bool) throws {
        guard looks.allSatisfy({ $0.selection.outfit.isComplete(in: garments) }) else {
            throw SelectionError.incomplete
        }
        var updated = data
        for look in looks {
            updated.plan.removeAll { $0.day == look.day }
            updated.plan.append(PlannedLook(day: look.day, selection: look.selection))
            updated.skippedDays.remove(look.day)
        }
        if clearingDrafts {
            let days = Set(looks.map(\.day))
            updated.drafts.removeAll { days.contains($0.day) }
        }
        updated.plan.sort { $0.day < $1.day }
        try commit(updated)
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
        updated.plan.append(PlannedLook(day: destination, selection: movedSelection))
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

    func importGarments(_ pieces: [GarmentFileImport], today: CalendarDay = .today) throws -> Int {
        var known = Set(garments.map(\.id))
        var updated = data
        var photoIDs: [UUID] = []
        do {
            for piece in pieces where known.insert(piece.id).inserted {
                let photoID = UUID()
                photoIDs.append(photoID)
                try writePhoto(Data(contentsOf: piece.photoURL), id: photoID)
                updated.garments.append(Garment(
                    id: piece.id, category: piece.category, photoID: photoID, addedOn: today
                ))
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

    func save(_ garment: Garment, photo: Data?) throws {
        var updatedGarment = garment
        let previous = garments.first { $0.id == garment.id }
        let photoID = photo == nil ? previous?.photoID : UUID()
        updatedGarment.photoID = photoID
        updatedGarment.addedOn = previous == nil ? (garment.addedOn ?? .today) : previous?.addedOn

        do {
            if let photo, let photoID {
                try writePhoto(photo, id: photoID)
            }
            var updated = data
            if let index = updated.garments.firstIndex(where: { $0.id == garment.id }) {
                updated.garments[index] = updatedGarment
            } else {
                updated.garments.append(updatedGarment)
            }
            updated.plan = recurringPlan(for: updated, today: .today)
            try commit(updated)
        } catch {
            if photo != nil, let photoID { removePhotos(id: photoID) }
            throw error
        }

        if let oldID = previous?.photoID, oldID != photoID { removePhotos(id: oldID) }
    }

    func remove(_ garment: Garment) throws {
        var updated = data
        updated.garments.removeAll { $0.id == garment.id }
        updated.plan = recurringPlan(for: updated, today: .today)
        try commit(updated)
        if let photoID = garment.photoID { removePhotos(id: photoID) }
    }

    func commit(_ updated: WearThisData) throws {
        guard !storageUnavailable else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: manifest, options: .atomic)
        data = updated
    }

    private func photoURL(id: UUID, thumbnail: Bool) -> URL {
        directory.appending(path: "\(id.uuidString)\(thumbnail ? "-thumb" : "").jpg")
    }

    private func writePhoto(_ photo: Data, id: UUID) throws {
        let thumbnail = try GarmentImages.thumbnail(from: photo)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try photo.write(to: photoURL(id: id, thumbnail: false), options: .atomic)
        try thumbnail.write(to: photoURL(id: id, thumbnail: true), options: .atomic)
    }

    private func removePhotos(id: UUID) {
        try? FileManager.default.removeItem(at: photoURL(id: id, thumbnail: false))
        try? FileManager.default.removeItem(at: photoURL(id: id, thumbnail: true))
    }

    private func recurringPlan(for updated: WearThisData, today: CalendarDay) -> [PlannedLook] {
        let generator = OutfitRecommender(wardrobe: updated.garments)
        var planned = updated.plan.filter { !$0.recurring }
        let manualByDay = Dictionary(uniqueKeysWithValues: planned.map { ($0.day, $0) })
        let automatic = Dictionary(uniqueKeysWithValues: updated.plan.filter(\.recurring).map { ($0.day, $0) })
        let draftDays = Set(updated.drafts.map(\.day))
        var history = updated.recentOutfits
        let soldIDs = Set(updated.garments.filter(\.isSold).map(\.id))
        for offset in 0..<28 {
            let day = today.adding(offset)
            if let manual = manualByDay[day] {
                if manual.selection.outfit.isComplete(in: updated.garments) { history.append(manual.selection.outfit) }
                continue
            }
            guard updated.schedule.weekdays.contains(day.weekday),
                  !updated.skippedDays.contains(day), !draftDays.contains(day) else { continue }
            if var existing = automatic[day] {
                if !existing.selection.outfit.isComplete(in: updated.garments),
                   soldIDs.isDisjoint(with: existing.selection.outfit.pieces),
                   let repaired = generator.repair(existing.selection, avoiding: history) {
                    existing.selection = repaired
                }
                planned.append(existing)
                if existing.selection.outfit.isComplete(in: updated.garments) { history.append(existing.selection.outfit) }
            } else if let new = generator.suggestions(for: .office, avoiding: history, limit: 1).first {
                planned.append(PlannedLook(day: day, selection: OutfitSelection(outfit: new), recurring: true))
                history.append(new)
            }
        }
        return planned.sorted { $0.day < $1.day }
    }
}

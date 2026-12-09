import Foundation
import Testing
import UserNotifications
@testable import WearThis

struct WearThisTests {
    @Test func garmentSearchMatchesRomanianTextAndCombinesTerms() {
        let garment = Garment(name: "Cămașă cu dungi", category: .shirts, color: .green)
        let oldGarment = Garment(category: .layer, color: .navy)

        #expect(garment.matchesSearch(["CAMASA", "verde"]))
        #expect(garment.matchesSearch(["bluze", "dungi"]))
        #expect(!garment.matchesSearch(["camasa", "negru"]))
        #expect(oldGarment.matchesSearch(["sacou", "bleumarin"]))
        #expect(garment.matchesSearch([]))
    }

    @Test func regeneratingKeepsBlouseAndReplacesTrousersAndShoes() throws {
        let wardrobe = exampleWardrobe()
        let original = Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id])
        let generator = OutfitRecommender(wardrobe: wardrobe)
        let result = try #require(
            generator.suggestions(for: .office, keeping: [wardrobe[0].id], changing: original).first
        )

        #expect(result.isComplete(in: wardrobe))
        #expect(result.garmentIDs.contains(wardrobe[0].id))
        #expect(result.garmentIDs.contains(wardrobe[3].id))
        #expect(result.garmentIDs.contains(wardrobe[5].id))
        #expect(Set(result.garmentIDs).intersection(original.garmentIDs) == [wardrobe[0].id])
    }

    @Test func regenerationSupportsTwoKeptPiecesAndAnEntirelyNewOutfit() throws {
        let wardrobe = exampleWardrobe()
        let old = Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id])
        let generator = OutfitRecommender(wardrobe: wardrobe)
        let locked: Set<UUID> = [wardrobe[0].id, wardrobe[2].id]

        let partial = try #require(generator.suggestions(for: .office, keeping: locked, changing: old).first)
        #expect(Set(partial.garmentIDs).intersection(old.garmentIDs) == locked)
        let full = try #require(generator.suggestions(for: .office, changing: old).first)
        #expect(Set(full.garmentIDs).isDisjoint(with: old.garmentIDs))
    }

    @Test func singleReplacementLeavesEveryOtherPieceAndRespectsLocks() {
        let wardrobe = exampleWardrobe()
        let ids = [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id]
        var selection = OutfitSelection(outfit: Outfit(occasion: .goingOut, garmentIDs: ids), keptIDs: [ids[0]])

        selection.replace(ids[0], with: wardrobe[1].id)
        #expect(selection.outfit.garmentIDs == ids)
        selection.replace(ids[1], with: wardrobe[3].id)
        #expect(selection.outfit.garmentIDs == [ids[0], wardrobe[3].id, ids[2]])
        #expect(selection.keptIDs == [ids[0]])
    }

    @Test func regenerationVisitsOtherCombinationsBeforeRepeating() throws {
        let wardrobe = exampleWardrobe()
        let generator = OutfitRecommender(wardrobe: wardrobe)
        let kept: Set<UUID> = [wardrobe[0].id]
        var current = try #require(generator.suggestions(for: .office, keeping: kept).first)
        var shown: Set<Set<UUID>> = []

        for _ in 0..<3 {
            shown.insert(Set(current.garmentIDs))
            current = try #require(generator.suggestions(
                for: .office, keeping: kept, changing: current, excluding: shown
            ).first)
            #expect(kept.isSubset(of: current.garmentIDs))
            #expect(!shown.contains(Set(current.garmentIDs)))
        }
        #expect(generator.suggestions(for: .office, keeping: kept, changing: current, excluding: shown).isEmpty)
    }

    @Test func earlierDulapFormatKeepsPiecesAvailableAndStartsWithoutDrafts() throws {
        let json = """
        {"garments":[{"id":"717237A9-E5D9-4B10-8BFE-126795F4652C","name":"Fustă","category":"bottom","color":"black","style":"versatile"}]}
        """
        let opened = try JSONDecoder().decode(WearThisData.self, from: Data(json.utf8))
        #expect(opened.garments.first?.isAvailable == true)
        #expect(opened.drafts.isEmpty)
    }

    @Test func officeAlternativesPreferAppropriateShoesBeforeVariety() throws {
        var wardrobe = exampleWardrobe()
        wardrobe[5].style = .casual
        let current = Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id])
        let generator = OutfitRecommender(wardrobe: wardrobe)
        let eligible = generator.suggestions(for: .office, changing: current, avoiding: [current, current])
        try #require(!eligible.isEmpty)
        #expect(generator.suggestions(for: .office).first?.garmentIDs.contains(wardrobe[4].id) == true)
        #expect(eligible.first?.garmentIDs.contains(wardrobe[5].id) == true)
        let deliberatelyKept = generator.suggestions(for: .office, keeping: [wardrobe[5].id])
        #expect(deliberatelyKept.first?.garmentIDs.contains(wardrobe[5].id) == true)

        wardrobe[4].unavailable = true
        let fallback = OutfitRecommender(wardrobe: wardrobe).suggestions(for: .office)
        #expect(fallback.first?.garmentIDs.contains(wardrobe[5].id) == true)
    }

    @MainActor
    @Test func adjustingTheSecondOfThreeDatesPreservesTheOtherTwoAfterRelaunch() throws {
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        for garment in exampleWardrobe() { try store.save(garment, photo: nil) }
        let monday = CalendarDay.today.weekStart.adding(7)
        let dates = Set([monday, monday.adding(1), monday.adding(2)])
        try store.generateDrafts(for: dates)
        let proposals = store.drafts
        try #require(proposals.count == 3)
        #expect(store.plan.isEmpty)
        #expect(Set(proposals.map { Set($0.selection.outfit.garmentIDs) }).count == 3)

        var changed = proposals
        let original = changed[1].selection.outfit
        let shirt = try #require(original.garments(in: store.garments).first { $0.category == .top })
        changed[1].selection.toggleKeeping(shirt.id)
        changed[1].selection.outfit = try #require(
            store.recommender.suggestions(for: .office, keeping: [shirt.id], changing: original).first
        )
        try store.saveDraft(changed[1])

        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.drafts == changed)
        #expect(reopened.drafts[1].selection.keptIDs == [shirt.id])
        #expect(reopened.drafts[1].selection.outfit != original)
        let upcoming = OfficeReminder.upcoming(plan: reopened.plan, wardrobe: reopened.garments, schedule: reopened.schedule)
        #expect(upcoming.isEmpty)

        let count = try reopened.publishDrafts()
        #expect(count == 3)
        #expect(reopened.drafts.isEmpty)
        #expect(reopened.plan == changed)
        try reopened.saveLooks([proposals[1]])
        let readAgain = WardrobeStore(directory: directory)
        #expect(readAgain.plan == proposals)
    }

    @MainActor
    @Test func unavailableDraftLeavesOtherDateFreeToPublish() throws {
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let wardrobe = exampleWardrobe()
        for garment in wardrobe { try store.save(garment, photo: nil) }
        let first = CalendarDay.today.adding(7)
        let second = first.adding(1)
        try store.generateDrafts(for: [first, second])

        let selection = OutfitSelection(outfit: Outfit(
            occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id]
        ))
        let valid = OutfitSelection(outfit: Outfit(
            occasion: .office, garmentIDs: [wardrobe[1].id, wardrobe[3].id, wardrobe[5].id]
        ))
        try store.saveDraft(PlannedLook(day: first, selection: selection))
        try store.saveDraft(PlannedLook(day: second, selection: valid))
        var atLaundry = wardrobe[4]
        atLaundry.unavailable = true
        try store.save(atLaundry, photo: nil)

        #expect(store.publishableDrafts().map(\.day) == [second])
        let count = try store.publishDrafts()
        #expect(count == 1)
        #expect(store.plannedLook(on: second)?.selection == valid)
        #expect(store.plannedLook(on: first) == nil)
        #expect(store.drafts == [PlannedLook(day: first, selection: selection)])
    }

    @MainActor
    @Test func movingARecurringLookPreservesTheLineupAndSkipsTheOldDate() throws {
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        for garment in exampleWardrobe() { try store.save(garment, photo: nil) }
        let source = CalendarDay.today.weekStart.adding(8)
        let destination = source.adding(2)
        let occupied = source.adding(1)
        try store.generateDrafts(for: [occupied])
        try store.updateSchedule(OfficeSchedule(weekdays: [source.weekday]), today: source)
        let saved = try #require(store.plannedLook(on: source))
        let otherDate = try #require(store.plannedLook(on: source.adding(7)))
        var adjusted = saved.selection
        adjusted.toggleKeeping(try #require(adjusted.outfit.garmentIDs.first))

        #expect(throws: WardrobeStore.SelectionError.dateUnavailable) {
            try store.moveLook(from: source, to: occupied, today: source)
        }
        #expect(store.plannedLook(on: source) == saved)
        try store.moveLook(from: source, to: destination, selection: adjusted, today: source)

        let reopened = WardrobeStore(directory: directory)
        try reopened.refreshSchedule(today: source)
        #expect(reopened.plannedLook(on: source) == nil)
        #expect(reopened.plannedLook(on: destination) == PlannedLook(day: destination, selection: adjusted))
        #expect(reopened.plannedLook(on: otherDate.day) == otherDate)
        #expect(reopened.drafts.map(\.day) == [occupied])
        let reminders = OfficeReminder.upcoming(plan: reopened.plan, wardrobe: reopened.garments, schedule: reopened.schedule)
        #expect(!reminders.contains { $0.day == source })
        #expect(reminders.contains { $0.day == destination && !$0.needsRepair })
    }

    @Test func repairOnlyReplacesUnavailableLockedPieceAfterExplicitRelease() throws {
        var wardrobe = exampleWardrobe()
        wardrobe[4].unavailable = true
        let initial = OutfitSelection(
            outfit: Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id]),
            keptIDs: [wardrobe[0].id, wardrobe[4].id]
        )
        let generator = OutfitRecommender(wardrobe: wardrobe)
        #expect(!initial.outfit.isComplete(in: wardrobe))
        #expect(generator.suggestions(for: .office, keeping: [wardrobe[4].id]).isEmpty)
        #expect(!generator.replacements(for: wardrobe[5].id, in: OutfitSelection(
            outfit: Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[5].id])
        )).contains(where: { $0.id == wardrobe[4].id }))
        // An unavailable garment is never an implicit release of the user's lock.
        #expect(generator.repair(initial) == nil)
        var explicitlyReleased = initial
        explicitlyReleased.keptIDs.remove(wardrobe[4].id)
        let repaired = try #require(generator.repair(explicitlyReleased))
        #expect(repaired.keptIDs == [wardrobe[0].id])
        #expect(repaired.outfit.garmentIDs == [wardrobe[0].id, wardrobe[2].id, wardrobe[5].id])
    }

    @MainActor
    @Test func recurringDateStaysInCalendarWhenNoReplacementExists() throws {
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let wardrobe = exampleWardrobe()
        for index in [0, 2, 4] { try store.save(wardrobe[index], photo: nil) }
        let day = CalendarDay.today.adding(2)
        try store.updateSchedule(OfficeSchedule(weekdays: [day.weekday]))
        let original = try #require(store.plannedLook(on: day))
        var shoe = wardrobe[4]
        shoe.unavailable = true
        try store.save(shoe, photo: nil)
        #expect(store.plannedLook(on: day) == original)
        #expect(store.wardrobeNeed?.contains("pantofi") == true)
        let reminders = OfficeReminder.upcoming(plan: store.plan, wardrobe: store.garments, schedule: store.schedule)
        #expect(reminders.contains { $0.day == day && $0.needsRepair })

        shoe.unavailable = nil
        try store.save(shoe, photo: nil)
        #expect(store.canDress)
        #expect(store.plannedLook(on: day) == original)
    }

    @MainActor
    @Test func weeklyScheduleCanSkipOneDateWithoutChangingAnotherDate() throws {
        let directory = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        for garment in exampleWardrobe() { try store.save(garment, photo: nil) }
        let monday = CalendarDay.today.weekStart.adding(7)
        let tuesday = monday.adding(1)
        let wednesday = monday.adding(2)
        let mondayLook = try #require(store.draftLooks(for: [monday]).first)
        try store.saveLooks([mondayLook])
        try store.updateSchedule(OfficeSchedule(weekdays: [tuesday.weekday, wednesday.weekday]), today: monday)
        #expect(store.plan.count == 9)
        #expect(store.plannedLook(on: tuesday)?.selection.outfit != mondayLook.selection.outfit)
        let originalWednesday = try #require(store.plannedLook(on: wednesday))

        try store.removeLook(on: tuesday)
        let reopened = WardrobeStore(directory: directory)
        try reopened.refreshSchedule(today: monday)
        #expect(reopened.plannedLook(on: tuesday) == nil)
        #expect(reopened.plannedLook(on: wednesday) == originalWednesday)
        #expect(reopened.plannedLook(on: tuesday.adding(7)) != nil)
    }

    @Test func notificationsReferToTheExactDateAndShowWhenTheLookNeedsRepair() throws {
        let wardrobe = exampleWardrobe()
        let day = CalendarDay.today.adding(2)
        let outfit = Outfit(occasion: .office, garmentIDs: [wardrobe[0].id, wardrobe[2].id, wardrobe[4].id])
        let complete = PlannedLook(day: day, selection: OutfitSelection(outfit: outfit))
        let invalid = PlannedLook(
            day: day.adding(1),
            selection: OutfitSelection(outfit: Outfit(occasion: .office, garmentIDs: [wardrobe[0].id]))
        )
        let deliveries = OfficeReminder.upcoming(
            plan: [complete, invalid], wardrobe: wardrobe, schedule: OfficeSchedule(hour: 8, minute: 15)
        )
        try #require(deliveries.count == 2)
        let request = deliveries[0].request()
        let calendarTrigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(request.content.userInfo[OfficeReminder.dayKey] as? String == day.id)
        #expect(request.content.body.contains(wardrobe[0].title))
        #expect(calendarTrigger.dateComponents.hour == 8)
        #expect(calendarTrigger.dateComponents.minute == 15)
        #expect(!calendarTrigger.repeats)
        let repair = deliveries[1].request()
        #expect(repair.content.userInfo[OfficeReminder.dayKey] as? String == invalid.day.id)
        #expect(repair.content.title == "Ajustează ținuta de birou")
        #expect(!repair.content.body.contains(wardrobe[0].title))
    }

    private func exampleWardrobe() -> [Garment] {
        [
            Garment(name: "Bluză roz", category: .top, color: .pink),
            Garment(name: "Cămașă albă", category: .top, color: .white),
            Garment(name: "Pantaloni bleumarin", category: .bottom, color: .navy),
            Garment(name: "Pantaloni bej", category: .bottom, color: .beige),
            Garment(name: "Pantofi negri", category: .shoes, color: .black),
            Garment(name: "Pantofi maro", category: .shoes, color: .brown),
        ]
    }

    private func temporaryStore() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "wearthis-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}

struct PersonalCollectionsTests {
    @MainActor @Test func collectionsPersistMembershipAcrossReopenAndDeleteDoesNotAffectOtherCollections() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "personal-collections.json")
        let first = UUID()
        let second = UUID()
        let favorites = PersonalGarmentCollection.favoritesID

        let store = PersonalCollectionsStore(file: file)
        #expect(store.collections == [.favorites])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let office = try store.save(name: "  Birou  ", garmentIDs: [first, second])
        let travel = try store.save(name: "Vacanță", garmentIDs: [first])
        try store.toggle(first, in: favorites)
        try store.toggle(second, in: office)
        try store.save(id: office, name: "Evenimente", garmentIDs: [first])

        let restored = PersonalCollectionsStore(file: file)
        #expect(restored.collections.first { $0.id == office }?.name == "Evenimente")
        #expect(restored.collections.first { $0.id == office }?.garmentIDs == [first])
        try restored.delete(office)
        let final = PersonalCollectionsStore(file: file)
        #expect(final.collections.map(\.id) == [favorites, travel])
        #expect(final.collections.allSatisfy { $0.garmentIDs == [first] })
        #expect(throws: PersonalCollectionsStore.Failure.missingCollection) { try final.delete(favorites) }
    }

    @MainActor @Test func personalCollectionsRejectDuplicateNamesAndPreserveUnknownArchive() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "personal-collections.json")
        let store = PersonalCollectionsStore(file: file)
        try store.save(name: "Vacanță", garmentIDs: [])
        #expect(throws: PersonalCollectionsStore.Failure.duplicateName) {
            _ = try store.save(name: " vacanta ", garmentIDs: [])
        }
        #expect(throws: PersonalCollectionsStore.Failure.invalidName) {
            _ = try store.save(name: "  ", garmentIDs: [])
        }

        let unknown = Data(#"{"version":45,"collections":[]}"#.utf8)
        try unknown.write(to: file)
        let unsupported = PersonalCollectionsStore(file: file)
        #expect(unsupported.storageUnavailable)
        #expect(throws: PersonalCollectionsStore.Failure.unavailable) {
            _ = try unsupported.save(name: "Nou", garmentIDs: [])
        }
        #expect(try Data(contentsOf: file) == unknown)
    }
}

struct WardrobeCareTests {
    private func wardrobe() -> [Garment] {
        [Garment(name: "Oxford", category: .shirts, color: .white),
         Garment(name: "Pantaloni", category: .trousers, color: .navy),
         Garment(name: "Mocasini", category: .shoes, color: .black),
         Garment(name: "Pantofi de rezervă", category: .shoes, color: .brown)]
    }

    @Test func careStatesOverlapPersistAndOldTemporaryHoldsStillBlock() throws {
        var item = wardrobe()[0]
        item.unavailable = true
        let legacy = try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(item))
        #expect(legacy.care == nil)
        #expect(legacy.careBlockers == [.temporarilyUnavailable])
        item.setCare(.init(laundry: .drying, needsIroning: true))
        let restored = try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(item))
        #expect(restored == item)
        #expect(restored.careBlockers == [.laundry(.drying), .ironing, .temporarilyUnavailable])
        #expect(!restored.isAvailable)
        item.setCare(.init(needsIroning: true))
        #expect(item.careBlockers == [.ironing, .temporarilyUnavailable])
        item.markReadyToWear()
        #expect(item.care == nil && item.unavailable == nil && item.isAvailable)
        item.sold = true
        #expect(!item.isAvailable && item.careBlockers.isEmpty)

        var corrupt = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        corrupt["sold"] = nil
        corrupt["care"] = ["laundry": "new_cycle_unknown_to_this_version", "needsIroning": true]
        let recovered = try JSONDecoder().decode(Garment.self, from: JSONSerialization.data(withJSONObject: corrupt))
        #expect(!recovered.isAvailable)
        #expect(recovered.careBlockers == [.temporarilyUnavailable])
    }

    @MainActor
    @Test func recurringCareOriginalSurvivesRefreshAndReadyWithReplacementAvailable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WardrobeStore(directory: dir)
        let items = wardrobe()
        for item in items { try store.save(item, photo: nil) }
        let day = CalendarDay.today.adding(2)
        try store.updateSchedule(.init(weekdays: [day.weekday]))
        let original = try #require(store.plannedLook(on: day))
        let shoe = try #require(items.first { $0.category == .shoes && original.selection.outfit.pieces.contains($0.id) })
        var drying = shoe
        drying.setCare(.init(laundry: .drying, needsIroning: true))
        try store.save(drying, photo: nil)
        #expect(store.plannedLook(on: day) == original)
        #expect(!store.availableGarments.contains { $0.id == shoe.id })
        #expect(store.recommender.suggestions(for: .office, keeping: [shoe.id]).isEmpty)

        let reopened = WardrobeStore(directory: dir)
        try reopened.refreshSchedule()
        #expect(reopened.plannedLook(on: day) == original)
        let care = reopened.careBlockedGarments(in: original.selection.outfit)
        #expect(care.map(\.id) == [shoe.id])
        #expect(care.first?.careBlockers == [.laundry(.drying), .ironing])
        var locked = original.selection
        locked.keptIDs = [items[0].id, shoe.id]
        let request = RecommendationContext(day: day, occasion: .office)
        #expect(reopened.previewCareRepair(locked, context: request, avoiding: []) == nil)
        let proposal = try #require(reopened.previewCareRepair(locked, context: request, avoiding: [],
                                                               allowingUnavailableLocks: true))
        #expect(proposal.keptIDs == [items[0].id])
        #expect(!proposal.outfit.pieces.contains(shoe.id))
        #expect(reopened.plannedLook(on: day) == original)

        // Wearing a valid alternate is a journal event, not approval to silently
        // rewrite a saved care-blocked office outfit.
        try reopened.chooseToday(proposal, on: day)
        #expect(reopened.plannedLook(on: day) == original)
        #expect(reopened.isWearing(proposal, on: day))
        try reopened.markGarmentReady(shoe.id)
        #expect(reopened.availableGarments.contains { $0.id == shoe.id })
        #expect(reopened.plannedLook(on: day) == original)
    }

    @MainActor
    @Test func careAndPermanentRemovalUseDifferentPlanPaths() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WardrobeStore(directory: dir)
        let items = wardrobe()
        for item in items { try store.save(item, photo: nil) }
        let day = CalendarDay.today.adding(2)
        try store.updateSchedule(.init(weekdays: [day.weekday]))
        let original = try #require(store.plannedLook(on: day))
        let shoe = try #require(items.first { $0.category == .shoes && original.selection.outfit.pieces.contains($0.id) })
        var sold = shoe
        sold.sold = true
        try store.save(sold, photo: nil)
        #expect(store.plannedLook(on: day) == original)
        #expect(store.careBlockedGarments(in: original.selection.outfit).isEmpty)
        try store.remove(sold)
        let repaired = try #require(store.plannedLook(on: day))
        #expect(repaired != original && repaired.selection.outfit.isComplete(in: store.garments))
        #expect(!repaired.selection.outfit.pieces.contains(shoe.id))
    }

    @Test func schedulesEarlyCareWarningAndRestoresOrdinaryOfficeReminderWhenReady() throws {
        var items = wardrobe()
        let day = CalendarDay.today.adding(3)
        let morning = day.adding(-1).time(hour: 10, minute: 0)
        let schedule = OfficeSchedule(weekdays: [], hour: 8, minute: 30)
        let ids = Array(items.prefix(3)).map(\.id)
        let office = PlannedLook(day: day, selection: .init(outfit: .init(occasion: .office, garmentIDs: ids)))
        let weekend = PlannedLook(day: day, selection: .init(outfit: .init(occasion: .goingOut, garmentIDs: ids)))
        items[2].setCare(.init(laundry: .needsWashing))
        let care = try #require(OfficeReminder.upcoming(plan: [weekend], wardrobe: items, schedule: schedule, now: morning).first)
        #expect(care.needsRepair && care.needsCare)
        #expect(care.fireDate == day.adding(-1).time(hour: 18, minute: 0))
        #expect(OfficeReminder.isCareWarning(care.request()))
        #expect(care.request().content.userInfo[OfficeReminder.dayKey] as? String == day.id)
        #expect(!care.request().content.body.contains(items[2].title))

        let late = day.adding(-1).time(hour: 22, minute: 0)
        let soon = try #require(OfficeReminder.upcoming(plan: [office], wardrobe: items, schedule: schedule, now: late).first)
        #expect(soon.id == care.id)
        #expect(soon.fireDate == day.time(hour: 7, minute: 30))

        items[2].markReadyToWear()
        #expect(OfficeReminder.upcoming(plan: [weekend], wardrobe: items, schedule: schedule, now: morning).isEmpty)
        let regular = try #require(OfficeReminder.upcoming(plan: [office], wardrobe: items, schedule: schedule, now: morning).first)
        #expect(regular.id == care.id)
        #expect(regular.fireDate == day.time(hour: 8, minute: 30) && !regular.needsCare)
    }
}

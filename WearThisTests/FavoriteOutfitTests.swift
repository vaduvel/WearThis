import Foundation
import Testing
@testable import WearThis

@MainActor
struct FavoriteOutfitTests {
    @Test func historicalFavoriteSurvivesUnavailableRemovedAndReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let shirt = Garment(name: "Oxford alb", category: .shirts, color: .white)
        let pants = Garment(category: .trousers)
        let shoes = Garment(name: "Pantofi de birou", category: .shoes, color: .black)
        for garment in [shirt, pants, shoes] { try store.save(garment, photo: nil) }
        let outfit = Outfit(occasion: .office, garmentIDs: [shirt.id, pants.id, shoes.id])
        try store.saveFavoriteOutfit(outfit)
        let favorite = try #require(store.favoriteOutfits.first)
        try store.saveFavoriteOutfit(.init(occasion: outfit.occasion, garmentIDs: outfit.garmentIDs.reversed()))
        #expect(store.favoriteOutfits == [favorite])
        var unavailable = shoes
        unavailable.sold = true
        try store.save(unavailable, photo: nil)
        #expect(favorite.availability(of: shoes.id, in: store.garments) == .unavailable)
        try store.remove(unavailable)
        let reloaded = WardrobeStore(directory: directory)
        #expect(reloaded.favoriteOutfits == [favorite])
        #expect(favorite.pieces.last?.title == shoes.title)
        #expect(favorite.availability(of: shoes.id, in: reloaded.garments) == .removed)
        #expect(throws: WardrobeStore.SelectionError.self) {
            try reloaded.chooseToday(OutfitSelection(outfit: favorite.outfit))
        }
        try reloaded.removeFavoriteOutfit(favorite.id)
        #expect(WardrobeStore(directory: directory).favoriteOutfits.isEmpty)
    }

    @Test func explicitVoteDoesNotDoubleCountAndPlanningAffectsOnlyTheCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        try store.setTasteEnabled(true)
        let shirt = Garment(category: .shirts, color: .white)
        let pants = Garment(category: .trousers, color: .black)
        let shoes = Garment(category: .shoes, color: .black)
        let boots = Garment(category: .shoes, color: .brown)
        for garment in [shirt, pants, shoes, boots] { try store.save(garment, photo: nil) }
        let outfit = Outfit(occasion: .office, garmentIDs: [shirt.id, pants.id, shoes.id])
        try store.saveFavoriteOutfit(outfit)
        let favorite = try #require(store.favoriteOutfits.first)
        #expect(store.tasteHistory.events.filter { $0.kind == .favorite }.count == 1)
        try store.vote(.like, for: outfit, on: .today)
        #expect(store.tasteHistory.events.filter { $0.kind == .favorite || $0.kind == .like }.map(\.kind) == [.like])
        var copy = OutfitSelection(outfit: favorite.outfit)
        copy.toggleKeeping(pants.id)
        copy.replace(pants.id, with: boots.id)
        #expect(copy.outfit == outfit)
        copy.replace(shoes.id, with: boots.id)
        #expect(copy.outfit != outfit)
        let tomorrow = CalendarDay.today.adding(1)
        try store.planFavoriteOutfit(copy, on: tomorrow)
        #expect(store.plannedLook(on: tomorrow)?.selection == copy)
        #expect(store.wearHistory.isEmpty)
        #expect(throws: WardrobeStore.FavoritePlanError.occupiedDate) { try store.planFavoriteOutfit(.init(outfit: outfit), on: tomorrow) }
        #expect(store.plannedLook(on: tomorrow)?.selection == copy)
        try store.chooseToday(copy)
        try store.chooseToday(copy)
        #expect(store.wearHistory.count == 1)
        #expect(store.favoriteOutfits == [favorite])
        try store.removeFavoriteOutfit(favorite.id)
        #expect(store.tasteHistory.events.filter { $0.kind == .like }.count == 1)
    }

    @Test func legacySnapshotDefaultsToNoFavorites() throws {
        let data = try JSONDecoder().decode(WearThisData.self, from: Data("{}".utf8))
        #expect(data.favoriteOutfits.isEmpty)
    }
}

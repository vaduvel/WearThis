import Foundation

/// A private, value-semantic snapshot. Wardrobe edits must not rewrite this record.
struct FavoriteOutfit: Codable, Equatable, Identifiable, Sendable {
    struct Piece: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let title: String
    }

    enum Availability: Equatable {
        case available, unavailable, removed

        var warning: String? {
            switch self {
            case .available: nil
            case .unavailable: "Indisponibilă"
            case .removed: "Ștearsă din Dulap"
            }
        }
    }

    let id: UUID
    let savedAt: Date
    let outfit: Outfit
    let pieces: [Piece]

    init(outfit: Outfit, garments: [Garment], at timestamp: Date) {
        id = UUID()
        savedAt = timestamp
        self.outfit = outfit
        pieces = outfit.garments(in: garments).map { Piece(id: $0.id, title: $0.title) }
    }

    func availability(of id: UUID, in garments: [Garment]) -> Availability {
        guard let garment = garments.first(where: { $0.id == id }) else { return .removed }
        return garment.isAvailable ? .available : .unavailable
    }
}

extension WardrobeStore {
    enum FavoritePlanError: Error { case occupiedDate, notFuture }

    var favoriteOutfits: [FavoriteOutfit] { data.favoriteOutfits }

    func favoriteOutfit(matching outfit: Outfit) -> FavoriteOutfit? {
        favoriteOutfits.first {
            $0.outfit.occasion == outfit.occasion && $0.outfit.pieces == outfit.pieces
                && SignatureLook.combination($0.outfit) == SignatureLook.combination(outfit)
        }
    }

    func saveFavoriteOutfit(_ outfit: Outfit, at timestamp: Date = Date()) throws {
        guard favoriteOutfit(matching: outfit) == nil else { return }
        guard outfit.pieces.count == outfit.garmentIDs.count, outfit.isComplete(in: garments) else {
            throw SelectionError.incomplete
        }
        let favorite = FavoriteOutfit(outfit: outfit, garments: garments, at: timestamp)
        var updated = data
        updated.favoriteOutfits.insert(favorite, at: 0)
        // Each fashion signature contributes at most one favorite signal, even if saved with different layering.
        // An existing explicit vote takes priority over an implicit positive signal.
        if updated.taste.vote(for: outfit) == nil {
            let features = TasteFeatures(pieces: outfit.fashionPieces(in: garments, profiles: fashionProfiles), wearStyles: outfit.activeWearStyles)
            updated.taste.record(TasteEvent(sourceAction: Self.favoriteSource(for: outfit), timestamp: timestamp,
                                            day: CalendarDay(timestamp), occasion: outfit.occasion,
                                            signature: outfit.fashionSignature, kind: .favorite, features: features))
        }
        try commit(updated)
    }

    func removeFavoriteOutfit(_ id: UUID) throws {
        guard let favorite = favoriteOutfits.first(where: { $0.id == id }) else { return }
        var updated = data
        updated.favoriteOutfits.removeAll { $0.id == id }
        let source = Self.favoriteSource(for: favorite.outfit)
        if !updated.favoriteOutfits.contains(where: { Self.favoriteSource(for: $0.outfit) == source }) {
            Self.clearFavoriteTaste(for: favorite.outfit, in: &updated.taste)
        }
        try commit(updated)
    }

    func planFavoriteOutfit(_ selection: OutfitSelection, on day: CalendarDay, today: CalendarDay = .today) throws {
        guard day > today else { throw FavoritePlanError.notFuture }
        guard !plan.contains(where: { $0.day == day }), !drafts.contains(where: { $0.day == day }) else {
            throw FavoritePlanError.occupiedDate
        }
        try saveLooks([PlannedLook(day: day, selection: selection)])
    }

    static func clearFavoriteTaste(for outfit: Outfit, in taste: inout TasteHistory) {
        let source = favoriteSource(for: outfit)
        if let event = taste.events.first(where: { $0.sourceAction == source }) { taste.revoke(event.id) }
    }

    private static func favoriteSource(for outfit: Outfit) -> String {
        "favorite/\(outfit.occasion.rawValue)/\(outfit.fashionSignature)"
    }
}

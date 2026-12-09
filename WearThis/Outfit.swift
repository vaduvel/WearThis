import Foundation

enum Occasion: String, CaseIterable, Codable, Identifiable, Sendable {
    case office, errands, goingOut, event, vacation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .office: "Birou"
        case .errands: "Cumpărături"
        case .goingOut: "Ieșire"
        case .event: "Eveniment"
        case .vacation: "Vacanță"
        }
    }

    var promptDescription: String {
        switch self {
        case .office: "an office workday"
        case .errands: "running errands"
        case .goingOut: "a social outing"
        case .event: "a dressy event"
        case .vacation: "a casual vacation day"
        }
    }

    func score(for style: GarmentStyle) -> Int {
        switch (self, style) {
        case (.office, .versatile), (.event, .formal),
             (.errands, .casual), (.vacation, .casual), (.goingOut, .versatile):
            6
        case (.office, .casual), (.event, .casual), (.errands, .formal), (.vacation, .formal):
            0
        default:
            3
        }
    }
}

struct Outfit: Codable, Equatable, Sendable {
    let occasion: Occasion
    var garmentIDs: [UUID]
    var layering: [StyleLayering.Placement]? = nil

    var pieces: Set<UUID> { Set(garmentIDs) }

    func garments(in wardrobe: [Garment]) -> [Garment] {
        let byID = Dictionary(uniqueKeysWithValues: wardrobe.map { ($0.id, $0) })
        return garmentIDs.compactMap { byID[$0] }
    }

    func isComplete(in wardrobe: [Garment]) -> Bool {
        let garments = garments(in: wardrobe)
        guard garments.count == garmentIDs.count, garments.allSatisfy(\.isAvailable) else { return false }
        let pieces = garments.map { FashionPiece($0) }
        if let layering { return StyleLayering.arranged(pieces, placements: layering) != nil }
        return FashionTemplate.isComplete(pieces)
    }
}

struct OutfitSelection: Codable, Equatable, Sendable {
    var outfit: Outfit
    var keptIDs: Set<UUID> = []

    mutating func toggleKeeping(_ id: UUID) {
        guard outfit.garmentIDs.contains(id) else { return }
        if keptIDs.remove(id) == nil { keptIDs.insert(id) }
    }

    mutating func replace(_ id: UUID, with replacement: UUID) {
        guard !keptIDs.contains(id), !outfit.garmentIDs.contains(replacement),
              let index = outfit.garmentIDs.firstIndex(of: id) else { return }
        outfit.garmentIDs[index] = replacement
        if let layering = outfit.layering {
            outfit.layering = layering.map { $0.garmentID == id ? .init(garmentID: replacement, role: $0.role) : $0 }
        }
    }
}

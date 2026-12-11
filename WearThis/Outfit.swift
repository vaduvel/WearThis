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

/// Explicit user-selected wearing instructions. Missing is unknown, not false.
struct OutfitWearStyle: Codable, Equatable, Sendable {
    enum Tuck: String, Codable, CaseIterable, Identifiable, Sendable {
        case tucked, halfTucked = "half_tucked", untucked
        var id: String { rawValue }
        var title: String {
            switch self { case .tucked: "Introdusă complet"; case .halfTucked: "Introdusă parțial"; case .untucked: "Purtată liber" }
        }
    }
    enum Closure: String, Codable, CaseIterable, Identifiable, Sendable {
        case open, closed
        var id: String { rawValue }
        var title: String { self == .open ? "Deschisă" : "Închisă" }
    }
    var tuck: Tuck?
    var closure: Closure?
    var sleevesRolled: Bool?
    var sleevesPushed: Bool?
    var draped: Bool?
    var innerEdgeVisible: Bool?
    var scarfLooselyWrapped: Bool?
    var trouserCuffs: Bool?
    var belted: Bool?

    var isEmpty: Bool { tuck == nil && closure == nil && sleevesRolled == nil && sleevesPushed == nil && draped == nil
        && innerEdgeVisible == nil && scarfLooselyWrapped == nil && trouserCuffs == nil && belted == nil }

    var tokens: [String] {
        var result: [String] = []
        if let tuck { result.append("tuck=" + tuck.rawValue) }
        if let closure { result.append("closure=" + closure.rawValue) }
        if let sleevesRolled { result.append("sleeves_rolled=" + String(sleevesRolled)) }
        if let sleevesPushed { result.append("sleeves_pushed=" + String(sleevesPushed)) }
        if let draped { result.append("draped=" + String(draped)) }
        if let innerEdgeVisible { result.append("layer_edges_visible=" + String(innerEdgeVisible)) }
        if let scarfLooselyWrapped { result.append("scarf_loosely_wrapped=" + String(scarfLooselyWrapped)) }
        if let trouserCuffs { result.append("trouser_cuffs=" + String(trouserCuffs)) }
        if let belted { result.append("belted=" + String(belted)) }
        return result
    }
}

struct Outfit: Codable, Equatable, Sendable {
    let occasion: Occasion
    var garmentIDs: [UUID]
    var layering: [StyleLayering.Placement]? = nil
    var wearStyles: [UUID: OutfitWearStyle]? = nil
    var requestedLayering: Bool? = nil

    func requiresLayer(inUnified: Bool = UnifiedRuntime.enabled) -> Bool {
        inUnified ? requestedLayering == true : layering != nil
    }

    var pieces: Set<UUID> { Set(garmentIDs) }

    /// Retain the old garment-set identity for wear counts and legacy records.
    /// Styling identity is additive and only includes actions on current pieces.
    var activeWearStyles: [UUID: OutfitWearStyle] {
        (wearStyles ?? [:]).filter { pieces.contains($0.key) && !$0.value.isEmpty }
    }

    var wearStyleIdentity: String {
        activeWearStyles.keys.sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            activeWearStyles[id].map { id.uuidString + ":" + $0.tokens.joined(separator: ",") }
        }.joined(separator: "|")
    }

    var stylingIdentity: String {
        let base = pieces.map(\.uuidString).sorted().joined(separator: "|")
        var identity = base
        if let placements = layering, !placements.isEmpty {
            let arrangement = placements.map { "\($0.role.rawValue):\($0.garmentID.uuidString)" }.sorted()
            identity += "#layers:" + arrangement.joined(separator: "|")
            let mids = placements.filter { $0.role == .midLayer }
            if mids.count > 1 {
                identity += "#mid-order:" + mids.map { $0.garmentID.uuidString }.joined(separator: "|")
            }
        }
        if !wearStyleIdentity.isEmpty { identity += "#style:" + wearStyleIdentity }
        return identity
    }

    mutating func setWearStyle(_ value: OutfitWearStyle, for id: UUID) {
        guard pieces.contains(id) else { return }
        var next = activeWearStyles
        next[id] = value.isEmpty ? nil : value
        wearStyles = next.isEmpty ? nil : next
    }

    mutating func retainWearStyles(from previous: Outfit) {
        var next = previous.activeWearStyles.filter { pieces.contains($0.key) }
        for (id, value) in activeWearStyles { next[id] = value }
        wearStyles = next.isEmpty ? nil : next
    }

    func fashionPieces(in wardrobe: [Garment], profiles: [UUID: FashionImageProfile] = [:]) -> [FashionPiece] {
        let picked = garments(in: wardrobe).map { FashionPiece($0, profile: profiles[$0.id]) }
        if let layering, let arranged = StyleLayering.arranged(picked, placements: layering) { return arranged }
        return picked
    }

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
        let retained = outfit.activeWearStyles
        outfit.wearStyles = retained.isEmpty ? nil : retained
        if let layering = outfit.layering {
            outfit.layering = layering.map { $0.garmentID == id ? .init(garmentID: replacement, role: $0.role) : $0 }
        }
    }
}

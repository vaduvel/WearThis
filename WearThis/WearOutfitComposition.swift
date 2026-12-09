import Foundation

/// Pure, stable ordering for real photographic assets. It does not report fit or synthesize garments.
struct WearOutfitComposition {
    let ordered: [Garment]
    let left: [Garment]
    let right: [Garment]
    private let roles: [UUID: FashionRole]

    init(garments: [Garment], placements: [StyleLayering.Placement]?) {
        var seen = Set<UUID>()
        let unique = garments.filter { seen.insert($0.id).inserted }
        var roleMap = Dictionary(uniqueKeysWithValues: unique.map { ($0.id, $0.fashionRole) })
        if let placements, Set(placements.map(\.garmentID)) == Set(roleMap.keys),
           placements.count == unique.count {
            for item in placements { roleMap[item.garmentID] = item.role }
        }
        let sorted = unique.enumerated().sorted { a, b in
            let lhs = Self.priority(roleMap[a.element.id] ?? .unknown)
            let rhs = Self.priority(roleMap[b.element.id] ?? .unknown)
            return lhs == rhs ? a.offset < b.offset : lhs < rhs
        }.map(\.element)
        let regular = sorted.filter { garment in
            let role = roleMap[garment.id] ?? .unknown
            return role == .top || role == .bottom || role == .onePiece
        }
        let regularIDs = Set(regular.map(\.id))
        let accents = sorted.filter { !regularIDs.contains($0.id) }
        self.ordered = sorted
        self.roles = roleMap
        if regular.isEmpty || accents.isEmpty || accents.count > 3 || regular.count > 3 {
            self.left = Array(sorted.prefix((sorted.count + 1) / 2))
            self.right = Array(sorted.dropFirst((sorted.count + 1) / 2))
        } else {
            // Hero garment/base makes the main column; footwear and accessory are below layers.
            self.left = regular
            self.right = accents
        }
    }

    private static func priority(_ role: FashionRole) -> Int {
        switch role {
        case .outerwear: 0
        case .midLayer: 1
        case .onePiece: 2
        case .top: 3
        case .bottom: 4
        case .accessory: 5
        case .footwear: 6
        default: 7
        }
    }

    func weight(_ garment: Garment) -> Double {
        switch roles[garment.id] {
        case .outerwear, .onePiece: 1.65
        case .bottom: 1.4
        case .midLayer, .top: 1.1
        case .footwear: 0.8
        case .accessory: 0.65
        default: 1
        }
    }
}

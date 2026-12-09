import Foundation

enum FashionCompatibility {
    struct Evidence: Equatable, Sendable {
        var score: Double?
        var complementaryRoles = false
        var balancedProportions = false
        var coordinatedMaterials = false
    }

    private static let complements: [FashionSubtype: [FashionSubtype: Double]] = [
        .dressShirt: [.tailoredTrousers: 0.97, .straightSkirt: 0.94, .chinos: 0.89, .loafers: 0.89, .blazer: 0.93, .shorts: 0.48],
        .polo: [.chinos: 0.88, .shorts: 0.86, .loafers: 0.83, .sneakers: 0.82],
        .tee: [.jeans: 0.89, .chinos: 0.82, .sneakers: 0.89, .flowySkirt: 0.81],
        .hoodie: [.jeans: 0.87, .sneakers: 0.94, .tailoredTrousers: 0.52, .straightSkirt: 0.49, .formalShoes: 0.29],
        .sweater: [.chinos: 0.88, .flowySkirt: 0.85, .boots: 0.86, .coat: 0.87],
        .tailoredTrousers: [.loafers: 0.91, .formalShoes: 0.95, .blazer: 0.96, .sandals: 0.56, .sneakers: 0.68],
        .straightSkirt: [.loafers: 0.86, .formalShoes: 0.93, .blazer: 0.92, .belt: 0.81],
        .flowySkirt: [.loafers: 0.85, .sandals: 0.90, .cardigan: 0.85, .sneakers: 0.77],
        .jeans: [.sneakers: 0.93, .loafers: 0.79, .boots: 0.90, .blazer: 0.78],
        .shorts: [.sandals: 0.93, .sneakers: 0.88, .formalShoes: 0.32],
        .casualDress: [.sandals: 0.92, .sneakers: 0.84, .cardigan: 0.87, .jewelry: 0.80],
        .tailoredDress: [.loafers: 0.91, .formalShoes: 0.93, .sneakers: 0.55, .coat: 0.90, .jewelry: 0.83],
        .eveningDress: [.formalShoes: 0.96, .jewelry: 0.91, .sneakers: 0.39, .rainShell: 0.43],
        .jumpsuit: [.sandals: 0.86, .loafers: 0.83, .sneakers: 0.79, .belt: 0.84],
        .rainShell: [.boots: 0.83, .sneakers: 0.77],
        // New vocabulary only. These are explicit, testable styling priors,
        // not human preference measurements or universal fashion constraints.
        .blouse: [.wideLegTrousers: 0.91, .tailoredTrousers: 0.91, .pleatedSkirt: 0.88, .balletFlats: 0.87, .blazer: 0.89],
        .camisole: [.denimSkirt: 0.84, .wideLegTrousers: 0.84, .cardigan: 0.85],
        .bodysuit: [.wideLegTrousers: 0.87, .pleatedSkirt: 0.84, .jeans: 0.85],
        .leggings: [.hoodie: 0.88, .sneakers: 0.90, .pufferJacket: 0.84, .heels: 0.52, .blazer: 0.65],
        .wideLegTrousers: [.balletFlats: 0.86, .heels: 0.88, .blazer: 0.88, .trenchCoat: 0.85],
        .pleatedSkirt: [.sweater: 0.88, .ankleBoots: 0.87, .balletFlats: 0.88, .heels: 0.87],
        .denimSkirt: [.tee: 0.86, .sneakers: 0.88, .ankleBoots: 0.83],
        .trenchCoat: [.dressShirt: 0.88, .ankleBoots: 0.89, .loafers: 0.87],
        .pufferJacket: [.jeans: 0.88, .boots: 0.89, .sweater: 0.87, .ankleBoots: 0.86],
        .balletFlats: [.casualDress: 0.88, .tailoredDress: 0.88, .straightSkirt: 0.89],
        .heels: [.eveningDress: 0.94, .tailoredDress: 0.92, .tailoredTrousers: 0.89],
        .ankleBoots: [.jeans: 0.89, .tailoredTrousers: 0.84, .casualDress: 0.84],
    ]

    private static let adjacentStyles: [FashionStyle: Set<FashionStyle>] = [
        .minimalist: [.casual, .classic, .smartCasual, .business, .formal],
        .classic: [.smartCasual, .business, .formal],
        .smartCasual: [.business, .formal, .casual],
        .business: [.formal],
        .casual: [.streetwear, .sporty],
        .streetwear: [.sporty],
    ]

    static func styleAffinity(_ first: Set<FashionStyle>, _ second: Set<FashionStyle>) -> Double? {
        guard !first.isEmpty, !second.isEmpty else { return nil }
        if !first.isDisjoint(with: second) { return 0.94 }
        let neighbors = first.contains { a in
            second.contains { b in adjacentStyles[a]?.contains(b) == true || adjacentStyles[b]?.contains(a) == true }
        }
        return neighbors ? 0.80 : 0.47
    }

    static func pair(_ first: FashionPiece, _ second: FashionPiece, context: RecommendationContext) -> Evidence {
        guard first.role != second.role else { return .init() }
        let optional = first.role == .accessory || second.role == .accessory
        var total = 0.0
        var weight = 0.0
        func add(_ value: Double, weight gain: Double) { total += value * gain; weight += gain }
        var evidence = Evidence()
        if let a = first.subtype, let b = second.subtype,
           let match = complements[a]?[b] ?? complements[b]?[a] {
            let formalSneakers = (a == .sneakers || b == .sneakers) && (context.targetFormality ?? 0) >= 0.75
            let score = formalSneakers ? min(0.52, match) : match
            add(score, weight: 1)
            evidence.complementaryRoles = score >= 0.85
        }
        if !optional, let proportions = proportions(first, second) {
            add(proportions, weight: 0.45)
            evidence.balancedProportions = proportions >= 0.86
        }
        if let combination = materials(first, second) {
            add(combination, weight: 0.35)
            evidence.coordinatedMaterials = !optional && combination >= 0.85
        }
        evidence.score = weight == 0 ? nil : total / weight
        return evidence
    }

    static func patternPenalty(_ first: FashionPiece, _ second: FashionPiece) -> Double {
        guard let a = first.pattern, let b = second.pattern, a != .solid, b != .solid else { return 0 }
        let sharedAccent = first.paletteVerified && second.paletteVerified && first.palette.contains { color in
            color.fraction >= 0.15 && second.palette.contains {
                !$0.color.isNeutral && $0.color == color.color && $0.fraction >= 0.15
            }
        }
        let accent = first.role == .accessory || second.role == .accessory
        if sharedAccent { return accent ? 0 : 0.018 }
        if accent { return 0.02 }
        return a == b && a != .graphic && a != .patterned ? 0.055 : 0.085
    }

    static func layeringAdjustment(_ pieces: [FashionPiece]) -> Double {
        guard let outerwear = pieces.first(where: { $0.role == .outerwear }) else { return 0 }
        let inner = pieces.first { $0.role == .midLayer } ?? pieces.first { $0.role == .top || $0.role == .onePiece }
        guard let inner else { return 0 }
        var adjustment = 0.0
        if inner.silhouette == .voluminous && outerwear.silhouette == .fitted { adjustment -= 0.16 }
        if inner.length == .longline && outerwear.length == .cropped { adjustment -= 0.07 }
        if inner.texture == .knit && outerwear.silhouette == .relaxed { adjustment += 0.04 }
        return adjustment
    }

    private static func proportions(_ first: FashionPiece, _ second: FashionPiece) -> Double? {
        guard (first.role == .top && second.role == .bottom) || (first.role == .bottom && second.role == .top),
              let a = first.silhouette, let b = second.silhouette else { return nil }
        return switch (a, b) {
        case (.voluminous, .voluminous): 0.48
        case (.voluminous, .fitted), (.fitted, .voluminous), (.relaxed, .fitted), (.fitted, .relaxed): 0.92
        case (.relaxed, .relaxed), (.relaxed, .voluminous), (.voluminous, .relaxed): 0.67
        default: 0.83
        }
    }

    private static func materials(_ first: FashionPiece, _ second: FashionPiece) -> Double? {
        if let a = first.material, let b = second.material {
            switch (a, b) {
            case (.linen, .cotton), (.cotton, .linen), (.denim, .cotton), (.cotton, .denim),
                 (.wool, .leather), (.leather, .wool), (.knit, .denim), (.denim, .knit): return 0.89
            default: break
            }
        }
        guard let a = first.texture, let b = second.texture else { return nil }
        return switch (a, b) {
        case (.sheen, .sheen): 0.60
        case (.smooth, .textured), (.textured, .smooth), (.smooth, .knit), (.knit, .smooth): 0.86
        default: 0.75
        }
    }
}

/// Bounded, deterministic role assignment for the expert shadow. A feasible
/// assignment is a styling hypothesis; it does not certify fit on a wearer.
enum PFIETaxonomyLayerPlanner {
    enum Evidence: String, Equatable, Sendable {
        case unverifiedClearance, verifiedConflict
    }

    struct Item: Equatable, Sendable {
        let id: UUID
        let roles: [FashionRole]
        let cannotFitUnderlyingLayer: Bool
    }

    struct Placement: Equatable, Sendable {
        let garmentID: UUID
        let role: FashionRole
    }

    struct Plan: Equatable, Sendable {
        let placements: [Placement]
        let evidence: Evidence
    }

    static func plan(_ items: [Item]) -> Plan? {
        // PFIE has four upper-body positions in all, and no more than six
        // pieces overall. Cap work even if corrupted data supplies more.
        guard (2...6).contains(items.count), Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ !$0.roles.isEmpty && $0.roles.count <= 3 })
        else { return nil }

        let roles = items.map { item in item.roles.reduce(into: [FashionRole]()) {
            if $1 != .unknown, !$0.contains($1) { $0.append($1) }
        } }
        var assigned: [FashionRole] = []
        var counts: [FashionRole: Int] = [:]
        var firstConflict: Plan?
        func visit(_ index: Int) -> Plan? {
            if index == items.count {
                let set = Set(assigned)
                guard FashionTemplate.bases.contains(where: { Set($0).isSubset(of: set) }),
                      !(set.contains(.onePiece) && (set.contains(.top) || set.contains(.bottom))) else { return nil }
                let levels: [FashionRole: Int] = [.onePiece: 0, .top: 0, .midLayer: 1, .outerwear: 2]
                let positions = zip(items, assigned).compactMap { item, role in levels[role].map { (item, $0) } }
                let conflict = positions.contains { item, level in
                    item.cannotFitUnderlyingLayer && positions.contains { $0.1 < level }
                }
                let result = Plan(placements: zip(items, assigned).map { Placement(garmentID: $0.0.id, role: $0.1) },
                                  evidence: conflict ? .verifiedConflict : .unverifiedClearance)
                if conflict {
                    if firstConflict == nil { firstConflict = result }
                    return nil
                }
                return result
            }
            for role in roles[index] where (counts[role] ?? 0) < (role == .accessory ? 2 : 1) {
                counts[role, default: 0] += 1
                assigned.append(role)
                if let result = visit(index + 1) { return result }
                assigned.removeLast()
                counts[role, default: 0] -= 1
            }
            return nil
        }
        let feasible = visit(0)
        return feasible ?? firstConflict
    }
}

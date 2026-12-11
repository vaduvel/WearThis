import Foundation

enum FashionCompatibility {
    struct Evidence: Equatable, Sendable {
        var score: Double?
        var complementaryRoles = false
        var balancedProportions = false
        var coordinatedMaterials = false
        var coreCoherence: Double?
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

    static func proportions(_ first: FashionPiece, _ second: FashionPiece) -> Double? {
        guard (first.role == .top && second.role == .bottom) || (first.role == .bottom && second.role == .top),
              let a = first.silhouette, let b = second.silhouette else { return nil }
        return switch (a, b) {
        case (.voluminous, .voluminous): 0.48
        case (.voluminous, .fitted), (.fitted, .voluminous), (.relaxed, .fitted), (.fitted, .relaxed): 0.92
        case (.relaxed, .relaxed), (.relaxed, .voluminous), (.voluminous, .relaxed): 0.67
        default: 0.83
        }
    }

    static func materials(_ first: FashionPiece, _ second: FashionPiece) -> Double? {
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

/// Only used for a user-requested layered outfit; ordinary PFIE keeps its
/// existing single-role search. A construction-compatible plan is a proposal,
/// not a promise of fit on a person.
enum StyleLayering {
    struct Placement: Codable, Hashable, Sendable {
        let garmentID: UUID
        let role: FashionRole
    }

    enum UnverifiedFit: String, Sendable {
        case pulloverOverJumpsuit = "jumpsuitPulloverFit"
        case pulloverOverPullover = "stackedPulloverFit"

        var title: String {
            switch self {
            case .pulloverOverJumpsuit: "Verifică dacă puloverul are loc peste salopetă sau încearcă un strat cu deschidere în față."
            case .pulloverOverPullover: "Pentru a purta două pulovere suprapuse trebuie verificat dacă puloverul exterior are suficient loc."
            }
        }
    }

    private static let knownMids: Set<FashionSubtype> = [.sweater, .cardigan, .blazer]
    private static let knownOuters: Set<FashionSubtype> = [.lightJacket, .coat, .rainShell, .trenchCoat, .pufferJacket]
    private static let canonicalMids: Set<String> = ["sweater", "knitted_vest", "waistcoat", "cardigan", "blazer", "suit_jacket"]
    private static let canonicalOuters: Set<String> = ["overcoat", "trench_coat", "puffer_jacket", "rain_jacket"]

    private static func confirmedType(_ item: Garment) -> String? {
        guard let details = item.resolvedOntology, details.typeSource?.isVerified == true else { return nil }
        return details.typeID
    }

    /// Older stored subtype labels identify the archetype only, never capacity or fit.
    private static func savedSubtype(_ item: Garment) -> FashionSubtype? {
        guard item.attributeProvenance?[.subtype]?.source.isUserValue != false else { return nil }
        return item.fashionAttributes?.subtype
    }

    static func opensInFront(_ item: FashionPiece) -> Bool {
        guard item.intelligence.choice("opening") == "front", let closure = item.intelligence.choice("closure") else { return false }
        return ["buttons", "zip", "open", "snap"].contains(closure)
    }

    static func unverifiedFit(in pieces: [FashionPiece]) -> UnverifiedFit? {
        guard let base = pieces.first(where: { $0.role == .top || $0.role == .onePiece }) else { return nil }
        let stack = [base] + pieces.filter { $0.role == .midLayer } + pieces.filter { $0.role == .outerwear }
        for (inner, outer) in zip(stack, stack.dropFirst()) {
            guard isPullover(outer), !opensInFront(outer) else { continue }
            let capacity = outer.intelligence.level("layering_capacity") ?? 0
            if inner.subtype == .jumpsuit && capacity < 1 { return .pulloverOverJumpsuit }
            if isPullover(inner) && capacity < 2 { return .pulloverOverPullover }
        }
        return nil
    }

    static func unverifiedFit(betweenLocked pieces: [FashionPiece]) -> UnverifiedFit? {
        let pullovers = pieces.filter(isPullover)
        if pullovers.count > 1, pullovers.allSatisfy({
            !opensInFront($0) && ($0.intelligence.level("layering_capacity") ?? 0) < 2
        }) {
            return .pulloverOverPullover
        }
        if pieces.contains(where: { $0.subtype == .jumpsuit }), pullovers.contains(where: {
            !opensInFront($0) && ($0.intelligence.level("layering_capacity") ?? 0) < 1
        }) {
            return .pulloverOverJumpsuit
        }
        return nil
    }

    private static func isPullover(_ item: FashionPiece) -> Bool {
        item.subtype == .sweater || item.subtype == .hoodie
            || item.intelligence.canonicalType == "sweater" || item.intelligence.canonicalType == "hoodie"
    }

    static func roles(for piece: FashionPiece) -> [FashionRole] {
        let item = piece.garment
        guard piece.role != .unknown, !PFIETaxonomyBridge.excludedFromOrdinaryOutfits(item) else { return [] }
        var result = piece.role.isCore || piece.role == .accessory ? [piece.role] : []
        let saved = savedSubtype(item)
        let type = confirmedType(item)
        let construction = PFIETaxonomyBridge.layerInput(piece)
        let userConfirmedOpening = opensInFront(piece)
        let mid = saved.map(knownMids.contains) == true || type.map(canonicalMids.contains) == true
            || (userConfirmedOpening && (item.category == .shirts || construction.roles.contains(.midLayer)))
        let outer = saved.map(knownOuters.contains) == true || type.map(canonicalOuters.contains) == true
            || (userConfirmedOpening && construction.roles.contains(.outerwear) && item.category != .shirts)
        let familyIsConfirmed = PFIETaxonomyBridge.verifiedFamilyID(item) != nil
        let primary = item.fashionRole
        let hasMidRole = mid || (primary == .midLayer && familyIsConfirmed)
        if hasMidRole { result.append(.midLayer) }
        // A saved outerwear category establishes a position. Fit is checked
        // separately from the verified shape and capacity of the actual layers.
        if outer || (item.category == .outerwear && (primary == .outerwear || !hasMidRole))
            || (primary == .outerwear && familyIsConfirmed) {
            result.append(.outerwear)
        }
        return result
    }

    static func arranged(_ pieces: [FashionPiece], placements: [Placement],
                         context: RecommendationContext? = nil) -> [FashionPiece]? {
        let ids = Set(pieces.map(\.id))
        guard (3...FashionTemplate.capacity).contains(pieces.count), pieces.count == ids.count, placements.count == pieces.count,
              Set(placements.map(\.garmentID)) == ids else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: pieces.map { ($0.id, $0) })
        var positioned: [FashionPiece] = []
        for placement in placements {
            guard let source = byID[placement.garmentID], roles(for: source).contains(placement.role) else { return nil }
            positioned.append(source.withRole(placement.role))
        }
        guard FashionTemplate.isComplete(positioned, stacked: true),
              let base = positioned.first(where: { $0.role == .top || $0.role == .onePiece }) else { return nil }
        let mids = positioned.filter { $0.role == .midLayer }
        let outer = positioned.first { $0.role == .outerwear }
        guard !mids.isEmpty || outer != nil else { return nil }
        if mids.count > 1 {
            // An additional position can be used only when the outer mid
            // layer has a verified capacity to accommodate another layer.
            guard mids[1].intelligence.level("layering_capacity").map({ $0 >= 2 }) == true else { return nil }
        }
        let innerToOuter = [base] + mids + (outer.map { [$0] } ?? [])
        guard zip(innerToOuter, innerToOuter.dropFirst()).allSatisfy({ fits(above: $0, outer: $1) }) else { return nil }
        if let temperature = context?.effectiveTemperature,
           context?.conditions.exposure != .indoor, temperature >= 26 {
            let warmth = innerToOuter.compactMap(\.warmth)
            if warmth.count >= 2, warmth.reduce(0, +) >= (temperature >= 28 ? 4 : 5) { return nil }
        }
        // Absolute garment IDs must not reorder two verified mid-layers.
        var ordered = FashionTemplate.sorted(positioned)
        var verifiedMids = mids.makeIterator()
        for index in ordered.indices where ordered[index].role == .midLayer {
            if let mid = verifiedMids.next() { ordered[index] = mid }
        }
        return ordered
    }

    private static func fits(above inner: FashionPiece, outer: FashionPiece) -> Bool {
        let outerItem = outer.garment
        if outer.intelligence.level("layering_capacity") == 0 { return false }
        let innerShape = inner.intelligence.verifiedShape
        let outerShape = outer.intelligence.verifiedShape
        if innerShape == .voluminous && outerShape == .fitted { return false }
        if inner.intelligence.verifiedLength == .longline,
           outer.intelligence.verifiedLength == .cropped, inner.role != .onePiece { return false }
        let innerNeck = inner.intelligence.choice("neckline")
        let outerNeck = outer.intelligence.choice("neckline")
        if innerNeck == "turtleneck", outerNeck == "turtleneck", !opensInFront(outer) { return false }
        // A button-up shirt is only an over-layer when front opening is confirmed.
        if outerItem.category == .shirts, !opensInFront(outer) { return false }
        return true
    }
}

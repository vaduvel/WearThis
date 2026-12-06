import Foundation

enum TasteVote: String, Codable, Equatable, Sendable {
    case like, dislike

    var title: String { self == .like ? "Îmi place" : "Nu îmi place" }
}

struct TasteFeatures: Codable, Equatable, Sendable {
    static let version = 1
    let values: [String: Double]

    init(_ values: [String: Double]) {
        let valid = values.keys.sorted().filter { values[$0]?.isFinite == true && values[$0] != 0 }.prefix(128)
        let norm = max(1, sqrt(valid.reduce(0) { $0 + pow(values[$1, default: 0], 2) }))
        self.values = Dictionary(uniqueKeysWithValues: valid.map { ($0, values[$0, default: 0] / norm) })
    }

    init(pieces: [FashionPiece]) {
        let core = FashionTemplate.sorted(pieces.filter(\.role.isCore))
        let pieces = FashionTemplate.sorted(pieces)
        var features: [String: Double] = [:]

        func add(_ tokens: [String], weight: Double, group: String) {
            guard !tokens.isEmpty else { return }
            let share = weight / Double(tokens.count)
            for token in tokens { features[group + "/" + token, default: 0] += share }
        }

        func pairs(_ source: [FashionPiece], token: (FashionPiece) -> String?) -> [String] {
            source.enumerated().flatMap { index, first -> [String] in
                guard let firstValue = token(first) else { return [] }
                return source.dropFirst(index + 1).compactMap { second in
                    guard let secondValue = token(second) else { return nil }
                    return "\(first.role.rawValue):\(firstValue)|\(second.role.rawValue):\(secondValue)"
                }
            }
        }

        add(core.map { $0.id.uuidString }, weight: 0.20, group: "item")
        var colors: [String: Double] = [:]
        for piece in pieces {
            for swatch in piece.palette where swatch.color != .other {
                colors[swatch.color.rawValue, default: 0] += swatch.fraction
            }
        }
        let mass = colors.keys.sorted().reduce(0) { $0 + colors[$1, default: 0] }
        if mass > 0 {
            for (color, count) in colors { features["color/" + color] = 0.12 * count / mass }
        }
        add(pieces.flatMap { $0.styles.map(\.rawValue).sorted() }, weight: 0.14, group: "style")
        add(pairs(pieces) { $0.subtype?.rawValue }, weight: 0.14, group: "subtypePair")
        add(pairs(pieces) { piece in piece.palette.first(where: { $0.color != .other })?.color.rawValue },
            weight: 0.12, group: "colorPair")
        add(pieces.flatMap { piece in
            let role = piece.role.rawValue
            var tokens: [String] = []
            if let value = piece.formality { tokens.append("\(role):formality:\(Int(value * 3))") }
            if let pattern = piece.pattern { tokens.append("\(role):pattern:\(pattern.rawValue)") }
            return tokens
        }, weight: 0.10, group: "details")
        add(pairs(core) { $0.id.uuidString }, weight: 0.14, group: "itemPair")
        if FashionTemplate.isComplete(pieces) {
            add([core.contains(where: { $0.role == .onePiece }) ? "onePiece" : "separates"], weight: 0.04, group: "template")
        }
        self.init(features)
    }

    func difference(from other: Self) -> Self {
        var difference = values
        for (key, value) in other.values { difference[key, default: 0] -= value }
        return Self(difference)
    }
}

struct TasteEvent: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case like, dislike, favorite, worn, comparison

        var title: String {
            switch self {
            case .like: "Îți place ținuta"
            case .dislike: "Ai respins ținuta"
            case .favorite: "Ai salvat ținuta"
            case .worn: "Ai purtat ținuta"
            case .comparison: "Ai ales combinația ajustată"
            }
        }

        var strength: Double {
            switch self {
            case .like, .dislike, .comparison: 1
            case .favorite: 0.6
            case .worn: 1.5
            }
        }

        var usesPositiveCap: Bool { self == .like || self == .favorite || self == .worn }
    }

    var id = UUID()
    let sourceAction: String
    let timestamp: Date
    let day: CalendarDay
    let occasion: Occasion?
    let signature: String
    let kind: Kind
    let features: TasteFeatures
    var featureVersion = TasteFeatures.version
    var targetDay: CalendarDay?
}

struct TasteHistory: Codable, Equatable, Sendable {
    var enabled = FashionFeatures.personalizationEnabled
    private(set) var events: [TasteEvent] = []

    mutating func record(_ event: TasteEvent) {
        guard enabled, !event.features.values.isEmpty,
              !events.contains(where: { $0.sourceAction == event.sourceAction }) else { return }
        events.append(event)
    }

    mutating func setVote(_ vote: TasteVote, outfit: Outfit, day: CalendarDay, at timestamp: Date, features: TasteFeatures) {
        guard enabled else { return }
        let source = Self.voteSource(for: outfit)
        let kind: TasteEvent.Kind = vote == .like ? .like : .dislike
        if events.contains(where: { $0.sourceAction == source && $0.kind == kind }) { return }
        events.removeAll { $0.sourceAction == source }
        record(TasteEvent(sourceAction: source, timestamp: timestamp, day: CalendarDay(timestamp), occasion: outfit.occasion,
                          signature: outfit.fashionSignature, kind: kind, features: features, targetDay: day))
    }

    func vote(for outfit: Outfit) -> TasteEvent? {
        let source = Self.voteSource(for: outfit)
        return events.first { $0.sourceAction == source }
    }

    mutating func revoke(_ id: UUID) { events.removeAll { $0.id == id } }

    mutating func removeWear(_ outfit: Outfit, on day: CalendarDay) {
        let source = Self.wearSource(for: outfit, day: day)
        events.removeAll { $0.sourceAction == source || $0.sourceAction == source + "/edit" }
    }

    mutating func reset() { events.removeAll() }

    static func wearSource(for outfit: Outfit, day: CalendarDay) -> String { "wear/\(day.id)/\(outfit.fashionSignature)" }

    private static func voteSource(for outfit: Outfit) -> String { "vote/\(outfit.occasion.rawValue)/\(outfit.fashionSignature)" }

    func evidence() -> [(TasteEvent, Double)] {
        let ordered = events.filter { $0.featureVersion == TasteFeatures.version }.sorted {
            $0.timestamp == $1.timestamp ? $0.id.uuidString < $1.id.uuidString : $0.timestamp < $1.timestamp
        }
        var positive: [String: Double] = [:]
        return ordered.compactMap { event in
            guard event.kind.usesPositiveCap else { return (event, event.kind.strength) }
            let key = "\(event.day.id)/\(event.signature)"
            let weight = max(0, min(event.kind.strength, 2 - positive[key, default: 0]))
            positive[key, default: 0] += weight
            return weight > 0 ? (event, weight) : nil
        }
    }
}

struct TasteSnapshot: Sendable, Equatable {
    private struct Scope: Sendable, Equatable {
        var weights: [String: Double] = [:]
        var evidence = 0.0

        func probability(_ features: TasteFeatures) -> Double {
            let logit = features.values.keys.sorted().reduce(0.0) { sum, key in
                sum + weights[key, default: 0] * features.values[key, default: 0]
            }
            return 1 / (1 + exp(-max(-12, min(12, logit))))
        }

        mutating func update(_ features: TasteFeatures, label: Double, strength: Double) {
            let gradient = strength * (label - probability(features))
            for (key, value) in features.values {
                let updated = weights[key, default: 0] * (1 - 0.15 * 0.01) + 0.15 * gradient * value
                weights[key] = max(-4, min(4, updated))
            }
            let excess = weights.count - 10_000
            if excess > 0 {
                let removed = weights.sorted { a, b in
                    abs(a.value) == abs(b.value) ? a.key < b.key : abs(a.value) < abs(b.value)
                }.prefix(excess)
                for item in removed { weights.removeValue(forKey: item.key) }
            }
            evidence += strength
        }
    }

    static let empty = TasteSnapshot(history: TasteHistory())
    private var global = Scope()
    private var occasions: [Occasion: Scope] = [:]
    private(set) var eventCount = 0

    init(history: TasteHistory) {
        guard history.enabled else { return }
        for (event, strength) in history.evidence() {
            let target = event.kind == .dislike ? 0.0 : 1.0
            global.update(event.features, label: target, strength: strength)
            if let occasion = event.occasion {
                occasions[occasion, default: Scope()].update(event.features, label: target, strength: strength)
            }
            eventCount += 1
        }
    }

    var personalWeight: Double { 0.35 * global.evidence / (global.evidence + 12) }
    var evidenceStrength: Double { global.evidence }

    func preference(_ features: TasteFeatures, for occasion: Occasion?) -> Double {
        guard global.evidence > 0 else { return 0.5 }
        let baseline = global.probability(features)
        guard let occasion, let scope = occasions[occasion] else { return baseline }
        let mix = 0.5 * scope.evidence / (scope.evidence + 8)
        return (1 - mix) * baseline + mix * scope.probability(features)
    }
}

struct StyleObservation: Sendable {
    let outfits: Int
    let wear: Int
    let colors: [GarmentColor]
    let styles: [FashionStyle]
    let occasion: Occasion?

    init(history: TasteHistory, endingOn end: CalendarDay, windowDays: Int, before offset: Int = 0) {
        let last = end.adding(-offset)
        let first = last.adding(1 - windowDays)
        var daysByOutfit: Set<String> = []
        var worn: Set<String> = []
        var colorShares: [String: Double] = [:]
        var styleShares: [String: Double] = [:]
        var occasions: [Occasion: Int] = [:]
        for (event, strength) in history.evidence() where event.kind.usesPositiveCap && event.day >= first && event.day <= last {
            let key = "\(event.day.id)/\(event.signature)"
            if event.kind == .worn { worn.insert(key) }
            if daysByOutfit.insert(key).inserted, let occasion = event.occasion { occasions[occasion, default: 0] += 1 }
            for (feature, share) in event.features.values {
                if feature.hasPrefix("color/") { colorShares[String(feature.dropFirst(6)), default: 0] += strength * share }
                if feature.hasPrefix("style/") { styleShares[String(feature.dropFirst(6)), default: 0] += strength * share }
            }
        }
        func rankedKeys(_ shares: [String: Double]) -> [String] {
            shares.sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }.map(\.key)
        }
        outfits = daysByOutfit.count
        wear = worn.count
        colors = Array(rankedKeys(colorShares).compactMap(GarmentColor.init(rawValue:)).prefix(3))
        styles = Array(rankedKeys(styleShares).compactMap(FashionStyle.init(rawValue:)).prefix(3))
        occasion = occasions.sorted { a, b in a.value == b.value ? a.key.rawValue < b.key.rawValue : a.value > b.value }.first?.key
    }
}

@MainActor
protocol TasteLearning: AnyObject {
    func vote(_ vote: TasteVote, for outfit: Outfit, on day: CalendarDay, at timestamp: Date) throws
    func revokeTasteEvent(_ id: UUID) throws
    var tasteSnapshot: TasteSnapshot { get }
}

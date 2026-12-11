import Foundation

enum TasteVote: String, Codable, Equatable, Sendable {
    case like, dislike

    var title: String { self == .like ? "Îmi place" : "Nu îmi place" }
}

enum OutfitFeedbackReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case style, color, combination, formality, comfort, tooWarm, tooCold, weather, unavailable, alreadyWorn, notToday, other

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .other
    }

    var id: Self { self }
    var title: String {
        switch self {
        case .style: "Stilul"
        case .color: "Culorile"
        case .combination: "Combinația de piese"
        case .formality: "Codul vestimentar"
        case .comfort: "Confortul"
        case .tooWarm: "Prea călduroasă"
        case .tooCold: "Prea răcoroasă"
        case .weather: "Vremea"
        case .unavailable: "O piesă este indisponibilă"
        case .alreadyWorn: "Am purtat-o deja"
        case .notToday: "Altă dată"
        case .other: "Alt motiv"
        }
    }

    var isContextual: Bool {
        switch self {
        case .style, .color, .combination: false
        default: true
        }
    }

    fileprivate func matches(_ key: String) -> Bool {
        switch self {
        case .style: key.hasPrefix("style/") || key.hasPrefix("construction/") || key.hasPrefix("wearStyle/")
        case .color: key.hasPrefix("color/") || key.hasPrefix("colorPair/")
        case .combination: key.hasPrefix("itemPair/") || key.hasPrefix("subtypePair/") || key.hasPrefix("colorPair/")
        case .formality: key.hasPrefix("details/") && key.contains(":formality:")
        case .comfort: key.hasPrefix("comfort/")
        case .tooWarm, .tooCold: key.hasPrefix("thermal/")
        case .weather: key.hasPrefix("weather/") || key.hasPrefix("comfort/")
        case .unavailable, .alreadyWorn, .notToday, .other: false
        }
    }
}

struct TasteFeedbackContext: Codable, Equatable, Sendable {
    let temperature: FashionTemperature?
    let exposure: FashionExposure
    let rain: Bool
    var dressCode: FashionDressCode?
    var seasonOverride: WearSeason?

    init(_ context: RecommendationContext) {
        temperature = context.conditions.currentTemperature.map(FashionTemperature.bucket(for:))
        exposure = context.conditions.exposure
        rain = context.conditions.rain
        dressCode = context.conditions.dressCode
        seasonOverride = context.conditions.seasonOverride
    }

    // Journal thermal feedback has an explicitly selected temperature bucket
    // and exposure. Rain is not used by comfort/thermal scopes.
    init(temperature: FashionTemperature, exposure: FashionExposure, rain: Bool) {
        self.temperature = temperature
        self.exposure = exposure
        self.rain = rain
    }

    fileprivate var feedbackKey: String {
        [exposure.rawValue, temperature?.rawValue ?? "unknown", rain ? "rain" : "dry",
         dressCode?.rawValue ?? "default", seasonOverride?.rawValue ?? "calendar"].joined(separator: "/")
    }

    fileprivate var comfortKey: String? { temperature.map { "\(exposure.rawValue)/\($0.rawValue)" } }

    fileprivate var weatherKey: String? {
        guard exposure != .indoor, rain || temperature != nil else { return nil }
        return "weather/\(exposure.rawValue)/\(temperature?.rawValue ?? "unknown")/\(rain)"
    }
}

struct TasteFeatures: Codable, Equatable, Sendable {
    static let version = 3
    static let supportedVersions: Set<Int> = [1, 2, 3]
    let values: [String: Double]

    init(_ values: [String: Double]) {
        let candidates = values.keys.filter { values[$0]?.isFinite == true && values[$0] != 0 }
        // Preserve the most consequential signal in each family before filling
        // the budget by magnitude. Alphabetical truncation starved wearStyle.
        func stronger(_ a: String, _ b: String) -> Bool {
            let av = abs(values[a, default: 0]), bv = abs(values[b, default: 0])
            return av == bv ? a < b : av > bv
        }
        let groups = Dictionary(grouping: candidates) { String($0.split(separator: "/").first ?? "") }
        let reserved = groups.values.compactMap { $0.sorted(by: stronger).first }.sorted(by: stronger)
        let retained = Set(reserved.prefix(128))
        let valid = Array(reserved.prefix(128)) + candidates.filter { !retained.contains($0) }
            .sorted(by: stronger).prefix(max(0, 128 - retained.count))
        let norm = max(1, sqrt(valid.reduce(0) { $0 + pow(values[$1, default: 0], 2) }))
        self.values = Dictionary(uniqueKeysWithValues: valid.map { ($0, values[$0, default: 0] / norm) })
    }

    init(pieces: [FashionPiece], wearStyles: [UUID: OutfitWearStyle] = [:]) {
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
        let construction = pieces.flatMap { piece -> [String] in
            var tokens: [String] = []
            let role = piece.role.rawValue
            for key in ["fit", "waist_rise", "neckline", "leg_cut",
                        "hem_shape", "surface_texture", "heel_shape", "toe_shape", "shaft_height"] {
                if let value = piece.intelligence.choice(key) { tokens.append("\(role):\(key):\(value)") }
            }
            if let value = piece.silhouette {
                tokens.append("\(role):silhouette:\(value.rawValue)")
            }
            if let value = piece.length {
                tokens.append("\(role):length:\(value.rawValue)")
            }
            return tokens
        }
        add(construction, weight: 0.12, group: "construction")
        add(pieces.flatMap { piece in
            (wearStyles[piece.id]?.tokens ?? []).map { piece.role.rawValue + ":" + $0 }
        }, weight: 0.10, group: "wearStyle")
        add(pairs(core) { $0.id.uuidString }, weight: 0.14, group: "itemPair")
        if FashionTemplate.isComplete(pieces) {
            add([core.contains(where: { $0.role == .onePiece }) ? "onePiece" : "separates"], weight: 0.04, group: "template")
        }
        for piece in pieces where piece.role != .accessory {
            if let warmth = piece.warmth {
                features["comfort/\(piece.role.rawValue):\(warmth)", default: 0] += 0.12
                features["thermal/warmth", default: 0] += Double(warmth) * 0.06
            }
            if piece.role == .midLayer || piece.role == .outerwear {
                features["thermal/layers", default: 0] += 0.16
            }
            if let rain = piece.garment.fashionAttributes?.rainSuitable {
                features["weather/\(piece.role.rawValue):\(rain)", default: 0] += 0.16
            }
        }
        self.init(features)
    }

    fileprivate func selecting(_ includes: (String) -> Bool) -> Self {
        .init(values.filter { includes($0.key) })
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
    fileprivate(set) var sourceAction: String
    let timestamp: Date
    let day: CalendarDay
    let occasion: Occasion?
    let signature: String
    let kind: Kind
    let features: TasteFeatures
    var featureVersion = TasteFeatures.version
    var targetDay: CalendarDay?
    var reason: OutfitFeedbackReason?
    var context: TasteFeedbackContext?
}

struct TasteHistory: Codable, Equatable, Sendable {
    var enabled: Bool
    private(set) var events: [TasteEvent]

    init(enabled: Bool = FashionFeatures.personalizationEnabled, events: [TasteEvent] = []) {
        self.enabled = enabled
        self.events = Self.migrateFeedback(events)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? FashionFeatures.personalizationEnabled
        events = Self.migrateFeedback(try container.decodeIfPresent([TasteEvent].self, forKey: .events) ?? [])
    }

    mutating func record(_ event: TasteEvent) {
        guard enabled, !event.features.values.isEmpty,
              !events.contains(where: { $0.sourceAction == event.sourceAction }) else { return }
        events.append(event)
    }

    mutating func setVote(_ vote: TasteVote, outfit: Outfit, day: CalendarDay, at timestamp: Date, features: TasteFeatures,
                          reason: OutfitFeedbackReason? = nil, context: TasteFeedbackContext? = nil) {
        guard enabled, !features.values.isEmpty else { return }
        let kind: TasteEvent.Kind = vote == .like ? .like : .dislike
        let reason = vote == .dislike ? reason : nil
        let contextual = reason?.isContextual == true
        let scopedContext = contextual ? context : nil
        let source = contextual
            ? Self.contextSource(occasion: outfit.occasion, signature: outfit.feedbackSignature, day: day, context: scopedContext)
            : Self.voteSource(occasion: outfit.occasion, signature: outfit.feedbackSignature)
        if events.contains(where: { $0.sourceAction == source && $0.kind == kind && $0.reason == reason }) { return }
        events.removeAll { $0.sourceAction == source }
        record(TasteEvent(sourceAction: source, timestamp: timestamp, day: CalendarDay(timestamp), occasion: outfit.occasion,
                          signature: outfit.fashionSignature, kind: kind, features: features, targetDay: day,
                          reason: reason, context: scopedContext))
    }

    func vote(for outfit: Outfit) -> TasteEvent? {
        let source = Self.voteSource(occasion: outfit.occasion, signature: outfit.feedbackSignature)
        return events.first { $0.sourceAction == source }
    }

    func contextFeedback(for outfit: Outfit, in context: RecommendationContext) -> TasteEvent? {
        let source = Self.contextSource(occasion: outfit.occasion, signature: outfit.feedbackSignature,
                                        day: context.day, context: TasteFeedbackContext(context))
        return events.first { $0.sourceAction == source }
    }

    mutating func revoke(_ id: UUID) { events.removeAll { $0.id == id } }

    mutating func removeWear(_ outfit: Outfit, on day: CalendarDay) {
        let source = Self.wearSource(for: outfit, day: day)
        events.removeAll { $0.sourceAction == source || $0.sourceAction == source + "/edit" }
    }

    mutating func reset() { events.removeAll() }

    static func wearSource(for outfit: Outfit, day: CalendarDay) -> String { "wear/\(day.id)/\(outfit.fashionSignature)" }

    private static func voteSource(occasion: Occasion, signature: String) -> String {
        "vote/\(occasion.rawValue)/\(signature)"
    }

    private static func contextSource(occasion: Occasion, signature: String, day: CalendarDay,
                                      context: TasteFeedbackContext?) -> String {
        let settings = context ?? TasteFeedbackContext(.init(day: day, occasion: occasion))
        return "context-feedback/\(occasion.rawValue)/\(signature)/\(day.id)/\(settings.feedbackKey)"
    }

    private static func migrateFeedback(_ source: [TasteEvent]) -> [TasteEvent] {
        var result: [TasteEvent] = []
        var positions: [String: Int] = [:]
        for var event in source {
            guard event.kind == .dislike, event.reason?.isContextual == true, let occasion = event.occasion else {
                result.append(event)
                continue
            }
            if event.sourceAction == voteSource(occasion: occasion, signature: event.signature) {
                let target = event.targetDay ?? event.day
                event.targetDay = target
                event.sourceAction = contextSource(occasion: occasion, signature: event.signature, day: target, context: event.context)
            }
            guard event.sourceAction.hasPrefix("context-feedback/") else {
                result.append(event)
                continue
            }
            if let index = positions[event.sourceAction] {
                if orderedBefore(result[index], event) { result[index] = event }
            } else {
                positions[event.sourceAction] = result.count
                result.append(event)
            }
        }
        return result
    }

    fileprivate static func orderedBefore(_ first: TasteEvent, _ second: TasteEvent) -> Bool {
        if first.timestamp != second.timestamp { return first.timestamp < second.timestamp }
        if first.id != second.id { return first.id.uuidString < second.id.uuidString }
        return first.sourceAction < second.sourceAction
    }

    var orderedEvents: [TasteEvent] { events.sorted(by: Self.orderedBefore) }

    struct Evidence: Codable, Sendable {
        private var positive: [String: Double] = [:]
        private var actions: Set<String> = []

        mutating func weight(for event: TasteEvent) -> Double? {
            guard TasteFeatures.supportedVersions.contains(event.featureVersion), !event.features.values.isEmpty,
                  actions.insert(event.sourceAction).inserted else { return nil }
            guard event.kind.usesPositiveCap else { return event.kind.strength }
            let key = "\(event.day.id)/\(event.signature)"
            let weight = max(0, min(event.kind.strength, 2 - positive[key, default: 0]))
            positive[key, default: 0] += weight
            return weight > 0 ? weight : nil
        }
    }

    func evidence() -> [(TasteEvent, Double)] {
        var limits = Evidence()
        return orderedEvents.compactMap { event in
            limits.weight(for: event).map { (event, $0) }
        }
    }
}

struct TasteSnapshot: Codable, Sendable, Equatable {
    static let modelVersion = 5
    static let policyVersion = 3
    static let configurationVersion = 1

    private struct Scope: Codable, Sendable, Equatable {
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
            if weights.count > 10_000 {
                // Leave room for new features so consecutive events do not each sort a full scope.
                let removed = weights.sorted { a, b in
                    abs(a.value) == abs(b.value) ? a.key < b.key : abs(a.value) < abs(b.value)
                }.prefix(weights.count - 9_750)
                for item in removed { weights.removeValue(forKey: item.key) }
            }
            evidence += strength
        }
    }

    static let empty = TasteSnapshot(history: TasteHistory())
    private var global = Scope()
    private var occasions: [Occasion: Scope] = [:]
    private var contexts: [String: Scope] = [:]
    private var reportedRepeats: [String: Set<CalendarDay>] = [:]
    private(set) var eventCount = 0

    init(history: TasteHistory) {
        guard history.enabled else { return }
        for (event, strength) in history.evidence() {
            apply(event, strength: strength)
        }
    }

    mutating func apply(_ event: TasteEvent, strength: Double) {
        let reason = event.kind == .dislike ? event.reason : nil
        let features = event.features.selecting { key in
            reason?.matches(key) ?? !(key.hasPrefix("weather/") || key.hasPrefix("thermal/") || key.hasPrefix("comfort/"))
        }
        if reason == .alreadyWorn {
            if let day = event.targetDay { reportedRepeats[event.signature, default: []].insert(day) }
            return
        }
        guard !features.values.isEmpty else { return }
        let target = event.kind == .dislike && reason != .tooCold ? 0.0 : 1.0
        switch reason {
        case .comfort, .tooWarm, .tooCold, .weather:
            guard let context = event.context else { return }
            let key = reason == .weather ? context.weatherKey : context.comfortKey.map { "comfort/" + $0 }
            guard let key else { return }
            contexts[key, default: Scope()].update(features, label: target, strength: strength)
        case .formality:
            guard let occasion = event.occasion else { return }
            occasions[occasion, default: Scope()].update(features, label: target, strength: strength)
        case .style, .color, .combination, nil:
            global.update(features, label: target, strength: strength)
            if let occasion = event.occasion {
                occasions[occasion, default: Scope()].update(features, label: target, strength: strength)
            }
        case .unavailable, .alreadyWorn, .notToday, .other:
            return
        }
        eventCount += 1
    }

    var personalWeight: Double { 0.35 * global.evidence / (global.evidence + 12) }
    var evidenceStrength: Double { global.evidence }

    func preference(_ features: TasteFeatures, for occasion: Occasion?) -> Double {
        let baseline = global.probability(features)
        guard let occasion, let scope = occasions[occasion] else { return baseline }
        let mix = 0.5 * scope.evidence / (scope.evidence + 8)
        return (1 - mix) * baseline + mix * scope.probability(features)
    }

    func personalWeight(in context: RecommendationContext) -> Double {
        let occasionEvidence = context.occasion.flatMap { occasions[$0]?.evidence } ?? 0
        let contextualEvidence = matchingScopes(context).reduce(0) { $0 + $1.evidence }
        let evidence = max(global.evidence, occasionEvidence) + contextualEvidence
        return 0.35 * evidence / (evidence + 12)
    }

    func preference(_ features: TasteFeatures, in context: RecommendationContext) -> Double {
        estimate(features, in: context).probability
    }

    struct Estimate {
        let probability: Double
        let previousChoices: Bool
        let conditionsFeedback: Bool
    }

    func estimate(_ features: TasteFeatures, in context: RecommendationContext) -> Estimate {
        let baseline = preference(features, for: context.occasion)
        let adjusted = matchingScopes(context).reduce(baseline) { score, scope in
            let mix = 0.5 * scope.evidence / (scope.evidence + 4)
            return (1 - mix) * score + mix * scope.probability(features)
        }
        return Estimate(probability: adjusted, previousChoices: baseline > 0.5005,
                        conditionsFeedback: adjusted > baseline + 0.0005)
    }

    func repeatPenalty(for outfit: Outfit, in context: RecommendationContext) -> Double {
        guard let days = reportedRepeats[outfit.fashionSignature], !days.isEmpty else { return 0 }
        return (0...3).contains { days.contains(context.day.adding(-$0)) } ? 0.045 : 0
    }

    func contextualPreference(_ features: TasteFeatures, in context: RecommendationContext) -> Double? {
        let scopes = matchingScopes(context)
        guard !scopes.isEmpty else { return nil }
        return scopes.reduce(0.5) { score, scope in
            let mix = 0.5 * scope.evidence / (scope.evidence + 4)
            return (1 - mix) * score + mix * scope.probability(features)
        }
    }

    private func matchingScopes(_ context: RecommendationContext) -> [Scope] {
        guard !contexts.isEmpty else { return [] }
        let key = TasteFeedbackContext(context)
        return [key.comfortKey.map { "comfort/" + $0 }, key.weatherKey].compactMap { $0.flatMap { contexts[$0] } }
    }
}

struct StyleObservation: Sendable {
    struct Pair<Value: Hashable & Sendable>: Hashable, Sendable {
        let first: Value
        let second: Value
    }

    struct OccasionStyle: Sendable {
        let occasion: Occasion
        let style: FashionStyle
        let outfits: Int
    }

    let outfits: Int
    let wear: Int
    let colors: [GarmentColor]
    let styles: [FashionStyle]
    let occasion: Occasion?
    let colorCombinations: [Pair<GarmentColor>]
    let garmentCombinations: [Pair<UUID>]
    let byOccasion: [OccasionStyle]

    init(history: TasteHistory, endingOn end: CalendarDay, windowDays: Int, before offset: Int = 0,
         ownedIDs: Set<UUID> = []) {
        let last = end.adding(-offset)
        let first = last.adding(1 - windowDays)
        var daysByOutfit: Set<String> = []
        var worn: Set<String> = []
        var colorShares: [String: Double] = [:]
        var styleShares: [String: Double] = [:]
        var occasions: [Occasion: Int] = [:]
        var occasionOutfits: [Occasion: Set<String>] = [:]
        var occasionStyles: [Occasion: [String: Double]] = [:]
        var colorPairs: [String: Set<String>] = [:]
        var garmentPairs: [String: Set<String>] = [:]
        func decodePair<Value: Hashable & Sendable>(_ token: String, as decode: (String) -> Value?) -> Pair<Value>? {
            let values = token.split(separator: "|").compactMap { part -> Value? in
                guard let separator = part.firstIndex(of: ":") else { return nil }
                return decode(String(part[part.index(after: separator)...]))
            }
            guard values.count == 2 else { return nil }
            return Pair(first: values[0], second: values[1])
        }
        for (event, strength) in history.evidence() where event.kind.usesPositiveCap && event.day >= first && event.day <= last {
            let key = "\(event.day.id)/\(event.signature)"
            if event.kind == .worn { worn.insert(key) }
            if daysByOutfit.insert(key).inserted, let occasion = event.occasion { occasions[occasion, default: 0] += 1 }
            if let occasion = event.occasion { occasionOutfits[occasion, default: []].insert(key) }
            for (feature, share) in event.features.values {
                if feature.hasPrefix("color/") { colorShares[String(feature.dropFirst(6)), default: 0] += strength * share }
                if feature.hasPrefix("style/") {
                    let token = String(feature.dropFirst(6))
                    styleShares[token, default: 0] += strength * share
                    if let occasion = event.occasion { occasionStyles[occasion, default: [:]][token, default: 0] += strength * share }
                }
                if feature.hasPrefix("colorPair/"),
                   let pair = decodePair(String(feature.dropFirst(10)), as: GarmentColor.init(rawValue:)),
                   pair.first != .other, pair.second != .other {
                    let ordered = [pair.first.rawValue, pair.second.rawValue].sorted()
                    colorPairs["color:\(ordered[0])|color:\(ordered[1])", default: []].insert(key)
                }
                if feature.hasPrefix("itemPair/"),
                   let pair = decodePair(String(feature.dropFirst(9)), as: UUID.init(uuidString:)),
                   ownedIDs.contains(pair.first), ownedIDs.contains(pair.second) {
                    let ordered = [pair.first.uuidString, pair.second.uuidString].sorted()
                    garmentPairs["item:\(ordered[0])|item:\(ordered[1])", default: []].insert(key)
                }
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
        func repeated(_ counts: [String: Set<String>]) -> [String] {
            Array(rankedKeys(counts.mapValues { Double($0.count) }).filter { counts[$0, default: []].count >= 2 }.prefix(3))
        }
        colorCombinations = repeated(colorPairs).compactMap { decodePair($0, as: GarmentColor.init(rawValue:)) }
        garmentCombinations = repeated(garmentPairs).compactMap { decodePair($0, as: UUID.init(uuidString:)) }
        byOccasion = Occasion.allCases.compactMap { occasion in
            let count = occasionOutfits[occasion, default: []].count
            guard count >= 3, let style = rankedKeys(occasionStyles[occasion, default: [:]]).first.flatMap(FashionStyle.init(rawValue:)) else {
                return nil
            }
            return OccasionStyle(occasion: occasion, style: style, outfits: count)
        }
    }
}

@MainActor
protocol TasteLearning: AnyObject {
    func vote(_ vote: TasteVote, for outfit: Outfit, on day: CalendarDay, at timestamp: Date,
              reason: OutfitFeedbackReason?, context: RecommendationContext?) throws
    func revokeTasteEvent(_ id: UUID) throws
    var tasteSnapshot: TasteSnapshot { get }
}

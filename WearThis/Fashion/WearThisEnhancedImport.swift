import Foundation
import ImageIO
import UniformTypeIdentifiers

struct WearThisEnhancedImport: Sendable {
    let recognizer: any WearThisCloudRecognition
    let authorizationIsCurrent: @Sendable () -> Bool
    var reserve: @Sendable (Bool) async -> Bool = { _ in true }
    var quotaExhausted: @Sendable () async -> Void = {}

    static func configured() -> Self? {
        #if DEBUG && WEARTHIS_PRIVATE_BETA
        if ProcessInfo.processInfo.arguments.contains("-wearthis-taxonomy-qa-native-marqo") { return nil }
        #endif
        guard let authorization = WearThisEnhancedSettings.snapshot() else { return nil }
        return .init(recognizer: WearThisGeminiTransport(apiKey: authorization.apiKey, photoModel: authorization.photoModel),
                     authorizationIsCurrent: { WearThisEnhancedSettings.isCurrent(authorization) },
                     reserve: { decision in
                         await WearThisEnhancedBudget.shared.reserve(project: authorization.projectID, decision: decision,
                             limit: decision ? min(24, authorization.decisionRequestsPerDay) : min(24, authorization.flashRequestsPerDay))
                     }, quotaExhausted: { await WearThisEnhancedBudget.shared.stop(project: authorization.projectID) })
    }

    /// The caller passes only its locally validated, bounded Vision foreground.
    /// No source bytes, EXIF, filenames, lookup IDs or user labels are uploaded.
    static func sanitizedImage(_ foreground: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(foreground as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 900
              ] as CFDictionary),
              let data = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), CFDataGetLength(data) <= (2 << 20) else { return nil }
        return data as Data
    }

    func flash(_ image: Data) async -> WearThisCloudPrediction? {
        guard !Task.isCancelled, authorizationIsCurrent(), await reserve(false),
              !Task.isCancelled, authorizationIsCurrent() else { return nil }
        guard let result = await recognizer.flash(image: image) else { return nil }
        if result.rateLimited { await quotaExhausted(); return result }
        return !Task.isCancelled && authorizationIsCurrent() ? result : nil
    }

    func resolve(_ flash: WearThisCloudPrediction?, image: Data, local: GarmentAttributeDraft) async -> WearThisEnhancedProposal? {
        guard !Task.isCancelled, authorizationIsCurrent(), flash?.rateLimited != true else { return nil }
        let fields = flash?.fields ?? [:]
        let candidates = WearThisEnhancedProposal.questions(fields, local: local)
        var verdicts: [String: WearThisCloudDecision] = [:]
        if !candidates.isEmpty, await reserve(true), !Task.isCancelled, authorizationIsCurrent() {
            verdicts = await recognizer.decide(image: image, options: candidates)
            if verdicts.values.contains(where: \.rateLimited) {
                await quotaExhausted()
                verdicts = [:]
            }
        }
        guard !Task.isCancelled, authorizationIsCurrent() else { return nil }
        return WearThisEnhancedProposal.fuse(fields, decisions: verdicts, local: local)
    }
}

/// At most two network jobs are active. An import can stage the full batch,
/// but queued foregrounds are streamed from their staged URL only when eligible.
actor WearThisEnhancedLane {
    static let shared = WearThisEnhancedLane()
    private var active = 0

    func enter() async -> Bool {
        for _ in 0..<600 {
            guard !Task.isCancelled else { return false }
            if active < 2 { active += 1; return true }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        return false
    }

    func leave() { active -= 1 }
}

/// A non-waiting budget: no network request delays the UI or waits for a slot.
/// UTC daily ceilings also survive restart. A 429 stops both calls for the day.
private actor WearThisEnhancedBudget {
    static let shared = WearThisEnhancedBudget()
    private let defaults = UserDefaults.standard
    private func key(_ project: String) -> String {
        "wearthis.enhanced.\(project).\(Int(Date().timeIntervalSince1970 / 86_400))"
    }
    func reserve(project: String, decision: Bool, limit: Int) -> Bool {
        let prefix = key(project)
        guard limit > 0, !defaults.bool(forKey: prefix + ".stopped") else { return false }
        let counter = prefix + (decision ? ".decision" : ".flash")
        let count = defaults.integer(forKey: counter)
        guard count < limit else { return false }
        defaults.set(count + 1, forKey: counter)
        return true
    }
    func stop(project: String) { defaults.set(true, forKey: key(project) + ".stopped") }
}

struct WearThisEnhancedProposal: Sendable {
    var values: [GarmentAttribute: String] = [:]
    let baseCategory: GarmentCategory
    var resolvedCategory = false
    var multiple = false
    /// Optional canonical evidence for explicit review only. Never persisted
    /// as garment attributes or included in Decision 1's accepted values.
    var taxonomyEvidence: GarmentOntologyMetadata?

    private static let materialDescriptions: Set<String> = [
        "denim", "knit", "lace", "sheer_woven", "woven", "satin_like", "leather_like",
        "jersey", "fleece", "velvet_like", "tweed_like"
    ]

    private static func category(_ fields: [String: String]) -> GarmentCategory? {
        guard let value = fields["category"].flatMap(GarmentCategory.init(rawValue:)),
              GarmentCategory.importCategories.contains(value) else { return nil }
        return value
    }
    private static func color(_ fields: [String: String]) -> GarmentColor? {
        fields["primary"].flatMap(GarmentColor.init(rawValue:)).flatMap { $0 == .other ? nil : $0 }
    }
    private static func count(_ fields: [String: String]) -> Int? {
        fields["piece_count"].flatMap(Int.init).flatMap { (0...3).contains($0) ? $0 : nil }
    }
    private static func choices(_ values: String...) -> [String] {
        var seen = Set<String>()
        return (values + ["unknown"]).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func questions(_ flash: [String: String], local draft: GarmentAttributeDraft) -> [String: [String]] {
        let garment = draft.garment
        // Independent, image-only multiplicity check on every eligible garment.
        // Never send the user's corrections or expand the arbitration vocabulary.
        var result = ["piece_count": ["none", "one", "two", "three_plus", "unknown"]]
        guard count(flash) == 1 else { return result }
        if let proposed = category(flash), !draft.protects(.category),
           proposed != garment.category || draft.betaReviewFields.contains(.category) {
            result["category"] = choices(garment.category == .unknown ? "" : garment.category.rawValue, proposed.rawValue)
        }
        if garment.color == .other, !draft.protects(.color), let proposed = color(flash) {
            result["primary"] = choices(proposed.rawValue)
        }
        let consensualCategory = garment.category == .unknown ? category(flash) : garment.category
        if let cat = consensualCategory, cat == category(flash),
           let old = garment.fashionAttributes?.subtype, !draft.protects(.subtype),
           let different = flash["subtype"].flatMap(FashionSubtype.init(rawValue:)),
           old != different, FashionSubtype.importOptions(for: cat).contains(different) {
            result["subtype"] = choices(old.rawValue, different.rawValue)
        }
        return result
    }

    static func fuse(_ flash: [String: String], decisions: [String: WearThisCloudDecision],
                     local draft: GarmentAttributeDraft,
                     taxonomy: CanonicalGarmentTaxonomy? = MarqoBetaProvider.taxonomyShadowEnabled ? .shared : nil) -> Self {
        let garment = draft.garment
        var output = Self(baseCategory: garment.category)
        let allowed = questions(flash, local: draft)
        func accepted(_ field: String) -> String? {
            guard let answer = decisions[field], !answer.rateLimited,
                  let confidence = answer.confidence, confidence.isFinite, (0.85...1).contains(confidence),
                  let value = answer.value, value != "unknown", allowed[field]?.contains(value) == true else { return nil }
            return value
        }
        if ["two", "three_plus"].contains(accepted("piece_count") ?? "") {
            output.multiple = true
            return output
        }
        // Unavailable/uncertain Decision never blocks a sound Flash + local result.
        // A contradictory zero does not classify an otherwise valid cutout.
        guard count(flash) == 1, let flashCategory = category(flash) else { return output }
        if let chosen = accepted("category") {
            output.values[.category] = chosen
            output.resolvedCategory = true
        }
        let selectedCategory = output.values[.category].flatMap(GarmentCategory.init(rawValue:)) ?? garment.category
        guard selectedCategory == flashCategory else { return output }
        if let acceptedPrimary = accepted("primary"), garment.color == .other { output.values[.color] = acceptedPrimary }

        if let proposed = flash["subtype"].flatMap(FashionSubtype.init(rawValue:)),
           FashionSubtype.importOptions(for: selectedCategory).contains(proposed) {
            if let decided = accepted("subtype") { output.values[.subtype] = decided }
            else if allowed["subtype"] == nil { output.values[.subtype] = proposed.rawValue }
        }
        if let value = flash["secondary"] {
            let colors = value.isEmpty ? [] : value.split(separator: ",", omittingEmptySubsequences: false)
                .map { GarmentColor(rawValue: String($0)) }
            if colors.count <= 5 && colors.allSatisfy({ $0 != nil && $0 != .other }) {
                let primary = output.values[.color] ?? garment.color.rawValue
                output.values[.secondaryColors] = Set(colors.compactMap { $0?.rawValue }).subtracting([primary]).sorted().joined(separator: ",")
            }
        }
        if let v = flash["pattern"], FashionPattern(rawValue: v) != nil { output.values[.pattern] = v }
        if let v = flash["silhouette"], FashionSilhouette(rawValue: v) != nil { output.values[.silhouette] = v }
        if let v = flash["length"], FashionLength(rawValue: v) != nil { output.values[.length] = v }
        if let taxonomy {
            let stableColor = output.values[.color].flatMap(GarmentColor.init(rawValue:)) ?? garment.color
            output.taxonomyEvidence = WearThisTaxonomyCloudVocabulary.evidence(
                flash, taxonomy: taxonomy, category: selectedCategory, legacyColor: stableColor
            )
        }
        if let v = flash["material"], materialDescriptions.contains(v) {
            // Keep apparent appearance separate from a claim of fibre composition.
            output.values[.material] = v.replacingOccurrences(of: "_", with: "-")
        }
        return output
    }
}

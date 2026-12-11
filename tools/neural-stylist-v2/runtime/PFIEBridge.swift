#if PFIE_EVALUATION || (DEBUG && WEARTHIS_PRIVATE_BETA)
import Foundation
#if DEBUG && WEARTHIS_PRIVATE_BETA
import CryptoKit
#endif

/// Host-only feature projection, using the same FashionPiece as PFIE.
/// No teacher labels, inferred worn geometry, or unobserved styling states.
enum NeuralPFIEInput {
    struct Visual: Sendable {
        let photoRevision: UUID
        let values: [Float] // Caller must obtain these from the verified pinned Marqo cache.
    }

    private static func known(_ item: Garment, _ field: GarmentAttribute) -> Bool {
        item.attributeProvenance?[field]?.source.isUserValue ?? true
    }

    private static func level(_ value: Int) -> String? {
        [1: "low", 2: "medium", 3: "high"][value]
    }

    // Only exact, representable legacy values. Never infer composition from
    // appearance or translate free-form material descriptions into fake facts.
    private static func normalized(_ value: String?) -> String {
        (value ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ro"))
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func legacyFit(_ value: String?) -> String? {
        switch normalized(value) {
        case "fitted", "cambrat", "cambrata": return "fitted"
        case "slim", "slim fit": return "slim"
        case "regular", "regular fit": return "regular"
        case "straight", "drept", "dreapta": return "straight"
        case "relaxed", "relaxed fit", "lejer", "lejera": return "relaxed"
        case "oversize", "oversized": return "oversized"
        default: return nil
        }
    }

    private static func legacyFabric(_ value: String?) -> String? {
        switch normalized(value) {
        case "denim": return "denim"
        case "tweed": return "tweed"
        case "corduroy", "raiat": return "corduroy"
        case "velvet", "catifea": return "velvet"
        case "satin": return "satin"
        case "chiffon": return "chiffon"
        case "lace", "dantela": return "lace"
        case "fleece": return "fleece"
        case "knit", "tricot": return "knit"
        case "crochet", "crosetat": return "crochet"
        default: return nil
        }
    }

    private static func legacySurface(_ value: FashionTexture?) -> String? {
        switch value {
        case .smooth?: return "smooth"
        case .textured?: return "textured"
        case .sheen?: return "glossy"
        default: return nil
        }
    }

    private static func mergeExact(_ key: String, _ value: String?, into attrs: inout NeuralStylistFeatureEncoder.Object) {
        guard let value else { return }
        if let canonical = attrs[key] as? String, canonical != value {
            attrs.removeValue(forKey: key)
        } else {
            attrs[key] = value
        }
    }

    private static func role(_ piece: FashionPiece) -> String? {
        switch piece.role {
        case .top: return "top"
        case .bottom: return "bottom"
        case .footwear: return "shoes"
        case .midLayer: return "mid"
        case .outerwear: return "outer"
        case .onePiece: return "one_piece"
        case .accessory:
            if piece.intelligence.canonicalFamily == "bags" { return "bag" }
            if ["scarf", "foulard"].contains(piece.intelligence.canonicalType ?? "") { return "scarf" }
            return "accessory"
        case .unknown: return nil
        }
    }

    static func declaration(_ piece: FashionPiece, visual: Visual? = nil, wearStyle: OutfitWearStyle? = nil, layerPosition: Int? = nil) -> NeuralStylistFeatureEncoder.Object? {
        guard let role = role(piece) else { return nil }
        let item = piece.garment
        let intelligence = piece.intelligence
        var attrs: NeuralStylistFeatureEncoder.Object = [:]
        for (key, fact) in intelligence.facts {
            switch fact.value {
            case .choice(let value): attrs[key] = value
            case .choices(let values): attrs[key] = values
            case .level(let value): attrs[key] = level(value)
            case .boolean(let value): attrs[key] = value
            case .millimeters(let value): attrs[key] = value
            case .fiberBlend: break // No compatible neural schema field for verified fiber percentages.
            }
        }
        let legacy = item.resolvedOntology
        attrs["canonical_type"] = intelligence.canonicalType ??
            (legacy?.typeSource == .legacyMapping && known(item, .subtype) ? legacy?.typeID : nil)
        if let primary = intelligence.colors?.primary {
            attrs["primary_color"] = primary.familyID
            attrs["primary_shade"] = primary.shadeID
        } else if item.color != .other && known(item, .color) {
            attrs["primary_color"] = item.color.rawValue
        }
        let canonicalSecondary = intelligence.colors?.secondary.map(\.familyID) ?? []
        let legacySecondary = known(item, .secondaryColors) ? item.fashionAttributes?.secondaryColors?.map(\.rawValue) : nil
        if !canonicalSecondary.isEmpty {
            if legacySecondary == nil || Set(legacySecondary ?? []) == Set(canonicalSecondary) {
                attrs["secondary_colors"] = canonicalSecondary.sorted()
            }
        } else if let legacySecondary { attrs["secondary_colors"] = legacySecondary.sorted() }
        if !intelligence.measuredPalette.isEmpty {
            let fractions = FashionColor.labelCoverage(intelligence.measuredPalette)
            if let primary = fractions.first, primary.color.rawValue == attrs["primary_color"] as? String {
                attrs["primary_color_fraction"] = primary.fraction
                attrs["secondary_color_fraction"] = fractions.dropFirst().reduce(0.0) { $0 + $1.fraction }
            }
        }
        if known(item, .formality), let explicit = item.fashionAttributes?.formality {
            attrs["formality"] = explicit.value
        }
        if attrs["pattern"] == nil && known(item, .pattern) { attrs["pattern"] = item.fashionAttributes?.pattern?.rawValue }
        if attrs["silhouette"] == nil && known(item, .silhouette) { attrs["silhouette"] = item.fashionAttributes?.silhouette?.rawValue }
        if attrs["length"] == nil && known(item, .length) { attrs["length"] = item.fashionAttributes?.length?.rawValue }
        // These explicit legacy fields used to stop at the old PFIE engine.
        // Forward them through the unchanged v2.0.2 contract; conflicts stay unknown.
        if known(item, .fit) {
            mergeExact("fit", legacyFit(item.fashionAttributes?.fit), into: &attrs)
        }
        if known(item, .material) {
            mergeExact("fabric", legacyFabric(item.fashionAttributes?.material), into: &attrs)
        }
        if known(item, .texture) {
            mergeExact("surface_texture", legacySurface(item.fashionAttributes?.texture), into: &attrs)
        }
        // Conflicting mapped fields must remain unknown. Preserve canonical-only shapes
        // (e.g. flowing/midi) that have no equivalent in the old enum.
        if let old = item.fashionAttributes?.silhouette, let value = intelligence.choice("silhouette"),
           let mapped = FashionSilhouette(rawValue: value), old != mapped { attrs.removeValue(forKey: "silhouette") }
        if let old = item.fashionAttributes?.length, let value = intelligence.choice("length"),
           let mapped = FashionLength(rawValue: value), old != mapped { attrs.removeValue(forKey: "length") }
        if let old = item.fashionAttributes?.pattern, let value = intelligence.choice("pattern"),
           let mapped = FashionPattern(rawValue: value), old != mapped { attrs.removeValue(forKey: "pattern") }
        if let old = item.fashionAttributes?.warmth, let confirmed = intelligence.level("warmth"), old != confirmed {
            attrs.removeValue(forKey: "warmth")
        } else if attrs["warmth"] == nil, known(item, .warmth), let explicit = item.fashionAttributes?.warmth {
            attrs["warmth"] = level(explicit)
        }

        // Slot roles express intended garment order, not measured on-body geometry.
        let position = layerPosition ?? (piece.role == .midLayer ? 1 : (piece.role == .outerwear ? 2 : 0))
        var state: NeuralStylistFeatureEncoder.Object = ["layer_position": position]
        if let wearStyle {
            state["tuck"] = wearStyle.tuck?.rawValue
            state["closure"] = wearStyle.closure?.rawValue
            state["sleeves_rolled"] = wearStyle.sleevesRolled
            state["trouser_cuffs"] = wearStyle.trouserCuffs
            state["belted"] = wearStyle.belted
        }
        var row: NeuralStylistFeatureEncoder.Object = ["id": item.id.uuidString, "role": role,
            "attrs": attrs, "state": state]
        if let visual, item.photoID == visual.photoRevision { row["embedding"] = visual.values }
        return row
    }

    static func context(_ context: RecommendationContext) -> NeuralStylistFeatureEncoder.Object {
        var row: NeuralStylistFeatureEncoder.Object = ["exposure": context.conditions.exposure.rawValue,
                                                        "rain": context.conditions.rain]
        switch context.occasion {
        case .office?: row["occasion"] = "office"
        case .errands?: row["occasion"] = "errands"
        case .event?: row["occasion"] = "event"
        case .vacation?: row["occasion"] = "travel"
        case .goingOut?: break // No exact going-out token in v2.0.2; do not guess dinner or city leisure.
        case nil: break
        }
        row["season"] = context.season?.rawValue ?? "all_season"
        row["temperature_c"] = context.conditions.currentTemperature
        row["activity"] = context.conditions.activity?.neuralValue
        if let goal = context.conditions.stylingGoal { row["style_goals"] = [goal.rawValue] }
        switch context.conditions.dressCode {
        case .casual?: row["dress_code"] = "casual"
        case .smartCasual?: row["dress_code"] = "smart_casual"
        case .businessFormal?: row["dress_code"] = "business_formal"
        case .sport?: row["dress_code"] = "athletic"
        case .event?: row["dress_code"] = "dressy"
        case .relaxedOffice?, .conservativeOffice?, .businessCasual?, .interview?, .restaurant?, .cocktail?, .gala?: break
        case nil: break
        }
        // Forward only explicit directions with an exact schema token.
        switch context.conditions.styleDirection {
        case .classic?: row["aesthetic_intent"] = "classic"
        case .minimalist?: row["aesthetic_intent"] = "minimalist"
        case .streetwear?: row["aesthetic_intent"] = "streetwear"
        case .sporty?: row["aesthetic_intent"] = "sporty"
        case .smartCasual?: row["aesthetic_intent"] = "smart_casual"
        default: break
        }
        return row
    }

    static func encode(_ candidate: OutfitCandidate, request: RecommendationRequest,
                       wardrobe: [Garment], profiles: [UUID: FashionImageProfile] = [:],
                       visual: [UUID: Visual] = [:],
                       using encoder: NeuralStylistFeatureEncoder) throws -> NeuralStylistFeatureEncoder.Side {
        let picked = candidate.outfit.garments(in: wardrobe).map { FashionPiece($0, profile: profiles[$0.id]) }
        guard picked.count == candidate.outfit.garmentIDs.count else {
            throw NeuralStylistFeatureEncoder.ContractError.malformed("missing garment")
        }
        let pieces: [FashionPiece]
        if let placements = candidate.outfit.layering {
            guard let arranged = StyleLayering.arranged(picked, placements: placements, context: request.context) else {
                throw NeuralStylistFeatureEncoder.ContractError.malformed("invalid layer assignment")
            }
            pieces = arranged
        } else { pieces = picked }
        guard FashionTemplate.isComplete(pieces, stacked: candidate.outfit.layering != nil), pieces.allSatisfy({ $0.garment.isAvailable && FashionEligibility.allows($0, in: request.context) }),
              request.requiredIDs.isSubset(of: Set(pieces.map(\.id))),
              request.excludedIDs.isDisjoint(with: Set(pieces.map(\.id))),
              request.poolIDs.map({ Set(pieces.map(\.id)).isSubset(of: $0) }) ?? true
        else { throw NeuralStylistFeatureEncoder.ContractError.malformed("ineligible outfit") }
        let placements = candidate.outfit.layering ?? []
        let stacked = placements.filter { $0.role == .midLayer } + placements.filter { $0.role == .outerwear }
        let positions = Dictionary(uniqueKeysWithValues: stacked.enumerated().map { ($1.garmentID, $0 + 1) })
        let styles = candidate.outfit.activeWearStyles
        let rows = pieces.compactMap { declaration($0, visual: visual[$0.id], wearStyle: styles[$0.id], layerPosition: positions[$0.id]) }
        guard rows.count == pieces.count else { throw NeuralStylistFeatureEncoder.ContractError.malformed("unknown role") }
        var relation: NeuralStylistFeatureEncoder.Object = [:]
        if styles.values.contains(where: { $0.innerEdgeVisible == true }) { relation["layer_edges_visible"] = true }
        return try encoder.encode(["id": candidate.id, "a": rows, "b": rows, "context": context(request.context),
                                   "a_evidence": relation, "b_evidence": relation]).a
    }
}

/// Host-only, typed adapter for real OutfitRecommender output. Never selected by the iOS app.
enum PFIEBridge {
    static func rank(
        _ baseline: RecommendationResult, request: RecommendationRequest, wardrobe: [Garment],
        profiles: [UUID: FashionImageProfile] = [:], experimentalOptIn: Bool = false,
        priorityBand: (OutfitCandidate) -> Int?,
        score: (OutfitCandidate) throws -> Double?
    ) -> PFIENeuralDecision<OutfitCandidate> {
        let items = Dictionary(grouping: wardrobe, by: \.id)
        let unique = items.compactMapValues { $0.count == 1 ? $0[0] : nil }
        let usable = unique.values.filter { $0.isAvailable && (request.poolIDs?.contains($0.id) ?? true) }
        let pieces = Dictionary(uniqueKeysWithValues: usable.map { ($0.id, FashionPiece($0, profile: profiles[$0.id])) })
        let banned = request.excludedOutfits.union(request.shown)
        let available = Set(pieces.keys.map(\.uuidString))
        let requestIDs = PFIENeuralRequest(available: available,
                                           locked: Set(request.requiredIDs.map(\.uuidString)),
                                           excluded: Set(request.excludedIDs.map(\.uuidString)))
        var allBandsKnown = true
        let proposed = baseline.candidates.map { candidate -> NeuralCandidate<OutfitCandidate> in
            let ids = candidate.outfit.garmentIDs
            let picked = ids.compactMap { pieces[$0] }
            let resolved: [FashionPiece]?
            if let placements = candidate.outfit.layering {
                resolved = StyleLayering.arranged(picked, placements: placements, context: request.context)
            } else {
                resolved = !request.intentionalLayering && FashionTemplate.isComplete(picked) ? picked : nil
            }
            let valid = picked.count == ids.count && !banned.contains(Set(ids)) &&
                (resolved?.allSatisfy { FashionEligibility.allows($0, in: request.context) } == true)
            let band = valid ? priorityBand(candidate) : nil
            if valid && band == nil { allBandsKnown = false }
            return .init(id: candidate.id, garmentIDs: ids.map(\.uuidString), verifiedByPFIE: valid,
                         priorityBand: band ?? 0, payload: candidate)
        }
        // No real protection bands means no candidate can move in the experimental route.
        return PFIENeuralReranker.rank(proposed, for: requestIDs,
                                      experimentalOptIn: experimentalOptIn && baseline.issue == nil) { candidate in
            guard allBandsKnown else { return nil }
            return try score(candidate.payload)
        }
    }
}
#if DEBUG && WEARTHIS_PRIVATE_BETA
/// Actual app path, compiled only in BetaDebug. No runtime extraction or
/// network access; the signed bundle contains only locally staged candidates.
actor NeuralAppRuntime {
    static let shared = NeuralAppRuntime()
    static let enabled = Bundle.main.bundleIdentifier == "ro.wearthis.ios.beta"
        && ProcessInfo.processInfo.arguments.contains("-wearthis-neural-rank")
    // Existing neural opt-in remains required. Keep the old ranking as an A/B control.
    static let expandedRankingEnabled = enabled
        && !ProcessInfo.processInfo.arguments.contains("-wearthis-neural-legacy-ranking")

    private struct Receipt: Decodable {
        let version: Int
        let experimental_only: Bool
        let diagnostic: Bool
        let arm: String
        let schema_sha256: String
        let model_files: [String: String]
        let requires_complete_visual: Bool
    }

    private var checkpoint: PFIECheckpoint?
    private var receipt: Receipt?
    private var attempted = false

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func load() -> Bool {
        if attempted { return checkpoint != nil && receipt != nil }
        attempted = true
        do {
            guard let resources = Bundle.main.resourceURL else { return false }
            let root = resources.appending(path: "WearThisNeuralExperimental", directoryHint: .isDirectory)
            let schema = root.appending(path: "feature_schema.json")
            let receiptURL = root.appending(path: "runtime_receipt.json")
            func small(_ url: URL) throws -> Data {
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize,
                      (1...1_048_576).contains(size) else { throw CocoaError(.coderInvalidValue) }
                return try Data(contentsOf: url)
            }
            let r = try JSONDecoder().decode(Receipt.self, from: small(receiptURL))
            guard r.version == 1, r.experimental_only, !r.diagnostic,
                  ["metadata_linear", "metadata_relational", "marqo_relational", "hybrid_relational"].contains(r.arm),
                  r.requires_complete_visual == ["marqo_relational", "hybrid_relational"].contains(r.arm),
                  digest(try small(schema)) == r.schema_sha256,
                  (1...128).contains(r.model_files.count) else { return false }
            let model = root.appending(path: "NeuralStylistV2.mlmodelc", directoryHint: .isDirectory)
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            let modelInfo = try model.resourceValues(forKeys: keys)
            guard modelInfo.isDirectory == true, modelInfo.isSymbolicLink == false,
                  let listing = FileManager.default.enumerator(at: model, includingPropertiesForKeys: Array(keys)) else { return false }
            var verified: [String: String] = [:]
            var total = 0
            let prefix = model.standardizedFileURL.path + "/"
            for case let file as URL in listing {
                let info = try file.resourceValues(forKeys: keys)
                guard info.isSymbolicLink == false else { return false }
                if info.isDirectory == true { continue }
                guard info.isRegularFile == true, let size = info.fileSize, size >= 0,
                      size <= 24 * 1024 * 1024 - total, verified.count < 128,
                      file.standardizedFileURL.path.hasPrefix(prefix) else { return false }
                total += size
                let relative = String(file.standardizedFileURL.path.dropFirst(prefix.count))
                verified[relative] = digest(try Data(contentsOf: file))
            }
            guard total > 0, verified == r.model_files else { return false }
            let loaded = try PFIECheckpoint(model: model, schema: schema, canonicalSchemaSHA256: r.schema_sha256)
            guard loaded.arm == r.arm, !loaded.diagnostic,
                  loaded.requiresCompleteVisual == r.requires_complete_visual, loaded.declaredInputs != nil else { return false }
            checkpoint = loaded
            receipt = r
            return true
        } catch { return false }
    }

    private struct Band: Hashable {
        let retained: Int
        let limited: Bool
        let qualityPass: Bool
        let score: Int? // Legacy experiment only: never a hard eligibility constraint.
        let weather: Int?
        let localTaste: Int?
    }

    func rank(_ baseline: RecommendationResult, request: RecommendationRequest, wardrobe: [Garment],
              profiles: [UUID: FashionImageProfile], provider: MarqoBetaProvider?,
              photoURLs: [UUID: URL], taste: TasteSnapshot = .empty) async -> RecommendationResult {
        var result = baseline
        result.neuralCandidates = []
        guard Self.enabled else { return result }
        var working = result
        if Self.expandedRankingEnabled, !baseline.neuralCandidates.isEmpty {
            working.candidates = baseline.neuralCandidates
        }
        guard !Task.isCancelled, baseline.issue == nil, !baseline.candidates.isEmpty,
              working.candidates.count >= 2, working.candidates.count <= NeuralCandidatePool.maximum,
              request.refinement == nil, !request.intentionalLayering,
              working.candidates.allSatisfy({ $0.outfit.layering == nil }),
              [.daily, .styleItem].contains(request.mode) else {
            result.neuralTrace = "unsupported_or_insufficient_pool"
            return result
        }
        guard ProcessInfo.processInfo.thermalState != .serious,
              ProcessInfo.processInfo.thermalState != .critical, load(), let r = receipt else {
            result.neuralTrace = "checkpoint_unavailable"
            return result
        }
        let items = Dictionary(grouping: wardrobe, by: \.id)
        var visuals: [UUID: NeuralPFIEInput.Visual] = [:]
        if r.requires_complete_visual {
            guard let provider else { result.neuralTrace = "missing_visual"; return result }
            let required = Set(working.candidates.flatMap { $0.outfit.garmentIDs })
            let originalRequired = Set(baseline.candidates.flatMap { $0.outfit.garmentIDs })
            var missing = Set<UUID>()
            for id in required.sorted(by: { $0.uuidString < $1.uuidString }) {
                guard !Task.isCancelled, ProcessInfo.processInfo.thermalState != .serious,
                      ProcessInfo.processInfo.thermalState != .critical else {
                    result.neuralTrace = "missing_visual"
                    return result
                }
                guard let matching = items[id], matching.count == 1,
                      let photo = matching[0].photoID, let url = photoURLs[id],
                      let vector = await provider.cachedEmbedding(at: url) else {
                    // Optional exploration must not disable otherwise valid
                    // original candidates. Never score a partially visual outfit.
                    if originalRequired.contains(id) {
                        result.neuralTrace = "missing_visual"
                        return result
                    }
                    missing.insert(id)
                    continue
                }
                visuals[id] = .init(photoRevision: photo, values: vector)
            }
            working.candidates.removeAll { !$0.outfit.pieces.isDisjoint(with: missing) }
            guard working.candidates.count >= 2 else {
                result.neuralTrace = "insufficient_visual_pool"
                return result
            }
        }
        // Preserve the occupied positions of retention, quality and weather
        // bands. The expanded experiment removes the heuristic score barrier;
        // the legacy control still requires contiguous 5% score bands.
        var bands: [String: Int] = [:]
        var bandIDs: [Band: Int] = [:]
        var prior: Band?
        var index = -1
        for candidate in working.candidates {
            guard candidate.score.isFinite, candidate.quality.score.isFinite,
                  candidate.quality.weather?.isFinite ?? true, bands[candidate.id] == nil else {
                result.neuralTrace = "invalid_candidate"
                return result
            }
            let localTaste: Int?
            if taste.personalWeight(in: request.context) > 0 {
                let features = TasteFeatures(pieces: candidate.outfit.fashionPieces(in: wardrobe, profiles: profiles),
                                             wearStyles: candidate.outfit.activeWearStyles)
                let estimate = taste.estimate(features, in: request.context)
                localTaste = Int((FashionRules.clamp(estimate.probability) * 20).rounded(.down))
            } else { localTaste = nil }
            let b = Band(retained: candidate.outfit.pieces.intersection(request.preferredIDs).count,
                         limited: candidate.limited, qualityPass: candidate.quality.score >= request.minimumQuality,
                         score: Self.expandedRankingEnabled ? nil : Int((FashionRules.clamp(candidate.score) * 20).rounded(.down)),
                         weather: candidate.quality.weather.map { Int((FashionRules.clamp($0) * 20).rounded(.down)) },
                         localTaste: localTaste)
            if Self.expandedRankingEnabled {
                let bandID = bandIDs[b] ?? bandIDs.count
                bandIDs[b] = bandID
                bands[candidate.id] = bandID
            } else {
                if prior != b { index += 1; prior = b }
                bands[candidate.id] = index
            }
        }
        guard Set(bands.values).count < working.candidates.count, let checkpoint else {
            result.neuralTrace = "protected_order"
            return result
        }
        let decision = PFIEBridge.rank(working, request: request, wardrobe: wardrobe, profiles: profiles,
                                      experimentalOptIn: true, priorityBand: { bands[$0.id] }) { candidate in
            guard !Task.isCancelled, ProcessInfo.processInfo.thermalState != .serious,
                  ProcessInfo.processInfo.thermalState != .critical else { return nil }
            let side = try NeuralPFIEInput.encode(candidate, request: request, wardrobe: wardrobe, profiles: profiles,
                                                  visual: visuals, using: checkpoint.features)
            return try checkpoint.score(side, requireCompleteVisual: r.requires_complete_visual)
        }
        result.neuralTrace = decision.route.rawValue
        if decision.route == .fixedPoolReranked, decision.ordered.count == working.candidates.count,
           Set(decision.ordered.map(\.id)) == Set(working.candidates.map(\.id)) {
            // Extra candidates are internal only. On any failure, the exact
            // original displayed baseline (not the expanded pool) survives.
            result.candidates = Array(decision.ordered.prefix(baseline.candidates.count)).map(\.payload)
        }
        return result
    }
}
#endif
#endif

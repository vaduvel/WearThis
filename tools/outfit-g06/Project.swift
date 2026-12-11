import Foundation

private struct Study: Decodable {
    struct Item: Decodable {
        let id: String
        let garment: Garment
        let canonicalType: String?
    }
    struct Scenario: Decodable {
        let id: String
        let context: RecommendationContext
        let required: [UUID]
        let previous: [UUID]
        let layering: Bool
        let refine: String?

        func request(ceiling: Int = FashionRules.operationsLimit) -> RecommendationRequest {
            var request = RecommendationRequest(context: context)
            request.requiredIDs = Set(required)
            request.preferredIDs = Set(previous)
            if !previous.isEmpty {
                request.previous = Outfit(occasion: context.occasion ?? .goingOut, garmentIDs: previous)
            }
            request.refinement = refine.flatMap(OutfitRefinement.init(rawValue:))
            request.intentionalLayering = layering
            request.operationLimit = ceiling
            return request
        }
    }
    let wardrobe: [Item]
    let scenarios: [Scenario]
}

private struct ScoreRequest: Decodable {
    let scenario: String
    let candidates: [[[String]]]
}

private struct SelectionReplay: Decodable {
    struct Candidate: Decodable { let placements: [[String]] }
    let scenario: String
    let arm: String
    let candidates: [Candidate]
}

@main
struct Project {
    static func main() throws {
        guard [2, 3, 5].contains(CommandLine.arguments.count), let taxonomy = CanonicalGarmentTaxonomy.shared else {
            throw CocoaError(.coderInvalidValue)
        }
        let study = try JSONDecoder().decode(Study.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var pieces: [String: FashionPiece] = [:]
        for item in study.wardrobe {
            var garment = item.garment
            if let type = item.canonicalType, !garment.setCanonicalType(type, registry: taxonomy) {
                throw CocoaError(.coderInvalidValue)
            }
            guard pieces[item.id] == nil else { throw CocoaError(.coderInvalidValue) }
            pieces[item.id] = FashionPiece(garment)
        }
        if CommandLine.arguments.count == 5 {
            let url = URL(fileURLWithPath: CommandLine.arguments[2])
            guard let bank = UnifiedRetrieval.load(url, checksum: url.deletingPathExtension().appendingPathExtension("sha256")),
                  let pack = ExpertKnowledgePack.bundled else { throw CocoaError(.coderInvalidValue) }
            let vectors = try JSONDecoder().decode([String: [Float]].self,
                from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3])))
            let inventory = pieces.values.sorted { $0.garment.name < $1.garment.name }
            let aliases = Dictionary(uniqueKeysWithValues: pieces.map { ($0.value.id, $0.key) })
            let embeddings = Dictionary(uniqueKeysWithValues: vectors.compactMap { alias, vector in
                pieces[alias].map { ($0.id, vector) }
            })
            guard embeddings.count == pieces.count, let ceiling = Int(CommandLine.arguments[4]), ceiling > 0 else {
                throw CocoaError(.coderInvalidValue)
            }
            for scene in study.scenarios {
                let request = scene.request(ceiling: ceiling)
                for (arm, models) in [("unified", Optional(bank)), ("unified_context", nil)] {
                    let start = ContinuousClock.now
                    let run = UnifiedStylist(inventory: inventory, request: request, taste: .empty, wear: [],
                                             pack: pack, bank: models, embeddings: embeddings).run()
                    let elapsed = ContinuousClock.now - start
                    let candidates: [[String: Any]] = try run.generated.map { row in
                        ["items": row.pieces.compactMap { aliases[$0.id] },
                         "placements": row.pieces.compactMap { item in aliases[item.id].map { [$0, item.role.rawValue] } },
                         "native_score": row.result.score, "severity": row.severity,
                         "findings": row.findings.sorted(), "evidence": try object(row.evidence)]
                    }
                    let selected = run.result.candidates.map { $0.outfit.garmentIDs.compactMap { aliases[$0] } }
                    try emit(["scenario": scene.id, "arm": arm, "candidates": candidates, "selected": selected,
                              "trace": try object(run.trace), "operations": run.trace.operations,
                              "milliseconds": Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15,
                              "issue": run.result.issue?.title as Any])
                }
            }
            return
        }
        let scenarios = Dictionary(uniqueKeysWithValues: study.scenarios.map { ($0.id, $0) })
        if CommandLine.arguments.count == 3, CommandLine.arguments[2] == "--replay-selection" {
            guard let pack = ExpertKnowledgePack.bundled else { throw CocoaError(.coderInvalidValue) }
            let inventory = Array(pieces.values)
            let aliases = Dictionary(uniqueKeysWithValues: pieces.map { ($0.value.id, $0.key) })
            while let line = readLine() {
                let frozen = try JSONDecoder().decode(SelectionReplay.self, from: Data(line.utf8))
                guard let scene = scenarios[frozen.scenario] else { throw CocoaError(.coderInvalidValue) }
                let input = try frozen.candidates.map { row in
                    try row.placements.map { pair in
                        guard pair.count == 2, let piece = pieces[pair[0]],
                              let role = FashionRole(rawValue: pair[1]), StyleLayering.roles(for: piece).contains(role)
                        else { throw CocoaError(.coderInvalidValue) }
                        return piece.withRole(role)
                    }
                }
                let stylist = UnifiedStylist(inventory: inventory, request: scene.request(), taste: .empty, wear: [],
                                             pack: pack, bank: nil, embeddings: [:])
                let reviewed = stylist.reviewExisting(input)
                let selected = stylist.selectedReviews(reviewed)
                try emit(["scenario": scene.id, "arm": frozen.arm, "input_count": input.count,
                          "academy_recipes": pack.academy?.recipes.count ?? 0,
                          "reviewed_count": reviewed.count, "viable_count": reviewed.filter { $0.severity == 0 }.count,
                          "selected": selected.map { $0.pieces.compactMap { aliases[$0.id] } },
                          "selected_evidence": try selected.map { try object($0.evidence) }])
            }
            return
        }
        let catalog = pieces.mapValues { piece -> [String: Any] in
            var values: [String: Any] = [
                "name": piece.garment.name, "role": piece.role.rawValue, "available": piece.garment.isAvailable,
                "seasons": piece.seasons.map(\.rawValue).sorted(), "styles": piece.styles.map(\.rawValue).sorted(),
                "color": piece.garment.color.rawValue, "layer_roles": StyleLayering.roles(for: piece).map(\.rawValue)
            ]
            values["subtype"] = piece.subtype?.rawValue
            values["length"] = piece.length?.rawValue
            values["warmth"] = piece.warmth
            values["formality"] = piece.formality
            values["rain"] = piece.garment.fashionAttributes?.rainSuitable
            values["accessory_slot"] = FashionTemplate.accessorySlot(piece)
            let roles = Set(StyleLayering.roles(for: piece) + [piece.role])
            values["declarations"] = Dictionary(uniqueKeysWithValues: roles.compactMap { role in
                NeuralPFIEInput.declaration(piece.withRole(role)).map { (role.rawValue, $0) }
            })
            return values
        }
        let contexts = scenarios.mapValues { scene -> [String: Any] in
            let context = scene.context
            var row: [String: Any] = [
                "layering": scene.layering,
                "eligible": pieces.filter { $0.value.garment.isAvailable && FashionEligibility.allows($0.value, in: context) }.keys.sorted(),
                "features": NeuralPFIEInput.context(context)
            ]
            row["target_formality"] = context.targetFormality
            row["temperature"] = context.effectiveTemperature
            return row
        }
        try emit(["catalog": catalog, "contexts": contexts])
        while let line = readLine() {
            let input = try JSONDecoder().decode(ScoreRequest.self, from: Data(line.utf8))
            guard let scene = scenarios[input.scenario] else { throw CocoaError(.coderInvalidValue) }
            let previous = pieces.values.filter { scene.previous.contains($0.id) }
            let locked = Set(scene.required)
            let rows = input.candidates.map { ids -> Any in
                let sources = ids.compactMap { $0.count == 2 ? pieces[$0[0]] : nil }
                let roles = ids.compactMap { $0.count == 2 ? FashionRole(rawValue: $0[1]) : nil }
                let original = zip(sources, roles).map { $0.withRole($1) }
                guard sources.count == ids.count, roles.count == ids.count, FashionTemplate.isComplete(original),
                      locked.isSubset(of: Set(original.map(\.id))),
                      original.allSatisfy({ $0.garment.isAvailable && FashionEligibility.allows($0, in: scene.context) }) else {
                    return "structure_or_eligibility"
                }
                let layered = original.contains { $0.role == .midLayer || $0.role == .outerwear }
                guard !scene.layering || layered else { return "missing_layer" }
                if layered {
                    let placements = original.map { StyleLayering.Placement(garmentID: $0.id, role: $0.role) }
                    guard StyleLayering.arranged(sources, placements: placements) != nil else { return "layer_construction" }
                }
                let gain = scene.refine.flatMap(OutfitRefinement.init(rawValue:))?.improvement(from: previous, to: original)
                let quality = FashionScoring.quality(original, context: scene.context)
                var values: [String: Double] = [
                    "style": quality.style, "color": quality.color, "layering": quality.layering,
                    "seasonal_penalty": FashionScoring.seasonalPenalty(original, context: scene.context)
                ]
                values["occasion"] = quality.occasion
                values["refinement_gain"] = gain
                return values
            }
            try emit(["scenario": input.scenario, "rows": rows])
        }
    }

    private static func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    private static func emit(_ row: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        FileHandle.standardOutput.write(data + Data([10]))
    }
}

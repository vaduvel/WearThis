import Foundation

/// Local-only paired evaluation of the same normalized image and embedding.
/// The app and QA packaging continue to use only the pinned v2 prototypes.
@main
struct EvaluateHousehold {
    enum Split: String, Codable { case development, holdout }
    enum Scene: String, Codable { case hanger, flat, ambiguous }

    struct Manifest: Decodable {
        let schemaVersion: Int
        let images: [Sample]
    }

    struct Sample: Decodable {
        let id: String
        let group: String
        let split: Split
        let scene: Scene
        let filename: String
        let sha256: String
        let consent: Bool
        let category: GarmentCategory?
        let subtype: FashionSubtype?
        let color: GarmentColor?
    }

    struct Prediction: Encodable {
        let category: GarmentCategory?
        let subtype: FashionSubtype?
        let color: GarmentColor?
    }

    struct Outcome: Encodable {
        let id: String
        let split: Split
        let scene: Scene
        let expectedCategory: GarmentCategory?
        let expectedSubtype: FashionSubtype?
        let expectedColor: GarmentColor?
        let baseline: Prediction
        let candidate: Prediction
        let baselinePreview: String?
        let preview: String?
        let previewKind: String
        let prepareMillis: Double
        let inferenceMillis: Double
    }

    struct Counts: Encodable {
        var labeled = 0
        var offered = 0
        var correct = 0
        var wrong = 0
        var abstained = 0
        var unlabeled = 0
        var unlabeledAccepted = 0
        mutating func record<T: Equatable>(expected: T?, proposed: T?, contextMatches: Bool = true) {
            guard let expected else {
                unlabeled += 1
                if proposed != nil { unlabeledAccepted += 1 }
                return
            }
            labeled += 1
            if let proposed {
                offered += 1
                if contextMatches && proposed == expected { correct += 1 } else { wrong += 1 }
            } else { abstained += 1 }
        }
        var coverage: Double? { labeled > 0 ? Double(offered) / Double(labeled) : nil }
        var precision: Double? { offered > 0 ? Double(correct) / Double(offered) : nil }
        var accuracy: Double? { labeled > 0 ? Double(correct) / Double(labeled) : nil }
        enum CodingKeys: String, CodingKey {
            case labeled, offered, correct, wrong, abstained, unlabeled, unlabeledAccepted
            case coverage, precision, accuracy
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(labeled, forKey: .labeled)
            try c.encode(offered, forKey: .offered)
            try c.encode(correct, forKey: .correct)
            try c.encode(wrong, forKey: .wrong)
            try c.encode(abstained, forKey: .abstained)
            try c.encode(unlabeled, forKey: .unlabeled)
            try c.encode(unlabeledAccepted, forKey: .unlabeledAccepted)
            try c.encodeIfPresent(coverage, forKey: .coverage)
            try c.encodeIfPresent(precision, forKey: .precision)
            try c.encodeIfPresent(accuracy, forKey: .accuracy)
        }
    }

    struct Metrics: Encodable {
        var category = Counts()
        var subtype = Counts()
        var color = Counts()
        mutating func record(_ sample: Sample, _ prediction: Prediction) {
            category.record(expected: sample.category, proposed: prediction.category)
            // Subtype is an end-to-end result: wrong category cannot be scored
            // as a correct subtype even if the raw label is accidentally equal.
            if sample.subtype != nil {
                subtype.record(expected: sample.subtype, proposed: prediction.subtype,
                               contextMatches: prediction.category == sample.category)
            }
            if sample.color != nil { color.record(expected: sample.color, proposed: prediction.color) }
        }
    }

    struct Comparison: Encodable {
        var samples = 0
        var baseline = Metrics()
        var candidate = Metrics()
        var baselinePreviews = 0
        var visionPreviews = 0
        var experimentalPreviews = 0
        var noPreview = 0
    }

    struct Report: Encodable {
        let schemaVersion = 1
        let manifestSHA256: String
        let modelRevision: String
        let baselinePrototypeSHA256: String
        let candidatePrototypeSHA256: String
        let bySplitAndScene: [String: Comparison]
        let outcomes: [Outcome]
        let note = "Local Mac diagnostic, not device performance. Preview availability is not segmentation quality. Review preview images independently. Do not tune on holdout."
    }

    static func main() async throws {
        let args = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard args.count == 5 else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let model = args[0], baselineURL = args[1], candidateURL = args[2], manifestURL = args[3], output = args[4]
        let fm = FileManager.default
        let raw = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(Manifest.self, from: raw)
        let samples = manifest.images
        guard manifest.schemaVersion == 1, (2...2000).contains(samples.count),
              Set(samples.map(\.id)).count == samples.count,
              Set(samples.map(\.sha256)).count == samples.count,
              samples.allSatisfy({ sample in
                  sample.consent && !sample.id.isEmpty && !sample.group.isEmpty
                    && (sample.category.map(GarmentCategory.importCategories.contains) ?? (sample.scene == .ambiguous))
                    && (sample.subtype.map { subtype in
                        sample.category.map { FashionSubtype.importOptions(for: $0).contains(subtype) } ?? false
                    } ?? true)
                    && sample.color != .other
              }) else { throw CocoaError(.fileReadCorruptFile) }
        let development = Set(samples.filter { $0.split == .development }.map(\.group))
        let holdout = Set(samples.filter { $0.split == .holdout }.map(\.group))
        guard !development.isEmpty, !holdout.isEmpty, development.isDisjoint(with: holdout),
              !fm.fileExists(atPath: output.path) else { throw CocoaError(.fileWriteFileExists) }

        let images = manifestURL.deletingLastPathComponent().appending(path: "images", directoryHint: .isDirectory)
        guard try images.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]).isDirectory == true,
              try images.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try fm.createDirectory(at: output, withIntermediateDirectories: false)
        let previews = output.appending(path: "previews", directoryHint: .isDirectory)
        try fm.createDirectory(at: previews, withIntermediateDirectories: false)
        let scratch = fm.temporaryDirectory.appending(path: "wearthis-household-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: scratch) }

        let baseline = FashionCLIPProvider(enabled: true, modelURL: model, prototypeURL: baselineURL)
        let candidate = FashionCLIPProvider(enabled: true, modelURL: model, prototypeURL: candidateURL,
                                            expectedPrototypeVersion: 3)
        var groups: [String: Comparison] = [:]
        var outcomes: [Outcome] = []
        for (index, sample) in samples.enumerated() {
            guard !sample.filename.isEmpty, !sample.filename.hasPrefix("."),
                  !sample.filename.contains("/"), !sample.filename.contains("\\") else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let source = images.appending(path: sample.filename)
            let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink == false,
                  (1...40_000_000).contains(values.fileSize ?? 0),
                  GarmentVisualEvidence.fingerprint(try Data(contentsOf: source)) == sample.sha256 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Separate from candidate preparation timing; this is paired
            // visual evidence of the prior policy, not a timing comparison.
            let legacy = try GarmentImages.legacyVisionPreview(at: source)
            var baselinePreview: String?
            if let legacy {
                let name = String(format: "%04d-baseline.png", index + 1)
                try legacy.write(to: previews.appending(path: name), options: .withoutOverwriting)
                baselinePreview = name
            }
            let prepStart = ContinuousClock.now
            let prepared = try GarmentImages.prepare(at: source)
            let prepMillis = milliseconds(prepStart.duration(to: .now))
            let normalized = scratch.appending(path: "normalized.jpg")
            try prepared.original.write(to: normalized, options: .atomic)
            let started = ContinuousClock.now
            guard let observation = await baseline.observe(at: normalized) else { throw FashionCLIPInput.Failure.invalidOutput }
            let evidence = GarmentVisualEvidence(photoRevision: UUID(), digest: GarmentVisualEvidence.fingerprint(prepared.original),
                                                 vector: observation.vector)
            // Rank v3 with the exact same visual embedding; no second model load.
            guard let expanded = await candidate.rank(evidence) else { throw FashionCLIPInput.Failure.invalidOutput }
            let latency = milliseconds(started.duration(to: .now))
            let before = prediction(evidence: evidence, scores: observation.scores, prepared: prepared)
            let after = prediction(evidence: evidence, scores: expanded, prepared: prepared)
            var preview: String?
            let kind: String
            if let cutout = prepared.cutout {
                let name = String(format: "%04d-candidate.png", index + 1)
                try cutout.write(to: previews.appending(path: name), options: .withoutOverwriting)
                preview = name
                kind = prepared.cutoutNeedsReview ? "experimental" : "vision"
            } else { kind = "none" }
            let key = sample.split.rawValue + "/" + sample.scene.rawValue
            var group = groups[key, default: Comparison()]
            group.samples += 1
            if baselinePreview != nil { group.baselinePreviews += 1 }
            group.baseline.record(sample, before)
            group.candidate.record(sample, after)
            switch kind {
            case "vision": group.visionPreviews += 1
            case "experimental": group.experimentalPreviews += 1
            default: group.noPreview += 1
            }
            groups[key] = group
            outcomes.append(.init(id: sample.id, split: sample.split, scene: sample.scene,
                                  expectedCategory: sample.category, expectedSubtype: sample.subtype,
                                  expectedColor: sample.color, baseline: before, candidate: after,
                                  baselinePreview: baselinePreview, preview: preview, previewKind: kind,
                                  prepareMillis: prepMillis, inferenceMillis: latency))
        }
        await baseline.unload()
        await candidate.unload()
        let report = Report(manifestSHA256: GarmentVisualEvidence.fingerprint(raw),
                            modelRevision: FashionCLIPInput.modelVersion + "/" + FashionCLIPInput.preprocessing,
                            baselinePrototypeSHA256: GarmentVisualEvidence.fingerprint(try Data(contentsOf: baselineURL)),
                            candidatePrototypeSHA256: GarmentVisualEvidence.fingerprint(try Data(contentsOf: candidateURL)),
                            bySplitAndScene: groups, outcomes: outcomes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: output.appending(path: "report.json"), options: .withoutOverwriting)
    }

    private static func prediction(evidence: GarmentVisualEvidence, scores: [SemanticPrototypeScore],
                                   prepared: PreparedGarmentPhoto) -> Prediction {
        var assessment = GarmentPhotoAssessment(evidence: evidence, scores: scores, palette: prepared.palette,
                                               paletteEstimated: prepared.paletteEstimated)
        assessment.correctionPredictions = false
        let category = assessment.categoryProposal.flatMap { GarmentCategory(rawValue: $0.value) }
        let metadata = assessment.metadata(for: category, confirmedSubtype: nil)
        return .init(category: category, subtype: metadata[.subtype].flatMap { FashionSubtype(rawValue: $0.value) },
                     color: metadata[.color].flatMap { GarmentColor(rawValue: $0.value) })
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}

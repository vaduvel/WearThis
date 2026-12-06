import Foundation

@main
struct EvaluateSmartImport {
    struct Manifest: Decodable {
        let images: [Fixture]
    }

    struct Fixture: Decodable {
        let filename: String
        let datasetImageId: String
        let category: GarmentCategory
        let acceptedSubtypes: [FashionSubtype]
        let author: String
        let original: URL
        let license: URL
        let sha256: String
    }

    struct Example {
        let label: Fixture
        let assessment: GarmentPhotoAssessment
        let fold: Int
        let latencyMillis: Double
    }

    struct Counts: Encodable {
        var images = 0
        var forcedTopOneCorrect = 0
        var forcedTopThreeCorrect = 0
        var offered = 0
        var offeredCorrect = 0
        var offeredWrong = 0
        var abstained = 0
        var needsManualInput = 0
        var confusion: [String: [String: Int]] = [:]

        mutating func record(expected: [String], ranked: [String], offered prediction: String?) {
            guard !expected.isEmpty else { return }
            images += 1
            if let first = ranked.first, expected.contains(first) { forcedTopOneCorrect += 1 }
            if ranked.prefix(3).contains(where: expected.contains) { forcedTopThreeCorrect += 1 }
            if let prediction {
                offered += 1
                if expected.contains(prediction) { offeredCorrect += 1 }
                else { offeredWrong += 1 }
            } else {
                abstained += 1
            }
            if prediction.map(expected.contains) != true { needsManualInput += 1 }
            confusion[expected.joined(separator: "/"), default: [:]][ranked.first ?? "no ranking", default: 0] += 1
        }
    }

    struct Result: Encodable {
        var category = Counts()
        var subtype = Counts()
        var subtypeWithKnownCategory = Counts()
    }

    struct Report: Encodable {
        let modelRevision: String
        let manifestSHA256: String
        let images: Int
        let foldSizes: [Int]
        let trainingEventsPerFold: [Int]
        let trainingCategoryEventsPerFold: [Int]
        let trainingSubtypeEventsPerFold: [Int]
        let originalModelUnconstrained: Result
        let categoryAware: Result
        let categoryAwarePlusCorrections: Result
        let unrelatedBefore: Result
        let unrelatedAfter: Result
        let alteredCategoryRanks: Int
        let alteredSubtypeRanks: Int
        let totalScoreAdjustments: Int
        let scoringCalls: Int
        let correctionLookupMedianMillis: Double
        let correctionLookupP95Millis: Double
        let macClassificationMedianMillis: Double
        let macClassificationP95Millis: Double
    }

    private static let foldCount = 5

    static func main() async throws {
        let arguments = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard arguments.count == 3 else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let bytes = try Data(contentsOf: arguments[2])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let fixtures = try decoder.decode(Manifest.self, from: bytes).images
        let photos = arguments[2].deletingLastPathComponent().appending(path: "images", directoryHint: .isDirectory)
        let provider = FashionCLIPProvider(enabled: true, modelURL: arguments[0], prototypeURL: arguments[1])
        guard fixtures.count >= 100, Set(fixtures.map(\.sha256)).count == fixtures.count else {
            throw CocoaError(.fileReadCorruptFile)
        }

        // Stable IDs keep tie-breaking reproducible. Images from the same original stay in one fold.
        var examples: [Example] = []
        for (index, fixture) in fixtures.enumerated() {
            let path = photos.appending(path: fixture.filename)
            guard !fixture.author.isEmpty, fixture.license.absoluteString.hasPrefix("https://creativecommons.org/"),
                  GarmentVisualEvidence.fingerprint(try Data(contentsOf: path)) == fixture.sha256 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let started = ContinuousClock.now
            guard let observation = await provider.observe(at: path) else { throw FashionCLIPInput.Failure.invalidOutput }
            let uuid = itemID(index)
            let assessment = GarmentPhotoAssessment(evidence: .init(photoRevision: uuid, digest: fixture.sha256, vector: observation.vector),
                                                    scores: observation.scores, palette: [], paletteEstimated: false)
            let group = GarmentVisualEvidence.fingerprint(Data(fixture.datasetImageId.utf8))
            let fold = (Int(group.prefix(8), radix: 16) ?? 0) % foldCount
            examples.append(.init(label: fixture, assessment: assessment, fold: fold,
                                  latencyMillis: millis(started.duration(to: .now))))
        }

        var original = Result()
        var base = Result()
        var corrected = Result()
        var unrelatedBefore = Result()
        var unrelatedAfter = Result()
        var events: [Int] = []
        var categoryEvents: [Int] = []
        var subtypeEvents: [Int] = []
        var foldSizes: [Int] = []
        var categoryChanges = 0
        var subtypeChanges = 0
        var adjustments = 0
        var lookupMillis: [Double] = []
        for fold in 0..<foldCount {
            let history = training(from: examples.filter { $0.fold != fold })
            let trainedCategories = Set(history.events.filter { $0.attribute == .category }.map(\.correctedValue))
            let trainedSubtypeCategories = Set(history.events.compactMap(\.categoryScope))
            events.append(history.events.count)
            categoryEvents.append(history.events.count(where: { $0.attribute == .category }))
            subtypeEvents.append(history.events.count(where: { $0.attribute == .subtype }))
            let heldOut = examples.filter { $0.fold == fold }
            foldSizes.append(heldOut.count)
            for example in heldOut {
                let plain = example.assessment
                var adapted = plain
                adapted.history = history
                adapted.correctionPredictions = true
                recordOriginal(example, into: &original)
                record(example, using: plain, into: &base)
                record(example, using: adapted, into: &corrected)

                let known = example.label.category
                let baseRanks = [plain.ranking(.category), plain.ranking(.subtype, category: known)]
                let started = ContinuousClock.now
                let adaptedRanks = [adapted.ranking(.category), adapted.ranking(.subtype, category: known)]
                lookupMillis.append(millis(started.duration(to: .now)))
                if baseRanks[0].map(\.label) != adaptedRanks[0].map(\.label) { categoryChanges += 1 }
                if baseRanks[1].map(\.label) != adaptedRanks[1].map(\.label) { subtypeChanges += 1 }
                for index in 0..<2 where baseRanks[index] != adaptedRanks[index] { adjustments += 1 }

                let categoryUnrelated = !trainedCategories.contains(known.rawValue)
                let subtypeUnrelated = !trainedSubtypeCategories.contains(known)
                record(example, using: plain, into: &unrelatedBefore, includeCategory: categoryUnrelated,
                       includeSubtype: subtypeUnrelated)
                record(example, using: adapted, into: &unrelatedAfter, includeCategory: categoryUnrelated,
                       includeSubtype: subtypeUnrelated)
            }
        }
        let latencies = examples.map(\.latencyMillis)
        let report = Report(
            modelRevision: FashionCLIPInput.semanticRevision, manifestSHA256: GarmentVisualEvidence.fingerprint(bytes),
            images: examples.count, foldSizes: foldSizes, trainingEventsPerFold: events,
            trainingCategoryEventsPerFold: categoryEvents, trainingSubtypeEventsPerFold: subtypeEvents,
            originalModelUnconstrained: original, categoryAware: base, categoryAwarePlusCorrections: corrected,
            unrelatedBefore: unrelatedBefore, unrelatedAfter: unrelatedAfter, alteredCategoryRanks: categoryChanges,
            alteredSubtypeRanks: subtypeChanges, totalScoreAdjustments: adjustments, scoringCalls: lookupMillis.count,
            correctionLookupMedianMillis: percentile(lookupMillis, 0.5), correctionLookupP95Millis: percentile(lookupMillis, 0.95),
            macClassificationMedianMillis: percentile(latencies, 0.5), macClassificationP95Millis: percentile(latencies, 0.95)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        FileHandle.standardOutput.write(try encoder.encode(report))
    }

    private static func training(from examples: [Example]) -> GarmentCorrectionHistory {
        var history = GarmentCorrectionHistory()
        let timestamp = Date(timeIntervalSince1970: 0)
        for example in examples {
            let model = example.assessment
            let category = example.label.category
            var draft = GarmentAttributeDraft(garment: Garment(id: model.evidence.photoRevision, category: .unknown))
            draft.updateAssessment(model, apply: true, at: timestamp)
            var adjusted = draft.garment
            guard model.categoryProposal != nil || example.label.acceptedSubtypes.count == 1 else { continue }
            adjusted.category = category
            draft.edit(adjusted, at: timestamp)
            if let original = draft.garment.fashionAttributes?.subtype, example.label.acceptedSubtypes.count == 1,
               let expected = example.label.acceptedSubtypes.first, original != expected,
               FashionSubtype.importOptions(for: category).contains(expected) {
                adjusted = draft.garment
                adjusted.setAttribute(.subtype, value: expected.rawValue)
                draft.edit(adjusted, at: timestamp)
            }
            var committed = draft.confirmed(at: timestamp)
            committed.photoID = model.evidence.photoRevision
            guard [.category, GarmentAttribute.subtype].contains(where: {
                committed.attributeProvenance?[$0]?.source == .userEdited
                    && committed.attributeProvenance?[$0]?.original?.source == .visionModel
            }) else { continue }
            history.register(model.evidence)
            history.recordCommittedEdits(committed, previous: nil, at: timestamp)
        }
        return history
    }

    private static func record(_ example: Example, using assessment: GarmentPhotoAssessment, into result: inout Result,
                               includeCategory: Bool = true, includeSubtype: Bool = true) {
        let label = example.label
        let categoryRank = assessment.ranking(.category)
        let predicted = assessment.categoryProposal?.value
        if includeCategory {
            result.category.record(expected: [label.category.rawValue], ranked: categoryRank.map(\.label), offered: predicted)
        }
        guard includeSubtype else { return }
        let subtypeRank = categoryRank.first.flatMap { GarmentCategory(rawValue: $0.label) }
            .map { assessment.ranking(.subtype, category: $0).map(\.label) } ?? []
        let offeredSubtype = predicted.flatMap(GarmentCategory.init(rawValue:))
            .flatMap { assessment.metadata(for: $0, confirmedSubtype: nil)[.subtype]?.value }
        let expected = label.acceptedSubtypes.map(\.rawValue)
        result.subtype.record(expected: expected, ranked: subtypeRank, offered: offeredSubtype)
        let knownRank = assessment.ranking(.subtype, category: label.category).map(\.label)
        result.subtypeWithKnownCategory.record(expected: expected, ranked: knownRank, offered:
            assessment.metadata(for: label.category, confirmedSubtype: nil)[.subtype]?.value)
    }

    private static func recordOriginal(_ example: Example, into result: inout Result) {
        let labels = example.label
        let global = example.assessment.scores.filter { $0.group == "subtype" }
            .sorted { a, b in a.score == b.score ? a.label < b.label : a.score > b.score }
        var seen: Set<String> = []
        let categories = global.compactMap { score -> SemanticPrototypeScore? in
            guard let subtype = FashionSubtype(rawValue: score.label),
                  let category = GarmentCategory.importCategories.first(where: { FashionSubtype.importOptions(for: $0).contains(subtype) }),
                  seen.insert(category.rawValue).inserted else { return nil }
            return .init(group: "category", label: category.rawValue, score: score.score)
        }
        result.category.record(expected: [labels.category.rawValue], ranked: categories.map(\.label),
                               offered: GarmentPhotoAssessment.decisiveLabel(categories))
        result.subtype.record(expected: labels.acceptedSubtypes.map(\.rawValue), ranked: global.map(\.label),
                              offered: GarmentPhotoAssessment.decisiveLabel(global))
    }

    private static func itemID(_ index: Int) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index >> 8 & 255), UInt8(index & 255)))
    }

    private static func millis(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }

    private static func percentile(_ values: [Double], _ quantile: Double) -> Double {
        let sorted = values.sorted()
        return sorted[Int(Double(sorted.count - 1) * quantile)]
    }
}

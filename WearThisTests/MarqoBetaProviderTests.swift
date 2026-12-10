import Foundation
import Testing
import UIKit
@testable import WearThis

struct MarqoBetaProviderTests {
    @Test func localEmbeddingCachePersistsOnlyExactValidVectorsAndCanBeCleared() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let photo = MarqoLocalEmbeddingCache.digest(Data("prepared photo".utf8))
        let different = MarqoLocalEmbeddingCache.digest(Data("another photo".utf8))
        let vector: [Float] = [1] + Array(repeating: 0, count: 767)
        var cache = MarqoLocalEmbeddingCache(directory: directory, capacity: 2)
        cache.insert(vector, photoDigest: photo)
        #expect(cache.value(photoDigest: photo) == vector)
        var reopened = MarqoLocalEmbeddingCache(directory: directory, capacity: 2)
        #expect(reopened.value(photoDigest: photo) == vector)
        #expect(reopened.value(photoDigest: different) == nil)
        reopened.insert([.nan] + Array(repeating: 0, count: 767), photoDigest: different)
        #expect(reopened.value(photoDigest: different) == nil)
        reopened.clear()
        var empty = MarqoLocalEmbeddingCache(directory: directory)
        #expect(empty.value(photoDigest: photo) == nil)
    }

    @Test func rankedBetaDraftShowsValidProposalsAndProtectsHumanEdits() {
        let photo = GarmentVisualEvidence(photoRevision: UUID(), digest: "synthetic-rank-contract", vector: nil)
        let raw = MarqoBetaObservation(modelRevision: MarqoBetaProvider.modelRevision, recognitionScores: [
            .init(group: "category", label: "not-in-taxonomy", score: 0.99),
            .init(group: "category", label: "shirts", score: 0.40),
            .init(group: "category", label: "trousers", score: 0.39),
            .init(group: "subtype", label: "jeans", score: 0.94),
            .init(group: "subtype", label: "tee", score: 0.30),
        ], semanticColorScores: [
            .init(group: "color", label: "other", score: 0.99),
            .init(group: "color", label: "white", score: 0.61),
            .init(group: "color", label: "beige", score: 0.58),
        ])
        let measured = FashionSwatch(rgb: 0x2F56AA, fraction: 1, color: .blue)
        let assessment = GarmentPhotoAssessment(evidence: photo, scores: [], palette: [measured],
            paletteEstimated: false, correctionPredictions: false, betaObservation: raw)
        #expect(assessment.betaCategoryAlternatives == [.shirts, .trousers])
        #expect(assessment.betaSubtypeAlternatives(for: .shirts) == [.tee])
        #expect(assessment.betaRawColorAlternatives == [.white, .beige])
        #expect(assessment.categoryProposal?.value == "shirts")
        #expect(assessment.metadata(for: .shirts, confirmedSubtype: nil)[.subtype]?.value == "tee")
        #expect(assessment.metadata(for: .shirts, confirmedSubtype: nil)[.color]?.value == "white")
        #expect(assessment.metadata(for: .shirts, confirmedSubtype: nil)[.color]?.source == .visionModel)
        #expect(assessment.betaReviewFields(for: .shirts) == Set([.category, .subtype]))
        #expect(assessment.evidence.vector == nil)
        #expect(assessment.evidence.modelVersion == nil)

        var draft = GarmentAttributeDraft(garment: Garment(category: .unknown, color: .other))
        draft.updateAssessment(assessment, apply: true)
        #expect(draft.garment.category == .shirts)
        #expect(draft.garment.color == .white)
        #expect(draft.garment.fashionAttributes?.subtype == .tee)
        #expect(draft.garment.attributeProvenance?[.category]?.source == .visionModel)
        #expect(draft.confirmed().attributeProvenance?[.category]?.source == .userConfirmed)
        var existing = GarmentAttributeDraft(garment: Garment(category: .trousers, color: .green), existing: true)
        existing.updateAssessment(assessment, apply: false)
        #expect(existing.garment.category == .trousers)
        existing.useSuggestion(.category)
        #expect(existing.garment.category == .shirts)
        #expect(existing.garment.color == .green)
        #expect(existing.garment.fashionAttributes?.subtype == nil)
        var manual = draft.garment
        manual.color = .brown
        draft.edit(manual)
        draft.updateAssessment(assessment, apply: true)
        #expect(draft.garment.color == .brown)
    }

    @Test func agreeingSemanticAndMeasuredColorRetainsMeasurementProvenance() {
        let photo = GarmentVisualEvidence(photoRevision: UUID(), digest: "agreement", vector: nil)
        let raw = MarqoBetaObservation(modelRevision: MarqoBetaProvider.modelRevision, recognitionScores: [],
            semanticColorScores: [.init(group: "color", label: "blue", score: 0.6)])
        let swatch = FashionSwatch(rgb: 0x355D93, fraction: 1, color: .blue)
        let assessment = GarmentPhotoAssessment(evidence: photo, scores: [], palette: [swatch],
            paletteEstimated: false, correctionPredictions: false, betaObservation: raw)
        let proposal = assessment.metadata(for: .shirts, confirmedSubtype: nil)[.color]
        #expect(proposal?.value == "blue")
        #expect(proposal?.source == .colorAnalysis)
        #expect(proposal?.photoRevision == photo.photoRevision)
    }

    @Test func betaBatchDoesNotBlockUsableDraftsForCloseColorOrSubtypeRanks() {
        let photo = GarmentVisualEvidence(photoRevision: UUID(), digest: "review-gate", vector: nil)
        let fields: [SemanticPrototypeScore] = [
            .init(group: "category", label: "shirts", score: 0.086),
            .init(group: "category", label: "outerwear", score: 0.042),
            .init(group: "subtype", label: "blouse", score: 0.062),
            .init(group: "subtype", label: "dressShirt", score: 0.057),
        ]
        let colors: [SemanticPrototypeScore] = [
            .init(group: "color", label: "white", score: 0.058),
            .init(group: "color", label: "beige", score: 0.050),
        ]
        func entry(_ fields: [SemanticPrototypeScore], colors: [SemanticPrototypeScore]) -> GarmentImportEntry {
            let raw = MarqoBetaObservation(modelRevision: MarqoBetaProvider.modelRevision,
                                          recognitionScores: fields, semanticColorScores: colors)
            var draft = GarmentAttributeDraft(garment: Garment(category: .unknown, color: .other))
            draft.updateAssessment(.init(evidence: photo, scores: [], palette: [], paletteEstimated: false,
                                         correctionPredictions: false, betaObservation: raw), apply: true)
            return GarmentImportEntry(draft: draft)
        }
        let usable = entry(fields, colors: colors)
        #expect(usable.draft.betaReviewFields == Set([.subtype, .color]))
        #expect(!usable.requiresBetaReview)
        #expect(usable.draft.garment.color == .white)
        #expect(usable.draft.garment.fashionAttributes?.subtype == .blouse)
        var focusedDraft = usable.draft
        let acceptedWhite = focusedDraft.garment.attributeProvenance?[.color]
        var correction = focusedDraft.garment
        correction.category = .outerwear
        focusedDraft.editDuringBatchReview(correction, field: .category)
        #expect(focusedDraft.garment.category == .outerwear)
        #expect(focusedDraft.garment.color == .white)
        #expect(focusedDraft.garment.attributeProvenance?[.color] == acceptedWhite)
        #expect(focusedDraft.garment.fashionAttributes?.subtype == nil)
        let ambiguous = entry([.init(group: "category", label: "trousers", score: 0.066),
                              .init(group: "category", label: "dress", score: 0.061)], colors: colors)
        #expect(ambiguous.requiredBetaReviewFields == Set([.category]))
        #expect(entry(fields, colors: []).requiredBetaReviewFields == Set([.color]))
    }

    @Test func wrongIdentityNeverLoadsAndKeepsManualMeasuredFallback() async {
        let rejected = MarqoBetaProvider(expectedBundleIdentifier: "ro.wearthis.ios")
        let configured = await rejected.isConfigured
        #expect(!configured)
        let analyzer = GarmentPhotoAnalysis(provider: FashionCLIPProvider(enabled: false), betaProvider: rejected)
        let fallback = await analyzer.assess(at: URL(fileURLWithPath: "/nonexistent/beta-fallback.jpg"),
            revision: UUID(), digest: "missing", palette: [.init(rgb: 0x121212, fraction: 1, color: .black)],
            estimated: false, cached: nil, history: .init())
        #expect(fallback.modelFailed)
        #expect(fallback.betaObservation == nil)
        #expect(fallback.categoryProposal == nil)
        #expect(fallback.metadata(for: nil, confirmedSubtype: nil)[.color]?.value == "black")
    }

    // Only the actual hosted Beta bundle can run this test. Standard and
    // asset-free builds report an intentional skip, never a fake Marqo pass.
    @MainActor @Test(.enabled(if: Bundle.main.bundleIdentifier == "ro.wearthis.ios.beta"))
    func signedBetaBundleRunsPinnedCoreMLOnPreparedOpaquePhoto() async throws {
        let provider = MarqoBetaProvider()
        let configured = await provider.isConfigured
        try #require(configured, "Beta host must stage the exact three model/catalog assets.")
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128), format: format).image { context in
            UIColor(white: 0.92, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            UIColor(red: 0.14, green: 0.37, blue: 0.58, alpha: 1).setFill()
            context.fill(CGRect(x: 28, y: 20, width: 72, height: 88))
            context.fill(CGRect(x: 16, y: 22, width: 96, height: 31))
        }
        let bytes = try #require(image.jpegData(compressionQuality: 0.9))
        let prepared = try GarmentImages.prepare(cameraData: bytes)
        let testDirectory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: testDirectory) }
        let source = testDirectory.appending(path: "canonical.jpg")
        try prepared.original.write(to: source)
        let analyzer = GarmentPhotoAnalysis(provider: FashionCLIPProvider(enabled: false), betaProvider: provider)
        let review = await analyzer.assess(at: source, revision: UUID(),
            digest: GarmentVisualEvidence.fingerprint(prepared.original), palette: prepared.palette,
            estimated: prepared.paletteEstimated, cached: nil, history: .init())
        let observed = try #require(review.betaObservation, "Valid Beta resources must produce native Core ML output.")
        #expect(observed.modelRevision == MarqoBetaProvider.modelRevision)
        #expect(observed.recognitionScores.count > 30)
        #expect(observed.semanticColorScores.count == 11)
        #expect(observed.semanticColorScores.contains { $0.label == "yellow" })
        #expect(review.betaCategoryAlternatives.count == 3)
        #expect(review.betaRawColorAlternatives.count == 3)
        #expect(review.categoryProposal != nil)
        #expect(review.evidence.vector == nil)
        #expect(!review.modelFailed)
        await provider.unload()
        let repeatObservation = await provider.observe(at: source)
        #expect(repeatObservation != nil)
    }
}

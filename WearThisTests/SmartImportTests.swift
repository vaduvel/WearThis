import CoreImage
import Foundation
import Testing
import UIKit
@testable import WearThis

struct SmartImportTests {

    @Test func expandedSubtypeVocabularyPreservesCategoriesNamesAndRoundTrip() throws {
        let cases: [(FashionSubtype, GarmentCategory, String)] = [
            (.blouse, .shirts, "Bluză albă"), (.camisole, .shirts, "Top cu bretele alb"),
            (.bodysuit, .shirts, "Body alb"), (.leggings, .trousers, "Colanți albi"),
            (.wideLegTrousers, .trousers, "Pantaloni largi albi"),
            (.pleatedSkirt, .skirts, "Fustă plisată albă"), (.denimSkirt, .skirts, "Fustă denim albă"),
            (.trenchCoat, .outerwear, "Trench alb"), (.pufferJacket, .outerwear, "Geacă matlasată albă"),
            (.balletFlats, .shoes, "Balerini albi"), (.heels, .shoes, "Pantofi cu toc albi"),
            (.ankleBoots, .shoes, "Botine albe")
        ]
        for (subtype, category, expectedName) in cases {
            #expect(FashionSubtype.importOptions(for: category).contains(subtype))
            let item = Garment(category: category, color: .white, fashionAttributes: .init(subtype: subtype))
            #expect(item.title == expectedName)
            #expect(item.fashionRole == subtype.definition.role)
            #expect(try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(item)) == item)
        }
        #expect(!FashionSubtype.importOptions(for: .trousers).contains(.pleatedSkirt))
        #expect(!FashionSubtype.importOptions(for: .shirts).contains(.leggings))
        #expect(FashionSubtype.infer(name: "Fustă plisată bleumarin", category: .skirts) == .pleatedSkirt)
        #expect(FashionSubtype.infer(name: "Fustă fluidă", category: .skirts) == .flowySkirt)
    }

    @Test func mergedColorLabelsChooseTotalCoverageAndKeepUnknownDominance() {
        let photo = assessment()
        let shades: [FashionSwatch] = [
            .init(rgb: 0xF5F5F5, fraction: 0.30, color: .white),
            .init(rgb: 0x3355AA, fraction: 0.25, color: .blue),
            .init(rgb: 0x5577CC, fraction: 0.22, color: .blue),
            .init(rgb: 0xB04040, fraction: 0.08, color: .red),
            .init(rgb: 0xD04040, fraction: 0.07, color: .red),
            .init(rgb: 0x8855AA, fraction: 0.08, color: .other)
        ]
        var draft = emptyDraft
        let merged = GarmentPhotoAssessment(evidence: photo.evidence, scores: photo.scores,
                                            palette: shades, paletteEstimated: false)
        draft.updateAssessment(merged, apply: true)
        #expect(draft.garment.color == .blue)
        #expect(draft.garment.fashionAttributes?.secondaryColors == [.white, .red])
        let unknown = GarmentPhotoAssessment(evidence: photo.evidence, scores: photo.scores,
                                             palette: [.init(rgb: 0x8844BB, fraction: 0.7, color: .other),
                                                       .init(rgb: 0xF5F5F5, fraction: 0.3, color: .white)],
                                             paletteEstimated: false)
        var newDraft = emptyDraft
        newDraft.updateAssessment(unknown, apply: true)
        #expect(newDraft.garment.color == .other)
        #expect(newDraft.garment.attributeProvenance?[.color] == nil)
    }

    @MainActor @Test func conservativePhotoFallbackRejectsTexturedBordersAndKeepsOriginalFirst() async throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format)
        let image = try #require(renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 25, y: 20, width: 50, height: 60))
        }.cgImage)
        let candidate = try #require(GarmentImages.flatBackgroundCutout(from: image))
        #expect(candidate.width < image.width)
        #expect(candidate.height < image.height)
        #expect(GarmentImages.usableMask(CIImage(cgImage: candidate), source: image))
        let textured = try #require(renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 50, height: 100))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 25, y: 20, width: 50, height: 60))
        }.cgImage)
        #expect(GarmentImages.flatBackgroundCutout(from: textured) == nil)

        let original = try #require(UIImage(cgImage: image).jpegData(compressionQuality: 0.9))
        let cutout = try GarmentImages.transparentCutout(from: CIImage(cgImage: candidate))
        let prepared = PreparedGarmentPhoto(original: original, cutout: cutout, paletteEstimated: true,
                                            sourceBytes: original, cutoutNeedsReview: true)
        let batch = GarmentImportBatch()
        await batch.add([GarmentImportSource { prepared }], category: .shirts)
        let entry = try #require(batch.entries.first)
        let photo = try #require(entry.photo)
        #expect(entry.useOriginal)
        #expect(entry.image?.full == photo.original.full)
        #expect(try Data(contentsOf: photo.original.full) == original)
        let cutoutURL = try #require(photo.cutout?.full)
        #expect(try Data(contentsOf: cutoutURL) == cutout)
        batch.setOriginal(false, for: entry.id)
        #expect(batch.entries.first?.image?.full == photo.cutout?.full)
    }

    @MainActor @Test func maskSanityRejectsEmptyAndOpaqueFullFrameWithoutRejectingTightRectangles() throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let source = try #require(UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format)
            .image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            }.cgImage)
        let opaque = CIImage(color: CIColor(red: 0, green: 0, blue: 1, alpha: 1))
        let empty = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
        let full = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(!GarmentImages.usableMask(opaque.cropped(to: full), source: source))
        #expect(!GarmentImages.usableMask(empty.cropped(to: full), source: source))
        #expect(GarmentImages.usableMask(opaque.cropped(to: CGRect(x: 0, y: 0, width: 50, height: 60)), source: source))
    }


    @Test func generatedDisplayNamesRespectKnownColorAndUserNames() {
        var garment = Garment(category: .shirts, color: .white,
                              fashionAttributes: .init(subtype: .dressShirt))
        #expect(garment.title == "Cămașă albă")
        #expect(garment.name.isEmpty)
        garment.name = "Cămașa mea"
        #expect(garment.title == "Cămașa mea")

        var draft = emptyDraft
        draft.updateAssessment(assessment(), apply: true)
        let committed = draft.confirmed(at: date)
        #expect(committed.title == "Blugi albaștri")
        #expect(committed.name == "Blugi")
        var edited = committed
        edited.name = "Blugii mei"
        draft.edit(edited, at: date)
        #expect(draft.confirmed(at: date).title == "Blugii mei")
        #expect(GarmentDisplayName.make(category: .trousers, subtype: nil, color: .beige) == "Pantaloni bej")
        #expect(GarmentDisplayName.make(category: .shoes, subtype: .boots, color: .blue) == "Ghete sau cizme albastre")
        #expect(GarmentDisplayName.make(category: .skirts, subtype: .jeans, color: .navy) == "Fustă bleumarin")
        #expect(GarmentDisplayName.make(category: .shirts, subtype: .dressShirt, color: .other) == "Cămașă")
    }

    @Test func automaticReviewOffersSupportedFieldsWithoutARequiredCategory() throws {
        var draft = emptyDraft
        draft.updateAssessment(assessment(), apply: true)
        let garment = draft.garment
        #expect(garment.category == .trousers)
        #expect(garment.fashionAttributes?.subtype == .jeans)
        #expect(garment.color == .blue)
        #expect(garment.fashionAttributes?.secondaryColors == [.white])
        #expect(garment.fashionAttributes?.pattern == .stripes)
        #expect(garment.fashionAttributes?.styles == [.casual])
        #expect(garment.fashionAttributes?.formality == .casual)
        #expect(garment.fashionAttributes?.material == nil)
        #expect(garment.fashionAttributes?.fit == nil)
        #expect(garment.fashionAttributes?.silhouette == nil)
        #expect(garment.attributeProvenance?[.category]?.source == .visionModel)
        #expect(garment.attributeProvenance?[.color]?.source == .colorAnalysis)
        #expect(garment.attributeProvenance?[.name]?.source == .ruleInference)
        let committed = draft.confirmed(at: date)
        #expect(committed.attributeProvenance?[.category]?.source == .userConfirmed)
        #expect(committed.attributeProvenance?[.category]?.original?.modelVersion == FashionCLIPInput.semanticRevision)
        #expect(committed.attributeProvenance?[.category]?.updatedAt == date)
    }

    @Test func everyEditableFieldPersistsThroughConfirmationEvenWhenAProposalDisagrees() throws {
        var draft = emptyDraft
        draft.updateAssessment(assessment(), apply: true)
        var edited = draft.garment
        edited.name = "Cămașa mea"
        edited.style = .formal
        edited.category = .shirts
        edited.color = .pink
        edited.seasons = [.spring, .summer]
        edited.unavailable = true
        edited.fashionAttributes = .init(subtype: .polo, pattern: .floral, warmth: 0, rainSuitable: false,
                                         styles: [.classic, .formal], size: "S", material: "In",
                                         fit: "Lejer", silhouette: .relaxed, length: .cropped,
                                         texture: .textured, formality: .formal, secondaryColors: [.red, .brown])
        draft.edit(edited, at: date)
        draft.updateAssessment(assessment(revision: draft.assessment?.evidence.photoRevision ?? UUID(),
                                          category: .shoes, color: .green), apply: true)
        let committed = draft.confirmed()
        for field in GarmentAttribute.allCases {
            #expect(committed.attributeValue(field) == edited.attributeValue(field), "\(field)")
            #expect(committed.attributeProvenance?[field]?.source == .userEdited, "\(field)")
        }
        let decoded = try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(committed))
        #expect(decoded == committed)
    }

    @Test func categoryChangesKeepEditedColorRankCompatibleSubtypesAndRecomputeInferredSeasons() throws {
        var draft = emptyDraft
        let observation = assessment(subtype: .shorts)
        draft.updateAssessment(observation, apply: true)
        #expect(draft.garment.seasons == [.summer])
        var revised = draft.garment
        revised.color = .pink
        draft.edit(revised, at: date)
        draft = GarmentAttributeDraft(garment: draft.confirmed(), existing: true)
        draft.updateAssessment(observation, apply: false)
        revised = draft.garment
        revised.category = .shirts
        draft.edit(revised, at: date)
        #expect(draft.garment.category == .shirts)
        #expect(draft.garment.fashionAttributes?.subtype == .dressShirt)
        #expect(!draft.subtypeAlternatives.contains(.shorts))
        #expect(draft.garment.color == .pink)
        #expect(draft.garment.seasons == [.summer])
        #expect(draft.assessment?.evidence == observation.evidence)
        #expect(draft.garment.attributeProvenance?[.subtype]?.original?.categoryScope == .shirts)

        var unsaved = emptyDraft
        unsaved.updateAssessment(observation, apply: true)
        var change = unsaved.garment
        change.category = .shirts
        unsaved.edit(change)
        #expect(unsaved.garment.seasons == nil)
        #expect(unsaved.garment.name == "Cămașă elegantă")
    }

    @Test func uncertaintyAndMissingModelLeaveCategoryBlankAndKeepColorAnalysis() {
        let photo = assessment()
        let weak = GarmentPhotoAssessment(evidence: photo.evidence,
                                         scores: [.init(group: "category", label: "trousers", score: 0.21),
                                                  .init(group: "category", label: "shirts", score: 0.20)],
                                         palette: photo.palette, paletteEstimated: true)
        var draft = emptyDraft
        draft.updateAssessment(weak, apply: true)
        #expect(draft.garment.category == .unknown)
        #expect(draft.categoryAlternatives == [.trousers, .shirts])
        #expect(draft.garment.color == .blue)
        #expect(draft.garment.fashionAttributes?.secondaryColors == nil)
        let fallback = GarmentPhotoAssessment(evidence: photo.evidence, scores: [], palette: photo.palette, paletteEstimated: false)
        draft.updateAssessment(fallback, apply: true)
        #expect(draft.garment.category == .unknown)
        #expect(draft.categoryAlternatives.isEmpty)
        #expect(draft.garment.color == .blue)
    }

    @MainActor @Test func correctionsCommitOnceAndPersistAcrossRestartWithoutTrainingTaste() throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let bytes = try makePhoto(0).original
        var draft = emptyDraft
        let photo = assessment()
        draft.updateAssessment(photo, apply: true)
        #expect(store.classificationHistory.events.isEmpty)
        try store.save(draft.confirmed(), photo: bytes, evidence: photo.evidence)
        #expect(store.classificationHistory.events.isEmpty)
        let baseline = try #require(store.garments.first)
        draft = .init(garment: baseline, existing: true)
        draft.updateAssessment(photo, apply: false)
        var edited = draft.garment
        edited.category = .shirts
        draft.edit(edited, at: date)
        #expect(store.classificationHistory.events.isEmpty)
        try store.save(draft.confirmed(), photo: nil)
        try store.save(draft.confirmed(), photo: nil)

        let reopened = WardrobeStore(directory: directory)
        let event = try #require(reopened.classificationHistory.events.first)
        #expect(reopened.classificationHistory.events.count == 1)
        #expect(event.attribute == .category)
        #expect(event.originalSuggestion == "trousers")
        #expect(event.correctedValue == "shirts")
        #expect(event.photoRevision == baseline.photoID)
        #expect(reopened.tasteHistory == store.tasteHistory)
        #expect(reopened.tasteHistory.events.isEmpty)
        try reopened.undoClassificationCorrection(event.id)
        #expect(WardrobeStore(directory: directory).classificationHistory.events.isEmpty)
        #expect(reopened.garments.first?.category == .shirts)
    }

    @MainActor @Test func subtypeCorrectionRequiresTheSameCategoryAndNewPhotoInvalidatesPriorEvidence() throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        var draft = emptyDraft
        let photo = assessment()
        draft.updateAssessment(photo, apply: true)
        var adjusted = draft.garment
        adjusted.setAttribute(.subtype, value: FashionSubtype.chinos.rawValue)
        draft.edit(adjusted, at: date)
        let initialPhoto = try makePhoto(0).original
        try store.save(draft.confirmed(), photo: initialPhoto, evidence: photo.evidence)
        let old = try #require(store.garments.first)
        #expect(store.classificationHistory.events.map(\.attribute) == [.subtype])
        #expect(store.classificationHistory.events.first?.categoryScope == .trousers)

        var replacement = GarmentAttributeDraft(garment: old, existing: true)
        replacement.replacePhoto()
        let next = assessment(category: .shirts, color: .green)
        replacement.updateAssessment(next, apply: false)
        #expect(replacement.garment.fashionAttributes?.subtype == .chinos)
        #expect(replacement.garment.attributeProvenance?[.subtype]?.original == nil)
        #expect(replacement.suggestions[.category]?.value == "shirts")
        try store.save(replacement.confirmed(), photo: makePhoto(1).original, evidence: next.evidence)

        let saved = try #require(store.garments.first)
        #expect(saved.id == old.id)
        #expect(saved.photoID != old.photoID)
        let oldURL = try #require(store.photoURL(for: old, thumbnail: false))
        #expect(try Data(contentsOf: oldURL) == initialPhoto)
        let reopened = WardrobeStore(directory: directory)
        let persisted = try #require(reopened.garments.first)
        #expect(persisted.priorPhotos?.last?.id == old.photoID)
        #expect(reopened.canRestorePriorPhoto(for: persisted))
        #expect(store.classificationHistory.evidence(for: old.photoID) == nil)
        #expect(store.classificationHistory.events.isEmpty)
        #expect(saved.category == .trousers)
        #expect(saved.fashionAttributes?.subtype == .chinos)
        try store.remove(saved)
        #expect(store.classificationHistory.evidence(for: saved.photoID) == nil)
        #expect(!FileManager.default.fileExists(atPath: oldURL.path))
    }

    @Test func reanalysisComparesConfirmedInformationUntilTheUserChoosesAReplacement() throws {
        let assessment = assessment()
        var draft = emptyDraft
        draft.updateAssessment(assessment, apply: true)
        let committed = draft.confirmed()
        draft = .init(garment: committed, existing: true)
        let alternativePhoto = self.assessment(revision: assessment.evidence.photoRevision, category: .shirts, color: .green)
        draft.updateAssessment(alternativePhoto, apply: false)
        #expect(draft.garment == committed)
        #expect(draft.suggestions[.category]?.value == "shirts")
        #expect(draft.suggestions[.color]?.value == "green")
        draft.useSuggestion(.color, at: date)
        #expect(draft.garment.color == .green)
        #expect(draft.garment.category == .trousers)
        #expect(draft.garment.attributeProvenance?[.color]?.source == .userConfirmed)
    }

    @Test func boundedCosineEvidenceChangesOnlyRelevantRankingsAndRejectsConflicts() {
        let query = evidence(dimension: 0, leading: 1)
        let base = [
            SemanticPrototypeScore(group: "category", label: "shirts", score: 0.21),
            SemanticPrototypeScore(group: "category", label: "outerwear", score: 0.20),
            SemanticPrototypeScore(group: "category", label: "trousers", score: 0.18)
        ]
        let neighbors = [evidence(dimension: 1), evidence(dimension: 2), evidence(dimension: 3)]
        var history = GarmentCorrectionHistory()
        learn(.outerwear, evidence: neighbors[0], in: &history)
        #expect(adjust(base, query: query, history: history) == base)
        learn(.outerwear, evidence: neighbors[1], in: &history)
        let changed = adjust(base, query: query, history: history)
        #expect(changed[1].score > base[1].score)
        #expect(changed[1].score - base[1].score <= GarmentCorrectionEngine.maximumAdjustment)
        #expect(changed[0] == base[0])
        #expect(changed[2] == base[2])
        #expect(adjust(base, query: evidence(dimension: 200, leading: 0), history: history) == base)
        let subtype = GarmentCorrectionEngine.adjusted(base, query: query, attribute: .subtype,
                                                       category: .outerwear, history: history)
        #expect(subtype == base)
        learn(.trousers, evidence: neighbors[2], in: &history)
        #expect(adjust(base, query: query, history: history) == base)
        history.revoke(history.events.last!.id)
        history.enabled = false
        #expect(adjust(base, query: query, history: history) == base)
    }

    @Test func duplicateExamplesAndIncompatibleModelVersionsCannotCreateLearningEvidence() {
        var history = GarmentCorrectionHistory()
        let first = evidence(dimension: 1, digest: "same-photo")
        let sameFile = evidence(dimension: 2, digest: "same-photo")
        let obsolete = evidence(dimension: 3, version: "obsolete")
        let nearTwin = evidence(dimension: 1)
        for example in [first, sameFile, obsolete, nearTwin] {
            learn(.outerwear, evidence: example, in: &history)
        }
        #expect(history.events.count == 2)
        #expect(history.evidence(for: obsolete.photoRevision) == nil)
        let scores = [SemanticPrototypeScore(group: "category", label: "shirts", score: 0.24),
                      .init(group: "category", label: "outerwear", score: 0.23)]
        #expect(adjust(scores, query: evidence(dimension: 0, leading: 1), history: history) == scores)
    }

    @Test func evidenceAndCorrectionHistoryRemainBounded() {
        var history = GarmentCorrectionHistory()
        for index in 1...250 {
            learn(.outerwear, evidence: evidence(dimension: index), in: &history)
        }
        #expect(history.evidence.count <= GarmentCorrectionHistory.maxEvidence)
        #expect(history.events.count == GarmentCorrectionHistory.maxEvents)
        #expect(history.events.allSatisfy { history.evidence(for: $0.photoRevision) != nil })
    }

    @MainActor @Test func resettingAndDisablingClassificationPreserveTheWardrobeCalendarAndTaste() throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let photo = assessment(category: .shirts)
        var draft = emptyDraft
        draft.updateAssessment(photo, apply: true)
        var item = draft.garment
        item.category = .dress
        draft.edit(item)
        try store.save(draft.confirmed(), photo: makePhoto(0).original, evidence: photo.evidence)
        let dress = try #require(store.garments.first)
        let shoe = Garment(category: .shoes)
        try store.save(shoe, photo: nil)
        let selection = OutfitSelection(outfit: .init(occasion: .office, garmentIDs: [dress.id, shoe.id]))
        try store.chooseToday(selection)
        try store.vote(.like, for: selection.outfit, on: .today)
        try store.saveLooks([.init(day: CalendarDay.today.adding(1), selection: selection)])
        let before = store.data
        try store.setClassificationLearning(false)
        #expect(store.tasteHistory.enabled)
        #expect(store.classificationHistory.events.count == 1)
        let further = assessment(category: .shirts)
        draft = emptyDraft
        draft.updateAssessment(further, apply: true)
        item = draft.garment
        item.category = .sweaters
        draft.edit(item)
        try store.save(draft.confirmed(), photo: makePhoto(1).original, evidence: further.evidence)
        #expect(store.classificationHistory.events.count == 1)
        try store.resetClassificationLearning()
        #expect(store.classificationHistory.events.isEmpty)
        #expect(!store.classificationHistory.enabled)
        #expect(store.garments.contains(dress))
        #expect(store.wearHistory == before.wearHistory)
        #expect(store.plan == before.plan)
        #expect(store.tasteHistory == before.taste)
        try store.clearClassificationAnalysis()
        #expect(store.classificationHistory.evidence.isEmpty)
        #expect(store.garments.first?.category == dress.category)
        #expect(store.garments.first?.name == dress.name)
        let url = try #require(store.photoURL(for: dress, thumbnail: false))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor @Test func offlineMixedBatchMakesOnlyValidMixedGarmentsAndUsesExplicitBulkSelection() async throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory, importProvider: FashionCLIPProvider(enabled: false))
        let batch = GarmentImportBatch(requiresDuplicateReview: true)
        let sources = try (0..<20).map { index in
            let photo = try makePhoto(index)
            return GarmentImportSource { photo }
        }
        await batch.add(sources, context: store.smartImportContext)
        #expect(batch.entries.count == 20)
        #expect(batch.readyCount == 0)
        #expect(batch.entries.allSatisfy { $0.draft.garment.color == .blue })
        let ids = batch.entries.map(\.id)
        batch.setCategory(.shirts, for: Set(ids[0..<7]))
        batch.setCategory(.trousers, for: Set(ids[7..<11]))
        batch.setCategory(.dress, for: Set(ids[11..<14]))
        batch.setCategory(.outerwear, for: Set(ids[14..<16]))
        batch.setCategory(.shoes, for: Set(ids[16..<18]))
        #expect(batch.entries.suffix(2).allSatisfy { $0.category == .unknown })
        #expect(batch.readyCount == 18)
        #expect(try batch.save(to: store) == 18)
        #expect(batch.entries.map(\.id) == Array(ids.suffix(2)))
        #expect(store.garments.count(where: { $0.category == .shirts }) == 7)
        #expect(store.garments.count(where: { $0.category == .trousers }) == 4)
        #expect(store.garments.count(where: { $0.category == .dress }) == 3)
        #expect(store.garments.count(where: { $0.category == .outerwear }) == 2)
        #expect(store.garments.count(where: { $0.category == .shoes }) == 2)
        batch.discard()
        #expect(WardrobeStore(directory: directory).garments.count == 18)
    }

    @MainActor @Test func rejectsUnreviewedDuplicatesInBatchAndAgainstTheWardrobe() async throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let batch = GarmentImportBatch(requiresDuplicateReview: true)
        let photo = try makePhoto(0)
        await batch.add([GarmentImportSource { photo }, GarmentImportSource { photo }], category: .shoes,
                        context: store.smartImportContext)
        #expect(batch.readyCount == 1)
        let duplicate = try #require(batch.entries.last)
        #expect(batch.isDuplicate(duplicate))
        #expect(try batch.save(to: store) == 1)
        #expect(try batch.save(to: store) == 0)
        batch.keepDuplicate(duplicate.id)
        #expect(try batch.save(to: store) == 1)
        let next = GarmentImportBatch(requiresDuplicateReview: true)
        await next.add([GarmentImportSource { photo }], category: .shoes, context: store.smartImportContext)
        #expect(next.readyCount == 0)
        #expect(next.isDuplicate(try #require(next.entries.first)))
    }

    @MainActor @Test func cancellingAWorkingOrCorrectedDraftDoesNotSavePhotosOrLearn() async throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let batch = GarmentImportBatch()
        let photo = try makePhoto(0)
        await batch.add([GarmentImportSource { photo }], category: .shirts)
        let entry = try #require(batch.entries.first)
        var draft = emptyDraft
        draft.updateAssessment(assessment(), apply: true)
        var corrected = draft.garment
        corrected.category = .shoes
        draft.edit(corrected)
        batch.setDraft(draft, for: entry.id)
        batch.discard()
        #expect(batch.entries.isEmpty)
        #expect(try batch.save(to: store) == 0)
        #expect(store.garments.isEmpty)
        #expect(store.classificationHistory.events.isEmpty)

        let pending = Task {
            await batch.add([GarmentImportSource {
                try await Task.sleep(for: .seconds(2))
                return photo
            }])
        }
        while !batch.isWorking { await Task.yield() }
        pending.cancel()
        batch.discard()
        await pending.value
        #expect(batch.entries.isEmpty)
        #expect(!batch.isWorking)
    }

    @MainActor @Test func corruptedSidecarIsRecoveredWithoutLossOfGarmentsOrLearningPreference() throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let garment = Garment(name: "Geantă", category: .accessory)
        try store.save(garment, photo: nil)
        try store.setClassificationLearning(false)
        let manifest = directory.appending(path: "wardrobe.json")
        let body = try Data(contentsOf: manifest)
        var json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        json["classification"] = ["enabled": false, "events": ["truncated"], "evidence": "invalid"]
        let damaged = try JSONSerialization.data(withJSONObject: json)
        try damaged.write(to: manifest, options: .atomic)
        let recovered = WardrobeStore(directory: directory)
        #expect(!recovered.storageUnavailable)
        #expect(recovered.garments.map(\.id) == [garment.id])
        #expect(recovered.garments.first?.title == "Geantă")
        #expect(recovered.classificationHistory.events.isEmpty)
        #expect(recovered.classificationHistory.evidence.isEmpty)
        #expect(!recovered.classificationHistory.enabled)
        #expect(recovered.tasteHistory.enabled)
        #expect(try Data(contentsOf: manifest) == damaged)
    }

    @MainActor @Test func malformedReviewedMetadataAndDuplicateIdentityLeaveManifestUntouched() throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        try store.save(Garment(name: "Geantă", category: .accessory), photo: nil)
        let manifest = directory.appending(path: "wardrobe.json")
        let original = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        let garment = try #require((original["garments"] as? [[String: Any]])?.first)
        var malformedMetadata = garment
        malformedMetadata["attributeProvenance"] = "invalid"

        for rows in [[malformedMetadata], [garment, garment]] {
            var json = original
            json["garments"] = rows
            let damaged = try JSONSerialization.data(withJSONObject: json)
            try damaged.write(to: manifest, options: .atomic)

            let reopened = WardrobeStore(directory: directory)
            #expect(reopened.storageUnavailable)
            #expect(throws: (any Error).self) { try reopened.commit(reopened.data) }
            #expect(try Data(contentsOf: manifest) == damaged)
        }
    }

    @MainActor @Test func recategorizationFlagsAnInvalidRecurringOutfitUntilExplicitRepairAndKeepsWearHistory() throws {
        let directory = workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let top = Garment(category: .shirts)
        let alternate = Garment(category: .shirts)
        let bottom = Garment(category: .trousers)
        let shoes = Garment(category: .shoes)
        for item in [top, alternate, bottom, shoes] { try store.save(item, photo: nil) }
        let initial = OutfitSelection(outfit: .init(occasion: .office, garmentIDs: [top.id, bottom.id, shoes.id]))
        let tomorrow = CalendarDay.today.adding(1)
        try store.chooseToday(initial)
        var data = store.data
        data.schedule.weekdays = [tomorrow.weekday]
        data.plan = [.init(day: tomorrow, selection: initial, recurring: true)]
        try store.commit(data)
        let revision = store.recommendationRevision
        var changed = top
        changed.category = .skirts
        #expect(store.affectedPlannedDates(for: changed) == [tomorrow])
        try store.save(changed, photo: nil)
        try store.refreshSchedule()
        let reopened = WardrobeStore(directory: directory)
        let scheduled = try #require(reopened.plannedLook(on: tomorrow))
        #expect(scheduled.selection == initial)
        #expect(scheduled.requiresCategoryReview == true)
        #expect(!scheduled.selection.outfit.isComplete(in: reopened.garments))
        #expect(store.recommendationRevision > revision)
        #expect(reopened.wearHistory == data.wearHistory)
        #expect(reopened.garments.first { $0.id == top.id }?.fashionRole == .bottom)
        let repaired = OutfitSelection(outfit: .init(occasion: .office, garmentIDs: [alternate.id, bottom.id, shoes.id]))
        try reopened.editLook(.init(day: tomorrow, selection: repaired), editedFrom: initial.outfit)
        #expect(reopened.plannedLook(on: tomorrow)?.selection == repaired)
        #expect(reopened.plannedLook(on: tomorrow)?.requiresCategoryReview != true)
    }

    private let date = Date(timeIntervalSince1970: 1_000)
    private var emptyDraft: GarmentAttributeDraft { .init(garment: .init(category: .unknown)) }

    private func assessment(revision: UUID = UUID(), category: GarmentCategory = .trousers, color: GarmentColor = .blue,
                            subtype: FashionSubtype = .jeans) -> GarmentPhotoAssessment {
        let secondCategory = category == .shirts ? GarmentCategory.trousers : .shirts
        let scores = [
            SemanticPrototypeScore(group: "category", label: category.rawValue, score: 0.32),
            .init(group: "category", label: secondCategory.rawValue, score: 0.22),
            .init(group: "subtype", label: subtype.rawValue, score: 0.33),
            .init(group: "subtype", label: "chinos", score: 0.22),
            .init(group: "subtype", label: "dressShirt", score: 0.30),
            .init(group: "subtype", label: "tee", score: 0.21),
            .init(group: "pattern", label: "striped", score: 0.25),
            .init(group: "pattern", label: "solid", score: 0.20),
            .init(group: "formality", label: "casual", score: 0.28),
            .init(group: "formality", label: "formal", score: 0.20),
            .init(group: "style", label: "casual", score: 0.29),
            .init(group: "style", label: "classic", score: 0.21)
        ]
        var vector = Array(repeating: Float(0), count: FashionCLIPInput.dimension)
        vector[0] = 1
        return .init(evidence: .init(photoRevision: revision, digest: revision.uuidString, vector: vector), scores: scores,
                     palette: [.init(rgb: 0x28519E, fraction: 0.8, color: color), .init(rgb: 0xFFFFFF, fraction: 0.2, color: .white)],
                     paletteEstimated: false)
    }

    private func evidence(dimension: Int, leading: Float = 0.93, digest: String = UUID().uuidString,
                          version: String = FashionCLIPInput.semanticRevision) -> GarmentVisualEvidence {
        var vector = Array(repeating: Float(0), count: FashionCLIPInput.dimension)
        vector[0] = leading
        if dimension != 0 { vector[dimension] = sqrt(1 - leading * leading) }
        return .init(photoRevision: UUID(), digest: digest, vector: vector, modelVersion: version)
    }

    private func learn(_ category: GarmentCategory, evidence: GarmentVisualEvidence, in history: inout GarmentCorrectionHistory) {
        let proposal = GarmentAttributeProposal(value: "shirts", source: .visionModel,
                                                photoRevision: evidence.photoRevision, modelVersion: evidence.modelVersion)
        let item = Garment(category: category, photoID: evidence.photoRevision,
                           attributeProvenance: [.category: .init(source: .userEdited, updatedAt: date, original: proposal)])
        history.register(evidence)
        history.recordCommittedEdits(item, previous: nil, at: date)
    }

    private func adjust(_ scores: [SemanticPrototypeScore], query: GarmentVisualEvidence,
                        history: GarmentCorrectionHistory) -> [SemanticPrototypeScore] {
        GarmentCorrectionEngine.adjusted(scores, query: query, attribute: .category, category: nil, history: history)
    }

    @MainActor private func makePhoto(_ index: Int) throws -> PreparedGarmentPhoto {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 48)).jpegData(withCompressionQuality: 0.9) { context in
            UIColor(hue: CGFloat(index) / 24, saturation: 0.8, brightness: 0.8, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 48))
        }
        return .init(original: data, cutout: nil, palette: [.init(rgb: 0x2050A0, fraction: 1, color: .blue)])
    }

    private func workspace() -> URL {
        .temporaryDirectory.appending(path: "smart-import-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    }
}

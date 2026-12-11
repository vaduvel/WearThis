import Foundation
import Testing
@testable import WearThis

struct TaxonomyRecognitionShadowTests {
    @Test func optionalVocabularyIsCanonicalAndExcludesUnobservableAttributes() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        let vocabulary = WearThisTaxonomyCloudVocabulary.options(taxonomy)
        #expect(Set(vocabulary["canonical_type"] ?? []) == Set(taxonomy.types.map(\.id)))
        #expect(Set(vocabulary["primary_family"] ?? []) == Set(taxonomy.colorFamilies.map(\.id)))
        #expect(vocabulary["canonical_type"]?.contains("sunglasses") == true)
        #expect(vocabulary["canonical_type"]?.contains("cargo_trousers") == true)
        #expect(!vocabulary.keys.contains("ontology_fiber_composition"))
        #expect(!vocabulary.keys.contains("ontology_rain_protection"))
        #expect(!vocabulary.keys.contains("ontology_fit"))
        #expect(!vocabulary.keys.contains("ontology_heel_height_mm"))
    }

    @Test func candidateEvidenceRequiresOneArticleCategoryAndExcludesInapplicableFacts() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        let evidence = try #require(WearThisTaxonomyCloudVocabulary.evidence(
            ["piece_count": "1", "category": "shirts", "canonical_type": "tee",
             "primary_family": "white", "primary_shade": "ivory",
             "ontology_neckline": "crew", "ontology_toe_shape": "pointed", "ontology_fiber_composition": "cotton"],
            taxonomy: taxonomy, category: .shirts, legacyColor: .white
        ))
        #expect(evidence.typeID == "tee")
        #expect(evidence.typeSource == .modelSuggested)
        #expect(evidence.attributes["neckline"]?.value == .choice("crew"))
        #expect(evidence.attributes["toe_shape"] == nil)
        #expect(evidence.attributes["fiber_composition"] == nil)
        #expect(evidence.colors?.primary?.shadeID == "ivory")
        #expect(WearThisTaxonomyCloudVocabulary.evidence(
            ["piece_count": "2", "category": "shirts", "canonical_type": "tee"],
            taxonomy: taxonomy, category: .shirts, legacyColor: .white
        ) == nil)
        #expect(WearThisTaxonomyCloudVocabulary.evidence(
            ["piece_count": "1", "category": "shirts", "canonical_type": "cargo_trousers",
             "primary_family": "blue"],
            taxonomy: taxonomy, category: .shirts, legacyColor: .white
        ) == nil)
        let downgraded = WearThisTaxonomyCloudVocabulary.evidence(
            ["piece_count": "1", "category": "shirts", "primary_family": "white", "primary_shade": "teal"],
            taxonomy: taxonomy, category: .shirts, legacyColor: .white
        )
        #expect(downgraded?.colors?.primary?.familyID == "white")
        #expect(downgraded?.colors?.primary?.shadeID == nil)
    }

    @Test func optionalCloudEvidenceNeverSilentlyWritesCanonicalFields() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        let revision = UUID()
        var draft = GarmentAttributeDraft(garment: Garment(name: "Probe", category: .accessory, color: .black))
        let observed = MarqoBetaObservation(modelRevision: "probe", recognitionScores: [], semanticColorScores: [],
            taxonomyScores: [.init(group: "taxonomy_type", label: "sunglasses", score: 0.3)])
        draft.updateAssessment(.init(
            evidence: .init(photoRevision: revision, digest: "fixture", vector: nil), scores: [], palette: [],
            paletteEstimated: false, betaObservation: observed
        ), apply: false)
        let proposal = WearThisEnhancedProposal.fuse(
            ["piece_count": "1", "category": "accessory", "canonical_type": "sunglasses", "primary_family": "black"],
            decisions: [:], local: draft, taxonomy: taxonomy
        )
        #expect(proposal.taxonomyEvidence?.typeID == "sunglasses")
        draft.applyEnhanced(proposal, revision: UUID(), saveCanonicalEvidence: false)
        #expect(draft.taxonomyModelEvidence == nil)
        draft.applyEnhanced(proposal, revision: revision, saveCanonicalEvidence: false)
        #expect(draft.taxonomySuggestedTypeIDs == ["sunglasses"])
        #expect(draft.confirmed().ontology == nil)
        #expect(draft.batchSnapshot().taxonomyModelEvidence == nil)
        #expect(draft.batchSnapshot().taxonomyLocalEvidence.isEmpty)
        draft.replacePhoto()
        #expect(draft.taxonomyModelEvidence == nil)
        #expect(draft.taxonomyLocalEvidence.isEmpty)
    }

    @Test func explicitCanonicalSelectionsProtectLegacyDraftEvenWithoutLegacyColor() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        let revision = UUID()
        var garment = Garment(name: "Probe", category: .accessory, color: .other)
        garment.ontology = .init(typeID: "sunglasses", typeSource: .userConfirmed,
                                 colors: .init(primary: .init(familyID: "orange", source: .userConfirmed)))
        var draft = GarmentAttributeDraft(garment: garment)
        let observed = MarqoBetaObservation(modelRevision: "probe",
            recognitionScores: [.init(group: "category", label: "shirts", score: 0.4)],
            semanticColorScores: [.init(group: "color", label: "red", score: 0.4)])
        draft.updateAssessment(.init(
            evidence: .init(photoRevision: revision, digest: "fixture", vector: nil),
            scores: [], palette: [], paletteEstimated: false, betaObservation: observed
        ), apply: true)
        #expect(draft.protects(.category))
        #expect(draft.protects(.subtype))
        #expect(draft.protects(.color))
        #expect(!draft.betaReviewFields.contains(.color))
        #expect(draft.garment.category == .accessory)
        #expect(draft.garment.color == .other)
        #expect(draft.garment.ontology?.typeID == "sunglasses")
        #expect(draft.garment.ontology?.colors?.primary?.familyID == "orange")
    }

    @Test func frozenFamilyCentroidIsNormalizedAndTiedScoresAbstain() throws {
        let v = try #require(MarqoTaxonomyRouting.centroid([[1, 0], [0, 1]]))
        #expect(abs(v[0] - 0.707107) < 0.00001)
        #expect(abs(v[1] - 0.707107) < 0.00001)
        #expect(MarqoTaxonomyRouting.centroid([[1, 0], [-1, 0]]) == nil)
        let tied = MarqoTaxonomyRouting.rank([
            .init(group: "family", label: "shirts", score: 0.4),
            .init(group: "family", label: "tops", score: 0.4)
        ])
        #expect(MarqoTaxonomyRouting.uniqueWinner(tied) == nil)
    }

    @Test func corroboratedFamilyAndTypePrefillNeverChangeLegacyOrManualIdentity() throws {
        _ = try #require(CanonicalGarmentTaxonomy.shared)
        let observed = MarqoBetaObservation(modelRevision: "probe", recognitionScores: [
            .init(group: "category", label: "shirts", score: 0.40),
            .init(group: "category", label: "dress", score: 0.21),
            .init(group: "subtype", label: "tee", score: 0.40),
            .init(group: "subtype", label: "blouse", score: 0.20)
        ], semanticColorScores: [.init(group: "color", label: "white", score: 0.4)],
        taxonomyScores: [
            .init(group: "taxonomy_garment_family", label: "tops", score: 0.40),
            .init(group: "taxonomy_garment_family", label: "shirts", score: 0.28),
            .init(group: "taxonomy_type", label: "tee", score: 0.40)
        ])
        let assessment = GarmentPhotoAssessment(evidence: .init(photoRevision: UUID(), digest: "fixture", vector: nil),
            scores: [], palette: [], paletteEstimated: false, betaObservation: observed)
        var draft = GarmentAttributeDraft(garment: Garment(name: "Probe", category: .shirts, color: .white))
        draft.updateAssessment(assessment, apply: true)
        #expect(draft.garment.ontology?.familyID == "tops")
        #expect(draft.garment.ontology?.typeID == "tee")
        #expect(draft.garment.ontology?.familySource == (UnifiedRuntime.enabled ? .marqo : .modelSuggested))
        #expect(draft.garment.fashionAttributes?.subtype == .tee)
        #expect(draft.garment.color == .white)
        var manual = draft.garment
        manual.ontology = .init(familyID: "shirts", familySource: .userConfirmed)
        manual.setAttribute(.subtype, value: nil)
        var manualDraft = GarmentAttributeDraft(garment: manual)
        manualDraft.updateAssessment(assessment, apply: true)
        #expect(manualDraft.garment.ontology?.familyID == "shirts")
        #expect(manualDraft.garment.ontology?.familySource == .userConfirmed)
        #expect(manualDraft.garment.fashionAttributes?.subtype == nil)
        #expect(manualDraft.protects(.category))
        #expect(!manualDraft.protects(.subtype))
    }

    @Test func oldObservationDecodesWithoutOverlay() throws {
        let legacy = Data(#"{"modelRevision":"fixture","recognitionScores":[],"semanticColorScores":[]}"#.utf8)
        let observation = try JSONDecoder().decode(MarqoBetaObservation.self, from: legacy)
        #expect(observation.modelRevision == "fixture")
        #expect(observation.taxonomyScores == nil)
    }
}

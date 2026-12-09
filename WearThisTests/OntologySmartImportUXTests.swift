import Foundation
import Testing
@testable import WearThis

struct OntologySmartImportUXTests {
    @Test func setLinksOnlyReferenceEligibleExistingWardrobePieces() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        #expect(taxonomy.type(id: "coordinated_set")?.displayCategory == .dress)
        var set = Garment(category: .dress, color: .black)
        set.ontology = GarmentOntologyMetadata(typeID: "coordinated_set", typeSource: .userConfirmed)
        var nestedSet = Garment(category: .dress, color: .black)
        nestedSet.ontology = GarmentOntologyMetadata(typeID: "coordinated_set", typeSource: .userConfirmed)
        let shirt = Garment(category: .shirts, color: .black)
        let skirt = Garment(category: .skirts, color: .black)
        var unavailable = Garment(category: .shirts, color: .black)
        unavailable.unavailable = true
        let wardrobe = [set, shirt, skirt, nestedSet, unavailable]
        let selection = [skirt.id, UUID(), shirt.id, set.id, nestedSet.id, unavailable.id, skirt.id]

        let valid = GarmentSetLinks.validated(selection, for: set, in: wardrobe)
        #expect(valid == [skirt.id, shirt.id])
        #expect(GarmentSetLinks.validated(selection, for: shirt, in: wardrobe).isEmpty)
        #expect(GarmentSetLinks.validated(valid, for: set, in: [set, shirt]) == [shirt.id])
        set.ontology?.setMemberIDs = valid
        let confirmed = GarmentAttributeDraft(garment: set, existing: true).confirmed()
        #expect(confirmed.resolvedOntology?.setMemberIDs == valid)
        #expect(shirt.isAvailable && skirt.isAvailable)
    }

    @Test func focusedFamilyCorrectionDoesNotRequireOrInventSubtype() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        let assessment = GarmentPhotoAssessment(
            evidence: .init(photoRevision: UUID(), digest: "ontology-ux-family", vector: nil),
            scores: [], palette: [], paletteEstimated: false, betaPipeline: true
        )
        var draft = GarmentAttributeDraft(garment: Garment(category: .unknown, color: .black))
        draft.updateAssessment(assessment, apply: false)
        #expect(GarmentImportEntry(draft: draft).requiredBetaReviewFields.contains(.category))

        var item = draft.garment
        let changedCanonical1 = item.setCanonicalFamily("bags", registry: taxonomy)
        #expect(changedCanonical1)
        draft.editDuringBatchReview(item, field: .category)
        let entry = GarmentImportEntry(draft: draft)
        #expect(!entry.requiredBetaReviewFields.contains(.category))
        #expect(!entry.requiredBetaReviewFields.contains(.subtype))
        #expect(draft.garment.resolvedOntology?.familyID == "bags")
        #expect(draft.garment.resolvedOntology?.typeID == nil)
        #expect(draft.garment.fashionAttributes?.subtype == nil)
        #expect(draft.confirmed().resolvedOntology?.familySource == .userConfirmed)
    }

    @Test func onlyValidExplicitColorFamilyResolvesLegacyOther() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        #expect(taxonomy.legacyColor(for: "purple") == .other)
        let assessment = GarmentPhotoAssessment(
            evidence: .init(photoRevision: UUID(), digest: "ontology-ux-color", vector: nil),
            scores: [], palette: [], paletteEstimated: false, betaPipeline: true
        )
        var draft = GarmentAttributeDraft(garment: Garment(category: .shirts, color: .other))
        draft.updateAssessment(assessment, apply: false)
        func requiresColor(_ state: GarmentAttributeDraft) -> Bool {
            GarmentImportEntry(draft: state).requiredBetaReviewFields.contains(.color)
        }
        #expect(requiresColor(draft))

        var item = draft.garment
        item.ontology = GarmentOntologyMetadata(colors: OntologyColors(
            primary: OntologyColor(familyID: "purple", shadeID: "lavender", source: .modelSuggested)
        ))
        draft.edit(item)
        #expect(requiresColor(draft))

        item = draft.garment
        item.ontology?.colors?.primary = OntologyColor(familyID: "purple", shadeID: "not_a_shade", source: .userConfirmed)
        draft.edit(item)
        #expect(requiresColor(draft))

        item = draft.garment
        item.ontology?.colors?.primary = OntologyColor(familyID: "purple", shadeID: "lavender", source: .userConfirmed)
        draft.edit(item)
        #expect(!requiresColor(draft))
        #expect(draft.garment.color == .other)
        #expect(draft.confirmed().resolvedOntology?.colors?.primary?.shadeID == "lavender")
    }
}

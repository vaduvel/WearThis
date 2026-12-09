import Foundation
import Testing
@testable import WearThis

struct OntologySmartImportUXTests {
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

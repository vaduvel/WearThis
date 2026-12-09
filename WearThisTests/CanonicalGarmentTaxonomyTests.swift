import Foundation
import Testing
@testable import WearThis

struct CanonicalGarmentTaxonomyTests {
    private func registry() throws -> CanonicalGarmentTaxonomy {
        try #require(CanonicalGarmentTaxonomy.shared)
    }

    @Test func appBundlesTheValidatedCanonicalTaxonomy() throws {
        let catalog = try registry()
        #expect(catalog.types.count >= 140)
        #expect(catalog.families.count == 16)
        #expect(catalog.attributeDefinitions.count == 40)
        #expect(catalog.colorFamilies.count == 16)
        #expect(catalog.types(for: .shirts).contains { $0.id == "overshirt" })
        #expect(!catalog.types(for: .outerwear).contains { $0.id == "cardigan" })
        #expect(catalog.type(id: "jumpsuit")?.familyID != catalog.type(id: "day_dress")?.familyID)
        #expect(catalog.type(id: "suit_jacket")?.legacySubtype == .blazer)
    }

    @Test func resolvesNormalizedLanguageWithoutInventingAnIdentity() throws {
        let catalog = try registry()
        #expect(catalog.resolveType(label: "OCHELARI DE VEDERE", category: .accessory)?.id == "eyeglasses")
        #expect(catalog.resolveType(label: "Pantaloni CARGO", category: .trousers)?.id == "cargo_trousers")
        #expect(catalog.resolveType(label: " HALF-ZIP knitwear ", category: .sweaters)?.id == "sweater")
        #expect(catalog.resolveType(label: "tailored vest", category: .outerwear)?.id == "waistcoat")
        #expect(catalog.resolveType(label: "Ochelari de vedere", category: .trousers) == nil)
        #expect(catalog.resolveType(label: "piece of clothing", category: .shirts) == nil)
    }

    @Test func additiveProjectionPreservesARealLegacyCardigan() throws {
        let catalog = try registry()
        let id = UUID(), photo = UUID()
        let json = """
        {"id":"\(id.uuidString)","name":"Cardigan de la bunica","category":"outerwear","color":"navy","style":"casual",
         "photoID":"\(photo.uuidString)","photoDigest":"original","fashionAttributes":{"subtype":"cardigan"},
         "unavailable":true}
        """
        let data = Data(json.utf8)
        let old = try JSONDecoder().decode(Garment.self, from: data)
        let original = old
        #expect(old.ontology == nil)
        let view = try #require(catalog.resolved(old))
        #expect(view.typeID == "cardigan")
        #expect(view.typeSource == .legacyMapping)
        #expect(view.colors?.primary?.familyID == "navy")
        #expect(catalog.resolved(old) == view)
        #expect(old == original && old.category == .outerwear && old.id == id && old.photoID == photo)
        #expect(!old.isAvailable && old.title == "Cardigan de la bunica")
        let bytes = try JSONEncoder().encode(old)
        let serialized = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(serialized["ontology"] == nil)
        #expect(try JSONDecoder().decode(Garment.self, from: bytes) == original)
    }

    @Test func legacyUnknownCoatAndWidthAreNeverGivenASpecificIdentity() throws {
        let catalog = try registry()
        let coat = Garment(name: "Haina mea", category: .outerwear, color: .white,
                           fashionAttributes: .init(subtype: .coat))
        let wide = Garment(name: "Pantaloni vechi", category: .trousers,
                           fashionAttributes: .init(subtype: .wideLegTrousers))
        #expect(catalog.resolved(coat)?.typeID == nil)
        #expect(catalog.resolved(wide)?.typeID == nil)
        #expect(coat.fashionAttributes?.subtype == .coat)
        #expect(wide.fashionAttributes?.subtype == .wideLegTrousers)
    }

    @Test func categoryMismatchHidesStaleTypeButKeepsEvidenceForRollback() throws {
        let catalog = try registry()
        var g = Garment(name: "Vestă", category: .sweaters, color: .blue)
        let recorded = GarmentOntologyMetadata(typeID: "knitted_vest", typeSource: .userConfirmed,
                                               attributes: ["layering_capacity": .init(value: .level(2), source: .userConfirmed)])
        g.ontology = recorded
        #expect(catalog.resolved(g)?.typeID == "knitted_vest")
        g.category = .trousers
        #expect(catalog.resolved(g)?.typeID == nil)
        #expect(catalog.resolved(g)?.attributes.isEmpty == true)
        #expect(g.ontology == recorded)
        let restored = try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(g))
        #expect(restored == g)
    }

    @Test func colorAndAttributeValidationAreEvidenceAware() throws {
        let catalog = try registry()
        #expect(catalog.validatedColor(.init(familyID: "white", shadeID: "ecru", source: .userConfirmed)) != nil)
        #expect(catalog.validatedColor(.init(familyID: "white", shadeID: "mustard", source: .modelSuggested)) == nil)
        #expect(catalog.validatedColor(.init(familyID: "yellow", source: .modelSuggested, confidence: 1.1)) == nil)
        #expect(catalog.legacyColor(for: "purple") == GarmentColor.other)
        let heel = OntologyAttributeEvidence(value: .millimeters(40), source: .measured)
        #expect(catalog.validatedAttribute(id: "heel_height_mm", evidence: heel, for: "pumps") != nil)
        #expect(catalog.validatedAttribute(id: "heel_height_mm", evidence: heel, for: "knitted_vest") == nil)
        let blend: OntologyAttributeValue = .fiberBlend([
            .init(fiberID: "wool", percentage: 60), .init(fiberID: "nylon", percentage: 40)
        ])
        #expect(catalog.validatedAttribute(id: "fiber_composition", evidence: .init(value: blend, source: .modelSuggested), for: "sweater") == nil)
        #expect(catalog.validatedAttribute(id: "fiber_composition", evidence: .init(value: blend, source: .userConfirmed), for: "sweater") != nil)
    }

    @Test func specialtyAndSetsCannotMasqueradeAsNormalOutfitRoles() throws {
        let catalog = try registry()
        #expect(catalog.type(id: "sleepwear")?.restricted == true)
        #expect(catalog.roles(for: "sleepwear") == [.restricted])
        #expect(catalog.roles(for: "cardigan").contains(.primaryTop) && catalog.roles(for: "cardigan").contains(.midLayer))
        var set = Garment(name: "Costum", category: .dress)
        let member = UUID()
        set.ontology = .init(typeID: "trouser_suit", typeSource: .userConfirmed,
                             setMemberIDs: [member, member, set.id])
        #expect(catalog.roles(for: "trouser_suit") == [.referenceOnly])
        #expect(catalog.resolved(set)?.setMemberIDs == [member])
    }
}

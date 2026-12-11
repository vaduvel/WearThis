import Foundation
import Testing
@testable import WearThis

struct CanonicalGarmentTaxonomyTests {
    @Test func familyOnlyCoordinatedSetKeepsValidatedMemberReferences() throws {
        let taxonomy = try #require(CanonicalGarmentTaxonomy.shared)
        let member = UUID()
        var item = Garment(category: .dress)
        let changedCanonical1 = item.setCanonicalFamily("sets", registry: taxonomy)
        #expect(changedCanonical1)
        let parent = item.id
        item.ontology?.setMemberIDs = [member, member, parent]
        #expect(item.resolvedOntology?.familyID == "sets")
        #expect(item.resolvedOntology?.typeID == nil)
        #expect(item.resolvedOntology?.setMemberIDs == [member])
        let repeatedFamily = item.setCanonicalFamily("sets", registry: taxonomy)
        #expect(repeatedFamily)
        #expect(item.resolvedOntology?.setMemberIDs == [member])
        let refinedType = item.setCanonicalType("trouser_suit", registry: taxonomy)
        #expect(refinedType)
        #expect(item.resolvedOntology?.setMemberIDs == [member])
        let changeAway = item.setCanonicalFamily("knitwear", registry: taxonomy)
        #expect(changeAway)
        #expect(item.resolvedOntology?.setMemberIDs.isEmpty != false)
    }

    private func registry() throws -> CanonicalGarmentTaxonomy {
        try #require(CanonicalGarmentTaxonomy.shared)
    }

    @Test func photoBackfillPreservesConfirmedFactsAndExposesEstimatesSeparately() throws {
        let catalog = try registry()
        let revision = UUID()
        var shirt = Garment(category: .shirts, color: .white, photoID: revision)
        let changed = shirt.setCanonicalType("dress_shirt", registry: catalog)
        #expect(changed)
        let existing = OntologyAttributeEvidence(value: .choice("long"), source: .userConfirmed)
        shirt.ontology?.attributes["sleeve_length"] = existing
        let cloud = GarmentOntologyMetadata(typeID: "dress_shirt", typeSource: .modelSuggested, attributes: [
            "sleeve_length": .init(value: .choice("short"), source: .modelSuggested),
            "surface_texture": .init(value: .choice("smooth"), source: .modelSuggested),
            "warmth": .init(value: .level(3), source: .modelSuggested)
        ])
        let local = MarqoBetaObservation(modelRevision: "fixture", recognitionScores: [], semanticColorScores: [],
                                        taxonomyScores: [.init(group: "taxonomy_type", label: "dress_shirt", score: 0.4)])
        let enriched = try #require(catalog.mergingPhotoEvidence(for: shirt, revision: revision, local: local, cloud: cloud))
        #expect(enriched.typeSource == .userConfirmed)
        #expect(enriched.attributes["sleeve_length"] == existing)
        #expect(enriched.attributes["surface_texture"]?.source == .gemini)
        #expect(enriched.attributes["warmth"] == nil)
        #expect(enriched.marqoAnalyzedPhotoID == revision && enriched.cloudAnalyzedPhotoID == revision)
        shirt.ontology = enriched
        #expect(FashionPiece(shirt).texture == .smooth)
        #expect(FashionPiece(shirt).intelligence.verifiedWarmth == nil)
        shirt.photoID = UUID()
        #expect(shirt.resolvedOntology?.attributes["surface_texture"] == nil)
        #expect(shirt.resolvedOntology?.attributes["sleeve_length"] == existing)
    }

    @Test func conflictingPhotoPredictionsRemainUnknown() throws {
        let catalog = try registry()
        let photo = UUID()
        var shirt = Garment(category: .shirts, color: .white, photoID: photo)
        let local = MarqoBetaObservation(modelRevision: "fixture", recognitionScores: [], semanticColorScores: [],
                                        taxonomyScores: [.init(group: "taxonomy_type", label: "dress_shirt", score: 0.4)],
                                        attributeSuggestions: ["sleeve_length": "long"])
        let cloud = GarmentOntologyMetadata(typeID: "dress_shirt", typeSource: .modelSuggested, attributes: [
            "sleeve_length": .init(value: .choice("short"), source: .modelSuggested)
        ])
        shirt.ontology = catalog.mergingPhotoEvidence(for: shirt, revision: photo, local: local, cloud: cloud)
        #expect(shirt.ontology?.conflictingPhotoFields == ["sleeve_length"])
        #expect(FashionPiece(shirt).intelligence.visualChoice("sleeve_length") == nil)
        #expect(shirt.ontology?.attributes["sleeve_length"] == nil)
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

    @Test func familyChoiceIsIndependentFromTypeAndPreservesLegacyEncoding() throws {
        let catalog = try registry()
        var g = Garment(name: "Haină", category: .accessory, color: .navy)
        let id = g.id
        let changedCanonical2 = g.setCanonicalFamily("bags", registry: catalog)
        #expect(changedCanonical2)
        #expect(g.category == .accessory && catalog.resolved(g)?.familyID == "bags")
        #expect(catalog.resolved(g)?.familySource == .userConfirmed && catalog.resolved(g)?.typeID == nil)
        let changedCanonical3 = g.setCanonicalFamily("accessories", registry: catalog)
        #expect(changedCanonical3)
        #expect(g.category == .accessory && catalog.resolved(g)?.familyID == "accessories")
        #expect(g.id == id && g.color == .navy)
        #expect(try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(g)) == g)
        let previousVersion = try JSONDecoder().decode(GarmentOntologyMetadata.self, from: Data("""
        {"version":2,"typeID":"eyeglasses","typeSource":"user_confirmed","attributes":{},"setMemberIDs":[]}
        """.utf8))
        g.ontology = previousVersion
        #expect(previousVersion.familyID == nil)
        #expect(catalog.resolved(g)?.familyID == "accessories")
        #expect(catalog.resolved(g)?.familySource == .userConfirmed)
    }

    @Test func incompatibleFamilyAndTypeFailClosedWithoutOverwritingStoredEvidence() throws {
        let catalog = try registry()
        var g = Garment(name: "Piesă", category: .accessory)
        let evidence = GarmentOntologyMetadata(typeID: "eyeglasses", typeSource: .modelSuggested,
                                              familyID: "bags", familySource: .userConfirmed)
        g.ontology = evidence
        #expect(catalog.resolved(g)?.familyID == "bags")
        #expect(catalog.resolved(g)?.typeID == nil)
        g.category = .trousers
        #expect(catalog.resolved(g) == nil)
        #expect(g.ontology == evidence)
        let changedCanonical4 = g.setCanonicalFamily("unregistered", registry: catalog)
        #expect(!changedCanonical4)
        #expect(g.ontology == evidence)
    }

    @Test func allFamiliesAreReachableAndSpecialtySpansFourBuckets() throws {
        let catalog = try registry()
        for family in catalog.families {
            var g = Garment(name: "Piesă", category: .top)
            let changedCanonical5 = g.setCanonicalFamily(family.id, registry: catalog)
            #expect(changedCanonical5)
            #expect(catalog.family(family.id, supports: g.category))
            #expect(catalog.resolved(g)?.familyID == family.id)
            #expect(catalog.resolved(g)?.typeID == nil)
        }
        for bucket: GarmentCategory in [.accessory, .dress, .shirts, .trousers] {
            #expect(catalog.family("specialty", supports: bucket))
        }
        #expect(!catalog.family("specialty", supports: .outerwear))
        var thermal = Garment(name: "Termici")
        let changedCanonical6 = thermal.setCanonicalType("thermal_bottoms", registry: catalog)
        #expect(changedCanonical6)
        #expect(thermal.category == .trousers && catalog.resolved(thermal)?.familyID == "specialty")
        #expect(catalog.resolved(thermal)?.typeID == "thermal_bottoms")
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

    @Test func verifiedCanonicalFactsReachOrdinaryFashionPieceWithoutGuessing() throws {
        let catalog = try registry()
        var item = Garment(category: .sweaters)
        let selected = item.setCanonicalType("sweater", registry: catalog)
        #expect(selected)
        item.ontology?.attributes = [
            "silhouette": .init(value: .choice("voluminous"), source: .userConfirmed),
            "length": .init(value: .choice("cropped"), source: .userConfirmed),
            "fabric": .init(value: .choice("knit"), source: .userConfirmed),
            "pattern": .init(value: .choice("stripes"), source: .userConfirmed),
            "warmth": .init(value: .level(3), source: .userConfirmed),
            "neckline": .init(value: .choice("v_neck"), source: .modelSuggested)
        ]
        let piece = FashionPiece(item)
        #expect(piece.intelligence.canonicalType == "sweater")
        #expect(piece.silhouette == .voluminous)
        #expect(piece.length == .cropped)
        #expect(piece.pattern == .stripes)
        #expect(piece.texture == .knit)
        #expect(piece.warmth == 3)
        #expect(piece.intelligence.facts["neckline"] == nil)
        item.fashionAttributes?.silhouette = .fitted
        if item.fashionAttributes == nil { item.fashionAttributes = .init(silhouette: .fitted) }
        #expect(FashionPiece(item).silhouette == nil)
        #expect(FashionPiece(item).intelligence.conflictingFields.contains("silhouette"))
        #expect(piece.withRole(.midLayer).intelligence.canonicalType == "sweater")
    }

    @Test func reviewedFiberLabelProjectsWithoutInventingFabricOrOverwritingConflict() throws {
        let catalog = try registry()
        var garment = Garment(category: .sweaters)
        let selected = garment.setCanonicalType("sweater", registry: catalog)
        #expect(selected)
        garment.labelEvidence = GarmentLabelParser.parse(lines: ["100% cotton"]).confirmed()
        let projected = FashionPiece(garment)
        #expect(projected.intelligence.facts["fiber_composition"]?.value ==
            .fiberBlend([.init(fiberID: "cotton", percentage: 100)]))
        #expect(projected.intelligence.facts["fabric"] == nil)
        #expect(garment.ontology?.attributes["fiber_composition"] == nil)
        garment.ontology?.attributes["fiber_composition"] = .init(value:
            .fiberBlend([.init(fiberID: "wool", percentage: 100)]), source: .userConfirmed)
        #expect(FashionPiece(garment).intelligence.facts["fiber_composition"] == nil)
        #expect(garment.ontology?.attributes["fiber_composition"] != nil)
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

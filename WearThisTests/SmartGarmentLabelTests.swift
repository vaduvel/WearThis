import Foundation
import CoreImage
import UIKit
import Testing
@testable import WearThis

struct SmartGarmentLabelTests {
    @Test func visibleLabelFactsRequireExplicitRowsAndReview() {
        let d = GarmentLabelParser.parse(lines: ["Hidden brand clue", "Marcă: Example", "Mărime: EU 40",
            "Ref # C-17", "95% Bumbac", "5% Elastan", "Do not bleach", "Guess clothes dryer setting"])
        #expect(d.brand == "Example")
        #expect(d.size == "EU 40")
        #expect(d.reference == "C-17")
        #expect(d.care == "Do not bleach")
        #expect(d.confirmed()?.fibers == [.init(id: "cotton", percent: 95), .init(id: "elastane", percent: 5)])
        #expect(GarmentLabelParser.parse(lines: ["ARBITRARY", "M", "Looks like cotton"]).confirmed()?.isEmpty == true)
    }

    @Test func partialAndMixedCompartmentLabelsDoNotConfirmMaterial() {
        #expect(GarmentLabelParser.parse(lines: ["Shell 100% cotton", "Lining 100% polyester"]).composition.isEmpty)
        #expect(GarmentLabelParser.parse(lines: ["100% cotton", "25% polyester"]).composition.isEmpty)
        #expect(GarmentLabelParser.parse(lines: ["25.5% cotton", "74.5% linen"]).composition.isEmpty)
        #expect(GarmentLabelParser.parse(lines: ["80% bumbac", "20% unknown"]).composition.isEmpty)
        #expect(GarmentLabelParser.parse(lines: ["Coton 100 %"]).confirmed()?.fibers == [.init(id: "cotton", percent: 100)])
        var draft = GarmentLabelDraft()
        draft.composition = "95% bumbac"
        #expect(draft.hasInvalidComposition)
        #expect(draft.confirmed() == nil)
        #expect(GarmentLabelParser.parse(lines: ["100% cotton not a complete label"]).composition.isEmpty)
        draft.composition = "Composition: 100% cotton"
        #expect(draft.confirmed()?.fibers == [.init(id: "cotton", percent: 100)])
        draft.size = String(repeating: "X", count: 25)
        #expect(draft.hasInvalidText)
        #expect(draft.confirmed() == nil)
    }

    @Test func identifiersAndURLsAreConservativeAndDoNotAssertProductMatch() {
        #expect(GarmentLabelParser.identifier(kind: .ean13, text: "4006381333931")?.value == "4006381333931")
        #expect(GarmentLabelParser.identifier(kind: .ean13, text: "4006381333932") == nil)
        #expect(GarmentLabelParser.identifier(kind: .ean8, text: "96385074") != nil)
        #expect(GarmentLabelParser.identifier(kind: .upcE, text: "04252614") != nil)
        #expect(GarmentLabelParser.identifier(kind: .upcE, text: "04252615") == nil)
        #expect(GarmentLabelParser.identifier(kind: .qr, text: "mailto:x@private.test") == nil)
        #expect(GarmentLabelParser.identifier(kind: .qr, text: "https://shop.example/item")?.kind == .qr)
        #expect(GarmentLabelParser.verifiedProductURL("http://shop.example/item") == nil)
        #expect(GarmentLabelParser.verifiedProductURL("https://a:b@shop.example/item") == nil)
        #expect(GarmentLabelParser.verifiedProductURL("https://shop.example/item?token=secret") == nil)
        #expect(GarmentLabelParser.verifiedProductURL("https://shop.example/item")?.host == "shop.example")
    }

    @Test func rescansNeverOverwriteReviewedFactsAndDraftIsSerializable() throws {
        let first = GarmentLabelParser.parse(lines: ["Brand: Correct", "Size: M", "Do not wash"])
        var draft = GarmentLabelDraft(previous: try #require(first.confirmed()))
        draft.addScan(GarmentLabelParser.parse(lines: ["Brand: Error", "Size: XL", "100% linen",
                                                      "Hand wash", "Ref: ABC"]))
        let data = try JSONEncoder().encode(try #require(draft.confirmed()))
        let read = try JSONDecoder().decode(GarmentLabelEvidence.self, from: data)
        #expect(read.brand == "Correct")
        #expect(read.size == "M")
        #expect(read.articleReference == "ABC")
        #expect(read.careInstructions == ["Do not wash"])
        #expect(read.fibers == [.init(id: "linen", percent: 100)])
    }

    @Test func optionalGarmentMetadataDoesNotChangeAvailabilityOrLegacyDecode() throws {
        var garment = Garment(name: "Probe", category: .shirts, color: .white)
        let legacy = try JSONEncoder().encode(garment)
        let decoded = try JSONDecoder().decode(Garment.self, from: legacy)
        #expect(decoded.labelEvidence == nil)
        #expect(decoded.isAvailable)
        garment.labelEvidence = GarmentLabelParser.parse(lines: ["Hand wash"]).confirmed()
        #expect(garment.isAvailable)
        #expect(garment.labelEvidence?.careInstructions == ["Hand wash"])
        var draft = GarmentAttributeDraft(garment: decoded, existing: true)
        draft.edit(garment)
        #expect(draft.confirmed().labelEvidence == garment.labelEvidence)
        #expect(draft.confirmed().isAvailable)
        #expect(decoded.labelEvidence == nil)
    }

    @MainActor @Test func confirmedLabelSurvivesStoreReopenAndUnrelatedSave() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var draft = GarmentLabelParser.parse(lines: ["Brand: Example", "Size: M", "Ref: ABC",
            "95% cotton", "5% elastane", "Hand wash"])
        draft.productURL = "https://shop.example/item"
        draft.identifiers = [.init(kind: .ean13, value: "4006381333931")]
        var garment = Garment(name: "Probe", category: .shirts, color: .white)
        garment.labelEvidence = try #require(draft.confirmed())
        let encoded = try JSONEncoder().encode(garment)
        let roundTrip = try JSONDecoder().decode(Garment.self, from: encoded)
        #expect(roundTrip == garment)
        #expect(roundTrip.matchesSearch(["example", "bumbac", "ABC"]))
        let store = WardrobeStore(directory: directory)
        try store.save(garment, photo: nil)
        let reopened = WardrobeStore(directory: directory)
        var saved = try #require(reopened.garments.first)
        #expect(saved.labelEvidence == garment.labelEvidence)
        saved.name = "Renamed"
        try reopened.save(saved, photo: nil)
        let again = WardrobeStore(directory: directory)
        #expect(again.garments.first?.labelEvidence == garment.labelEvidence)
        #expect(again.garments.first?.name == "Renamed")
    }

    @Test func malformedReviewedEvidenceCannotSilentlyDecodeAsMissing() throws {
        let garment = Garment(name: "Probe", category: .shirts, color: .white)
        let data = try JSONEncoder().encode(garment)
        let original = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["labelEvidence", "ontology", "attributeProvenance"] {
            var damaged = original
            damaged[key] = "invalid"
            let bytes = try JSONSerialization.data(withJSONObject: damaged)
            #expect(throws: (any Error).self) { try JSONDecoder().decode(Garment.self, from: bytes) }
        }
    }

    @Test func nativeScanReadsGeneratedQRWithoutOpeningIt() async throws {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data("REF-WEAR-842".utf8), forKey: "inputMessage")
        let ci = try #require(filter.outputImage).transformed(by: .init(scaleX: 12, y: 12))
        let cg = try #require(CIContext(options: nil).createCGImage(ci, from: ci.extent))
        let renderer = UIGraphicsImageRenderer(size: .init(width: 440, height: 440))
        let padded = renderer.image { c in
            UIColor.white.setFill()
            c.fill(.init(x: 0, y: 0, width: 440, height: 440))
            c.cgContext.interpolationQuality = .none
            UIImage(cgImage: cg).draw(in: .init(x: 52, y: 52, width: 336, height: 336))
        }
        let draft = try await GarmentLabelScanner.scan(try #require(padded.pngData()))
        #expect(draft.identifiers.contains(.init(kind: .qr, value: "REF-WEAR-842")))
        #expect(draft.productURL.isEmpty)
    }
}

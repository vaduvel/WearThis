import CoreImage
import UIKit
import CoreGraphics
import Foundation
import XCTest
@testable import WearThis

final class AcceptedMaskColorsTests: XCTestCase {
    let token = UUID()
    let photo = UUID()
    let now = Date(timeIntervalSince1970: 1_767_000_000)

    func testDecisionRequiresAnAcceptedTokenAndSelectedReviewField() throws {
        let garment = item()
        XCTAssertNil(proposal(garment, token: nil))
        let proposal = try XCTUnwrap(proposal(garment, token: token))
        XCTAssertEqual(proposal.primary, .change(from: .gray,to: .blue))
        XCTAssertEqual(proposal.secondary, .change(from: [],to: [.brown]))
        XCTAssertNil(proposal.applying(to: garment, acceptedToken: token, approvePrimary: false, approveSecondary: false))
        XCTAssertNil(proposal.applying(to: garment, acceptedToken: nil, approvePrimary: true, approveSecondary: true))
        XCTAssertNil(proposal.applying(to: garment, acceptedToken: UUID(), approvePrimary: true, approveSecondary: true))
        let result = try XCTUnwrap(proposal.applying(to: garment, acceptedToken: token,
            approvePrimary: true, approveSecondary: false, at: now))
        XCTAssertEqual(result.color, .blue)
        XCTAssertNil(result.fashionAttributes?.secondaryColors)
        XCTAssertEqual(result.attributeProvenance?[.color]?.source, .userConfirmed)
        XCTAssertEqual(result.attributeProvenance?[.color]?.original?.source, .colorAnalysis)
        XCTAssertEqual(result.attributeProvenance?[.color]?.original?.photoRevision, photo)
        XCTAssertEqual(result.photoDigest, garment.photoDigest)
        XCTAssertEqual(result.photoID, garment.photoID)
        XCTAssertEqual(result.cutoutRevision, garment.cutoutRevision)
        XCTAssertEqual(result.name, garment.name)
    }

    func testSecondaryCanBeAppliedIndependentlyAndUndoTokenInvalidatesPreviousProposal() throws {
        let garment = item()
        let p = try XCTUnwrap(proposal(garment, token: token))
        let output = try XCTUnwrap(p.applying(to: garment, acceptedToken: token,
            approvePrimary: false, approveSecondary: true, at: now))
        XCTAssertEqual(output.color, garment.color)
        XCTAssertEqual(output.fashionAttributes?.secondaryColors, [.brown])
        XCTAssertNil(output.attributeProvenance?[.color])
        XCTAssertEqual(output.attributeProvenance?[.secondaryColors]?.source, .userConfirmed)
        let replacementAfterUndo = UUID()
        XCTAssertNil(p.applying(to: garment, acceptedToken: replacementAfterUndo,
            approvePrimary: true, approveSecondary: true, at: now))
        var stale = garment
        stale.cutoutRevision = UUID()
        XCTAssertNil(p.applying(to: stale, acceptedToken: token, approvePrimary: true,approveSecondary: true))
        stale = garment
        stale.color = .black
        XCTAssertNil(p.applying(to: stale, acceptedToken: token, approvePrimary: true,approveSecondary: true))
    }

    func testManualAndLegacyFieldsAreProtectedEvenWhenReviewIsSelected() throws {
        var garment = item()
        garment.attributeProvenance = [.color: .init(source:.userEdited,updatedAt:now,original:nil),
                                      .secondaryColors: .init(source:.userConfirmed,updatedAt:now,original:nil)]
        let protected = try XCTUnwrap(proposal(garment, token: token))
        XCTAssertEqual(protected.primary, .withheld(.confirmedOrLegacy))
        XCTAssertEqual(protected.secondary, .withheld(.confirmedOrLegacy))
        XCTAssertNil(protected.applying(to:garment,acceptedToken:token,approvePrimary:true,approveSecondary:true))
        let old = item()
        let legacy = try XCTUnwrap(proposal(old, token: token, existing: true))
        XCTAssertEqual(legacy.primary, .withheld(.confirmedOrLegacy))
        let secondaryOnly = try XCTUnwrap(legacy.applying(to:old,acceptedToken:token,approvePrimary:true,approveSecondary:true))
        XCTAssertEqual(secondaryOnly.color,.gray)
        XCTAssertEqual(secondaryOnly.fashionAttributes?.secondaryColors,[.brown])
    }

    func testPairGatesNovelAccentsAndGrayDenimAbstainsWithoutRetuning() throws {
        var garment = item()
        garment.category = .shoes
        let pair = try XCTUnwrap(proposal(garment, token: token, paired: true))
        XCTAssertEqual(pair.primary, .change(from: .gray,to: .blue))
        XCTAssertEqual(pair.secondary, .withheld(.pairedAccentUnverified))
        XCTAssertEqual(pair.measuredCoverage.map(\.color), [.blue,.brown])
        garment.category = .trousers
        garment.fashionAttributes = .init(subtype:.jeans)
        let neutral = [FashionSwatch(rgb:0x666666,fraction:1,color:.gray)]
        let denim = try XCTUnwrap(proposal(garment, palette:neutral, token:token))
        XCTAssertEqual(denim.primary,.withheld(.ambiguousDenim))
        XCTAssertEqual(denim.secondary,.unchanged)
        let visibleBlue = try XCTUnwrap(proposal(garment, token:token))
        XCTAssertEqual(visibleBlue.primary,.change(from:.gray,to:.blue))
    }

    func testNoSilentSecondaryRemovalOrDuplicateWithPrimary() throws {
        var garment = item()
        garment.fashionAttributes = .init(secondaryColors:[.blue])
        let p = try XCTUnwrap(proposal(garment, token: token))
        XCTAssertNil(p.applying(to:garment,acceptedToken:token,approvePrimary:true,approveSecondary:false))
        let both = try XCTUnwrap(p.applying(to:garment,acceptedToken:token,approvePrimary:true,approveSecondary:true))
        XCTAssertEqual(both.color,.blue)
        XCTAssertEqual(both.fashionAttributes?.secondaryColors,[.brown])
        let opaqueSingle = [FashionSwatch(rgb:0x993311,fraction:1,color:.brown)]
        let result = try XCTUnwrap(proposal(garment,palette:opaqueSingle,token:token))
        XCTAssertEqual(result.secondary,.withheld(.absenceIsNotEvidence))
    }

    func testDerivedPNGPaletteExcludesTransparentAndLowAlphaPixels() throws {
        let context = try XCTUnwrap(CGContext(data:nil,width:128,height:128,bitsPerComponent:8,bytesPerRow:512,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red:0,green:1,blue:0,alpha:0.25)
        context.fill(CGRect(x:0,y:0,width:128,height:128))
        context.clear(CGRect(x:32,y:32,width:64,height:64))
        context.setFillColor(red:0.1,green:0.4,blue:0.85,alpha:1)
        context.fill(CGRect(x:32,y:32,width:64,height:64))
        let source = try XCTUnwrap(context.makeImage())
        let candidatePNG = try GarmentImages.transparentCutout(from: CIImage(cgImage:source))
        let decoded = try XCTUnwrap(UIImage(data:candidatePNG)?.cgImage)
        let palette = FashionColor.extract(from:decoded)
        XCTAssertEqual(FashionColor.labelCoverage(palette).map(\.color), [.blue])
        let colors = try XCTUnwrap(proposal(item(),palette:palette,token:token))
        XCTAssertEqual(colors.primary,.change(from:.gray,to:.blue))
        XCTAssertEqual(colors.secondary,.unchanged)
    }

    private func item() -> Garment {
        var garment = Garment()
        garment.name = "Keep this title"
        garment.color = .gray
        garment.photoID = photo
        garment.cutoutRevision = UUID()
        garment.photoDigest = "preserved-source-digest"
        return garment
    }

    private func proposal(_ garment: Garment, palette: [FashionSwatch] = [
        .init(rgb:0x326bb1,fraction:0.75,color:.blue),
        .init(rgb:0x743c26,fraction:0.25,color:.brown)
    ], token: UUID?, existing: Bool = false, paired: Bool = false) -> AcceptedMaskColors.Proposal? {
        AcceptedMaskColors.evaluate(palette:palette,current:garment,acceptedToken:token,
                            photoRevision:photo,isExisting:existing,pairedFootwear:paired)
    }
}

#if DEBUG && WEARTHIS_LAB && WEARTHIS_SAM_RESEARCH
import XCTest
@testable import WearThis
final class FinalizationColorDeviceProbe: XCTestCase {
    @MainActor func testAcceptedForegroundDevelopmentCases() async throws {
        let home=try XCTUnwrap(Bundle.main.resourceURL)
        let fixtures=try XCTUnwrap(Bundle(for:Self.self).resourceURL).appending(path:"MatrixFixtures")
        let hashes=try JSONDecoder().decode([String:String].self,from:Data(contentsOf:fixtures.appending(path:"hashes.json")))
        let session=SAMRefinementSession(compiledModels:home)
        let cases:[(String,[[Double]])]=[
          ("WT016",[[0.354,0.654,1],[0.698,0.705,1],[0.497,0.823,0]]),
          ("WT018",[[0.288,0.490,1],[0.690,0.480,1],[0.526,0.757,0]]),
          ("WT021",[[0.314,0.278,1],[0.634,0.730,1],[0.526,0.369,0]]),
          ("WT022",[[0.243,0.563,1],[0.650,0.459,1],[0.459,0.433,0]]),
          ("WT023",[[0.365,0.382,1],[0.752,0.490,1],[0.605,0.276,0]])]
        var rows:[[String:Any]]=[]
        for (id,marks) in cases {
            let name=try XCTUnwrap(hashes.keys.first {$0.hasPrefix(id+".")})
            let url=fixtures.appending(path:name)
            let before=try Data(contentsOf:url)
            XCTAssertEqual(GarmentVisualEvidence.fingerprint(before),hashes[name])
            let image=try AdaptivePhotoStudio.guidedSource(url)
            try await session.prepare(image:image)
            let result=try await session.refine(points:marks.map{.init(x:$0[0],y:$0[1],positive:$0[2]==1)})
            let candidate=try AdaptivePhotoStudio.renderGuided(result.mask,source:image)
            let shoe=id >= "WT021"
            var garment=Garment(category:shoe ? .shoes : .trousers,color:.other)
            if !shoe { var f=FashionAttributes(); f.subtype = .jeans; garment.fashionAttributes=f }
            XCTAssertNil(AcceptedMaskColors.evaluate(palette:candidate.palette,current:garment,acceptedToken:nil,photoRevision:UUID(),isExisting:false,pairedFootwear:shoe))
            let baseline=FashionColor.photoColors(from:candidate.palette,estimated:false,policy:.separated)
            let step=try XCTUnwrap(AcceptedMaskColors.evaluate(palette:candidate.palette,current:garment,acceptedToken:UUID(),photoRevision:UUID(),isExisting:false,pairedFootwear:shoe))
            if shoe { XCTAssertNil(step.secondary.suggestion) }
            XCTAssertEqual(try Data(contentsOf:url),before)
            rows.append(["id":id,"originalSHA256":hashes[name]!,"rawPrimary":baseline?.primary.rawValue ?? "",
                "rawSecondary":baseline?.secondary.map(\.rawValue).sorted() ?? [],
                "proposalPrimary":step.primary.suggestion?.rawValue ?? "",
                "proposalSecondary":step.secondary.suggestion?.map(\.rawValue).sorted() ?? [],
                "primaryDecision":String(describing:step.primary),"secondaryDecision":String(describing:step.secondary)])
        }
        await session.release()
        let state=await session.state()
        XCTAssertFalse(state.modelsLoaded); XCTAssertFalse(state.embeddingCached)
        let data=try JSONSerialization.data(withJSONObject:rows,options:[.prettyPrinted,.sortedKeys])
        let a=XCTAttachment(data:data,uniformTypeIdentifier:"public.json")
        a.name="finalization-accepted-colors"; a.lifetime = .keepAlways; add(a)
    }
}
#endif

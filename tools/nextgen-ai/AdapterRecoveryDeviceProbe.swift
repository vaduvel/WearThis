#if PFIE_EVALUATION
import XCTest

final class NextGenAdapterRecoveryDeviceProbe: XCTestCase {
    @MainActor func testPreflightFailureAndRecovery() async throws {
        let home = try XCTUnwrap(Bundle.main.resourceURL)
        let fixtures = try XCTUnwrap(Bundle(for:Self.self).resourceURL).appending(path:"MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self,from:Data(contentsOf:fixtures.appending(path:"hashes.json")))
        let name = try XCTUnwrap(hashes.keys.first {$0.hasPrefix("WT005.")})
        let url = fixtures.appending(path:name)
        XCTAssertEqual(GarmentVisualEvidence.fingerprint(try Data(contentsOf:url)),hashes[name])
        let source = try AdaptivePhotoStudio.originalImage(url)
        let invalidURL = fixtures.appending(path:"absent-data")
        try await checkFashion(url,invalidURL)
        try await checkSAM(home,source)
        try await checkBiRefNet(home,source)
        try await checkMarqo(home)
        let evidence = ["FashionCLIP: missing image, pre-cancelled observe, valid retry",
            "SAM: invalid prompt, pre-cancelled predict, repeated valid prompt using same embedding",
            "BiRefNet: missing model, pre-cancelled predict, valid CPU retry",
            "Marqo FP16: truncated tensor, pre-cancelled thunk before prediction, valid CPU retry"]
        let json = try JSONEncoder().encode(evidence)
        let attachment = XCTAttachment(data:json,uniformTypeIdentifier:"public.json")
        attachment.name="adapter-recovery-preflight"; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor private func checkFashion(_ url:URL,_ invalid:URL) async throws {
        let model=FashionCLIPProvider(enabled:true,modelURL:Bundle.main.url(forResource:"FashionCLIP",withExtension:"mlmodelc"),
            prototypeURL:Bundle.main.url(forResource:"FashionCLIP-prototypes-v3",withExtension:"json"),expectedPrototypeVersion:3)
        let bad=await model.observe(at:invalid)
        XCTAssertNil(bad)
        let canceled=Task { @MainActor in
            withUnsafeCurrentTask {$0?.cancel()}
            return await model.observe(at:url) == nil
        }
        let wasIgnored=await canceled.value
        XCTAssertTrue(wasIgnored)
        let retry=await model.observe(at:url)
        XCTAssertEqual(retry?.vector.count,512)
        await model.unload()
    }

    @MainActor private func checkSAM(_ home:URL,_ source:CGImage) async throws {
        let s=try WearThisSAM2Tiny(compiledModels:home,computeUnits:.cpuAndGPU)
        let embedding=try s.encode(source)
        let p=WearThisSAM2Tiny.Point(x:0.505,y:0.546)
        XCTAssertThrowsError(try s.predict(embedding,points:[]))
        let cancelled=Task { @MainActor in
            withUnsafeCurrentTask {$0?.cancel()}
            do { _ = try s.predict(embedding,points:[p]); return false }
            catch is CancellationError { return true }
            catch { return false }
        }
        let stopped=await cancelled.value
        XCTAssertTrue(stopped)
        let mask=try s.predict(embedding,points:[p])
        let repeatMask=try s.predict(embedding,points:[p])
        XCTAssertEqual(try mask.binary(width:128,height:128),try repeatMask.binary(width:128,height:128))
    }

    @MainActor private func checkBiRefNet(_ home:URL,_ source:CGImage) async throws {
        XCTAssertThrowsError(try BiRefNetLite(compiledURL:home.appending(path:"invalid.mlmodelc"),computeUnits:.cpuOnly))
        let model=try BiRefNetLite(compiledURL:home.appending(path:"BiRefNetLite-1024-FP16Compute-FP32IO.mlmodelc"),computeUnits:.cpuOnly)
        let cancelled=Task { @MainActor in
            withUnsafeCurrentTask {$0?.cancel()}
            do { _ = try model.predict(source); return false }
            catch is CancellationError { return true }
            catch { return false }
        }
        let stopped=await cancelled.value
        XCTAssertTrue(stopped)
        XCTAssertGreaterThan(try model.predict(source).alpha.count,0)
    }

    @MainActor private func checkMarqo(_ home:URL) async throws {
        XCTAssertThrowsError(try NextGenMarqoDeviceProbe.tensor(Data([0,1,2])))
        let cfg=MLModelConfiguration(); cfg.computeUnits = .cpuOnly
        let model=try MLModel(contentsOf:home.appending(path:"MarqoFashionSigLIP-FP16.mlmodelc"),configuration:cfg)
        let input=try NextGenMarqoDeviceProbe.tensor(Data(count:1*3*224*224*4))
        let feature=try MLDictionaryFeatureProvider(dictionary:["pixel_values":MLFeatureValue(multiArray:input)])
        func guarded() throws -> Int {
            try Task.checkCancellation()
            let tensor=try XCTUnwrap(try model.prediction(from:feature).featureValue(for:"embedding")?.multiArrayValue)
            try Task.checkCancellation()
            return tensor.count
        }
        let cancelled=Task { @MainActor in
            withUnsafeCurrentTask {$0?.cancel()}
            do { _ = try guarded(); return false }
            catch is CancellationError { return true }
            catch { return false }
        }
        let stopped=await cancelled.value
        XCTAssertTrue(stopped)
        XCTAssertEqual(try guarded(),768)
    }
}
#endif

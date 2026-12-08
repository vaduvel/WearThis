#if PFIE_EVALUATION
import Accelerate
import CoreML
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// Research XCTest host only; stage each E2E/sustained method separately to
/// attribute first-load and lifetime high-water readings to one variant.
final class NextGenMarqoPhase2Probe: XCTestCase {
    private struct Reference: Decodable {
        let id:String, image:String, sourceSHA256:String, decodeKind:String
        let inputFile:String, referenceFile:String, tensorSHA256:String, embeddingSHA256:String
    }
    private struct Gate: Decodable {
        let embeddingCosineStrictlyGreaterThan:Float, PNGNormalizedTensorMaxAbs:Float
        let JPEGNormalizedTensorMaxAbs:Float, JPEGNormalizedTensorMeanAbs:Float
    }
    private struct Lock: Decodable { let sourceLockSHA256:String; let numericalGate:Gate; let rows:[Reference] }
    private struct Prototype: Decodable { let group:String, label:String; let vector:[Float] }
    private struct Catalog: Decodable { let dimension:Int; let entries:[Prototype] }

    @MainActor func testParityFP16GPU() throws { try parity("FP16",.cpuAndGPU) }
    @MainActor func testParityFP16CPU() throws { try parity("FP16",.cpuOnly) }
    @MainActor func testParityMixedGPU() throws { try parity("INT8MixedDiagnostic",.cpuAndGPU) }
    @MainActor func testParityMixedCPU() throws { try parity("INT8MixedDiagnostic",.cpuOnly) }

    @MainActor func testFullImportFashionV3() async throws { try await full("FashionCLIP-v3") }
    @MainActor func testFullImportMarqoFP16() async throws { try await full("FP16") }
    @MainActor func testFullImportMarqoMixed() async throws { try await full("INT8MixedDiagnostic") }
    @MainActor func testSustainedFashionV3() async throws { try await full("FashionCLIP-v3", sustainedSeconds:90) }
    @MainActor func testSustainedMarqoFP16() async throws { try await full("FP16", sustainedSeconds:90) }
    @MainActor func testSustainedMarqoMixed() async throws { try await full("INT8MixedDiagnostic", sustainedSeconds:90) }

    @MainActor func testPreparedDisplayP3Colorants() throws {
        let w=33,h=27
        let rgba:[UInt8]=(0..<(w*h)).flatMap{i in
            [UInt8((i*3)%256),UInt8((i*7)%256),UInt8((i*23)%256),UInt8(255)]
        }
        let url=FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:url) }
        func encode(_ name:CFString,_ filename:String) throws -> URL {
            let space=try XCTUnwrap(CGColorSpace(name:name))
            let provider=try XCTUnwrap(CGDataProvider(data:Data(rgba) as CFData))
            let image=try XCTUnwrap(CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                space:space,bitmapInfo:CGBitmapInfo(rawValue:CGBitmapInfo.byteOrder32Big.rawValue|CGImageAlphaInfo.noneSkipLast.rawValue),
                provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent))
            let file=url.appending(path:filename)
            let dest=try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL,UTType.jpeg.identifier as CFString,1,nil))
            CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return file
        }
        let p3=try encode(CGColorSpace.displayP3,"tagged-p3.jpg")
        let rgb=try encode(CGColorSpace.sRGB,"tagged-srgb.jpg")
        XCTAssertThrowsError(try MarqoNativePreprocessor.input(at:p3))
        let actual=try MarqoNativePreprocessor.input(at:p3,layout:.preparedOpaqueJPEG)
        let expected=try MarqoNativePreprocessor.input(at:rgb)
        let a=actual.withUnsafeBufferPointer(ofType:Float.self){Array($0)}
        let e=expected.withUnsafeBufferPointer(ofType:Float.self){Array($0)}
        let diff=Self.deltas(a,e)
        XCTAssertEqual(diff.max,0,accuracy:0.000001,
                       "Prepared Display P3 must retain identical encoded RGB numbers")
        try attach(["shape":[1,3,224,224],"maxAbs":diff.max,"meanAbs":diff.mean],
                   name:"marqo-phase2-prepared-p3-layout")
    }

    @MainActor private func parity(_ flavor:String,_ compute: MLComputeUnits) throws {
        let dir = try directory("MarqoPhase2")
        let lockData=try Data(contentsOf:dir.appending(path:"lock.json"))
        let lock=try JSONDecoder().decode(Lock.self,from:lockData)
        let gate=lock.numericalGate
        XCTAssertEqual(gate.embeddingCosineStrictlyGreaterThan,0.999)
        XCTAssertEqual(lock.rows.count,56)
        XCTAssertEqual(Set(lock.rows.map(\.id)).count,56)
        XCTAssertEqual(Self.sha(try Data(contentsOf:dir.appending(path:"source-lock.json"))),lock.sourceLockSHA256)
        let start=ContinuousClock.now
        let model=try candidate(flavor,compute)
        let loadMs=Self.ms(start)
        var rows:[[String:Any]]=[]
        var violations:[String]=[]
        for r in lock.rows {
            try autoreleasepool {
                let photo=dir.appending(path:r.image)
                let canonical=try Data(contentsOf:dir.appending(path:r.inputFile))
                let reference=try Data(contentsOf:dir.appending(path:r.referenceFile))
                XCTAssertEqual(Self.sha(try Data(contentsOf:photo)),r.sourceSHA256,r.id)
                XCTAssertEqual(Self.sha(canonical),r.tensorSHA256,r.id)
                XCTAssertEqual(Self.sha(reference),r.embeddingSHA256,r.id)
                let target=try Self.literalArray(canonical,count:3*224*224)
                let ref=try Self.literalArray(reference,count:768)
                let t=ContinuousClock.now
                let pixels=try MarqoNativePreprocessor.input(at:photo)
                let preMs=Self.ms(t)
                let observed=pixels.withUnsafeBufferPointer(ofType:Float.self){Array($0)}
                let deltas=Self.deltas(observed,target)
                let tensorPassed=r.decodeKind=="png" ? deltas.max<=gate.PNGNormalizedTensorMaxAbs :
                    deltas.max<=gate.JPEGNormalizedTensorMaxAbs && deltas.mean<=gate.JPEGNormalizedTensorMeanAbs
                // Isolate compute parity (exact reference pixels) from native decode
                // propagation. Both branches retain the same frozen cosine gate.
                let a=ContinuousClock.now
                let exact=try Self.predict(model,Self.literalTensor(canonical))
                let exactMs=Self.ms(a)
                let b=ContinuousClock.now
                let native=try Self.predict(model,pixels)
                let nativeMs=Self.ms(b)
                let exactCos=Self.cosine(exact,ref), nativeCos=Self.cosine(native,ref)
                if !tensorPassed || !(exactCos>gate.embeddingCosineStrictlyGreaterThan) || !(nativeCos>gate.embeddingCosineStrictlyGreaterThan) {
                    violations.append(r.id)
                }
                rows.append(["id":r.id,"format":r.decodeKind,"sourceSHA256":r.sourceSHA256,
                    "tensorByteExact":observed==target,"tensorGatePassed":tensorPassed,"tensorMaxAbs":deltas.max,"tensorMeanAbs":deltas.mean,
                    "exactInputCosine":exactCos,"nativeInputCosine":nativeCos,"exactInputEmbeddingMaxAbs":Self.deltas(exact,ref).max,
                    "nativeInputEmbeddingMaxAbs":Self.deltas(native,ref).max,"nativePreprocessMs":preMs,
                    "exactInputPredictionMs":exactMs,"nativeInputPredictionMs":nativeMs])
            }
        }
        try attach(["mode":"frozen generated parity (not quality)","flavor":flavor,"computeRequest":compute.rawValue,
                    "lockSHA256":Self.sha(lockData),"loadMs":loadMs,"rows":rows,"violations":violations,
                    "lifetimePeakRSSBytes":Self.peakRSS(),"lastFootprintBytes":Self.footprint()],
                   name:"marqo-phase2-parity-\(flavor)-\(compute.rawValue)")
        // Export evidence before failing; a single outlier is not waivable.
        XCTAssertTrue(violations.isEmpty, "Frozen per-input parity failed on \(violations)")
    }

    @MainActor private func full(_ flavor:String, sustainedSeconds:Double?=nil) async throws {
        let fixtures=try directory("MatrixFixtures")
        let hashes=try JSONDecoder().decode([String:String].self,from:Data(contentsOf:fixtures.appending(path:"hashes.json")))
        XCTAssertEqual(hashes.count,27)
        let photos=hashes.keys.sorted().map{fixtures.appending(path:$0)}
        for url in photos { XCTAssertEqual(Self.sha(try Data(contentsOf:url)),hashes[url.lastPathComponent]) }
        let isBase=flavor=="FashionCLIP-v3"
        let model:MLModel?
        let provider:FashionCLIPProvider?
        let catalog:Catalog?
        let check=ProcessInfo.processInfo.thermalState
        guard check != .serious && check != .critical else {
            try attach(["flavor":flavor,"rows":[],"thermalAtStart":check.rawValue,"thermalAtEnd":check.rawValue,
                        "rowsBeforeThermalStop":true,"reason":"Serious at preflight; model not loaded"],
                       name:"marqo-phase2-\(sustainedSeconds == nil ? "full" : "sustained")-\(flavor)")
            throw XCTSkip("Device thermal guard at preflight")
        }
        let loadStart=ContinuousClock.now
        var modelInitializationMs:Double?
        if isBase {
            provider=FashionCLIPProvider(enabled:true,modelURL:try resource("FashionCLIP",ext:"mlmodelc"),
                    prototypeURL:try resource("FashionCLIP-prototypes-v3",ext:"json"),expectedPrototypeVersion:3)
            catalog=nil; model=nil
        } else {
            provider=nil
            model=try candidate(flavor,.cpuAndGPU)
            modelInitializationMs=Self.ms(loadStart)
            let cat=try JSONDecoder().decode(Catalog.self,from:Data(contentsOf:try resource("MarqoFashionSigLIP-prototypes",ext:"json")))
            XCTAssertEqual(cat.dimension,768)
            XCTAssertEqual(cat.entries.count,67)
            XCTAssertEqual(Set(cat.entries.map { "\($0.group)/\($0.label)" }).count,67)
            XCTAssertTrue(cat.entries.allSatisfy{ $0.vector.count==768 && $0.vector.allSatisfy(\.isFinite) && abs(vDSP.dot($0.vector,$0.vector)-1)<0.01 })
            catalog=cat
        }
        let tmp = FileManager.default.temporaryDirectory.appending(path:"marqo-phase2-\(UUID().uuidString)",directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:tmp) }
        let canonicalURL=tmp.appending(path:"canonical.jpg")
        let started=ContinuousClock.now
        let initialThermal=ProcessInfo.processInfo.thermalState
        var rows:[[String:Any]]=[]
        var sampledPeak:UInt64=0
        var sequence=0
        var stoppedForThermal=false
        repeat {
            try Task.checkCancellation()
            let url=photos[sequence % photos.count]
            let id=url.deletingPathExtension().lastPathComponent
            let rowStart=ContinuousClock.now
            let prep=try autoreleasepool { try GarmentImages.prepare(at:url) }
            XCTAssertEqual(prep.sourceBytes.map(Self.sha), hashes[url.lastPathComponent], id)
            // App providers observe normalized originals, not cutouts. Both
            // model arms get identical bytes by calling the same preparation.
            try prep.original.write(to:canonicalURL)
            let prepareMs=Self.ms(rowStart)
            let canonicalSHA=Self.sha(prep.original)
            let inferenceStart=ContinuousClock.now
            let vector:[Float], ranked:[SemanticPrototypeScore]
            var nativePreprocessingMs:Double?
            var encoderMs:Double?
            if let provider {
                let rawObservation=await provider.observe(at:canonicalURL)
                let obs=try XCTUnwrap(rawObservation)
                vector=obs.vector; ranked=obs.scores
            } else {
                let pack=try autoreleasepool { () throws -> ([Float],[SemanticPrototypeScore],Double,Double) in
                    let input=try MarqoNativePreprocessor.input(at:canonicalURL,layout:.preparedOpaqueJPEG)
                    let preMs=Self.ms(inferenceStart)
                    let begin=ContinuousClock.now
                    let values=try Self.predict(try XCTUnwrap(model),input)
                    let encMs=Self.ms(begin)
                    let scores=try XCTUnwrap(catalog).entries.map {
                        SemanticPrototypeScore(group:$0.group,label:$0.label,score:Double(vDSP.dot(values,$0.vector)))
                    }
                    return (values,scores,preMs,encMs)
                }
                vector=pack.0; ranked=pack.1; nativePreprocessingMs=pack.2; encoderMs=pack.3
            }
            let recognitionMs=Self.ms(inferenceStart)
            let decision=ContinuousClock.now
            let assessment=GarmentPhotoAssessment(evidence:.init(photoRevision:UUID(),digest:canonicalSHA,vector:isBase ? vector:nil),
                scores:ranked,palette:prep.palette,paletteEstimated:prep.paletteEstimated,correctionPredictions:false)
            func candidates(_ field:GarmentAttribute,_ category:GarmentCategory?=nil) -> [SemanticPrototypeScore] {
                assessment.ranking(field,category:category,allowCorrection:false)
            }
            func labelScores(_ scores:[SemanticPrototypeScore]) -> [[String:Any]] {
                scores.map { ["label":$0.label,"score":$0.score] }
            }
            let cat=candidates(.category)
            let rawCategory=cat.first.flatMap{ GarmentCategory(rawValue:$0.label) }
            let rawSub=rawCategory.map{ candidates(.subtype,$0) } ?? []
            let acceptedCategory=isBase ? assessment.categoryProposal?.value : nil
            let acceptedCategoryEnum=acceptedCategory.flatMap{GarmentCategory(rawValue:$0)}
            let acceptedSubtype=isBase ? acceptedCategoryEnum.flatMap{assessment.metadata(for:$0,confirmedSubtype:nil)[.subtype]?.value} : nil
            let byCategoryRaw=Dictionary(uniqueKeysWithValues:cat.map{cat in
                let scoped=GarmentCategory(rawValue:cat.label).map{candidates(.subtype,$0)} ?? []
                return (cat.label,labelScores(scoped))
            })
            // Explicit tested color policy for every arm; no runtime flag,
            // no color semantic hint and no overwrite of confirmed attributes.
            let color=FashionColor.photoColors(from:prep.palette,estimated:prep.paletteEstimated,policy:.separated)
            let thermal=ProcessInfo.processInfo.thermalState
            let current=Self.footprint()
            sampledPeak=max(sampledPeak,current)
            var row:[String:Any]=["id":id,"originalSHA256":hashes[url.lastPathComponent]!,
                "canonicalInputSHA256":canonicalSHA,"sequence":sequence,"prepareMs":prepareMs,
                "recognitionAndRankingMs":recognitionMs,"decisionMs":Self.ms(decision),
                "endToProposalMs":Self.ms(rowStart),"elapsedMs":Self.ms(started),"thermal":thermal.rawValue,
                "footprintBytes":current,"categoryRanks":labelScores(cat),
                "subtypeRanksByCategory":byCategoryRaw,"rawCategory":rawCategory?.rawValue ?? "",
                "rawEligibleSubtype":rawSub.first?.label ?? "","acceptedCategory":acceptedCategory ?? "",
                "acceptedSubtype":acceptedSubtype ?? "","acceptanceScope":isBase ? "existing-v3-policy" : "uncalibrated-fail-closed",
                "proposedPrimaryColor":color?.primary.rawValue ?? "",
                "proposedSecondaryColors":color?.secondary.map(\.rawValue).sorted() ?? [],"paletteEstimated":prep.paletteEstimated]
            if let nativePreprocessingMs { row["nativePreprocessMs"]=nativePreprocessingMs }
            if let encoderMs { row["encoderMs"]=encoderMs }
            rows.append(row)
            sequence += 1
            if thermal == .serious || thermal == .critical { stoppedForThermal=true; break }
            // Two workloads: fixed 27 originals (recognition/coverage), or
            // continuous no-idle repetitions capped at 90s/1200 iterations.
        } while sustainedSeconds.map({ Self.ms(started) < $0*1000 && sequence < 1200 }) ?? (sequence < 27)
        if let provider { await provider.unload() }
        var report:[String:Any]=["flavor":flavor,"rows":rows,
            "workload":sustainedSeconds == nil ? "27 sealed originals, full photo-to-proposal" : "continuous cyclic photo-to-proposal, no saves",
            "requestedSustainSeconds":sustainedSeconds ?? 0,"sustainedElapsedMs":Self.ms(started),
            "thermalAtStart":initialThermal.rawValue,"thermalAtEnd":ProcessInfo.processInfo.thermalState.rawValue,
            "rowsBeforeThermalStop":stoppedForThermal,"sampledPeakFootprintBytes":sampledPeak,"lifetimePeakRSSBytes":Self.peakRSS(),
            "policy":"same canonical originals and label eligibility; v3 existing acceptance, Marqo uncalibrated abstains all",
            "colorPolicy":"production component called explicitly with separated for all arms",
            "timingScope":"prepare + write canonical JPEG + preprocess + predict + category/subtype rank + proposals; excludes UI, disk save, and receipt"]
        if let modelInitializationMs { report["explicitModelInitializationMs"]=modelInitializationMs }
        if isBase { report["v3InitializationScope"]="provider lazy initialization included in first recognition; not isolated" }
        try attach(report,name:"marqo-phase2-\(sustainedSeconds == nil ? "full" : "sustained")-\(flavor)")
        if sustainedSeconds == nil { XCTAssertEqual(rows.count,27) }
    }

    private func candidate(_ flavor:String,_ compute:MLComputeUnits) throws -> MLModel {
        let config=MLModelConfiguration(); config.computeUnits=compute
        let model=try MLModel(contentsOf:try resource("MarqoFashionSigLIP-\(flavor)",ext:"mlmodelc"),configuration:config)
        let input=model.modelDescription.inputDescriptionsByName["pixel_values"]?.multiArrayConstraint
        let output=model.modelDescription.outputDescriptionsByName["embedding"]?.multiArrayConstraint
        XCTAssertEqual(input?.shape.map(\.intValue),[1,3,224,224])
        XCTAssertEqual(input?.dataType,.float32)
        XCTAssertEqual(output?.shape.map(\.intValue),[1,768])
        XCTAssertEqual(output?.dataType,.float32)
        return model
    }

    private func resource(_ name:String,ext:String)throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource:name,withExtension:ext) ?? Bundle(for:Self.self).url(forResource:name,withExtension:ext))
    }

    private func directory(_ name:String)throws -> URL {
        for bundle in [Bundle(for:Self.self),Bundle.main] {
            if let dir=bundle.resourceURL?.appending(path:name), FileManager.default.fileExists(atPath:dir.path) { return dir }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    private func attach(_ payload:[String:Any],name:String)throws {
        let a=XCTAttachment(data:try JSONSerialization.data(withJSONObject:payload,options:[.sortedKeys]),uniformTypeIdentifier:"public.json")
        a.name=name; a.lifetime = .keepAlways; add(a)
    }

    private static func predict(_ model:MLModel,_ x:MLMultiArray)throws -> [Float] {
        let input=try MLDictionaryFeatureProvider(dictionary:["pixel_values":MLFeatureValue(multiArray:x)])
        let output=try model.prediction(from:input)
        let feature=try XCTUnwrap(output.featureValue(for:"embedding")?.multiArrayValue)
        let v=(0..<feature.count).map{feature[$0].floatValue}
        guard v.count==768, v.allSatisfy(\.isFinite), abs(vDSP.dot(v,v)-1)<0.03 else { throw CocoaError(.fileReadCorruptFile) }
        return v
    }

    private static func literalTensor(_ bytes:Data)throws -> MLMultiArray {
        guard bytes.count==3*224*224*4 else { throw CocoaError(.fileReadCorruptFile) }
        let answer=try MLMultiArray(shape:[1,3,224,224],dataType:.float32)
        _=bytes.copyBytes(to:UnsafeMutableRawBufferPointer(start:answer.dataPointer,count:bytes.count))
        return answer
    }

    private static func literalArray(_ bytes:Data,count:Int)throws -> [Float] {
        guard bytes.count==count*4 else { throw CocoaError(.fileReadCorruptFile) }
        return bytes.withUnsafeBytes { p in (0..<count).map { Float(bitPattern:UInt32(littleEndian:p.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self))) } }
    }

    private static func cosine(_ a:[Float],_ b:[Float]) -> Float { vDSP.dot(a,b)/sqrt(vDSP.dot(a,a)*vDSP.dot(b,b)) }
    private static func deltas(_ a:[Float],_ b:[Float]) -> (max:Float,mean:Float) {
        let d=zip(a,b).map{abs($0-$1)}
        return (d.max() ?? 0,d.reduce(0,+)/Float(d.count))
    }
    private static func sha(_ bytes:Data) -> String { GarmentVisualEvidence.fingerprint(bytes) }
    private static func ms(_ t:ContinuousClock.Instant) -> Double {
        let elapsed=t.duration(to:.now).components
        return Double(elapsed.seconds)*1000+Double(elapsed.attoseconds)/1e15
    }
    private static func peakRSS() -> Int64 {
        var usage=rusage()
        return getrusage(RUSAGE_SELF,&usage)==0 ? Int64(usage.ru_maxrss) : -1
    }
    private static func footprint() -> UInt64 {
        var value=task_vm_info_data_t()
        var count=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r=withUnsafeMutablePointer(to:&value) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)) { task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count) }
        }
        return r==KERN_SUCCESS ? value.phys_footprint : 0
    }
}
#endif

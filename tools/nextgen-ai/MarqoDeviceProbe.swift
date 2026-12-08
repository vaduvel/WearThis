#if PFIE_EVALUATION
import XCTest
import CoreML
import Accelerate
import Darwin

// The canonical Python/PIL transform supplies private serialized little-endian inputs;
// prediction timing does not include that host transform.
final class NextGenMarqoDeviceProbe: XCTestCase {
    private struct Prototype: Decodable { let group: String; let label: String; let vector: [Float] }
    private struct Catalog: Decodable { let dimension: Int; let entries: [Prototype] }

    private struct Entry: Decodable { let id: String; let inputSHA256: String; let tensorSHA256: String }
    private struct Reference: Decodable { let pixelRGB: [Int]; let expectedEmbedding: [Float] }
    private struct Contract: Decodable { let syntheticFixture: Reference }

    @MainActor func testDeviceEncoders() throws {
        let bundle = try XCTUnwrap(Bundle.main.resourceURL)
        let fixtures = try XCTUnwrap(Bundle(for:Self.self).resourceURL).appending(path:"MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self,from:Data(contentsOf:fixtures.appending(path:"hashes.json")))
        let modelCatalog = try JSONDecoder().decode(Catalog.self,from:Data(contentsOf:bundle.appending(path:"MarqoFashionSigLIP-prototypes.json")))
        XCTAssertEqual(modelCatalog.dimension,768)
        XCTAssertEqual(modelCatalog.entries.count,67)
        let tensors = bundle.appending(path:"MarqoTensors")
        let entries = try JSONDecoder().decode([Entry].self,from:Data(contentsOf:tensors.appending(path:"tensor-manifest.json")))
        let tensorHashes = Dictionary(uniqueKeysWithValues:entries.map { ($0.id,$0) })
        XCTAssertEqual(entries.count,27)
        let reference = try JSONDecoder().decode(Contract.self,from:Data(contentsOf:bundle.appending(path:"MarqoFashionSigLIP-contract.json"))).syntheticFixture
        XCTAssertEqual(reference.pixelRGB.count,3)
        XCTAssertEqual(reference.expectedEmbedding.count,768)
        let cfg = MLModelConfiguration(); cfg.computeUnits = .all
        var rows: [[String:Any]] = []
        var controls: [[String:Any]] = []
        let thermo = ProcessInfo.processInfo.thermalState.rawValue
        for flavor in ["FP16","INT8Weights"] {
            let modelPath = bundle.appending(path:"MarqoFashionSigLIP-\(flavor).mlmodelc")
            guard FileManager.default.fileExists(atPath:modelPath.path) else { continue }
            let start = ContinuousClock.now
            let model = try MLModel(contentsOf:modelPath,configuration:cfg)
            let loadMS = Self.ms(start)
            XCTAssertEqual(model.modelDescription.inputDescriptionsByName["pixel_values"]?.multiArrayConstraint?.shape.map(\.intValue),[1,3,224,224])
            XCTAssertEqual(model.modelDescription.outputDescriptionsByName["embedding"]?.multiArrayConstraint?.shape.map(\.intValue),[1,768])
            for name in hashes.keys.sorted() {
                let id = URL(filePath:name).deletingPathExtension().lastPathComponent
                let original = try Data(contentsOf:fixtures.appending(path:name))
                XCTAssertEqual(GarmentVisualEvidence.fingerprint(original),hashes[name])
                let untensorStart = ContinuousClock.now
                let data = try Data(contentsOf:tensors.appending(path:"\(id).f32"))
                let entry = try XCTUnwrap(tensorHashes[id])
                XCTAssertEqual(entry.inputSHA256,hashes[name])
                XCTAssertEqual(GarmentVisualEvidence.fingerprint(data),entry.tensorSHA256)
                let tensor = try Self.tensor(data)
                let untensorMS = Self.ms(untensorStart)
                let predict = ContinuousClock.now
                let fp = try MLDictionaryFeatureProvider(dictionary:["pixel_values":MLFeatureValue(multiArray:tensor)])
                let feature = try XCTUnwrap(try model.prediction(from:fp).featureValue(for:"embedding")?.multiArrayValue)
                let predictionMS = Self.ms(predict)
                XCTAssertEqual(feature.count,768)
                let classify = ContinuousClock.now
                let vector = (0..<feature.count).map { feature[$0].floatValue }
                let norm = sqrt(vDSP.dot(vector,vector))
                XCTAssertEqual(norm,1,accuracy:0.015)
                let ranked = modelCatalog.entries.compactMap { p -> SemanticPrototypeScore? in
                    guard p.vector.count == 768 else { return nil }
                    return .init(group:p.group,label:p.label,score:Double(vDSP.dot(vector,p.vector)))
                }
                func scores(_ field: GarmentAttribute, _ category: GarmentCategory?) -> [SemanticPrototypeScore] {
                    ranked.filter { $0.group == field.rawValue && $0.score.isFinite &&
                        GarmentCorrectionEngine.isValid($0.label,for:field,category:category) }
                    .sorted { $0.score == $1.score ? $0.label < $1.label : $0.score > $1.score }
                }
                func export(_ xs:[SemanticPrototypeScore]) -> [[String:Any]] {
                    xs.prefix(3).map { ["label":$0.label,"score":$0.score] }
                }
                let cat = scores(.category,nil)
                let sub = cat.first.flatMap { GarmentCategory(rawValue:$0.label) }.map { scores(.subtype,$0) } ?? []
                let row: [String:Any] = ["id":id,"flavor":flavor,"loadMs":loadMS,"tensorLoadMs":untensorMS,"predictionMs":predictionMS,
                    "classifyMs":Self.ms(classify),"categoryTop1":cat.first?.label ?? "","subtypeTop1GivenPredictedCategory":sub.first?.label ?? "",
                    "categoryScores":export(cat),"subtypeScores":export(sub),"embeddingNorm":norm,
                    "thermal":ProcessInfo.processInfo.thermalState.rawValue]
                rows.append(row)
            }
            // Run reference after timed corpus: we do not prime the first prediction.
            let synthetic = try MLMultiArray(shape:[1,3,224,224],dataType:.float32)
            let plane = 224*224
            let sp = synthetic.dataPointer.bindMemory(to:Float.self,capacity:3*plane)
            for c in 0..<3 { for i in 0..<plane { sp[c*plane+i] = (Float(reference.pixelRGB[c])/255-0.5)/0.5 } }
            let feature = try MLDictionaryFeatureProvider(dictionary:["pixel_values":MLFeatureValue(multiArray:synthetic)])
            let values = try XCTUnwrap(try model.prediction(from:feature).featureValue(for:"embedding")?.multiArrayValue)
            let vec = (0..<values.count).map{values[$0].floatValue}
            let ref = reference.expectedEmbedding
            let cosine = vDSP.dot(vec,ref) / sqrt(vDSP.dot(vec,vec)*vDSP.dot(ref,ref))
            let maxAbs = zip(vec,ref).map{abs($0-$1)}.max() ?? .infinity
            if flavor=="FP16" { XCTAssertGreaterThan(cosine,0.999) }
            controls.append(["flavor":flavor,"syntheticReferenceCosine":cosine,"syntheticReferenceMaxAbs":maxAbs,"processHighWaterRSSBytes":Self.peakRSS()])
        }
        XCTAssertFalse(rows.isEmpty)
        let data = try JSONSerialization.data(withJSONObject:["thermalStart":thermo,"thermalEnd":ProcessInfo.processInfo.thermalState.rawValue,"rows":rows,"controls":controls],options:[.prettyPrinted,.sortedKeys])
        let a = XCTAttachment(data:data,uniformTypeIdentifier:"public.json")
        a.name = "marqo-device"; a.lifetime = .keepAlways; add(a)
    }

    /// Diagnostic compute settings on the exact same synthetic reference.
    @MainActor func testDeviceComputeReferenceDiagnostic() throws {
        let bundle = try XCTUnwrap(Bundle.main.resourceURL)
        let ref = try JSONDecoder().decode(Contract.self,from:Data(contentsOf:bundle.appending(path:"MarqoFashionSigLIP-contract.json"))).syntheticFixture
        let input = try MLMultiArray(shape:[1,3,224,224],dataType:.float32)
        let plane = 224*224
        let ptr = input.dataPointer.bindMemory(to:Float.self,capacity:3*plane)
        guard ref.pixelRGB.count==3,ref.expectedEmbedding.count==768 else { throw CocoaError(.fileReadCorruptFile) }
        for c in 0..<3 { for i in 0..<plane { ptr[c*plane+i] = (Float(ref.pixelRGB[c])/255-0.5)/0.5 } }
        let feature = try MLDictionaryFeatureProvider(dictionary:["pixel_values":MLFeatureValue(multiArray:input)])
        let modelURL = bundle.appending(path:"MarqoFashionSigLIP-FP16.mlmodelc")
        var rows: [[String:Any]] = []
        let configs: [(String,MLComputeUnits)] = [("CPU_ONLY",.cpuOnly),("CPU_AND_GPU",.cpuAndGPU)]
        for (name,unit) in configs {
            try autoreleasepool {
                let cfg=MLModelConfiguration(); cfg.computeUnits=unit
                let t=ContinuousClock.now
                let model=try MLModel(contentsOf:modelURL,configuration:cfg)
                let load=Self.ms(t)
                let p=ContinuousClock.now
                let tensor=try XCTUnwrap(try model.prediction(from:feature).featureValue(for:"embedding")?.multiArrayValue)
                let predict=Self.ms(p)
                XCTAssertEqual(tensor.count,768)
                let vec=(0..<tensor.count).map{tensor[$0].floatValue}
                let reference=ref.expectedEmbedding
                let cosine=vDSP.dot(vec,reference)/sqrt(vDSP.dot(vec,vec)*vDSP.dot(reference,reference))
                rows.append(["computeRequest":name,"cosine":cosine,"meetsSameGate":cosine>0.999,
                             "modelLoadMs":load,"firstPredictMs":predict])
            }
        }
        let data=try JSONSerialization.data(withJSONObject:["controls":rows],options:[.prettyPrinted,.sortedKeys])
        let a=XCTAttachment(data:data,uniformTypeIdentifier:"public.json")
        a.name="marqo-compute-reference-diagnostic"; a.lifetime = .keepAlways; add(a)
    }

    fileprivate static func tensor(_ data:Data) throws -> MLMultiArray {
        let shape: [NSNumber] = [1,3,224,224]
        let required = shape.reduce(1) { $0 * $1.intValue } * MemoryLayout<Float>.size
        guard data.count == required else { throw CocoaError(.fileReadCorruptFile) }
        let result = try MLMultiArray(shape:shape,dataType:.float32)
        _ = data.copyBytes(to:UnsafeMutableRawBufferPointer(start:result.dataPointer,count:required))
        return result
    }
    private static func peakRSS() -> Int64 {
        var usage = rusage()
        return getrusage(RUSAGE_SELF,&usage)==0 ? Int64(usage.ru_maxrss) : -1
    }
    private static func ms(_ clock: ContinuousClock.Instant) -> Double {
        let dt = clock.duration(to: .now).components
        return Double(dt.seconds) * 1000 + Double(dt.attoseconds) / 1e15
    }
}
#endif

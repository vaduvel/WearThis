// Included in the scratch XCTest target by the host-only staging procedure.
#if PFIE_EVALUATION
import XCTest
import CoreML
import CoreImage
import Vision
import ImageIO
import UIKit
import Darwin

final class NextGenFashionVisionDeviceProbe: XCTestCase {
    @MainActor func testFashionCLIPAndVision() async throws {
        let options: XCTAttachment.Lifetime = .keepAlways
        XCTAssertEqual(Bundle.main.bundleIdentifier, "ro.wearthis.ios.lab")
        XCTAssertTrue(FashionCLIPInput.isLabBuild)
        let resources = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appending(path: "MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self, from: Data(contentsOf: resources.appending(path: "hashes.json")))
        XCTAssertEqual(hashes.count, 27)
        let names = hashes.keys.sorted()
        for name in names {
            XCTAssertTrue(name.range(of: "^WT[0-9]{3}\\.[a-zA-Z0-9]+$", options: .regularExpression) != nil)
            let data = try Data(contentsOf: resources.appending(path: name))
            XCTAssertEqual(GarmentVisualEvidence.fingerprint(data), hashes[name])
        }
        let modelURL = try XCTUnwrap(Bundle.main.url(forResource: "FashionCLIP", withExtension: "mlmodelc"))
        let controls = ProcessInfo.processInfo.thermalState.rawValue
        var rows: [[String:Any]] = []
        var controlsByVersion: [[String: Any]] = []
        for version in [2,3] {
            let prototype = try XCTUnwrap(Bundle.main.url(forResource: "FashionCLIP-prototypes-v\(version)", withExtension: "json"))
            let model = FashionCLIPProvider(enabled: true, modelURL: modelURL, prototypeURL: prototype, expectedPrototypeVersion: version)
            let context = GarmentImportContext(analyzer: .init(provider: model))
            let started = ContinuousClock.now
            let controlFile = try XCTUnwrap(names.first { $0.hasPrefix("WT005.") })
            let warmup = await model.observe(at: resources.appending(path: controlFile))
            let cold = Self.ms(started)
            XCTAssertEqual(warmup?.vector.count, 512)
            controlsByVersion.append(["version":version,"firstObserveMs":cold,"prototypeSHA256":GarmentVisualEvidence.fingerprint(try Data(contentsOf: prototype))])
            for name in names {
                try Task.checkCancellation()
                let url = resources.appending(path: name)
                let id = url.deletingPathExtension().lastPathComponent
                let batch = GarmentImportBatch(requiresDuplicateReview: true)
                let start = ContinuousClock.now
                await batch.add([GarmentImportSource { try await Task.detached { try GarmentImages.prepare(at: url) }.value }], context: context)
                let e2e = Self.ms(start)
                let entry = try XCTUnwrap(batch.entries.first)
                let photo = try XCTUnwrap(entry.photo)
                let assessment = try XCTUnwrap(entry.draft.assessment)
                XCTAssertEqual(assessment.evidence.vector?.count, 512, "\(version) \(id)")
                let category = assessment.categoryProposal?.value ?? ""
                func top(_ field: GarmentAttribute, category: GarmentCategory? = nil) -> [[String:Any]] {
                    assessment.ranking(field, category: category, allowCorrection: false).prefix(3).map { ["label":$0.label,"score":$0.score] }
                }
                let rawCategory = top(.category).first?["label"] as? String ?? ""
                let rawSubtype = subtypeTop(rawCategory,top).first?["label"] as? String ?? ""
                let row: [String:Any] = ["rawSubtypeTop1":rawSubtype, "version":version,"id":id,"sha256":hashes[name]!,
                    "category":category,"subtype":entry.draft.suggestions[.subtype]?.value ?? "",
                    "primary":entry.draft.suggestions[.color]?.value ?? "",
                    "secondary":entry.draft.suggestions[.secondaryColors]?.value ?? "",
                    "pattern":entry.draft.suggestions[.pattern]?.value ?? "",
                    "formality":entry.draft.suggestions[.formality]?.value ?? "",
                    "categoryScores":top(.category),
                    "subtypeScores":subtypeTop(category, top),
                    "warmEndToEndMs":e2e, "residentHighWaterBytes":Self.peakRSS(), "footprintBytes":Self.footprint(),
                    "cutout":photo.cutout != nil,"cutoutNeedsReview":photo.cutoutNeedsReview,
                    "thermal": ProcessInfo.processInfo.thermalState.rawValue]
                if version == 3, let file = photo.cutout?.full {
                    let att = try XCTAttachment(contentsOfFile: file, uniformTypeIdentifier: "public.png")
                    att.name = "vision-app-cutout-\(id)"; att.lifetime = options; add(att)
                }
                batch.discard()
                rows.append(row)
            }
            await model.unload()
        }
        let cfg = MLModelConfiguration(); cfg.computeUnits = .all
        let start = ContinuousClock.now
        let standaloneModel = try MLModel(contentsOf: modelURL, configuration: cfg)
        let load = Self.ms(start)
        var modelRows: [[String:Any]] = [], vision: [[String:Any]] = []
        for name in names {
            let url = resources.appending(path: name)
            let id = url.deletingPathExtension().lastPathComponent
            let prep = ContinuousClock.now
            let input = try FashionCLIPInput.tensor(from: url)
            let prepMs = Self.ms(prep)
            let inference = ContinuousClock.now
            let output = try FashionCLIPInput.embedding(input: input, model: standaloneModel)
            let inferMs = Self.ms(inference)
            XCTAssertEqual(output.count, 512)
            modelRows.append(["id":id,"preprocessMs":prepMs,"inferenceMs":inferMs])
            vision.append(try visionRow(url, id: id))
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "rows":rows,"vision":vision,"recognitionUniqueEncoderRuns":modelRows,"recognitionModelLoadMs":load,
            "controlsByVersion":controlsByVersion,"thermalStart":controls,"thermalEnd":ProcessInfo.processInfo.thermalState.rawValue,
            "operatingSystem":ProcessInfo.processInfo.operatingSystemVersionString,"memoryHighWaterBytes":Self.peakRSS()
        ], options:[.prettyPrinted,.sortedKeys])
        let a = XCTAttachment(data:data,uniformTypeIdentifier:"public.json")
        a.name = "fashion-vision-device-results"; a.lifetime = options; add(a)
    }

    private func subtypeTop(_ category: String,
                               _ top: (GarmentAttribute, GarmentCategory?) -> [[String:Any]]) -> [[String:Any]] {
        guard let value = GarmentCategory(rawValue:category) else { return [] }
        return top(.subtype,value)
    }

    private func visionRow(_ url: URL,id:String) throws -> [String:Any] {
        let started = ContinuousClock.now
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary))
        let image = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:1280
        ] as CFDictionary))
        let decode = Self.ms(started)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage:image)
        let inference = ContinuousClock.now
        try handler.perform([request])
        let inferMs = Self.ms(inference)
        let observation = request.results?.first
        let instances = observation?.allInstances ?? IndexSet()
        var row: [String:Any] = ["id":id,"decodeMs":decode,"inferenceMs":inferMs,"instances":instances.count,"input":[image.width,image.height]]
        if let observation, !instances.isEmpty {
            let mask = try observation.generateScaledMaskForImage(forInstances:instances,from:handler)
            row["mask"] = [CVPixelBufferGetWidth(mask),CVPixelBufferGetHeight(mask)]
            if ["WT005","WT016","WT018","WT019","WT021","WT022","WT023"].contains(id) {
                let frame = CIImage(cvPixelBuffer:mask)
                if let gray = CIContext(options:[.useSoftwareRenderer:true]).createCGImage(frame,from:frame.extent),
                   let data = UIImage(cgImage:gray).pngData() {
                    let att = XCTAttachment(data:data,uniformTypeIdentifier:"public.png")
                    att.name = "vision-unattended-full-mask-\(id)"; att.lifetime = .keepAlways; add(att)
                }
            }
        }
        row["decodeInferenceAndMaskMs"] = Self.ms(started)
        return row
    }

    private static func ms(_ clock: ContinuousClock.Instant) -> Double {
        let v = clock.duration(to: .now).components
        return Double(v.seconds)*1000 + Double(v.attoseconds)/1e15
    }
    private static func peakRSS() -> Int64 {
        var usage = rusage()
        return getrusage(RUSAGE_SELF, &usage) == 0 ? Int64(usage.ru_maxrss) : -1
    }
    private static func footprint() -> UInt64 {
        var value = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) { info in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO),info,&count)
            }
        }
        return result == KERN_SUCCESS ? value.phys_footprint : 0
    }
}
#endif

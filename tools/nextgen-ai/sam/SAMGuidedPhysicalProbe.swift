#if DEBUG && WEARTHIS_LAB && WEARTHIS_SAM_RESEARCH
import CryptoKit
import Darwin
import XCTest
@testable import WearThis

/// Research-only drop-in probe; uses the existing private sealed fixture/hash and sparse-anchor resources.
@available(iOS 17.0, *)
final class SAMGuidedPhysicalProbe: XCTestCase {
    @MainActor
    func testMatchedGuidedWorkload() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Physical target only")
#else
        let host = try XCTUnwrap(Bundle.main.resourceURL)
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appending(path: "MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self, from: Data(contentsOf: fixtures.appending(path: "hashes.json")))
        let sheet = try XCTUnwrap(Bundle.main.url(forResource: "sparse-anchors", withExtension: "json"))
        let sets = try JSONDecoder().decode([String:[String:[[Double]]]].self, from: Data(contentsOf: sheet))
        let models = try XCTUnwrap([host, host.appending(path: "SAM2TinyModels")].first {
            FileManager.default.fileExists(atPath: $0.appending(path: "SAM2_1TinyImageEncoderFLOAT16.mlmodelc").path)
        })
        let session = SAMRefinementSession(compiledModels: models)
        var rows: [[String:Any]] = []
        for id in sets.keys.sorted() {
            let filename = try XCTUnwrap(hashes.keys.first(where: { $0.hasPrefix("\(id).") }))
            let originalURL = fixtures.appending(path: filename)
            let sha = SHA256.hash(data: try Data(contentsOf: originalURL)).map { String(format: "%02x",$0) }.joined()
            XCTAssertEqual(sha, hashes[filename])
            let refs = try XCTUnwrap(sets[id])
            let regionProbes = (refs["fg", default: []] + refs["bg", default: []]).compactMap { p -> AdaptivePhotoStudio.Point? in
                guard p.count == 2 else { return nil }
                return .init(x:p[0], y:p[1], include:true)
            }
            let decodeStart = ContinuousClock.now
            let original = try AdaptivePhotoStudio.originalImage(originalURL, maxDimension:1536)
            let decodeMs = Self.ms(decodeStart)
            try await session.prepare(image: original)
            let stages = Self.phase1Prompts(id)
            var jobs = zip(["initial","signed","repeat-signed"],stages).map { (label:$0.0, points:$0.1, pair:false) }
            let positives = (stages.last ?? []).filter(\.positive)
            if ["WT021","WT022","WT023"].contains(id), positives.count == 2 {
                jobs.append((label:"two-positive-pair",points:positives,pair:true))
            }
            for job in jobs {
                let visionPoints = job.points.map { AdaptivePhotoStudio.Point(x:$0.x,y:$0.y,include:$0.positive) }
                let marks = job.points.map { selfPoint in
                    ["x":selfPoint.x,"y":selfPoint.y,"positive": selfPoint.positive] as [String:Any]
                }
                let coreStart = ContinuousClock.now
                let sam = try await session.refine(points: job.points)
                let coreRouteMs = Self.ms(coreStart)
                let renderStart = ContinuousClock.now
                let rendered = try AdaptivePhotoStudio.renderGuided(sam.mask, source: original, review: regionProbes)
                let renderMs = Self.ms(renderStart)
                var row: [String:Any] = ["id":id,"stage":job.label,"marks":marks,"method":"sam",
                    "sourceDecodeOnceMs":decodeMs,"sessionMs":coreRouteMs,"renderMs":renderMs,
                    "sessionPlusRenderMs":coreRouteMs+renderMs,"promptMs":sam.metrics.promptMilliseconds,
                    "reusedEmbedding":sam.metrics.reusedEmbedding,"reviewAlpha":rendered.reviewAlpha]
                row["modelLoadMs"] = sam.metrics.modelLoadMilliseconds
                row["preprocessMs"] = sam.metrics.preprocessMilliseconds
                row["imageEncodeMs"] = sam.metrics.imageEncodeMilliseconds
                rows.append(row)
                let visionStart = ContinuousClock.now
                let method = job.pair ? "adaptive-pair" : "adaptive-iterative"
                do {
                    let result: AdaptivePhotoStudio.Candidate
                    if job.pair {
                        result = try AdaptivePhotoStudio.vision(originalURL,method:.pair,points:visionPoints,
                                                                maxDimension:1536,review:regionProbes)
                    } else {
                        result = try await AdaptivePhotoStudio.iterative(originalURL,points:visionPoints,review:regionProbes)
                    }
                    rows.append(["id":id,"stage":job.label,"method":method,"marks":marks,
                                 "endToEndMs":Self.ms(visionStart),"reviewAlpha":result.reviewAlpha])
                } catch {
                    rows.append(["id":id,"stage":job.label,"method":method,"marks":marks,
                                 "unavailable":error.localizedDescription,"attemptMs":Self.ms(visionStart)])
                }
            }
        }
        await session.release()
        let after = await session.state()
        XCTAssertFalse(after.originalPrepared)
        XCTAssertFalse(after.modelsLoaded)
        let payload = try JSONSerialization.data(withJSONObject:["rows":rows],options:[.prettyPrinted,.sortedKeys])
        let a = XCTAttachment(data:payload,uniformTypeIdentifier:"public.json")
        a.name = "phase2-matched-guided"; a.lifetime = .keepAlways; add(a)
        XCTAssertEqual(rows.count,48)
#endif
    }

    /// Fixed sustained limit; report caps and actual stop instead of claiming energy from timing.
    @MainActor
    func testBoundedSustainedRefinement() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Physical target only")
#else
        let host = try XCTUnwrap(Bundle.main.resourceURL)
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appending(path: "MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self, from: Data(contentsOf: fixtures.appending(path: "hashes.json")))
        let id = "WT005"
        let file = try XCTUnwrap(hashes.keys.first(where: { $0.hasPrefix("\(id).") }))
        let url = fixtures.appending(path:file)
        XCTAssertEqual(SHA256.hash(data: try Data(contentsOf: url)).map { String(format:"%02x",$0) }.joined(), hashes[file])
        let source = try AdaptivePhotoStudio.originalImage(url, maxDimension:1536)
        let models = try XCTUnwrap([host, host.appending(path:"SAM2TinyModels")].first {
            FileManager.default.fileExists(atPath:$0.appending(path:"SAM2_1TinyImageEncoderFLOAT16.mlmodelc").path)
        })
        let session = SAMRefinementSession(compiledModels: models)
        try await session.prepare(image:source)
        let prompts = Self.phase1Prompts(id)
        let started = ContinuousClock.now
        let warm = try await session.refine(points:prompts[0])
        let warmElapsed = Self.ms(started)
        let run = ContinuousClock.now
        let memoryLimit = 650.0
        let seconds = 120.0
        var rows: [[String:Any]] = []
        var stop = "time cap"
        var next = 0
        while Self.ms(run) < seconds * 1000 {
            try Task.checkCancellation()
            let thermal = ProcessInfo.processInfo.thermalState
            let footprint = Self.footprint()
            if thermal == .serious || thermal == .critical { stop = "thermal"; break }
            guard let footprint else { stop = "memory telemetry unavailable"; break }
            if footprint >= memoryLimit { stop = "memory"; break }
            let began = ContinuousClock.now
            let result = try await session.refine(points:prompts[next % 2])
            _ = try AdaptivePhotoStudio.renderGuided(result.mask,source:source)
            rows.append(["iteration":next,"elapsedMs":Self.ms(run),"iterationMs":Self.ms(began),
                         "promptMs":result.metrics.promptMilliseconds,"embeddingReused":result.metrics.reusedEmbedding,
                         "thermalRaw":thermal.rawValue,"footprintMiB":footprint])
            next += 1
        }
        let sustainedElapsed = Self.ms(run)
        let endThermal = ProcessInfo.processInfo.thermalState.rawValue
        let endMemory = Self.footprint()
        await session.release()
        let after = await session.state()
        XCTAssertFalse(after.originalPrepared)
        XCTAssertFalse(after.modelsLoaded)
        var record: [String:Any] = ["rows":rows,"stop":stop,"plannedSeconds":seconds,"actualSustainedMs":sustainedElapsed,
            "footprintLimitMiB":memoryLimit,"warmElapsedMs":warmElapsed,"warmPromptMs":warm.metrics.promptMilliseconds,
            "endThermalRaw":endThermal,"samplesEnergy":false]
        record["endFootprintMiB"] = endMemory
        let payload = try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys])
        let a = XCTAttachment(data:payload,uniformTypeIdentifier:"public.json")
        a.name = "phase2-sustained-sam"; a.lifetime = .keepAlways; add(a)
#endif
    }

    private static func footprint() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return Double(info.phys_footprint)/1_048_576
    }

    private static func phase1Prompts(_ id: String) -> [[WearThisSAM2Tiny.Point]] {
        typealias Point = WearThisSAM2Tiny.Point
        func p(_ x: Double,_ y: Double) -> Point { .init(x: x, y: y) }
        func n(_ x: Double,_ y: Double) -> Point { .init(x: x, y: y, positive: false) }
        let start: Point, refinement: [Point]
        switch id {
        case "WT005": start = p(0.505,0.546); refinement = [start,n(0.208,0.780)]
        case "WT016": start = p(0.354,0.654); refinement = [start,p(0.698,0.705),n(0.497,0.823)]
        case "WT018": start = p(0.288,0.490); refinement = [start,p(0.690,0.480),n(0.526,0.757)]
        case "WT019": start = p(0.309,0.660); refinement = [start,p(0.727,0.692),n(0.501,0.781)]
        case "WT021": start = p(0.314,0.278); refinement = [start,p(0.634,0.730),n(0.526,0.369)]
        case "WT022": start = p(0.243,0.563); refinement = [start,p(0.650,0.459),n(0.459,0.433)]
        case "WT023": start = p(0.365,0.382); refinement = [start,p(0.752,0.490),n(0.605,0.276)]
        default: start = p(0.5,0.5); refinement = [start]
        }
        // Repeat exact same-arity requests to show warm behavior; do not infer thermal power draw.
        return [[start],refinement,refinement]
    }

    private static func ms(_ clock: ContinuousClock.Instant) -> Double {
        let d = clock.duration(to: .now).components
        return Double(d.seconds)*1000 + Double(d.attoseconds)/1e15
    }
}
#endif

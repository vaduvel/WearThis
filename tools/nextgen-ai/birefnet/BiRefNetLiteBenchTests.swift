import CoreGraphics
import CoreML
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// Research-only test; ship neither candidate weights nor fixture media.
final class BiRefNetLiteBenchTests: XCTestCase {
    func testCPUOnlySmoke() throws { try run(.cpuOnly, name: "CPU_ONLY_SMOKE", only: "WT005.jpg") }
    func testCPUOnlyMatrix() throws { try run(.cpuOnly, name: "CPU_ONLY") }

    // Only opt into this test with a separate XCTest filter; one input bounds the experiment.
    func testAllComputeSingleInput() throws {
        guard ProcessInfo.processInfo.environment["WT_BIREFNET_ALL_SMOKE"] == "1"
        else { throw XCTSkip("Device compute fallback/memory probe is explicit opt-in") }
        try run(.all, name: "ALL", only: "WT005.jpg")
    }

    private func run(_ units: MLComputeUnits, name: String, only: String? = nil) throws {
        let suite = try XCTUnwrap(Bundle(for: Self.self).resourceURL)
        let fixtures = suite.appendingPathComponent("MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self, from:
            Data(contentsOf: fixtures.appendingPathComponent("hashes.json")))
        XCTAssertEqual(hashes.count, 27)
        let modelName = "BiRefNetLite-1024-FP16Compute-FP32IO"
        let url = try XCTUnwrap(Bundle.main.url(forResource:modelName, withExtension:"mlmodelc")
                               ?? Bundle(for: Self.self).url(forResource:modelName, withExtension:"mlmodelc"))
        var rows: [[String:Any]] = []
        let coldStart = now()
        let engine = try BiRefNetLite(compiledURL: url, computeUnits: units)
        let cold = now() - coldStart
        let baseline = footprints().current
        let initialThermal = ProcessInfo.processInfo.thermalState.rawValue
        let selected = ["WT005", "WT016", "WT018", "WT019", "WT021", "WT022", "WT023"]
        var warmup: [String:Any]?
        var warm: [Double] = []
        let deadline = coldStart + (only == nil ? 180_000 : 60_000)
        let footprintCeiling: UInt64 = 800 * 1024 * 1024
        for f in (only.map { [$0] } ?? (["WT005.jpg"] + hashes.keys.sorted())) {
            guard now() < deadline, ProcessInfo.processInfo.thermalState.rawValue < 2,
                  footprints().current < footprintCeiling else {
                XCTFail("Probe stopped before next fixture: runtime, thermal or memory guard")
                break
            }
            try autoreleasepool {
                let t = now()
                let data = try Data(contentsOf: fixtures.appendingPathComponent(f))
                let hash = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
                XCTAssertEqual(hash, hashes[f])
                let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData,nil))
                let image = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 16384
                ] as CFDictionary))
                let ready = now()
                let result = try engine.predict(image)
                let done = now()
                let id = String(f.prefix(5))
                let scan = result.alpha.reduce(into: (fg: 0, sum: Float(0))) {
                    if $1 >= 0.5 { $0.fg += 1 }
                    $0.sum += $1
                }
                let row: [String:Any] = ["id":id, "inputSHA256": hash,
                     "sourceWidth":image.width, "sourceHeight":image.height,
                     "orientedDecodeMS":ready-t,
                     "inferenceMS": result.inferenceMilliseconds,
                     "tensorAndPostprocessMS": done-ready-result.inferenceMilliseconds,
                     "e2eMS":done-t, "currentFootprintBytes":footprints().current,
                     "foregroundCoverage":Double(scan.fg)/Double(result.alpha.count),
                     "meanAlpha":Double(scan.sum)/Double(result.alpha.count),
                     "thermalState":ProcessInfo.processInfo.thermalState.rawValue]
                if warmup == nil && only == nil {
                    warmup = row
                } else {
                    rows.append(row); warm.append(result.inferenceMilliseconds)
                    if selected.contains(id), let matte = result.grayImage() {
                        try attach(matte, name:"birefnet-\(name)-\(id)-alpha")
                    }
                }
            }
        }
        guard !warm.isEmpty else { throw XCTSkip("No warm samples survived the safety guard") }
        let sorted = warm.sorted()
        let median = sorted.count % 2 == 0 ? (sorted[sorted.count/2-1] + sorted[sorted.count/2]) / 2 : sorted[sorted.count/2]
        let p95 = sorted[max(0, Int(ceil(Double(sorted.count)*0.95))-1)]
        let summary: [String:Any] = ["computeRequest":name,"archiveSHA256":BiRefNetLite.archiveSHA256,
            "coldModelLoadMS":cold,"testHostFootprintAfterLoadBytes":baseline,
            "peakHostRSSBytes":peakRSS(), "peakHostPhysicalFootprintBytes":footprints().peak, "initialThermalState":initialThermal,
            "finalThermalState":ProcessInfo.processInfo.thermalState.rawValue,
            "inferenceMedianMS":median,"inferenceP95MS":p95,
            "warmup":warmup as Any? ?? NSNull(), "rows":rows]
        let bytes = try JSONSerialization.data(withJSONObject:summary,options:[.prettyPrinted,.sortedKeys])
        let a = XCTAttachment(data:bytes,uniformTypeIdentifier:UTType.json.identifier)
        a.name = "birefnet-\(name)-benchmark"; a.lifetime = .keepAlways; add(a)
        XCTAssertEqual(rows.count, only == nil ? 27 : 1)
    }

    private func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    private func attach(_ image: CGImage, name: String) throws {
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out,UTType.png.identifier as CFString,1,nil))
        CGImageDestinationAddImage(dest,image,nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let a = XCTAttachment(data:out as Data, uniformTypeIdentifier:UTType.png.identifier)
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    private func footprints() -> (current: UInt64, peak: Int64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity:Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return code == KERN_SUCCESS ? (info.phys_footprint, info.ledger_phys_footprint_peak) : (0, 0)
    }

    private func peakRSS() -> Int64 {
        var usage = rusage()
        return getrusage(RUSAGE_SELF,&usage) == 0 ? Int64(usage.ru_maxrss) : 0
    }
}

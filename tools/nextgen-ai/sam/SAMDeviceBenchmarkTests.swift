import CoreML
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

@available(iOS 17.0, *)
final class SAMDeviceBenchmarkTests: XCTestCase {
    struct Measurements: Codable {
        let id: String
        let sha256: String
        let initialCount: Int
        let finalCount: Int
        let measurement: SAMBenchmarkSupport.Row
        let elapsedMS: Double
        let footprintMiB: Double?
        let processLifetimePeakMiB: Double?
        let thermalStateRaw: Int
    }

    /// The manually selected development prompts are not annotations. Use independent unprompted
    /// sparse anchors or masks to evaluate, and never call this development lot a holdout.
    static func prompts(_ id: String) -> [[WearThisSAM2Tiny.Point]] {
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

    @MainActor
    func testPhysicalSAMTinyDevelopmentMatrix() throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Device-only benchmark")
#else
        let root = try XCTUnwrap(Bundle(for: Self.self).resourceURL?.appendingPathComponent("MatrixFixtures"))
        let bundles = [Bundle.main.resourceURL, Bundle(for: Self.self).resourceURL].compactMap { $0 }
        let candidates = bundles.flatMap { [$0, $0.appendingPathComponent("SAM2TinyModels")] }
        let models = try XCTUnwrap(candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("SAM2_1TinyImageEncoderFLOAT16.mlmodelc").path)
        }, "Verified SAM triplet not staged")
        let hashes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: root.appendingPathComponent("hashes.json")))
        XCTAssertEqual(hashes.count, 27)
        let model = try WearThisSAM2Tiny(compiledModels: models, computeUnits: .cpuAndGPU)
        var rows: [Measurements] = []
        for (filename, expected) in hashes.sorted(by: { $0.key < $1.key }) {
            try autoreleasepool {
                let url = root.appendingPathComponent(filename)
                let actual = SHA256.hash(data: try Data(contentsOf: url)).map { String(format:"%02x",$0) }.joined()
                XCTAssertEqual(actual, expected.lowercased(), filename)
                guard actual == expected.lowercased() else { return }
                let id = url.deletingPathExtension().lastPathComponent
                let prompts = Self.prompts(id)
                let start = DispatchTime.now()
                let (row, mask) = try SAMBenchmarkSupport.run(model: model, originalURL: url, promptSets: prompts, maxOutputSide: 1024)
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds-start.uptimeNanoseconds)/1e6
                let sizes = memory()
                rows.append(Measurements(id: id, sha256: actual, initialCount: prompts[0].count,
                     finalCount: prompts.last!.count, measurement: row, elapsedMS: elapsed,
                     footprintMiB: sizes.current, processLifetimePeakMiB: sizes.peak, thermalStateRaw: ProcessInfo.processInfo.thermalState.rawValue))
                if prompts.last!.count > 1 {
                    let image = try XCTUnwrap(SAMBenchmarkSupport.maskImage(mask,width: row.maskWidth,height: row.maskHeight))
                    let png = NSMutableData()
                    let encoder = try XCTUnwrap(CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil))
                    CGImageDestinationAddImage(encoder, image, nil)
                    XCTAssertTrue(CGImageDestinationFinalize(encoder))
                    let attachment = XCTAttachment(data: png as Data, uniformTypeIdentifier: UTType.png.identifier)
                    attachment.name = "SAM-" + id + "-mask"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
                print("SAM2_TINY_ROW \(id) elapsed_ms=\(elapsed)")
            }
        }
        XCTAssertEqual(rows.count, 27)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted,.sortedKeys]
        let payload = try enc.encode(rows)
        let report = XCTAttachment(data: payload, uniformTypeIdentifier: UTType.json.identifier)
        report.name = "SAM2TinyMeasurements"
        report.lifetime = .keepAlways
        add(report)
        print("SAM2_TINY_COMPUTE_UNITS cpuAndGPU load_ms=\(model.loadMilliseconds) thermal_raw=\(ProcessInfo.processInfo.thermalState.rawValue)")
#endif
    }

    private func memory() -> (current: Double?, peak: Double?) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return (nil,nil) }
        return (Double(info.phys_footprint)/1_048_576, Double(info.ledger_phys_footprint_peak)/1_048_576)
    }
}

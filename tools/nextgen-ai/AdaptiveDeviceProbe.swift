#if PFIE_EVALUATION
import XCTest

final class NextGenAdaptiveDeviceProbe: XCTestCase {
    @MainActor func testPriorityFixtures() async throws {
        let fixtures = try XCTUnwrap(Bundle(for:Self.self).resourceURL).appending(path:"MatrixFixtures")
        let hashes = try JSONDecoder().decode([String:String].self,from:Data(contentsOf:fixtures.appending(path:"hashes.json")))
        let sheet = try XCTUnwrap(Bundle.main.url(forResource:"sparse-anchors",withExtension:"json"))
        let sets = try JSONDecoder().decode([String:[String:[[Double]]]].self,from:Data(contentsOf:sheet))
        var rows: [[String:Any]] = []
        for id in sets.keys.sorted() {
            let name = try XCTUnwrap(hashes.keys.first(where: {$0.hasPrefix("\(id).")}))
            let url = fixtures.appending(path:name)
            XCTAssertEqual(GarmentVisualEvidence.fingerprint(try Data(contentsOf:url)),hashes[name])
            let refs = try XCTUnwrap(sets[id])
            let fg = try XCTUnwrap(refs["fg"])
            let bg = try XCTUnwrap(refs["bg"])
            guard (fg+bg).allSatisfy({$0.count==2}) else { throw CocoaError(.fileReadCorruptFile) }
            let probes = (fg+bg).map { AdaptivePhotoStudio.Point(x:$0[0],y:$0[1],include:true) }
            let prompt = SAMDeviceBenchmarkTests.prompts(id).last!.map {
                AdaptivePhotoStudio.Point(x:$0.x,y:$0.y,include:$0.positive)
            }
            var methods: [AdaptivePhotoStudio.Method] = [.highResolution,.iterative]
            if ["WT021","WT022","WT023"].contains(id) { methods.append(.pair) }
            for method in methods {
                let started = ContinuousClock.now
                let marks = method == .pair ? prompt.filter(\.include) : prompt
                do {
                    let out: AdaptivePhotoStudio.Candidate
                    if method == .iterative { out = try await AdaptivePhotoStudio.iterative(url,points:marks,review:probes) }
                    else { out = try AdaptivePhotoStudio.vision(url,method:method,points:marks,review:probes) }
                    rows.append(["id":id,"method":method.rawValue,"elapsedMs":Self.ms(started),"reviewAlpha":out.reviewAlpha,
                                 "coverage":out.diagnostics?.coverage ?? -1,"instances":out.diagnostics?.instances ?? -1])
                    let a = XCTAttachment(data:out.png,uniformTypeIdentifier:"public.png")
                    a.name = "adaptive-\(method.rawValue)-\(id)-cropped"; a.lifetime = .keepAlways; add(a)
                } catch {
                    rows.append(["id":id,"method":method.rawValue,"elapsedMs":Self.ms(started),"reason":error.localizedDescription])
                }
            }
        }
        let data = try JSONSerialization.data(withJSONObject:["rows":rows],options:[.prettyPrinted,.sortedKeys])
        let a = XCTAttachment(data:data,uniformTypeIdentifier:"public.json")
        a.name = "adaptive-priority-device"; a.lifetime = .keepAlways; add(a)
        XCTAssertEqual(rows.count,17)
    }
    private static func ms(_ clock: ContinuousClock.Instant) -> Double {
        let d = clock.duration(to: .now).components
        return Double(d.seconds)*1000 + Double(d.attoseconds)/1e15
    }
}
#endif

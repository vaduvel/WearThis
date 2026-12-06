import Foundation
import Darwin
import Testing
import UIKit
@testable import WearThis

struct FashionRuntimeTests {
    @Test func cacheKeysRespectScopeAndCacheEvictsOrExpires() async {
        let items = fashionFixture()
        let context = RecommendationContext(day: fashionDay("2027-07-07"), occasion: .office)
        let request = RecommendationRequest(context: context, requiredIDs: [items[0].id, items[3].id])
        let key = request.fingerprint(revision: 1)
        let same = RecommendationRequest(context: context, requiredIDs: [items[3].id, items[0].id])
        #expect(same.fingerprint(revision: 1) == key)
        #expect(request.fingerprint(revision: 2) != key)
        #expect(RecommendationRequest(context: context, requiredIDs: request.requiredIDs, mode: .styleItem).fingerprint(revision: 1) != key)
        let otherZone = RecommendationContext(day: context.day, timeZoneID: "America/Los_Angeles", occasion: .office)
        #expect(RecommendationRequest(context: otherZone, requiredIDs: request.requiredIDs).fingerprint(revision: 1) != key)
        let cache = RecommendationCache(capacity: 1)
        let clock = Date(timeIntervalSince1970: 100)
        let result = RecommendationResult(issue: .exhausted)
        await cache.insert(result, for: key, now: clock)
        #expect(await cache.value(for: key, now: clock) == result)
        await cache.insert(result, for: "second", now: clock)
        #expect(await cache.value(for: key, now: clock) == nil)
        #expect(await cache.value(for: "second", now: clock.addingTimeInterval(1801)) == nil)
        await cache.insert(.init(issue: .cancelled), for: key, now: clock)
        #expect(await cache.value(for: key, now: clock) == nil)
    }

    @Test func cancelledRequestNeverReturnsCandidates() async {
        let engine = OutfitRecommender(wardrobe: fixture(count: 500))
        let request = RecommendationRequest(context: .init(day: fashionDay("2027-01-03"), occasion: .office))
        let work = Task {
            while !Task.isCancelled { await Task.yield() }
            return await engine.recommend(request)
        }
        work.cancel()
        let result = await work.value
        #expect(result.issue == .cancelled)
        #expect(result.candidates.isEmpty)
    }

    @MainActor @Test func absentCorruptModelAndUnavailableVisionFallBackToManualMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: "Corrupt.mlmodelc")
        try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
        try Data([1]).write(to: model.appending(path: "model.bin"))
        let labels = folder.appending(path: "bad-prototypes.json")
        try Data("invalid".utf8).write(to: labels)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { canvas in
            UIColor.yellow.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        }
        let photo = try #require(image.pngData())
        let url = folder.appending(path: "garment.png")
        try photo.write(to: url)
        let photoID = UUID()
        let input = GarmentAnalysisInput(url: url, photoID: photoID, category: .shirts)
        let absent = FashionCLIPProvider(enabled: true, modelURL: nil, prototypeURL: nil)
        let corrupt = FashionCLIPProvider(enabled: true, modelURL: model, prototypeURL: labels)
        #expect(await absent.analyze(input) == nil)
        #expect(await corrupt.analyze(input) == nil)
        let fallback = try GarmentImages.profile(at: url, photoID: photoID, useForeground: false)
        #expect(fallback.status == .partial)
        #expect(fallback.palette.isEmpty)
        let owned = Garment(name: "Cămașă", category: .shirts, color: .green, photoID: photoID,
                            seasons: [.autumn, .winter], fashionAttributes: .init(pattern: .solid, warmth: 0))
        let piece = FashionPiece(owned, profile: fallback)
        #expect(piece.palette.first?.color == .green)
        #expect(piece.seasons == [.autumn, .winter])
        #expect(piece.warmth == 0)
        #expect(piece.pattern == .solid)
    }

    @Test func semanticConfidenceIsConservativeAndScopedToTheConfirmedCategory() {
        let scores = [
            SemanticPrototypeScore(group: "subtype", label: "sandals", score: 0.8),
            .init(group: "subtype", label: "dressShirt", score: 0.5),
            .init(group: "subtype", label: "tee", score: 0.4),
            .init(group: "style", label: "classic", score: 0.45),
            .init(group: "style", label: "business", score: 0.44),
            .init(group: "formality", label: "formal", score: 0.45),
            .init(group: "formality", label: "casual", score: 0.24),
            .init(group: "pattern", label: "striped", score: 0.10),
            .init(group: "pattern", label: "floral", score: 0.05),
        ]
        let hints = FashionSemanticPolicy.hints(from: scores, category: .shirts, embedding: [])
        #expect(hints.subtype == .dressShirt)
        #expect(hints.styles.isEmpty)
        #expect(hints.formality == .formal)
        #expect(hints.pattern == nil)
        let photo = UUID()
        var garment = Garment(name: "Tricou", category: .shirts, color: .green, photoID: photo,
                              fashionAttributes: .init(subtype: .tee, pattern: .solid, formality: .casual))
        let profile = FashionImageProfile(photoID: photo, fingerprint: "photo", palette: FashionColor.labeled(.red), status: .ready,
                                         semanticHints: hints, analysisCategory: .shirts, semanticRevision: FashionCLIPInput.semanticRevision)
        #expect(profile.currentHints(for: garment, enabled: true) == hints)
        #expect(profile.currentHints(for: garment) == nil)
        #expect(FashionPiece(garment, profile: profile).subtype == .tee)
        #expect(FashionPiece(garment, profile: profile).pattern == .solid)
        #expect(FashionPiece(garment, profile: profile).formality == 0.25)
        garment.category = .dress
        #expect(profile.currentHints(for: garment, enabled: true) == nil)
        #expect(FashionImageProfile.needsAnalysis(profile, photoID: photo, category: .dress, semanticEnabled: true))
        #expect(!FashionImageProfile.needsAnalysis(profile, photoID: photo, category: .dress, semanticEnabled: false))
    }

    @MainActor @Test func unchangedPhotoWithChangedCategoryRejectsInFlightAnalysis() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { canvas in
            UIColor.blue.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        }
        let photo = try #require(image.jpegData(compressionQuality: 0.85))
        try store.save(Garment(category: .shirts), photo: photo)
        var garment = try #require(store.garments.first)
        let photoID = try #require(garment.photoID)
        garment.category = .dress
        try store.save(garment, photo: nil)
        let result = FashionImageProfile(photoID: photoID, fingerprint: "stale", palette: [], status: .ready,
                                         analysisCategory: .shirts, semanticRevision: FashionCLIPInput.semanticRevision)
        try store.recordPhotoProfile(result, for: garment.id)
        #expect(store.fashionProfiles[garment.id] == nil)
        #expect(store.garments.first?.photoID == photoID)
        #expect(store.garments.first?.category == .dress)
    }

    @Test func measuredColdStartSearchStaysBoundedOnLargeWardrobes() {
        let clock = ContinuousClock()
        let day = fashionDay("2027-04-15")
        let context = RecommendationContext(day: day, occasion: .office)
        for count in [100, 500] {
            let wardrobe = fixture(count: count)
            let engine = OutfitRecommender(wardrobe: wardrobe)
            let ordinary = RecommendationRequest(context: context)
            let anchored = RecommendationRequest(context: context, requiredIDs: [wardrobe[0].id], mode: .styleItem)
            let scenarios = count == 100 ? [ordinary, anchored] : [ordinary]
            for input in scenarios {
                var elapsed: [Double] = []
                for _ in 0..<12 {
                    let start = clock.now
                    let result = engine.result(for: input)
                    elapsed.append(millis(clock.now - start))
                    #expect(!result.candidates.isEmpty)
                    #expect(result.operations <= FashionRules.operationsLimit)
                    #expect(result.candidates.allSatisfy { input.requiredIDs.isSubset(of: $0.outfit.pieces) })
                }
                print("PFIE_BENCH simulator \(input.mode.rawValue) wardrobe=\(count) n=\(elapsed.count) p95_ms=\(p95(elapsed))")
            }
        }
        let packing = PackingRequest(days: (0..<7).map { .init(day: day.adding($0), occasion: .vacation) }, maxItems: 10)
        let engine = OutfitRecommender(wardrobe: fixture(count: 100))
        var elapsed: [Double] = []
        for _ in 0..<8 {
            let start = clock.now
            let result = FashionPacking.plan(packing, with: engine)
            elapsed.append(millis(clock.now - start))
            #expect(result.transitions <= FashionPacking.transitionLimit)
            #expect(result.outfits.count == 7)
            #expect(result.checklist.count <= 10)
        }
        print("PFIE_BENCH simulator packing wardrobe=100 days=7 n=\(elapsed.count) p95_ms=\(p95(elapsed))")
    }

    @MainActor @Test func measuredSequentialPhotoBackfillUsesTwentyLocalFiles() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 720, height: 900), format: format)
        let urls = try (0..<20).map { index in
            let image = renderer.pngData { context in
                UIColor(white: 0.92, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 720, height: 900))
                UIColor(hue: Double(index) / 20, saturation: 0.62, brightness: 0.62, alpha: 1).setFill()
                let path = UIBezierPath()
                let outline: [CGPoint] = [.init(x: 110, y: 285), .init(x: 275, y: 145), .init(x: 445, y: 145),
                                          .init(x: 610, y: 285), .init(x: 530, y: 405), .init(x: 490, y: 365),
                                          .init(x: 490, y: 755), .init(x: 230, y: 755), .init(x: 230, y: 365), .init(x: 190, y: 405)]
                path.move(to: outline[0])
                for point in outline.dropFirst() { path.addLine(to: point) }
                path.close()
                path.fill()
            }
            let url = directory.appending(path: "photo-\(index).png")
            try image.write(to: url)
            return url
        }
        let measured = try await Task.detached {
            let provider = LocalGarmentEnrichment(semanticProvider: FashionCLIPProvider(enabled: false))
            let baseline = residentBytes()
            var peak = baseline
            var times: [Double] = []
            var ready = 0
            var estimated = 0
            for url in urls {
                let start = ContinuousClock.now
                let profile = try await provider.enrich(.init(url: url, photoID: UUID(), category: .shirts))
                times.append(millis(ContinuousClock.now - start))
                peak = max(peak, residentBytes())
                #expect(!profile.fingerprint.isEmpty)
                if profile.status == .ready { ready += 1 }
                if profile.status == .partial && !profile.palette.isEmpty { estimated += 1 }
            }
            return (times, peak - baseline, ready, estimated)
        }.value
        #expect(measured.0.count == 20)
        #expect(measured.2 + measured.3 >= 18)
        print("PFIE_BENCH simulator photoBackfill n=\(measured.0.count) p95_ms=\(p95(measured.0)) peakSampleDeltaBytes=\(measured.1) ready=\(measured.2) estimated=\(measured.3)")
    }

    private func residentBytes() -> UInt64 {
        var stats = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { stats in
            stats.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? stats.resident_size : 0
    }

    private func fixture(count: Int) -> [Garment] {
        let colors: [GarmentColor] = [.white, .black, .navy, .gray, .beige, .brown, .blue, .green, .red, .pink]
        let names = ["Cămașă", "Pantaloni de costum", "Mocasini", "Rochie", "Sacou", "Palton", "Geantă", "Pulover", "Curea", "Chinos"]
        let categories: [GarmentCategory] = [.shirts, .trousers, .shoes, .dress, .outerwear, .outerwear, .accessory, .sweaters, .accessory, .trousers]
        return (0..<count).map { index in
            let position = index % names.count
            let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
            return Garment(id: id, name: "\(names[position]) \(index)", category: categories[position],
                           color: colors[(index * 7 + index / names.count) % colors.count], seasons: WearSeason.all)
        }
    }

    private func p95(_ values: [Double]) -> Double { values.sorted()[max(0, Int(ceil(Double(values.count) * 0.95)) - 1)] }
    private func millis(_ duration: Duration) -> Double {
        let value = duration.components
        return Double(value.seconds) * 1000 + Double(value.attoseconds) / 1e15
    }
}

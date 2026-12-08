import CoreGraphics
import CoreML
import Dispatch
import Foundation

@available(macOS 14.0, *)
@main
struct SAMRefinementSmoke {
    struct VerificationFailure: Error { let message: String }
    static func require(_ value: Bool, _ label: String) throws {
        guard value else { throw VerificationFailure(message: label) }
    }
    static func main() async throws {
        let w = 640, h = 360
        let image = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        image.setFillColor(red: 0.90, green: 0.90, blue: 0.90, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: w, height: h))
        image.setFillColor(red: 0.1, green: 0.2, blue: 0.7, alpha: 1)
        image.fillEllipse(in: CGRect(x: 100, y: 210, width: 170, height: 100))
        image.setFillColor(red: 0.7, green: 0.2, blue: 0.1, alpha: 1)
        image.fillEllipse(in: CGRect(x: 380, y: 30, width: 170, height: 100))
        let original = image.makeImage()!
        let models = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/wearthis-ai-sam/compiled")
        let s = SAMRefinementSession(compiledModels: models)
        let a = WearThisSAM2Tiny.Point(pixelX: 185, pixelY: 100, width: w, height: h)
        let b = WearThisSAM2Tiny.Point(pixelX: 465, pixelY: 280, width: w, height: h)
        let negative = WearThisSAM2Tiny.Point(pixelX: 465, pixelY: 280, width: w, height: h, positive: false)
        try await s.prepare(image: original)
        let lazy = await s.state()
        try require(lazy.originalPrepared && !lazy.modelsLoaded && !lazy.embeddingCached, "must be lazy")
        let first = try await s.refine(points: [a])
        try require(first.mask.originalWidth == w && first.mask.originalHeight == h, "original orientation")
        try require(first.mask.logit(x:a.x,y:a.y)! > 0 && first.mask.logit(x:b.x,y:b.y)! < 0, "positive")
        try require(!first.metrics.reusedEmbedding && first.metrics.imageEncodeMilliseconds != nil, "first encode")
        let pair = try await s.refine(points: [a,b])
        try require(pair.mask.logit(x:a.x,y:a.y)! > 0 && pair.mask.logit(x:b.x,y:b.y)! > 0, "pair")
        try require(pair.metrics.reusedEmbedding && pair.metrics.imageEncodeMilliseconds == nil, "pair cache")
        let exclude = try await s.refine(points: [a,negative])
        try require(exclude.mask.logit(x:a.x,y:a.y)! > 0 && exclude.mask.logit(x:b.x,y:b.y)! < 0, "negative")
        let undo = await s.undo()
        try require(undo?.mask.logits == pair.mask.logits, "undo exact")
        let oldData = original.dataProvider?.data
        let direct = try WearThisSAM2Tiny(compiledModels: models)
        let expected = try direct.predict(try direct.encode(original), points: [a,b])
        try require(expected.logits == pair.mask.logits, "no session/adapter parity change")
        try require((original.dataProvider?.data as Data?) == (oldData as Data?), "original image bytes untouched")
        let rejected = try? await s.refine(points: [negative])
        let afterRejected = await s.state()
        try require(rejected == nil && afterRejected.historyCount == 2, "invalid negative-only does not commit")
        let beforeRecovery = Task { () throws -> SAMRefinementSession.Candidate in
            try await Task.sleep(nanoseconds: 20_000_000)
            return try await s.refine(points: [b])
        }
        beforeRecovery.cancel()
        switch await beforeRecovery.result {
        case .failure(let error): try require(error is CancellationError, "cancellation typed")
        case .success: try require(false,"cancellation ignored")
        }
        let recovered = try await s.refine(points: [a,b])
        try require(recovered.mask.logits == pair.mask.logits && recovered.metrics.reusedEmbedding, "valid same-embedding retry")
        try await s.prepare(image: original)
        let newImage = await s.state()
        try require(newImage.modelsLoaded && !newImage.embeddingCached && newImage.historyCount == 0, "new source resets embedding")
        let reencoded = try await s.refine(points: [a])
        try require(reencoded.metrics.imageEncodeMilliseconds != nil && reencoded.metrics.modelLoadMilliseconds == nil, "source reencoded, model reused")
        await s.release()
        let released = await s.state()
        try require(!released.originalPrepared && !released.embeddingCached && !released.modelsLoaded && released.historyCount == 0, "dismissal releases models")
        try await s.prepare(image: original)
        let inFlight = Task { try await s.refine(points:[a,b]) }
        var observedPending = false
        for _ in 0..<100 {
            observedPending = await s.hasPendingRefinement()
            if observedPending { break }
            try await Task.sleep(nanoseconds:1_000_000)
        }
        try require(observedPending, "did not enter pending inference")
        await s.cancel()
        switch await inFlight.result {
        case .failure(let error): try require(error is CancellationError, "generation cancellation typed")
        case .success: try require(false,"canceled in-flight generation committed")
        }
        let noCommit = await s.state()
        try require(noCommit.historyCount == 0, "late canceled result stayed discarded")
        let next = try await s.refine(points:[a,b])
        try require(next.mask.logits == pair.mask.logits,"post-discard retry parity")
        await s.release()

        let absent = SAMRefinementSession(compiledModels: nil)
        try await absent.prepare(image: original)
        do {
            _ = try await absent.refine(points: [a])
            try require(false, "missing model accidentally accepted")
        } catch SAMRefinementSession.Failure.missingModels { /* expected */ }
        print("PASS lazy, single-encode, signed-point parity, dual selection, undo, invalid data, cancellation/retry, pending-generation discard, source reset, release, unavailable fallback")
        print("first load/preprocess/encode/prompt ms: ", first.metrics)
        print("cache pair/negative/retry prompt ms: ", pair.metrics.promptMilliseconds, exclude.metrics.promptMilliseconds, recovered.metrics.promptMilliseconds)
    }
}

#if os(macOS) || PFIE_EVALUATION || WEARTHIS_SAM_RESEARCH
import CoreGraphics
import CoreML
import Dispatch
import Foundation

// All three nested values actually contain immutable Swift scalars/arrays only.
// Neither the ITensors nor MLModel ever crosses the engine actor boundary.
@available(iOS 17.0, macOS 14.0, *)
extension WearThisSAM2Tiny.Point: @unchecked Sendable {}
@available(iOS 17.0, macOS 14.0, *)
extension WearThisSAM2Tiny.Mask: @unchecked Sendable {}

/// Research-only, single original per session. Does not read/write wardrobe storage.
@available(iOS 17.0, macOS 14.0, *)
public actor SAMRefinementSession {
    public enum Failure: Error, Equatable, Sendable {
        case missingModels, originalNotPrepared, invalidPoints
    }
    public struct Metrics: Codable, Sendable {
        public let modelLoadMilliseconds: Double?
        public let preprocessMilliseconds: Double?
        public let imageEncodeMilliseconds: Double?
        public let promptMilliseconds: Double
        public let reusedEmbedding: Bool
    }
    public struct Candidate: Sendable {
        public let mask: WearThisSAM2Tiny.Mask
        public let points: [WearThisSAM2Tiny.Point]
        public let metrics: Metrics
    }
    public struct Lifecycle: Equatable, Sendable {
        public let originalPrepared: Bool
        public let embeddingCached: Bool
        public let modelsLoaded: Bool
        public let historyCount: Int
        public let inferencePending: Bool
    }

    private let engine: Engine
    private let gate: RequestGate
    private var original: CGImage?
    private var sourceID: UInt64 = 0
    private var requestID: UInt64 = 0
    private var pending = false
    private var history: [Candidate] = []
    private let historyLimit = 8

    public init(compiledModels: URL?, computeUnits: MLComputeUnits = .cpuAndGPU) {
        let gate = RequestGate()
        self.gate = gate
        engine = Engine(compiledModels: compiledModels, computeUnits: computeUnits, gate: gate)
    }

    /// Retains only this immutable, already-upright source. Compiled model loading is lazy.
    public func prepare(image: CGImage) async throws {
        try Task.checkCancellation()
        sourceID &+= 1
        cancel()
        history.removeAll(keepingCapacity: false)
        original = image
        let preparedSource = sourceID
        await engine.advance(to: preparedSource, unload: false)
        try Task.checkCancellation()
        guard preparedSource == sourceID else { throw CancellationError() }
    }

    /// Full new points, not deltas. One inference commits one Undo state only if still current.
    /// Two included points represent an explicit user choice, never a paired-footwear assumption.
    @discardableResult
    public func refine(points: [WearThisSAM2Tiny.Point]) async throws -> Candidate {
        try Task.checkCancellation()
        guard let original else { throw Failure.originalNotPrepared }
        guard !points.isEmpty, points.count <= 16, points.contains(where: \.positive),
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite &&
                  (0...1).contains($0.x) && (0...1).contains($0.y) }) else {
            throw Failure.invalidPoints
        }
        requestID &+= 1
        gate.set(requestID)
        let thisRequest = requestID
        let thisSource = sourceID
        pending = true
        defer { if thisRequest == requestID { pending = false } }
        let result = try await engine.predict(source: thisSource, request: thisRequest, original: original, points: points)
        try Task.checkCancellation()
        guard thisRequest == requestID, thisSource == sourceID else { throw CancellationError() }
        history.append(result)
        if history.count > historyLimit { history.removeFirst() }
        return result
    }

    /// Pending results cannot reappear after Undo. No model call is needed.
    public func undo() -> Candidate? {
        cancel()
        if !history.isEmpty { history.removeLast() }
        return history.last
    }

    /// The caller should also cancel its Task. A synchronous Core ML prediction may finish,
    /// but its unpublished result cannot change this session's last committed candidate.
    public func cancel() {
        requestID &+= 1
        gate.set(requestID)
        pending = false
    }

    /// Dismissal / memory pressure handback: drop source, undone candidates, embedding and models.
    /// An already-running prediction is allowed to return to its actor before unloading.
    public func release() async {
        sourceID &+= 1
        cancel()
        original = nil
        history.removeAll(keepingCapacity: false)
        await engine.advance(to: sourceID, unload: true)
    }

    public func hasPendingRefinement() -> Bool { pending }

    public func state() async -> Lifecycle {
        let localSource = sourceID
        let cache = await engine.cache(for: localSource)
        return Lifecycle(originalPrepared: original != nil, embeddingCached: localSource == sourceID && cache.embedding,
                         modelsLoaded: cache.model, historyCount: history.count, inferencePending: pending)
    }

    /// Tiny shared token, no references to models or tensors. A synchronous prediction cannot be
    /// interrupted, but stage checks prevent queued or canceled work from starting more ML calls.
    private final class RequestGate: @unchecked Sendable {
        private let lock = NSLock()
        private var token: UInt64 = 0

        func set(_ value: UInt64) { lock.withLock { token = value } }
        func check(_ value: UInt64) throws {
            try Task.checkCancellation()
            guard lock.withLock({ token == value }) else { throw CancellationError() }
        }
    }

    private actor Engine {
        let compiledModels: URL?
        let computeUnits: MLComputeUnits
        let gate: RequestGate
        var model: WearThisSAM2Tiny?
        var embedding: WearThisSAM2Tiny.Embedding?
        var acceptedSource: UInt64 = 0

        init(compiledModels: URL?, computeUnits: MLComputeUnits, gate: RequestGate) {
            self.compiledModels = compiledModels
            self.computeUnits = computeUnits
            self.gate = gate
        }

        func advance(to next: UInt64, unload: Bool) {
            guard next >= acceptedSource else { return }
            if next != acceptedSource { embedding = nil }
            acceptedSource = next
            if unload { model = nil }
        }

        func cache(for id: UInt64) -> (embedding: Bool, model: Bool) {
            (id == acceptedSource && embedding != nil, model != nil)
        }

        func predict(source: UInt64, request: UInt64, original: CGImage, points: [WearThisSAM2Tiny.Point]) throws -> Candidate {
            try gate.check(request)
            guard source >= acceptedSource else { throw CancellationError() }
            // A request can be enqueued just before its own source-advance message.
            advance(to: source, unload: false)
            var load: Double?, preprocess: Double?, encode: Double?
            if model == nil {
                guard let compiledModels,
                      FileManager.default.fileExists(atPath: compiledModels.appendingPathComponent("SAM2_1TinyImageEncoderFLOAT16.mlmodelc").path),
                      FileManager.default.fileExists(atPath: compiledModels.appendingPathComponent("SAM2_1TinyPromptEncoderFLOAT16.mlmodelc").path),
                      FileManager.default.fileExists(atPath: compiledModels.appendingPathComponent("SAM2_1TinyMaskDecoderFLOAT16.mlmodelc").path)
                else { throw Failure.missingModels }
                let loaded = try WearThisSAM2Tiny(compiledModels: compiledModels, computeUnits: computeUnits)
                try gate.check(request)
                model = loaded
                load = loaded.loadMilliseconds
            }
            guard let model else { throw Failure.missingModels }
            let reused = embedding != nil
            if !reused {
                let t = DispatchTime.now()
                let sourceTensor = try model.prepare(original)
                let prepared = DispatchTime.now()
                try gate.check(request)
                let result = try model.encode(sourceTensor)
                try gate.check(request)
                preprocess = elapsed(from: t, to: prepared)
                encode = elapsed(from: prepared, to: .now())
                embedding = result
            }
            guard let embedding else { throw Failure.originalNotPrepared }
            try gate.check(request)
            let t = DispatchTime.now()
            let mask = try model.predict(embedding, points: points)
            try gate.check(request)
            return Candidate(mask: mask, points: points, metrics: .init(modelLoadMilliseconds: load,
                preprocessMilliseconds: preprocess, imageEncodeMilliseconds: encode,
                promptMilliseconds: elapsed(from: t, to: .now()), reusedEmbedding: reused))
        }

        private func elapsed(from: DispatchTime, to: DispatchTime) -> Double {
            Double(to.uptimeNanoseconds - from.uptimeNanoseconds) / 1e6
        }
    }
}

#endif

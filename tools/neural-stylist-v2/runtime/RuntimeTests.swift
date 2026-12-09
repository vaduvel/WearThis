import Foundation

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    func increment() { lock.lock(); n += 1; lock.unlock() }
}
@main
struct RuntimeTests {
    static func main() async throws {
        var results: [String: Any] = [:]
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wearthis-runtime-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let testDirectory = tmp.appendingPathComponent("test")
        let calls = Counter()
        let x = [Float(1)] + [Float](repeating: 0, count: 767)
        let cache = try ExperimentalMarqoCache(directory: testDirectory, extract: { _ in calls.increment(); return x })
        let photo = Data([1, 2, 3])
        func make(_ id: String = "wardrobe-ID", _ bytes: Data = photo, _ mask: String? = nil, _ enc: String = "enc-1", _ pre: String = "pre-1") throws -> MarqoCacheKey {
            try .key(photoIdentity: id, preparedImage: bytes, acceptedMaskSHA256: mask, encoderRevision: enc, preprocessingRevision: pre)
        }
        let a = try make()
        async let v1 = cache.value(for: a, preparedImage: photo)
        async let v2 = cache.value(for: a, preparedImage: photo)
        let (one,two) = try await (v1,v2)
        precondition(one == two && one == x && calls.value == 1)
        let fresh = try ExperimentalMarqoCache(directory: testDirectory, extract: { _ in calls.increment(); return x })
        let persisted = try await fresh.value(for: a, preparedImage: photo)
        precondition(persisted == x && calls.value == 1)
        for (k, bytes) in [
            (try make("replacedID"), photo),
            (try make("wardrobe-ID", Data([3,3,3])), Data([3,3,3])),
            (try make("wardrobe-ID", photo, String(repeating: "a", count: 64)), photo),
            (try make("wardrobe-ID", photo, nil, "enc-2"), photo),
            (try make("wardrobe-ID", photo, nil, "enc-1", "pre-2"), photo)
        ] {
            precondition(k.digest != a.digest)
            _ = try await fresh.value(for: k, preparedImage: bytes)
        }
        precondition(calls.value == 6)
        do { _ = try await fresh.value(for: a, preparedImage: Data([9])); preconditionFailure("tampered prepared input passed") }
        catch MarqoCacheFailure.invalidPreparedImage { }
        let entryURL=testDirectory.appendingPathComponent(a.digest + ".json")
        try Data("{\"bad\":true}".utf8).write(to: entryURL, options: .atomic)
        _ = try await fresh.value(for: a, preparedImage: photo)
        precondition(calls.value == 7)
        let invalid = try ExperimentalMarqoCache(directory: tmp.appendingPathComponent("bad"), extract: { _ in [0] })
        do { _ = try await invalid.value(for: a, preparedImage: photo); preconditionFailure("wrong feature dimension passed") }
        catch MarqoCacheFailure.invalidVector { }
        let insecure = tmp.appendingPathComponent("insecure")
        try FileManager.default.createDirectory(at: insecure, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: insecure.path)
        do { _ = try ExperimentalMarqoCache(directory: insecure, extract: { _ in x }); preconditionFailure("public cache accepted") }
        catch MarqoCacheFailure.unsafeCacheDirectory { }
        let entryInfo = try FileManager.default.attributesOfItem(atPath: entryURL.path)
        precondition((entryInfo[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        results["cache"] = ["dedupConcurrent": true, "diskReopen": true, "cacheKeyInvalidations": 5, "rejectedTamperedImage": true, "corruptEntryReplaced": true, "vectorShapeRejected": true, "privateFileMode": "0600", "rejectsPublicCacheDirectory": true]

        func c(_ id: String, _ garments: [String], _ ok: Bool = true, _ band: Int = 0) -> NeuralCandidate<String> {
            .init(id:id, garmentIDs:garments, verifiedByPFIE:ok, priorityBand:band, payload:id)
        }
        let pool = [c("baseline", ["locked","top","shoe1"]), c("other", ["locked","top","shoe2"]),
                    c("blocked", ["locked","top","shoe3"], false),
                    c("noLock", ["top","shoe2","otherBottom"]),
                    c("excluded", ["locked","top","shoe4"]),
                    c("unavailable", ["locked","top","missing"]),
                    c("band2", ["locked","top","shoe3"], true, 1)]
        let request = PFIENeuralRequest(available: Set(["locked","top","shoe1","shoe2","shoe3","shoe4","otherBottom"]), locked: ["locked"], excluded: ["shoe4"])
        let off = PFIENeuralReranker.rank(pool, for:request) { _ in preconditionFailure("default called model") }
        precondition(off.route == .featureOff && off.ordered.map(\.id) == ["baseline","other","band2"])
        let enabled = PFIENeuralReranker.rank(pool, for:request, experimentalOptIn:true) { candidate in
            ["baseline":0, "other":1, "band2":99][candidate.id]
        }
        precondition(enabled.route == .fixedPoolReranked && enabled.ordered.map(\.id) == ["other","baseline","band2"])
        precondition(enabled.feasibleCount == 3 && enabled.suppliedCount == 7)
        let miss = PFIENeuralReranker.rank(pool, for:request, experimentalOptIn:true) { $0.id == "baseline" ? .nan : 1 }
        precondition(miss.route == .missingEvidence && miss.ordered.map(\.id) == off.ordered.map(\.id))
        let tied = PFIENeuralReranker.rank(pool, for:request, experimentalOptIn:true) { _ in 1 }
        precondition(tied.ordered.map(\.id) == off.ordered.map(\.id))
        let blockedRequest = PFIENeuralRequest(available:request.available, locked:["none"], excluded:[])
        precondition(PFIENeuralReranker.rank(pool, for:blockedRequest, experimentalOptIn:true) { _ in 1 }.route == .infeasibleLocks)
        results["route"] = ["featureDefaultOff":true, "explicitOptIn":true, "feasibleCount":3,
                            "poolCount":7, "guardedInvalidScores":true, "tasteBandsPreserved":true,
                            "stableTies":true, "hardLocksAvailabilityAndExclusions":true]
        #if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
        if (3...4).contains(CommandLine.arguments.count) {
            let path = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let sample = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            let start = Date()
            let provider = try FrozenMarqoExtractor(compiledModel: path)
            let loadMS = Date().timeIntervalSince(start) * 1_000
            let count = Counter()
            let real = try ExperimentalMarqoCache(directory: tmp.appendingPathComponent("real"), extract: { photo in
                count.increment(); return try provider.extract(photo)
            })
            let key = try MarqoCacheKey.key(photoIdentity: "synthetic-smoke", preparedImage: sample,
                                            encoderRevision: FrozenMarqoExtractor.encoderRevision,
                                            preprocessingRevision: FrozenMarqoExtractor.preprocessingRevision)
            let cold = Date()
            let vector = try await real.value(for:key, preparedImage:sample)
            let coldMS = Date().timeIntervalSince(cold) * 1_000
            let reopenedCache = try ExperimentalMarqoCache(directory: tmp.appendingPathComponent("real"), extract: { photo in
                count.increment(); return try provider.extract(photo)
            })
            let warm = Date()
            let reopened = try await reopenedCache.value(for:key, preparedImage:sample)
            let warmMS = Date().timeIntervalSince(warm) * 1_000
            precondition(vector == reopened && count.value == 1 && vector.count == 768)
            var nativeResult: [String: Any] = ["sourceRevision":FrozenMarqoExtractor.sourceRevision,"dimension":vector.count,
                                       "verifiedCompiledTree":true,"identicalCacheHit":true,"inferenceCalls":count.value,
                                       "verifiedModelLoadMS":loadMS,"firstPredictionAndDiskWriteMS":coldMS,"diskHitMS":warmMS,
                                       "norm":sqrt(vector.map { Double($0)*Double($0) }.reduce(0,+))]
            if CommandLine.arguments.count == 4 {
                struct Reference: Decodable { let sha256: String; let values: [Float] }
                let lines = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8).split(separator: "\n")
                let matches = try lines.map { try JSONDecoder().decode(Reference.self, from: Data($0.utf8)) }.filter { $0.sha256 == key.imageSHA256 }
                guard matches.count == 1, let reference = matches.first, reference.values.count == vector.count,
                      reference.values.allSatisfy(\.isFinite) else { throw CocoaError(.coderInvalidValue) }
                let ref = reference.values.map(Double.init)
                let actual = vector.map(Double.init)
                let numerator = zip(actual, ref).reduce(0.0) { $0 + $1.0 * $1.1 }
                let norms = sqrt(actual.reduce(0.0) { $0 + $1 * $1 } * ref.reduce(0.0) { $0 + $1 * $1 })
                let cosine = numerator / norms
                let maxAbs = zip(actual, ref).map { abs($0 - $1) }.max()!
                precondition(cosine > 0.9999 && maxAbs < 0.002, "Drift from archived real embedding")
                nativeResult["archiveByExactPhotoSHA"] = ["cosine": cosine, "maxAbs": maxAbs, "exactFloatEquality": vector == reference.values]
            }
            results["frozen_marqo"] = nativeResult
        }
        #endif
        let report = try JSONSerialization.data(withJSONObject:results, options:[.prettyPrinted,.sortedKeys])
        try FileHandle.standardOutput.write(contentsOf:report)
        print()
    }
}

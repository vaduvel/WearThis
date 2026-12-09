#if WEARTHIS_PRIVATE_BETA && canImport(WTMarqoNative)
import CoreML
import Accelerate
import Foundation
import CryptoKit

/// Host/experimental only. Uses the exact checked-in native preprocessing and the same pinned compiled model.
final class FrozenMarqoExtractor: @unchecked Sendable {
    enum Failure: Error { case modelIntegrity, tensorContract, invalidVector, thermal, tempWrite }
    static let sourceRevision = "c56244cc94f92419e8369fa71efdaf403b124ce8"
    static let encoderRevision = "marqo-fashionSigLIP-c56244c/fp16-cpu-gpu/canonical-r1"
    static let preprocessingRevision = "marqo-squash-bicubic-normalized-r1"
    private let model: MLModel
    private let workspace: MarqoBetaNativePreprocessor.Workspace
    private let lock = NSLock()

    init(compiledModel: URL) throws {
        guard Self.verifyModel(compiledModel) else { throw Failure.modelIntegrity }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndGPU
        model = try MLModel(contentsOf: compiledModel, configuration: configuration)
        guard let input = model.modelDescription.inputDescriptionsByName["pixel_values"]?.multiArrayConstraint,
              let output = model.modelDescription.outputDescriptionsByName["embedding"]?.multiArrayConstraint,
              input.shape.map(\.intValue) == [1,3,224,224], input.dataType == .float32,
              output.shape.map(\.intValue) == [1,768], output.dataType == .float32 else { throw Failure.tensorContract }
        workspace = try MarqoBetaNativePreprocessor.Workspace()
    }

    func extract(_ photo: Data) throws -> [Float] {
        try Task.checkCancellation()
        lock.lock(); defer { lock.unlock() }
        guard ![.serious, .critical].contains(ProcessInfo.processInfo.thermalState) else { throw Failure.thermal }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wearthis-marqo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("prepared.jpg")
        guard FileManager.default.createFile(atPath: file.path, contents: photo, attributes: [.posixPermissions: 0o600]) else {
            throw Failure.tempWrite
        }
        let pixels = try workspace.input(at: file, layout: .preparedOpaqueJPEG)
        let input = try MLDictionaryFeatureProvider(dictionary: ["pixel_values": MLFeatureValue(multiArray: pixels)])
        let prediction = try model.prediction(from: input)
        guard let embedding = prediction.featureValue(for: "embedding")?.multiArrayValue, embedding.count == 768 else {
            throw Failure.tensorContract
        }
        try Task.checkCancellation()
        guard ![.serious, .critical].contains(ProcessInfo.processInfo.thermalState) else { throw Failure.thermal }
        let result = (0..<768).map { embedding[$0].floatValue }
        let norm = sqrt(vDSP.dot(result, result))
        guard norm.isFinite, abs(norm-1) < 0.02 else { throw Failure.invalidVector }
        return result.map { $0 / norm }
    }

    static func verifyModel(_ url: URL) -> Bool {
        // Mirrors the exact compiled-tree pin in MarqoBetaProvider; no alternate assets or symlinks.
        let expected: [String:(Int,String)] = [
            "analytics/coremldata.bin": (243, "a699ba328415f1cd25ccda8bcdec9f97df6e0aa7e93f40c05bee863636684ff8"),
            "coremldata.bin": (383, "6e9b009f97ecb1e4a6f226349038de734b864b4fac527fe2c866bc8f21afcfcf"),
            "metadata.json": (2075, "8197cc5fe4da0ccd15484f82d73a50314cfbfd8c85c189cc68ec6ac88c5d9797"),
            "model.mil": (139854, "0707c8b026149b31fd96838adb0bbb841fadbf6200e9c6d2e3246162a3e777ba"),
            "weights/weight.bin": (184597568, "bb462328dbeaf8d162fb62b7ced120548ada28e2e3ee34269d7e0376280e1d6c")
        ]
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard let root = try? url.resourceValues(forKeys: keys), root.isDirectory == true, root.isSymbolicLink == false,
              let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return false }
        let prefix = url.standardizedFileURL.path + "/"
        var seen = Set<String>()
        for case let file as URL in all {
            let path = file.standardizedFileURL.path
            guard path.hasPrefix(prefix), let info = try? file.resourceValues(forKeys: keys), info.isSymbolicLink == false else { return false }
            let name = String(path.dropFirst(prefix.count))
            if info.isDirectory == true { if !["analytics", "weights"].contains(name) { return false }; continue }
            guard let e = expected[name], info.isRegularFile == true, info.fileSize == e.0,
                  seen.insert(name).inserted, digest(file, e.0) == e.1 else { return false }
        }
        return seen.count == expected.count
    }

    private static func digest(_ url: URL, _ length: Int) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var state=SHA256(); var count=0
        do {
            while let b = try file.read(upToCount: 1 << 20), !b.isEmpty {
                count += b.count
                guard !Task.isCancelled, count <= length else { return nil }
                state.update(data: b)
            }
        } catch { return nil }
        guard count == length else { return nil }
        return state.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
#endif

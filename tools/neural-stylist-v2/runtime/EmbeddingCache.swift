import Foundation
import CryptoKit
import Darwin

/// Research only. The caller supplies the approved prepared JPEG bytes; a cache hit never runs inference.
struct MarqoCacheKey: Codable, Equatable, Sendable {
    let photoIdentity: String
    let imageSHA256: String
    let acceptedMaskSHA256: String?
    let encoderRevision: String
    let preprocessingRevision: String

    static func sha(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    static func key(photoIdentity: String, preparedImage: Data, acceptedMaskSHA256: String? = nil,
                    encoderRevision: String, preprocessingRevision: String) throws -> Self {
        func token(_ token: String) -> Bool { (1...240).contains(token.utf8.count) && !token.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
        guard token(photoIdentity), token(encoderRevision), token(preprocessingRevision),
              (1...32_000_000).contains(preparedImage.count),
              acceptedMaskSHA256.map({ $0.count == 64 && $0.allSatisfy { "0123456789abcdef".contains($0) } }) != false
        else { throw MarqoCacheFailure.invalidKey }
        return .init(photoIdentity: photoIdentity, imageSHA256: sha(preparedImage),
                     acceptedMaskSHA256: acceptedMaskSHA256, encoderRevision: encoderRevision,
                     preprocessingRevision: preprocessingRevision)
    }

    var digest: String {
        let keys = [photoIdentity, imageSHA256, acceptedMaskSHA256 ?? "", encoderRevision, preprocessingRevision]
        return Self.sha(Data(keys.map { "\($0.utf8.count):\($0)" }.joined().utf8))
    }
}
enum MarqoCacheFailure: Error { case invalidKey, invalidVector, unsafeCacheDirectory, invalidPreparedImage }

actor ExperimentalMarqoCache {
    private struct Entry: Codable {
        let schema: String
        let key: MarqoCacheKey
        let values: [Float]
        let payloadSHA256: String
    }
    private let directory: URL
    private let extract: @Sendable (Data) throws -> [Float]
    private static let schema = "wearthis.neural-stylist.marqo-cache.v1"
    static let dimension = 768

    init(directory: URL, extract: @escaping @Sendable (Data) throws -> [Float]) throws {
        guard directory.isFileURL else { throw MarqoCacheFailure.unsafeCacheDirectory }
        self.directory = directory.standardizedFileURL
        self.extract = extract
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try self.directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let metadata = try FileManager.default.attributesOfItem(atPath: self.directory.path)
        guard attrs.isDirectory == true, attrs.isSymbolicLink == false,
              (metadata[.posixPermissions] as? NSNumber)?.intValue == 0o700,
              (metadata[.ownerAccountID] as? NSNumber)?.uint32Value == geteuid()
        else { throw MarqoCacheFailure.unsafeCacheDirectory }
    }

    /// Synchronous work inside the actor prevents duplicate same-process extraction for concurrent callers.
    /// Schedule prewarm/lazy retrieval away from the recommendation path; cache miss in ranking is fallback.
    func value(for key: MarqoCacheKey, preparedImage: Data) throws -> [Float] {
        try Task.checkCancellation()
        guard MarqoCacheKey.sha(preparedImage) == key.imageSHA256 else { throw MarqoCacheFailure.invalidPreparedImage }
        if let hit = lookup(key) { return hit }
        let values = try extract(preparedImage)
        try Task.checkCancellation()
        guard Self.valid(values) else { throw MarqoCacheFailure.invalidVector }
        let entry = Entry(schema: Self.schema, key: key, values: values, payloadSHA256: Self.payloadSHA(values))
        let dst = location(key)
        let tmp = directory.appendingPathComponent(".\(UUID().uuidString.lowercased()).tmp")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let payload = try JSONEncoder().encode(entry)
        guard FileManager.default.createFile(atPath: tmp.path, contents: payload, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // POSIX rename atomically replaces even a corrupt/untrusted file entry within the private cache.
        guard rename(tmp.path, dst.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return values
    }

    func lookup(_ key: MarqoCacheKey) -> [Float]? {
        let url = location(key)
        guard let a = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              a.isRegularFile == true, a.isSymbolicLink == false, let size = a.fileSize, (1...64_000).contains(size),
              let data = try? Data(contentsOf: url), data.count == size,
              let e = try? JSONDecoder().decode(Entry.self, from: data), e.schema == Self.schema,
              e.key == key, Self.valid(e.values), Self.payloadSHA(e.values) == e.payloadSHA256
        else { return nil }
        return e.values
    }
    private func location(_ key: MarqoCacheKey) -> URL { directory.appendingPathComponent(key.digest + ".json") }
    private static func valid(_ x: [Float]) -> Bool {
        guard x.count == dimension, x.allSatisfy(\.isFinite) else { return false }
        let norm = sqrt(x.reduce(0.0) { $0 + Double($1) * Double($1) })
        return norm.isFinite && abs(norm - 1) < 0.02
    }
    private static func payloadSHA(_ x: [Float]) -> String {
        var bytes = Data()
        for v in x {
            var bits = v.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { bytes.append(contentsOf: $0) }
        }
        return MarqoCacheKey.sha(bytes)
    }
}

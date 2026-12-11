import Foundation
import Testing
@testable import WearThis

struct WearThisGeminiTransportTests {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLjtAAAAABJRU5ErkJggg==")!

    private func transport(_ mode: String, photoModel: WearThisGeminiTransport.PhotoModel = .flashLite) -> WearThisGeminiTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Mock.self]
        return WearThisGeminiTransport(apiKey: "test-placeholder-" + mode, session: URLSession(configuration: config), photoModel: photoModel)
    }

    @Test func structuredFlashIgnoresThoughtAndDecodesEmptyAccents() async {
        let prediction = await transport("success").flash(image: png)
        #expect(prediction?.fields["category"] == "shirts")
        #expect(prediction?.fields["secondary"] == "")
        #expect(prediction?.fields["piece_count"] == "1")
    }

    @Test func actualDecisionPathPreservesConfidenceAndCanonicalAccentChoice() async {
        let decisions = await transport("success").decide(image: png, options: [
            "category": ["shirts", "sweaters"], "secondary": ["", "blue,white"]
        ])
        #expect(decisions["category"]?.value == "shirts")
        #expect(decisions["category"]?.confidence == 0.94)
        #expect(decisions["secondary"]?.value == "")
    }

    @Test func unifiedFlashUsesItsOwnDeadlineAndKeepsDecision1() async {
        let client = transport("unified-flash", photoModel: .flash)
        #expect(await client.flash(image: png)?.fields["category"] == "shirts")
        let decisions = await client.decide(image: png, options: ["category": ["shirts", "sweaters"]])
        #expect(decisions["category"]?.value == "shirts")
    }

    @Test func outfitEndpointReceivesStructuredInputAndCanVerifyItsConfiguredModel() async {
        let client = transport("outfit", photoModel: .flash)
        #expect(await client.verifyModel())
        let reply = await client.outfits(.init(inventory: #"{"wardrobe":[{"id":1},{"id":2}]}"#))
        #expect(reply?.proposals?.first?.pieces.map(\.role) == [.onePiece, .footwear])
        #expect(reply?.rateLimited == false)
    }

    @Test func comparisonSendsAnonymousFinalistsWithPhotosAndRequiresAPermutation() async throws {
        let photos = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: photos) }
        let url = photos.appendingPathComponent("foreground.png")
        try png.write(to: url)
        let top = Garment(category: .shirts, color: .white, fashionAttributes: .init(subtype: .dressShirt))
        let bottom = Garment(category: .trousers, color: .navy, fashionAttributes: .init(subtype: .tailoredTrousers))
        let first = Garment(category: .shoes, color: .brown, fashionAttributes: .init(subtype: .loafers))
        let second = Garment(category: .shoes, color: .black, fashionAttributes: .init(subtype: .loafers))
        let items = [top, bottom, first, second].map { FashionPiece($0) }
        let request = RecommendationRequest(context: .init(day: .today, occasion: .office, conditions: .init(allSeasons: true, exposure: .indoor)))
        let pack = try #require(ExpertKnowledgePack.bundled)
        let engine = UnifiedStylist(inventory: items, request: request, taste: .empty, wear: [],
                                    pack: pack, bank: nil, embeddings: [:])
        let rows = engine.reviewExisting([[items[0], items[1], items[2]], [items[0], items[1], items[3]]])
        let sources = Dictionary(uniqueKeysWithValues: items.map { ($0.id, url) })
        let comparison = try #require(GeminiOutfitComparison(rows, request: request, photoURLs: sources, taste: .empty))
        #expect(comparison.photos.count == 4)
        #expect(items.allSatisfy { !comparison.brief.contains($0.id.uuidString) })
        #expect(!comparison.brief.contains("score") && !comparison.brief.contains("source"))
        var partial = sources
        partial.removeValue(forKey: first.id)
        #expect(GeminiOutfitComparison(rows, request: request, photoURLs: partial, taste: .empty) == nil)
        let answer = try #require(await transport("finalists", photoModel: .flash).compareOutfits(comparison))
        let ranked = try #require(comparison.resolve(answer))
        #expect(Set(ranked) == Set(rows.map(\.result.outfit.pieces)))
        #expect(comparison.resolve(.init(ranked: [1, 1])) == nil)
        #expect(comparison.resolve(.init(ranked: [1, 9])) == nil)
        #expect(comparison.resolve(.init(ranked: [1])) == nil)
        #expect(comparison.resolve(.init(ranked: [])) == nil)
        #expect(comparison.resolve(.init(ranked: [1, 2], rateLimited: true)) == nil)
        let limited = await transport("limit", photoModel: .flash).compareOutfits(comparison)
        #expect(limited?.rateLimited == true && limited?.retryAt != nil)
    }

    @Test func provider429DistinguishesDailyFromMinuteQuota() throws {
        let formatter = ISO8601DateFormatter()
        let now = try #require(formatter.date(from: "2026-12-11T22:00:00Z"))
        let window = Data(#"{"error":{"details":[{"violations":[{"quotaId":"GenerateRequestsPerMinutePerProjectPerModel-FreeTier"}]},{"retryDelay":"90s"}]}}"#.utf8)
        let daily = Data(#"{"error":{"details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}"#.utf8)
        #expect(WearThisGeminiTransport.rateLimitRetryDate(retryAfter: "25", payload: window, now: now)
                == now.addingTimeInterval(90))
        #expect(WearThisGeminiTransport.rateLimitRetryDate(retryAfter: "75", payload: Data(), now: now)
                == now.addingTimeInterval(75))
        #expect(WearThisGeminiTransport.rateLimitRetryDate(retryAfter: nil, payload: daily, now: now)
                == formatter.date(from: "2026-12-12T08:00:00Z"))
    }

    @Test func rateLimitAndTimeoutAreLocalFallbackSignals() async {
        let limited = await transport("limit").flash(image: png)
        #expect(limited?.rateLimited == true)
        let decision = await transport("limit").decide(image: png, options: ["primary": ["white"]])
        #expect(decision["primary"]?.rateLimited == true)
        #expect(await transport("timeout").flash(image: png) == nil)
        #expect(await transport("success").flash(image: Data([1, 2, 3])) == nil)
    }

    private actor Budget {
        private var stopped = false
        private(set) var requests: [Bool] = []
        let available: Bool

        init(available: Bool = true) { self.available = available }

        func reserve(_ decision: Bool) -> WearThisGeminiFailover.Reservation {
            if stopped { return .providerStopped }
            guard available else { return .limitReached }
            requests.append(decision)
            return .allowed
        }

        func stop() { stopped = true }
    }

    private func project(_ mode: String, budget: Budget, isCurrent: Bool = true) -> WearThisGeminiFailover.Project {
        .init(recognizer: transport(mode), isCurrent: { isCurrent },
              reserve: { await budget.reserve($0) }, stop: { _ in await budget.stop() })
    }

    @Test func http429SwitchesFlashAndDecisionToTheBackupProject() async {
        let primary = Budget(), backup = Budget()
        let runtime = WearThisGeminiFailover(primary: project("limit", budget: primary),
                                             backup: project("success", budget: backup))
        #expect(await runtime.flash(image: png)?.fields["category"] == "shirts")
        #expect(await runtime.decide(image: png, options: ["category": ["shirts"]])["category"]?.value == "shirts")
        #expect(await primary.requests == [false])
        #expect(await backup.requests == [false, true])
    }

    @Test func decisionCanTriggerFailoverIndependently() async {
        let primary = Budget(), backup = Budget()
        let runtime = WearThisGeminiFailover(primary: project("limit", budget: primary),
                                             backup: project("success", budget: backup))
        #expect(await runtime.decide(image: png, options: ["category": ["shirts"]])["category"]?.value == "shirts")
        #expect(await primary.requests == [true])
        #expect(await backup.requests == [true])
    }

    @Test func ordinaryFailuresAndLocalBudgetDoNotUseTheBackup() async {
        let backup = Budget()
        for mode in ["success", "denied", "timeout"] {
            let runtime = WearThisGeminiFailover(primary: project(mode, budget: Budget()),
                                                 backup: project("success", budget: backup))
            let result = await runtime.flash(image: png)
            #expect((result != nil) == (mode == "success"))
        }
        let exhaustedLocally = WearThisGeminiFailover(primary: project("success", budget: Budget(available: false)),
                                                      backup: project("success", budget: backup))
        #expect(await exhaustedLocally.flash(image: png) == nil)
        #expect(await backup.requests.isEmpty)
    }

    @Test func expiredBackupIsSkippedAndDouble429StopsBothProjects() async {
        let expired = Budget()
        let expiredRuntime = WearThisGeminiFailover(primary: project("limit", budget: Budget()),
                                                    backup: project("success", budget: expired, isCurrent: false))
        #expect(await expiredRuntime.flash(image: png)?.rateLimited == true)
        #expect(await expired.requests.isEmpty)

        let primary = Budget(), backup = Budget()
        let limited = WearThisGeminiFailover(primary: project("limit", budget: primary),
                                             backup: project("limit", budget: backup))
        #expect(await limited.flash(image: png)?.rateLimited == true)
        #expect(await limited.flash(image: png) == nil)
        #expect(await primary.requests == [false])
        #expect(await backup.requests == [false])
    }

    private final class Mock: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            guard let url = request.url, url.host == "generativelanguage.googleapis.com",
                  let key = request.value(forHTTPHeaderField: "x-goog-api-key"), key.hasPrefix("test-placeholder-") else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let mode = String(key.dropFirst("test-placeholder-".count))
            if mode == "timeout" {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let unified = mode == "unified-flash" || mode == "outfit" || mode == "finalists"
            let photoModel = unified ? "gemini-3.6-flash" : "gemini-3.1-flash-lite"
            let check = request.httpMethod == "GET" && url.path == "/v1beta/models/\(photoModel)" && request.httpBody == nil
            let flash = (url.path == "/v1beta/models/\(photoModel):generateContent"
                && request.timeoutInterval == (unified ? 12 : 2)) ||
                (mode == "limit" && url.path == "/v1beta/models/gemini-3.6-flash:generateContent" && request.timeoutInterval == 12)
            let decision = url.path == "/v1beta/decisions" && request.timeoutInterval <= 2
            guard check || ((flash || decision) && request.httpMethod == "POST"
                && request.value(forHTTPHeaderField: "Content-Type") == "application/json") else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let object: [String: Any]
            if mode == "limit" { object = [:] }
            else if check {
                object = ["name": "models/\(photoModel)", "supportedGenerationMethods": ["generateContent"]]
            }
            else if mode == "outfit" {
                object = ["candidates": [["finishReason": "STOP", "content": ["parts": [
                    ["text": "hidden thought", "thought": true],
                    ["text": #"{"proposals":[{"pieces":[{"id":1,"role":"onePiece"},{"id":2,"role":"footwear"}]}]}"#]
                ]]]]]
            }
            else if mode == "finalists" {
                guard let payload = structuredPayload(),
                      let config = payload["generationConfig"] as? [String: Any],
                      let schema = config["responseSchema"] as? [String: Any],
                      schema["required"] as? [String] == ["ranked"],
                      let parts = (payload["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]],
                      parts.filter({ $0["inlineData"] != nil }).count == 4 else {
                    client?.urlProtocol(self, didFailWithError: URLError(.cannotDecodeContentData))
                    return
                }
                object = ["candidates": [["finishReason": "STOP", "content": ["parts": [
                    ["text": "hidden thought", "thought": true], ["text": #"{"ranked":"#], ["text": "[2,1]}"]
                ]]]]]
            }
            else if flash {
                object = ["candidates": [["finishReason": "STOP", "content": ["parts": [
                    ["text": "hidden thought", "thought": true],
                    ["text": #"{"category":"shirts","primary":"white","secondary":[],"piece_count":1}"#]
                ]]]]]
            } else {
                object = ["answers": [
                    "category": ["choice": "shirts", "confidence": 0.94],
                    "secondary": ["choice": "set_0", "confidence": 0.88]
                ]]
            }
            let status = switch mode {
            case "limit": 429
            case "denied": 403
            default: 200
            }
            guard let response = HTTPURLResponse(url: url, statusCode: status,
                                                 httpVersion: nil, headerFields: nil),
                  let data = try? JSONSerialization.data(withJSONObject: object) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }

        private func structuredPayload() -> [String: Any]? {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 8192)
                while stream.hasBytesAvailable {
                    let length = stream.read(&buffer, maxLength: buffer.count)
                    guard length > 0 else { break }
                    data.append(contentsOf: buffer.prefix(length))
                }
            }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
    }
}

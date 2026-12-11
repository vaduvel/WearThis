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

    @Test func rateLimitAndTimeoutAreLocalFallbackSignals() async {
        let limited = await transport("limit").flash(image: png)
        #expect(limited?.rateLimited == true)
        let decision = await transport("limit").decide(image: png, options: ["primary": ["white"]])
        #expect(decision["primary"]?.rateLimited == true)
        #expect(await transport("timeout").flash(image: png) == nil)
        #expect(await transport("success").flash(image: Data([1, 2, 3])) == nil)
    }

    private final class Mock: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            guard let url = request.url, url.host == "generativelanguage.googleapis.com",
                  request.httpMethod == "POST",
                  let key = request.value(forHTTPHeaderField: "x-goog-api-key"), key.hasPrefix("test-placeholder-"),
                  request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let mode = String(key.dropFirst("test-placeholder-".count))
            if mode == "timeout" {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let unified = mode == "unified-flash"
            let photoModel = unified ? "gemini-3.6-flash" : "gemini-3.1-flash-lite"
            let flash = url.path == "/v1beta/models/\(photoModel):generateContent"
                && request.timeoutInterval == (unified ? 12 : 2)
            let decision = url.path == "/v1beta/decisions" && request.timeoutInterval <= 2
            guard flash || decision else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let object: [String: Any]
            if mode == "limit" { object = [:] }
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
            guard let response = HTTPURLResponse(url: url, statusCode: mode == "limit" ? 429 : 200,
                                                 httpVersion: nil, headerFields: nil),
                  let data = try? JSONSerialization.data(withJSONObject: object) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

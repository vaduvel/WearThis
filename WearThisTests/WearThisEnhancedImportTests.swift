import CryptoKit
import Foundation
import Testing
import UIKit
@testable import WearThis

@MainActor
struct WearThisEnhancedImportTests {
    private actor Probe: WearThisCloudRecognition {
        var flashes = 0
        var decisions = 0
        var released = false
        var lastOptions: [String: [String]] = [:]
        let result: WearThisCloudPrediction?
        let delay: Bool
        init(result: WearThisCloudPrediction?, delay: Bool = false) { self.result = result; self.delay = delay }
        func flash(image: Data) async -> WearThisCloudPrediction? {
            flashes += 1
            if delay {
                while !released && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            }
            return Task.isCancelled ? nil : result
        }
        func decide(image: Data, options: [String: [String]]) async -> [String: WearThisCloudDecision] {
            decisions += 1
            lastOptions = options
            return ["category": .init(value: "shirts", confidence: 0.94)]
        }
        func release() { released = true }
    }

    private func photos(_ color: UIColor) throws -> PreparedGarmentPhoto {
        let photo = UIGraphicsImageRenderer(size: .init(width: 96, height: 128)).image { context in
            color.setFill()
            context.fill(.init(x: 8, y: 8, width: 80, height: 112))
        }
        return try .init(original: #require(photo.jpegData(compressionQuality: 0.8)),
                         cutout: #require(photo.pngData()))
    }
    private func context(_ probe: Probe) -> GarmentImportContext {
        .init(analyzer: .init(provider: FashionCLIPProvider(enabled: false)),
              enhanced: .init(recognizer: probe, authorizationIsCurrent: { true }))
    }
    private func eventually(_ condition: () async -> Bool) async throws {
        for _ in 0..<90 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Timed out waiting for the local test condition")
    }

    @Test func eligibilityReceiptBindsTheExactCredentialAndExpires() throws {
        let issuer = Curve25519.Signing.PrivateKey()
        let key = "test-only-google-credential"
        let fingerprint = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let timestamp = Int64(1_800_000_000)
        let payload = try JSONSerialization.data(withJSONObject: [
            "version":1, "purpose":"google-gemini-free-tier", "audience":"ro.wearthis.ios.beta",
            "projectID":"gen-lang-client-123456", "region":"RO", "keySHA256":fingerprint,
            "freeTierVerified":true, "billingDisabledVerified":true, "imageProcessingPermitted":true,
            "flashRequestsPerDay":500, "decisionRequestsPerDay":10000,
            "verifiedAt":timestamp, "expiresAt":timestamp+3600
        ])
        let envelope = try JSONSerialization.data(withJSONObject: [
            "payload":payload.base64EncodedString(), "signature":try issuer.signature(for: payload).base64EncodedString()
        ])
        let encoded = String(decoding: envelope, as: UTF8.self)
        let pub = issuer.publicKey.rawRepresentation
        let now = Date(timeIntervalSince1970: Double(timestamp + 1))
        #expect(WearThisEnhancedSettings.verify(encoded, apiKey: key, issuer: pub, now: now)?.flashRequestsPerDay == 500)
        #expect(WearThisEnhancedSettings.verify(encoded, apiKey: key, issuer: pub, now: now, audience: UnifiedRuntime.bundleID) == nil)
        var unified = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        unified["audience"] = UnifiedRuntime.bundleID
        func signed(_ fields: [String: Any]) throws -> String {
            let bytes = try JSONSerialization.data(withJSONObject: fields)
            let envelope = try JSONSerialization.data(withJSONObject: [
                "payload": bytes.base64EncodedString(),
                "signature": try issuer.signature(for: bytes).base64EncodedString()
            ])
            return String(decoding: envelope, as: UTF8.self)
        }
        let uncheckedFreeQuota = try signed(unified)
        #expect(WearThisEnhancedSettings.verify(uncheckedFreeQuota, apiKey: key, issuer: pub, now: now,
                                               audience: UnifiedRuntime.bundleID) == nil)
        unified["modelQuotaVerified"] = true
        unified["billingEnabledVerified"] = false
        let freeUnified = try signed(unified)
        #expect(WearThisEnhancedSettings.verify(freeUnified, apiKey: key, issuer: pub, now: now,
                                               audience: UnifiedRuntime.bundleID)?.flashRequestsPerDay == 500)
        #expect(WearThisEnhancedSettings.verify(freeUnified, apiKey: key, issuer: pub, now: now) == nil)
        #expect(WearThisEnhancedSettings.verify(freeUnified, apiKey: key + "-wrong", issuer: pub, now: now,
                                               audience: UnifiedRuntime.bundleID) == nil)
        unified.removeValue(forKey: "billingEnabledVerified")
        unified.removeValue(forKey: "billingDisabledVerified")
        let freeWithoutBillingFields = try signed(unified)
        #expect(WearThisEnhancedSettings.verify(freeWithoutBillingFields, apiKey: key, issuer: pub, now: now,
                                               audience: UnifiedRuntime.bundleID) != nil)
        unified["imageProcessingPermitted"] = false
        let noImagePermission = try signed(unified)
        #expect(WearThisEnhancedSettings.verify(noImagePermission, apiKey: key, issuer: pub, now: now,
                                               audience: UnifiedRuntime.bundleID) == nil)
        unified["imageProcessingPermitted"] = true
        unified["purpose"] = "google-gemini-paid"
        unified["billingEnabledVerified"] = true
        unified.removeValue(forKey: "freeTierVerified")
        let paidUnified = try signed(unified)
        #expect(WearThisEnhancedSettings.verify(paidUnified, apiKey: key, issuer: pub, now: now) == nil)
        #expect(WearThisEnhancedSettings.verify(paidUnified, apiKey: key, issuer: pub, now: now,
                                               audience: UnifiedRuntime.bundleID)?.flashRequestsPerDay == 500)
        #expect(WearThisEnhancedSettings.verify(encoded, apiKey: key + "-wrong", issuer: pub, now: now) == nil)
        #expect(WearThisEnhancedSettings.verify(encoded, apiKey: key, issuer: pub,
                                               now: Date(timeIntervalSince1970: Double(timestamp + 3600))) == nil)
        #expect(WearThisEnhancedSettings.verify(encoded, apiKey: key,
                                               issuer: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation,
                                               now: now) == nil)
    }

    @Test func batchStoresEnrichmentFromCloudAndFeedsLocalPFIEWithoutOutfitAPICalls() async throws {
        let probe = Probe(result: .init(fields: ["category": "shirts", "piece_count": "1",
            "material": "knit", "pattern": "stripes", "silhouette": "relaxed",
            "length": "cropped", "secondary": "yellow"]))
        let batch = GarmentImportBatch()
        let x = try photos(.blue), y = try photos(.green)
        await batch.add([.init { x }, .init { y }], category: .shirts, context: context(probe))
        #expect(batch.readyCount == 2)
        try await eventually { batch.entries.allSatisfy { $0.draft.garment.fashionAttributes?.material == "knit" } }

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        #expect(try batch.save(to: store) == 2)
        let reopened = WardrobeStore(directory: directory)
        #expect(reopened.garments.map { $0.fashionAttributes?.material } == ["knit", "knit"])
        let piece = try #require(reopened.garments.first.map { FashionPiece($0) })
        #expect(piece.pattern == .stripes && piece.silhouette == .relaxed && piece.length == .cropped)
        #expect(piece.texture == .knit)
        _ = OutfitRecommender(wardrobe: reopened.garments).suggestions(for: .office)
        #expect(await probe.flashes == 2)
        #expect(await probe.decisions == 2)
        #expect(await probe.lastOptions.keys.sorted() == ["piece_count"])
    }

    @Test func pendingCloudNeverBlocksSingleSaveOrAppliesToASavedItem() async throws {
        let probe = Probe(result: .init(fields: ["category": "shirts","piece_count": "1","material": "knit"]), delay: true)
        let batch = GarmentImportBatch()
        let x = try photos(.blue)
        await batch.add([.init { x }], category: .shirts, context: context(probe))
        try await eventually { await probe.flashes == 1 }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WardrobeStore(directory: directory)
        #expect(batch.readyCount == 1)
        #expect(try batch.save(to: store) == 1)
        await probe.release()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.garments.first?.fashionAttributes?.material == nil)
        #expect(batch.entries.isEmpty)
    }

    @Test func exhaustedQuotaPreservesLocalDraftAndNeverInvokesDecision() async throws {
        let probe = Probe(result: .init(fields: [:], rateLimited: true))
        let batch = GarmentImportBatch()
        let x = try photos(.blue)
        await batch.add([.init { x }], category: .shirts, context: context(probe))
        try await eventually { await probe.flashes == 1 }
        #expect(batch.readyCount == 1)
        #expect(batch.entries.first?.draft.garment.category == .shirts)
        #expect(await probe.decisions == 0)
    }

    @Test func flashUnavailableStillRunsIndependentDecisionWhenAllowed() async throws {
        let probe = Probe(result: nil)
        let batch = GarmentImportBatch()
        let x = try photos(.blue)
        await batch.add([.init { x }], category: .shirts, context: context(probe))
        try await eventually { await probe.decisions == 1 }
        #expect(await probe.lastOptions.keys.sorted() == ["piece_count"])
        #expect(batch.readyCount == 1)
    }

    @Test func decisionCanDetectMultiplePiecesWhenFlashProposesOne() {
        let draft = GarmentAttributeDraft(garment: Garment(category: .shirts, color: .blue))
        let flash = ["piece_count": "1", "category": "shirts", "material": "knit"]
        let certain = WearThisEnhancedProposal.fuse(flash, decisions: [
            "piece_count": .init(value: "two", confidence: 0.94)
        ], local: draft)
        #expect(certain.multiple && certain.values.isEmpty)
        let uncertain = WearThisEnhancedProposal.fuse(flash, decisions: [
            "piece_count": .init(value: "two", confidence: 0.64)
        ], local: draft)
        #expect(!uncertain.multiple && uncertain.values[.material] == "knit")
    }

    @Test func categoryConflictUsesOnlyAnOfferedConfidentChoiceAndProtectsManualValues() async throws {
        let evidence = GarmentVisualEvidence(photoRevision: UUID(), digest: "test-enhanced-contract", vector: nil)
        let observation = MarqoBetaObservation(modelRevision: "test", recognitionScores: [
            .init(group: "category", label: "trousers", score: 0.5),
            .init(group: "category", label: "shirts", score: 0.3),
            .init(group: "subtype", label: "jeans", score: 0.4)
        ], semanticColorScores: [.init(group: "color", label: "black", score: 0.6)])
        var draft = GarmentAttributeDraft(garment: Garment(category: .unknown, color: .other))
        draft.updateAssessment(.init(evidence: evidence, scores: [], palette: [], paletteEstimated: true,
                                     betaObservation: observation), apply: true)
        let probe = Probe(result: nil)
        let runtime = WearThisEnhancedImport(recognizer: probe, authorizationIsCurrent: { true })
        let flash = WearThisCloudPrediction(fields: ["piece_count": "1", "category": "shirts",
                                                     "subtype": "blouse", "primary": "red", "pattern": "stripes"])
        let proposed = try #require(await runtime.resolve(flash, image: Data([1]), local: draft))
        #expect(await probe.decisions == 1)
        var manual = draft.garment
        manual.fashionAttributes?.pattern = .checks
        draft.edit(manual)
        draft.applyEnhanced(proposed, revision: UUID())
        #expect(draft.garment.category == .trousers)
        draft.applyEnhanced(proposed, revision: evidence.photoRevision)
        #expect(draft.garment.category == .shirts)
        #expect(draft.garment.fashionAttributes?.subtype == .blouse)
        #expect(draft.garment.color == .black)
        #expect(draft.garment.fashionAttributes?.pattern == .checks)
    }
}

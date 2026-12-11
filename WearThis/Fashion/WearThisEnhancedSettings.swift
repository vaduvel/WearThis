import CryptoKit
import Foundation
import LocalAuthentication
import Security
import SwiftUI

/// The app cannot infer Google project billing, quota, jurisdiction or eligibility
/// from an API key, iOS region, or the user's consent. Only a short-lived receipt
/// from a provisioner the Beta build explicitly trusts can authorize this path.
/// Eligibility refers to the exact internal owner/developer deployment, not
/// availability to app customers. An ISO country field identifies the review;
/// locale and country alone are not authorization or categorical rejection.
enum WearThisEnhancedSettings {
    static let bundleID = "ro.wearthis.ios.beta"
    static let issuerInfoKey = "WearThisEnhancedEligibilityIssuerPublicKey"
    static let receiptInfoKey = "WearThisEnhancedEligibilityReceipt"
    static let consentVersion = 2

    struct Authorization: Sendable, CustomDebugStringConvertible {
        let apiKey: String
        let projectID: String
        let flashRequestsPerDay: Int
        let decisionRequestsPerDay: Int
        let photoModel: WearThisGeminiTransport.PhotoModel
        fileprivate let generation: UUID

        var debugDescription: String { "WearThis Enhanced authorization (redacted)" }
    }

    struct Eligibility: Decodable, Sendable {
        let version: Int
        let purpose: String
        let audience: String
        let projectID: String
        let region: String
        let keySHA256: String
        let freeTierVerified: Bool?
        let billingDisabledVerified: Bool?
        let billingEnabledVerified: Bool?
        let imageProcessingPermitted: Bool
        let modelQuotaVerified: Bool?
        let flashRequestsPerDay: Int
        let decisionRequestsPerDay: Int
        let verifiedAt: Int64
        let expiresAt: Int64
    }

    private struct SignedReceipt: Decodable {
        let payload: String
        let signature: String
    }

    private struct Configuration: Codable {
        let key: String
        let signedReceipt: String
        var consent: Int?
        var generation: UUID
    }

    enum State: Equatable {
        case local, ready, enhanced, unavailable
    }

    enum Failure: Error {
        case ineligible, keyMismatch, locked, storage
    }

    private static let account = "google-config-v1"

    private static var authorizedAudience: String? {
        #if WEARTHIS_PRIVATE_BETA
        if Bundle.main.bundleIdentifier == bundleID { return bundleID }
        #if WEARTHIS_UNIFIED
        if UnifiedRuntime.enabled { return UnifiedRuntime.bundleID }
        #endif
        #endif
        return nil
    }

    static var availableInBuild: Bool { authorizedAudience != nil }

    private static var trustedIssuer: Data? {
        guard availableInBuild,
              let value = Bundle.main.object(forInfoDictionaryKey: issuerInfoKey) as? String,
              let bytes = Data(base64Encoded: value), bytes.count == 32 else { return nil }
        return bytes
    }

    /// The caller must take a snapshot immediately before a single permitted
    /// request, and recheck it before submitting and before using a late reply.
    /// No API key is returned in Local mode or on any eligibility failure.
    static func snapshot() -> Authorization? {
        guard let audience = authorizedAudience, let issuer = trustedIssuer, let config = load(),
              config.consent == consentVersion,
              let receipt = verify(config.signedReceipt, apiKey: config.key, issuer: issuer, audience: audience) else { return nil }
        return .init(apiKey: config.key, projectID: receipt.projectID,
                     flashRequestsPerDay: receipt.flashRequestsPerDay,
                     decisionRequestsPerDay: receipt.decisionRequestsPerDay,
                     photoModel: audience == UnifiedRuntime.bundleID ? .flash : .flashLite, generation: config.generation)
    }

    static func isCurrent(_ authorization: Authorization) -> Bool {
        guard let latest = snapshot() else { return false }
        return latest.generation == authorization.generation && latest.projectID == authorization.projectID
    }

    private static var bundledReceipt: String? {
        guard availableInBuild else { return nil }
        return Bundle.main.object(forInfoDictionaryKey: receiptInfoKey) as? String
    }
    static var hasTrustedIssuer: Bool { trustedIssuer != nil }
    static var hasBundledReceipt: Bool { bundledReceipt != nil }
    static var hasSavedConsent: Bool { load()?.consent == consentVersion }

    static func state() -> State {
        guard let audience = authorizedAudience, let issuer = trustedIssuer else { return .unavailable }
        guard let config = load() else { return .local }
        guard verify(config.signedReceipt, apiKey: config.key, issuer: issuer, audience: audience) != nil else { return .unavailable }
        return config.consent == consentVersion ? .enhanced : .ready
    }

    /// Pure verifier test seam. The runtime always gets its trust anchor from the
    /// exact compiled bundle, never from imported receipt data or the UI.
    static func verify(_ envelope: String, apiKey: String, issuer: Data,
                       now: Date = Date(), audience: String = bundleID) -> Eligibility? {
        guard let eligibility = verifiedEligibility(envelope, issuer: issuer, audience: audience, now: now),
              matchesKey(apiKey, eligibility: eligibility) else { return nil }
        return eligibility
    }

    private static func matchesKey(_ apiKey: String, eligibility: Eligibility) -> Bool {
        (1...256).contains(apiKey.utf8.count) && apiKey.utf8.allSatisfy({ (33...126).contains($0) })
            && eligibility.keySHA256 == SHA256.hash(data: Data(apiKey.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func verifiedEligibility(_ envelope: String, issuer: Data, audience: String, now: Date = Date()) -> Eligibility? {
        guard envelope.utf8.count <= 16_384,
              let data = envelope.data(using: .utf8),
              let signed = try? JSONDecoder().decode(SignedReceipt.self, from: data),
              let payload = Data(base64Encoded: signed.payload), payload.count <= 4_096,
              let signature = Data(base64Encoded: signed.signature), signature.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: issuer),
              key.isValidSignature(signature, for: payload),
              let result = try? JSONDecoder().decode(Eligibility.self, from: payload),
              result.version == 1, result.audience == audience,
              result.projectID.range(of: #"^[a-z][a-z0-9-]{4,28}[a-z0-9]$"#, options: .regularExpression) != nil,
              result.region.range(of: #"^[A-Z]{2}$"#, options: .regularExpression) != nil,
              (1...10_000).contains(result.flashRequestsPerDay),
              (1...10_000).contains(result.decisionRequestsPerDay),
              result.imageProcessingPermitted,
              result.keySHA256.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
        else { return nil }
        switch audience {
        case bundleID:
            guard result.purpose == "google-gemini-free-tier", result.freeTierVerified == true,
                  result.billingDisabledVerified == true, result.billingEnabledVerified != true else { return nil }
        case UnifiedRuntime.bundleID:
            guard result.purpose == "google-gemini-paid", result.billingEnabledVerified == true,
                  result.billingDisabledVerified != true, result.modelQuotaVerified == true else { return nil }
        default:
            return nil
        }
        let issued = TimeInterval(result.verifiedAt), expires = TimeInterval(result.expiresAt)
        let current = now.timeIntervalSince1970
        guard issued <= current + 60, expires > current, expires > issued, expires - issued <= 7 * 86_400 else { return nil }
        return result
    }

    @MainActor static func authenticateOwner() async -> Bool {
        guard availableInBuild else { return false }
        let context = LAContext()
        context.localizedCancelTitle = "Renunță"
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                       localizedReason: "Deblochează configurarea privată WearThis.")) == true
    }

    /// Reachable only from the foreground setup unlocked by device-owner authentication.
    /// The private build supplies its project receipt directly; the user never copies it.
    @MainActor fileprivate static func saveCredentials(key: String, receipt: String) throws {
        let candidateKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateReceipt = bundledReceipt ?? receipt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let audience = authorizedAudience, let issuer = trustedIssuer,
              let verified = verifiedEligibility(candidateReceipt, issuer: issuer, audience: audience) else { throw Failure.ineligible }
        guard matchesKey(candidateKey, eligibility: verified) else { throw Failure.keyMismatch }
        try store(.init(key: candidateKey, signedReceipt: candidateReceipt, consent: nil, generation: UUID()))
    }

    @MainActor fileprivate static func setEnhanced(_ enable: Bool) async throws {
        guard let audience = authorizedAudience else { throw Failure.locked }
        if audience == bundleID, !(await authenticateOwner()) { throw Failure.locked }
        guard var config = load() else {
            if enable { throw Failure.ineligible }
            return
        }
        if enable {
            guard let issuer = trustedIssuer, verify(config.signedReceipt, apiKey: config.key, issuer: issuer, audience: audience) != nil
            else { throw Failure.ineligible }
        }
        config.consent = enable ? consentVersion : nil
        config.generation = UUID()
        try store(config)
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (authorizedAudience ?? bundleID) + ".enhanced",
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    private static func load() -> Configuration? {
        guard availableInBuild else { return nil }
        var copy = query
        copy[kSecReturnData as String] = true
        copy[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(copy as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data, bytes.count <= 20_000 else { return nil }
        return try? JSONDecoder().decode(Configuration.self, from: bytes)
    }

    private static func store(_ config: Configuration) throws {
        guard availableInBuild else { throw Failure.ineligible }
        let bytes = try JSONEncoder().encode(config)
        let update = [kSecValueData as String: bytes]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Failure.storage }
        var create = query
        create[kSecValueData as String] = bytes
        create[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(create as CFDictionary, nil) == errSecSuccess else { throw Failure.storage }
    }
}

struct WearThisEnhancedSettingsCard: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var unlocked = false
    @State private var state: WearThisEnhancedSettings.State = .local
    @State private var hasSavedConsent = false
    @State private var key = ""
    @State private var signedReceipt = ""
    @State private var consent = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        SmartImportCard {
            Label("Analiză foto privată", systemImage: "lock")
                .font(.headline)
            Text("Modul Local este implicit. Funcțiile de bază nu au nevoie de internet.")
                .font(.subheadline)
                .foregroundStyle(WearStyle.secondary)
            if unlocked {
                LabeledContent("Mod", value: state == .enhanced ? "Îmbunătățit" : "Local")
                    .accessibilityIdentifier("enhanced-current-mode")
                if hasSavedConsent {
                    Button("Revino la Local", systemImage: "iphone") {
                        perform { try await WearThisEnhancedSettings.setEnhanced(false) }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("enhanced-return-local")
                } else {
                    if state == .ready {
                        Button("Activează modul Îmbunătățit", systemImage: "sparkles") { consent = true }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("enhanced-consent-open")
                    }
                    if WearThisEnhancedSettings.hasTrustedIssuer {
                        DisclosureGroup("Configurarea proprietarului") {
                            Text(WearThisEnhancedSettings.hasBundledReceipt
                                 ? "Proiectul WearThis este verificat. Introdu doar cheia API."
                                 : "Este necesară o dovadă semnată pentru proiectul verificat.")
                                .font(.subheadline)
                                .foregroundStyle(WearStyle.secondary)
                            SecureField("Cheie API Google", text: $key)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("enhanced-key")
                            if !WearThisEnhancedSettings.hasBundledReceipt {
                                TextField("Dovadă semnată", text: $signedReceipt, axis: .vertical)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .lineLimit(1...4)
                                    .accessibilityIdentifier("enhanced-receipt")
                            }
                            Button("Salvează cheia") {
                                let candidateKey = key, candidateReceipt = signedReceipt
                                perform {
                                    guard unlocked, scenePhase == .active else { throw WearThisEnhancedSettings.Failure.locked }
                                    try WearThisEnhancedSettings.saveCredentials(key: candidateKey, receipt: candidateReceipt)
                                    key = ""
                                    signedReceipt = ""
                                    message = "Cheia este salvată. Modul Local rămâne activ până alegi Îmbunătățit."
                                }
                            }
                            .frame(minHeight: 44)
                            .disabled(key.isEmpty || (!WearThisEnhancedSettings.hasBundledReceipt && signedReceipt.isEmpty))
                            .accessibilityIdentifier("enhanced-configure")
                        }
                    }
                }
                if state == .unavailable {
                    Text("Analiza îmbunătățită nu este disponibilă cu această configurare. Analiza locală rămâne activă.")
                        .font(.subheadline)
                        .foregroundStyle(WearStyle.secondary)
                }
            } else {
                if UnifiedRuntime.enabled, state == .ready {
                    Button("Permite analiza fotografiilor cu Google", systemImage: "sparkles") { consent = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("enhanced-consent-open")
                }
                if UnifiedRuntime.enabled, hasSavedConsent {
                    Button("Folosește analiza locală", systemImage: "iphone") {
                        perform { try await WearThisEnhancedSettings.setEnhanced(false) }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("enhanced-return-local")
                }
                Button("Deblochează configurarea", systemImage: "lock.open") {
                    Task {
                        busy = true
                        unlocked = await WearThisEnhancedSettings.authenticateOwner()
                        refresh()
                        busy = false
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("enhanced-owner-unlock")
            }
            if let message { Text(message).font(.footnote).foregroundStyle(WearStyle.secondary) }
        }
        .disabled(busy)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
            if phase == .background {
                unlocked = false
                consent = false
                key = ""
                signedReceipt = ""
            }
        }
        .confirmationDialog("Trimiți decupajele hainelor către Google?", isPresented: $consent, titleVisibility: .visible) {
            Button("Sunt de acord și activez") {
                perform { try await WearThisEnhancedSettings.setEnhanced(true) }
            }
            Button("Rămân în modul Local", role: .cancel) {}
        } message: {
            Text("În modul Îmbunătățit, WearThis trimite decupajul fiecărei piese eligibile la două modele Google Gemini pentru sugestii și verificarea numărului de piese. Fotografia completă, istoricul și garderoba nu se trimit. Google prelucrează imaginea conform condițiilor sale. Poți reveni oricând la modul Local.")
        }
    }

    private func refresh() {
        state = WearThisEnhancedSettings.state()
        hasSavedConsent = WearThisEnhancedSettings.hasSavedConsent
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            busy = true
            message = nil
            defer { refresh(); busy = false }
            do { try await action() }
            catch WearThisEnhancedSettings.Failure.keyMismatch {
                message = "Cheia nu se potrivește cu cea verificată pentru WearThis. Nu a fost salvată."
            } catch WearThisEnhancedSettings.Failure.ineligible {
                message = "Verificarea proiectului lipsește, nu e validă sau a expirat. Modul Local rămâne activ."
            } catch WearThisEnhancedSettings.Failure.locked {
                message = "Deblochează configurarea pe iPhone și încearcă din nou."
            } catch {
                message = "iPhone-ul nu a putut salva cheia în Keychain. Modul Local rămâne activ."
            }
        }
    }
}

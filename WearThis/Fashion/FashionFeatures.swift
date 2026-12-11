import Foundation

enum FashionFeatures {
    static let pfieEnabled = true
    static let guidedFashionAlternativesEnabled = true // Explicit offline Compare action only.
    static let personalizationEnabled = true
    static let fashionCLIPEnabled = false
    static let importCorrectionPredictionsEnabled = false
    static var weatherIntegrationEnabled: Bool {
        guard UnifiedRuntime.enabled else { return false }
        let configured = Bundle.main.object(forInfoDictionaryKey: "WearThisWeatherKitEnabled")
        return configured as? Bool == true || configured as? String == "YES"
    }
}

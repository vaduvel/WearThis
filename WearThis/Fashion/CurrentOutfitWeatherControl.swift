import CoreLocation
import SwiftUI
import WeatherKit

/// User-initiated weather preview. Only the chosen qualitative conditions
/// enter the outfit request. The location and the service response stay here.
struct CurrentOutfitWeatherControl: View {
    let apply: (FashionTemperature, Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var manager = CLLocationManager()
    @State private var task: Task<Void, Never>?
    @State private var preview: Preview?
    @State private var failure: String?

    private struct Preview {
        let celsius: Double
        let rain: Bool
        let attribution: WeatherAttribution
    }

    var body: some View {
        Button("Verifică vremea locală", systemImage: "cloud.sun") { load() }
            .disabled(task != nil)
            .accessibilityIdentifier("fashion-context-weather")
        if task != nil { ProgressView("Verificăm vremea curentă…") }
        if let failure { Text(failure).font(.footnote).foregroundStyle(WearStyle.secondary) }
        if let preview {
            LabeledContent("Temperatură curentă", value: "\(Int(preview.celsius.rounded())) °C")
            Link(destination: preview.attribution.legalPageURL) {
                let mark = colorScheme == .dark ? preview.attribution.combinedMarkLightURL : preview.attribution.combinedMarkDarkURL
                AsyncImage(url: mark) { image in
                    image.resizable().scaledToFit().frame(width: 105, height: 24, alignment: .leading)
                } placeholder: {
                    Text(preview.attribution.serviceName).font(.footnote)
                }
                .accessibilityLabel("Apple Weather și sursele datelor")
            }
            Button("Folosește condițiile meteo") {
                let temperature = FashionTemperature.bucket(for: preview.celsius)
                apply(temperature, preview.rain)
            }
            .frame(minHeight: 44)
        }
        Color.clear.frame(height: 0).accessibilityHidden(true).onDisappear {
            task?.cancel()
            task = nil
        }
    }

    private enum Failure: Error { case location, noDate }

    private func load() {
        guard task == nil else { return }
        failure = nil
        preview = nil
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        task = Task {
            defer { task = nil }
            do {
                let location = try await withThrowingTaskGroup(of: CLLocation.self) { group in
                    group.addTask {
                        for try await update in CLLocationUpdate.liveUpdates() {
                            if update.authorizationDenied || update.authorizationRestricted { throw Failure.location }
                            if let location = update.location { return location }
                        }
                        throw Failure.location
                    }
                    group.addTask {
                        try await Task.sleep(for: .seconds(20))
                        throw Failure.location
                    }
                    defer { group.cancelAll() }
                    guard let update = try await group.next() else { throw Failure.location }
                    return update
                }
                try Task.checkCancellation()
                let isolatedLocation = CLLocation(latitude: location.coordinate.latitude.rounded(to: 2),
                                                  longitude: location.coordinate.longitude.rounded(to: 2))
                let service = WeatherService.shared
                let current = try await service.weather(for: isolatedLocation, including: .current)
                guard abs(current.date.timeIntervalSinceNow) < 3_600 else { throw Failure.noDate }
                let celsius = current.temperature.converted(to: .celsius).value
                guard celsius.isFinite && (-55...60).contains(celsius) else { throw Failure.noDate }
                let precipitation: Set<WeatherCondition> = [.drizzle, .freezingDrizzle, .freezingRain, .heavyRain,
                    .rain, .sunShowers, .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms]
                let attribution = try await service.attribution
                try Task.checkCancellation()
                preview = .init(celsius: celsius, rain: precipitation.contains(current.condition), attribution: attribution)
            } catch {
                if !Task.isCancelled {
                    failure = "Vremea locală nu este disponibilă. Poți alege condițiile manual."
                }
            }
        }
    }
}

private extension Double {
    func rounded(to places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}

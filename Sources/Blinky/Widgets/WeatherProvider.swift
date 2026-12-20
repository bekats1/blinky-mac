import CoreLocation
import BlinkyCore

/// The forecast for a city, or for where the user is: the city chosen in Settings, else the Mac's location.
@MainActor
final class WeatherProvider {
    private let settings: AppSettings
    private let locator = Locator()
    private var places: [String: OpenMeteo.Place] = [:]
    private var here: (place: OpenMeteo.Place, at: Date)?

    init(settings: AppSettings) { self.settings = settings }

    func weather(in city: String?, span: WeatherSpan) async throws -> BlinkyWidget.Weather {
        let home = settings.weatherCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = if let city { try await find(city) } else if !home.isEmpty { try await find(home) } else { try await whereTheUserIs() }
        let isFahrenheit = settings.temperatureUnit == .fahrenheit
        let url = OpenMeteo.forecastURL(latitude: place.latitude, longitude: place.longitude, isFahrenheit: isFahrenheit)
        let data = try await WidgetNetwork.data(from: url, service: "the weather service")
        guard let weather = OpenMeteo.weather(from: data, place: place.name, span: span, isFahrenheit: isFahrenheit) else {
            throw WidgetProblem("the weather service sent something unreadable")
        }
        return weather
    }

    /// Names come back in the user's language.
    private func find(_ city: String) async throws -> OpenMeteo.Place {
        let language: ReplyLanguage = settings.speaksGeorgian ? .georgian : .users
        let key = "\(language)/\(city.lowercased())"
        if let known = places[key] { return known }
        // A Georgian name is only found in Georgian, whatever the voice language is.
        let searches: [ReplyLanguage] = BlinkyVoice.isGeorgian(city) ? [.georgian] : [language]
        for search in searches {
            let data = try await WidgetNetwork.data(from: OpenMeteo.searchURL(city, language: search), service: "the weather service")
            if let place = OpenMeteo.place(from: data) {
                places[key] = place
                return place
            }
        }
        throw WidgetProblem("no city called “\(city)” was found; write its English name")
    }

    private func whereTheUserIs() async throws -> OpenMeteo.Place {
        if let here, Date().timeIntervalSince(here.at) < 1800 { return here.place }
        let location = try await locator.location()
        var name = ""
        let locale = settings.speaksGeorgian ? Locale(identifier: "ka_GE") : Locale.current
        if let mark = try? await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: locale).first {
            name = mark.locality ?? mark.administrativeArea ?? ""
        }
        let place = OpenMeteo.Place(name: name, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        here = (place, Date())
        return place
    }
}

/// One reading of the Mac's location, asking for permission the first time.
@MainActor
final class Locator: NSObject, CLLocationManagerDelegate {
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
        return manager
    }()
    private var waiting: [CheckedContinuation<CLLocation, Error>] = []
    private var timeout: Task<Void, Never>?

    static let problem = WidgetProblem("Blinky doesn't know where the user is: location access is off. They can allow it, or choose a city, "
        + "in Blinky Settings under Widgets. For now, ask which city")

    func location() async throws -> CLLocation {
        switch manager.authorizationStatus {
        case .denied, .restricted: throw Self.problem
        default: break
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            guard waiting.count == 1 else { return }
            timeout = Task { [weak self] in
                // Long enough to answer macOS' question the first time.
                let seconds = self?.manager.authorizationStatus == .notDetermined ? 60.0 : 10.0
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                self?.finish(.failure(WidgetProblem("the Mac couldn't find its location; ask the user for a city")))
            }
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        timeout?.cancel()
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume(with: result) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard !waiting.isEmpty else { return }
            switch status {
            case .notDetermined: break
            case .denied, .restricted: finish(.failure(Self.problem))
            default: self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in finish(.success(last)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let isDenied = (error as? CLError)?.code == .denied
        Task { @MainActor in
            finish(.failure(isDenied ? Self.problem : WidgetProblem("the Mac couldn't find its location; ask the user for a city")))
        }
    }
}

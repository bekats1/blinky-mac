import Foundation

// The two things Blinky asks the internet for, as requests and answers (the network itself is in the app). Both
// services are free and take no key, so nothing identifies the user beyond what is asked: a place, a currency.

/// Forecasts and city search from open-meteo.com (data under CC BY 4.0).
public enum OpenMeteo {
    public struct Place: Sendable, Equatable {
        public var name: String, latitude: Double, longitude: Double
        public init(name: String, latitude: Double, longitude: Double) { (self.name, self.latitude, self.longitude) = (name, latitude, longitude) }
    }

    public static func searchURL(_ city: String, language: ReplyLanguage) -> URL {
        var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        parts.queryItems = [.init(name: "name", value: city), .init(name: "count", value: "1"),
                            .init(name: "language", value: language == .georgian ? "ka" : "en")]
        return parts.url!
    }

    public static func place(from data: Data) -> Place? {
        struct Answer: Decodable { struct Hit: Decodable { var name: String, latitude: Double, longitude: Double }; var results: [Hit]? }
        return (try? JSONDecoder().decode(Answer.self, from: data))?.results?.first.map { Place(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// Coordinates are rounded to about a kilometer: enough for the weather, and not an address.
    public static func forecastURL(latitude: Double, longitude: Double, isFahrenheit: Bool) -> URL {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        parts.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", latitude)),
            .init(name: "longitude", value: String(format: "%.2f", longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,is_day,weather_code,wind_speed_10m"),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "forecast_days", value: "7"), .init(name: "forecast_hours", value: "24"),
            .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime"),
        ]
        if isFahrenheit {
            parts.queryItems! += [.init(name: "temperature_unit", value: "fahrenheit"), .init(name: "wind_speed_unit", value: "mph")]
        }
        return parts.url!
    }

    public static func weather(from data: Data, place: String, span: WeatherSpan, isFahrenheit: Bool) -> BlinkyWidget.Weather? {
        struct Answer: Decodable {
            struct Current: Decodable {
                var temperature_2m: Double, apparent_temperature: Double, relative_humidity_2m: Double, is_day: Int, weather_code: Int, wind_speed_10m: Double
            }
            struct Hourly: Decodable { var time: [Double], temperature_2m: [Double?], precipitation_probability: [Double?], weather_code: [Int?], is_day: [Int?] }
            struct Daily: Decodable {
                var time: [Double], weather_code: [Int?], temperature_2m_max: [Double?], temperature_2m_min: [Double?], precipitation_probability_max: [Double?]
            }
            var timezone: String, current: Current, hourly: Hourly, daily: Daily
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        func at<T>(_ list: [T?], _ index: Int) -> T? { index < list.count ? list[index] : nil }
        let hours = answer.hourly.time.enumerated().compactMap { index, time -> BlinkyWidget.Weather.Hour? in
            guard let degrees = at(answer.hourly.temperature_2m, index), let code = at(answer.hourly.weather_code, index) else { return nil }
            return .init(time: Date(timeIntervalSince1970: time), degrees: degrees, sky: Sky(wmo: code),
                         isDay: at(answer.hourly.is_day, index) != 0, rainChance: Int(at(answer.hourly.precipitation_probability, index) ?? 0))
        }
        let days = answer.daily.time.enumerated().compactMap { index, time -> BlinkyWidget.Weather.Day? in
            guard let high = at(answer.daily.temperature_2m_max, index), let low = at(answer.daily.temperature_2m_min, index),
                  let code = at(answer.daily.weather_code, index) else { return nil }
            return .init(date: Date(timeIntervalSince1970: time), low: low, high: high, sky: Sky(wmo: code),
                         rainChance: Int(at(answer.daily.precipitation_probability_max, index) ?? 0))
        }
        let current = answer.current
        return BlinkyWidget.Weather(place: place, zone: TimeZone(identifier: answer.timezone) ?? .current, span: span, isFahrenheit: isFahrenheit,
                              degrees: current.temperature_2m, feelsLike: current.apparent_temperature, humidity: Int(current.relative_humidity_2m),
                              wind: current.wind_speed_10m, sky: Sky(wmo: current.weather_code), isDay: current.is_day != 0, hours: hours, days: days)
    }
}

/// Daily rates from open.er-api.com (exchangerate-api.com), the lari included.
public enum ExchangeRates {
    public static func url(from code: String) -> URL { URL(string: "https://open.er-api.com/v6/latest")!.appending(path: code) }

    public static func money(from data: Data, amount: Double, from: String, to: String) -> BlinkyWidget.Money? {
        struct Answer: Decodable { var base_code: String, rates: [String: Double], time_last_update_unix: Double }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), answer.base_code == from, let rate = answer.rates[to] else { return nil }
        return BlinkyWidget.Money(amount: amount, from: from, to: to, rate: rate, asOf: Date(timeIntervalSince1970: answer.time_last_update_unix))
    }
}

/// Why a widget could not be shown, in words for the model (it tells the user in their language).
public struct WidgetProblem: Error, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

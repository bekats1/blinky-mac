import Foundation

/// What Blinky shows with (or instead of) words: a small card in the island.
/// It is only the data; the drawing is in the app (`WidgetView`).
public enum BlinkyWidget: Sendable, Equatable {
    case clock(Clock)
    case weather(Weather)
    case agenda(Agenda)
    case reminders(Reminders)
    case timers(Timers)
    case battery(Battery)
    case money(Money)
    case answer(title: String, value: String)
    case setting(ChangedSetting)

    public struct Clock: Sendable, Equatable {
        /// Nil: here.
        public var city: String?
        public var zone: TimeZone
        /// The question was about the day, not the time.
        public var isAboutDate: Bool

        public init(city: String? = nil, zone: TimeZone = .current, isAboutDate: Bool = false) {
            (self.city, self.zone, self.isAboutDate) = (city, zone, isAboutDate)
        }
    }

    public struct Weather: Sendable, Equatable {
        public struct Hour: Sendable, Equatable {
            public var time: Date, degrees: Double, sky: Sky, isDay: Bool, rainChance: Int
            public init(time: Date, degrees: Double, sky: Sky, isDay: Bool, rainChance: Int) {
                (self.time, self.degrees, self.sky, self.isDay, self.rainChance) = (time, degrees, sky, isDay, rainChance)
            }
        }
        public struct Day: Sendable, Equatable {
            public var date: Date, low: Double, high: Double, sky: Sky, rainChance: Int
            public init(date: Date, low: Double, high: Double, sky: Sky, rainChance: Int) {
                (self.date, self.low, self.high, self.sky, self.rainChance) = (date, low, high, sky, rainChance)
            }
        }
        public var place: String
        public var zone: TimeZone
        public var span: WeatherSpan
        public var isFahrenheit: Bool
        public var degrees: Double, feelsLike: Double, humidity: Int, wind: Double
        public var sky: Sky, isDay: Bool
        public var hours: [Hour]
        public var days: [Day]

        public init(place: String, zone: TimeZone, span: WeatherSpan, isFahrenheit: Bool, degrees: Double, feelsLike: Double,
                    humidity: Int, wind: Double, sky: Sky, isDay: Bool, hours: [Hour], days: [Day]) {
            (self.place, self.zone, self.span, self.isFahrenheit) = (place, zone, span, isFahrenheit)
            (self.degrees, self.feelsLike, self.humidity, self.wind) = (degrees, feelsLike, humidity, wind)
            (self.sky, self.isDay, self.hours, self.days) = (sky, isDay, hours, days)
        }
    }

    public struct Event: Sendable, Equatable, Identifiable {
        public var id: String, title: String, start: Date, end: Date, isAllDay: Bool
        /// The calendar's color, 0xRRGGBB.
        public var color: UInt32
        public var location: String?
        public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, color: UInt32 = 0x3B82F6, location: String? = nil) {
            (self.id, self.title, self.start, self.end, self.isAllDay, self.color, self.location) = (id, title, start, end, isAllDay, color, location)
        }
    }

    public struct Agenda: Sendable, Equatable {
        public var span: DaySpan
        public var events: [Event]
        /// Blinky has just put it in: it can be taken out again.
        public var addedID: String?
        public init(span: DaySpan, events: [Event], addedID: String? = nil) { (self.span, self.events, self.addedID) = (span, events, addedID) }
    }

    public struct Reminder: Sendable, Equatable, Identifiable {
        public var id: String, title: String, due: Date?, hasTime: Bool, isDone: Bool
        public init(id: String, title: String, due: Date? = nil, hasTime: Bool = false, isDone: Bool = false) {
            (self.id, self.title, self.due, self.hasTime, self.isDone) = (id, title, due, hasTime, isDone)
        }
    }

    public struct Reminders: Sendable, Equatable {
        public var span: ReminderSpan
        public var items: [Reminder]
        public var addedID: String?
        public init(span: ReminderSpan, items: [Reminder], addedID: String? = nil) { (self.span, self.items, self.addedID) = (span, items, addedID) }
    }

    public struct Timers: Sendable, Equatable {
        public var items: [BlinkyTimer]
        public init(_ items: [BlinkyTimer]) { self.items = items }
    }

    public struct Battery: Sendable, Equatable {
        public var percent: Int, isCharging: Bool, minutesLeft: Int?
        public init(percent: Int, isCharging: Bool, minutesLeft: Int?) { (self.percent, self.isCharging, self.minutesLeft) = (percent, isCharging, minutesLeft) }
    }

    public struct Money: Sendable, Equatable {
        public var amount: Double, from: String, to: String
        /// How much of `to` one `from` is.
        public var rate: Double
        public var asOf: Date
        public var result: Double { amount * rate }
        public init(amount: Double, from: String, to: String, rate: Double, asOf: Date) {
            (self.amount, self.from, self.to, self.rate, self.asOf) = (amount, from, to, rate, asOf)
        }
    }
}

public struct BlinkyTimer: Sendable, Equatable, Identifiable, Codable {
    public var id: UUID
    public var name: String?
    public var start: Date
    public var end: Date

    public init(id: UUID = UUID(), name: String?, start: Date, end: Date) {
        (self.id, self.name, self.start, self.end) = (id, name, start, end)
    }

    /// "4:07", "1:02:30"; 0:00 once it is over.
    public func remaining(at now: Date) -> String {
        let left = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        let (hours, minutes, seconds) = (left / 3600, left / 60 % 60, left % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }

    /// 1 at the start, 0 at the end.
    public func fractionLeft(at now: Date) -> Double {
        let length = end.timeIntervalSince(start)
        return length <= 0 ? 0 : min(1, max(0, end.timeIntervalSince(now) / length))
    }
}

/// What the sky does, from the weather service's WMO codes.
public enum Sky: Sendable, Equatable, CaseIterable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, sleet, snow, storm

    public init(wmo code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .partlyCloudy
        case 45, 48: self = .fog
        case 51, 53, 55: self = .drizzle
        case 56, 57, 66, 67: self = .sleet
        case 61, 63, 65, 80, 81, 82: self = .rain
        case 71, 73, 75, 77, 85, 86: self = .snow
        case 95, 96, 99: self = .storm
        default: self = .cloudy
        }
    }

    public var isWet: Bool { [.drizzle, .rain, .sleet, .snow, .storm].contains(self) }

    /// A label: "Rain".
    public func name(in language: ReplyLanguage) -> String {
        let georgian = language == .georgian
        switch self {
        case .clear: return georgian ? "მოწმენდილი" : "Clear"
        case .partlyCloudy: return georgian ? "ნაწილობრივ ღრუბლიანი" : "Partly cloudy"
        case .cloudy: return georgian ? "ღრუბლიანი" : "Cloudy"
        case .fog: return georgian ? "ნისლი" : "Fog"
        case .drizzle: return georgian ? "წვრილი წვიმა" : "Drizzle"
        case .rain: return georgian ? "წვიმა" : "Rain"
        case .sleet: return georgian ? "თოვლჭყაპი" : "Sleet"
        case .snow: return georgian ? "თოვლი" : "Snow"
        case .storm: return georgian ? "ჭექა-ქუხილი" : "Thunderstorm"
        }
    }

    /// In a sentence about now: "it's 12 degrees and raining".
    func now(in language: ReplyLanguage) -> String {
        let georgian = language == .georgian
        switch self {
        case .clear: return georgian ? "მოწმენდილია" : "clear"
        case .partlyCloudy: return georgian ? "ნაწილობრივ ღრუბლიანია" : "partly cloudy"
        case .cloudy: return georgian ? "ღრუბლიანია" : "cloudy"
        case .fog: return georgian ? "ნისლია" : "foggy"
        case .drizzle: return georgian ? "ოდნავ წვიმს" : "drizzling"
        case .rain: return georgian ? "წვიმს" : "raining"
        case .sleet: return georgian ? "თოვლჭყაპია" : "sleeting"
        case .snow: return georgian ? "თოვს" : "snowing"
        case .storm: return georgian ? "ჭექა-ქუხილია" : "stormy"
        }
    }
}

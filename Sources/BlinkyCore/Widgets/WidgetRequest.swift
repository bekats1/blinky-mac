import Foundation

/// Everyday information Blinky has at hand, without a browser. Each request gets a `BlinkyWidget` back, shown where
/// his text is (see `BlinkyWidget`); the ones that change something show what changed.
public enum WidgetRequest: Sendable, Equatable {
    /// The time here, or in an IANA time zone ("Asia/Tokyo").
    case clock(zone: String?)
    case date
    /// Nil place: where the user is, or the city they chose in Settings.
    case weather(place: String?, WeatherSpan)
    case calendar(DaySpan)
    case reminders(ReminderSpan)
    case timers
    case battery
    case money(amount: Double, from: String, to: String)
    /// A result the model worked out itself: a sum, a conversion, a word.
    case answer(title: String, value: String)

    case startTimer(seconds: Int, name: String?)
    /// Nil name: all of them.
    case cancelTimer(name: String?)
    case addReminder(title: String, due: WidgetMoment?)
    case completeReminder(title: String)
    case addEvent(title: String, start: WidgetMoment, minutes: Int)
    /// Blinky changes himself (see `BlinkySetting`).
    case changeSetting(BlinkySetting, value: String)
    /// Opens his Settings window, at a page if one is named. There is no card for it.
    case openSettings(page: String?)

    /// Whether it does something for the user rather than tell them something. Those are done silently.
    public var isAction: Bool {
        switch self {
        case .clock, .date, .weather, .calendar, .reminders, .timers, .battery, .money, .answer: return false
        case .startTimer, .cancelTimer, .addReminder, .completeReminder, .addEvent, .changeSetting, .openSettings: return true
        }
    }

    /// For the activity line.
    public var description: String {
        switch self {
        case .clock, .date: return "Check the time"
        case let .weather(place, _): return "Check the weather" + (place.map { " in \($0.truncatedForDisplay(30))" } ?? "")
        case .calendar: return "Check the calendar"
        case .reminders: return "Check the reminders"
        case .timers: return "Check the timers"
        case .battery: return "Check the battery"
        case .money: return "Check the exchange rate"
        case .answer: return "Show the answer"
        case .startTimer: return "Start a timer"
        case .cancelTimer: return "Cancel the timer"
        case let .addReminder(title, _): return "Add the reminder “\(title.truncatedForDisplay(40))”"
        case let .completeReminder(title): return "Complete “\(title.truncatedForDisplay(40))”"
        case let .addEvent(title, _, _): return "Add “\(title.truncatedForDisplay(40))” to the calendar"
        case let .changeSetting(.about, value): return "Remember “\(value.truncatedForDisplay(60))”"
        case let .changeSetting(.forget, value): return "Forget “\(value.truncatedForDisplay(60))”"
        case let .changeSetting(setting, value): return "Change \(setting.rawValue) to “\(value.truncatedForDisplay(40))”"
        case .openSettings: return "Open Blinky Settings"
        }
    }
}

public enum WeatherSpan: Sendable, Equatable { case now, tomorrow, week }

public enum DaySpan: Sendable, Equatable {
    case today, tomorrow, week
    case day(WidgetMoment)

    /// The days it covers, as start and end.
    public func range(now: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        switch self {
        case .today: return (today, day(1))
        case .tomorrow: return (day(1), day(2))
        case .week: return (today, day(7))
        case let .day(moment):
            let start = calendar.startOfDay(for: moment.date(in: calendar) ?? today)
            return (start, calendar.date(byAdding: .day, value: 1, to: start) ?? start)
        }
    }
}

/// `today` includes what is overdue.
public enum ReminderSpan: Sendable, Equatable { case today, all }

/// A day, with or without a time, on the user's own clock: "2026-12-20" or "2026-12-20T15:00".
public struct WidgetMoment: Sendable, Equatable {
    public var year: Int, month: Int, day: Int
    public var hour: Int?, minute: Int?
    public var hasTime: Bool { hour != nil }

    public init?(_ text: String) {
        let halves = text.split(whereSeparator: { $0 == "T" || $0 == "t" || $0 == " " })
        guard let first = halves.first, halves.count <= 2 else { return nil }
        let days = first.split(separator: "-").map { Int($0) }
        guard days.count == 3, let year = days[0], let month = days[1], let day = days[2],
              (2000...2200).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        (self.year, self.month, self.day) = (year, month, day)
        guard halves.count == 2 else { return }
        let times = halves[1].split(separator: ":").map { Int($0) }
        guard times.count >= 2, let hour = times[0], let minute = times[1],
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        (self.hour, self.minute) = (hour, minute)
    }

    public var components: DateComponents {
        DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
    }

    /// Nil when there is no such day (30 February).
    public func date(in calendar: Calendar) -> Date? {
        guard let date = calendar.date(from: components), calendar.component(.day, from: date) == day else { return nil }
        return date
    }
}

// MARK: - Parsing

extension ActionParser {
    /// The line after `show`, `timer`, `remind`, `checkoff` or `event`. Nil when it isn't one of them.
    static func parseWidget(command: String, words: [String], line: String) -> ParseResult? {
        func invalid(_ reason: String) -> ParseResult { .invalid(line: line, reason: reason) }
        let first = words.first?.lowercased() ?? ""
        let rest = Array(words.dropFirst())

        switch command {
        case "show", "widget":
            switch first {
            case "clock", "time":
                return .action(.show(.clock(zone: rest.first)))
            case "date", "day":
                return .action(.show(.date))
            case "weather", "forecast":
                var span = WeatherSpan.now
                var place: [String] = []
                for word in rest {
                    switch word.lowercased() {
                    case "now", "today": span = .now
                    case "tomorrow": span = .tomorrow
                    case "week", "forecast", "weekend": span = .week
                    default: place.append(word)
                    }
                }
                return .action(.show(.weather(place: place.isEmpty ? nil : place.joined(separator: " "), span)))
            case "calendar", "events", "agenda":
                switch rest.first?.lowercased() {
                case nil, "today": return .action(.show(.calendar(.today)))
                case "tomorrow": return .action(.show(.calendar(.tomorrow)))
                case "week": return .action(.show(.calendar(.week)))
                case let word?:
                    guard let day = WidgetMoment(word) else { return invalid("show calendar takes today, tomorrow, week or a day like 2026-12-20") }
                    return .action(.show(.calendar(.day(day))))
                }
            case "reminders", "todos":
                return .action(.show(.reminders(rest.first?.lowercased() == "all" ? .all : .today)))
            case "timers", "timer":
                return .action(.show(.timers))
            case "battery":
                return .action(.show(.battery))
            case "settings", "preferences":
                return .action(.show(.openSettings(page: rest.first?.lowercased())))
            case "money", "currency", "rate":
                let parts = rest.filter { $0.lowercased() != "to" && $0.lowercased() != "in" }
                guard parts.count >= 3, let amount = Double(parts[0].replacingOccurrences(of: ",", with: "")), amount.isFinite,
                      parts[1].count == 3, parts[2].count == 3 else {
                    return invalid("show money needs an amount and two currency codes: show money 100 USD GEL")
                }
                return .action(.show(.money(amount: amount, from: parts[1].uppercased(), to: parts[2].uppercased())))
            case "answer", "result":
                guard rest.count >= 2 else { return invalid("show answer needs the question and the answer: show answer \"27 × 14\" \"378\"") }
                return .action(.show(.answer(title: rest[0], value: rest[1...].joined(separator: " "))))
            default:
                // "Show the user the menu." is a sentence.
                return words.count > 3 ? .prose(line)
                    : invalid("show takes clock, date, weather, calendar, reminders, timers, battery, money, answer or settings")
            }

        case "timer":
            if ["cancel", "stop", "off"].contains(first) { return .action(.show(.cancelTimer(name: rest.first))) }
            guard let seconds = seconds(words.first ?? "") else {
                return words.count > 3 ? .prose(line) : invalid("timer needs a length: timer 10m \"Tea\"")
            }
            return .action(.show(.startTimer(seconds: seconds, name: rest.first)))

        case "remind", "reminder":
            guard let title = words.first, !title.isEmpty else { return invalid("remind needs a text: remind \"Call Sam\" 2026-12-20T17:00") }
            guard let when = rest.first else { return .action(.show(.addReminder(title: title, due: nil))) }
            guard let due = moment(rest) else {
                return line.contains("\"") ? invalid("the time of a reminder looks like 2026-12-20T17:00, not \(when)") : .prose(line)
            }
            return .action(.show(.addReminder(title: title, due: due)))

        case "checkoff", "check-off", "check_off":
            guard let title = words.first, !title.isEmpty else { return invalid("checkoff needs the reminder's text: checkoff \"Call Sam\"") }
            return .action(.show(.completeReminder(title: title)))

        case "event":
            guard let title = words.first, let start = moment(rest) else {
                return line.contains("\"") ? invalid("event needs a title and a start: event \"Dentist\" 2026-12-20T15:00 45m") : .prose(line)
            }
            let length = words.count > 2 ? words.last.flatMap(seconds) : nil
            return .action(.show(.addEvent(title: title, start: start, minutes: max(1, (length ?? 3600) / 60))))

        default:
            return nil
        }
    }

    /// "2026-12-20T15:00", or the day and the time as two words.
    private static func moment(_ words: [String]) -> WidgetMoment? {
        guard let first = words.first else { return nil }
        if words.count > 1, words[1].contains(":"), let both = WidgetMoment(first + "T" + words[1]) { return both }
        return WidgetMoment(first)
    }

    /// "90s", "10m", "1h30m", "10" (minutes) → seconds. At most a day.
    static func seconds(_ text: String) -> Int? {
        var total = 0.0
        var number = ""
        var isValid = false
        for character in text.lowercased() {
            if character.isASCII, character.isNumber || character == "." {
                number.append(character)
                continue
            }
            let scale: Double
            switch character {
            case "h": scale = 3600
            case "m": scale = 60
            case "s": scale = 1
            case "i", "n": continue // "min"
            default: return nil
            }
            if number.isEmpty, isValid { continue } // the s of "mins"
            guard let value = Double(number) else { return nil }
            total += value * scale
            isValid = true
            number = ""
        }
        if !number.isEmpty {
            guard let value = Double(number) else { return nil }
            total += value * 60
            isValid = true
        }
        guard isValid, total >= 1, total <= 86_400 else { return nil }
        return Int(total.rounded())
    }
}

import AppKit
import BlinkyCore
import IOKit.ps

/// Answers `show` and its kind: each request goes to the source that knows, and comes back as a card.
@MainActor
final class WidgetProvider {
    private let settings: AppSettings
    private let weather: WeatherProvider
    let personal = PersonalData()
    let timers: TimerCenter
    private let myself: SelfControl
    private var rates: [String: (data: Data, at: Date)] = [:]

    init(settings: AppSettings, timers: TimerCenter, myself: SelfControl) {
        self.settings = settings
        self.myself = myself
        self.timers = timers
        weather = WeatherProvider(settings: settings)
    }

    /// What the user has to agree to before `request` is carried out.
    func question(before request: WidgetRequest) async throws -> String? {
        guard case let .changeSetting(setting, value) = request else { return nil }
        return try await myself.question(setting, value)
    }

    /// Throws a `WidgetProblem` saying what is missing, for the model to pass on. Nil: done, with nothing to show.
    func widget(for request: WidgetRequest) async throws -> BlinkyWidget? {
        switch request {
        case let .clock(zone):
            guard let zone else { return .clock(.init()) }
            guard let found = Self.timeZone(zone) else {
                throw WidgetProblem("unknown time zone “\(zone)”: use an IANA name like \"Asia/Tokyo\"")
            }
            let language: ReplyLanguage = settings.speaksGeorgian ? .georgian : .users
            return .clock(.init(city: WidgetDates(language: language, zone: found).string(Date(), "VVV"), zone: found))
        case .date:
            return .clock(.init(isAboutDate: true))
        case let .weather(place, span):
            return .weather(try await weather.weather(in: place, span: span))
        case let .calendar(span):
            return .agenda(try await personal.agenda(span))
        case let .reminders(span):
            return .reminders(try await personal.reminders(span))
        case .timers:
            return .timers(.init(timers.running))
        case .battery:
            guard let battery = Self.battery() else { throw WidgetProblem("this Mac has no battery") }
            return .battery(battery)
        case let .money(amount, from, to):
            return .money(try await money(amount, from: from, to: to))
        case let .answer(title, value):
            return .answer(title: title, value: value)
        case let .startTimer(seconds, name):
            timers.start(seconds: seconds, name: name)
            return .timers(.init(timers.running))
        case let .cancelTimer(name):
            guard timers.cancel(named: name) else { throw WidgetProblem(name.map { "no timer called “\($0)” is running" } ?? "no timer is running") }
            return .timers(.init(timers.running))
        case let .addReminder(title, due):
            return .reminders(try await personal.addReminder(title, due: due))
        case let .completeReminder(title):
            return .reminders(try await personal.completeReminder(titled: title))
        case let .addEvent(title, start, minutes):
            return .agenda(try await personal.addEvent(title, start: start, minutes: minutes))
        case let .changeSetting(setting, value):
            return try await myself.change(setting, to: value)
        case let .openSettings(page):
            myself.open(page)
            return nil
        }
    }

    /// A click on a card. Returns the card as it is now; nil when nothing is left to show.
    func perform(_ action: WidgetAction, on widget: BlinkyWidget) async -> BlinkyWidget? {
        switch (action, widget) {
        case let (.toggleReminder(id), .reminders(reminders)):
            var reminders = reminders
            guard let index = reminders.items.firstIndex(where: { $0.id == id }) else { return widget }
            let isDone = !reminders.items[index].isDone
            if personal.setReminder(id, isDone: isDone) { reminders.items[index].isDone = isDone }
            return .reminders(reminders)
        case let (.undoAdding(id), .reminders): return personal.removeReminder(id) ? nil : widget
        case let (.undoAdding(id), .agenda): return personal.removeEvent(id) ? nil : widget
        case let (.cancelTimer(id), .timers):
            timers.cancel(id)
            return timers.running.isEmpty ? nil : .timers(.init(timers.running))
        case let (.undoSetting(id), .setting): return myself.undo(id) ? nil : widget
        default: return widget
        }
    }

    private static func timeZone(_ name: String) -> TimeZone? {
        if let zone = TimeZone(identifier: name) { return zone }
        // "Tokyo" instead of "Asia/Tokyo".
        let city = name.replacingOccurrences(of: " ", with: "_").lowercased()
        return TimeZone.knownTimeZoneIdentifiers.first { $0.lowercased().hasSuffix("/" + city) }.flatMap(TimeZone.init(identifier:))
    }

    private func money(_ amount: Double, from: String, to: String) async throws -> BlinkyWidget.Money {
        let data: Data
        if let known = rates[from], Date().timeIntervalSince(known.at) < 6 * 3600 {
            data = known.data
        } else {
            data = try await WidgetNetwork.data(from: ExchangeRates.url(from: from), service: "the exchange rate service")
            rates[from] = (data, Date())
        }
        guard let money = ExchangeRates.money(from: data, amount: amount, from: from, to: to) else {
            rates[from] = nil
            throw WidgetProblem("no exchange rate from \(from) to \(to)")
        }
        return money
    }

    private static func battery() -> BlinkyWidget.Battery? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = details[kIOPSCurrentCapacityKey] as? Int, let full = details[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            let isCharging = details[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = details[isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int ?? -1
            return .init(percent: now * 100 / full, isCharging: isCharging, minutesLeft: minutes > 0 ? minutes : nil)
        }
        return nil
    }
}

/// What can be pressed on a card.
enum WidgetAction: Equatable {
    case toggleReminder(String)
    case undoAdding(String)
    case cancelTimer(UUID)
    case undoSetting(UUID)
}

/// Requests that carry nothing about the user or this app: no cookies, no cache, a generic client name.
enum WidgetNetwork {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]
        return URLSession(configuration: configuration)
    }()

    static func data(from url: URL, service: String) async throws -> Data {
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw WidgetProblem("\(service) did not answer; try again later") }
            return data
        } catch let problem as WidgetProblem {
            throw problem
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw WidgetProblem("couldn't reach \(service); check the internet connection")
        }
    }
}

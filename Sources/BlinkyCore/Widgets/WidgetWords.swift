import Foundation

// What a widget says: `sentence` is Blinky's own short answer when the model adds nothing, `facts` is what the
// model reads when the question needs more thought ("do I need an umbrella?").

extension ReplyLanguage {
    public var locale: Locale { self == .georgian ? Locale(identifier: "ka_GE") : Locale.current.language.languageCode == .english ? .current : Locale(identifier: "en_US") }
    func pick(_ english: String, _ georgian: String) -> String { self == .georgian ? georgian : english }
}

/// Dates and times as the user reads them.
public struct WidgetDates {
    public let language: ReplyLanguage
    public let zone: TimeZone
    public let now: Date
    public let calendar: Calendar

    public init(language: ReplyLanguage, zone: TimeZone = .current, now: Date = Date()) {
        (self.language, self.zone, self.now) = (language, zone, now)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = language.locale
        self.calendar = calendar
    }

    /// In the pattern's own order for the language ("EEEEdMMMM" → "Friday, December 18").
    public func string(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    public func time(_ date: Date) -> String { string(date, "jmm") }

    /// The time in two parts, so that a card can draw "PM" smaller. There is no period where the day has 24 hours.
    public func clock(_ date: Date) -> (digits: String, period: String?) {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        guard let pattern = formatter.dateFormat, pattern.contains("a") else { return (time(date), nil) }
        formatter.dateFormat = pattern.replacingOccurrences(of: "a", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = formatter.string(from: date)
        formatter.dateFormat = "a"
        return (digits, formatter.string(from: date))
    }

    /// The city the time zone is named after: "Tbilisi". Nil for zones like GMT+3.
    public var city: String? {
        guard zone.identifier.contains("/"), !zone.identifier.hasPrefix("Etc/") else { return nil }
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.timeZone = zone
        formatter.dateFormat = "VVV"
        let name = formatter.string(from: now)
        formatter.timeZone = TimeZone(identifier: "Etc/GMT+3")
        return name.isEmpty || name == formatter.string(from: now) ? nil : name
    }

    /// "Here, in Tbilisi", or only "Here".
    public var here: String {
        guard let city else { return language.pick("Here", "აქ") }
        guard language == .georgian else { return "Here, in \(city)" }
        // In Georgian the place itself changes: თბილისი, თბილისში. A name in other letters can't.
        guard let last = city.last, "აეიოუ".contains(last) else { return "აქ" }
        return "აქ, " + (last == "ი" ? String(city.dropLast()) : city) + "ში"
    }

    /// The day in this zone and its distance from home: "Tomorrow · 5 h ahead".
    public func distance(from home: TimeZone) -> String {
        let there = zone.secondsFromGMT(for: now), here = home.secondsFromGMT(for: now)
        func day(_ offset: Int) -> Int { Int(((now.timeIntervalSince1970 + Double(offset)) / 86_400).rounded(.down)) }
        let days = day(there) - day(here)
        let name = days == 0 ? language.pick("Today", "დღეს") : days > 0 ? language.pick("Tomorrow", "ხვალ") : language.pick("Yesterday", "გუშინ")
        guard there != here else { return name + " · " + language.pick("same time as here", "იგივე დრო") }
        let hours = BlinkyWidget.Money.number(Double(abs(there - here)) / 3600, language)
        return name + " · " + (there > here ? language.pick("\(hours) h ahead", "\(hours) სთ-ით წინ") : language.pick("\(hours) h behind", "\(hours) სთ-ით უკან"))
    }

    /// The seven days around now. The user's calendar says which comes first (1: Sunday).
    public func week(firstWeekday: Int = Calendar.current.firstWeekday) -> [Date] {
        let before = (calendar.component(.weekday, from: now) - firstWeekday + 7) % 7
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - before, to: now) }
    }

    /// "Today", "Tomorrow", or the weekday.
    public func day(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return language.pick("Today", "დღეს") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return language.pick("Tomorrow", "ხვალ")
        }
        let distance = date.timeIntervalSince(now)
        return distance > 0 && distance < 6 * 86_400 ? string(date, "EEEE") : string(date, "EEEdMMM")
    }

    /// When a reminder is due: "Today 5:00 PM", "Tomorrow".
    public func due(_ date: Date, hasTime: Bool) -> String { hasTime ? day(date) + " " + time(date) : day(date) }
}

extension BlinkyWidget {
    /// One short sentence that answers the question.
    public func sentence(in language: ReplyLanguage, now: Date = Date()) -> String {
        switch self {
        case let .clock(clock):
            let dates = WidgetDates(language: language, zone: clock.zone, now: now)
            if clock.isAboutDate {
                return language == .georgian ? "დღეს \(dates.string(now, "EEEE"))ა, \(dates.string(now, "dMMMM"))."
                    : "It's \(dates.string(now, "EEEEdMMMM"))."
            }
            let time = dates.time(now)
            guard let city = clock.city else { return language.pick("It's \(time).", "ახლა \(time)-ია.") }
            return language.pick("It's \(time) in \(city).", "\(city): ახლა \(time)-ია.")

        case let .weather(weather): return weather.sentence(in: language)

        case let .agenda(agenda):
            let dates = WidgetDates(language: language, now: now)
            let when = agenda.when(dates)
            guard !agenda.events.isEmpty else {
                return language.pick("Nothing on your calendar \(when).", "\(when) კალენდარში არაფერი გაქვს.")
            }
            // What is over is not news.
            let left = agenda.events.filter { $0.end > now }
            guard let next = left.first(where: { !$0.isAllDay }) ?? left.first else {
                return language.pick("Nothing more on your calendar \(when).", "\(when) კალენდარში აღარაფერი გაქვს.")
            }
            let isNow = next.start <= now && !next.isAllDay
            let isMore = left.count < agenda.events.count
            var at = next.isAllDay || isNow ? "" : dates.time(next.start)
            // A week's event needs its day, too.
            if case .week = agenda.span, !isNow { at = [dates.day(next.start), at].filter { !$0.isEmpty }.joined(separator: " ") }
            let event = next.title + (at.isEmpty ? "" : ", \(at)")
            let which = isNow ? language.pick("Right now", "ახლა") : language.pick("Next", "შემდეგი")
            if left.count == 1, !isNow {
                return language.pick("You have one \(isMore ? "more thing" : "thing") \(when): \(event).", "\(when) \(isMore ? "კიდევ ერთი" : "ერთი") ჩანაწერი გაქვს: \(event).")
            }
            return language.pick("You have \(left.count) \(isMore ? "more " : "")\(left.count == 1 ? "thing" : "things") \(when). \(which): \(event).",
                                 "\(when) \(isMore ? "კიდევ " : "")\(left.count) ჩანაწერი გაქვს. \(which): \(event).")

        case let .reminders(reminders):
            let open = reminders.items.filter { !$0.isDone }
            let when = reminders.span == .today ? language.pick(" today", "დღეს ") : ""
            guard !open.isEmpty else {
                return language.pick("You have no reminders\(when).", "\(when)შეხსენებები არ გაქვს.")
            }
            let names = open.prefix(2).map(\.title).joined(separator: ", ")
            if open.count == 1 { return language.pick("One reminder\(when): \(names).", "\(when)ერთი შეხსენება გაქვს: \(names).") }
            let more = open.count > 2 ? language.pick(" and \(open.count - 2) more", " და კიდევ \(open.count - 2)") : ""
            return language.pick("\(open.count) reminders\(when): \(names)\(more).", "\(when)\(open.count) შეხსენება გაქვს: \(names)\(more).")

        case let .timers(timers):
            let running = timers.items.filter { $0.end > now }
            guard let first = running.min(by: { $0.end < $1.end }) else { return language.pick("No timer is running.", "ტაიმერი არ არის ჩართული.") }
            let minutes = Int((first.end.timeIntervalSince(now) / 60).rounded(.up))
            let name = first.name.map { "\($0): " } ?? ""
            return language.pick("\(name)\(minutes) \(minutes == 1 ? "minute" : "minutes") left.", "\(name)დარჩა \(minutes) წუთი.")

        case let .battery(battery):
            let charging = battery.isCharging ? language.pick(" and charging", " და იტენება") : ""
            return language.pick("The battery is at \(battery.percent) percent\(charging).", "ბატარეა \(battery.percent) პროცენტზეა\(charging).")

        case let .money(money):
            return language.pick("\(money.text(money.amount, money.from, language)) is \(money.text(money.result, money.to, language)).",
                                 "\(money.text(money.amount, money.from, language)) არის \(money.text(money.result, money.to, language)).")

        case let .answer(_, value): return value

        case let .setting(changed):
            let value = BlinkySetting.display(changed.value, in: language)
            return "\(changed.setting.title(in: language)): \(value)" + (value.last.map { ".!?".contains($0) } == true ? "" : ".")
        }
    }

    /// Everything on the card, for the model.
    public func facts(now: Date = Date()) -> String {
        func dates(_ zone: TimeZone = .current) -> WidgetDates { WidgetDates(language: .users, zone: zone, now: now) }
        func clean(_ text: String) -> String { ObservationFormatter.clean(text, max: 120) }
        switch self {
        case let .clock(clock):
            return "time" + (clock.city.map { " in \($0)" } ?? "") + ": " + dates(clock.zone).string(now, "EEEEdMMMMyyyyjmm")

        case let .weather(weather):
            let unit = weather.isFahrenheit ? "°F" : "°C"
            let dates = dates(weather.zone)
            func whole(_ degrees: Double) -> Int { Weather.whole(degrees) }
            let hours = weather.hours.map { "\(dates.time($0.time)) \(whole($0.degrees))\(unit) \($0.sky.name(in: .users)) rain \($0.rainChance)%" }
            let days = weather.days.map { "\(dates.string($0.date, "EEEdMMM")) \(whole($0.low))–\(whole($0.high))\(unit) \($0.sky.name(in: .users)) rain \($0.rainChance)%" }
            return """
            weather in \(clean(weather.place)) now: \(whole(weather.degrees))\(unit), feels like \(whole(weather.feelsLike)), \
            \(weather.sky.name(in: .users)), humidity \(weather.humidity)%, wind \(whole(weather.wind)) \(weather.isFahrenheit ? "mph" : "km/h")
            next hours: \(hours.joined(separator: "; "))
            days: \(days.joined(separator: "; "))
            """

        case let .agenda(agenda):
            guard !agenda.events.isEmpty else { return "calendar, \(agenda.when(dates())): nothing" }
            return "calendar, \(agenda.when(dates())):\n" + agenda.events.prefix(40).map { event in
                let day = dates().string(event.start, "EEEdMMM")
                let time = event.isAllDay ? "all day" : "\(dates().time(event.start))–\(dates().time(event.end))"
                return "- \(day) \(time) “\(clean(event.title))”" + (event.location.map { " at \(clean($0))" } ?? "")
            }.joined(separator: "\n")

        case let .reminders(reminders):
            let title = reminders.span == .today ? "reminders due today or overdue" : "open reminders"
            guard !reminders.items.isEmpty else { return "\(title): none" }
            return "\(title):\n" + reminders.items.prefix(40).map { item in
                "- “\(clean(item.title))”" + (item.due.map { " due \(dates().string($0, item.hasTime ? "EEEdMMMjmm" : "EEEdMMM"))" } ?? "") + (item.isDone ? " (done)" : "")
            }.joined(separator: "\n")

        case let .timers(timers):
            guard !timers.items.isEmpty else { return "timers: none running" }
            return "timers: " + timers.items.map { "\(clean($0.name ?? "unnamed")) \($0.remaining(at: now)) left" }.joined(separator: "; ")

        case let .battery(battery):
            return "battery: \(battery.percent)%" + (battery.isCharging ? ", charging" : "") + (battery.minutesLeft.map { ", \($0) minutes \(battery.isCharging ? "until full" : "left")" } ?? "")

        case let .money(money):
            return "\(money.amount) \(money.from) = \(String(format: "%.4f", money.result)) \(money.to) (daily rate)"

        case let .answer(title, value): return "shown: \(clean(title)) = \(clean(value))"
        case let .setting(changed): return changed.facts
        }
    }
}

extension BlinkyWidget.Agenda {
    /// "today", "tomorrow", "this week", "on Monday".
    func when(_ dates: WidgetDates) -> String {
        switch span {
        case .today: return dates.language.pick("today", "დღეს")
        case .tomorrow: return dates.language.pick("tomorrow", "ხვალ")
        case .week: return dates.language.pick("in the next 7 days", "უახლოეს 7 დღეში")
        case let .day(moment):
            guard let date = moment.date(in: dates.calendar) else { return "" }
            return dates.language.pick("on ", "") + dates.string(date, "EEEEdMMMM")
        }
    }
}

extension BlinkyWidget.Weather {
    public static func whole(_ degrees: Double) -> Int { Int(degrees.rounded()) }

    /// A dash before a number is easily lost when it is read aloud.
    private static func spoken(_ degrees: Double, _ language: ReplyLanguage) -> String {
        let value = whole(degrees)
        return value < 0 ? language.pick("minus", "მინუს") + " \(-value)" : "\(value)"
    }

    public var tomorrow: Day? { days.count > 1 ? days[1] : nil }

    func sentence(in language: ReplyLanguage) -> String {
        let city = place.isEmpty ? "" : place
        switch span {
        case .now:
            let degrees = Self.spoken(degrees, language)
            let rain = !sky.isWet && (days.first?.rainChance ?? 0) >= 50
                ? language.pick(" Rain is likely later.", " მოგვიანებით წვიმაა მოსალოდნელი.") : ""
            return language.pick("It's \(degrees) \(abs(Self.whole(self.degrees)) == 1 ? "degree" : "degrees") and \(sky.now(in: language))\(city.isEmpty ? "" : " in \(city)").",
                                 "\(city.isEmpty ? "ახლა" : "\(city): ახლა") \(degrees) გრადუსია, \(sky.now(in: language)).") + rain
        case .tomorrow:
            guard let day = tomorrow else { return language.pick("I couldn't get tomorrow's forecast.", "ხვალის პროგნოზი ვერ ვნახე.") }
            return language.pick("Tomorrow: \(Self.spoken(day.low, language)) to \(Self.spoken(day.high, language)) degrees, \(day.sky.name(in: language).lowercased()).",
                                 "ხვალ \(Self.spoken(day.low, language))-დან \(Self.spoken(day.high, language)) გრადუსამდე, \(day.sky.name(in: language)).")
        case .week:
            let low = Self.spoken(days.map(\.low).min() ?? degrees, language), high = Self.spoken(days.map(\.high).max() ?? degrees, language)
            let dates = WidgetDates(language: language, zone: zone)
            let wet = days.filter(\.sky.isWet).map { dates.string($0.date, "EEEE") }
            let range = language.pick("From \(low) to \(high) degrees this week", "ამ კვირაში \(low)-დან \(high) გრადუსამდე იქნება")
            if wet.isEmpty { return range + language.pick(", and dry.", ", ნალექის გარეშე.") }
            if wet.count >= 4 { return range + language.pick(", wet on most days.", ", უმეტესად ნალექიანი.") }
            return range + language.pick(". Rain or snow on \(wet.joined(separator: ", ")).", ". ნალექია მოსალოდნელი: \(wet.joined(separator: ", ")).")
        }
    }
}

extension BlinkyWidget.Money {
    /// "100 US dollars"
    public func text(_ amount: Double, _ code: String, _ language: ReplyLanguage) -> String {
        Self.number(amount, language) + " " + Self.name(code, amount: amount, language)
    }

    public static func number(_ amount: Double, _ language: ReplyLanguage) -> String {
        let formatter = NumberFormatter()
        formatter.locale = language.locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = abs(amount) >= 1 || amount == 0 ? 2 : 4
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
    }

    static func name(_ code: String, amount: Double, _ language: ReplyLanguage) -> String {
        if language == .georgian {
            // The system's own name is "ქართული ლარი": nobody says that at home.
            if code == "GEL" { return "ლარი" }
            return language.locale.localizedString(forCurrencyCode: code) ?? code
        }
        let text = amount.formatted(.currency(code: code).presentation(.fullName).locale(language.locale))
        let name = text.drop { !$0.isLetter }
        return name.isEmpty ? code : String(name)
    }
}

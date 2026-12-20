import BlinkyCore
import SwiftUI

/// One of Blinky's cards, as drawn in the island and in Settings.
struct WidgetView: View {
    let widget: BlinkyWidget
    let language: ReplyLanguage
    /// Nothing can be pressed (Settings shows samples).
    var isSample = false
    var onAction: (WidgetAction) -> Void = { _ in }

    var body: some View {
        switch widget {
        case let .clock(clock): ClockCard(clock: clock, language: language)
        case let .weather(weather): WeatherCard(weather: weather, language: language)
        case let .agenda(agenda): AgendaCard(agenda: agenda, language: language, onAction: onAction)
        case let .reminders(reminders): RemindersCard(reminders: reminders, language: language, isSample: isSample, onAction: onAction)
        case let .timers(timers): TimersCard(timers: timers, language: language, isSample: isSample, onAction: onAction)
        case let .battery(battery): BatteryCard(battery: battery, language: language)
        case let .money(money): MoneyCard(money: money, language: language)
        case let .answer(title, value): AnswerCard(title: title, value: value)
        case let .setting(changed): ChangedSettingCard(changed: changed, language: language, onAction: onAction)
        }
    }
}

private extension ReplyLanguage {
    func say(_ english: String, _ georgian: String) -> String { self == .georgian ? georgian : english }
}

/// Rounded digits that don't jump when they change.
private func cardDigits(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
    .system(size: size, weight: weight, design: .rounded).monospacedDigit()
}

// MARK: - Clock

private struct ClockCard: View {
    let clock: BlinkyWidget.Clock
    let language: ReplyLanguage
    @Environment(\.widgetNow) private var fixedNow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = fixedNow ?? Date()
            let dates = WidgetDates(language: language, zone: clock.zone, now: now)
            WidgetCard {
                VStack(alignment: .leading, spacing: 12) {
                    if clock.isAboutDate {
                        day(dates)
                        ClockWeek(dates: dates)
                    } else {
                        time(dates)
                        // The time here says nothing new when it is the same.
                        if clock.city != nil, clock.zone.secondsFromGMT(for: now) != TimeZone.current.secondsFromGMT(for: now) {
                            ClockHere(dates: WidgetDates(language: language, now: now))
                        }
                    }
                }
            }
        }
    }

    private func time(_ dates: WidgetDates) -> some View {
        let (digits, period) = dates.clock(dates.now)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                if let place = clock.city ?? dates.city { Text(place).font(.system(size: 13, weight: .semibold)).minimumScaleFactor(0.8).line(16) }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(digits).font(cardDigits(42, .medium)).tracking(-0.42).lineLimit(1).minimumScaleFactor(0.6)
                    if let period { Text(period).font(cardDigits(18)).foregroundStyle(WidgetColors.secondary).fixedSize() }
                }
                .fixedSize(horizontal: false, vertical: true).frame(height: 48)
                small(clock.city == nil ? dates.string(dates.now, "EEEEdMMMM") : dates.distance(from: .current))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            ClockFace(date: dates.now, zone: clock.zone).frame(width: 68, height: 68)
        }
    }

    private func day(_ dates: WidgetDates) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(dates.string(dates.now, "EEEE")).font(cardDigits(28)).minimumScaleFactor(0.7).line(34)
            small([dates.string(dates.now, "dMMMMyyyy"), clock.city ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
        }
        .accessibilityElement(children: .combine)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(WidgetColors.secondary).minimumScaleFactor(0.75).line(16)
    }
}

/// Under the time of another city: the time here.
private struct ClockHere: View {
    let dates: WidgetDates
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Text(dates.here).font(.system(size: 12.5)).foregroundStyle(WidgetColors.secondary).minimumScaleFactor(0.75).line(16)
            Spacer(minLength: 0)
            Text(dates.time(dates.now)).font(cardDigits(14)).fixedSize().line(17)
        }
        .padding(.top, 11)
        .overlay(alignment: .top) { Rectangle().fill(WidgetColors.shade(colorScheme, light: 0.1, dark: 0.14)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// The days of this week, today in a filled circle.
private struct ClockWeek: View {
    let dates: WidgetDates

    var body: some View {
        HStack(spacing: 0) {
            let days = dates.week()
            ForEach(days, id: \.self) { day in
                let isToday = dates.calendar.isDate(day, inSameDayAs: dates.now)
                if day != days.first { Spacer(minLength: 0) }
                VStack(spacing: 3) {
                    Text(letter(day)).font(.system(size: 11, weight: .semibold)).foregroundStyle(isToday ? WidgetColors.text : WidgetColors.secondary).line(14)
                    Text(dates.calendar.component(.day, from: day).formatted())
                        .font(cardDigits(15, isToday ? .bold : .medium))
                        .foregroundStyle(isToday ? BlinkyTheme.onStrong : WidgetColors.text)
                        .frame(width: 30, height: 30)
                        .background { if isToday { Circle().fill(BlinkyTheme.strong) } }
                }
                .frame(width: 30)
            }
        }
        .accessibilityHidden(true)
    }

    private func letter(_ day: Date) -> String {
        dates.calendar.veryShortStandaloneWeekdaySymbols[dates.calendar.component(.weekday, from: day) - 1]
    }
}

private struct ClockFace: View {
    let date: Date
    let zone: TimeZone
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.widgetNow) private var fixedNow

    var body: some View {
        ZStack {
            face
            // Only the hand is drawn every second, and only while the card shows.
            if let fixedNow {
                secondHand(fixedNow)
            } else if !reduceMotion {
                TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 1)) { _ in secondHand(Date()) }
            }
        }
        .accessibilityHidden(true)
    }

    private static let black = BlinkyPalette.rgb(0x1C1C1C), red = BlinkyPalette.red

    private var face: some View {
        Canvas { context, size in
            let unit = size.width / 100
            let disc = Path(ellipseIn: CGRect(x: unit, y: unit, width: 98 * unit, height: 98 * unit))
            context.fill(disc, with: .color(.white))
            context.stroke(disc, with: .color(colorScheme == .dark ? .white : BlinkyPalette.rgb(0xC9C9C9)), lineWidth: 1.8 * unit)
            for mark in 0..<12 {
                let isQuarter = mark % 3 == 0
                Self.hand(context, size, Double(mark) / 12, from: isQuarter ? 0.76 : 0.83, to: 0.86, isQuarter ? 4 : 2.8, isQuarter ? Self.black : BlinkyPalette.rgb(0x7A7A7A))
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            let minutes = Double(parts.minute ?? 0) / 60
            Self.hand(context, size, (Double((parts.hour ?? 0) % 12) + minutes) / 12, from: 0, to: 0.44, 7.4, Self.black)
            Self.hand(context, size, minutes, from: 0, to: 0.66, 5, Self.black)
            if fixedNow == nil, reduceMotion { context.fill(Self.dot(size, 4.4), with: .color(Self.black)) }
        }
    }

    private func secondHand(_ now: Date) -> some View {
        Canvas { context, size in
            Self.hand(context, size, 0, from: -0.16, to: 0.72, 2.2, Self.red)
            context.fill(Self.dot(size, 4.4), with: .color(Self.red))
            context.fill(Self.dot(size, 1.5), with: .color(.white))
        }
        // The tick can come a moment early.
        .rotationEffect(.degrees(((now.timeIntervalSinceReferenceDate + 0.05).rounded(.down)).truncatingRemainder(dividingBy: 60) * 6))
    }

    private static func dot(_ size: CGSize, _ radius: Double) -> Path {
        let radius = radius * size.width / 100
        return Path(ellipseIn: CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius, width: 2 * radius, height: 2 * radius))
    }

    /// A line from the middle, in parts of a full turn and of the radius. Widths are hundredths of the face.
    private static func hand(_ context: GraphicsContext, _ size: CGSize, _ turn: Double, from inner: Double, to outer: Double, _ width: Double, _ color: Color) {
        let angle = turn * 2 * .pi - .pi / 2, radius = size.width / 2
        func point(_ part: Double) -> CGPoint { CGPoint(x: radius + cos(angle) * radius * part, y: size.height / 2 + sin(angle) * radius * part) }
        var path = Path()
        path.move(to: point(inner))
        path.addLine(to: point(outer))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * size.width / 100, lineCap: .round))
    }
}

// MARK: - Weather

private struct WeatherCard: View {
    let weather: BlinkyWidget.Weather
    let language: ReplyLanguage
    @Environment(\.widgetNow) private var fixedNow

    private var dates: WidgetDates { WidgetDates(language: language, zone: weather.zone, now: fixedNow ?? Date()) }
    private func degrees(_ value: Double) -> String { "\(BlinkyWidget.Weather.whole(value))°" }
    /// The day or night the picture shows.
    private var sky: Sky { weather.span == .tomorrow ? weather.tomorrow?.sky ?? weather.sky : weather.sky }
    private var isDay: Bool { weather.span == .tomorrow || weather.isDay }

    private func icon(_ sky: Sky, isDay: Bool = true, size: CGFloat) -> some View {
        let icon = sky.icon(isDay: isDay)
        return BlinkyIcon(icon.name, size: size, accent: icon.accent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            top
            switch weather.span {
            case .now:
                details
                hours(Array(stride(from: 0, to: min(weather.hours.count, 12), by: 2)).map { weather.hours[$0] })
            case .tomorrow:
                hours(tomorrowHours).padding(.bottom, 3)
            case .week:
                week
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(LinearGradient(colors: backdrop, startPoint: .top, endPoint: .bottom)))
        .accessibilityElement(children: .combine)
    }

    /// The place and the name of the sky each have a line of their own, as both can be long.
    private var top: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                Text([weather.place, weather.span == .tomorrow ? language.say("Tomorrow", "ხვალ") : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 13, weight: .semibold)).minimumScaleFactor(0.8).line(16)
                    .padding(.trailing, 46)
                HStack(alignment: .bottom, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if weather.span == .tomorrow, let day = weather.tomorrow {
                            Text(degrees(day.high)).font(cardDigits(42, .medium))
                            Text(degrees(day.low)).font(cardDigits(24, .medium)).opacity(0.8)
                        } else {
                            Text(degrees(weather.degrees)).font(cardDigits(42, .medium))
                        }
                    }
                    .fixedSize()
                    .frame(height: 50)
                    Spacer(minLength: 0)
                    Text(sky.name(in: language)).font(.system(size: 12.5, weight: .medium)).minimumScaleFactor(0.65).line(15).padding(.bottom, 8)
                }
            }
            icon(sky, isDay: isDay, size: 31).frame(height: 38)
        }
    }

    /// Without the humidity where all three don't fit.
    private var details: some View {
        ViewThatFits(in: .horizontal) {
            details(withHumidity: true)
            details(withHumidity: false)
        }
    }

    private func details(withHumidity: Bool) -> some View {
        HStack(spacing: 12) {
            detail(.thermometer, language.say("Feels \(degrees(weather.feelsLike))", "იგრძნობა \(degrees(weather.feelsLike))"))
            detail(.wind, "\(BlinkyWidget.Weather.whole(weather.wind)) \(weather.isFahrenheit ? "mph" : language.say("km/h", "კმ/სთ"))", gap: 5)
            if withHumidity { detail(.humidity, "\(weather.humidity)%") }
        }
        .frame(height: 16)
    }

    private func detail(_ icon: BlinkyIcon.Name, _ text: String, gap: CGFloat = 3) -> some View {
        HStack(spacing: gap) {
            BlinkyIcon(icon, size: 12).frame(width: 14)
            Text(text).font(.system(size: 12, weight: .medium)).minimumScaleFactor(0.8).line(15)
        }
    }

    private var tomorrowHours: [BlinkyWidget.Weather.Hour] {
        guard let day = weather.tomorrow else { return [] }
        return weather.hours.filter { hour in
            let hours = hour.time.timeIntervalSince(day.date) / 3600
            return hours >= 8 && hours < 24 && Int(hours.rounded()) % 3 == 0
        }
    }

    /// Smaller labels where the hours stand close together.
    @ViewBuilder private func hours(_ hours: [BlinkyWidget.Weather.Hour]) -> some View {
        if hours.count >= 3 {
            ViewThatFits(in: .horizontal) {
                self.hours(hours, isTight: false)
                self.hours(hours, isTight: true)
            }
            .padding(.top, 11)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.25)).frame(height: 1) }
        }
    }

    private func hours(_ hours: [BlinkyWidget.Weather.Hour], isTight: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(hours, id: \.time) { hour in
                VStack(spacing: 5) {
                    Text(dates.string(hour.time, "j")).font(.system(size: isTight ? 10 : 11.5, weight: .medium)).minimumScaleFactor(0.8).line(isTight ? 12 : 14)
                    icon(hour.sky, isDay: hour.isDay, size: 16).frame(height: 20).accessibilityLabel(hour.sky.name(in: language))
                    Text(degrees(hour.degrees)).font(cardDigits(13.5)).line(16)
                    // The line is there for every hour, so the columns stay level.
                    if hours.contains(where: { $0.rainChance >= 30 }) {
                        Text(hour.rainChance >= 30 ? "\(hour.rainChance)%" : " ")
                            .font(.system(size: isTight ? 10 : 11, weight: .semibold)).foregroundStyle(Sky.wet).line(12)
                    }
                }
                .frame(minWidth: isTight ? 0 : 44, maxWidth: .infinity)
            }
        }
    }

    private var week: some View {
        ViewThatFits(in: .horizontal) {
            week(isTight: false)
            week(isTight: true)
        }
        .padding(.top, 11)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.25)).frame(height: 1) }
    }

    private func week(isTight: Bool) -> some View {
        let low = weather.days.map(\.low).min() ?? 0, high = weather.days.map(\.high).max() ?? 1
        return VStack(spacing: 8) {
            ForEach(weather.days, id: \.date) { day in
                HStack(spacing: isTight ? 5 : 8) {
                    Text(dates.calendar.isDate(day.date, inSameDayAs: dates.now) ? language.say("Today", "დღეს") : dates.string(day.date, "EEE"))
                        .font(.system(size: 12.5, weight: .medium)).minimumScaleFactor(0.8).line(15).frame(width: isTight ? 37 : 44, alignment: .leading)
                    icon(day.sky, size: 14.5).frame(width: isTight ? 20 : 22).accessibilityLabel(day.sky.name(in: language))
                    Text(day.rainChance >= 30 ? "\(day.rainChance)%" : "").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Sky.wet)
                        .minimumScaleFactor(0.8).line(14).frame(width: isTight ? 28 : 32, alignment: .leading)
                    Text(degrees(day.low)).font(cardDigits(13, .medium)).foregroundStyle(BlinkyPalette.rgb(0xE3EDF9))
                        .minimumScaleFactor(0.8).line(15).frame(width: isTight ? 27 : 30, alignment: .trailing)
                    GeometryReader { area in
                        let scale = area.size.width / max(1, high - low)
                        Capsule().fill(.black.opacity(0.25))
                        Capsule().fill(.white)
                            .frame(width: max(5, (day.high - day.low) * scale)).offset(x: (day.low - low) * scale)
                    }
                    .frame(minWidth: isTight ? 20 : 60, idealWidth: 60, maxWidth: .infinity)
                    .frame(height: 5)
                    Text(degrees(day.high)).font(cardDigits(13)).minimumScaleFactor(0.8).line(15).frame(width: isTight ? 27 : 30, alignment: .trailing)
                }
                .frame(height: 18)
            }
        }
    }

    /// Dark enough down to the lower edge for small white words.
    private var backdrop: [Color] {
        let colors: (UInt32, UInt32)
        switch (sky, isDay) {
        case (.clear, true), (.partlyCloudy, true): colors = (0x17509F, 0x2A6BBD)
        case (.clear, false), (.partlyCloudy, false): colors = (0x12172F, 0x2C3560)
        case (.snow, true), (.sleet, true): colors = (0x3D5470, 0x546C8A)
        case (.storm, _): colors = (0x2B2F4A, 0x484D70)
        case (_, true): colors = (0x394859, 0x55687D)
        case (_, false): colors = (0x202938, 0x3D4859)
        }
        return [BlinkyPalette.rgb(colors.0), BlinkyPalette.rgb(colors.1)]
    }
}

// MARK: - Calendar

private struct AgendaCard: View {
    let agenda: BlinkyWidget.Agenda
    let language: ReplyLanguage
    let onAction: (WidgetAction) -> Void
    private static let limit = 5
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetNow) private var fixedNow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = fixedNow ?? Date()
            let dates = WidgetDates(language: language, now: now)
            let shown = visible(now)
            WidgetCard {
                VStack(alignment: .leading, spacing: 10) {
                    WidgetHeading(icon: .calendar, color: BlinkyTheme.red, title: title(dates)) {
                        if let added = agenda.addedID { WidgetTextButton(title: language.say("Undo", "გაუქმება")) { onAction(.undoAdding(added)) } }
                    }
                    if agenda.events.isEmpty { emptyLine(language.say("Nothing planned", "თავისუფალი ხარ")) }
                    ForEach(shown) { event in row(event, dates, now) }
                    if agenda.events.count > shown.count { moreLine(agenda.events.count - shown.count, language) }
                }
            }
        }
    }

    /// What is still to come first: a long day should not show only its morning. What was just added always shows.
    private func visible(_ now: Date) -> [BlinkyWidget.Event] {
        let events = agenda.events
        guard events.count > Self.limit else { return events }
        let firstOpen = events.firstIndex { $0.end > now && !$0.isAllDay } ?? 0
        let start = min(firstOpen, events.count - Self.limit)
        var shown = Array(events[start..<start + Self.limit])
        if let added = events.first(where: { $0.id == agenda.addedID }), !shown.contains(added) { shown[Self.limit - 1] = added }
        return shown
    }

    private func title(_ dates: WidgetDates) -> String {
        switch agenda.span {
        case .today: return language.say("Today", "დღეს") + ", " + dates.string(dates.now, "dMMMM")
        case .tomorrow: return language.say("Tomorrow", "ხვალ")
        case .week: return language.say("Next 7 days", "უახლოესი 7 დღე")
        case let .day(moment): return moment.date(in: dates.calendar).map { dates.string($0, "EEEEdMMMM") } ?? ""
        }
    }

    private func row(_ event: BlinkyWidget.Event, _ dates: WidgetDates, _ now: Date) -> some View {
        let isOver = event.end <= now && !event.isAllDay
        let isNow = event.start <= now && !isOver && !event.isAllDay
        return HStack(alignment: .top, spacing: 10) {
            Capsule().fill(WidgetColors.calendar(event.color, colorScheme)).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .top, spacing: 8) {
                    Text(event.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true).frame(minHeight: 18)
                    Spacer(minLength: 0)
                    if isNow {
                        Text(language.say("Now", "ახლა")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                            .fixedSize().padding(.horizontal, 8).frame(height: 18).background(Capsule().fill(WidgetColors.redPill))
                    }
                }
                Text(below(event, dates)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(WidgetColors.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 16)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .opacity(isOver ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }

    /// When, and where if it is a place: "8:26 PM – 9:26 PM · Vera".
    private func below(_ event: BlinkyWidget.Event, _ dates: WidgetDates) -> String {
        let time = event.isAllDay ? language.say("All day", "მთელი დღე") : "\(dates.time(event.start)) – \(dates.time(event.end))"
        let when = agenda.span == .week ? "\(dates.day(event.start)), \(time)" : time
        guard let place = event.location, !place.isEmpty, !place.hasPrefix("http") else { return when }
        let lines = place.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }
        return when + " · " + lines.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// What a list says when there is nothing in it.
private func emptyLine(_ text: String) -> some View {
    Text(text).font(.system(size: 15, weight: .medium)).minimumScaleFactor(0.8).line(18)
}

private func moreLine(_ count: Int, _ language: ReplyLanguage) -> some View {
    Text(language.say("and \(count) more", "და კიდევ \(count)")).font(.system(size: 12.5)).foregroundStyle(WidgetColors.secondary).line(16)
}

// MARK: - Reminders

private struct RemindersCard: View {
    let reminders: BlinkyWidget.Reminders
    let language: ReplyLanguage
    let isSample: Bool
    let onAction: (WidgetAction) -> Void
    private static let limit = 6
    @Environment(\.widgetNow) private var fixedNow

    var body: some View {
        let dates = WidgetDates(language: language, now: fixedNow ?? Date())
        WidgetCard {
            VStack(alignment: .leading, spacing: 10) {
                WidgetHeading(icon: .checklist, color: BlinkyTheme.violet, title: title) {
                    if let added = reminders.addedID { WidgetTextButton(title: language.say("Undo", "გაუქმება")) { onAction(.undoAdding(added)) } }
                }
                if reminders.items.isEmpty { emptyLine(language.say("All done", "ყველაფერი შესრულებულია")) }
                ForEach(reminders.items.prefix(Self.limit)) { item in row(item, dates) }
                if reminders.items.count > Self.limit { moreLine(reminders.items.count - Self.limit, language) }
            }
        }
    }

    private var title: String {
        if reminders.addedID != nil { return language.say("Reminder added", "შეხსენება დაემატა") }
        return reminders.span == .today ? language.say("Reminders today", "დღევანდელი შეხსენებები") : language.say("Reminders", "შეხსენებები")
    }

    private func row(_ item: BlinkyWidget.Reminder, _ dates: WidgetDates) -> some View {
        let isLate = !item.isDone && (item.due.map { item.hasTime ? $0 < dates.now : $0 < dates.calendar.startOfDay(for: dates.now) } ?? false)
        return HStack(alignment: .top, spacing: 9) {
            let circle = BlinkyIcon(item.isDone ? .checkCircle : .circle, size: 16).foregroundStyle(item.isDone ? BlinkyTheme.violet : WidgetColors.secondary)
            if isSample {
                circle.opacity(0.8)
            } else {
                Button { onAction(.toggleReminder(item.id)) } label: { circle.contentShape(Circle().inset(by: -5)) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isDone ? language.say("Mark as not done", "დაბრუნება") : language.say("Mark as done", "შესრულებულია"))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13.5, weight: item.isDone ? .medium : .semibold)).lineLimit(2)
                    .strikethrough(item.isDone).foregroundStyle(item.isDone ? WidgetColors.secondary : WidgetColors.text).frame(minHeight: 18)
                if let due = item.due {
                    Text(dates.due(due, hasTime: item.hasTime)).font(.system(size: 12.5, weight: isLate ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(isLate ? BlinkyTheme.red : WidgetColors.secondary).minimumScaleFactor(0.8).line(16)
                }
            }
            .padding(.top, 1)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Timers

private struct TimersCard: View {
    let timers: BlinkyWidget.Timers
    let language: ReplyLanguage
    let isSample: Bool
    let onAction: (WidgetAction) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetNow) private var fixedNow

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let now = fixedNow ?? Date()
            WidgetCard {
                VStack(alignment: .leading, spacing: 12) {
                    if timers.items.isEmpty {
                        WidgetHeading(icon: .timer, color: WidgetColors.text, title: language.say("No timers", "ტაიმერი არ არის"))
                    }
                    ForEach(timers.items) { timer in row(timer, now) }
                }
            }
        }
    }

    private func row(_ timer: BlinkyTimer, _ now: Date) -> some View {
        let isOver = timer.end <= now
        return HStack(spacing: 14) {
            ring(timer, now, isOver: isOver)
            VStack(alignment: .leading, spacing: 0) {
                Text(isOver ? language.say("Time's up", "დრო ამოიწურა") : timer.remaining(at: now))
                    .font(cardDigits(isOver ? 20 : 28)).minimumScaleFactor(0.6).line(isOver ? 25 : 33)
                Text(timer.name ?? length(timer)).font(.system(size: 12.5)).foregroundStyle(WidgetColors.secondary).minimumScaleFactor(0.8).line(16)
            }
            Spacer(minLength: 0)
            if !isOver, !isSample { WidgetTextButton(title: language.say("Cancel", "გაუქმება")) { onAction(.cancelTimer(timer.id)) } }
        }
    }

    /// Running: a ring that empties. Over: a yellow disc with a bell.
    private func ring(_ timer: BlinkyTimer, _ now: Date, isOver: Bool) -> some View {
        ZStack {
            if isOver {
                Circle().fill(WidgetColors.yellow)
                BlinkyIcon(.bell, size: 19).foregroundStyle(BlinkyPalette.ink)
            } else {
                Circle().inset(by: 2.5).stroke(WidgetColors.shade(colorScheme, light: 0.1, dark: 0.18), lineWidth: 5)
                Circle().inset(by: 2.5).trim(from: 0, to: timer.fractionLeft(at: now))
                    .stroke(WidgetColors.text, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                BlinkyIcon(.timer, size: 16)
            }
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }

    private func length(_ timer: BlinkyTimer) -> String {
        let seconds = Int(timer.end.timeIntervalSince(timer.start).rounded())
        if seconds % 3600 == 0 { return language.say("\(seconds / 3600)-hour timer", "\(seconds / 3600)-საათიანი ტაიმერი") }
        if seconds % 60 == 0 { return language.say("\(seconds / 60)-minute timer", "\(seconds / 60)-წუთიანი ტაიმერი") }
        return language.say("Timer", "ტაიმერი")
    }
}

// MARK: - Battery, money, answers

private struct BatteryCard: View {
    let battery: BlinkyWidget.Battery
    let language: ReplyLanguage

    var body: some View {
        WidgetCard {
            HStack(spacing: 16) {
                BatteryRing(battery: battery)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(battery.percent)%").font(cardDigits(32)).line(38)
                    Text(below).font(.system(size: 12.5)).foregroundStyle(WidgetColors.secondary).minimumScaleFactor(0.75).line(16)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var below: String {
        guard let minutes = battery.minutesLeft else { return battery.isCharging ? language.say("Charging", "იტენება") : language.say("Battery", "ბატარეა") }
        let rest = language.say("\(minutes % 60) min", "\(minutes % 60) წთ")
        let time = minutes < 60 ? rest : language.say("\(minutes / 60) h ", "\(minutes / 60) სთ ") + rest
        return battery.isCharging ? language.say("Full in \(time)", "სავსე იქნება: \(time)") : language.say("\(time) left", "დარჩა \(time)")
    }
}

/// The charge around a small Mac. While it charges, the ring is open at the top and a bolt sits in the opening.
private struct BatteryRing: View {
    let battery: BlinkyWidget.Battery
    @Environment(\.colorScheme) private var colorScheme

    private static let bolt = "M1.4 -33.2L-4 -26.6c-.3.4 0 .8.4.8H-.5l-.8 4.6c-.1.6.6.9.9.4L5 -27.4c.3-.4 0-.8-.4-.8H1.5l.8-4.6c.1-.6-.6-.8-.9-.4Z"
    private static let mac = "M-7.5 -8h15a2.2 2.2 0 0 1 2.2 2.2V4H-9.7v-9.8A2.2 2.2 0 0 1 -7.5 -8ZM-12.5 7.6h25"

    var body: some View {
        let open = battery.isCharging ? 27.0 : 0
        let whole = 1 - 2 * open / 360, level = min(1, max(0.01, Double(battery.percent) / 100))
        let color = battery.percent <= 20 && !battery.isCharging ? BlinkyTheme.red : BlinkyTheme.green
        let style = StrokeStyle(lineWidth: 6, lineCap: .round)
        ZStack {
            Circle().inset(by: 4).trim(from: 0, to: whole).stroke(WidgetColors.shade(colorScheme, light: 0.1, dark: 0.18), style: style).rotationEffect(.degrees(open - 90))
            Circle().inset(by: 4).trim(from: 0, to: whole * level).stroke(color, style: style).rotationEffect(.degrees(open - 90))
            if battery.isCharging { drawing(Self.bolt, x: -0.5, y: 0.8).fill(color) }
            drawing(Self.mac).stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 64, height: 64)
        .accessibilityHidden(true)
    }

    /// Both are drawn around the middle of the ring.
    private func drawing(_ data: String, x: Double = 0, y: Double = 0) -> Path {
        Path(SVGPath.path(data)).offsetBy(dx: 32 + x, dy: 32 + y)
    }
}

private struct MoneyCard: View {
    let money: BlinkyWidget.Money
    let language: ReplyLanguage

    var body: some View {
        WidgetCard {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(BlinkyWidget.Money.number(money.amount, language)) \(money.from)").font(.system(size: 13, weight: .semibold)).foregroundStyle(WidgetColors.secondary)
                    .minimumScaleFactor(0.8).line(16)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(BlinkyWidget.Money.number(money.result, language)).font(cardDigits(30)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(money.to).font(.system(size: 15, weight: .bold)).foregroundStyle(BlinkyTheme.teal).fixedSize()
                }
                .fixedSize(horizontal: false, vertical: true).frame(height: 36)
                Text("1 \(money.from) = \(money.rate.formatted(.number.precision(.significantDigits(1...5)).locale(language.locale))) \(money.to) · "
                     + WidgetDates(language: language).string(money.asOf, "dMMM"))
                    .font(.system(size: 12.5).monospacedDigit()).foregroundStyle(WidgetColors.secondary).minimumScaleFactor(0.75).line(16)
            }
        }
    }
}

/// Something Blinky changed about himself, with a way back.
private struct ChangedSettingCard: View {
    let changed: BlinkyWidget.ChangedSetting
    let language: ReplyLanguage
    let onAction: (WidgetAction) -> Void

    private func shown(_ value: String) -> String { BlinkySetting.display(value, in: language) }

    var body: some View {
        WidgetCard {
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeading(icon: icon, color: WidgetColors.text, title: changed.setting.title(in: language)) {
                    if changed.old != nil { WidgetTextButton(title: language.say("Undo", "გაუქმება")) { onAction(.undoSetting(changed.id)) } }
                }
                VStack(alignment: .leading, spacing: 2) {
                    let isLong = changed.value.count > 30
                    Text(shown(changed.value)).font(cardDigits(isLong ? 15 : 21)).lineLimit(4).minimumScaleFactor(0.7).frame(minHeight: isLong ? 18 : 25)
                    if let below { Text(below).font(.system(size: 12.5)).foregroundStyle(WidgetColors.secondary).line(16) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var below: String? {
        guard let old = changed.old else { return language.say("It was like that already", "ისედაც ასე იყო") }
        return old.isEmpty ? nil : language.say("Before: \(old)", "მანამდე: \(shown(old))")
    }

    private var icon: BlinkyIcon.Name {
        switch changed.setting {
        case .voice, .speed, .talk: return .waveform
        case .model, .thinking: return .brain
        case .language, .listener, .pause, .wake, .openEarly, .startEarly, .thinkAhead: return .mic
        case .city, .temperature: return .cloudSun
        case .about, .forget, .learning: return .bookmark
        case .mouse: return .cursor
        default: return .gear
        }
    }
}

private struct AnswerCard: View {
    let title: String
    let value: String

    var body: some View {
        WidgetCard {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(WidgetColors.secondary).lineLimit(2).frame(minHeight: 16)
                let isLong = value.count > 14
                Text(value).font(cardDigits(isLong ? 19 : 28)).lineLimit(3).minimumScaleFactor(0.6).textSelection(.enabled).frame(minHeight: isLong ? 23 : 33)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

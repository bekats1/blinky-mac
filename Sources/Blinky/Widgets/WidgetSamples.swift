import AppKit
import BlinkyCore
import SwiftUI

/// Made-up cards, for Settings (what Blinky can show) and for looking at the design (`--widget-snapshot`).
enum WidgetSamples {
    static func weather(_ language: ReplyLanguage, _ span: WeatherSpan = .now, sky: Sky = .partlyCloudy, isDay: Bool = true,
                        isFahrenheit: Bool = false, place: String? = nil, now: Date = Date()) -> BlinkyWidget {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now), hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        func degrees(_ celsius: Double) -> Double { isFahrenheit ? celsius * 1.8 + 32 : celsius }
        let skies: [Sky] = [sky, .cloudy, .rain, .clear, .partlyCloudy, .snow, .clear]
        return .weather(.init(
            place: place ?? (language == .georgian ? "თბილისი" : "Tbilisi"), zone: .current, span: span, isFahrenheit: isFahrenheit,
            degrees: degrees(12), feelsLike: degrees(10), humidity: 54, wind: 11, sky: sky, isDay: isDay,
            hours: (0..<36).map { index in
                let time = hour.addingTimeInterval(Double(index) * 3600), clock = calendar.component(.hour, from: time)
                return .init(time: time, degrees: degrees(12 - abs(Double(clock) - 15) * 0.7), sky: index == 6 ? .rain : sky,
                             isDay: (8..<18).contains(clock), rainChance: index == 6 ? 60 : 5)
            },
            days: skies.enumerated().map { index, sky in
                .init(date: today.addingTimeInterval(Double(index) * 86_400 + 3600), low: degrees([5, 4, 6, 1, -2, -3, 0][index]),
                      high: degrees([13, 11, 9, 8, 6, 2, 7][index]), sky: sky, rainChance: sky.isWet ? 70 : 10)
            }))
    }

    static func agenda(_ language: ReplyLanguage, now: Date = Date()) -> BlinkyWidget {
        let georgian = language == .georgian
        return .agenda(.init(span: .today, events: [
            .init(id: "1", title: georgian ? "დიზაინის განხილვა" : "Design review", start: now.addingTimeInterval(-900), end: now.addingTimeInterval(1800), color: 0x4F9DEB),
            .init(id: "2", title: georgian ? "სადილი ანასთან" : "Lunch with Ana", start: now.addingTimeInterval(5400), end: now.addingTimeInterval(9000), color: 0x7F76E3,
                  location: georgian ? "ვერა" : "Vera"),
        ]))
    }

    static func reminders(_ language: ReplyLanguage, now: Date = Date()) -> BlinkyWidget {
        let georgian = language == .georgian
        return .reminders(.init(span: .today, items: [
            .init(id: "1", title: georgian ? "დავურეკო ბანკს" : "Call the bank", due: now.addingTimeInterval(-7200), hasTime: true),
            .init(id: "2", title: georgian ? "ვიყიდო ყვავილები" : "Buy flowers", due: now.addingTimeInterval(7200), hasTime: true),
            .init(id: "3", title: georgian ? "გავგზავნო ანგარიში" : "Send the invoice", isDone: true),
        ]))
    }

    static func timers(_ language: ReplyLanguage, now: Date = Date()) -> BlinkyWidget {
        .timers(.init([BlinkyTimer(name: language == .georgian ? "ჩაი" : "Tea", start: now.addingTimeInterval(-193), end: now.addingTimeInterval(407))]))
    }

    /// 100 dollars in lari for Georgian, in euros otherwise.
    static func money(_ language: ReplyLanguage, asOf day: Date = Date()) -> BlinkyWidget {
        language == .georgian ? .money(.init(amount: 100, from: "USD", to: "GEL", rate: 2.5874, asOf: day))
            : .money(.init(amount: 100, from: "USD", to: "EUR", rate: 0.9213, asOf: day))
    }

    private struct Section {
        let name: String
        let widgets: [BlinkyWidget]
    }

    /// The cards as they are drawn in Paper, in its three columns.
    private static func drawn(_ language: ReplyLanguage, _ now: Date) -> [[Section]] {
        let georgian = language == .georgian
        let tomorrow = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        let lunch = BlinkyWidget.Event(id: "1", title: georgian ? "სადილი ანასთან" : "Lunch with Ana", start: tomorrow.addingTimeInterval(13 * 3600),
                                    end: tomorrow.addingTimeInterval(14 * 3600), color: 0x7F76E3, location: georgian ? "ვერა" : "Vera")
        let day = Calendar.current.dateComponents([.year, .month, .day], from: tomorrow)
        let added = WidgetMoment(String(format: "%d-%02d-%02d", day.year!, day.month!, day.day!))!
        let skies: [BlinkyWidget] = [
            weather(language, now: now), weather(language, sky: .clear, now: now), weather(language, sky: .clear, isDay: false, now: now),
            weather(language, sky: .rain, now: now), weather(language, .tomorrow, now: now), weather(language, .week, now: now),
        ]
        let call = BlinkyWidget.Reminder(id: "1", title: georgian ? "დავურეკო ანას" : "Call Ana", due: now.addingTimeInterval(86_400), hasTime: true)
        let settings: [BlinkyWidget] = [
            .setting(.init(setting: .voice, value: georgian ? "Keto" : "Jessica", old: georgian ? "Giorgi" : "Eric")),
            .setting(.init(setting: .model, value: "Claude Opus 5.5", old: "Claude Sonnet 5.5")),
            .setting(.init(setting: .wake, value: "Off", old: "On")),
            .setting(.init(setting: .about, value: georgian ? "ჩემი ბრაუზერი არის Safari." : "My browser is Safari.", old: "")),
            .setting(.init(setting: .thinking, value: "Some", old: nil)),
        ]
        return [
            [Section(name: "Weather", widgets: skies)],
            [Section(name: "Clock", widgets: [.clock(.init()), city(georgian ? "ტოკიო" : "Tokyo", "Asia/Tokyo"), .clock(.init(isAboutDate: true))]),
             Section(name: "Calendar", widgets: [agenda(language, now: now), .agenda(.init(span: .tomorrow, events: [])),
                                                 .agenda(.init(span: .day(added), events: [lunch], addedID: "1"))]),
             Section(name: "Reminders", widgets: [reminders(language, now: now), .reminders(.init(span: .all, items: [call], addedID: "1")),
                                                  .reminders(.init(span: .today, items: []))])],
            [Section(name: "Timer", widgets: [timers(language, now: now), .timers(.init([BlinkyTimer(name: nil, start: now.addingTimeInterval(-600), end: now)])),
                                              .timers(.init([]))]),
             Section(name: "Battery", widgets: [.battery(.init(percent: 82, isCharging: true, minutesLeft: 47)),
                                                .battery(.init(percent: 14, isCharging: false, minutesLeft: 38))]),
             Section(name: "Money", widgets: [money(language, asOf: now)]),
             Section(name: "Answer", widgets: [.answer(title: "27 × 14", value: "378")]),
             Section(name: "Changed setting", widgets: settings)],
        ]
    }

    /// What live data also brings and Paper does not draw.
    private static func others(_ language: ReplyLanguage, _ now: Date) -> [[Section]] {
        let georgian = language == .georgian
        func at(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
        let long = georgian ? "კვარტლის შედეგების განხილვა დიზაინისა და მარკეტინგის გუნდებთან ერთად" : "Going over the results of the quarter with the design and marketing teams"
        let day: [BlinkyWidget.Event] = [
            .init(id: "1", title: georgian ? "ანას დაბადების დღე" : "Ana's birthday", start: at(-18), end: at(6), isAllDay: true, color: 0xF5B321),
            .init(id: "2", title: georgian ? "დილის შეხვედრა" : "Standup", start: at(-8), end: at(-7.5), color: 0x6FBF4A),
            .init(id: "3", title: long, start: at(-0.25), end: at(0.5), color: 0xE5402E,
                  location: georgian ? "დიდი საკონფერენციო ოთახი,\nმესამე სართული" : "The large conference room,\nthird floor"),
            .init(id: "4", title: georgian ? "ზარი" : "Call", start: at(1), end: at(1.5), color: 0x101010, location: "https://example.com/call"),
            .init(id: "5", title: georgian ? "ვარჯიში" : "Gym", start: at(2), end: at(3), color: 0xF2F2F2),
        ]
        let more = (6...8).map { BlinkyWidget.Event(id: "\($0)", title: georgian ? "ზარი \($0)" : "Call \($0)", start: at(Double($0) - 3), end: at(Double($0) - 2.5)) }
        let open = (1...8).map { (index: Int) -> BlinkyWidget.Reminder in
            let title = georgian ? "საქმე \(index)" : "Task \(index)"
            return .init(id: "\(index)", title: index == 1 ? long : title, due: index < 4 ? at(Double(index * 24)) : nil, hasTime: index == 2)
        }
        let place = georgian ? "სან-ფრანცისკო" : "San Francisco"
        // With their types written out: the compiler gives up on one long list.
        let skies: [BlinkyWidget] = [
            weather(language, sky: .snow, now: now), weather(language, sky: .storm, now: now), weather(language, sky: .fog, isDay: false, now: now),
            weather(language, sky: .sleet, now: now), weather(language, isFahrenheit: true, place: place, now: now),
            weather(language, .tomorrow, isFahrenheit: true, place: place, now: now),
        ]
        let clocks: [BlinkyWidget] = [
            city(georgian ? "დელი" : "Delhi", "Asia/Kolkata"), city(georgian ? "დუბაი" : "Dubai", "Asia/Dubai"), city(georgian ? "ოკლენდი" : "Auckland", "Pacific/Auckland"),
            .clock(.init(zone: TimeZone(identifier: "Etc/GMT-4")!)),
        ]
        let timers = [
            BlinkyTimer(name: georgian ? "ღვეზელი" : "Pie", start: at(-0.5), end: at(1)), BlinkyTimer(name: nil, start: at(-0.1), end: at(0.15)),
            BlinkyTimer(name: georgian ? "კვერცხი" : "Eggs", start: at(-0.1), end: at(-0.01)),
        ]
        let batteries: [BlinkyWidget] = [
            .battery(.init(percent: 8, isCharging: true, minutesLeft: nil)), .battery(.init(percent: 64, isCharging: false, minutesLeft: 252)),
            .battery(.init(percent: 100, isCharging: false, minutesLeft: nil)),
        ]
        let about = georgian ? "დილაობით ვმუშაობ და შეხვედრები შუადღის შემდეგ მირჩევნია." : "I work in the mornings and like my meetings after noon."
        let settings: [BlinkyWidget] = [
            .setting(.init(setting: .about, value: about, old: "")), .setting(.init(setting: .city, value: "Tbilisi", old: "Where your Mac is")),
        ]
        let week = Array(day.dropFirst(2)) + more
        return [
            [Section(name: "Weather", widgets: skies)],
            [Section(name: "Clock", widgets: clocks),
             Section(name: "Calendar", widgets: [.agenda(.init(span: .today, events: day)), .agenda(.init(span: .week, events: week))])],
            [Section(name: "Reminders", widgets: [.reminders(.init(span: .all, items: open))]),
             Section(name: "Timer", widgets: [.timers(.init(timers))]),
             Section(name: "Battery", widgets: batteries),
             Section(name: "Money", widgets: [.money(.init(amount: 1_250_000, from: "EUR", to: "JPY", rate: 163.4821, asOf: now))]),
             Section(name: "Answer", widgets: [.answer(title: georgian ? "სინათლის სიჩქარე" : "The speed of light",
                                                       value: georgian ? "299 792 458 მეტრი წამში" : "299,792,458 meters a second")]),
             Section(name: "Changed setting", widgets: settings)],
        ]
    }

    private static func city(_ name: String, _ zone: String) -> BlinkyWidget { .clock(.init(city: name, zone: TimeZone(identifier: zone)!)) }

    /// `--widget-snapshot <prefix>`: the cards as Paper's boards have them and the states it doesn't draw, as on the island and
    /// as narrow as in Settings, then a few in Blinky's bubble. Always at the same moment, so that two runs can be compared.
    @MainActor
    static func saveSheets(to base: String) {
        // Friday, 6:56:17 PM here.
        let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 18, minute: 56, second: 17)) ?? Date()
        for (name, language, scheme) in [("en-light", ReplyLanguage.users, ColorScheme.light), ("en-dark", .users, .dark), ("ka-dark", .georgian, .dark)] {
            save(board(drawn(language, now), language, width: 380), as: "\(base)-\(name)", scheme, now)
            save(board(others(language, now), language, width: 380), as: "\(base)-\(name)-more", scheme, now)
            save(board(drawn(language, now) + others(language, now), language, width: 248, isSample: true), as: "\(base)-\(name)-narrow", scheme, now)
        }
        let cards = [timers(.users, now: now), weather(.georgian, now: now)].map { PetBubble(kind: .reply, text: "", widgets: [$0], language: .georgian) }
        let words = PetBubble(kind: .reply, text: "12 გრადუსია, საღამოს იწვიმებს. დღეს ორი შეხვედრა გაქვს.",
                              widgets: [weather(.georgian, now: now), agenda(.georgian, now: now), reminders(.georgian, now: now)], language: .georgian)
        let island = HStack(alignment: .top, spacing: 20) { ForEach(0..<3, id: \.self) { PetBubbleView(bubble: $0 < 2 ? cards[$0] : words, scrolls: false) } }
            .padding(24).background(Color(white: 0.3)).environmentObject(IslandPointer())
        save(island, as: "\(base)-island", .dark, now)
    }

    private static func board(_ columns: [[Section]], _ language: ReplyLanguage, width: CGFloat, isSample: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 40) {
            ForEach(0..<columns.count, id: \.self) { column in
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(columns[column], id: \.name) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(section.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(BlinkyTheme.text)
                            ForEach(0..<section.widgets.count, id: \.self) { WidgetView(widget: section.widgets[$0], language: language, isSample: isSample) }
                        }
                    }
                }
                .frame(width: width)
            }
        }
        .padding(40)
        .background(BlinkyTheme.dynamic(0xF5F5F5, 0x000000))
    }

    @MainActor
    private static func save(_ sheet: some View, as name: String, _ scheme: ColorScheme, _ now: Date) {
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: sheet.environment(\.colorScheme, scheme).environment(\.widgetNow, now))
            renderer.scale = 2
            let png = renderer.cgImage.map(NSBitmapImageRep.init(cgImage:))?.representation(using: .png, properties: [:])
            print((try? png?.write(to: URL(fileURLWithPath: name + ".png"))) != nil ? name + ".png" : "couldn't write \(name).png")
        }
    }
}

import Foundation

/// The settings Blinky may change about himself when he is asked to (`setting voice "Jessica"`).
///
/// What isn't here he can't change: API keys and server addresses, macOS permissions, his approval questions and
/// "step aside when I use the mouse". Changes that send something to a new place, keep the microphone on, let him
/// work longer unattended or are remembered for good need the user's yes; the app asks, not the model.
public enum BlinkySetting: String, CaseIterable, Sendable {
    case voice, speed, talk
    case model, thinking
    case language, listener, pause, wake, shortcut
    case typeShortcut = "type-shortcut"
    case openEarly = "open-early", startEarly = "start-early", thinkAhead = "think-ahead", instant
    case mouse, drawings, steps, screenshots
    case city, temperature
    /// Long-term memory (see `UserMemory`): `remember "…"`, `forget "…"`, and whether he learns by himself.
    case about, forget, learning

    public init?(name: String) {
        let name = name.lowercased().replacingOccurrences(of: "_", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ":= "))
        if let exact = BlinkySetting(rawValue: name) { self = exact } else if let alias = Self.aliases[name] { self = alias } else { return nil }
    }

    private static let aliases: [String: BlinkySetting] = [
        "voice-speed": .speed, "pace": .speed, "rate": .speed, "speak": .talk, "speech": .talk, "talking": .talk, "replies": .talk, "speak-replies": .talk,
        "ai": .model, "ai-model": .model, "effort": .thinking, "reasoning": .thinking, "lang": .language, "transcription": .listener, "transcriber": .listener,
        "hey-blinky": .wake, "heyblinky": .wake, "wake-word": .wake, "hotkey": .shortcut, "talk-shortcut": .shortcut, "typing-shortcut": .typeShortcut, "mouse-speed": .mouse, "pointer": .mouse,
        "max-steps": .steps, "weather-city": .city, "unit": .temperature, "units": .temperature, "note": .about, "remember": .about, "learn": .learning, "memory": .learning,
    ]

    /// Asked for by name, but only the user changes these.
    public static func isLocked(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["key", "password", "permission", "takeover", "aside", "pause-on", "confirm", "approv", "safety", "security", "url", "server", "endpoint", "path", "account", "login"]
            .contains { name.contains($0) }
    }

    /// Takes effect with the next request: the model that is at work now was started with the old one.
    public var waitsForNextRequest: Bool { [.model, .thinking].contains(self) }

    public func title(in language: ReplyLanguage) -> String {
        switch self {
        case .voice: return language.pick("My voice", "ჩემი ხმა")
        case .speed: return language.pick("How fast I talk", "ლაპარაკის სიჩქარე")
        case .talk: return language.pick("Talking aloud", "ხმამაღლა პასუხი")
        case .model: return language.pick("AI model", "AI მოდელი")
        case .thinking: return language.pick("How much I think", "რამდენს ვფიქრობ")
        case .language: return language.pick("Your language", "შენი ენა")
        case .listener: return language.pick("Speech to text", "ვინ იწერს შენს ნათქვამს")
        case .pause: return language.pick("Your pause", "შენი პაუზა")
        case .wake: return language.pick("“Hey Blinky”", "„Hey Blinky“")
        case .shortcut: return language.pick("Shortcut to talk", "კლავიშები სალაპარაკოდ")
        case .typeShortcut: return language.pick("Shortcut to type", "კლავიშები საწერად")
        case .openEarly: return language.pick("Opening apps while you talk", "აპების გახსნა საუბრისას")
        case .startEarly: return language.pick("Starting while you talk", "დაწყება საუბრისას")
        case .thinkAhead: return language.pick("Thinking ahead while you talk", "წინასწარ ფიქრი საუბრისას")
        case .instant: return language.pick("Simple things at once", "მარტივი საქმეები მაშინვე")
        case .mouse: return language.pick("Mouse speed", "მაუსის სიჩქარე")
        case .drawings: return language.pick("Leaving drawings on screen", "ნახატების დატოვება ეკრანზე")
        case .steps: return language.pick("Longest task", "ყველაზე გრძელი საქმე")
        case .screenshots: return language.pick("Screenshots", "ეკრანის სურათები")
        case .city: return language.pick("Weather city", "ამინდის ქალაქი")
        case .temperature: return language.pick("Temperature", "ტემპერატურა")
        case .about: return language.pick("I'll remember", "დავიმახსოვრე")
        case .forget: return language.pick("Forgotten", "დავივიწყე")
        case .learning: return language.pick("Learning about you", "შენს შესახებ სწავლა")
        }
    }

    // MARK: Values

    private static let onWords: Set<String> = ["on", "yes", "true", "enabled", "enable", "1"]
    private static let offWords: Set<String> = ["off", "no", "false", "disabled", "disable", "0"]

    public static func toggle(_ text: String) -> Bool? {
        let text = text.lowercased().trimmingCharacters(in: .whitespaces)
        return onWords.contains(text) ? true : offWords.contains(text) ? false : nil
    }

    /// "1.5", "1.5x", "1,5 s", "150%" → a number kept inside `range`.
    public static func number(_ text: String, in range: ClosedRange<Double>, step: Double) -> Double? {
        let digits = text.replacingOccurrences(of: ",", with: ".").prefix { $0.isNumber && $0.isASCII || $0 == "." }
        guard var value = Double(digits), value.isFinite else { return nil }
        if text.contains("%") { value /= 100 }
        value = min(max(value, range.lowerBound), range.upperBound)
        return min(max((value / step).rounded() * step, range.lowerBound), range.upperBound)
    }

    /// How a value reads on the card. Names (voices, models, cities) stay as they are.
    public static func display(_ value: String, in language: ReplyLanguage) -> String {
        guard language == .georgian else { return value }
        return georgian[value] ?? value.replacingOccurrences(of: " steps", with: " ნაბიჯი").replacingOccurrences(of: " s", with: " წმ", options: .anchored.union(.backwards))
    }

    private static let georgian: [String: String] = [
        "On": "ჩართულია", "Off": "გამორთულია", "A little": "ცოტა", "Some": "საშუალოდ", "A lot": "ბევრი", "Mac voice": "Mac-ის ხმა",
        "Georgian": "ქართული", "English": "ინგლისური", "Detected": "თვითონ ცნობს", "Same as your Mac": "როგორც Mac-ზე", "On this Mac": "ეს Mac",
        "Instant": "მყისიერი", "Fast": "სწრაფი", "Balanced": "საშუალო", "Deliberate": "ნელი", "If needed": "საჭიროებისას", "Always": "ყოველთვის", "Never": "არასდროს",
        "Where your Mac is": "სადაც შენი Mac-ია", "Nothing yet": "ჯერ არაფერი",
    ]
}

/// What Blinky says when he asks before changing himself. `GeorgianQuestion` has each of them in Georgian.
public enum SelfQuestion {
    public static func model(_ model: String, company: String) -> String {
        "Use \(model) from now on? What I see on your screen and know about you then goes to \(company)."
    }
    public static let listener = "Let ElevenLabs write down what you say? While the microphone hears you, your voice goes to them."
    public static let listenerAndVoice = "Let ElevenLabs write down what you say, and talk with its voice again? Your voice and what I say aloud then go to them."
    public static let voice = "Talk with an ElevenLabs voice? What I say aloud then goes to them."
    public static let wake = "Listen for “Hey Blinky” all the time? The microphone stays on."
    public static let screenshots = "Take a screenshot at every step? They go to the AI model."
    public static func steps(_ count: Int) -> String { "Work for up to \(count) steps before I check with you?" }
    public static let learning = "Learn about you from what you tell me? What I learn stays on this Mac and goes to the AI model with your requests."
    public static let forgetEverything = "Forget everything I know about you?"
    public static func about(_ text: String) -> String { "Remember this for good: “\(text)”?" }
}

extension BlinkyWidget {
    /// Something Blinky changed about himself.
    public struct ChangedSetting: Sendable, Equatable {
        public var id: UUID
        public var setting: BlinkySetting
        public var value: String
        /// Nil: it was like that already.
        public var old: String?

        public init(id: UUID = UUID(), setting: BlinkySetting, value: String, old: String?) {
            (self.id, self.setting, self.value, self.old) = (id, setting, value, old)
        }

        var facts: String {
            func clean(_ text: String) -> String { ObservationFormatter.clean(text, max: 160) }
            if setting == .about { return old == nil ? "you knew that already: \(clean(value))" : "you will remember: \(clean(value))" }
            if setting == .forget { return "you have forgotten: \(clean(value))" }
            guard let old else { return "your setting \(setting.rawValue) is \(clean(value)) already" }
            return "your setting \(setting.rawValue) is now \(clean(value))" + ", before: \(clean(old))"
                + (setting.waitsForNextRequest ? " (from the next request on)" : "")
        }
    }
}

extension ActionParser {
    /// `setting <name> <value>`.
    static func parseSetting(words: [String], line: String) -> ParseResult {
        guard let name = words.first else { return .invalid(line: line, reason: "setting needs a name and a value: setting voice \"Jessica\"") }
        let value = words.dropFirst().joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "= ").union(.newlines))
        guard let setting = BlinkySetting(name: name) else {
            if BlinkySetting.isLocked(words.joined(separator: "-")) {
                return .invalid(line: line, reason: "only the user can change that: say so, and `show settings` opens the window")
            }
            if !line.contains("\""), words.count > 3 { return .prose(line) }
            return .invalid(line: line, reason: "you have no setting \(name); yours are " + BlinkySetting.allCases.map(\.rawValue).joined(separator: ", "))
        }
        guard !value.isEmpty else { return .invalid(line: line, reason: "setting \(name) needs a value") }
        return .action(.show(.changeSetting(setting, value: value)))
    }
}

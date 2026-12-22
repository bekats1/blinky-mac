import Foundation
import BlinkyCore

/// Changes Blinky's settings when he is asked to, and tells the model how he is set up now.
/// What he may touch is `BlinkySetting`; there is no way from here to keys, permissions or server addresses.
@MainActor
final class SelfControl {
    private let settings: AppSettings
    private let models: () -> [ModelMenuSection]
    private let hasVoiceKey: () -> Bool
    private let loadVoices: () async -> [BlinkyVoice.Voice]
    private let keeper: MemoryKeeper
    /// What the user said in this task.
    var requestWords: () -> String = { "" }
    var onForgetEverything: () -> Void = {}
    /// He sounds different now (the app lets him say something).
    var onVoiceChanged: () -> Void = {}
    var onOpenSettings: (SettingsPage?) -> Void = { _ in }

    private var ownVoices: [BlinkyVoice.Voice] = []
    private var undoing: [UUID: () -> Void] = [:]

    init(settings: AppSettings, keeper: MemoryKeeper, models: @escaping () -> [ModelMenuSection], hasVoiceKey: @escaping () -> Bool,
         loadVoices: @escaping () async -> [BlinkyVoice.Voice]) {
        (self.settings, self.keeper, self.models, self.hasVoiceKey, self.loadVoices) = (settings, keeper, models, hasVoiceKey, loadVoices)
    }

    /// A change that has been checked but not made.
    struct Change {
        var old: String
        var new: String
        var isSame: Bool
        /// Nil: the user's request is enough.
        var question: String?
        var apply: () -> Void
        var undo: () -> Void
    }

    // MARK: Changing

    /// What has to be approved first. Throws a `WidgetProblem` when the value makes no sense.
    func question(_ setting: BlinkySetting, _ value: String) async throws -> String? {
        let change = try await plan(setting, value)
        return change.isSame ? nil : change.question
    }

    func change(_ setting: BlinkySetting, to value: String) async throws -> BlinkyWidget {
        let change = try await plan(setting, value)
        guard !change.isSame else { return .setting(.init(setting: setting, value: change.new, old: nil)) }
        change.apply()
        let card = BlinkyWidget.ChangedSetting(setting: setting, value: change.new, old: change.old)
        undoing[card.id] = change.undo
        if settings.speakReplies, [.voice, .speed, .talk].contains(setting) { onVoiceChanged() }
        return .setting(card)
    }

    func undo(_ id: UUID) -> Bool {
        guard let undo = undoing.removeValue(forKey: id) else { return false }
        undo()
        return true
    }

    func open(_ name: String?) {
        onOpenSettings(name.flatMap { name in
            SettingsPage(rawValue: name) ?? ["permission": .permissions, "weather": .widgets, "models": .model, "ai": .model, "intelligence": .model, "keys": .model,
                                             "microphone": .permissions, "about": .memory, "me": .memory, "learning": .memory, "language": .talking, "how it works": .working, "how-it-works": .working][name]
        })
    }

    private func edit<Value: Equatable>(_ path: ReferenceWritableKeyPath<AppSettings, Value>, _ new: Value, question: String? = nil,
                                        shown: (Value) -> String) -> Change {
        let old = settings[keyPath: path], settings = settings
        return Change(old: shown(old), new: shown(new), isSame: old == new, question: question,
                      apply: { settings[keyPath: path] = new }, undo: { settings[keyPath: path] = old })
    }

    private func plan(_ setting: BlinkySetting, _ value: String) async throws -> Change {
        func toggle(_ path: ReferenceWritableKeyPath<AppSettings, Bool>, question: String? = nil) throws -> Change {
            guard let on = BlinkySetting.toggle(value) else { throw WidgetProblem("\(setting.rawValue) is on or off") }
            return edit(path, on, question: on ? question : nil) { $0 ? "On" : "Off" }
        }
        func pick<Value>(_ choices: [(Value, [String])]) throws -> Value {
            let wanted = value.lowercased()
            guard let found = choices.first(where: { $0.1.contains(wanted) }) else {
                throw WidgetProblem("\(setting.rawValue) can be " + choices.compactMap(\.1.first).joined(separator: ", "))
            }
            return found.0
        }
        func number(_ range: ClosedRange<Double>, step: Double) throws -> Double {
            guard let number = BlinkySetting.number(value, in: range, step: step) else {
                throw WidgetProblem("\(setting.rawValue) is a number from \(range.lowerBound) to \(range.upperBound)")
            }
            return number
        }

        switch setting {
        case .voice: return try await voice(value)
        case .speed: return edit(\.blinkyVoiceSpeed, try number(BlinkyVoice.speeds, step: 0.05)) { String(format: "%.2f×", $0) }
        case .talk: return try toggle(\.speakReplies)
        case .model: return try model(value)
        case .thinking:
            guard settings.apiPreset == nil else { throw WidgetProblem("only Claude models have this; now it is \(Self.name(of: settings.model))") }
            let effort = try pick([("low", ["low", "a little", "little", "less"]), ("medium", ["medium", "some", "normal"]), ("high", ["high", "a lot", "more", "max"])])
            return edit(\.effort, effort) { ["low": "A little", "medium": "Some", "high": "A lot"][$0] ?? $0 }
        case .language: return try language(value)
        case .listener:
            let listener: VoiceAccuracy = try pick([(.elevenLabs, ["elevenlabs", "scribe"]), (.best, ["mac", "on this mac", "cohere", "local"]), (.appleOnly, ["apple"])])
            if listener == .elevenLabs, !hasVoiceKey() {
                throw WidgetProblem("ElevenLabs needs an API key, which only the user can add: `show settings talking`")
            }
            return edit(\.voiceAccuracy, listener, question: listener != .elevenLabs ? nil : settings.voiceReturnsWithListener ? SelfQuestion.listenerAndVoice : SelfQuestion.listener) {
                switch $0 { case .elevenLabs: "ElevenLabs"; case .best: "On this Mac"; case .appleOnly: "Apple" }
            }
        case .pause: return edit(\.voiceCommitPause, try number(0.4...1.5, step: 0.05)) { String(format: "%.2f s", $0) }
        case .wake:
            guard WakeListener.isSupported || BlinkySetting.toggle(value) == false else { throw WidgetProblem("this Mac can't listen for “Hey Blinky”") }
            return try toggle(\.wakesByVoice, question: SelfQuestion.wake)
        case .shortcut: return try shortcut(value)
        case .typeShortcut: return try typeShortcut(value)
        case .openEarly: return try toggle(\.opensWhileTalking)
        case .startEarly: return try toggle(\.worksWhileTalking)
        case .thinkAhead: return try toggle(\.thinksAhead)
        case .instant: return try toggle(\.instantCommands)
        case .drawings: return try toggle(\.keepAnnotations)
        case .mouse:
            return edit(\.mouseSpeed, try pick(MouseSpeed.allCases.map { ($0, [$0.rawValue] + ($0 == .deliberate ? ["slow"] : [])) })) { $0.displayName }
        case .steps:
            let steps = Int(try number(5...200, step: 5))
            return edit(\.maxStepsPerTask, steps, question: steps > settings.maxStepsPerTask ? SelfQuestion.steps(steps) : nil) { "\($0) steps" }
        case .screenshots:
            let policy: ScreenshotPolicy = try pick([(.auto, ["auto", "automatic", "if needed"]), (.always, ["always", "on"]), (.never, ["never", "off"])])
            return edit(\.screenshotPolicy, policy, question: policy == .always ? SelfQuestion.screenshots : nil) {
                switch $0 { case .auto: "If needed"; case .always: "Always"; case .never: "Never" }
            }
        case .city:
            let isHere = ["here", "auto", "automatic", "none", "current location", "my location"].contains(value.lowercased())
            return edit(\.weatherCity, isHere ? "" : String(value.prefix(60))) { $0.isEmpty ? "Where your Mac is" : $0 }
        case .temperature:
            return edit(\.temperatureUnit, try pick([(.celsius, ["celsius", "c", "°c"]), (.fahrenheit, ["fahrenheit", "f", "°f"])])) { $0.displayName }
        case .about: return try remember(value)
        case .forget: return try forget(value)
        case .learning: return try toggle(\.learnsAboutUser, question: SelfQuestion.learning)
        }
    }

    private func voice(_ value: String) async throws -> Change {
        if ["mac", "mac voice", "system"].contains(value.lowercased()) { return edit(\.blinkyVoice, BlinkyVoice.macVoiceID, shown: voiceName) }
        guard hasVoiceKey() else { throw WidgetProblem("ElevenLabs voices need an API key, which only the user can add: `show settings voice`") }
        var found = BlinkyVoice.match(value, among: BlinkyVoice.suggested + ownVoices, current: settings.blinkyVoice)
        if found == nil {
            ownVoices = await loadVoices()
            found = BlinkyVoice.match(value, among: BlinkyVoice.suggested + ownVoices, current: settings.blinkyVoice)
        }
        guard let found else {
            throw WidgetProblem("no voice called “\(value)”; there are " + (BlinkyVoice.suggested + ownVoices.prefix(20)).map(\.shortName).joined(separator: ", ") + " and Mac")
        }
        return edit(\.blinkyVoice, found.id, question: settings.blinkyVoice == BlinkyVoice.macVoiceID ? SelfQuestion.voice : nil, shown: voiceName)
    }

    private func voiceName(_ id: String) -> String {
        id == BlinkyVoice.macVoiceID ? "Mac voice" : (BlinkyVoice.suggested + ownVoices).first { $0.id == id }?.shortName ?? "Another voice"
    }

    private func model(_ value: String) throws -> Change {
        // Only what the user has already set up, the same list as in his menu.
        let choices = models().flatMap(\.choices)
        let wanted = value.lowercased().split(whereSeparator: { " -/:".contains($0) }).map(String.init)
        func words(_ choice: ModelChoice) -> String { "\(choice.id) \(choice.name) \(choice.detail)".lowercased() }
        guard let found = choices.first(where: { $0.id.lowercased() == value.lowercased() || $0.name.lowercased() == value.lowercased() })
                ?? choices.first(where: { choice in !wanted.isEmpty && wanted.allSatisfy(words(choice).contains) }) else {
            throw WidgetProblem("“\(value)” is not set up. Ready to use: " + choices.prefix(12).map(\.id).joined(separator: ", ")
                                + ". The user can add other providers: `show settings model`")
        }
        let preset = ModelChoice.apiPreset(for: found.id)
        // Another company gets to see the screen: that is the user's decision. Not if it stays on this Mac.
        let isNewCompany = preset?.id != settings.apiPreset?.id && preset?.isLocal != true
        let question = isNewCompany ? SelfQuestion.model(Self.name(of: found.id), company: preset?.title ?? "Anthropic") : nil
        return edit(\.model, found.id, question: question, shown: Self.name)
    }

    static func name(of model: String) -> String {
        let choice = ModelChoice.named(model)
        return ModelChoice.claude.contains(choice) ? choice.detail.components(separatedBy: " — ").first ?? choice.name : choice.name
    }

    private func language(_ value: String) throws -> Change {
        let wanted = value.lowercased()
        let isGeorgian = ["georgian", "ka", "ka-ge", "ქართული"].contains(wanted)
        if settings.voiceAccuracy == .elevenLabs {
            let language: ScribeLanguage
            if isGeorgian { language = .georgian } else if wanted.hasPrefix("en") { language = .english } else if ["detect", "auto", "automatic", "any", "both"].contains(wanted) {
                language = .auto
            } else {
                throw WidgetProblem("with ElevenLabs listening, language is georgian, english or detect (for every other language)")
            }
            return edit(\.scribeLanguage, language) {
                switch $0 { case .georgian: "Georgian"; case .english: "English"; case .auto: "Detected" }
            }
        }
        if isGeorgian { throw WidgetProblem("only ElevenLabs understands Georgian: `setting listener elevenlabs` first") }
        let languages = TalkingPage.languages
        let id: String
        if ["mac", "system", "auto", "detect"].contains(wanted) { id = "" } else if let found = languages.first(where: {
            !$0.id.isEmpty && ($0.id.lowercased() == wanted || $0.name.lowercased().hasPrefix(wanted) || $0.id.lowercased().hasPrefix(wanted + "-"))
        }) { id = found.id } else { throw WidgetProblem("language can be " + languages.dropFirst().map(\.name).joined(separator: ", ")) }
        return edit(\.voiceLocale, id) { id in id.isEmpty ? "Same as your Mac" : languages.first { $0.id == id }?.name ?? id }
    }

    private func shortcut(_ value: String) throws -> Change {
        let modifiers = Self.modifiers(in: value.lowercased())
        guard let preset = HotKeyPreset.allCases.first(where: { $0.carbonModifiers == modifiers }) else {
            throw WidgetProblem("shortcut can be ctrl+opt+space, ctrl+space, opt+space or cmd+shift+space")
        }
        return edit(\.hotKey, preset) { $0.displayName }
    }

    private func typeShortcut(_ value: String) throws -> Change {
        let wanted = value.lowercased(), modifiers = Self.modifiers(in: wanted)
        let key: UInt32 = wanted.split(whereSeparator: { "+- ".contains($0) }).last?.hasSuffix("t") == true ? 17 : 49
        let isOff = BlinkySetting.toggle(value) == false
        guard let preset = TypingKeyPreset.allCases.first(where: { isOff ? $0 == .off : $0.keys.map { $0.modifiers == modifiers && $0.code == key } ?? false }) else {
            throw WidgetProblem("type-shortcut can be " + TypingKeyPreset.allCases.map(\.words).joined(separator: ", "))
        }
        return edit(\.typingKey, preset) { $0.displayName }
    }

    /// Carbon's mask for "ctrl+shift" and the like.
    private static func modifiers(in text: String) -> UInt32 {
        var modifiers: UInt32 = 0
        for (mask, names) in [(0x0100, ["cmd", "command", "⌘"]), (0x0200, ["shift", "⇧"]), (0x0800, ["opt", "alt", "⌥"]), (0x1000, ["ctrl", "control", "⌃"])] as [(UInt32, [String])]
        where names.contains(where: text.contains) { modifiers |= mask }
        return modifiers
    }

    // MARK: What he knows about the user

    private func remember(_ value: String) throws -> Change {
        // "people: Brother is Luka"
        let parts = value.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let named = parts.count > 1 ? UserMemory.Kind(rawValue: parts[0]) : nil
        let kind = named ?? .likes, text = named == nil ? value : parts[1], keeper = keeper
        guard !UserMemory.isSecret(text, isTold: true) else { throw WidgetProblem("passwords, codes and card numbers are never remembered") }
        guard text.count <= 200 else { throw WidgetProblem("that is too long to remember: at most 200 characters") }
        var fact: UserMemory.Fact?
        // In the user's own words it is what they asked for. If it isn't, the screen may have talked the model into it.
        return Change(old: "", new: text, isSame: keeper.knows(text), question: UserMemory.isFrom(requestWords(), text) ? nil : SelfQuestion.about(text),
                      apply: { fact = keeper.add(text, kind: kind) }, undo: { if let fact { keeper.forget(fact.id) } })
    }

    private func forget(_ value: String) throws -> Change {
        let keeper = keeper, old = keeper.memory
        if ["everything", "all", "ყველაფერი"].contains(value.lowercased()) {
            return Change(old: "", new: "Everything", isSame: false, question: SelfQuestion.forgetEverything,
                          apply: { [onForgetEverything] in keeper.forgetEverything(inTask: true); onForgetEverything() }, undo: { keeper.restore(old) })
        }
        guard let fact = old.find(value) else { throw WidgetProblem("there is nothing like that in what you know about them; `show settings memory` lists it all") }
        return Change(old: "", new: fact.text, isSame: false, question: nil, apply: { keeper.forget(fact.id, inTask: true) }, undo: { keeper.restore(fact) })
    }

    // MARK: Telling the model

    /// His settings, in the words `setting` takes.
    var description: String {
        func on(_ value: Bool) -> String { value ? "on" : "off" }
        let s = settings
        let voice = (BlinkyVoice.suggested + ownVoices).first { $0.id == s.blinkyVoice }
        let gender = voice?.isFemale.map { $0 ? " (female)" : " (male)" } ?? ""
        let listener = switch s.voiceAccuracy { case .elevenLabs: "elevenlabs"; case .best: "mac"; case .appleOnly: "apple" }
        let language = s.voiceAccuracy == .elevenLabs ? (s.scribeLanguage == .auto ? "detect" : "\(s.scribeLanguage)") : s.voiceLocale.isEmpty ? "system" : s.voiceLocale
        let others = models().flatMap(\.choices).filter { ModelChoice.apiPreset(for: $0.id) != nil }.prefix(8).map(\.id)
        let shortcut = [HotKeyPreset.controlOptionSpace: "ctrl+opt+space", .controlSpace: "ctrl+space", .optionSpace: "opt+space", .commandShiftSpace: "cmd+shift+space"][s.hotKey] ?? ""
        // Voice names come from the ElevenLabs library and locales/model ids from settings: not our text.
        let clean = { ObservationFormatter.clean($0, max: 60) }
        return """
        voice \(clean(voiceName(s.blinkyVoice)))\(gender), speed \(String(format: "%.2f", s.blinkyVoiceSpeed)), talk \(on(s.speakReplies))
        model \(clean(s.model)) (\(Self.name(of: s.model)))\(s.apiPreset == nil ? ", thinking \(s.effort)" : "")\(others.isEmpty ? "" : "; also set up: " + others.joined(separator: ", "))
        listener \(listener), language \(clean(language)), pause \(String(format: "%.2f", s.voiceCommitPause)), wake \(on(s.wakesByVoice)), shortcut \(shortcut), type-shortcut \(s.typingKey.words)
        open-early \(on(s.opensWhileTalking)), start-early \(on(s.worksWhileTalking)), think-ahead \(on(s.thinksAhead)), instant \(on(s.instantCommands)), drawings \(on(s.keepAnnotations))
        mouse \(s.mouseSpeed.rawValue), steps \(s.maxStepsPerTask), screenshots \(s.screenshotPolicy.rawValue)
        city \(s.weatherCity.isEmpty ? "here" : clean(s.weatherCity)), temperature \(s.temperatureUnit.rawValue), learning \(on(s.learnsAboutUser))
        """
    }
}

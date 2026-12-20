import AppKit
import Combine
import BlinkyCore

/// How quickly the agent glides the pointer before clicking.
enum MouseSpeed: String, CaseIterable, Identifiable {
    case instant, fast, balanced, deliberate

    var id: String { rawValue }

    /// Pointer glide duration before a click/drag.
    var glideDuration: TimeInterval {
        switch self {
        case .instant: return 0
        case .fast: return 0.07
        case .balanced: return 0.18
        case .deliberate: return 0.45
        }
    }

    var displayName: String {
        switch self {
        case .instant: return "Instant"
        case .fast: return "Fast"
        case .balanced: return "Balanced"
        case .deliberate: return "Deliberate"
        }
    }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius, fahrenheit

    var id: String { rawValue }
    var displayName: String { self == .celsius ? "°C" : "°F" }
    /// What the Mac says. Many Macs outside the US keep its region, so that alone doesn't mean Fahrenheit.
    static var system: TemperatureUnit {
        switch UserDefaults.standard.string(forKey: "AppleTemperatureUnit") {
        case "Celsius": return .celsius
        case "Fahrenheit": return .fahrenheit
        default:
            let zone = TimeZone.current.identifier
            let isAmerican = zone.hasPrefix("America/") || zone.hasPrefix("US/") || zone == "Pacific/Honolulu"
            return Locale.current.measurementSystem == .us && isAmerican ? .fahrenheit : .celsius
        }
    }
}

/// Global shortcut that shows/hides the Blinky panel.
enum HotKeyPreset: String, CaseIterable, Identifiable {
    case controlOptionSpace, controlSpace, optionSpace, commandShiftSpace

    var id: String { rawValue }

    /// Virtual key code (Space).
    var keyCode: UInt32 { 49 }

    /// Carbon modifier mask (cmdKey 0x0100, shiftKey 0x0200, optionKey 0x0800, controlKey 0x1000).
    var carbonModifiers: UInt32 {
        switch self {
        case .controlOptionSpace: return 0x1000 | 0x0800
        case .controlSpace: return 0x1000
        case .optionSpace: return 0x0800
        case .commandShiftSpace: return 0x0100 | 0x0200
        }
    }

    var displayName: String {
        switch self {
        case .controlOptionSpace: return "⌃⌥Space"
        case .controlSpace: return "⌃Space"
        case .optionSpace: return "⌥Space"
        case .commandShiftSpace: return "⇧⌘Space"
        }
    }
}

/// Global shortcut that opens the field to type in, and puts it away again.
enum TypingKeyPreset: String, CaseIterable, Identifiable {
    case controlShiftSpace, optionShiftSpace, controlOptionT, off

    var id: String { rawValue }

    /// Virtual key code and Carbon modifier mask (see `HotKeyPreset`). None of them is also a shortcut to talk.
    var keys: (code: UInt32, modifiers: UInt32)? {
        switch self {
        case .controlShiftSpace: return (49, 0x1000 | 0x0200)
        case .optionShiftSpace: return (49, 0x0800 | 0x0200)
        case .controlOptionT: return (17, 0x1000 | 0x0800)
        case .off: return nil
        }
    }

    var displayName: String {
        switch self {
        case .controlShiftSpace: return "⌃⇧Space"
        case .optionShiftSpace: return "⌥⇧Space"
        case .controlOptionT: return "⌃⌥T"
        case .off: return "Off"
        }
    }

    /// In the words `setting type-shortcut` takes.
    var words: String {
        switch self {
        case .controlShiftSpace: return "ctrl+shift+space"
        case .optionShiftSpace: return "opt+shift+space"
        case .controlOptionT: return "ctrl+opt+t"
        case .off: return "off"
        }
    }
}

/// Model choices offered in the UI. For Claude Code models `id` is passed to `claude --model`; API models
/// use "<preset id>/<model>", split at the first slash ("openrouter/deepseek/deepseek-v4.1-flash" is the
/// model "deepseek/deepseek-v4.1-flash" on OpenRouter).
struct ModelChoice: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String

    /// Models run by the local Claude Code CLI (your Claude subscription).
    static let claude: [ModelChoice] = [
        ModelChoice(id: "haiku", name: "Fastest", detail: "Claude Haiku 5.5 — lowest latency"),
        ModelChoice(id: "sonnet", name: "Balanced", detail: "Claude Sonnet 5.5 — smarter, still quick"),
        ModelChoice(id: "opus", name: "Smartest", detail: "Claude Opus 5.5 — best for hard tasks"),
    ]

    /// API models with a friendlier name than their model id.
    private static let friendly: [ModelChoice] = [
        ModelChoice(id: "minimax/DeepSeek-Flash", name: "DeepSeek Flash", detail: "DeepSeek V4.1 Flash on MiniMax — fast, uses your API key"),
        ModelChoice(id: "minimax/MiniMax-M3.1-Flash", name: "MiniMax Flash", detail: "MiniMax M3.1 Flash — uses your API key"),
        ModelChoice(id: "minimax/MiniMax-M3", name: "MiniMax M3", detail: "MiniMax M3 — uses your API key"),
    ]

    /// The id of an API model.
    static func apiID(preset: ModelPreset, model: String) -> String { "\(preset.id)/\(model)" }

    static func named(_ id: String) -> ModelChoice {
        if let known = claude.first(where: { $0.id == id }) ?? friendly.first(where: { $0.id == id }) { return known }
        if let preset = apiPreset(for: id) {
            let model = apiModel(for: id)
            let cost = preset.backend == .openCode
                ? (model.hasSuffix("-free") ? "free through OpenCode" : "through OpenCode")
                : preset.isLocal ? "runs on this Mac" : "uses your API key"
            return ModelChoice(id: id, name: shortName(model: model, preset: preset),
                               detail: "\(model.isEmpty ? "No model chosen" : model) on \(preset.title) — \(cost)")
        }
        return ModelChoice(id: id, name: id, detail: id)
    }

    /// The text of the model's menu item: "Fastest — Claude Haiku 5.5" for Claude Code, the friendly name
    /// or the full model id for API models (they are listed under their provider).
    var menuTitle: String {
        if ModelChoice.apiPreset(for: id) != nil {
            return ModelChoice.friendly.contains(self) ? name : ModelChoice.apiModel(for: id)
        }
        let model = detail.components(separatedBy: " — ").first ?? detail
        return model == name ? name : "\(name) — \(model)"
    }

    /// The API provider for a model id like "minimax/DeepSeek-Flash"; nil for Claude Code models.
    static func apiPreset(for id: String) -> ModelPreset? {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        guard let preset = ModelPreset.preset(id: String(id[..<slash])), preset.backend != .claudeCode else { return nil }
        return preset
    }

    /// "minimax/DeepSeek-Flash" → "DeepSeek-Flash"; "openrouter/deepseek/deepseek-v4.1-flash" →
    /// "deepseek/deepseek-v4.1-flash".
    static func apiModel(for id: String) -> String {
        guard let slash = id.firstIndex(of: "/") else { return id }
        return String(id[id.index(after: slash)...])
    }

    /// A short label: the model id without its vendor folder
    /// ("deepseek/deepseek-v4.1-flash" → "deepseek-v4.1-flash"), at most 24 characters.
    static func shortName(model: String, preset: ModelPreset) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return preset.title }
        let last = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        return last.count > 24 ? String(last.prefix(23)) + "…" : last
    }

    /// Up to `limit` suggested models of a provider, followed by `extra` ids not already listed.
    static func choices(for preset: ModelPreset, limit: Int = 5, including extra: [String] = []) -> [ModelChoice] {
        var ids = preset.models.prefix(limit).map { apiID(preset: preset, model: $0) }
        for id in extra where !ids.contains(id) && apiPreset(for: id)?.id == preset.id && !apiModel(for: id).isEmpty {
            ids.append(id)
        }
        return ids.map { named($0) }
    }
}

/// A titled group of models in Blinky's menu: Claude Code, then each usable API provider.
struct ModelMenuSection: Identifiable, Equatable {
    let id: String
    let title: String
    let choices: [ModelChoice]
}

/// Whether screenshots go to an API model. Automatic sends them unless the preset lists the model as
/// text-only; either way Blinky falls back to the element list if the model rejects an image.
enum ProviderImageMode: String, CaseIterable, Identifiable {
    case automatic, always, never

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .always: return "On"
        case .never: return "Off"
        }
    }
}

/// User preferences, persisted in UserDefaults. Read and written on the main actor.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    @Published var model: String {
        didSet {
            defaults.set(model, forKey: Keys.model)
            rememberModel(model)
        }
    }
    /// Base URL per provider id, for presets that allow one (Ollama, LM Studio, custom endpoints).
    /// Missing or empty = the preset's own URL.
    @Published var providerBaseURLs: [String: String] { didSet { defaults.set(providerBaseURLs, forKey: Keys.baseURLs) } }
    /// Screenshot sending per provider id (`ProviderImageMode` raw values); missing = automatic.
    @Published var providerImageModes: [String: String] { didSet { defaults.set(providerImageModes, forKey: Keys.imageModes) } }
    /// The last model used with each provider, so switching providers back and forth keeps the choice.
    /// "claude" holds the last Claude Code model.
    @Published private(set) var providerModels: [String: String] { didSet { defaults.set(providerModels, forKey: Keys.providerModels) } }
    @Published var effort: String { didSet { defaults.set(effort, forKey: Keys.effort) } }
    @Published var mouseSpeed: MouseSpeed { didSet { defaults.set(mouseSpeed.rawValue, forKey: Keys.mouseSpeed) } }
    @Published var screenshotPolicy: ScreenshotPolicy { didSet { defaults.set(screenshotPolicy.rawValue, forKey: Keys.screenshotPolicy) } }
    /// Canvas / screenshot width in pixels (1024, 1280 or 1568).
    @Published var screenshotWidth: Int { didSet { defaults.set(screenshotWidth, forKey: Keys.screenshotWidth) } }
    @Published var maxStepsPerTask: Int { didSet { defaults.set(maxStepsPerTask, forKey: Keys.maxSteps) } }
    /// Learns about the user from what they tell him (`MemoryKeeper`).
    @Published var learnsAboutUser: Bool { didSet { defaults.set(learnsAboutUser, forKey: Keys.learns) } }
    @Published var customInstructions: String { didSet { defaults.set(customInstructions, forKey: Keys.custom) } }
    /// Override for the `claude` binary path; empty = auto-detect.
    @Published var claudePath: String { didSet { defaults.set(claudePath, forKey: Keys.claudePath) } }
    /// BCP-47 locale for speech recognition; empty = system language.
    @Published var voiceLocale: String { didSet { defaults.set(voiceLocale, forKey: Keys.voiceLocale) } }
    /// Seconds of silence after which spoken words are sent as an instruction.
    @Published var voiceCommitPause: Double { didSet { defaults.set(voiceCommitPause, forKey: Keys.voicePause) } }
    /// Who writes the text of a spoken instruction: Cohere Transcribe on this Mac (Apple's text as the
    /// fallback) or Apple's speech recognition alone.
    @Published var voiceAccuracy: VoiceAccuracy {
        didSet {
            defaults.set(voiceAccuracy.rawValue, forKey: Keys.voiceAccuracy)
            if voiceAccuracy != oldValue { voiceFollowsListener() }
        }
    }
    /// The language ElevenLabs Scribe transcribes (Voice accuracy set to ElevenLabs).
    @Published var scribeLanguage: ScribeLanguage { didSet { defaults.set(scribeLanguage.rawValue, forKey: Keys.scribeLanguage) } }
    /// Open the apps a request starts with while it is still being said (see `EarlyOpener`).
    @Published var opensWhileTalking: Bool { didSet { defaults.set(opensWhileTalking, forKey: Keys.opensWhileTalking) } }
    /// Asks the model about a spoken request before it is certain to be over, at the price of replies nobody needs.
    @Published var thinksAhead: Bool { didSet { defaults.set(thinksAhead, forKey: Keys.thinksAhead) } }
    /// Start on the finished steps of a request while the rest is still being said (see `SpokenRequestPacer`).
    @Published var worksWhileTalking: Bool { didSet { defaults.set(worksWhileTalking, forKey: Keys.worksWhileTalking) } }
    /// Listen for "Hey Blinky" while Blinky is away (see `WakeListener`). Off until the user turns it on: the
    /// microphone stays on for it.
    @Published var wakesByVoice: Bool { didSet { defaults.set(wakesByVoice, forKey: Keys.wakesByVoice) } }
    @Published var speakReplies: Bool { didSet { defaults.set(speakReplies, forKey: Keys.speak) } }
    /// Who speaks the replies: an ElevenLabs voice id, or `BlinkyVoice.macVoiceID`.
    @Published var blinkyVoice: String {
        didSet {
            defaults.set(blinkyVoice, forKey: Keys.blinkyVoice)
            if blinkyVoice != BlinkyVoice.macVoiceID { defaults.set(blinkyVoice, forKey: Keys.elevenLabsVoice) }
            defaults.set(false, forKey: Keys.voiceReturnsWithListener)
        }
    }
    var speaksWithElevenLabs: Bool { blinkyVoice != BlinkyVoice.macVoiceID }
    /// The ElevenLabs voice he has or had last.
    var elevenLabsVoice: String {
        speaksWithElevenLabs ? blinkyVoice : defaults.string(forKey: Keys.elevenLabsVoice) ?? defaultVoice.id
    }
    /// Choosing ElevenLabs to listen also brings back its voice, because it left with it.
    var voiceReturnsWithListener: Bool { !speaksWithElevenLabs && defaults.bool(forKey: Keys.voiceReturnsWithListener) }

    /// Whoever turns ElevenLabs off for listening is done with it: the Mac speaks too, until ElevenLabs listens
    /// again. The voice can still be chosen by itself afterwards.
    private func voiceFollowsListener() {
        if voiceAccuracy == .elevenLabs {
            if voiceReturnsWithListener { blinkyVoice = elevenLabsVoice }
        } else if speaksWithElevenLabs {
            blinkyVoice = BlinkyVoice.macVoiceID
            defaults.set(true, forKey: Keys.voiceReturnsWithListener)
        }
    }
    /// How fast Blinky talks: 1 is the voice's own pace.
    @Published var blinkyVoiceSpeed: Double { didSet { defaults.set(blinkyVoiceSpeed, forKey: Keys.blinkyVoiceSpeed) } }
    /// The city whose weather Blinky tells when none is named; empty = where the Mac is.
    @Published var weatherCity: String { didSet { defaults.set(weatherCity, forKey: Keys.weatherCity) } }
    @Published var temperatureUnit: TemperatureUnit { didSet { defaults.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit) } }
    @Published var typingKey: TypingKeyPreset { didSet { defaults.set(typingKey.rawValue, forKey: Keys.typingKey) } }
    @Published var hotKey: HotKeyPreset { didSet { defaults.set(hotKey.rawValue, forKey: Keys.hotKey) } }
    /// Keep drawings on screen after a task finishes (until `clear` or a new task).
    @Published var keepAnnotations: Bool { didSet { defaults.set(keepAnnotations, forKey: Keys.keepAnnotations) } }
    /// Pause the agent while the user moves the mouse or types.
    @Published var pauseOnUserInput: Bool { didSet { defaults.set(pauseOnUserInput, forKey: Keys.pauseOnInput) } }
    /// Simple requests ("open Safari", "new tab") run at once, without a model turn.
    @Published var instantCommands: Bool { didSet { defaults.set(instantCommands, forKey: Keys.instantCommands) } }
    @Published var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.onboarded) } }
    /// "I'd rather type": calling Blinky opens the typing field for as long as he may not use the microphone.
    @Published var prefersTyping: Bool { didSet { defaults.set(prefersTyping, forKey: Keys.prefersTyping) } }
    /// Where the first-run window was, to carry on from there after macOS restarts the app (`OnboardingFlow`). Empty: nowhere.
    @Published var onboardingPlace: String { didSet { defaults.set(onboardingPlace, forKey: Keys.onboardingPlace) } }

    /// Speaks Georgian by default: the Mac's first language is Georgian, or Blinky was set up when Georgian was
    /// everyone's default (`LanguageDefaults`).
    private let prefersGeorgian: Bool
    private var defaultVoice: BlinkyVoice.Voice { LanguageDefaults.voice(prefersGeorgian: prefersGeorgian) }

    init(defaults: UserDefaults = .standard, preferredLanguages: [String] = Locale.preferredLanguages) {
        self.defaults = defaults
        let keepsGeorgian = LanguageDefaults.keepsGeorgian(
            hasCompletedOnboarding: defaults.bool(forKey: Keys.onboarded),
            isMarked: defaults.bool(forKey: LanguageDefaults.markerKey))
        defaults.set(true, forKey: LanguageDefaults.markerKey)
        prefersGeorgian = keepsGeorgian || LanguageDefaults.prefersGeorgian(preferredLanguages)
        if keepsGeorgian {
            // Earlier builds defaulted to Georgian without saving it; save it, so it stays what it was.
            let georgianVoice = LanguageDefaults.voice(prefersGeorgian: true).id
            if defaults.string(forKey: Keys.scribeLanguage) == nil { defaults.set(ScribeLanguage.georgian.rawValue, forKey: Keys.scribeLanguage) }
            if defaults.string(forKey: Keys.blinkyVoice) == nil { defaults.set(georgianVoice, forKey: Keys.blinkyVoice) }
            if defaults.string(forKey: Keys.elevenLabsVoice) == nil { defaults.set(georgianVoice, forKey: Keys.elevenLabsVoice) }
        }
        model = defaults.string(forKey: Keys.model) ?? "haiku"
        providerBaseURLs = defaults.dictionary(forKey: Keys.baseURLs) as? [String: String] ?? [:]
        providerImageModes = defaults.dictionary(forKey: Keys.imageModes) as? [String: String] ?? [:]
        providerModels = defaults.dictionary(forKey: Keys.providerModels) as? [String: String] ?? [:]
        effort = defaults.string(forKey: Keys.effort) ?? "low"
        weatherCity = defaults.string(forKey: Keys.weatherCity) ?? ""
        temperatureUnit = TemperatureUnit(rawValue: defaults.string(forKey: Keys.temperatureUnit) ?? "") ?? .system
        mouseSpeed = MouseSpeed(rawValue: defaults.string(forKey: Keys.mouseSpeed) ?? "") ?? .fast
        screenshotPolicy = ScreenshotPolicy(rawValue: defaults.string(forKey: Keys.screenshotPolicy) ?? "") ?? .auto
        let width = defaults.integer(forKey: Keys.screenshotWidth)
        screenshotWidth = [1024, 1280, 1568].contains(width) ? width : 1280
        let steps = defaults.integer(forKey: Keys.maxSteps)
        maxStepsPerTask = steps > 0 ? steps : 40
        learnsAboutUser = defaults.object(forKey: Keys.learns) as? Bool ?? true
        customInstructions = defaults.string(forKey: Keys.custom) ?? ""
        claudePath = defaults.string(forKey: Keys.claudePath) ?? ""
        voiceLocale = defaults.string(forKey: Keys.voiceLocale) ?? ""
        let pause = defaults.double(forKey: Keys.voicePause)
        voiceCommitPause = pause > 0 ? pause : 0.7
        voiceAccuracy = VoiceAccuracy(rawValue: defaults.string(forKey: Keys.voiceAccuracy) ?? "") ?? .best
        scribeLanguage = ScribeLanguage(rawValue: defaults.string(forKey: Keys.scribeLanguage) ?? "")
            ?? LanguageDefaults.scribeLanguage(prefersGeorgian: prefersGeorgian)
        speakReplies = defaults.bool(forKey: Keys.speak)
        wakesByVoice = defaults.bool(forKey: Keys.wakesByVoice)
        opensWhileTalking = defaults.object(forKey: Keys.opensWhileTalking) as? Bool ?? true
        thinksAhead = defaults.object(forKey: Keys.thinksAhead) as? Bool ?? true
        worksWhileTalking = defaults.object(forKey: Keys.worksWhileTalking) as? Bool ?? true
        blinkyVoice = defaults.string(forKey: Keys.blinkyVoice) ?? LanguageDefaults.voice(prefersGeorgian: prefersGeorgian).id
        let speed = defaults.object(forKey: Keys.blinkyVoiceSpeed) as? Double ?? BlinkyVoice.defaultSpeed
        blinkyVoiceSpeed = min(max(speed, BlinkyVoice.speeds.lowerBound), BlinkyVoice.speeds.upperBound)
        typingKey = TypingKeyPreset(rawValue: defaults.string(forKey: Keys.typingKey) ?? "") ?? .controlShiftSpace
        hotKey = HotKeyPreset(rawValue: defaults.string(forKey: Keys.hotKey) ?? "") ?? .controlOptionSpace
        keepAnnotations = defaults.object(forKey: Keys.keepAnnotations) as? Bool ?? true
        pauseOnUserInput = defaults.object(forKey: Keys.pauseOnInput) as? Bool ?? true
        instantCommands = defaults.object(forKey: Keys.instantCommands) as? Bool ?? true
        hasCompletedOnboarding = defaults.bool(forKey: Keys.onboarded)
        prefersTyping = defaults.bool(forKey: Keys.prefersTyping)
        onboardingPlace = defaults.string(forKey: Keys.onboardingPlace) ?? ""
    }

    /// The speech locale: the chosen one, else the system's.
    var speechLocale: Locale {
        let identifier = voiceLocale.trimmingCharacters(in: .whitespacesAndNewlines)
        return identifier.isEmpty ? Locale.current : Locale(identifier: identifier)
    }

    /// The language Cohere Transcribe should write for the speech locale; nil when Apple's text is used
    /// (the setting is "Apple only", or the model doesn't cover the language).
    var voiceModelLanguage: String? {
        guard voiceAccuracy == .best else { return nil }
        return VoiceModelLanguages.language(forLocaleIdentifier: speechLocale.identifier)
    }

    /// The API provider of the selected model, or nil when Claude Code runs it.
    var apiPreset: ModelPreset? { ModelChoice.apiPreset(for: model) }

    /// The user's own instructions, and that they want to be talked to when replies are spoken.
    var modelInstructions: String {
        guard speakReplies else { return customInstructions }
        let custom = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? SystemPrompt.spokenReplies : custom + "\n" + SystemPrompt.spokenReplies
    }

    /// The English name of the one language the listener writes down, nil when it detects it.
    var voiceLanguageName: String? {
        if voiceAccuracy == .elevenLabs {
            switch scribeLanguage {
            case .english: return "English"
            case .georgian: return ReplyLanguage.georgianName
            case .auto: return nil
            }
        }
        return speechLocale.language.languageCode.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.identifier) }
    }

    /// ElevenLabs listens for Georgian, so Blinky answers in it.
    var speaksGeorgian: Bool { voiceAccuracy == .elevenLabs && scribeLanguage == .georgian }

    /// The snapshot the agent loop reads at the start of every turn.
    var agentSettings: AgentSettings {
        AgentSettings(model: model, effort: effort, maxStepsPerTask: maxStepsPerTask,
                      screenshotPolicy: screenshotPolicy, customInstructions: modelInstructions,
                      claudePath: claudePath, instantCommands: instantCommands, voiceLanguage: voiceLanguageName)
    }

    // MARK: Providers

    /// The id the provider picker uses for Claude Code.
    static let claudeProviderID = "claude"

    /// The provider of the selected model: a preset id, or `claudeProviderID`.
    var providerID: String { apiPreset?.id ?? Self.claudeProviderID }

    /// Switches to a provider, restoring the model last used with it (else its default model).
    func selectProvider(_ id: String) {
        guard id != providerID else { return }
        if id == Self.claudeProviderID {
            let last = providerModels[Self.claudeProviderID] ?? ""
            model = ModelChoice.claude.contains { $0.id == last } ? last : "haiku"
        } else if let preset = ModelPreset.preset(id: id), preset.backend != .claudeCode {
            model = ModelChoice.apiID(preset: preset, model: providerModels[id] ?? preset.defaultModel)
        }
    }

    /// The model last used with a provider (its default model if none).
    func lastModel(for preset: ModelPreset) -> String {
        providerModels[preset.id] ?? preset.defaultModel
    }

    /// Whether a model of this provider was ever selected.
    func hasUsed(_ preset: ModelPreset) -> Bool { providerModels[preset.id] != nil }

    /// The base URL the user entered for a preset that allows one; nil = the preset's own.
    func customBaseURL(for preset: ModelPreset) -> URL? {
        guard preset.allowsCustomBaseURL else { return nil }
        return Self.parseBaseURL(providerBaseURLs[preset.id] ?? "")
    }

    /// Stores (or, when empty, clears) the base URL of a preset.
    func setBaseURL(_ text: String, for preset: ModelPreset) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (providerBaseURLs[preset.id] ?? "") != trimmed else { return }
        if trimmed.isEmpty { providerBaseURLs.removeValue(forKey: preset.id) } else { providerBaseURLs[preset.id] = trimmed }
    }

    /// The URL requests go to: the user's base URL, else the preset's.
    func baseURL(for preset: ModelPreset) -> URL { customBaseURL(for: preset) ?? preset.baseURL }

    /// The generic presets ship with a placeholder URL (api.example.com): they need the user's.
    func needsBaseURL(_ preset: ModelPreset) -> Bool {
        (preset == .custom || preset == .customOpenAI) && customBaseURL(for: preset) == nil
    }

    func imageMode(for preset: ModelPreset) -> ProviderImageMode {
        ProviderImageMode(rawValue: providerImageModes[preset.id] ?? "") ?? .automatic
    }

    func setImageMode(_ mode: ProviderImageMode, for preset: ModelPreset) {
        if mode == .automatic { providerImageModes.removeValue(forKey: preset.id) } else { providerImageModes[preset.id] = mode.rawValue }
    }

    /// Whether requests to this provider (at its effective base URL) need an API key. False for Ollama,
    /// LM Studio and OpenAI-compatible servers on this Mac or the local network.
    func requiresAPIKey(_ preset: ModelPreset) -> Bool {
        preset.makeConfig(model: "m", systemPrompt: "", baseURL: baseURL(for: preset)).requiresAPIKey
    }

    /// A configuration for an API model id ("<preset>/<model>"), with Blinky's system prompt, the user's
    /// base URL and screenshot choice for that provider, and `apiKey`. nil for Claude Code models.
    /// `baseURLOverride` (debug modes' `--base-url`) wins over the saved base URL; those modes then pass
    /// only a key from the environment, never a saved one.
    func apiModelConfig(for modelID: String, apiKey: String, baseURLOverride: URL? = nil) -> HTTPModelConfig? {
        guard let preset = ModelChoice.apiPreset(for: modelID) else { return nil }
        var config = preset.agentConfig(model: ModelChoice.apiModel(for: modelID), apiKey: apiKey,
                                        customInstructions: modelInstructions,
                                        baseURL: baseURLOverride ?? customBaseURL(for: preset))
        switch imageMode(for: preset) {
        case .automatic: break
        case .always: config.sendsImages = true
        case .never: config.sendsImages = false
        }
        return config
    }

    /// What keeps an API provider from working, as a sentence for the user, or nil when it's ready.
    /// Checks only local state (base URL, key, model); never the network.
    func providerSetupProblem(_ preset: ModelPreset, model: String, hasKey: Bool) -> String? {
        if needsBaseURL(preset) {
            return "Enter the base URL for \(preset.title) in Blinky Settings."
        }
        let name = preset.makeConfig(model: model, systemPrompt: "", baseURL: baseURL(for: preset)).providerName
        if requiresAPIKey(preset) && !hasKey {
            return "Add your \(name) API key in Blinky Settings."
        }
        if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Choose a model for \(name) in Blinky Settings."
        }
        return nil
    }

    /// Accepts "host:port/path" too: adds http:// for this Mac, the local network (the hosts
    /// `isLocalNetwork` accepts) and bare host names ("macmini:11434"), where self-hosted servers speak
    /// plain http, and https:// otherwise. nil if not http(s).
    nonisolated static func parseBaseURL(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            let provisional = URL(string: "http://" + trimmed)
            let host = provisional?.host ?? ""
            let plain = (provisional.map(isLocalNetwork) ?? false) || (!host.isEmpty && !host.contains("."))
            trimmed = (plain ? "http://" : "https://") + trimmed
        }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// Whether `url` points at this Mac (the same hosts as `HTTPModelConfig`'s loopback check).
    nonisolated static func isLoopback(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host.hasSuffix(".localhost")
    }

    /// Whether `url` points at this Mac or the local network (`*.local`, `*.lan`, `*.home.arpa`, private
    /// IPv4 ranges): exactly the hosts where an OpenAI-compatible server needs no key, so the two never disagree.
    nonisolated static func isLocalNetwork(_ url: URL) -> Bool {
        !HTTPModelConfig(backend: .openAI, baseURL: url, model: "", systemPrompt: "").requiresAPIKey
    }

    private func rememberModel(_ id: String) {
        let key = ModelChoice.apiPreset(for: id)?.id ?? Self.claudeProviderID
        let value = key == Self.claudeProviderID ? id : ModelChoice.apiModel(for: id)
        if providerModels[key] != value { providerModels[key] = value }
    }

    private enum Keys {
        static let model = "model"
        static let baseURLs = "providerBaseURLs"
        static let imageModes = "providerImageModes"
        static let providerModels = "providerModels"
        static let effort = "effort"
        static let mouseSpeed = "mouseSpeed"
        static let screenshotPolicy = "screenshotPolicy"
        static let screenshotWidth = "screenshotWidth"
        static let maxSteps = "maxStepsPerTask"
        static let learns = "learnsAboutUser"
        static let custom = "customInstructions"
        static let claudePath = "claudePath"
        static let voiceLocale = "voiceLocale"
        static let voicePause = "voiceCommitPause"
        static let voiceAccuracy = "voiceAccuracy"
        static let scribeLanguage = "scribeLanguage"
        static let speak = "speakReplies"
        static let wakesByVoice = "wakesByVoice"
        static let opensWhileTalking = "opensWhileTalking"
        static let thinksAhead = "thinksAhead"
        static let worksWhileTalking = "worksWhileTalking"
        static let blinkyVoice = "dotVoice"
        static let elevenLabsVoice = "elevenLabsVoice"
        static let voiceReturnsWithListener = "voiceReturnsWithListener"
        static let blinkyVoiceSpeed = "dotVoiceSpeed"
        static let weatherCity = "weatherCity"
        static let temperatureUnit = "temperatureUnit"
        static let hotKey = "hotKey"
        static let typingKey = "typingKey"
        static let keepAnnotations = "keepAnnotations"
        static let pauseOnInput = "pauseOnUserInput"
        static let instantCommands = "instantCommands"
        static let onboarded = "hasCompletedOnboarding"
        static let prefersTyping = "prefersTyping"
        static let onboardingPlace = "onboardingPlace"
    }
}

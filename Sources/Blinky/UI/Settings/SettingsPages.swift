import BlinkyCore
import SwiftUI

// MARK: - Talking

struct TalkingPage: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var voiceModel = VoiceModelStore.shared

    static let languages: [(id: String, name: String)] = [
        ("", "Same as my Mac"), ("en-US", "English (US)"), ("en-GB", "English (UK)"), ("es-ES", "Spanish"),
        ("fr-FR", "French"), ("de-DE", "German"), ("it-IT", "Italian"), ("pt-BR", "Portuguese (Brazil)"),
        ("ja-JP", "Japanese"), ("ko-KR", "Korean"), ("zh-CN", "Chinese (Simplified)"), ("hi-IN", "Hindi"),
    ]

    var body: some View {
        SettingCard(title: "Call him") {
            SettingRow(title: "Shortcut to talk") {
                SettingMenu(title: "Shortcut to talk", current: settings.hotKey.displayName) {
                    Picker("Shortcut to talk", selection: $settings.hotKey) {
                        ForEach(HotKeyPreset.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
            }
            SettingRow(title: "Shortcut to type", detail: "Press again to close.") {
                SettingMenu(title: "Shortcut to type", current: settings.typingKey.displayName) {
                    Picker("Shortcut to type", selection: $settings.typingKey) {
                        ForEach(TypingKeyPreset.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
            }
            if WakeListener.isSupported {
                SettingToggle(title: "Say “Hey Blinky”",
                              detail: "Keeps the microphone on. Nothing is sent until Blinky appears.",
                              isOn: $settings.wakesByVoice)
            }
        }
        SettingCard(title: "Your language") {
            if settings.voiceAccuracy == .elevenLabs {
                SettingChoices(title: "Your language", choices: [(.auto, "Detect"), (.english, "English"), (.georgian, "ქართული")],
                               selection: $settings.scribeLanguage, fills: true)
            } else {
                SettingRow(title: "You speak", detail: "Georgian needs ElevenLabs.") {
                    SettingMenu(title: "You speak", current: languages.first { $0.id == settings.voiceLocale }?.name ?? settings.voiceLocale) {
                        Picker("You speak", selection: $settings.voiceLocale) {
                            ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                }
            }
        }
        SettingCard(title: "While you talk") {
            SettingToggle(title: "Open apps right away", detail: "Before you finish the sentence.",
                          isOn: $settings.opensWhileTalking)
            SettingToggle(title: "Start on the first steps",
                          detail: "Works and types while you talk. Risky steps wait, and still need your OK.",
                          isOn: $settings.worksWhileTalking)
            SettingToggle(title: "Think ahead",
                          detail: "Faster, but uses more of your AI plan.",
                          isOn: $settings.thinksAhead)
            SettingSlider(title: "Your pause", detail: "The silence that means you're done.", range: 0.4...1.5, step: 0.05,
                          ends: ("Quicker answers", "More time to think"), text: { String(format: "%.2f s", $0) }, value: $settings.voiceCommitPause)
        }
        SettingCard(title: "Speech to text", note: listenerNote) {
            SettingChoices(title: "Speech to text",
                           choices: [(.elevenLabs, "ElevenLabs"), (.best, "On this Mac"), (.appleOnly, "Apple")],
                           selection: $settings.voiceAccuracy, fills: true)
            if settings.voiceAccuracy == .best {
                UIVoiceModelStatusRow(store: voiceModel, languageSupported: settings.voiceModelLanguage != nil)
            }
            if settings.voiceAccuracy == .elevenLabs { UIElevenLabsKeyRows() }
        }
    }

    private var voiceNote: String {
        settings.speaksWithElevenLabs ? "His voice is still set to ElevenLabs, under Voice." : "Blinky talks with a Mac voice too."
    }

    private var listenerNote: String {
        switch settings.voiceAccuracy {
        case .best:
            return "Your voice stays on this Mac. One download (\(VoiceModelStore.approximateDownloadSize)). \(voiceNote)"
        case .appleOnly:
            return "Built into macOS. Nothing to download. \(voiceNote)"
        case .elevenLabs:
            return "Needed for Georgian. Your voice is sent to ElevenLabs and billed to your account."
        }
    }

    private var languages: [(id: String, name: String)] {
        Self.languages.contains { $0.id == settings.voiceLocale }
            ? Self.languages
            : Self.languages + [(settings.voiceLocale, Locale.current.localizedString(forIdentifier: settings.voiceLocale) ?? settings.voiceLocale)]
    }
}

// MARK: - Voice

struct VoicePage: View {
    @ObservedObject var settings: AppSettings
    let sayHello: () async -> String?

    var body: some View {
        SettingCard {
            SettingToggle(title: "Blinky talks", detail: "Answers aloud, or in writing when you type.",
                          isOn: $settings.speakReplies)
        }
        if settings.speakReplies {
            SettingCard(title: "How he sounds", note: settings.speaksWithElevenLabs ? "Replies are sent to ElevenLabs and billed to your account." : "Spoken by your Mac. Nothing is sent.") {
                UIBlinkyVoiceRows(settings: settings, sayHello: sayHello)
            }
            if settings.speaksWithElevenLabs {
                SettingCard(title: "ElevenLabs account") { UIElevenLabsKeyRows() }
            }
        }
    }
}

// MARK: - Widgets

struct WidgetsPage: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: UIPermissionMonitor

    private var language: ReplyLanguage { settings.speaksGeorgian ? .georgian : .users }
    private func say(_ english: String, _ georgian: String) -> String { language == .georgian ? georgian : english }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingHeading("Just ask")
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    sample(say("What's the weather?", "რა ამინდია?"),
                           WidgetSamples.weather(language, isFahrenheit: settings.temperatureUnit == .fahrenheit))
                    sample(say("10 minutes for the tea", "ჩაისთვის 10 წუთი დამინიშნე"), WidgetSamples.timers(language))
                    sample(say("100 dollars in euros?", "100 დოლარი რამდენი ლარია?"), WidgetSamples.money(language))
                }
                VStack(spacing: 12) {
                    sample(say("What time is it?", "რომელი საათია?"), .clock(.init()))
                    sample(say("What do I have today?", "რა მაქვს დღეს?"), WidgetSamples.agenda(language))
                    sample(say("Remind me to buy flowers", "შემახსენე, ვიყიდო ყვავილები"), WidgetSamples.reminders(language))
                }
            }
            SettingNote("Examples, not your data.").padding(.horizontal, SettingsStyle.inset)
        }
        SettingCard(title: "Weather", note: "From Open-Meteo and ExchangeRate-API. They only get the place or the currency.") {
            SettingRow(title: "Your city", detail: "Empty uses your location.") {
                TextField("Your city", text: $settings.weatherCity, prompt: Text("")).labelsHidden()
                    .prompt(say("London", "თბილისი"), for: settings.weatherCity).frame(width: 170)
            }
            SettingRow(title: "Temperature") {
                SettingChoices(title: "Temperature", choices: TemperatureUnit.allCases.map { ($0, $0.displayName) }, selection: $settings.temperatureUnit)
            }
        }
        SettingCard(title: "Access", note: "Read on your Mac. For harder questions, that day or list goes to the AI model.") {
            SettingPermission(kind: .calendar, monitor: permissions)
            SettingPermission(kind: .reminders, monitor: permissions)
            SettingPermission(kind: .location, monitor: permissions)
        }
    }

    private func sample(_ question: String, _ widget: BlinkyWidget) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("“\(question)”").font(.system(size: 12.5, weight: .medium)).foregroundStyle(BlinkyTheme.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10)
            WidgetView(widget: widget, language: language, isSample: true).allowsHitTesting(false)
        }
        .padding(.top, 12)
        .padding([.horizontal, .bottom], 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(SettingsStyle.card))
    }
}

// MARK: - Intelligence

struct ModelPage: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var claude: UIClaudeStatusModel
    @ObservedObject private var keys = APIKeyStore.shared
    @StateObject private var providerState = UIProviderSetupState()

    private static let efforts: [(value: String, name: String)] = [("low", "A little"), ("medium", "Some"), ("high", "A lot")]

    var body: some View {
        SettingCard(note: settings.apiPreset.map { settings.privacyNote(for: $0) }
                    ?? "Uses your Claude subscription. Your screen is sent to Anthropic, except password fields.") {
            SettingRow(title: "Provider") {
                SettingMenu(title: "Provider", current: settings.apiPreset?.title ?? "Claude") {
                    Picker("Provider", selection: Binding(get: { settings.providerID }, set: { settings.selectProvider($0) })) {
                        Text("Claude (your subscription)").tag(AppSettings.claudeProviderID)
                        Divider()
                        ForEach(ModelPreset.all) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
            }
            if let preset = settings.apiPreset {
                UIProviderSetup(preset: preset, settings: settings, keys: keys, state: providerState)
            }
        }
        .onAppear(perform: resetProviderState)
        .onChange(of: settings.providerID) { _, _ in resetProviderState() }
        if settings.apiPreset == nil {
            VStack(alignment: .leading, spacing: 8) {
                SettingHeading("Model")
                HStack(spacing: 10) { ForEach(claudeChoices) { tile($0) } }
            }
            SettingCard {
                SettingRow(title: "Thinking", detail: "More is slower, but better at hard tasks.") {
                    SettingChoices(title: "Thinking", choices: efforts, selection: $settings.effort)
                }
            }
        }
        if settings.apiPreset == nil {
            SettingMore(title: "Connection to Claude", isOpen: claude.status != nil && !claude.isReady) {
                SettingCard(note: "Uses Claude Code. To sign in, run claude in Terminal.") {
                    UIClaudeStatusRows(claude: claude)
                    LabeledContent("Location") {
                        TextField("Location", text: $settings.claudePath, prompt: Text(""))
                            .labelsHidden().prompt("Found automatically", for: settings.claudePath).onSubmit { claude.recheck() }.frame(maxWidth: 280)
                    }
                }
            }
        }
    }

    private func tile(_ choice: ModelChoice) -> some View {
        let isSelected = settings.model == choice.id
        let model = (choice.detail.components(separatedBy: " — ").first ?? choice.detail).replacingOccurrences(of: "Claude ", with: "")
        return Button { settings.model = choice.id } label: {
            let shape = RoundedRectangle(cornerRadius: SettingsStyle.cornerRadius, style: .continuous)
            VStack(alignment: .leading, spacing: 10) {
                BlinkyIcon(["haiku": .hare, "sonnet": .scale, "opus": .brain][choice.id] ?? .sparkles, size: 17).frame(height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.name).font(.system(size: 14, weight: .semibold))
                    Text(model).font(.system(size: 12)).foregroundStyle(BlinkyTheme.secondary)
                }
                .lineLimit(1)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(SettingsStyle.card))
            .overlay { if isSelected { shape.strokeBorder(BlinkyTheme.strong, lineWidth: 2) } }
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var claudeChoices: [ModelChoice] {
        ModelChoice.claude.contains { $0.id == settings.model } ? ModelChoice.claude : ModelChoice.claude + [ModelChoice.named(settings.model)]
    }

    private var efforts: [(value: String, name: String)] {
        Self.efforts.contains { $0.value == settings.effort } ? Self.efforts : Self.efforts + [(settings.effort, settings.effort.capitalized)]
    }

    private func resetProviderState() {
        if let preset = settings.apiPreset, providerState.presetID != preset.id { providerState.reset(for: preset, settings: settings) }
    }
}

// MARK: - How it works

struct WorkingPage: View {
    @ObservedObject var settings: AppSettings
    private static let screenshotWidths = [1024, 1280, 1568]

    var body: some View {
        SettingCard {
            SettingToggle(title: "Pause when I use the Mac", detail: "Continues when you stop.",
                          isOn: $settings.pauseOnUserInput)
            SettingToggle(title: "Do simple things at once", detail: "“Open Safari” or “new tab” skip the thinking.",
                          isOn: $settings.instantCommands)
            SettingToggle(title: "Keep drawings on screen", detail: "Circles and arrows stay after an explanation.",
                          isOn: $settings.keepAnnotations)
        }
        SettingCard(title: "Mouse speed") {
            SettingChoices(title: "Mouse speed", choices: MouseSpeed.allCases.map { ($0, $0.displayName) }, selection: $settings.mouseSpeed, fills: true)
        }
        SettingMore {
            SettingCard {
                SettingSlider(title: "Longest task", detail: "Checks with you after this many steps.", range: 5...200, step: 5,
                              ends: ("Short", "Long"), text: { "\(Int($0)) steps" },
                              value: Binding(get: { Double(settings.maxStepsPerTask) }, set: { settings.maxStepsPerTask = Int($0) }))
                SettingRow(title: "Screenshots", detail: "“If needed” is for apps Blinky can't read.") {
                    SettingChoices(title: "Screenshots", choices: [(.auto, "If needed"), (.always, "Always"), (.never, "Never")], selection: $settings.screenshotPolicy)
                }
                SettingRow(title: "Screenshot size", detail: "Larger is clearer, but slower.") {
                    SettingChoices(title: "Screenshot size", choices: screenshotWidths.map { ($0, "\($0)") }, selection: $settings.screenshotWidth)
                }
            }
        }
    }

    private var screenshotWidths: [Int] {
        Self.screenshotWidths.contains(settings.screenshotWidth) ? Self.screenshotWidths : Self.screenshotWidths + [settings.screenshotWidth]
    }
}

// MARK: - Permissions

struct PermissionsPage: View {
    @ObservedObject var permissions: UIPermissionMonitor

    var body: some View {
        card("Required", [.accessibility, .screenRecording])
        card("For your voice", [.microphone, .speechRecognition])
        card("For widgets", [.calendar, .reminders, .location])
        SettingNote("Turn off in System Settings > Privacy & Security.").padding(.horizontal, SettingsStyle.inset)
    }

    private func card(_ title: String, _ kinds: [PermissionKind]) -> some View {
        SettingCard(title: title) { ForEach(kinds) { SettingPermission(kind: $0, monitor: permissions) } }
    }
}

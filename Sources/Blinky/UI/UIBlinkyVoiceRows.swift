import AVFoundation
import BlinkyCore
import SwiftUI

/// Settings: who speaks Blinky's replies, with a button to hear him.
struct UIBlinkyVoiceRows: View {
    @ObservedObject var settings: AppSettings
    /// Says hello with the chosen voice; returns what went wrong, if anything.
    let sayHello: () async -> String?

    /// The user's own ElevenLabs voices, when their key may list them.
    @State private var ownVoices: [BlinkyVoice.Voice] = []
    @State private var isTrying = false
    @State private var problem: String?

    var body: some View {
        SettingChoices(title: "Who speaks", choices: [(true, "ElevenLabs"), (false, "This Mac")], selection: usesElevenLabs, fills: true)
        SettingRow(title: "Voice", detail: settings.speaksWithElevenLabs || Self.macSpeaksGeorgian ? nil : "Your Mac has no Georgian voice. Answers in Georgian stay on screen.") {
            HStack(spacing: 8) {
                if settings.speaksWithElevenLabs {
                    SettingMenu(title: "Voice", current: currentName) {
                        Picker("Voice", selection: $settings.blinkyVoice) {
                            Section("ElevenLabs") {
                                ForEach(BlinkyVoice.suggested) { Text($0.name).tag($0.id) }
                            }
                            if !others.isEmpty {
                                Section("Your ElevenLabs voices") {
                                    ForEach(others) { Text($0.name).tag($0.id) }
                                }
                            }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                }
                Button {
                    isTrying = true
                    problem = nil
                    Task {
                        problem = await sayHello()
                        isTrying = false
                    }
                } label: {
                    HStack(spacing: 7) {
                        BlinkyIcon(.play, size: 13)
                        Text(isTrying ? "Speaking…" : "Hear him")
                    }
                }
                    .buttonStyle(BlinkyButtonStyle(isProminent: true))
                    .disabled(isTrying)
            }
        }
        // ElevenLabs isn't contacted while the Mac speaks.
        .task(id: settings.speaksWithElevenLabs) {
            if settings.speaksWithElevenLabs, ownVoices.isEmpty { ownVoices = await ReplySpeaker.ownVoices() }
        }
        SettingSlider(title: "Speed", range: BlinkyVoice.speeds, step: 0.05, ends: ("Slower", "Faster"),
                      text: { String(format: "%.2f×", $0) }, value: $settings.blinkyVoiceSpeed)
        .onChange(of: settings.blinkyVoice) { _, _ in problem = nil }
        if let problem {
            SettingProblem(problem)
        }
    }

    private var usesElevenLabs: Binding<Bool> {
        Binding { settings.speaksWithElevenLabs } set: { settings.blinkyVoice = $0 ? settings.elevenLabsVoice : BlinkyVoice.macVoiceID }
    }

    private static let macSpeaksGeorgian = AVSpeechSynthesisVoice.speechVoices().contains { $0.language.hasPrefix("ka") }

    /// A chosen voice always has a row, also while the list is loading or can't be loaded.
    private var others: [BlinkyVoice.Voice] {
        let chosen = settings.blinkyVoice
        let isListed = !settings.speaksWithElevenLabs || (BlinkyVoice.suggested + ownVoices).contains { $0.id == chosen }
        return isListed ? ownVoices : ownVoices + [BlinkyVoice.Voice(id: chosen, name: "Another voice")]
    }

    private var currentName: String {
        (BlinkyVoice.suggested + others).first { $0.id == settings.blinkyVoice }?.name ?? "Another voice"
    }
}

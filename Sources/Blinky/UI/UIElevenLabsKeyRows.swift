import BlinkyCore
import SwiftUI

/// The ElevenLabs API key for voice input (Scribe) and Blinky's voice, kept in the login Keychain like the model keys.
struct UIElevenLabsKeyRows: View {
    @State private var keyDraft = ""
    /// Pictures of the window may not look in the Keychain; they show the line with a key.
    @State private var hasKey = KeychainStore.isClosed || KeychainStore.exists(account: ScribeRealtime.keychainAccount)
    @State private var saveFailed = false

    var body: some View {
        LabeledContent("ElevenLabs key") {
            HStack(spacing: 8) {
                SecureField("ElevenLabs key", text: $keyDraft, prompt: Text(""))
                    .labelsHidden()
                    .prompt(hasKey ? "Paste a new key to replace it" : "Paste your key", for: keyDraft)
                    .multilineTextAlignment(.leading)
                    .onSubmit(save)
                Button("Save", action: save)
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .frame(maxWidth: SettingsStyle.fieldWidth)
        }
        SettingKeyLine(hasKey: hasKey, hint: "Allow Speech to Text and Text to Speech.") {
            Link("Get a key", destination: ScribeRealtime.keyHelpURL)
                .buttonStyle(QuietLinkStyle())
            if hasKey {
                Button("Remove key") {
                    saveFailed = !KeychainStore.delete(account: ScribeRealtime.keychainAccount)
                    hasKey = KeychainStore.exists(account: ScribeRealtime.keychainAccount)
                }
                .buttonStyle(QuietLinkStyle())
            }
        }
        if saveFailed { SettingProblem("Couldn't update the key in your Keychain.") }
    }

    private func save() {
        let value = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        saveFailed = !KeychainStore.save(value, account: ScribeRealtime.keychainAccount)
        guard !saveFailed else { return }
        keyDraft = ""
        hasKey = true
    }
}

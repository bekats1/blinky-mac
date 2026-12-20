import AppKit
import BlinkyCore

/// `Blinky --onboarding-snapshot <prefix>`: every state of the first-run window in light and dark. Asks macOS for nothing,
/// and uses throwaway settings, made-up permissions and a made-up Claude.
@MainActor
enum OnboardingSnapshots {
    private final class FakePermissions: PermissionsProviding {
        var granted: Set<PermissionKind> = []
        func state(_ kind: PermissionKind) -> PermissionState { granted.contains(kind) ? .granted : .notDetermined }
        func request(_ kind: PermissionKind) async -> PermissionState { state(kind) }
        func openSystemSettings(_ kind: PermissionKind) {}
    }

    private static let hearing: Set<PermissionKind> = [.microphone, .speechRecognition]

    static func run(base: String, keys: APIKeyStore) async {
        // Also when it is started in some other way than with the flag: never the user's Keychain.
        keys.usesKeychain = false
        let suite = "app.blinky.snapshot"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        let ready = ClaudeStatus(cliPath: "/usr/local/bin/claude", loggedIn: true), signedOut = ClaudeStatus(cliPath: "/usr/local/bin/claude")

        func shoot(_ name: String, at place: String, claude: ClaudeStatus = ready, granted: Set<PermissionKind> = [], model id: String = "sonnet",
                   hotKey: HotKeyPreset = .controlOptionSpace, then act: (OnboardingModel, FakePermissions) async -> Void = { _, _ in }) async {
            for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                defaults.removePersistentDomain(forName: suite)
                let settings = AppSettings(defaults: defaults), permissions = FakePermissions()
                settings.model = id
                settings.hotKey = hotKey
                settings.onboardingPlace = place
                permissions.granted = granted
                var links = OnboardingLinks()
                links.openTerminal = {}
                let model = OnboardingModel(settings: settings, keys: keys, claudeStatus: { claude }, permissions: permissions, links: links)
                model.isFrozen = true
                let window = OnboardingWindowController(model: model)
                model.windowOpened() // Without showing it: the user may be working.
                try? await Task.sleep(for: .seconds(0.2))
                await act(model, permissions)
                try? await Task.sleep(for: .seconds(0.7))
                print(name, look, window.debugSnapshot(to: URL(fileURLWithPath: "\(base)-\(name)-\(look).png")))
                model.windowClosed()
            }
        }

        await shoot("1-hello", at: "")
        await shoot("2-brain", at: "brain")
        await shoot("2-brain-missing", at: "brain", claude: ClaudeStatus())
        await shoot("2-brain-signed-out", at: "brain", claude: signedOut)
        await shoot("2-brain-other", at: "brain") { model, _ in model.chooseOtherAI() }
        await shoot("2-brain-other-key", at: "brain") { model, _ in
            model.chooseOtherAI()
            model.keyDraft = "made-up-key"
        }
        await shoot("2-brain-local", at: "brain") { model, _ in
            model.chooseOtherAI()
            model.choose(.ollama)
        }
        await shoot("2-brain-custom", at: "brain") { model, _ in
            model.chooseOtherAI()
            model.choose(.customOpenAI)
        }
        await shoot("3-eyes", at: "eyes")
        await shoot("3-eyes-gemini", at: "eyes", model: ModelChoice.apiID(preset: .gemini, model: ModelPreset.gemini.defaultModel))
        await shoot("3-eyes-waiting", at: "eyes") { model, _ in model.press(.allow) }
        await shoot("3-eyes-came-back", at: "eyes") { model, _ in
            model.press(.allow)
            model.windowCameBack()
        }
        // The way it goes after macOS has restarted the app.
        await shoot("3-eyes-awake", at: "eyes waiting", granted: [.screenRecording])
        await shoot("4-hands", at: "hands")
        await shoot("4-hands-waiting", at: "hands") { model, _ in model.press(.allow) }
        await shoot("4-hands-awake", at: "hands") { model, permissions in
            model.press(.allow)
            permissions.granted = [.accessibility]
            model.windowCameBack()
        }
        await shoot("5-ears", at: "ears")
        await shoot("5-ears-hello", at: "ears", granted: hearing) { model, _ in
            model.press(.talk)
            model.voice.fill(OnboardingVoiceBars.clear)
        }
        await shoot("6-request", at: "request", granted: hearing)
        await shoot("6-request-two-keys", at: "request", granted: hearing, hotKey: .optionSpace)
        await shoot("6-request-typing", at: "ears", hotKey: .commandShiftSpace) { model, _ in model.press(.preferTyping) }
        defaults.removePersistentDomain(forName: suite)
        exit(0)
    }
}

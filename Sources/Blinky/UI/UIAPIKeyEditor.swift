import SwiftUI
import BlinkyCore

/// Transient state of the provider editor (drafts, the model list, the last connection test). Owned by
/// the window that shows the editor and reset whenever the user picks another provider, so a result or a
/// half-typed key never carries over to the next provider.
@MainActor
final class UIProviderSetupState: ObservableObject {
    @Published private(set) var presetID = ""
    @Published var keyDraft = ""
    @Published var saveFailed = false
    @Published var baseURLDraft = ""
    @Published var customModel = ""
    @Published private(set) var fetchedModels: [String] = []
    @Published private(set) var refreshing = false
    @Published private(set) var listError: String?
    @Published private(set) var testing = false
    @Published private(set) var testResult: ModelConnectionTest?

    /// Starts over for `preset` (drafts cleared, the saved base URL loaded).
    func reset(for preset: ModelPreset, settings: AppSettings) {
        presetID = preset.id
        keyDraft = ""
        saveFailed = false
        baseURLDraft = settings.providerBaseURLs[preset.id] ?? ""
        customModel = ""
        fetchedModels = []
        refreshing = false
        listError = nil
        testing = false
        testResult = nil
    }

    /// Sends a one-word request with `config` and shows the latency or the exact error.
    func test(_ config: HTTPModelConfig) {
        let id = presetID
        testing = true
        testResult = nil
        Task { @MainActor in
            let outcome = config.backend == .openCode
                ? await OpenCodeSession.testConnection(config)
                : await HTTPModelSession.testConnection(config)
            guard self.presetID == id else { return }
            self.testing = false
            self.testResult = outcome
        }
    }

    func clearTestResult() { testResult = nil }

    /// Fetches the provider's model list; `onLoaded` gets the names (only if the provider didn't change).
    func refreshModels(_ config: HTTPModelConfig, modelsURL: URL?, onLoaded: @escaping ([String]) -> Void = { _ in }) {
        let id = presetID
        refreshing = true
        listError = nil
        Task { @MainActor in
            do {
                let names = config.backend == .openCode
                    ? try await OpenCodeCLI.listModels()
                    : try await HTTPModelSession.listModels(config, modelsURL: modelsURL)
                guard self.presetID == id else { return }
                self.fetchedModels = names
                self.listError = names.isEmpty ? "\(config.providerName) listed no models. Type the model name instead." : nil
                onLoaded(names)
            } catch {
                guard self.presetID == id else { return }
                self.listError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self.refreshing = false
        }
    }
}

/// Everything one API provider needs, as form rows: setup note, base URL (when the preset allows one),
/// API key, model (suggested + listed by the provider + any typed name), screenshots, a "Test connection"
/// button and a "Get a key" link. Picking a model sets `settings.model`.
struct UIProviderSetup: View {
    let preset: ModelPreset
    @ObservedObject var settings: AppSettings
    @ObservedObject var keys: APIKeyStore
    @ObservedObject var state: UIProviderSetupState

    @FocusState private var baseURLFocused: Bool

    private var currentModel: String {
        settings.apiPreset?.id == preset.id ? ModelChoice.apiModel(for: settings.model) : settings.lastModel(for: preset)
    }

    private var hasKey: Bool { keys.hasKey(for: preset.id) }
    private var requiresKey: Bool { settings.requiresAPIKey(preset) }
    /// Local servers take no key, unless their base URL is off the local network (then the server needs
    /// one, so there must be somewhere to enter it) or one is saved (so it can be removed). Every other
    /// provider gets the field (optional for custom OpenAI-compatible ones on the local network).
    private var showsKeyField: Bool { !preset.isLocal || requiresKey || hasKey }

    var body: some View {
        Group {
            if !preset.setupNote.isEmpty {
                SettingNote(preset.setupNote)
            }
            if preset.allowsCustomBaseURL { baseURLRow }
            if showsKeyField { keyRow }
            modelRows
            imageRow
            testRow
        }
    }

    // MARK: Base URL

    private var baseURLRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Base URL") {
                TextField("Base URL", text: $state.baseURLDraft, prompt: Text(""))
                    .labelsHidden()
                    .prompt(preset.baseURL.absoluteString, for: state.baseURLDraft)
                    .multilineTextAlignment(.leading)
                    .focused($baseURLFocused)
                    .onSubmit(commitBaseURL)
                    .onChange(of: baseURLFocused) { _, focused in if !focused { commitBaseURL() } }
                    // Buttons don't take focus on macOS: save every valid edit, so "Test connection",
                    // "Refresh models" and the agent use what the field shows (the settings observer debounces).
                    .onChange(of: state.baseURLDraft) { _, _ in commitBaseURL() }
                    .onDisappear(perform: commitBaseURL)
                    .frame(maxWidth: SettingsStyle.fieldWidth)
            }
            if let problem = baseURLProblem { SettingProblem(problem) }
        }
    }

    private var baseURLProblem: String? {
        let draft = state.baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, AppSettings.parseBaseURL(draft) == nil else { return nil }
        return "Enter an http:// or https:// address."
    }

    /// Saves the draft when it is a valid address (or empty: the preset's own URL). Only for the preset the
    /// state belongs to: after a provider switch the draft holds the next provider's URL.
    private func commitBaseURL() {
        guard state.presetID == preset.id, baseURLProblem == nil else { return }
        let draft = state.baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft != (settings.providerBaseURLs[preset.id] ?? "") else { return }
        settings.setBaseURL(draft, for: preset)
        state.clearTestResult()
    }

    // MARK: Key

    private var keyRow: some View {
        VStack(alignment: .leading, spacing: 18) {
            if preset.backend == .openCode {
                // OpenCode needs no key here: its free models need none, other providers use OpenCode's own sign-in.
                SettingKeyLine(hasKey: false, hint: "No key needed. For other providers, run opencode auth login in Terminal.") {
                    if let url = preset.keyHelpURL { Link("Get OpenCode", destination: url).buttonStyle(QuietLinkStyle()) }
                }
            } else if keys.keyIsFromEnvironment(for: preset.id) {
                SettingNote("Using the key from \(APIKeyStore.environmentVariable(for: preset.id)) in the environment.")
            } else {
                LabeledContent("API key") {
                    HStack(spacing: 8) {
                        SecureField("API key", text: $state.keyDraft, prompt: Text(""))
                            .labelsHidden()
                            .prompt(keyPlaceholder, for: state.keyDraft)
                            .multilineTextAlignment(.leading)
                            .onSubmit(saveKey)
                        Button("Save", action: saveKey)
                            .disabled(state.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .frame(maxWidth: SettingsStyle.fieldWidth)
                }
                if hasKey || !requiresKey || preset.keyHelpURL != nil {
                    SettingKeyLine(hasKey: hasKey, hint: requiresKey ? nil : "Optional: only if the server asks for one.") {
                        if let url = preset.keyHelpURL { Link("Get a key", destination: url).buttonStyle(QuietLinkStyle()) }
                        if hasKey {
                            Button("Remove key") {
                                state.saveFailed = !keys.setKey("", for: preset.id)
                                state.clearTestResult()
                            }
                            .buttonStyle(QuietLinkStyle())
                        }
                    }
                }
                if state.saveFailed {
                    SettingProblem("Couldn't update the key in your Keychain.")
                } else if keys.keychainReadFailed(for: preset.id) {
                    SettingProblem("Blinky couldn't read the key from your Keychain. Allow access when macOS asks, or save the key again.")
                }
            }
        }
    }

    private var keyPlaceholder: String {
        if hasKey { return "Paste a new key to replace it" }
        return requiresKey ? "Paste your key" : "Optional"
    }

    private func saveKey() {
        let value = state.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        commitBaseURL()
        state.saveFailed = !keys.setKey(value, for: preset.id)
        guard !state.saveFailed else { return }
        state.keyDraft = ""
        // Check the new key right away, when there is a model to try it with.
        if !currentModel.isEmpty, !settings.needsBaseURL(preset) { runTest() }
    }

    // MARK: Model

    @ViewBuilder
    private var modelRows: some View {
        LabeledContent("Model") {
            SharedPicker(title: "Model", current: currentModel.isEmpty ? "Choose a model" : currentModel, selection: modelBinding) {
                if currentModel.isEmpty {
                    Text("Choose a model").tag("")
                }
                ForEach(modelOptions, id: \.self) { Text($0).tag($0) }
            }
        }
        customModelField
        refreshModelsRow
    }

    private var customModelField: some View {
        LabeledContent("Custom model") {
            HStack(spacing: 8) {
                TextField("Custom model", text: $state.customModel, prompt: Text(""))
                    .labelsHidden()
                    .prompt("Type any model name", for: state.customModel)
                    .multilineTextAlignment(.leading)
                    .onSubmit(useCustomModel)
                Button("Use", action: useCustomModel)
                    .disabled(state.customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .frame(maxWidth: SettingsStyle.fieldWidth)
        }
    }

    private var refreshModelsRow: some View {
        HStack(spacing: 10) {
            Button(state.refreshing ? "Refreshing…" : "Refresh models", action: refreshModels)
                .disabled(state.refreshing || !canList)
                .help(canList ? "Ask \(preset.title) which models it offers" : "Add the key or base URL first")
            modelListStatus
            Spacer(minLength: 0)
        }
        .onAppear(perform: autoRefreshIfLocal)
    }

    @ViewBuilder
    private var modelListStatus: some View {
        if let error = state.listError {
            SettingProblem(error)
        } else if !state.fetchedModels.isEmpty {
            SettingNote("\(state.fetchedModels.count) models from \(preset.title).")
        } else if !canList {
            SettingNote(settings.needsBaseURL(preset) ? "Enter the base URL to list models." : "Add the key to list models.")
        }
    }

    private var modelOptions: [String] {
        var seen = Set<String>()
        return (preset.models + state.fetchedModels + [currentModel]).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var modelBinding: Binding<String> {
        Binding(get: { currentModel },
                set: { selectModel($0) })
    }

    private func selectModel(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        settings.model = ModelChoice.apiID(preset: preset, model: trimmed)
        state.clearTestResult()
    }

    private func useCustomModel() {
        selectModel(state.customModel)
        state.customModel = ""
    }

    /// Listing works without a key only where the provider's list is public (an explicit models URL) or local.
    private var canList: Bool {
        !settings.needsBaseURL(preset) && (hasKey || !requiresKey || preset.modelsURL != nil)
    }

    private func refreshModels() {
        commitBaseURL()
        let config = settings.apiModelConfig(for: ModelChoice.apiID(preset: preset, model: currentModel),
                                             apiKey: keys.key(for: preset.id))
        guard let config else { return }
        state.refreshModels(config, modelsURL: preset.modelsURL) { names in
            // A local server with no model chosen yet: take the first one it serves.
            if currentModel.isEmpty, let first = names.first { selectModel(first) }
        }
    }

    /// Local servers are free and fast to ask, so their list loads as soon as they are shown.
    private func autoRefreshIfLocal() {
        guard preset.isLocal, state.fetchedModels.isEmpty, !state.refreshing, state.listError == nil else { return }
        refreshModels()
    }

    // MARK: Screenshots

    private var imageRow: some View {
        LabeledContent("Image input") {
            SharedPicker(title: "Image input", current: settings.imageMode(for: preset).displayName,
                         selection: Binding(get: { settings.imageMode(for: preset) },
                                            set: { settings.setImageMode($0, for: preset) })) {
                ForEach(ProviderImageMode.allCases) { Text($0.displayName).tag($0) }
            }
        }
        .help(preset.isTextOnly(model: currentModel)
              ? "Automatic: \(currentModel) can't read images, so it gets the element list only."
              : "Automatic: screenshots are sent when needed; if the model rejects images, Blinky falls back to the element list.")
    }

    // MARK: Test

    private var testRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(state.testing ? "Testing…" : "Test connection", action: runTest)
                    .disabled(state.testing || testBlocker != nil)
                if state.testing {
                    ProgressView().controlSize(.small)
                }
                if let blocker = testBlocker, !state.testing {
                    SettingNote(blocker)
                }
                Spacer(minLength: 0)
            }
            if let result = state.testResult {
                if result.ok {
                    HStack(spacing: 7) {
                        BlinkyIcon(.checkCircle, size: 12.5).foregroundStyle(BlinkyTheme.green)
                        Text(result.message).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                } else {
                    HStack(alignment: .top, spacing: 7) {
                        BlinkyIcon(.alert, size: 12.5).foregroundStyle(BlinkyTheme.red)
                        SettingProblem(result.message)
                    }
                }
            }
        }
    }

    /// Why the test can't run yet (nothing to test with).
    private var testBlocker: String? {
        settings.providerSetupProblem(preset, model: currentModel, hasKey: hasKey)?
            .replacingOccurrences(of: " in Blinky Settings", with: "")
    }

    private func runTest() {
        commitBaseURL()
        guard let config = settings.apiModelConfig(for: ModelChoice.apiID(preset: preset, model: currentModel),
                                                   apiKey: keys.key(for: preset.id)) else { return }
        state.test(config)
    }
}

extension AppSettings {
    /// One sentence on where the screen goes with this provider, for Settings.
    func privacyNote(for preset: ModelPreset) -> String {
        let url = baseURL(for: preset)
        if preset.backend == .openCode {
            return "Your screen goes through OpenCode to the model's provider (for free models, its partners), except password fields."
        }
        if preset.isLocal, Self.isLoopback(url) {
            return "Runs on this Mac. Your screen stays here."
        }
        let keyNote = preset.isLocal ? "" : " Keys are kept in your Keychain."
        let destination: String
        if needsBaseURL(preset) {
            destination = "the server you enter above"
        } else if preset.isLocal {
            // A local preset pointed at another machine: say where the screen really goes.
            destination = "the \(preset.title) server at \(Self.hostDescription(url))"
        } else {
            destination = preset.makeConfig(model: lastModel(for: preset), systemPrompt: "", baseURL: url).providerName
        }
        let plainHTTP = url.scheme?.lowercased() == "http" && !Self.isLoopback(url) && !needsBaseURL(preset)
        let transport = plainHTTP ? " over an unencrypted (http) connection" : ""
        return "Your screen is sent to \(destination)\(transport), except password fields." + keyNote
    }

    /// `host` or `host:port` of a base URL.
    nonisolated static func hostDescription(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return url.port.map { "\(host):\($0)" } ?? host
    }
}

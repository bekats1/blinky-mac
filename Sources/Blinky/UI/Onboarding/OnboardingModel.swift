import AppKit
import Combine
import BlinkyCore
import SwiftUI

/// What the window needs from the app around it.
struct OnboardingLinks {
    /// A microphone of its own, so that what is said here never reaches the agent.
    var makeListener: @MainActor () -> SpeechListening? = { nil }
    /// He says hello out loud, and how loud he is meanwhile.
    var sayHello: @MainActor () async -> Void = {}
    var voiceLevel: @MainActor () -> Double? = { nil }
    var hush: @MainActor () -> Void = {}
    var openTerminal: @MainActor () -> Void = {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// The state behind the first-run window. `OnboardingFlow` decides where to go; this asks, listens and saves.
@MainActor
final class OnboardingModel: ObservableObject {
    @Published private(set) var flow: OnboardingFlow { didSet { if flow != oldValue { moved(from: oldValue) } } }
    /// The provider being set up under "Pick an AI", and what was typed for it.
    @Published private(set) var other: ModelPreset
    @Published var keyDraft = "" { didSet { keyProblem = false } }
    @Published var urlDraft = ""
    @Published var modelDraft = ""
    @Published private(set) var keyProblem = false
    /// Why he can't hear.
    @Published private(set) var voiceProblem: String?
    @Published private(set) var isVisible = false
    @Published private var granted: Set<PermissionKind>
    @Published private var claude = OnboardingFlow.Claude.unknown
    @Published private var cameBack = false

    let settings: AppSettings
    let keys: APIKeyStore
    let blinky = BlinkyPerformer()
    let voice = OnboardingVoice()

    /// He moves to the notch: everything he was given has to work from here on.
    var onReady: () -> Void = {}
    /// The last answer was given.
    var onFinish: () -> Void = {}
    /// The window has to come back to the front; `true`: and take the keyboard.
    var onNeedsAttention: (Bool) -> Void = { _ in }
    /// The microphone goes on or off.
    var onListening: (Bool) -> Void = { _ in }

    private let permissions: PermissionsProviding
    private let monitor: UIPermissionMonitor
    private let claudeStatus: UIClaudeStatusModel
    private let links: OnboardingLinks
    private var listener: SpeechListening?
    private(set) var isMicOn = false
    private var isOpen = false
    private var isAsking = false
    private var hasSaidHello = false
    private var isTalking = false
    private var changedAt = -Double.infinity
    private var replyTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []
    /// For pictures of the window: he holds still.
    var isFrozen = false { didSet { showFace() } }

    static let firstChoices: [ModelPreset] = [.gemini, .openai, .kimi]
    static let moreChoices = ModelPreset.all.filter { !firstChoices.contains($0) && $0.backend != .claudeCode }

    init(settings: AppSettings, keys: APIKeyStore, claudeStatus: @escaping () async -> ClaudeStatus,
         permissions: PermissionsProviding, links: OnboardingLinks = OnboardingLinks()) {
        self.settings = settings
        self.keys = keys
        self.permissions = permissions
        self.links = links
        monitor = UIPermissionMonitor(permissions: permissions)
        self.claudeStatus = UIClaudeStatusModel(fetch: claudeStatus)
        let granted = Self.granted(monitor.states)
        self.granted = granted
        other = settings.apiPreset ?? .gemini
        flow = OnboardingFlow(saved: settings.onboardingPlace, hasCompleted: settings.hasCompletedOnboarding,
                              facts: Self.facts(settings, granted: granted, claude: .unknown))
        choose(other)
        showFace()
        blinky.voiceLevel = { links.voiceLevel() }
        monitor.$states.dropFirst().sink { [weak self] states in
            MainActor.assumeIsolated { self?.permissionsChanged(Self.granted(states)) }
        }.store(in: &subscriptions)
        self.claudeStatus.$status.dropFirst().sink { [weak self] status in
            MainActor.assumeIsolated { self?.claudeChanged(status) }
        }.store(in: &subscriptions)
    }

    /// What an app start needs to know: does the window have to open by itself?
    static func isNeeded(settings: AppSettings, permissions: PermissionsProviding) -> Bool {
        let granted = Set(PermissionKind.allCases.filter { $0.isRequired && permissions.state($0) == .granted })
        return OnboardingFlow.isNeeded(saved: settings.onboardingPlace, hasCompleted: settings.hasCompletedOnboarding,
                                       facts: facts(settings, granted: granted, claude: .unknown))
    }

    // MARK: - What to show

    var page: OnboardingPage {
        OnboardingPage(flow, facts, .init(
            thinker: settings.apiPreset.map { Self.isOnThisMac($0, settings) ? nil : $0.shortName ?? "your AI" } ?? "Claude",
            otherName: other.shortName ?? "this AI", otherIsLocal: Self.isOnThisMac(other, settings), otherNeedsKey: showsKey,
            otherIsReady: otherIsReady, keyCount: settings.hotKey.keyCaps.count, cameBack: cameBack))
    }

    private var facts: OnboardingFlow.Facts { Self.facts(settings, granted: granted, claude: claude) }

    private static func facts(_ settings: AppSettings, granted: Set<PermissionKind>, claude: OnboardingFlow.Claude) -> OnboardingFlow.Facts {
        .init(claude: claude, usesOtherAI: settings.apiPreset != nil, granted: granted,
              hearing: settings.voiceAccuracy == .elevenLabs ? [.microphone] : [.microphone, .speechRecognition])
    }

    private static func granted(_ states: [PermissionKind: PermissionState]) -> Set<PermissionKind> {
        Set(states.filter { $0.value == .granted }.keys)
    }

    private static func isOnThisMac(_ preset: ModelPreset, _ settings: AppSettings) -> Bool {
        preset.isLocal && AppSettings.isLoopback(settings.baseURL(for: preset))
    }

    // MARK: - Answers

    func press(_ action: OnboardingPage.Action) {
        // The second click of a double click is no answer to what has just appeared.
        guard isFrozen || BlinkyPerformer.now - changedAt > 0.35, page.answers.contains(where: { $0.action == action && $0.isEnabled }) else { return }
        switch action {
        case .next:
            if flow.step == .brain { settings.selectProvider(AppSettings.claudeProviderID) }
            flow.next(facts)
        case .skip: flow.next(facts)
        case .allow: allow()
        case .openSettings: missing.map(permissions.openSystemSettings)
        case .openTerminal: links.openTerminal()
        case .otherAI: flow.chooseOtherAI()
        case .backToClaude: flow.backToClaude()
        case .useOtherAI: useOtherAI()
        case .preferTyping:
            settings.prefersTyping = true
            flow.preferTyping(facts)
        case .talk:
            settings.prefersTyping = false
            talk()
        case .finish: onFinish()
        }
    }

    /// The other card beside Claude.
    func chooseOtherAI() { flow.chooseOtherAI() }

    /// The permission this step is about, if macOS hasn't given it yet.
    private var missing: PermissionKind? {
        flow.step.permission ?? (flow.step == .ears ? facts.hearing.first { !granted.contains($0) } ?? .microphone : nil)
    }

    private func allow() {
        guard let kind = flow.step.permission else { return }
        // First the waiting: macOS may restart the app as soon as the switch is on.
        flow.wait()
        Task {
            _ = await permissions.request(kind)
            // The system's own question only points there, and the words say it is open.
            if kind == .accessibility, permissions.state(kind) != .granted { permissions.openSystemSettings(kind) }
            monitor.refresh()
        }
    }

    /// Microphone, then Speech Recognition. Someone who said no before has to turn him on in System Settings.
    private func talk() {
        guard !isAsking else { return }
        if facts.canHear { return flow.listen() }
        isAsking = true
        Task {
            var isInSettings = false
            for kind in facts.hearing where permissions.state(kind) != .granted {
                let wasDenied = permissions.state(kind) == .denied
                guard await permissions.request(kind) != .granted else { continue }
                isInSettings = wasDenied
                break
            }
            isAsking = false
            guard flow.step == .ears else { return }
            if isInSettings { flow.wait() }
            monitor.refresh()
            if facts.canHear { flow.listen() }
        }
    }

    // MARK: - Another AI

    var showsURL: Bool { other == .custom || other == .customOpenAI }
    var showsModel: Bool { other.defaultModel.isEmpty }
    var showsKey: Bool { (!other.isLocal && other.backend != .openCode) || settings.requiresAPIKey(other) }
    var hasSavedKey: Bool { keys.hasKey(for: other.id) }

    func choose(_ preset: ModelPreset) {
        other = preset
        keyDraft = ""
        urlDraft = settings.providerBaseURLs[preset.id] ?? ""
        modelDraft = preset.defaultModel.isEmpty ? settings.lastModel(for: preset) : ""
    }

    private var otherModel: String {
        let typed = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? settings.lastModel(for: other) : typed
    }

    /// Everything the provider needs is there. Whether the key is right shows with the first request.
    private var otherIsReady: Bool {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = showsURL ? AppSettings.parseBaseURL(urlDraft) : nil
        guard !otherModel.isEmpty, !showsURL || url != nil else { return false }
        if other.backend == .openCode { return true }
        return settings.apiModelConfig(for: ModelChoice.apiID(preset: other, model: otherModel),
                                       apiKey: key.isEmpty && hasSavedKey ? "saved" : key, baseURLOverride: url)?.validationError() == nil
    }

    private func useOtherAI() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if showsKey, !key.isEmpty, !keys.setKey(key, for: other.id) {
            keyProblem = true
            return
        }
        if showsURL { settings.setBaseURL(urlDraft, for: other) }
        settings.model = ModelChoice.apiID(preset: other, model: otherModel)
        keyDraft = ""
        flow.next(facts)
    }

    // MARK: - What changes by itself

    private func permissionsChanged(_ now: Set<PermissionKind>) {
        guard now != granted else { return }
        granted = now
        var next = flow
        let wasWaiting = flow.moment == .waiting
        guard next.update(facts) else { return }
        flow = next
        if wasWaiting { onNeedsAttention(true) }
    }

    private func claudeChanged(_ status: ClaudeStatus?) {
        let before = claude
        claude = status.map { !$0.isInstalled ? .missing : $0.loggedIn ? .ready : .signedOut } ?? .unknown
        // The user may still be typing in Terminal: in view, but without the keyboard.
        if claude == .ready, before == .missing || before == .signedOut, flow.step == .brain, flow.moment == .asking { onNeedsAttention(false) }
    }

    private func moved(from old: OnboardingFlow) {
        changedAt = BlinkyPerformer.now
        cameBack = false
        settings.onboardingPlace = flow.saved(hasCompleted: settings.hasCompletedOnboarding)
        if old.moment == .listening { stopListening() }
        showFace()
        updateWatching()
        if flow.step == .request, old.step != .request { onReady() }
        if flow.moment == .listening { startListening() }
    }

    /// Where he looks: at the user's pointer, but not while his eyes are closed or he wants the one beside him.
    func watch(_ pointer: SIMD2<Double>?) -> SIMD2<Double>? {
        if flow.step.permission == nil || flow.moment == .awake, let pointer { return pointer }
        let look = page.look, length = (look * look).sum()
        // The other way round from `BlinkyAnimator.direction(toward:)`.
        return look * 140 / max(0.1, 1 - length).squareRoot()
    }

    private func showFace() {
        let page = page
        blinky.setLevel(0)
        blinky.change(to: page.emotion)
        guard isFrozen else { return }
        var still = BlinkyAnimator(page.emotion)
        still.follow(page.look, elapsed: 10)
        blinky.frozenLook = still.look(at: 0, lively: false)
    }

    // MARK: - The window

    func windowOpened() {
        isOpen = true
        isVisible = true
        if !claudeStatus.isChecking { claudeStatus.recheck() }
        updateWatching()
        if flow.step == .request { onReady() }
    }

    func windowClosed() {
        isOpen = false
        isVisible = false
        stopListening()
        // Everything was set up before: nothing to come back for at the next start.
        if settings.hasCompletedOnboarding { settings.onboardingPlace = "" }
        updateWatching()
    }

    /// Hidden behind another window there is nothing to draw, but what he waits for may still arrive.
    func windowIsSeen(_ seen: Bool) { if isVisible != seen { isVisible = seen; updateWatching() } }

    /// Back from Terminal or System Settings.
    func windowCameBack() {
        monitor.refresh()
        if claude != .ready, !claudeStatus.isChecking { claudeStatus.recheck() }
        if flow.moment == .waiting { cameBack = true }
    }

    /// The user has called him with the shortcut: the microphone is his now, and there is no more need to ask about his ears.
    func blinkyWasCalled() { if flow.step == .ears { flow.next(facts) } }

    var isAtLastStep: Bool { flow.step == .request }

    private func updateWatching() {
        // TCC and Claude Code don't say when something changes.
        monitor.setActive(isOpen && (isVisible || flow.moment == .waiting))
        guard isOpen, flow.step == .brain else {
            watchTask?.cancel()
            watchTask = nil
            return
        }
        guard watchTask == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard let self else { return }
                if self.claude != .ready, !self.claudeStatus.isChecking { self.claudeStatus.recheck() }
            }
        }
    }

    // MARK: - Say hello

    private func startListening() {
        voiceProblem = nil
        hasSaidHello = false
        isMicOn = true
        onListening(true)
        guard let listener = links.makeListener() else { return }
        self.listener = listener
        listener.onLevel = { [weak self] level in
            // His own voice comes through the microphone too.
            guard let self, !self.isTalking else { return }
            self.voice.add(Double(level))
            self.blinky.setLevel(Double(level))
        }
        listener.onPartial = { [weak self] in self?.heard($0) }
        listener.onError = { [weak self] in self?.voiceProblem = $0 }
        Task { [weak self] in
            do { try await listener.start() } catch { if self?.listener === listener { self?.voiceProblem = error.localizedDescription } }
        }
    }

    private func stopListening() {
        replyTask?.cancel()
        replyTask = nil
        guard isMicOn else { return }
        isMicOn = false
        // He isn't cut off by "Next", but he is when the window closes.
        if !isOpen, isTalking { links.hush() }
        listener?.stop()
        listener = nil
        voice.clear()
        onListening(false)
    }

    /// Once the first words are over he says hello back.
    private func heard(_ words: String) {
        guard !hasSaidHello, !words.isEmpty else { return }
        replyTask?.cancel()
        replyTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(0.9)) } catch { return }
            guard let self, self.flow.moment == .listening else { return }
            self.hasSaidHello = true
            self.voice.clear()
            self.blinky.setLevel(0)
            self.blinky.change(to: .delighted)
            await self.links.sayHello()
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            self.blinky.change(to: .attentive)
        }
    }

    func setTalking(_ talking: Bool) {
        isTalking = talking
        blinky.isTalking = talking
    }
}

/// How loud the user was just now: the middle bar shows the newest moment, and it runs outward from there.
@MainActor
final class OnboardingVoice: ObservableObject {
    @Published private(set) var levels = [Double](repeating: 0, count: 7)

    func add(_ level: Double) { levels = [min(1, max(0, level))] + levels.dropLast() }
    func clear() { levels = levels.map { _ in 0 } }
    /// For pictures of the window.
    func fill(_ level: Double) { levels = levels.map { _ in level } }
}

extension ModelPreset {
    /// As in "Think with Gemini". nil: one the user runs somewhere, with no name of its own.
    var shortName: String? {
        switch id {
        case Self.gemini.id: return "Gemini"
        case Self.kimi.id: return "Kimi"
        case Self.anthropic.id: return "Anthropic"
        case Self.ollama.id: return "Ollama"
        case Self.lmstudio.id: return "LM Studio"
        case Self.opencode.id: return "OpenCode"
        case Self.custom.id, Self.customOpenAI.id: return nil
        default: return title
        }
    }
}

extension HotKeyPreset {
    /// The keys to press, with what is printed on them.
    var keyCaps: [(sign: String, name: String)] {
        let all: [(UInt32, String, String)] = [(0x1000, "⌃", "control"), (0x0800, "⌥", "option"), (0x0200, "⇧", "shift"), (0x0100, "⌘", "command")]
        return all.filter { carbonModifiers & $0.0 != 0 }.map { ($0.1, $0.2) } + [("Space", "")]
    }
}

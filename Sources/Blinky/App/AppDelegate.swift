import AppKit
import AVFoundation
import Carbon.HIToolbox
import Combine
import BlinkyCore
import os

/// Wires the components together. Owns every long-lived object.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "app.blinky", category: "app")
    private let settings = AppSettings.shared

    private var permissions: PermissionsManager!
    private var perception: PerceptionEngine!
    private var overlay: OverlayController!
    private var executor: ActionExecutor!
    /// Voice mode, the way Blinky is normally used.
    private var pet: PetController!
    private let timers = TimerCenter()
    private lazy var keeper = MemoryKeeper(settings: settings, file: MemoryKeeper.defaultFile) { [weak self] system, text in
        guard let session = self?.quietSession(system) else { return nil }
        return await OneQuestion.ask(session, text)
    }
    private lazy var myself = SelfControl(
        settings: settings, keeper: keeper, models: { [settings, apiKeys] in settings.modelMenuSections(keys: apiKeys) },
        hasVoiceKey: { ReplySpeaker.savedKey() != nil }, loadVoices: { await ReplySpeaker.ownVoices() })
    private lazy var widgets = WidgetProvider(settings: settings, timers: timers, myself: myself)
    private var speaker: ReplySpeaker!
    private var uiFanout: AgentUIFanout!
    private var session: ModelSessionRouter!
    private let apiKeys = APIKeyStore.shared
    private var agent: AgentController!
    private var speech: SpeechListener!
    private let wake = WakeListener()
    private let launcher = AppLauncher()
    /// Opens what a request starts with while it is still being said.
    private var earlyOpener: EarlyOpener!
    /// Notices finished steps and corrections in the live words.
    private let pacer = SpokenRequestPacer()
    /// Nobody is at the Mac (the screen sleeps or is locked), so nobody needs to wake Blinky.
    private var isAway = false { didSet { if isAway != oldValue { updateWakeListening() } } }
    private var activity: UserActivityMonitor!
    private var hotKey: GlobalHotKey?
    private var typingKey: GlobalHotKey?
    private var statusItem: StatusItemController!
    private var settingsWindow: SettingsWindowController!
    private var onboarding: OnboardingWindowController?
    /// He works on the first thing he was asked, and the first-run window is still open.
    private var isOnFirstRequest = false

    private var cancellables = Set<AnyCancellable>()
    private var annotationFadeTask: Task<Void, Never>?

    /// The auto-detected `claude` binary. Detection can ask a login shell (up to several seconds),
    /// so it only runs off the main thread; the session's launch config just reads the result.
    private var detectedClaudePath: String?
    private var claudeLookup: Task<Void, Never>?

    /// The API model the HTTP backend's conversation started with (and its provider), so a model picked
    /// in the middle of a task applies to the next task instead of the rest of this one.
    private var launchedAPI: (presetID: String, config: HTTPModelConfig)?
    /// Whether Blinky shows a setup hint, and when it was last re-checked because he was called
    /// or a task ended.
    private var showsSetupHint = false
    /// The microphone is being turned on (permissions and the recognizer take a moment).
    private var isStartingVoice = false { didSet { if isStartingVoice != oldValue { updateWakeListening() } } }
    /// Counts starts and stops, so a start that was called off meanwhile changes nothing when it returns.
    private var voiceAttempt = 0
    private var micReleaseTask: Task<Void, Never>?
    private let answers = AnswerListener()
    /// Words were heard that haven't been sent yet.
    private var hasUnsentWords = false
    /// What is being said began before Blinky asked: no answer to his question.
    private var wordsAreOlderThanQuestion = false
    /// The microphone is on only to hear the answer to a question.
    private var listensForAnswer = false
    private var lastRequestWasSpoken = false
    /// Music or a video plays: the microphone takes in nothing but "Hey Blinky", and his listening goes on when it is over.
    private var restsForSound = false
    private var soundGuard = SoundGuard()
    private let ducker = SoundDucker()
    private var soundWatch: Task<Void, Never>?
    private var isSoundPlaying = false
    /// Since when each app has had its sound on, and the last one that played for longer than a notification.
    private var soundSince: [pid_t: TimeInterval] = [:]
    private var player: pid_t?
    private var pausedAt: TimeInterval?
    private var playCheck: Task<Void, Never>?
    private var hasExplainedRest = false
    private var lastHintRefresh: ContinuousClock.Instant?

    // MARK: Launch

    /// The user's own app notes: ~/Library/Application Support/Blinky/AppNotes.json, `{"bundle.id": "note"}`.
    private static func loadAppNotes() {
        let url = AppIdentity.supportURL("AppNotes.json")
        guard let data = try? Data(contentsOf: url) else { return }
        AppNotes.custom = AppNotes.parse(data)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        Self.loadAppNotes()

        #if !DEBUG
        // The debug modes act with the app's own Accessibility and Screen Recording permissions and use the
        // saved keys, so a release build never runs them: any process could otherwise launch the app with
        // flags to read the screen, operate the Mac or send a key elsewhere. Build with `swift run` to use them.
        if let flag = DebugOptions.modeFlags.first(where: arguments.contains) {
            FileHandle.standardError.write(Data("\(flag) is only available in debug builds: swift run Blinky \(flag) …\n".utf8))
            exit(2)
        }
        #endif

        // Only the app as the user runs it keeps the record of what happened while they talked.
        if !arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) {
            let trace = TraceFile()
            Trace.sink = { trace.write($0) }
        }
        if arguments.contains("--bench") {
            Task { [settings] in
                let code = await LatencyBench.run(arguments: arguments, settings: settings)
                exit(code)
            }
            return
        }
        if arguments.contains("--transcribe-bench") {
            Task { exit(await TranscribeBench.run(arguments: arguments)) }
            return
        }
        if arguments.contains("--list-models") {
            Task { [settings] in exit(await ModelListing.run(arguments: arguments, settings: settings)) }
            return
        }
        // The snapshot must never touch the Keychain (it could show a password prompt nobody answers).
        if arguments.contains("--window-snapshot") || arguments.contains("--pet-snapshot") || arguments.contains("--glass-snapshot") { apiKeys.usesKeychain = false }
        if let base = DebugOptions.value(after: "--pet-snapshot", in: arguments) {
            pet = PetController(settings: settings)
            Task { await runPetSnapshots(base: base) }
            return
        }

        if let base = DebugOptions.value(after: "--glass-snapshot", in: arguments) {
            pet = PetController(settings: settings)
            Task { await runGlassSnapshots(base: base) }
            return
        }
        if let base = DebugOptions.value(after: "--explain-snapshot", in: arguments) {
            OverlayExplanationStage.debugSnapshots(to: base)
            exit(0)
        }
        if let base = DebugOptions.value(after: "--widget-snapshot", in: arguments) {
            WidgetSamples.saveSheets(to: base)
            exit(0)
        }

        if let base = DebugOptions.value(after: "--settings-snapshot", in: arguments) {
            apiKeys.usesKeychain = false
            permissions = PermissionsManager()
            Task { await runSettingsSnapshots(base: base) }
            return
        }
        if let base = DebugOptions.value(after: "--onboarding-snapshot", in: arguments) {
            Task { await OnboardingSnapshots.run(base: base, keys: apiKeys) }
            return
        }

        permissions = PermissionsManager()
        perception = PerceptionEngine(settings: settings)
        overlay = OverlayController()
        executor = ActionExecutor(resolver: perception, overlay: overlay, settings: settings, launcher: launcher)
        executor.questionBefore = { [widgets] in try await widgets.question(before: $0) }
        executor.findWidget = { [widgets] in try await widgets.widget(for: $0) }

        // Debug modes that run the agent without Blinky (so they never read other providers' keys).
        if arguments.contains("--dry-run") {
            let task = DebugOptions.value(after: "--dry-run", in: arguments) ?? "What's on my screen?"
            let options = DebugOptions(arguments: arguments)
            perception.start()
            Task { [settings, perception] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let perception else { exit(1) }
                exit(await DryRun.run(task: task, options: options, settings: settings, perception: perception))
            }
            return
        }
        if arguments.contains("--sound-check") {
            // Which apps make a sound now, and which of them Blinky would stop listening for.
            Task.detached {
                let began = ContinuousClock.now
                let sources = OtherSound.sources(), music = OtherSound.entertainment(among: sources)
                let time = Int(began.duration(to: .now) / .milliseconds(1))
                print("sound: [\(OtherSound.names(sources))], music: [\(OtherSound.names(music))], \(time) ms")
                exit(0)
            }
            return
        }
        if arguments.contains("--open-check") {
            Task { [executor] in
                guard let executor else { exit(1) }
                exit(await OpenCheck.run(arguments: arguments, executor: executor))
            }
            return
        }
        if arguments.contains("--say") {
            perception.start()
            Task { [settings, perception, executor, permissions, launcher] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let perception, let executor, let permissions else { exit(1) }
                exit(await SayCheck.run(arguments: arguments, settings: settings, perception: perception,
                                        executor: executor, permissions: permissions, launcher: launcher))
            }
            return
        }
        if arguments.contains("--run-task") {
            perception.start()
            Task { [settings, perception, executor, permissions] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard let perception, let executor, let permissions else { exit(1) }
                exit(await TaskRunner.run(arguments: arguments, settings: settings, perception: perception,
                                          executor: executor, permissions: permissions))
            }
            return
        }

        speaker = ReplySpeaker(settings: settings)
        speech = SpeechListener(settings: settings, voiceModel: VoiceModelStore.shared)
        pet = PetController(settings: settings)
        uiFanout = AgentUIFanout(pet: pet, speaker: speaker)

        let settings = self.settings
        // Runs on the main actor at launch and on every hotkey press, so it must never block.
        session = ModelSessionRouter(
            wantsAPI: { settings.apiPreset != nil },
            makeClaude: { [weak self] in ClaudeSession(configProvider: { [weak self] in self?.claudeLaunchConfig() }) },
            makeHTTP: { [weak self] in HTTPModelSession(configProvider: { [weak self] in self?.httpSessionConfig() }) },
            wantsOpenCode: { settings.apiPreset?.backend == .openCode },
            makeOpenCode: { [weak self] in OpenCodeSession(configProvider: { [weak self] in self?.httpSessionConfig() }) })
        agent = AgentController(session: session, perception: perception, executor: executor, ui: uiFanout,
                                settings: { settings.agentSettings })
        // Instant shortcuts go to the app in front. When that is Blinky itself (after Settings), the
        // keys would land here: nil sends the request to the model, which hands activation back first.
        agent.frontmostBundleID = {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
            return app.bundleIdentifier
        }
        // nil above also means "unknown", which still lets global shortcuts run: tell Blinky apart.
        agent.frontmostIsSelf = {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        }

        agent.isSoundPlaying = { [weak self] in self?.isMusicOn ?? false }
        agent.isSoundPaused = { [weak self] in self.map { !$0.isMusicOn && $0.hasPlayer } ?? false }

        perception.start()

        if arguments.contains("--dump-screen") {
            dumpScreenAndExit()
            return
        }
        if arguments.contains("--typing-check") {
            Task { await self.runTypingCheck() }
            return
        }
        if arguments.contains("--notch-check") {
            Task { await self.runNotchCheck() }
            return
        }
        if let base = DebugOptions.value(after: "--window-snapshot", in: arguments) {
            Task { await self.runWindowSnapshots(base: base) }
            return
        }
        // Finding the binary can mean asking a login shell (seconds): do it off the main thread now.
        locateClaudeInBackground()

        wirePet()

        agent.onPhaseChange = { [weak self] phase in self?.agentPhaseChanged(phase) }
        uiFanout.onTaskStarted = { [weak self] in self?.taskStarted() }

        wireSpeech()
        wireWakePhrase()
        wireSound()
        prepareVoiceModelIfVoiceIsUsed()
        wireActivityMonitor()
        registerHotKey()
        registerTypingKey()
        observeSettings()

        statusItem = StatusItemController(
            talkShortcut: settings.hotKey.displayName,
            typeShortcut: settings.typingKey == .off ? "" : settings.typingKey.displayName,
            onTalk: { [weak self] in self?.startVoiceMode() },
            onType: { [weak self] in self?.startTyping() },
            onStopTask: { [weak self] in self?.stopTask() },
            onNewConversation: { [weak self] in self?.newConversation() },
            onSettings: { [weak self] in self?.settingsWindow.show() },
            onSetup: { [weak self] in self?.showOnboarding() },
            onQuit: { NSApp.terminate(nil) }
        )

        settingsWindow = SettingsWindowController(
            settings: settings, keeper: keeper,
            claudeStatus: { await ClaudeCLI.status(override: settings.claudePath) },
            permissions: permissions,
            sayHello: { [speaker] in await speaker?.sayHello(inGeorgian: settings.speaksGeorgian) },
            onForgetEverything: { [weak self] in self?.agent.forgetConversation() }
        )

        if OnboardingModel.isNeeded(settings: settings, permissions: permissions) {
            showOnboarding()
        } else {
            greet()
        }

        Task { await refreshClaudeStatus() }

        // Spawn the Claude Code process now so the first instruction doesn't pay its startup cost
        // (or as soon as the background lookup finds the binary). This sends nothing to the model
        // and uses no tokens.
        agent.prewarm()
    }

    func applicationWillTerminate(_ notification: Notification) {
        ducker.set(false)
        wake.stop()
        speech?.stop()
        speaker?.stop()
        activity?.stop()
        perception?.stop()
        session?.shutdown()
        hotKey?.unregister()
        typingKey?.unregister()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        blinkyCalled()
        return true
    }

    // MARK: Voice mode

    private func wirePet() {
        pet.onToggleVoice = { [weak self] in
            guard let self else { return }
            if self.speaker.isTalking { self.interrupt() } else { self.toggleVoice() }
        }
        pet.onCall = { [weak self] in self?.blinkyCalled() }
        pet.onHush = { [weak self] in
            self?.speaker.stop()
            self?.timers.silence()
        }
        pet.onType = { [weak self] in self?.startTyping() }
        pet.mayTakeKeyboard = { [weak self] since in
            // A password or code the user has to enter belongs in the app that asked for it.
            guard let self, !self.agent.isWaitingForUser, !IsSecureEventInputEnabled() else { return false }
            return self.activity.lastInputElsewhere < since
        }
        pet.onSubmit = { [weak self] in self?.submitToAgent($0, source: .typed) }
        pet.onStop = { [weak self] in self?.stopTask() }
        pet.onNewConversation = { [weak self] in self?.newConversation() }
        pet.onSettings = { [weak self] in self?.settingsWindow.show() }
        pet.onLeave = { [weak self] in
            self?.speaker.stop()
            self?.dropVoice()
        }
        pet.onWidget = { [widgets] in await widgets.perform($0, on: $1) }
        timers.onRing = { [weak self] timer in
            guard let self else { return }
            self.pet.showCard(.timers(.init([timer])), in: self.settings.speaksGeorgian ? .georgian : .users)
        }
        timers.resume()
        uiFanout.onGoodbye = { [weak self] in self?.sayGoodbye() }
        uiFanout.onQuestion = { [weak self] in self?.questionBegins() }
        uiFanout.onAnswered = { [weak self] in self?.questionEnded() }
        pet.waitBehindNotch()
        wireSpeaker()
        wireExplanations()
        wireSelfControl()
    }

    /// He knows how he is set up, and can change some of it.
    private func wireSelfControl() {
        agent.describeSelf = { [myself] in myself.description }
        agent.describeUser = { [keeper] in keeper.profile }
        agent.onTaskEnded = { [keeper] in keeper.taskEnded($0) }
        keeper.isBusy = { [weak self] in self?.agent.phase.isBusy ?? true }
        keeper.learnName()
        keeper.watchApps()
        myself.requestWords = { [weak self] in self?.agent.requestWords ?? "" }
        myself.onForgetEverything = { [weak self] in self?.agent.forgetConversation() }
        myself.onOpenSettings = { [weak self] page in self?.settingsWindow.show(page) }
        myself.onVoiceChanged = { [weak self] in
            guard let self else { return }
            self.speaker.stop()
            _ = self.speaker.speak(self.settings.speaksGeorgian ? "ახლა ასე ვლაპარაკობ." : "This is how I sound now.")
        }
    }

    /// Explanations on the screen: he looks where he points, and each step waits until he has read out the one before.
    private func wireExplanations() {
        overlay.onFocus = { [weak self] in self?.pet.look(at: $0) }
        overlay.onUserActed = { [weak self] in
            guard let self else { return }
            // They are doing it already, or the page has moved: what he points at may be gone.
            self.speaker.stop()
            self.overlay.endExplanation()
            if self.settings.pauseOnUserInput, self.agent.userTookOver() { self.activity.takeOver() }
        }
        executor.narrate = { [weak self] words in
            let started = ContinuousClock.now
            // 25 s: a voice that got stuck must not hold up the rest.
            while self?.speaker.isBusy == true, ContinuousClock.now - started < .seconds(25) { try await Task.sleep(for: .milliseconds(80)) }
            // Heard in full, it needs no more than a breath. Not heard (muted, or no voice), it has to be read.
            let heard = (ContinuousClock.now - started) / .seconds(1)
            let reading = ExplanationLayout.readingTime(words)
            try await Task.sleep(for: .seconds(max(0.45, reading * 0.75 - heard)))
        }
    }

    /// Blinky's own voice: his mouth moves with it, and the microphone ignores it. Only a question can be answered
    /// while he still says it.
    private func wireSpeaker() {
        pet.followVoice { [weak self] in self?.speaker.level }
        speaker.mayTalk = { [weak self] in self?.hasUnsentWords != true }
        speaker.onProblem = { [weak self] in self?.pet.noteSilence($0) }
        speaker.onTalking = { [weak self] talking in
            guard let self else { return }
            self.pet.setTalking(talking)
            self.updateDucking()
            self.onboarding?.model.setTalking(talking)
            self.wake.isHeld = talking
            self.micReleaseTask?.cancel()
            if talking {
                if self.speech.hearsHimself { self.speech.dropWords() }
                self.speech.isHeld = true
            }
            self.micReleaseTask = Task { [weak self] in
                // The last of his words is still in the room, and on its way through the microphone.
                try? await Task.sleep(for: .milliseconds(300))
                if talking { await self?.hearAnswerOverHim() } else { await self?.releaseMicrophone() }
            }
        }
        answers.isHearingSpeech = { [weak self] in self?.speech.isHearingSpeech ?? false }
        answers.onSign = { [weak self] in self?.speaker.stop() }
        answers.onAnswer = { [weak self] in self?.answerEarly($0) }
    }

    private func answerEarly(_ isYes: Bool) {
        guard pet.question != nil, !speech.isDelivering else { return } // Already answered, or about to be.
        Trace.note("a yes or no, before the end of the sentence")
        speech.dropWords()
        pet.userAnswered(isYes)
    }

    /// He reads out a question: opens the microphone for the answer, once it is on and earlier words are dealt with.
    private func hearAnswerOverHim() async {
        while !Task.isCancelled, speaker.isTalking {
            if let question = pet.question, speaker.isSaying(question), speech.isListening, !hasUnsentWords, !speech.isDelivering {
                answers.reset()
                speech.hearAnswerOverHim()
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// He is silent: what is heard from now on is the user's.
    private func releaseMicrophone() async {
        if speech.hearsHimself {
            // The user began to answer at his last word.
            // shortcut: a longer request that begins there is lost and has to be repeated, cancel the echo when that happens.
            let end = ContinuousClock.now + .seconds(2)
            var isAnswering = answers.isWaiting || speech.isHearingSpeech
            while !Task.isCancelled, speech.hearsHimself, isAnswering, ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(50))
                isAnswering = answers.isWaiting || speech.heardVoice(within: 0.7)
            }
        }
        guard !Task.isCancelled else { return }
        let wasAsking = speech.hearsHimself ? pet.question : nil
        let heard = speech.hearsHimself ? speech.dropWords() : nil
        speech.isHeld = false
        // The words of an answer just before his last one may arrive only now.
        guard let wasAsking, let text = await heard?.value, !Task.isCancelled, pet.question == wasAsking, !hasUnsentWords, !speech.isHearingSpeech,
              let answer = SpokenAnswer.over(text, question: wasAsking) else { return }
        answerEarly(answer == .yes)
    }

    /// He stops talking and listens.
    private func interrupt() {
        stopExplaining()
        speaker.stop()
        startListening()
    }

    /// Interrupted in the middle of an explanation: no next step.
    private func stopExplaining() {
        if overlay.isExplaining, agent.phase.isBusy { stopTask() }
    }

    /// The global shortcut: brings Blinky out and listens, interrupts him, or stops listening.
    private func shortcutPressed() {
        switch PetShortcut.action(isListening: speech.isListening || isStartingVoice, petIsVisible: pet.isVisible,
                                  isTalking: speaker.isTalking) {
        case .listen: blinkyCalled()
        case .interrupt:
            stopExplaining()
            speaker.stop()
            blinkyCalled()
        case .stopListening: finishVoice()
        }
    }

    /// He comes out and listens. Someone who said they'd rather type gets the field instead of a question about the microphone.
    private func blinkyCalled() {
        if settings.prefersTyping, permissions.state(.microphone) != .granted { startTyping() } else { startVoiceMode() }
    }

    private func startVoiceMode() {
        pet.appear()
        agent.prewarm()
        session.warmUp()
        refreshSetupHintIfStale()
        startListening()
    }

    /// At launch Blinky waves hello without listening, and the first time says how to call him.
    private func greet() {
        pet.appear(greeting: true)
        let key = "petIntroduced"
        guard hotKey != nil, !showsSetupHint, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        pet.showHint("Press \(settings.hotKey.displayName) and talk to me. Right-click me to type or change settings.")
    }

    /// The user types to Blinky, in the island. Typing takes over from listening.
    private func startTyping() {
        speaker.isSilent = true
        dropVoice()
        pet.startTyping()
        agent.prewarm()
        session.warmUp()
        refreshSetupHintIfStale()
    }

    /// Every stop (Blinky's Stop button, Esc twice anywhere, the menus' Stop Task) goes through here.
    private func stopTask() {
        speaker.stop()
        pet.noteStopRequested()
        agent.stop()
    }

    private func newConversation() {
        speaker.stop()
        pet.noteStopRequested()
        agent.newConversation()
        pet.clearMessages()
        overlay.clearAnnotations()
        overlay.hideAgentCursor()
    }

    private func showOnboarding() {
        if let onboarding { return onboarding.show() }
        var links = OnboardingLinks()
        links.makeListener = { [settings] in SpeechListener(settings: settings, voiceModel: .shared) }
        links.sayHello = { [speaker, settings] in _ = await speaker?.sayHello(inGeorgian: settings.speaksGeorgian) }
        links.voiceLevel = { [speaker] in speaker?.level }
        links.hush = { [speaker] in speaker?.stop() }
        let model = OnboardingModel(settings: settings, keys: apiKeys, claudeStatus: { [settings] in await ClaudeCLI.status(override: settings.claudePath) },
                                    permissions: permissions, links: links)
        // One microphone at a time.
        model.onListening = { [weak self] isOn in
            if isOn { self?.dropVoice() }
            self?.updateWakeListening()
        }
        model.onReady = { [weak self] in
            guard let self else { return }
            self.useWhatWasAllowed()
            // The window says how to call him.
            UserDefaults.standard.set(true, forKey: "petIntroduced")
            self.pet.staysOut = true
            self.pet.appear(greeting: true)
        }
        let controller = OnboardingWindowController(model: model)
        controller.onClose = { [weak self, weak model] in
            guard let self else { return }
            self.onboarding = nil
            self.isOnFirstRequest = false
            self.pet.staysOut = false
            self.updateWakeListening()
            if model?.isAtLastStep != true { self.useWhatWasAllowed() }
        }
        onboarding = controller
        controller.show()
    }

    /// Screen Recording may have just been granted: restart capture. Claude may have just been installed.
    private func useWhatWasAllowed() {
        perception.stop()
        perception.start()
        locateClaudeInBackground()
        Task { await refreshClaudeStatus() }
    }

    private func refreshClaudeStatus() async {
        if let preset = settings.apiPreset {
            if let problem = settings.apiSetupProblem(keys: apiKeys) {
                setSetupHint(problem.replacingOccurrences(of: "in Blinky Settings.",
                                                                with: "in Blinky Settings (menu bar icon → Settings)."))
                return
            }
            setSetupHint(nil)
            if preset.backend == .openCode {
                let model = settings.model
                if await OpenCodeCLI.resolve() == nil, settings.model == model {
                    setSetupHint("OpenCode isn't installed. Get it from opencode.ai, or pick another provider in Blinky Settings.")
                } else if settings.model == model {
                    session.warmUp() // Start OpenCode now: its first launch takes a moment.
                }
                return
            }
            if preset.isLocal { await checkLocalServer(preset) }
            return
        }
        let model = settings.model
        let status = await ClaudeCLI.status(override: settings.claudePath)
        // The lookup can take seconds; a provider picked meanwhile has its own hint.
        guard settings.model == model else { return }
        if !status.isInstalled {
            setSetupHint("Claude Code isn't installed. Install it from claude.com/claude-code, then run claude in Terminal once to sign in.")
        } else if !status.loggedIn {
            setSetupHint("Claude Code isn't signed in. Run claude in Terminal once and sign in there.")
        } else {
            setSetupHint(nil)
        }
    }

    private func setSetupHint(_ hint: String?) {
        showsSetupHint = hint != nil
        pet.setSetupHint(hint)
    }

    /// While a setup hint is shown, re-checks it (at most every few seconds) when Blinky is called or a task
    /// ends, so a hint like "Ollama isn't reachable" goes away once the server runs, without waiting for a
    /// settings change.
    private func refreshSetupHintIfStale() {
        guard showsSetupHint else { return }
        let now = ContinuousClock.now
        if let last = lastHintRefresh, last.duration(to: now) < .seconds(5) { return }
        lastHintRefresh = now
        Task { await refreshClaudeStatus() }
    }

    // MARK: API models

    /// Configuration for the selected API model (any provider preset, with the user's base URL and
    /// screenshot choice), or nil when a Claude Code model is selected. The key comes from the Keychain
    /// (cached in memory).
    private func apiModelConfig() -> HTTPModelConfig? {
        settings.selectedAPIConfig(keys: apiKeys)
    }

    /// The HTTP backend's configuration. A new conversation (the router starting or restarting the backend)
    /// takes the selected model. Turns of a running task keep the provider and model the conversation
    /// started with, even if another one was picked meanwhile: AgentController switches backends only
    /// between tasks, and the history (screenshots included) belongs to the old model. Only the key is
    /// read again, so a replaced key still applies.
    private func httpSessionConfig() -> HTTPModelConfig? {
        let current = apiModelConfig()
        let currentPresetID = settings.apiPreset?.id
        if !session.isLaunchingAPI, agent.phase.isBusy, let launched = launchedAPI,
           currentPresetID != launched.presetID || current?.model != launched.config.model
            || current?.baseURL != launched.config.baseURL {
            var pinned = launched.config
            pinned.apiKey = apiKeys.key(for: launched.presetID)
            return pinned
        }
        launchedAPI = current.flatMap { config in currentPresetID.map { ($0, config) } }
        return current
    }

    /// A local server (Ollama, LM Studio) that isn't running gets a hint now rather than an error on the
    /// first task. Only asks this Mac (or the user's own server); the hint is dropped if the model changed.
    private func checkLocalServer(_ preset: ModelPreset) async {
        guard let config = apiModelConfig() else { return }
        let model = settings.model
        do {
            _ = try await HTTPModelSession.listModels(config)
        } catch {
            guard settings.model == model else { return }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            setSetupHint("\(preset.title) isn't reachable: \(message)")
        }
    }

    // MARK: Claude binary

    /// The session's launch configuration. Never blocks: it uses the path override or the binary
    /// already found. Otherwise it starts a background lookup and returns nil; the lookup pre-warms
    /// the agent once it finds Claude Code.
    /// A short session for learning, with the provider Blinky thinks with: nobody else gets to read what was said.
    private func quietSession(_ system: String) -> ClaudeSessioning? {
        if settings.apiPreset != nil {
            guard var config = apiModelConfig() else { return nil }
            config.systemPrompt = system
            config.exampleUser = ""
            config.exampleReply = ""
            return makeAPISession(config)
        }
        guard var config = claudeLaunchConfig() else { return nil }
        config.systemPrompt = system
        config.model = "sonnet"
        config.effort = "low"
        return ClaudeSession(configProvider: { config }, prewarmStandby: false)
    }

    private func claudeLaunchConfig() -> ClaudeLaunchConfig? {
        var agentSettings = settings.agentSettings
        guard let path = knownClaudePath(override: agentSettings.claudePath) else {
            locateClaudeInBackground()
            return nil
        }
        // An executable override makes ClaudeCLI skip auto-detection.
        agentSettings.claudePath = path
        return ClaudeCLI.makeLaunchConfig(settings: agentSettings)
    }

    /// The override when it names an executable file, else the detected binary (only `stat` calls).
    private func knownClaudePath(override: String) -> String? {
        let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let path = (trimmed as NSString).expandingTildeInPath
            if Self.isExecutableFile(path) { return path }
        }
        guard let detected = detectedClaudePath else { return nil }
        if Self.isExecutableFile(detected) { return detected }
        detectedClaudePath = nil // Moved or uninstalled: look again.
        return nil
    }

    private static func isExecutableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// Auto-detects Claude Code off the main thread (one lookup at a time), then pre-warms the agent.
    private func locateClaudeInBackground() {
        guard claudeLookup == nil else { return }
        claudeLookup = Task { [weak self] in
            let path = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: ClaudeCLI.locate(override: ""))
                }
            }
            guard let self else { return }
            self.claudeLookup = nil
            self.detectedClaudePath = path
            if path != nil { self.agent.prewarm() }
        }
    }

    /// Sends an instruction to the agent. If Claude Code is still being located (just after launch)
    /// and is needed to start, waits for that first so the task doesn't fail with "not found".
    private func submitToAgent(_ text: String, source: InputSource, early: EarlyOpenings? = nil) {
        speaker.stop()
        playCheck?.cancel()
        lastRequestWasSpoken = source == .voice
        speaker.isSilent = source == .typed
        if runMusicCommand(text) { return }
        // "Never mind" while he works is about the work.
        let isStop = agent.phase.isBusy && SpokenCorrection.isOnlyStop(text)
        if early == nil, !isStop, !pet.isAsking, let farewell = Farewell.of(text) {
            log.info("The user said \(farewell == .goodbye ? "goodbye" : "thanks", privacy: .public)")
            if farewell == .goodbye { sayGoodbye() } else { pet.wasThanked() }
            return
        }
        guard settings.apiPreset == nil, let lookup = claudeLookup, !session.isRunning,
              knownClaudePath(override: settings.claudePath) == nil
        else {
            agent.submit(text, source: source, early: early)
            return
        }
        Task { [weak self] in
            await lookup.value
            self?.agent.submit(text, source: source, early: early)
        }
    }

    /// Blinky is about to ask something. Someone who talks to him answers by talking, so he listens even when the
    /// microphone was off, and turns it off again afterwards.
    private func questionBegins() {
        answers.reset()
        wordsAreOlderThanQuestion = hasUnsentWords || speech.isDelivering
        if speech.isListening { soundGuard.called(now: ProcessInfo.processInfo.systemUptime) } // The answer counts, music or not.
        guard lastRequestWasSpoken, !speaker.isSilent, !isAway, !speech.isListening, !isStartingVoice else { return }
        let goesOn = restsForSound
        startListening()
        listensForAnswer = !goesOn
    }

    private func questionEnded() {
        answers.reset()
        guard listensForAnswer else { return }
        dropVoice()
    }

    /// The user needs nothing more: the microphone goes off and Blinky leaves. What he is doing gets finished first.
    private func sayGoodbye() {
        speaker.stop()
        dropVoice()
        pet.sayGoodbye()
    }

    // MARK: Agent state

    private func agentPhaseChanged(_ phase: AgentPhase) {
        activity.agentActive = phase.isBusy
        statusItem?.setBusy(phase.isBusy)
        switch phase {
        case .idle:
            overlay.hideAgentCursor()
            overlay.finishExplanation()
            scheduleAnnotationFadeIfNeeded()
            refreshSetupHintIfStale()
            if isOnFirstRequest { onboarding?.close() }
        case .error:
            overlay.hideAgentCursor()
            overlay.endExplanation()
            Task { await refreshClaudeStatus() }
        default:
            annotationFadeTask?.cancel()
        }
    }

    private func taskStarted() {
        isOnFirstRequest = onboarding?.model.isAtLastStep == true
        annotationFadeTask?.cancel()
        overlay.clearAnnotations()
    }

    /// With "keep drawings" off, drawings fade a few seconds after the task ends.
    private func scheduleAnnotationFadeIfNeeded() {
        annotationFadeTask?.cancel()
        // Drawings can stay, but nobody wants a dark screen until they click: explanations always end.
        let steps = overlay.explanationSteps, keeps = settings.keepAnnotations
        guard steps > 0 || !keeps else { return }
        annotationFadeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(steps > 0 ? ExplanationLayout.lingering(steps: steps) : 8))
            guard !Task.isCancelled else { return }
            if keeps { self?.overlay.endExplanation() } else { self?.overlay.clearAnnotations() }
        }
    }

    // MARK: Voice

    /// How many words the record of what happened has noted for the sentence being spoken.
    private var wordsTraced = 0

    private func wireSpeech() {
        earlyOpener = EarlyOpener { [launcher, log] app in
            let opened = await launcher.openEarly(app)
            log.info("Opened while the user talks: \(opened ? "yes" : "failed", privacy: .public)")
            Trace.note(opened ? "opened an app without the AI" : "could not open an app without the AI")
            return opened
        }
        // A running task's clicks would land in the app that opens.
        earlyOpener.mayOpen = { [weak self] in
            guard let self else { return false }
            return self.settings.opensWhileTalking && !self.agent.phase.isBusy
        }
        earlyOpener.earlierWordsArePending = { [weak self] in self?.speech.isDelivering ?? false }
        speech.onPartial = { [weak self] text in
            guard let self else { return }
            if self.soundGuard.ignoresWords, !text.isEmpty { return }
            if !self.wordsAreOlderThanQuestion {
                self.answers.hear(text, to: self.pet.question, overHisVoice: self.speech.hearsHimself)
            }
            if self.speech.hearsHimself { return }
            self.hasUnsentWords = !text.isEmpty
            if text.isEmpty, !self.speech.isDelivering { self.wordsAreOlderThanQuestion = false }
            self.pet.setHearing(!text.isEmpty)
            if text.isEmpty, self.speech.isListening, !self.speech.isDelivering {
                self.forgetSpeech() // Dropped: no utterance will come.
                return
            }
            let heard = Trace.wordCount(text)
            if heard != self.wordsTraced {
                self.wordsTraced = heard
                if heard > 0 { Trace.note("heard \(heard) word\(heard == 1 ? "" : "s")") }
            }
            self.earlyOpener.hear(text)
            // Until the last utterance has arrived, these words are about what comes after it.
            guard !self.speech.isDelivering else { return }
            self.agent.hear(text)
            self.pacer.hear(text)
        }
        speech.onUtterance = { [weak self] text in
            guard let self else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !self.soundGuard.ignoresWords else { return }
            self.soundGuard.heardRequest(now: ProcessInfo.processInfo.systemUptime)
            self.wordsTraced = 0
            Trace.note("the sentence is over (\(Trace.wordCount(trimmed)) words)")
            self.pet.settle()
            self.pacer.reset()
            let isOlder = self.wordsAreOlderThanQuestion
            self.wordsAreOlderThanQuestion = false
            if let question = self.pet.question, let answer = SpokenAnswer.of(trimmed, to: question) {
                self.earlyOpener.forget()
                if !isOlder, answer != .nothing { self.pet.userAnswered(answer == .yes) }
                return
            }
            if self.agent.phase.isBusy, SpokenCorrection.isOnlyStop(trimmed) {
                self.pet.noteStopRequested()
            }
            self.submitToAgent(trimmed, source: .voice, early: self.earlyOpener.finish(trimmed))
        }
        pacer.onStep = { [weak self] words in
            // Just after launch Claude Code may not have been found yet.
            guard let self, self.settings.worksWhileTalking, self.claudeLookup == nil, !self.speech.isDelivering,
                  self.musicCommand(words) == nil else {
                Trace.note("something to start on, but not passed to the AI")
                return
            }
            Trace.note("something to start on (\(Trace.wordCount(words)) words)\(self.agent.phase.isBusy && !self.agent.isStillTalking ? ", but he is busy with an earlier request" : "")")
            self.agent.hear(words, hasNewStep: true, early: self.earlyOpener.soFar)
        }
        agent.earlyDictation = { [weak self] words in
            guard let self, self.settings.worksWhileTalking,
                  let start = SpokenDictation.start(in: words, names: self.earlyOpener.names),
                  let app = TextFocus.app(named: start.app.target) else { return nil }
            return (start.lead, app)
        }
        pacer.isFollowed = { [weak self] in self?.agent.waitsForMoreWords ?? false }
        pacer.isDictated = { [weak self] in self?.agent.isDictating ?? false }
        pacer.isCommand = { [weak self] in self?.agent.isEarlyCommand($0) ?? false }
        pacer.onCommand = { [weak self] words in
            guard let self, !self.speech.isDelivering else { return }
            self.agent.doEarly(words)
        }
        pacer.isHearingSpeech = { [weak self] in self?.speech.isHearingSpeech ?? false }
        pacer.onQuiet = { [weak self] words in
            guard let self, self.settings.thinksAhead, self.claudeLookup == nil, self.musicCommand(words) == nil, !self.speech.isDelivering, Farewell.of(words) == nil,
                  !(self.settings.opensWhileTalking && self.earlyOpener.takesCare(of: words)) else { return }
            Trace.note("you went quiet")
            self.agent.thinkAhead(words, early: self.earlyOpener.soFar)
        }
        pacer.onCorrection = { [weak self] isAtStart in
            guard let self, !self.speech.isDelivering else { return }
            self.agent.userCorrects(isAtStart: isAtStart)
        }
        speech.onLevel = { [weak self] level in
            self?.pet.setVoiceLevel(level)
        }
        speech.onError = { [weak self] message in
            self?.voiceFailed(message)
        }
    }

    /// Someone who uses voice (the microphone is allowed) gets the on-device model downloaded, compiled
    /// and warmed up in the background now, so their first sentence doesn't wait for it. Never blocks.
    private func prepareVoiceModelIfVoiceIsUsed() {
        guard settings.voiceModelLanguage != nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        VoiceModelStore.shared.prepare()
    }

    // MARK: "Hey Blinky"

    private func wireWakePhrase() {
        wake.onWake = { [weak self] in
            guard let self else { return }
            self.startVoiceMode()
            self.updateWakeListening()
        }
        wake.onFailure = { [weak self] message in
            guard let self else { return }
            guard !self.restsForSound else { return } // The shortcut still works.
            self.settings.wakesByVoice = false
            self.pet.showVoiceProblem("I can't listen for “Hey Blinky”: \(message)")
        }
        settings.$wakesByVoice
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateWakeListening() } }
            .store(in: &cancellables)

        // An open microphone also keeps the Mac from going to sleep.
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let away: [(NotificationCenter, Notification.Name, Bool)] = [
            (workspace, NSWorkspace.screensDidSleepNotification, true), (workspace, NSWorkspace.screensDidWakeNotification, false),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, true), (workspace, NSWorkspace.sessionDidBecomeActiveNotification, false),
            (distributed, Notification.Name("com.apple.screenIsLocked"), true), (distributed, Notification.Name("com.apple.screenIsUnlocked"), false),
        ]
        for (center, name, value) in away {
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.isAway = value } }
                .store(in: &cancellables)
        }
    }

    // MARK: Music and videos

    /// Looks out for other apps' sound while a microphone is on or Blinky works.
    private func wireSound() {
        ducker.recover()
        MediaKeys.willPress = { [weak self] key in
            guard let self else { return }
            if key == .playPause { self.pausedAt = self.isMusicOn ? ProcessInfo.processInfo.systemUptime : nil }
            self.soundGuard.pressedMediaKey()
            self.ducker.set(false)
        }
        soundWatch = Task { [weak self] in
            var idle = 0
            while !Task.isCancelled {
                guard let self else { return }
                let isListening = self.speech.isListening || self.isStartingVoice
                let isNeeded = isListening || self.restsForSound || self.wake.isRunning || self.agent.phase.isBusy
                if isNeeded {
                    // Off the main thread: the sound system can take its time.
                    let (sources, music) = await Task.detached {
                        let sources = OtherSound.sources()
                        guard !sources.isEmpty, !OtherSound.usesHeadphones() else { return (sources, Set<pid_t>()) }
                        return (sources, OtherSound.entertainment(among: sources))
                    }.value
                    self.soundChecked(sources: sources, music: music)
                } else {
                    // Now and then, to know what "play" goes on with.
                    idle += 1
                    if idle.isMultiple(of: 5) { self.noteSound(await Task.detached { OtherSound.sources() }.value) }
                }
                try? await Task.sleep(for: .milliseconds(isListening || self.restsForSound || self.agent.phase.isBusy ? 250 : 1000))
            }
        }
    }

    private func noteSound(_ sources: Set<pid_t>) {
        let playing = sources.subtracting(soundGuard.inaudible)
        let now = ProcessInfo.processInfo.systemUptime
        isSoundPlaying = !playing.isEmpty
        if playing.isEmpty { pausedAt = nil }
        soundSince = soundSince.filter { playing.contains($0.key) }
        for app in playing where soundSince[app] == nil { soundSince[app] = now }
        if let long = soundSince.first(where: { now - $0.value >= 4 }) { player = long.key }
    }

    /// A browser keeps its sound on for a while after a pause: the play key would start it again.
    private var isMusicOn: Bool {
        isSoundPlaying && !(pausedAt.map { ProcessInfo.processInfo.systemUptime - $0 < 15 } ?? false)
    }

    /// Something played, and its app hasn't been closed.
    private var hasPlayer: Bool { player.map { kill($0, 0) == 0 } ?? false }

    /// - Parameters:
    ///   - sources: Every app that makes a sound.
    ///   - music: Those whose songs or films the microphone hears.
    private func soundChecked(sources: Set<pid_t>, music: Set<pid_t>) {
        let change = soundGuard.update(.init(now: ProcessInfo.processInfo.systemUptime, sources: music, isListening: speech.isListening, isResting: restsForSound,
                                             isSpeaking: hasUnsentWords || speech.isDelivering || (pet.isAsking && speech.isListening),
                                             isBlinkyTalking: speaker.isTalking, quietFor: wake.quietFor))
        noteSound(sources)
        wake.isInMusic = soundGuard.hasSound
        if !soundGuard.hasSound { hasExplainedRest = false }
        switch change {
        case .rest: restForSound(music)
        case .resume where !speaker.isTalking && !isAway && !isStartingVoice && onboarding?.model.isMicOn != true: startListening(isCalled: false)
        default: break
        }
        updateDucking()
        if restsForSound, !hasExplainedRest, !agent.phase.isBusy, pet.isFreeForHint {
            hasExplainedRest = true
            let key = settings.hotKey.displayName
            let calls = WakeListener.isSupported
            pet.showHint(settings.speaksGeorgian
                ? (calls ? "სანამ მუსიკა უკრავს, დამიძახე „Hey Blinky“." : "სანამ მუსიკა უკრავს, დააჭირე \(key)-ს.")
                : (calls ? "While there's music, say “Hey Blinky” first." : "While there's music, press \(key) to talk to me."))
        }
    }

    /// The song would be taken for requests: only "Hey Blinky" and the shortcut reach him until it is over.
    private func restForSound(_ music: Set<pid_t>) {
        guard speech.isListening else { return }
        restsForSound = true
        log.info("Stopped listening: sound from \(OtherSound.names(music), privacy: .public)")
        speech.stop()
        forgetSpeech()
        showListening(false)
    }

    /// Music is turned down while he listens, and not while he talks himself.
    private func updateDucking() {
        ducker.set(soundGuard.wantsQuiet && speech.isListening && !speaker.isTalking)
    }

    private func musicCommand(_ words: String) -> MusicCommand? {
        guard settings.instantCommands else { return nil }
        return MusicCommand.of(words, isPlaying: isMusicOn, wasPlaying: hasPlayer, isBusy: agent.phase.isBusy || pet.isAsking)
    }

    /// "Pause the music" needs no AI, and doesn't disturb what he is doing.
    private func runMusicCommand(_ words: String) -> Bool {
        noteSound(OtherSound.sources()) // With the microphone off nobody has looked lately.
        guard let command = musicCommand(words) else { return false }
        let isPlay = command.key == .playPause && !isMusicOn
        forgetSpeech()
        for _ in 0..<command.times { MediaKeys.press(command.key) }
        pet.didIt()
        playCheck?.cancel()
        guard isPlay else { return true }
        // The tab with the music was closed: then the AI finds another way.
        playCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, !self.agent.phase.isBusy, OtherSound.sources().isEmpty else { return }
            self.player = nil
            self.agent.submit(words, source: self.lastRequestWasSpoken ? .voice : .typed)
        }
        return true
    }

    /// Listens for "Hey Blinky" exactly while Blinky isn't listening already. One microphone user at a time.
    private func updateWakeListening() {
        if settings.wakesByVoice || restsForSound, !isAway, onboarding?.model.isMicOn != true, !speech.isListening, !isStartingVoice {
            wake.start()
        } else {
            wake.stop()
        }
    }

    private func toggleVoice() {
        if speech.isListening || isStartingVoice { finishVoice() } else { startListening() }
    }

    /// - Parameter isCalled: The user wants to say something now, so what is heard is theirs even over music.
    private func startListening(isCalled: Bool = true) {
        if isCalled { soundGuard.called(now: ProcessInfo.processInfo.systemUptime) }
        guard !speech.isListening, !isStartingVoice else { return }
        restsForSound = false
        speaker.isSilent = false
        onboarding?.model.blinkyWasCalled()
        pet.endTyping()
        speaker.stop()
        isStartingVoice = true
        voiceAttempt += 1
        let attempt = voiceAttempt
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.speech.start()
                guard attempt == self.voiceAttempt else { return }
                self.isStartingVoice = false
                guard self.speech.isListening else { return }
                self.showListening(true)
                self.learnAppNames()
                self.agent.prewarm()
                self.session.warmUp() // The session may already be running: still open the API connection.
            } catch {
                guard attempt == self.voiceAttempt else { return }
                self.voiceFailed(error.localizedDescription)
            }
        }
    }

    /// The apps that can be opened by name, as of now.
    private func learnAppNames() {
        Task { [weak self] in
            guard let self else { return }
            let names = SpokenNames(apps: await self.launcher.appNames())
            self.earlyOpener.names = names
            self.pacer.names = names
        }
    }

    /// What was being said won't be finished.
    private func forgetSpeech() {
        earlyOpener.forget()
        pacer.reset()
        if agent.isStillTalking { pet.noteStopRequested() } // Nothing to celebrate.
        agent.speechWasDropped()
    }

    /// Turns the microphone off, first sending what was heard but not yet committed (the user may stop
    /// right after speaking). With nothing to send and nothing to do, Blinky leaves.
    private func finishVoice() {
        restsForSound = false
        let sendsWords = hasUnsentWords
        speech.stopAndCommit()
        showListening(false)
        if sendsWords {
            pet.settle()
        } else if !agent.phase.isBusy {
            pet.leave()
        }
    }

    /// Turns the microphone off and forgets what wasn't sent.
    private func dropVoice() {
        if restsForSound {
            restsForSound = false
            updateWakeListening()
        }
        guard speech.isListening || isStartingVoice else { return }
        speech.stop()
        forgetSpeech()
        showListening(false)
    }

    private func showListening(_ listening: Bool) {
        pet.setListening(listening)
        updateWakeListening()
        updateDucking()
        guard !listening else { return }
        listensForAnswer = false
        voiceAttempt += 1
        isStartingVoice = false
        hasUnsentWords = false
    }

    /// The microphone or the recognizer failed: say so where the user is.
    private func voiceFailed(_ message: String) {
        forgetSpeech()
        showListening(false)
        pet.showVoiceProblem(message)
    }

    // MARK: User activity

    private func wireActivityMonitor() {
        activity = UserActivityMonitor()
        activity.onUserTakeover = { [weak self] in
            // While he explains, the pointer may follow along; a click is another matter (`onUserActed`).
            guard let self, self.settings.pauseOnUserInput, !self.overlay.isExplaining else { return false }
            return self.agent.userTookOver()
        }
        activity.onUserIdle = { [weak self] in
            guard let self, self.agent.phase == .paused else { return }
            self.agent.userResumed()
        }
        activity.onDoubleEscape = { [weak self] in
            guard let self else { return }
            if self.agent.phase.isBusy { self.stopTask() } else { self.speaker.stop() }
            self.overlay.endExplanation()
        }
        activity.start()
    }

    // MARK: Hotkey & settings

    private func updateShortcutsInMenu() {
        statusItem?.updateShortcuts(talk: settings.hotKey.displayName, type: settings.typingKey == .off ? "" : settings.typingKey.displayName)
    }

    private func registerHotKey() {
        hotKey?.unregister()
        hotKey = GlobalHotKey(preset: settings.hotKey) { [weak self] in self?.shortcutPressed() }
        if hotKey == nil {
            log.error("Could not register global shortcut \(self.settings.hotKey.displayName, privacy: .public)")
            pet.showProblem("The shortcut \(settings.hotKey.displayName) is used by another app. Pick another one in Settings.")
        }
    }

    /// - Parameter isChosen: The user has just picked it, so they need to know when it can't be had.
    private func registerTypingKey(isChosen: Bool = false) {
        typingKey?.unregister()
        typingKey = nil
        guard let keys = settings.typingKey.keys else { return }
        typingKey = GlobalHotKey(keyCode: keys.code, modifiers: keys.modifiers) { [weak self] in self?.pet.toggleTyping() }
        guard typingKey == nil else { return }
        log.error("Could not register the shortcut for typing \(self.settings.typingKey.displayName, privacy: .public)")
        if isChosen { pet.showProblem("The shortcut \(settings.typingKey.displayName) is used by another app. Pick another one in Settings.") }
    }

    private func observeSettings() {
        // Anything that changes how the Claude process is launched restarts it (between tasks).
        // API models read their configuration (base URL, screenshots) at the start of every turn; a provider
        // or model switch restarts the session so the next task uses the new backend.
        Publishers.MergeMany(
            settings.$model.map { _ in () }.eraseToAnyPublisher(),
            settings.$effort.map { _ in () }.eraseToAnyPublisher(),
            settings.$customInstructions.map { _ in () }.eraseToAnyPublisher(),
            settings.$speakReplies.map { _ in () }.eraseToAnyPublisher(),
            settings.$claudePath.map { _ in () }.eraseToAnyPublisher(),
            settings.$providerBaseURLs.map { _ in () }.eraseToAnyPublisher(),
            settings.$providerImageModes.map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(7)
        .debounce(for: .milliseconds(600), scheduler: RunLoop.main)
        .sink { [weak self] in
            guard let self else { return }
            self.agent.settingsChanged()
            Task { await self.refreshClaudeStatus() }
        }
        .store(in: &cancellables)

        // A saved or removed API key changes the setup hint (each request reads the key itself).
        apiKeys.$revision
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async { Task { await self.refreshClaudeStatus() } }
            }
            .store(in: &cancellables)

        settings.$hotKey
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                // @Published fires before the stored value changes; register on the next tick.
                DispatchQueue.main.async {
                    self.registerHotKey()
                    self.updateShortcutsInMenu()
                }
            }
            .store(in: &cancellables)

        settings.$typingKey
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.registerTypingKey(isChosen: true)
                    self?.updateShortcutsInMenu()
                }
            }
            .store(in: &cancellables)

        // Choosing "Best" voice accuracy in Settings gets the model ready at once.
        settings.$voiceAccuracy
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                // @Published fires before the stored value changes; read it on the next tick.
                DispatchQueue.main.async {
                    guard let self, self.settings.voiceModelLanguage != nil else { return }
                    VoiceModelStore.shared.prepare()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: Debug

    /// `Blinky --window-snapshot <prefix>`: a note as it is drawn on the screen, in light and dark, then Settings and
    /// onboarding with several providers selected, to <prefix>-<state>.png, and quits. Uses a throwaway defaults domain
    /// (the user's settings are never changed) and no Keychain access, and calls nobody.
    private func runWindowSnapshots(base: String) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func save(_ name: String, _ render: (URL) -> String) {
            print(name + ": " + render(URL(fileURLWithPath: base + "-" + name + ".png")))
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        for (appearanceName, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            // A note and a circle as the overlay draws them, rendered offscreen (nothing goes on screen).
            let note = ResolvedAnnotation(kind: .note, rect: CGRect(x: 420, y: 300, width: 120, height: 36), points: [],
                                          label: "This is the Send button. Click it when you're ready, or ask me to send it for you.",
                                          color: nil)
            let circle = ResolvedAnnotation(kind: .circle, rect: CGRect(x: 420, y: 300, width: 120, height: 36), points: [],
                                            label: nil, color: nil)
            save("overlay-note-\(appearanceName)") { url in
                OverlayDrawing.debugRender([note, circle], over: appearanceName == "dark" ? .darkGray : .lightGray, to: url)
            }
        }
        NSApp.appearance = nil

        let suite = "app.blinky.snapshot"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        defaults.removePersistentDomain(forName: suite)
        let scratch = AppSettings(defaults: defaults)
        let status: () async -> ClaudeStatus = { [settings] in await ClaudeCLI.status(override: settings.claudePath) }
        let cases: [(name: String, model: String, onboarding: Bool)] = [
            ("settings", "openrouter/deepseek/deepseek-v4.1-flash", false),
            ("settings-custom", "custom-openai/", false),
            ("settings-local", "lmstudio/", false),
            ("settings-claude", "haiku", false),
            ("settings-opencode", "opencode/deepseek-v4.1-flash-free", false),
            ("onboarding", "kimi/kimi-k2.7-code-highspeed", true),
        ]
        for item in cases {
            scratch.model = item.model
            // Blinky's model menu for this state (providers with a key in the environment are listed).
            let menu = scratch.modelMenuSections(keys: apiKeys)
                .map { "\($0.title) [\($0.choices.map(\.menuTitle).joined(separator: ", "))]" }
            print("\(item.name) menu: " + menu.joined(separator: " | ") + "; pill: \(ModelChoice.named(scratch.model).name)")
            if item.onboarding {
                let window = OnboardingWindowController(model: OnboardingModel(settings: scratch, keys: apiKeys, claudeStatus: status, permissions: permissions))
                window.show()
                await pause(1.2)
                save(item.name) { window.debugSnapshot(to: $0) }
            } else {
                let window = SettingsWindowController(settings: scratch, keeper: Self.sampleKeeper(scratch), claudeStatus: status, permissions: permissions,
                                                      autosavesFrame: false)
                window.show(.model)
                await pause(1.2)
                save(item.name) { window.debugSnapshot(to: $0) }
                window.close()
            }
        }
        defaults.removePersistentDomain(forName: suite)
        exit(0)
    }

    /// Made-up knowledge for pictures of Settings, in no file.
    private static func sampleKeeper(_ settings: AppSettings) -> MemoryKeeper {
        let keeper = MemoryKeeper(settings: settings, file: nil) { _, _ in nil }
        var memory = UserMemory()
        let now = Date()
        for (kind, text) in [(UserMemory.Kind.you, "Name: Ana Example"), (.you, "Speaks Georgian, with English app names"), (.people, "Brother is Luka"),
                             (.people, "Mom is Nana; writes to her in Messenger"), (.work, "Designer at Example Studio"), (.likes, "Emails short, without greetings"),
                             (.style, "Friendly, informal, rarely uses emoji")] { memory.add(text, kind: kind, now: now) }
        memory.add("Trip to Rome", kind: .now, until: now + 12 * 24 * 60 * 60, now: now)
        memory.add("Works with Giorgi on a website", kind: .people, isSure: false, now: now)
        for (app, minutes) in [("Figma", 320.0), ("Safari", 210), ("Messenger", 90)] { memory.used(app, minutes: minutes, now: now) }
        keeper.restore(memory)
        return keeper
    }

    /// `Blinky --settings-snapshot <prefix>`: every page of Settings in light and dark, with throwaway settings.
    private func runSettingsSnapshots(base: String) async {
        let suite = "app.blinky.snapshot"
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        defaults.removePersistentDomain(forName: suite)
        let scratch = AppSettings(defaults: defaults)
        scratch.model = "sonnet"
        scratch.effort = "medium"
        scratch.voiceAccuracy = .elevenLabs
        scratch.scribeLanguage = .auto
        scratch.speakReplies = true
        let window = SettingsWindowController(settings: scratch, keeper: Self.sampleKeeper(scratch), claudeStatus: { await ClaudeCLI.status(override: "") },
                                              permissions: permissions, autosavesFrame: false)
        SettingsStyle.unfoldsAll = true
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for page in SettingsPage.allCases {
                window.show(page)
                window.debugResize(height: 900)
                try? await Task.sleep(for: .seconds(0.9))
                let url = URL(fileURLWithPath: "\(base)-\(page.rawValue)-\(name).png")
                print(page.rawValue, window.debugSnapshot(to: url))
            }
            scratch.voiceAccuracy = .appleOnly
            for page in [SettingsPage.talking, .voice] {
                window.show(page)
                try? await Task.sleep(for: .seconds(0.9))
                print(page.rawValue, window.debugSnapshot(to: URL(fileURLWithPath: "\(base)-\(page.rawValue)-apple-\(name).png")))
            }
            scratch.voiceAccuracy = .elevenLabs
        }
        defaults.removePersistentDomain(forName: suite)
        exit(0)
    }

    /// `Blinky --pet-snapshot <prefix>`: renders each of Blinky's emotions and his messages to PNGs, then plays
    /// through a task and answers a question with a click, and prints what he showed. Nothing becomes visible
    /// and nothing reaches the agent or the microphone.
    private func runPetSnapshots(base: String) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func url(_ name: String) -> URL { URL(fileURLWithPath: "\(base)-\(name).png") }
        setvbuf(stdout, nil, _IOLBF, 0)
        for emotion in BlinkyEmotion.allCases {
            let png = PetController.debugImage(of: emotion, size: 300)?.representation(using: .png, properties: [:])
            try? png?.write(to: url("emotion-\(emotion.rawValue)"))
        }
        for (name, offset) in [("left", SIMD2(-600.0, 0)), ("right", SIMD2(600, 0)), ("up", SIMD2(0, -600)), ("down-right", SIMD2(400, 400))] {
            let image = PetController.debugImage(of: .idle, size: 300, watching: offset)
            try? image?.representation(using: .png, properties: [:])?.write(to: url("watching-\(name)"))
        }
        let cheerful = PetController.debugImage(of: .delighted, size: 300, isTalking: true)
        try? cheerful?.representation(using: .png, properties: [:])?.write(to: url("talking-delighted"))
        /// The way there, not only the end: ten moments of the next half second.
        func film(_ name: String) async {
            let start = Date()
            for frame in 0..<10 {
                _ = pet.debugSnapshot(to: url("film-\(name)-\(frame)"), live: true)
                await pause(max(0, Double(frame + 1) * 0.055 + start.timeIntervalSinceNow))
            }
        }
        pet.appear()
        await film("appear")
        pet.setListening(true)
        func show(_ step: String) { print("\(step): \(pet.debugEmotion.rawValue)") }
        show("listening")
        await pause(0.8)
        print(pet.debugSnapshot(to: url("face")))
        pet.debugHover(true)
        await pause(0.8)
        for (name, label) in [("face-controls", nil), ("face-controls-language", "KA")] as [(String, String?)] {
            pet.debugLanguage(label)
            await pause(0.8)
            print(pet.debugSnapshot(to: url(name)))
        }
        pet.debugLanguage(nil)
        await pause(0.8)
        pet.onSettings = { print("settings opened") }
        // The outer of the two buttons to the left of the notch.
        pet.debugClick(at: CGPoint(x: 25, y: pet.debugSize.height - 16))
        await pause(0.2)
        pet.debugHover(false)
        pet.setHearing(true); show("hearing")
        pet.settle(); show("sent")
        pet.agentTaskStarted("open Messages"); pet.agentPhaseChanged(.thinking); show("thinking")
        pet.agentPhaseChanged(.acting); show("acting, at once")
        await pause(0.62)
        await film("work")
        await pause(1); show("acting, after the hold")
        pet.agentPhaseChanged(.thinking); show("thinking about the next step")
        print(pet.debugSnapshot(to: url("working"), live: true))
        pet.agentPhaseChanged(.confirming)
        for text in ["Send “See you at 6” to Alex in Messages?", "გავუგზავნო ალექსს „ექვსზე გნახავ“?"] {
            let question = Task { await pet.agentConfirm(text) }
            await pause(0.9)
            print(pet.debugSnapshot(to: url("question-spoken-\(text.count)")))
            let answer = SpokenAnswer.of(text.hasPrefix("Send") ? "Yes, send it." : "არა", to: pet.question ?? "")
            pet.userAnswered(answer == .yes)
            print("said \(String(describing: answer)): \(await question.value)")
        }
        pet.setListening(false)
        for name in ["continue", "cancel"] {
            let question = Task { await pet.agentConfirm("Send “See you at 6” to Alex in Messages?") }
            await pause(0.9)
            show("asking")
            print(pet.debugSnapshot(to: url("question-\(name)")))
            // Cancel sits under the words, Continue to its right.
            pet.debugClick(at: CGPoint(x: name == "continue" ? 205 : 115, y: 28))
            print("clicked \(name): \(await question.value)")
        }
        pet.agentPhaseChanged(.acting)
        pet.agentSaid("You have three meetings today. The first one is with Alex at 10:30.")
        await film("open")
        await pause(0.9)
        print(pet.debugSnapshot(to: url("reply")))
        pet.debugHover(true)
        pet.debugLanguage("KA")
        await pause(0.8)
        print(pet.debugSnapshot(to: url("reply-controls")))
        pet.debugLanguage(nil)
        pet.debugHover(false)
        await pause(0.5)
        pet.noteSilence(BlinkyVoice.problem(status: 401, body: Data(#"{"detail":{"status":"missing_permissions"}}"#.utf8)))
        await pause(0.9)
        print(pet.debugSnapshot(to: url("reply-note")))
        pet.agentSaid(String(repeating: "A long answer keeps going for a while so it has to scroll. ", count: 18))
        await pause(0.9)
        print(pet.debugSnapshot(to: url("reply-long"), live: true))
        pet.agentTaskStarted("რა ამინდია და რა მაქვს დღეს")
        pet.agentShowed(WidgetSamples.weather(.georgian), in: .georgian)
        await pause(0.9)
        print(pet.debugSnapshot(to: url("widget")))
        pet.agentShowed(WidgetSamples.agenda(.georgian), in: .georgian)
        pet.agentShowed(WidgetSamples.reminders(.georgian), in: .georgian)
        pet.agentSaid("12 გრადუსია, საღამოს იწვიმებს. დღეს ორი შეხვედრა გაქვს.")
        await pause(0.9)
        print(pet.debugSnapshot(to: url("widgets-with-words")))
        for _ in 0..<3 { pet.agentShowed(WidgetSamples.weather(.users, .week), in: .users) }
        await pause(0.9)
        print("three tall cards:", pet.debugSize, "on", NSScreen.main?.visibleFrame.height ?? 0)
        pet.onWidget = { action, _ in
            print("pressed \(action)")
            return nil
        }
        pet.showCard(WidgetSamples.timers(.users), in: .users)
        await pause(0.9)
        print(pet.debugSnapshot(to: url("widget-timer")))
        pet.debugHover(true)
        for (name, label) in [("widget-controls", nil), ("widget-controls-language", "KA")] as [(String, String?)] {
            pet.debugLanguage(label)
            await pause(0.5)
            print(pet.debugSnapshot(to: url(name)))
        }
        pet.debugLanguage(nil)
        pet.debugHover(false)
        await pause(0.5)
        pet.debugClick(at: CGPoint(x: pet.debugSize.width - 50, y: (pet.debugSize.height - 38) / 2)) // Cancel
        await pause(0.9)
        show("after the timer's Cancel, bubble \(pet.debugSize)")
        pet.debugHover(true)
        await pause(0.5)
        for (name, label) in [("controls", nil), ("controls-language", "KA")] as [(String, String?)] {
            pet.debugLanguage(label)
            await pause(0.5)
            print(pet.debugSnapshot(to: url(name)))
        }
        pet.debugLanguage(nil)
        pet.agentPhaseChanged(.idle); show("finished")
        pet.onType = { [weak self] in
            print("to typing")
            self?.pet.startTyping()
        }
        pet.onToggleVoice = { [weak self] in
            print("to voice")
            self?.pet.setListening(true)
        }
        // The button to the right of the notch: the keyboard, and the microphone while the field is open.
        for name in ["typing", "talking-again"] {
            pet.debugClick(at: CGPoint(x: pet.debugSize.width / 2 + pet.debugNotchWidth / 2 + 19, y: pet.debugSize.height - 16))
            pet.debugHover(true)
            await pause(0.9)
            print(pet.debugSnapshot(to: url(name)))
        }
        pet.setListening(false)
        pet.showVoiceProblem("Add your ElevenLabs API key in Blinky Settings to use Scribe.")
        await pause(2.4)
        show("voice problem")
        print(pet.debugSnapshot(to: url("problem")))
        exit(0)
    }

    /// `Blinky --typing-check [<prefix>]`: types in the island with made-up key presses and prints what happened. It really takes
    /// the keyboard for a few seconds; nothing reaches the agent.
    private func runTypingCheck() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        func step(_ name: String, after seconds: Double = 0.7) async {
            try? await Task.sleep(for: .seconds(seconds))
            print("\(name): \(pet.debugTyping)")
        }
        func type(_ text: String) { for character in text { pet.debugKey(String(character)) } }
        pet.onSubmit = { print("sent “\($0)”") }
        pet.onType = { [weak self] in self?.pet.startTyping() }
        pet.onToggleVoice = { [weak self] in
            print("to voice")
            self?.pet.endTyping()
        }
        pet.startTyping()
        await step("opened")
        type("hi")
        await step("typed", after: 0.2)
        pet.agentSaid("You have three meetings today.")
        await step("a reply came meanwhile")
        type("!")
        await step("typed on", after: 0.2)
        pet.debugKey("\r", code: 36)
        pet.agentTaskStarted("hi!")
        pet.agentPhaseChanged(.acting)
        await step("sent")
        pet.agentSaid("Done. Anything else?")
        pet.agentPhaseChanged(.idle)
        await step("replied: the field has the keyboard again")
        type("next one")
        pet.debugKey("\r", code: 36)
        pet.agentTaskStarted("next one")
        pet.agentPhaseChanged(.acting)
        await step("sent the next one without a click")
        pet.agentPhaseChanged(.idle)
        await step("done without a word")
        type("and this")
        pet.debugKey("\r", code: 36)
        pet.agentTaskStarted("and this")
        pet.agentPhaseChanged(.confirming)
        let typed = Task { await pet.agentConfirm("Send it?") }
        await step("asked about something typed")
        type("yes")
        pet.debugKey("\r", code: 36)
        print("“yes” answered \(await typed.value)")
        pet.agentPhaseChanged(.acting)
        await step("working on")
        pet.mayTakeKeyboard = { _ in false }
        pet.agentSaid("Sent.")
        pet.agentPhaseChanged(.idle)
        await step("done, but the user is busy elsewhere")
        pet.mayTakeKeyboard = { _ in true }
        pet.toggleTyping()
        await step("shortcut")
        pet.toggleTyping()
        await step("shortcut again")
        pet.startTyping()
        type("draft")
        pet.debugKey("d", .command)
        await step("⌘D")
        pet.startTyping()
        await step("typing again")
        pet.debugKey("\u{1B}", code: 53)
        await step("Escape", after: 0.2)
        let first = Task { await pet.agentConfirm("Send it?") }
        await step("asked")
        pet.debugKey("\r", code: 36)
        print("Return answered \(await first.value)")
        await step("approved")
        pet.startTyping()
        let second = Task { await pet.agentConfirm("Send it?") }
        await step("asked again")
        type("no, wait")
        pet.debugKey("\r", code: 36)
        print("words answered \(await second.value)")
        pet.startTyping()
        await step("once more")
        pet.debugKey("\u{1B}", code: 53)
        await step("Escape on nothing", after: 1)
        guard let base = DebugOptions.value(after: "--typing-check", in: CommandLine.arguments) else { exit(0) }
        let gray = NSImage(size: CGSize(width: 560, height: 420), flipped: false) { NSColor.gray.setFill(); $0.fill(); return true }
        pet.startTyping()
        await step("a long one")
        for (index, text) in ["Open my calendar and find a free hour tomorrow", " afternoon, then put lunch in it", String(repeating: " and one more thing", count: 12)].enumerated() {
            for character in text {
                pet.debugKey(String(character))
                try? await Task.sleep(for: .milliseconds(12))
            }
            print(await pet.debugGlassSnapshot(to: URL(fileURLWithPath: "\(base)-\(index).png"), over: gray, after: 0.15))
        }
        exit(0)
    }

    /// `Blinky --notch-check`: Blinky behind the notch, called, working and sent away, with a pointer that is only pretended.
    private func runNotchCheck() async {
        func step(_ name: String, after seconds: Double = 0.7) async {
            try? await Task.sleep(for: .seconds(seconds))
            print("\(name): \(pet.debugPresence)")
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        pet.onCall = { [weak self] in
            print("called")
            self?.pet.appear()
            self?.pet.setListening(true)
        }
        pet.onLeave = { [weak self] in self?.pet.setListening(false) }
        pet.waitBehindNotch()
        pet.debugPointer(at: CGPoint(x: 0, y: 400))
        await step("waiting")
        pet.debugPointer(at: CGPoint(x: 10, y: 5))
        await step("pointer on the notch, at once", after: 0.02)
        await step("pointer on the notch")
        pet.debugPointer(at: CGPoint(x: 0, y: 400))
        await step("pointer away", after: 1.2)
        pet.debugPointer(at: CGPoint(x: 10, y: 5))
        await step("pointer back")
        pet.debugClick(at: CGPoint(x: pet.debugSize.width / 2, y: 20))
        await step("clicked")
        pet.debugPointer(at: CGPoint(x: 0, y: 60))
        await step("pointer on him")
        pet.debugAgentPointer()
        pet.agentTaskStarted("open Messages")
        pet.agentPhaseChanged(.acting)
        await step("working, the agent's pointer on him", after: 2)
        pet.setListening(false) // As the app does.
        pet.sayGoodbye()
        await step("goodbye while he works", after: 2)
        pet.agentPhaseChanged(.idle)
        await step("finished", after: 1)
        pet.debugPointer(at: CGPoint(x: 0, y: 400))
        await step("a while later", after: 6)
        pet.appear()
        pet.setListening(true)
        await step("called again")
        pet.debugPointer(at: CGPoint(x: 10, y: 5))
        pet.sayGoodbye()
        await step("goodbye, the pointer on the notch", after: 0.5)
        await step("gone, without looking out again", after: 1.6)
        pet.debugPointer(at: CGPoint(x: 0, y: 400))
        pet.debugPointer(at: CGPoint(x: 10, y: 5))
        await step("the pointer left and came back")
        exit(0)
    }

    /// `Blinky --glass-snapshot <prefix>`: the island's states over a white page, a black one and a picture.
    private func runGlassSnapshots(base: String) async {
        func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func page(_ paper: NSColor, _ ink: NSColor) -> NSImage {
            NSImage(size: CGSize(width: 560, height: 420), flipped: true) { rect in
                paper.setFill()
                rect.fill()
                let text = String(repeating: "The quick brown fox jumps over the lazy dog, and then it does so again. ", count: 40)
                text.draw(in: rect.insetBy(dx: 10, dy: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: ink])
                return true
            }
        }
        let picture = NSImage(size: CGSize(width: 560, height: 420), flipped: true) { rect in
            NSGradient(colors: [.systemTeal, .systemYellow, .systemPink])?.draw(in: rect, angle: 30)
            for i in 0..<12 {
                (i % 2 == 0 ? NSColor.white : .systemIndigo).withAlphaComponent(0.6).setFill()
                NSBezierPath(ovalIn: CGRect(x: CGFloat(i) * 50 - 20, y: 60 + CGFloat(i * 37 % 90), width: 60, height: 60)).fill()
            }
            return true
        }
        let backdrops = [("white", page(.white, .black)), ("dark", page(NSColor(white: 0.12, alpha: 1), .white)), ("picture", picture)]
        func shoot(_ state: String) async {
            await pause(0.9)
            for (name, image) in backdrops {
                print(state, name, await pet.debugGlassSnapshot(to: URL(fileURLWithPath: "\(base)-\(state)-\(name).png"), over: image))
            }
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        // Frame by frame, on the way: the glass has to move with the island.
        func film(_ name: String, frames: Int = 10) async {
            for frame in 0..<frames {
                print(name, frame, await pet.debugGlassSnapshot(to: URL(fileURLWithPath: "\(base)-\(name)-\(frame).png"), over: picture, after: 0.02))
            }
            await pause(0.8)
        }
        await film("warmup", frames: 2)
        pet.debugPeek(true)
        await film("peeking", frames: 6)
        await shoot("peek")
        pet.appear()
        await film("opening")
        pet.setListening(true)
        await shoot("face")
        pet.agentTaskStarted("open Messages")
        pet.agentSaid("You have three meetings today. The first one is with Alex at 10:30.")
        await film("talking")
        await shoot("reply")
        pet.agentPhaseChanged(.confirming)
        let question = Task { await pet.agentConfirm("Send “See you at 6” to Alex in Messages?") }
        await shoot("question-spoken")
        pet.setListening(false)
        await shoot("question")
        pet.debugClick(at: CGPoint(x: 205, y: 28))
        _ = await question.value
        pet.agentTaskStarted("What do I have today?")
        pet.agentShowed(WidgetSamples.agenda(.users), in: .users)
        await shoot("card")
        pet.agentShowed(WidgetSamples.reminders(.georgian), in: .georgian)
        await shoot("cards")
        pet.agentSaid(String(repeating: "A long answer keeps going for a while so it has to scroll. ", count: 18))
        await shoot("long")
        pet.leave()
        await pause(1)
        pet.startTyping()
        await film("typing-opening")
        await shoot("typing")
        pet.debugDraft("Open my calendar")
        await shoot("typing-draft")
        pet.debugDraft("Open my calendar, find a free hour tomorrow afternoon, and put “Lunch with Sam” in it. Invite him too, and tell me if he is already busy then.")
        await film("typing-grows", frames: 12)
        pet.debugDraft("Open my calendar")
        await film("typing-shrinks", frames: 12)
        pet.debugDraft("Open my calendar, find a free hour tomorrow afternoon, and put “Lunch with Sam” in it. Invite him too, and tell me if he is already busy then.")
        await shoot("typing-long")
        pet.debugDraft("")
        pet.agentTaskStarted("What do I have today?")
        pet.agentSaid("You have three meetings today. The first one is with Alex at 10:30.")
        await film("typing-reply", frames: 5)
        await shoot("typing-reply")
        pet.startTyping()
        pet.agentPhaseChanged(.confirming)
        let typed = Task { await pet.agentConfirm("Send “See you at 6” to Alex in Messages?") }
        await shoot("typing-question")
        typed.cancel()
        _ = await typed.value
        pet.agentPhaseChanged(.idle)
        pet.agentTaskStarted("What do I have today?")
        pet.agentShowed(WidgetSamples.agenda(.users), in: .users)
        await shoot("typing-card")
        pet.agentTaskStarted("Open Messages")
        pet.agentError("Claude Code stopped unexpectedly.")
        await shoot("typing-problem")
        pet.leave()
        await pause(1)
        for round in 0..<6 {
            pet.appear()
            pet.agentTaskStarted("What do I have today?")
            pet.agentShowed(WidgetSamples.agenda(.users), in: .users)
            pet.agentSaid("Done.")
            await film("cards-opening\(round)", frames: 5)
            pet.leave()
            await film("closing\(round)", frames: 5)
        }
        exit(0)
    }

    /// `Blinky --dump-screen`: print what the model would see for the frontmost app, then quit.
    private func dumpScreenAndExit() {
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            let text = await perception.debugDump()
            FileHandle.standardOutput.write(Data((text + "\n").utf8))
            exit(0)
        }
    }
}

// MARK: - AgentUI fan-out

/// Forwards the agent's UI calls to Blinky, speaks replies when enabled, and lets the
/// app react to new tasks. Nothing passes with swear words in it (`CleanWords`).
@MainActor
final class AgentUIFanout: AgentUI {
    private let pet: PetController
    private let speaker: ReplySpeaker
    var onTaskStarted: (() -> Void)?
    var onGoodbye: (() -> Void)?
    /// Right before he asks, and once he has an answer.
    var onQuestion: (() -> Void)?
    var onAnswered: (() -> Void)?

    init(pet: PetController, speaker: ReplySpeaker) {
        self.pet = pet
        self.speaker = speaker
    }

    func agentPhaseChanged(_ phase: AgentPhase) { pet.agentPhaseChanged(phase) }
    func agentActivity(_ text: String?) { pet.agentActivity(text) }

    func agentSaid(_ text: String) {
        let text = CleanWords.clean(text)
        pet.agentSaid(text, aloud: speaker.speak(text))
    }

    func agentExplained(_ text: String) {
        let text = CleanWords.clean(text)
        pet.agentExplained(text, aloud: speaker.speak(text))
    }

    func agentShowed(_ widget: BlinkyWidget, in language: ReplyLanguage) { pet.agentShowed(CleanWords.clean(widget), in: language) }

    func agentNoted(_ text: String) { pet.agentNoted(CleanWords.clean(text)) }

    func agentError(_ text: String) { pet.agentError(text) }

    func agentConfirm(_ question: String) async -> Bool {
        // Direction overrides and other invisible characters could show the words in a different order than they mean.
        let shown = question.unicodeScalars.filter { $0.properties.generalCategory != .format }
            .map { CharacterSet.newlines.contains($0) ? " " : $0 }
        let question = CleanWords.clean(String(String.UnicodeScalarView(shown)))
        onQuestion?()
        speaker.speak(question)
        defer {
            speaker.stop()
            onAnswered?()
        }
        return await pet.agentConfirm(question)
    }

    func agentSaidGoodbye() { onGoodbye?() }

    func agentMetrics(_ metrics: TurnMetrics) { pet.agentMetrics(metrics) }

    func agentTaskStarted(_ instruction: String) {
        // Not silencing him: a request that waited its turn starts while he still answers the one before.
        onTaskStarted?()
        pet.agentTaskStarted(instruction)
    }
}

import Foundation
import os

private let agentLog = Logger(subsystem: "app.blinky", category: "agent")

/// The agent loop: observe the screen → send it to Claude → run each streamed command the moment its
/// line arrives → observe again, until the model writes `done` (or answers, or the user stops it).
///
/// Everything runs on the main actor. Asynchronous steps (observing, draining the executor, waiting
/// for a confirmation, settling) are tagged with a task *generation*; `stop`, steering and errors bump
/// it, so work belonging to an older task can never act on a newer one.
@MainActor
public final class AgentController: ActionExecutorDelegate {

    /// Every change is reported to `ui.agentPhaseChanged` and `onPhaseChange`.
    public private(set) var phase: AgentPhase = .idle {
        didSet {
            guard phase != oldValue else { return }
            ui.agentPhaseChanged(phase)
            onPhaseChange?(phase)
        }
    }

    public var onPhaseChange: ((AgentPhase) -> Void)?
    public private(set) var lastMetrics: TurnMetrics?

    private let session: ClaudeSessioning
    private let perception: Perceiving
    private let executor: ActionExecuting
    private let ui: AgentUI
    private let settings: @MainActor () -> AgentSettings

    // MARK: Task state

    private var generation = 0
    /// The generation of a command that runs without the model, if one does.
    private var quickGeneration: Int?
    private var stepCount = 0
    private var formatRetries = 0
    /// Progress tracking within a task: the screen the last commands acted on, those commands, and how many
    /// batches in a row repeated the previous one without changing the screen.
    private var lastScreenFingerprint: Int?
    private var lastBatch: [Action] = []
    private var pendingBatch: [Action] = []
    private var repeatStreak = 0
    /// The task's first message, until it has been sent (a steer before then folds into it).
    private var unsentTaskInstruction: String?
    /// What is being opened for that task already, since before the user finished saying it.
    private var earlyOpenings: EarlyOpenings?
    /// The request is still being spoken, or its last words haven't gone out yet.
    private var live: LiveRequest?
    /// Said while the task was running, for the next message: it adds to the task instead of interrupting it.
    private var added: [String] = []
    /// The user is taking something back: everything stands still until they have said what they want.
    private var isHeldForCorrection = false
    /// The task ended while its request was still being spoken: the rest of that utterance asks for nothing.
    private var ignoresRestOfSpeech = false
    private var pendingSteer: String?
    /// A steer is waiting for the interrupted turn's `result` before it is sent.
    private var steerAwaitsInterruptedResult = false
    private var steerTimeoutTask: Task<Void, Never>?
    private var phaseBeforeConfirm: AgentPhase?
    /// An off-main lookup for the CLI (login shell) is running.
    private var resolvingCLI = false
    /// The task's first message waits for that lookup.
    private var taskAwaitsCLI = false
    /// The screen the live turn's commands refer to (for the risk gate; no screenshot kept).
    private var screenForGate: ScreenObservation?
    /// The first command of the live turn that failed or was refused before it ran, and why. The rest of
    /// the batch is dropped (by the executor, see `BatchDrop`, or here for refused lines), and a `done`
    /// in that turn doesn't count. Reset when the next message goes out.
    private var batchFailure: (command: String, error: String)?
    /// Turns in a row that had a failure and made no progress (the same failure as the turn before, or a
    /// screen that didn't change); the task stops at `maxFailedTurns`.
    private var consecutiveFailedTurns = 0
    /// The failure of the last turn that had one, to tell a repeat from a new problem.
    private var lastFailure: (command: String, error: String)?
    /// The failure of the batch whose continuation is being prepared; judged once its screen is read.
    private var drainedFailure: (command: String, error: String)?
    /// The look (and settle) after a batch, a done check, or the first look of a task or steer. Cancelled
    /// whenever the task is abandoned, so its in-flight walk frees the perception queue for the next look.
    private var lookTask: Task<Void, Never>?
    /// How often a `done` was refused in this task (see `DoneCheck`); a second refusal ends the task.
    private var doneRefusals = 0
    /// The model has been shown the result of this task before its `done` counted.
    private var hasLookedAtResult = false
    /// The last instant scroll, so "again" can repeat it.
    private var lastInstantScroll: (at: Date, dy: Int)?
    /// The full element list the model last saw, so later screens can go out as change lists.
    private var screenLists = ScreenListMemory()
    /// The next screen goes out with its full element list (after the user took over).
    private var nextScreenInFull = false

    /// A harmless command that ran while the sentence was still being said (see `InstantCommands.early`).
    private var earlyCommand: EarlyCommand?
    /// The model is working on words the user may not have finished, and nobody sees it yet.
    private var ahead: Ahead?
    /// The model wrote a reply that was never run, and these are the commands of it that were. Told with the next message.
    private var unusedReply: [String]?
    /// The turn of a dropped reply was interrupted; the next message waits until it is over.
    private var awaitsUnusedTurn = false

    /// The user went quiet after these words (`SpokenSteps.key`) while the model was busy with an earlier part of them.
    private var quietWords: (key: String, early: EarlyOpenings?)?
    /// How often the model was shown more of the request on its own account (`waitForMoreWords`).
    private var followUps = 0
    static let maxFollowUps = 4
    /// The words the user dictates are typed as they say them (`dictate`).
    private var dictation: LiveDictation?
    /// Typing goes on. False once the sentence is over, the user took over, or another app came to the front.
    private var dictationIsLive = false
    /// The app the text goes into, known once the commands before `dictate` have run.
    private var dictationApp: String??
    private var dictationAppSince: ContinuousClock.Instant?
    /// How long after its commands the app in front may still change to the one they opened.
    var dictationAppSettle: Duration = .seconds(1)
    private var dictationTimer: Task<Void, Never>?
    /// When the live words last changed.
    private var wordsChangedAt: ContinuousClock.Instant = .now
    /// How many of the held words the model has been shown.
    private var heldWordsTold = 0
    /// The typing the dictation has asked for and that hasn't happened yet.
    private var dictationEdits: [Action] = []
    /// How long live words have to stay the same before their last word is typed, or a typed one is corrected.
    var dictationSteadyFor: Duration = .milliseconds(350)
    /// The clock of the live typing's waits and of the first look after a batch (tests move theirs forward
    /// themselves). Settling, done checks and timeouts run on the real clock.
    var time = TimeSource.real

    private struct EarlyCommand {
        let actions: [Action]
        /// For "again", which depends on what was scrolled before it.
        let lastScroll: (at: Date, dy: Int)?
        /// Whether it worked.
        let work: Task<Bool, Never>
    }

    private struct Ahead {
        enum Kind {
            /// The whole request, as a task of its own.
            case task
            /// The rest of a request whose first steps are done (`live`).
            case rest
        }
        let kind: Kind
        /// The words it is about (`SpokenSteps.key`).
        let key: String
        let early: EarlyOpenings?
        /// What to go back to if the user says something else.
        let memory: ConversationMemory
        /// The app in front when the model was shown the screen.
        var app: String?
        var isSent = false
        /// The reply so far, which waits for the end of the sentence.
        var held: [ParseResult] = []
        var result: TurnResult?
        /// Harmless commands from the start of the reply, which didn't wait.
        var did: [String] = []
        /// Meanwhile it turned out that a step is finished.
        var hasNewStep = false
    }

    private struct LiveRequest {
        /// Everything said so far.
        var words: String
        /// What the model has been told.
        var sent = ""
        /// Worth telling it: another step is finished, or the whole request.
        var hasNews = false
        var isFinished = false
        var isCorrected = false
        /// The model has done what it could; nothing runs until there is news.
        var isWaiting = false
    }

    // MARK: CLI turn bookkeeping
    //
    // The CLI handles messages strictly in order, so stream events always belong to the oldest turn
    // that has no `result` yet. Interrupted turns stay counted until their result arrives; while the
    // oldest outstanding turn is an ignored one, every stream event is dropped.

    private var outstandingTurns = 0
    private var ignoredTurns = 0
    /// A turn whose output we act on is running.
    private var turnInFlight: Bool { outstandingTurns > ignoredTurns }
    /// Stream events currently belong to the live turn.
    private var acceptingStream: Bool { outstandingTurns > 0 && ignoredTurns == 0 }

    private var parser = StreamingActionParser()
    private var turn = TurnState()

    // MARK: Conversation state

    /// What Blinky answers the latest instruction in.
    private var language = ReplyLanguage.users
    private var conversationTurns = 0
    /// Size of the conversation after the latest turn, from the CLI's usage report (0 if unknown).
    private var contextTokens = 0
    /// The last task isn't finished (step limit, or waiting for the user), so the next one is probably "keep going".
    private var needsHistory = false
    private var lastActivity: Date?
    /// Outlives the model's conversation, so "continue" still works in a new one.
    private var memory = ConversationMemory()
    /// Launch-relevant settings changed while busy; restart before the next task.
    private var needsRestart = false
    /// Blinky's own settings as they are now, for the model (set by the app).
    public var describeSelf: () -> String = { "" }
    /// What he knows about the user, for the model (set by the app).
    public var describeUser: () -> String = { "" }
    private var toldAboutUser = ""
    /// A task is over, however it ended: what the user asked for.
    public var onTaskEnded: ([String]) -> Void = { _ in }
    /// The last task stopped for something only the user can do in an app, such as entering a password.
    public private(set) var isWaitingForUser = false
    /// What the user said in this task.
    public var requestWords: String { memory.words }
    /// What it remembers having done in the latest task.
    var recentDeeds: [String] { memory.entries.last?.did ?? [] }
    /// What the model was last told about them in this conversation.
    private var toldAboutSelf = ""
    /// Names the language of a request that isn't in Georgian.
    private var otherLanguageReminder = ""
    /// The model has been told once in this task that its words were in the wrong language.
    private var hasCorrectedLanguage = false
    /// The settings the current CLI process was launched with (nil if unknown).
    private var launchSettings: AgentSettings?

    static let staleConversationInterval: TimeInterval = 15 * 60
    /// Every turn re-reads the whole conversation (a full <screen> per turn), so a long one slows
    /// down the first token. A new task starts a fresh conversation past these limits.
    static let maxConversationTurns = 20
    static let maxConversationTokens = 50_000
    /// Even "keep going" after the step limit starts afresh past this, well before the context
    /// window fills up and the CLI has to compact it.
    static let hardConversationTokens = 150_000
    /// How long a steer waits for the interrupted turn's `result` before it is sent anyway.
    var steerResultTimeout: Duration = .milliseconds(1500)
    /// How long a `done` check waits for the screen to show the last command's effect, and how often it looks.
    /// Both count from the end of the batch, first look (`settleDelayMs`) included: the check is the settle.
    var doneCheckTimeout: Duration = .milliseconds(1500)
    var doneCheckInterval: Duration = .milliseconds(150)
    /// How long an opened page may take to show up before its task isn't called done.
    var unfinishedStepTimeout: Duration = .milliseconds(4000)
    /// When the first look after a batch still shows the screen the batch acted on, look again after these
    /// waits (the last repeats) until it changes, then until two looks match, within the cap (see `SettleTracker`).
    var settleRechecks: [Duration] = [.milliseconds(150), .milliseconds(250), .milliseconds(500)]
    var settleQuiet: Duration = .milliseconds(100)
    var settleCap: Duration = .milliseconds(1000)
    /// An app being opened or brought to the front can take longer.
    var settleCapAfterOpen: Duration = .milliseconds(1500)
    static let maxFailedTurns = 3
    /// Past this conversation size every screen goes out in full: a CLI may compact the conversation as it
    /// nears its context window, and a change list must never build on a full list that was summarized away.
    static let changeListTokenLimit = 100_000
    /// The bundle id of the app that would get an instant command's keys: nil when unknown or when
    /// Blinky itself is in front, so app-specific shortcuts go to the model. The app sets it.
    public var frontmostBundleID: @MainActor () -> String? = { nil }
    /// For live words that open an app and go straight on to dictate, with that app in front and the cursor in a
    /// text: the words before the text, and the app's bundle id. nil for anything else. See `SpokenDictation`.
    public var earlyDictation: @MainActor (_ words: String) -> (lead: String, app: String)? = { _ in nil }
    /// Whether Blinky itself is the frontmost app (after Settings, say): instant key shortcuts would land
    /// in its own windows, so those requests go to the model. The app sets it.
    public var frontmostIsSelf: @MainActor () -> Bool = { false }
    /// Finds the CLI off the main thread, login shell included, so the session's next launch finds
    /// it in the cache (`ClaudeCLI.makeLaunchConfig` never asks a login shell on the main thread).
    /// Returns whether it was found. Tests replace it.
    var locateCLI: @MainActor (AgentSettings) async -> Bool = { await ClaudeCLI.resolve(override: $0.claudePath) != nil }

    static let takeoverFeedback = "The user took over the mouse and keyboard: your commands that hadn't run yet were dropped, "
        + "and the screen may have changed. Check it before you continue."

    /// Another app is making sound, so the model can tell that its "play" worked.
    public var isSoundPlaying: @MainActor () -> Bool = { false }
    /// It isn't, but was, and the player is still open.
    public var isSoundPaused: @MainActor () -> Bool = { false }

    public init(session: ClaudeSessioning, perception: Perceiving, executor: ActionExecuting, ui: AgentUI,
                settings: @escaping @MainActor () -> AgentSettings) {
        self.session = session
        self.perception = perception
        self.executor = executor
        self.ui = ui
        self.settings = settings
        executor.delegate = self
        session.eventHandler = { [weak self] event in self?.handle(event) }
        session.terminationHandler = { [weak self] stderrTail in self?.sessionTerminated(stderrTail) }
    }

    // MARK: Public API

    /// Spawns the CLI ahead of the first task (costs no tokens).
    public func prewarm() {
        guard !session.isRunning else { return }
        do {
            try startPrewarmed()
        } catch ClaudeSessionError.cliNotFound {
            // Not at a usual install location. A login shell may know it, but never on the main thread.
            resolveCLIInBackground()
        } catch {
            agentLog.info("Prewarm failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func startPrewarmed() throws {
        try session.start()
        resetConversation()
        launchSettings = settings()
        needsRestart = false
    }

    /// A new task when idle; otherwise steers the running task toward the new instruction.
    /// - Parameter early: What was opened for this request while the user was still saying it.
    public func submit(_ instruction: String, source: InputSource, early: EarlyOpenings? = nil) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if source == .voice {
            if ignoresRestOfSpeech {
                ignoresRestOfSpeech = false
                return
            }
            if phase.isBusy, SpokenCorrection.isOnlyStop(text) {
                stop()
                ignoresRestOfSpeech = false // That was all of it.
                return
            }
        }
        follow(text, source: source)
        if source == .voice, early?.isAll != true, useAhead(for: text, early: early) { return }
        dropAhead()
        if source == .voice, !phase.isBusy, early == nil, finishEarlyCommand(text) { return }
        if source == .voice, isStillTalking {
            finishRequest(text)
        } else if phase.isBusy {
            // A question on screen is about what Blinky is doing, and so is "No, the other one".
            if source == .voice, phase != .confirming, !isHeldForCorrection, !SpokenCorrection.isAtStart(of: text) {
                add(text)
            } else {
                steer(text)
            }
        } else if let early, early.isAll {
            finishEarlyOpenings(early, instruction: text)
        } else {
            startTask(text, allowInstant: early == nil, early: early)
        }
    }

    // MARK: Requests that are still being spoken

    /// The task's request is still being spoken.
    public var isStillTalking: Bool { live.map { !$0.isFinished } ?? false }
    /// What they say is being typed as they say it.
    public var isDictating: Bool { dictationIsLive }
    /// It has done what it could of a request that is still being spoken, and waits for more words.
    public var waitsForMoreWords: Bool { isStillTalking && !dictationIsLive && live?.isWaiting == true }

    /// The live words of an utterance, as they change. With `hasNewStep` (see `SpokenRequestPacer`) an idle
    /// agent starts on them; a running task only follows the utterance it was started by.
    public func hear(_ words: String, hasNewStep: Bool = false, early: EarlyOpenings? = nil) {
        guard !words.isEmpty, !ignoresRestOfSpeech else { return }
        var hasNewStep = hasNewStep, early = early
        if let ahead {
            if ahead.key == SpokenSteps.key(words) {
                // It is being worked on already.
                if hasNewStep { self.ahead?.hasNewStep = true }
                return
            }
            hasNewStep = hasNewStep || ahead.hasNewStep
            early = early ?? ahead.early
            dropAhead()
        }
        if isStillTalking {
            if live?.words != words { wordsChangedAt = time.now() }
            live?.words = words
            memory.correctRequest(words)
            if !dictationIsLive { startDictatingWithoutModel(words) }
            if dictationIsLive {
                // Its words are typed without the model, which reads only what may be a next step.
                typeDictated(isSteady: false)
                return
            }
            guard hasNewStep else { return }
            live?.hasNews = true
            if live?.isWaiting == true, !isHeldForCorrection, phase != .paused { continueWithWords() }
        } else if hasNewStep, !phase.isBusy {
            follow(words, source: .voice)
            startTask(words, allowInstant: false, early: early, isStillTalking: true)
            startDictatingWithoutModel(words)
        }
    }

    /// The user takes something back: stops at once, and waits for the rest of the sentence.
    /// - Parameter isAtStart: The utterance begins with it. A request that is complete is only taken back that way.
    public func userCorrects(isAtStart: Bool) {
        guard phase.isBusy, phase != .confirming, phase != .paused, !isHeldForCorrection, isStillTalking || isAtStart else { return }
        isHeldForCorrection = true
        live?.isWaiting = true
        Trace.note("you took something back: everything stops until the sentence is over")
        stopDictating()
        generation += 1
        cancelLook()
        executor.cancelAll()
        batchFailure = nil
        drainedFailure = nil
        pendingBatch = []
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
        }
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
        nextScreenInFull = true
        phase = .thinking
        ui.agentActivity(nil)
    }

    /// The words that were being spoken won't be finished: the microphone was turned off, or they were dropped.
    public func speechWasDropped() {
        dropAhead()
        earlyCommand = nil
        if isStillTalking {
            stop()
        } else if isHeldForCorrection {
            continueWithWords()
        }
        ignoresRestOfSpeech = false
    }

    /// The model has done what it could with the words it was shown. If the user has said enough since, it
    /// is shown those right away, so that it keeps up with them; otherwise the next words bring it back.
    private func waitForMoreWords() {
        guard let request = live, !request.isFinished, !dictationIsLive, !isHeldForCorrection, phase != .paused else { return }
        if let quiet = quietWords, quiet.key == SpokenSteps.key(request.words) {
            // They may be done: the model can think about the whole of it meanwhile.
            quietWords = nil
            thinkAhead(request.words, early: quiet.early)
            return
        }
        let new = SpokenCorrection.wordCount(request.words) - SpokenCorrection.wordCount(request.sent)
        guard new >= SpokenSteps.followStride, followUps < Self.maxFollowUps else { return }
        followUps += 1
        live?.hasNews = true
        continueWithWords()
    }

    // MARK: Dictation

    /// A request that opens an app and goes straight on to dictate ("open Notes and write down milk…"), with that
    /// app in front and the cursor in a text: the typing starts here, without waiting for the model's first reply.
    /// The model reads the result against the request once the sentence is over.
    private func startDictatingWithoutModel(_ words: String) {
        guard dictation == nil, isStillTalking, live?.isFinished == false, !isHeldForCorrection, phase != .paused,
              phase != .confirming, let start = earlyDictation(words) else { return }
        // A reply on its way was written without knowing of this: what it would click or type is left out.
        if turnInFlight { turn.isOvertaken = true }
        dictationTimer?.cancel()
        dictation = LiveDictation(after: start.lead, lead: "")
        dictationApp = .some(start.app)
        dictationAppSince = nil
        dictationIsLive = true
        heldWordsTold = 0
        Trace.note("typing starts without the AI")
        typeDictated(isSteady: false)
    }

    /// `dictate`: types `text`, and from now on the words that come after the ones the model was shown.
    private func startDictating(with text: String) {
        let before = dictation?.text ?? ""
        // More of the same text ("and bread"): it goes on where the typing stopped, without what is there already.
        var lead = LiveDictation.new(text, after: before)
        if let last = before.last, !last.isWhitespace, let first = lead.first, first.isLetter || first.isNumber { lead = " " + lead }
        dictationTimer?.cancel()
        if !lead.isEmpty {
            // Remembered with the rest of the text, as one.
            dictationEdits.append(.type(lead))
            enqueue(.type(lead))
        }
        dictation = LiveDictation(after: live?.sent ?? "", lead: before + lead)
        dictationApp = nil
        dictationIsLive = true
        heldWordsTold = 0
        Trace.note("live typing starts")
        // What was said meanwhile is typed right away: no news for the model in it.
        if live?.isFinished == false { live?.hasNews = false }
        setWorkingPhase(.acting)
        if live?.isFinished == true, let words = live?.words {
            finishDictating(words)
        } else {
            typeDictated(isSteady: time.now() - wordsChangedAt >= dictationSteadyFor)
        }
    }

    /// Types what the live words have added. Their last word waits until they have stayed for a moment.
    private func typeDictated(isSteady: Bool, asksModel: Bool = true) {
        guard dictationIsLive, var current = dictation, let words = live?.words else { return }
        dictationTimer?.cancel()
        dictationTimer = nil
        guard dictationIsInFront() else {
            Trace.note("live typing stops: another app is in front")
            return stopDictating()
        }
        let edit = current.hear(words, isSteady: isSteady, mayDelete: Self.liveCorrectionLimit)
        // Text that needs a yes first is the model's to type, at the end, with the usual question.
        guard isSafeToDictate(current.text) else {
            Trace.note("live typing stops: this text needs a yes first")
            return stopDictating()
        }
        press(edit)
        dictation = current
        if !isSteady {
            let wait = dictationSteadyFor, time = self.time
            dictationTimer = Task { [weak self] in
                try? await time.sleep(wait)
                guard !Task.isCancelled, let self else { return }
                self.typeDictated(isSteady: true)
            }
        }
        // A joint and two words, or three more than last time: enough for the model to tell text from a next step.
        let held = SpokenCorrection.wordCount(current.held)
        guard asksModel, held >= max(3, heldWordsTold + 3), live?.isWaiting == true, !isHeldForCorrection, phase != .paused else { return }
        Trace.note("\(held) words after an “and” wait for the AI")
        live?.hasNews = true
        continueWithWords()
    }

    /// The sentence is over: what was typed is made to match its final words.
    private func finishDictating(_ words: String) {
        dictationTimer?.cancel()
        dictationTimer = nil
        guard dictationIsLive, var current = dictation else { return }
        dictationIsLive = false
        if dictationIsInFront() {
            let edit = current.finish(words, mayDelete: Self.finalCorrectionLimit)
            if isSafeToDictate(current.text) {
                press(edit)
                dictation = current
            }
        }
        if let text = dictation?.text, !text.isEmpty { memory.did(.type(text), Action.type(text).shortDescription) }
    }

    /// Typing stops where it is. The model still hears what was typed.
    private func stopDictating() {
        dictationTimer?.cancel()
        dictationTimer = nil
        guard dictationIsLive else { return }
        dictationIsLive = false
        if let text = dictation?.text, !text.isEmpty { memory.did(.type(text), Action.type(text).shortDescription) }
    }

    private func forgetDictation() {
        stopDictating()
        dictation = nil
        dictationIsLive = false
        dictationApp = nil
        dictationEdits = []
        heldWordsTold = 0
    }

    /// `untype`: words that were typed live turned out to be something to do.
    private func takeBackDictated(_ text: String) -> Bool {
        guard var current = dictation, !dictationIsLive, dictationIsInFront(), let edit = current.takeBack(text) else { return false }
        dictation = current
        turn.hadAction = true
        turn.sawUIAction = true
        executor.enqueue(.key([KeyCombo(key: "delete", repeatCount: edit.delete)]))
        setWorkingPhase(.acting)
        return true
    }

    /// The text still goes where the model put the cursor.
    private func dictationIsInFront() -> Bool {
        guard let app = dictationApp else { return true } // The commands before `dictate` are still running.
        let front = frontmostBundleID()
        if app == front { return true }
        // An app it opened may have come to the front only now.
        guard let since = dictationAppSince, time.now() - since < dictationAppSettle else { return false }
        dictationApp = .some(front)
        dictationAppSince = nil
        return true
    }

    /// Not a shell command that deletes or changes files, nor a message that Return would send.
    private func isSafeToDictate(_ text: String) -> Bool {
        RiskGate.riskQuestion(for: .type(text), screen: screenForGate, openedApp: nil) == nil
    }

    private func press(_ edit: LiveDictation.Edit) {
        var keys: [Action] = []
        if edit.delete > 0 { keys.append(.key([KeyCombo(key: "delete", repeatCount: edit.delete)])) }
        if !edit.insert.isEmpty { keys.append(.type(edit.insert)) }
        guard !keys.isEmpty else { return }
        Trace.note("typed live: \(edit.insert.count) characters\(edit.delete > 0 ? ", after taking back \(edit.delete)" : "")")
        dictationEdits += keys
        for key in keys { executor.enqueue(key) }
        setWorkingPhase(.acting)
    }

    /// The most characters a correction may take back: more looks broken, and the model puts it right at the end.
    private static let liveCorrectionLimit = 40
    private static let finalCorrectionLimit = 160

    /// What the next message says about the dictation.
    private var dictationNote: TurnMessage.Dictated? {
        guard let dictation else { return nil }
        return TurnMessage.Dictated(typed: dictation.text, held: dictation.held, isLive: dictationIsLive, said: dictation.said)
    }

    // MARK: Ahead of the end of the sentence

    /// Whether `doEarly` would run these live words.
    public func isEarlyCommand(_ words: String) -> Bool {
        guard earlyCommand == nil, !phase.isBusy, !ignoresRestOfSpeech, settings().instantCommands else { return false }
        return InstantCommands.early(for: words, frontmostBundleID: frontmostBundleID(), frontIsSelf: frontmostIsSelf(),
                                     lastScroll: lastInstantScroll) != nil
    }

    /// Runs a command that is harmless even if the sentence goes on ("scroll down…").
    public func doEarly(_ words: String) {
        guard earlyCommand == nil, !phase.isBusy, !ignoresRestOfSpeech, settings().instantCommands,
              let actions = InstantCommands.early(for: words, frontmostBundleID: frontmostBundleID(), frontIsSelf: frontmostIsSelf(),
                                                  lastScroll: lastInstantScroll) else { return }
        dropAhead()
        _ = executor.takeFeedback()
        executor.isPaused = false
        instantRunFailed = false
        for action in actions { executor.enqueue(action) }
        let work = Task { [weak self, executor] in
            await executor.drain()
            guard let self else { return false }
            let worked = !self.instantRunFailed
            _ = executor.takeFeedback()
            if !self.phase.isBusy { self.ui.agentActivity(nil) }
            return worked
        }
        earlyCommand = EarlyCommand(actions: actions, lastScroll: lastInstantScroll, work: work)
        if case let .scroll(_, _, dy)? = actions.last { lastInstantScroll = (Date(), dy) }
    }

    /// The request turns out to be what already ran, or more of the same scroll. False: it asks for something else,
    /// and the model will hear what was done.
    private func finishEarlyCommand(_ words: String) -> Bool {
        guard let command = earlyCommand,
              let wanted = InstantCommands.actions(for: words, frontmostBundleID: frontmostBundleID(), frontIsSelf: frontmostIsSelf(),
                                                   lastScroll: command.lastScroll) else { return false }
        var rest: Action?
        if wanted != command.actions {
            guard case let .scroll(nil, 0, all)? = wanted.last, case let .scroll(nil, 0, done)? = command.actions.last,
                  wanted.count == 1, command.actions.count == 1, all.signum() == done.signum() else { return false }
            if abs(all) > abs(done) { rest = .scroll(nil, dx: 0, dy: all - done) }
            lastInstantScroll = (Date(), all)
        }
        earlyCommand = nil
        generation += 1
        cancelLook()
        let gen = generation
        quickGeneration = gen
        resetProgressTracking()
        clearSteer()
        remember(words)
        for action in command.actions { memory.did(action, action.shortDescription) }
        ui.agentTaskStarted(words)
        phase = .acting
        Task { [weak self, executor] in
            var worked = await command.work.value
            guard let self, gen == self.generation else { return }
            if worked, let rest {
                self.instantRunFailed = false
                executor.enqueue(rest)
                await executor.drain()
                guard gen == self.generation else { return }
                worked = !self.instantRunFailed
            }
            if worked { self.finishTask() } else { self.startTask(words, allowInstant: false) }
        }
        return true
    }

    /// The user has gone quiet, but may not be done: asks the model about `words` already. Its commands wait
    /// until the sentence is over (`submit`) and are forgotten if it goes on differently, so nobody notices.
    /// Costs a model turn each time.
    /// - Parameter early: What was opened for this request so far.
    public func thinkAhead(_ words: String, early: EarlyOpenings? = nil) {
        let key = SpokenSteps.key(words)
        guard !key.isEmpty, ahead?.key != key, !ignoresRestOfSpeech, !isHeldForCorrection, !SpokenCorrection.isOnlyStop(words),
              session.isRunning, !taskAwaitsCLI else { return }
        if isStillTalking {
            // While the model works on an earlier step, this waits until it has done that (`waitForMoreWords`).
            guard live?.isWaiting == true, phase == .thinking else {
                quietWords = (key, early)
                return
            }
            quietWords = nil
            dropAhead()
            live?.words = words
            // They have gone quiet, so the last word is what it is: the model reads the text as it stands.
            let typesFirst = dictation != nil
            if dictationIsLive { typeDictated(isSteady: true, asksModel: false) }
            ahead = Ahead(kind: .rest, key: key, early: early, memory: memory)
            let gen = generation
            lookTask = Task { [weak self, executor] in
                if typesFirst { await executor.drain() }
                guard let self, gen == self.generation else { return }
                await self.observeAndSend(.continuation(extraFeedback: []), wantScreenshot: false, generation: gen)
            }
            return
        }
        guard !phase.isBusy else { return }
        if settings().instantCommands, InstantCommands.actions(for: words, frontmostBundleID: frontmostBundleID(), frontIsSelf: frontmostIsSelf(),
                                                               lastScroll: lastInstantScroll) != nil { return }
        dropAhead()
        do {
            try launchForTask(settings())
        } catch {
            return // The request itself will say what is wrong.
        }
        follow(words, source: .voice)
        ahead = Ahead(kind: .task, key: key, early: early, memory: memory)
        remember(words)
        prepareTask(words, early: early)
        let gen = generation
        lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
    }

    /// The sentence is over. If the model was asked about exactly these words, its reply counts from now on.
    private func useAhead(for words: String, early: EarlyOpenings?) -> Bool {
        guard let ahead, ahead.key == SpokenSteps.key(words), (early?.count ?? 0) == (ahead.early?.count ?? 0),
              !ahead.isSent || ahead.app == frontmostBundleID() else { return false }
        self.ahead = nil
        earlyCommand = nil
        memory.correctRequest(words)
        switch ahead.kind {
        case .task:
            userSaidGoodbye = false
            lastInstantScroll = nil
            if !ahead.isSent { unsentTaskInstruction = words }
            ui.agentTaskStarted(words)
            phase = .thinking
        case .rest:
            finishDictating(words)
            live?.isWaiting = false
            if ahead.isSent {
                live = nil
            } else {
                live?.words = words
                live?.isFinished = true
                live?.hasNews = true
            }
        }
        agentLog.info("Used a reply from before the end of the sentence (\(ahead.result == nil ? "still coming" : "complete", privacy: .public))")
        process(ahead.held)
        if let result = ahead.result { handleResult(result) }
        return true
    }

    /// The user said something else after all: nothing of the reply runs any more.
    private func dropAhead() {
        guard let ahead else { return }
        self.ahead = nil
        generation += 1
        cancelLook()
        if ahead.kind == .task {
            memory = ahead.memory
            unsentTaskInstruction = nil
            earlyOpenings = nil
        }
        guard ahead.isSent else { return }
        unusedReply = (unusedReply ?? []) + ahead.did
        if !ahead.did.isEmpty {
            executor.cancelAll()
            _ = executor.takeFeedback()
            ui.agentActivity(nil)
        }
        batchFailure = nil
        if ahead.result != nil {
            outstandingTurns -= 1
        } else if turnInFlight {
            ignoredTurns += 1
            awaitsUnusedTurn = true
            session.interrupt()
        }
    }

    /// Never sends into a turn that is still being interrupted.
    private func unusedTurnEnded() async {
        let clock = ContinuousClock()
        let limit = clock.now + steerResultTimeout
        while awaitsUnusedTurn, ignoredTurns > 0, clock.now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        if !Task.isCancelled { awaitsUnusedTurn = false }
    }

    /// The whole request is known now.
    private func finishRequest(_ words: String) {
        let wasHeld = isHeldForCorrection
        isHeldForCorrection = false
        finishDictating(words)
        live?.words = words
        memory.correctRequest(words)
        live?.isFinished = true
        live?.hasNews = true
        live?.isCorrected = wasHeld
        if unsentTaskInstruction != nil {
            // The model hasn't heard any of it: an ordinary task.
            unsentTaskInstruction = words
            live = nil
            if wasHeld, !taskAwaitsCLI { continueWithWords() }
        } else if live?.isWaiting == true, phase != .paused {
            continueWithWords()
        }
        // Otherwise the next message carries it.
    }

    private func add(_ words: String) {
        memory.add(words)
        if let unsent = unsentTaskInstruction {
            unsentTaskInstruction = "\(unsent); \(words)"
        } else {
            added.append(words)
        }
    }

    /// Looks at the screen and goes on, with whatever the user has said since.
    private func continueWithWords() {
        isHeldForCorrection = false
        live?.isWaiting = false
        phase = .thinking
        let gen = generation
        let outgoing: Outgoing = unsentTaskInstruction != nil ? .task : pendingSteer != nil ? .steer : .continuation(extraFeedback: [])
        let typesFirst = dictation != nil
        lookTask = Task { [weak self, executor] in
            // The screen should show what was dictated.
            if typesFirst { await executor.drain() }
            guard let self, gen == self.generation else { return }
            await self.observeAndSend(outgoing, wantScreenshot: false, generation: gen)
        }
    }

    /// The task is over: what is still being said belonged to it.
    private func forgetSpeech() {
        if isStillTalking { ignoresRestOfSpeech = true }
        forgetDictation()
        live = nil
        added = []
        isHeldForCorrection = false
    }

    public func stop() {
        dropAhead()
        earlyCommand = nil
        endTask(.stopped)
        forgetSpeech()
        generation += 1
        cancelLook()
        executor.cancelAll()
        // Results and skip notes of the stopped batch must not reach the next task's first screen.
        _ = executor.takeFeedback()
        executor.isPaused = false
        batchFailure = nil
        clearSteer()
        unsentTaskInstruction = nil
        taskAwaitsCLI = false
        phaseBeforeConfirm = nil
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
        }
        phase = .idle
        ui.agentActivity(nil)
    }

    /// Stops and continues with a fresh CLI process (pre-warmed when possible).
    public func newConversation() {
        stop()
        memory.forget()
        do {
            try session.restart(config: nil)
            launchSettings = settings()
        } catch {
            // Never keep the old conversation alive by accident; the next task launches anew.
            session.shutdown()
            launchSettings = nil
            agentLog.info("Restart failed: \(error.localizedDescription, privacy: .public)")
        }
        resetConversation()
        needsRestart = false
    }

    /// The user grabbed the mouse/keyboard. Everything queued or still streaming was planned for the
    /// screen as it was, so (as with a steer) it is dropped, the live turn is interrupted, and the task
    /// carries on from a fresh look at the screen in `userResumed()`.
    /// Ignored while confirming (the user is answering the prompt) or when not busy.
    /// - Returns: Whether the task is paused now, to go on with `userResumed()`.
    @discardableResult
    public func userTookOver() -> Bool {
        guard phase.isBusy, phase != .paused, phase != .confirming else { return phase == .paused }
        // Their keys and the dictated words would mix.
        stopDictating()
        // Nothing is running, and the next message comes with a fresh look anyway.
        guard live?.isWaiting != true, !isHeldForCorrection else { return false }
        // The model never heard of it, so it could not carry on.
        if quickGeneration == generation {
            stop()
            return false
        }
        generation += 1
        cancelLook()
        executor.cancelAll()
        executor.isPaused = true
        batchFailure = nil
        drainedFailure = nil
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
        }
        // A steer waiting for its interrupted turn goes out on resume instead, with a fresh look.
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
        // The interrupted turn may not have been kept whole: the screen after the takeover goes out in full.
        nextScreenInFull = true
        phase = .paused
        return true
    }

    /// The user let go: look at the screen again and continue from there.
    public func userResumed() {
        guard phase == .paused else { return }
        executor.isPaused = false
        guard !taskAwaitsCLI else {
            phase = .starting // The first message goes out once the CLI is found.
            return
        }
        let gen = generation
        let outgoing: Outgoing
        if unsentTaskInstruction != nil {
            outgoing = .task
        } else if pendingSteer != nil {
            outgoing = .steer
        } else {
            outgoing = .continuation(extraFeedback: [Self.takeoverFeedback])
        }
        phase = session.isRunning ? .thinking : .starting
        lookTask = Task { [weak self] in await self?.observeAndSend(outgoing, wantScreenshot: false, generation: gen) }
    }

    /// Applies new settings: restarts the CLI right away when idle, or before the next task when busy.
    /// Settings that don't affect the CLI process (steps, screenshots…) take effect on the next turn
    /// without dropping the conversation.
    public func settingsChanged() {
        let current = settings()
        if let launched = launchSettings, Self.sameLaunchSettings(launched, current) {
            needsRestart = false
            return
        }
        if phase.isBusy {
            needsRestart = true
            return
        }
        dropAhead()
        needsRestart = false
        guard session.isRunning else { return } // The next start() reads the new configuration.
        do {
            try session.restart(config: nil)
            launchSettings = current
        } catch {
            session.shutdown()
            launchSettings = nil
            agentLog.info("Restart after settings change failed: \(error.localizedDescription, privacy: .public)")
        }
        resetConversation()
    }

    // MARK: ActionExecutorDelegate

    public func executorWillPerform(_ action: Action, description: String) {
        if let edit = dictationEdits.firstIndex(of: action) {
            // Remembered as one text when it is all there (`finishDictating`).
            dictationEdits.remove(at: edit)
            ui.agentActivity(description)
            return
        }
        memory.did(action, description)
        ui.agentActivity(description)
    }

    public func executorDidFail(_ action: Action, error: String) {
        instantRunFailed = true
        if dictation != nil {
            // Nothing after it was typed either. The model hears why with the next screen, and types the text itself.
            let wasLive = dictationIsLive
            forgetDictation()
            if wasLive, live?.isWaiting == true, !isHeldForCorrection, phase != .paused {
                live?.hasNews = true
                continueWithWords()
            }
        }
        // The executor drops the rest of the batch; the model hears about it through
        // `executor.takeFeedback()` in the next <screen>, and this turn's `done` doesn't count.
        if BatchDrop.failureDropsRest(action), batchFailure == nil {
            batchFailure = (action.shortDescription, error)
        }
        let what = action.shortDescription
        ui.agentActivity("Couldn't \(what.prefix(1).lowercased() + what.dropFirst()): \(error)")
    }

    public func executorNeedsConfirmation(_ message: String) async -> Bool {
        let gen = generation
        // Nothing risky on half a request: ask once all of it has been said.
        while isStillTalking {
            try? await Task.sleep(for: .milliseconds(30))
            guard gen == generation else { return false }
        }
        if phase != .confirming { phaseBeforeConfirm = phase }
        phase = .confirming
        Trace.note("asks you")
        let approved = await ui.agentConfirm(language == .georgian ? GeorgianQuestion.text(for: message) : message)
        Trace.note(approved ? "you said yes" : "no yes")
        guard gen == generation else { return false }
        let restored = phaseBeforeConfirm ?? .acting
        phaseBeforeConfirm = nil
        guard approved else {
            // Ends the task now, even if the model is still streaming more commands.
            endTask(.declined(message))
            stop()
            ui.agentNoted(AgentSentence.declined.text(in: language)) // They said no themselves.
            return false
        }
        phase = restored
        return true
    }

    private func say(_ sentence: AgentSentence) {
        memory.said(sentence.text(in: .users))
        ui.agentSaid(sentence.text(in: language))
    }

    public func executorDidSay(_ text: String) {
        hasSpoken = true
        memory.said(text)
        ui.agentSaid(text)
    }

    public func executorDidExplain(_ words: String) {
        hasSpoken = true
        memory.said(words)
        ui.agentExplained(words)
    }

    public func executorDidShow(_ widget: BlinkyWidget, for request: WidgetRequest) {
        shown.append((widget, request.isAction))
        ui.agentShowed(widget, in: language)
    }

    // MARK: Widgets

    /// Cards shown since the last message to the model, which reads them with the next one.
    private var shown: [(widget: BlinkyWidget, isAction: Bool)] = []
    /// The model has said something since then, so the cards need no words from here.
    private var hasSpoken = false
    /// The clock the model is told (tests set it).
    var now: () -> Date = { Date() }

    /// The task ends with the model adding nothing to a card: it gets its own short sentence. What Blinky did
    /// for the user stays silent.
    private func sayWhatWasShown() {
        defer { forgetShown() }
        guard !hasSpoken else { return }
        let sentences = shown.filter { !$0.isAction }.map { $0.widget.sentence(in: language, now: now()) }
        guard !sentences.isEmpty else { return }
        memory.said(sentences.joined(separator: " "))
        ui.agentSaid(sentences.joined(separator: " "))
    }

    private func forgetShown() {
        shown = []
        hasSpoken = false
    }

    /// What the cards say, for the model. Event titles and places are written by others, like the screen.
    private func takeShownFacts() -> String {
        defer { forgetShown() }
        guard !shown.isEmpty else { return "" }
        let facts = shown.map { $0.widget.facts(now: now()) }.joined(separator: "\n")
        return "<shown>\n\(facts)\n</shown>\n\n"
    }

    // MARK: Starting and steering

    /// The model has heard a goodbye (`bye`): Blinky leaves when the task ends.
    private var userSaidGoodbye = false

    /// Set when an action fails during an instant command, so the task falls back to the model.
    private var instantRunFailed = false

    /// Runs a request the instant-command grammar understood, without a model turn. If any command fails
    /// (an app name that isn't installed, say), the request goes to the model with that feedback.
    private func runInstant(_ actions: [Action], instruction: String) {
        generation += 1
        cancelLook()
        let gen = generation
        quickGeneration = gen
        resetProgressTracking()
        clearSteer()
        phaseBeforeConfirm = nil
        executor.isPaused = false
        instantRunFailed = false
        earlyCommand = nil
        // Ends any dropping left from a task that ended on a failure, so these commands run.
        _ = executor.takeFeedback()
        executor.forgetApprovals()
        ui.agentTaskStarted(instruction)
        phase = .acting
        for action in actions {
            if let question = RiskGate.question(for: action, screen: screenForGate, openedApp: nil) {
                executor.enqueueQuestion(question)
            }
            executor.enqueue(action)
        }
        // "again" repeats a scroll, and nothing else.
        let scrollLines: Int? = actions.allSatisfy({ if case .scroll = $0 { return true } else { return false } })
            ? actions.last.flatMap { if case let .scroll(_, _, dy) = $0 { return dy } else { return nil } } : nil
        Task { [weak self, executor] in
            await executor.drain()
            guard let self, gen == self.generation else { return }
            if !self.instantRunFailed, let problem = await self.unfinishedStep(), gen == self.generation {
                agentLog.info("Instant command not finished: \(problem, privacy: .private)")
                self.instantRunFailed = true
            }
            guard gen == self.generation else { return }
            if self.instantRunFailed {
                agentLog.info("Instant command failed; asking the model")
                // The failure (and anything it made the executor skip) reaches the model as feedback.
                self.startTask(instruction, allowInstant: false)
            } else {
                _ = executor.takeFeedback()
                self.lastInstantScroll = scrollLines.map { (Date(), $0) }
                self.finishTask()
            }
        }
    }

    /// A request that only asked to open what is already opening. If something didn't open, the model gets it.
    private func finishEarlyOpenings(_ early: EarlyOpenings, instruction: String) {
        generation += 1
        cancelLook()
        let gen = generation
        quickGeneration = gen
        lastInstantScroll = nil
        earlyCommand = nil
        remember(instruction)
        ui.agentTaskStarted(instruction)
        phase = .acting
        Task { [weak self] in
            let opened = await early.opened.value
            guard let self, gen == self.generation else { return }
            if opened.count == early.count {
                self.finishTask()
            } else {
                self.startTask(instruction, allowInstant: false, early: early)
            }
        }
    }

    private func startTask(_ instruction: String, allowInstant: Bool = true, early: EarlyOpenings? = nil,
                           isStillTalking: Bool = false) {
        remember(instruction)
        userSaidGoodbye = false
        live = isStillTalking ? LiveRequest(words: instruction) : nil
        // Their words count as steady from here on, not from some earlier utterance.
        if isStillTalking { wordsChangedAt = time.now() }
        quietWords = nil
        followUps = 0
        added = []
        isHeldForCorrection = false
        if allowInstant, settings().instantCommands,
           let actions = InstantCommands.actions(for: instruction, frontmostBundleID: frontmostBundleID(),
                                                 frontIsSelf: frontmostIsSelf(), lastScroll: lastInstantScroll) {
            runInstant(actions, instruction: instruction)
            return
        }
        lastInstantScroll = nil // "again" after a model task is not about the old scroll.
        prepareTask(instruction, early: early)
        let gen = generation
        ui.agentTaskStarted(instruction)

        phase = session.isRunning ? .thinking : .starting
        do {
            try launchForTask(settings())
        } catch ClaudeSessionError.cliNotFound {
            // Not at any of the usual install locations. A login shell may know where it is, but that
            // lookup never runs on the main thread: the first message goes out once it's done.
            taskAwaitsCLI = true
            resolveCLIInBackground()
            return
        } catch {
            fail(with: error)
            return
        }
        if turnInFlight {
            // Not expected (a live turn means we were busy), but never mix two turns' output.
            ignoredTurns = outstandingTurns
            session.interrupt()
        }
        lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
    }

    private func prepareTask(_ instruction: String, early: EarlyOpenings?) {
        generation += 1
        isWaitingForUser = false
        cancelLook()
        stepCount = 0
        formatRetries = 0
        hasCorrectedLanguage = false
        resetProgressTracking()
        clearSteer()
        phaseBeforeConfirm = nil
        taskAwaitsCLI = false
        executor.isPaused = false
        executor.forgetApprovals()
        unsentTaskInstruction = instruction
        earlyOpenings = early
    }

    /// The next task starts with nothing: what was said before is gone too.
    public func forgetConversation() {
        dropAhead()
        memory.forget()
        needsRestart = true
    }

    private func endTask(_ ending: ConversationMemory.Ending) {
        if case .waiting = ending { isWaitingForUser = true }
        if let requests = memory.end(ending) { onTaskEnded(requests) }
    }

    private func remember(_ request: String) {
        let model = settings().model
        // API models are "company/model", Claude's just "sonnet".
        memory.begin(request, provider: model.contains("/") ? String(model.prefix { $0 != "/" }) : "claude", now: now())
    }

    /// Launches the CLI for a new task, or restarts it for a fresh conversation when the current one
    /// is stale, too long, or runs with other launch settings than `current` (e.g. a model picked just
    /// before submitting, before the debounced `settingsChanged()` arrived).
    private func launchForTask(_ current: AgentSettings) throws {
        let wasRunning = session.isRunning
        let stale = lastActivity.map { Date().timeIntervalSince($0) > Self.staleConversationInterval } ?? false
        let launchedDifferently = launchSettings.map { !Self.sameLaunchSettings($0, current) } ?? false
        if wasRunning && (needsRestart || stale || launchedDifferently || conversationIsTooLong) {
            try session.restart(config: nil)
            resetConversation()
        } else {
            if !wasRunning { resetConversation() }
            try session.start()
        }
        needsRestart = false
        launchSettings = current
        needsHistory = false
    }

    /// Checked between tasks, where switching to a fresh (pre-warmed) process costs nothing.
    private var conversationIsTooLong: Bool {
        if needsHistory {
            // "keep going" needs the history: start over only before the context would overflow.
            return contextTokens > Self.hardConversationTokens
        }
        return conversationTurns > Self.maxConversationTurns || contextTokens > Self.maxConversationTokens
    }

    /// Looks for the CLI off the main thread (the login-shell lookup can take seconds), then launches
    /// it for the waiting task, or as a prewarm.
    private func resolveCLIInBackground() {
        guard !resolvingCLI else { return }
        resolvingCLI = true
        let current = settings()
        Task { [weak self] in
            guard let self else { return }
            let found = await self.locateCLI(current)
            self.resolvingCLI = false
            self.cliResolved(found: found)
        }
    }

    private func cliResolved(found: Bool) {
        guard taskAwaitsCLI else {
            // A prewarm: launch now unless something else already did.
            guard found, !phase.isBusy, !session.isRunning else { return }
            do {
                try startPrewarmed()
            } catch {
                agentLog.info("Prewarm failed: \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        taskAwaitsCLI = false
        guard phase.isBusy, unsentTaskInstruction != nil else { return }
        do {
            guard found else { throw ClaudeSessionError.cliNotFound }
            try launchForTask(settings())
        } catch {
            fail(with: error)
            return
        }
        guard phase != .paused else { return } // userResumed() sends it.
        let gen = generation
        lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
    }

    private static func isoMinute(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d-%02d-%02dT%02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }

    private func resetProgressTracking() {
        forgetShown()
        lastScreenFingerprint = nil
        lastBatch = []
        pendingBatch = []
        repeatStreak = 0
        batchFailure = nil
        consecutiveFailedTurns = 0
        lastFailure = nil
        drainedFailure = nil
        doneRefusals = 0
        hasLookedAtResult = false
    }

    /// Feedback about progress for the next message, and whether to stop: compares the new screen with the
    /// one the last commands acted on. Only for screens with an element list (a screenshot-only screen
    /// can change without its elements changing).
    func progressNotes(for observation: ScreenObservation, afterBatch batch: [Action]) -> (notes: [String], stop: Bool) {
        let fingerprint = ScreenFingerprint.of(observation)
        defer {
            lastScreenFingerprint = fingerprint
            if !batch.isEmpty { lastBatch = batch }
        }
        guard let fingerprint, let previous = lastScreenFingerprint, !batch.isEmpty, fingerprint == previous else {
            repeatStreak = 0
            return ([], false)
        }
        repeatStreak = batch == lastBatch ? repeatStreak + 1 : 0
        if repeatStreak >= 2 { return ([], true) }
        var notes = ["the screen looks the same as before your last commands: they may not have worked"]
        if repeatStreak == 1 {
            notes.append("you repeated the same commands and nothing changed: don't repeat them; try another way or say what is blocking you")
        }
        return (notes, false)
    }

    /// Counts a failed turn toward `maxFailedTurns` when it made no progress: it failed the same way as the
    /// turn before, or the screen (`observation`, read after it) still matches the one it acted on. A turn
    /// that failed differently and changed the screen resets the count. Returns whether the task should stop.
    private func failedTurnsExhausted(_ failure: (command: String, error: String), observation: ScreenObservation) -> Bool {
        drainedFailure = nil
        let repeated = lastFailure.map { $0.command == failure.command && $0.error == failure.error } ?? false
        // Screens without a fingerprint can't be compared: count them, as a repeat.
        let unchanged = ScreenFingerprint.of(observation).map { $0 == lastScreenFingerprint } ?? true
        lastFailure = failure
        consecutiveFailedTurns = repeated || unchanged ? consecutiveFailedTurns + 1 : 0
        return consecutiveFailedTurns >= Self.maxFailedTurns
    }

    private func steer(_ newest: String) {
        // What was added before goes along; a request that was still being spoken is replaced.
        let instruction = (added + [newest]).joined(separator: "; ")
        forgetSpeech()
        cancelLook()
        executor.cancelAll()
        if phase == .paused { executor.isPaused = false }
        phaseBeforeConfirm = nil
        generation += 1
        let gen = generation
        stepCount = 0
        formatRetries = 0
        hasCorrectedLanguage = false
        resetProgressTracking()
        memory.add(newest)

        if let unsent = unsentTaskInstruction {
            // The task's first message hasn't gone out yet (still observing): fold the new words into it.
            unsentTaskInstruction = "\(unsent); \(instruction)"
            if taskAwaitsCLI {
                phase = .starting // It goes out once the CLI is found.
            } else {
                phase = .thinking
                lookTask = Task { [weak self] in await self?.observeAndSend(.task, wantScreenshot: false, generation: gen) }
            }
            return
        }
        phase = .thinking

        pendingSteer = pendingSteer.map { "\($0); \(instruction)" } ?? instruction
        if turnInFlight {
            ignoredTurns += 1
            session.interrupt()
            steerAwaitsInterruptedResult = true
            scheduleSteerTimeout()
        } else if !steerAwaitsInterruptedResult {
            lookTask = Task { [weak self] in await self?.observeAndSend(.steer, wantScreenshot: false, generation: gen) }
        }
        // Otherwise the combined steer goes out when the interrupted turn's result arrives.
    }

    /// Safety net in case the interrupted turn's `result` never shows up.
    private func scheduleSteerTimeout() {
        guard steerTimeoutTask == nil else { return }
        let timeout = steerResultTimeout
        steerTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self else { return }
            self.steerTimeoutTask = nil
            if self.steerAwaitsInterruptedResult {
                agentLog.info("No result after interrupt; sending the new instruction anyway")
                self.sendPendingSteer()
            }
        }
    }

    private func sendPendingSteer() {
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
        guard pendingSteer != nil else { return }
        let gen = generation
        lookTask = Task { [weak self] in await self?.observeAndSend(.steer, wantScreenshot: false, generation: gen) }
    }

    private func cancelLook() {
        lookTask?.cancel()
        lookTask = nil
    }

    private func clearSteer() {
        pendingSteer = nil
        steerAwaitsInterruptedResult = false
        steerTimeoutTask?.cancel()
        steerTimeoutTask = nil
    }

    // MARK: Observing and sending

    private enum Outgoing {
        case task
        case steer
        case continuation(extraFeedback: [String])
        case formatReminder(problems: [String])
    }

    /// Observes and sends `outgoing`. With `settle`, a continuation looks again while the screen still
    /// matches the one its batch acted on (see `SettleTracker`), so a slow app isn't reported as unchanged.
    private func observeAndSend(_ outgoing: Outgoing, wantScreenshot: Bool, generation gen: Int,
                                settle: (plan: SettleTracker.Plan, batchEnded: ContinuousClock.Instant)? = nil) async {
        var openedEarly: [String] = []
        var didEarly: [String] = []
        if case .task = outgoing {
            // The first look must show the app that is opening, and the page where it was scrolled to.
            if let earlyOpenings { openedEarly = await earlyOpenings.opened.value }
            if let earlyCommand, await earlyCommand.work.value { didEarly = earlyCommand.actions.map(\.shortDescription) }
            guard gen == generation else { return }
        }
        let current = settings()
        let clock = ContinuousClock()
        let started = clock.now
        guard var observation = await observeOnce(current, modelAsked: wantScreenshot, generation: gen) else { return }
        var readStarted = started
        var settleMs: Int?
        if let settle, case .continuation = outgoing, !pendingBatch.isEmpty {
            // Each look again decides on the screenshot in its own pass (after the walk, one encode), so the
            // look that ends the settle already carries one under the same policy and isn't read again.
            let policy = current.screenshotPolicy
            let threshold = current.sparseElementThreshold
            let modelAsked = wantScreenshot
            let screenshotIf: @Sendable (ScreenObservation) -> Bool = { candidate in
                AgentController.needsScreenshot(policy: policy, modelAsked: modelAsked, observation: candidate,
                                                sparseThreshold: threshold)
            }
            guard let settled = await self.settle(settle.plan, baseline: lastScreenFingerprint, batchEnded: settle.batchEnded,
                                                  first: (observation, started), generation: gen,
                                                  screenshotIf: screenshotIf, wholeDisplay: wantScreenshot) else { return }
            if settled.reads > 1 {
                observation = settled.observation
                readStarted = settled.lastReadStarted
                settleMs = Self.milliseconds(started.duration(to: readStarted))
            }
        }
        let perceptionMs = Self.milliseconds(readStarted.duration(to: clock.now))
        if awaitsUnusedTurn {
            await unusedTurnEnded()
            guard gen == generation else { return }
        }
        send(outgoing, observation: observation, perceptionMs: perceptionMs, settleMs: settleMs, openedEarly: openedEarly, didEarly: didEarly)
    }

    /// One observation under the screenshot policy. nil when a stop or steer abandoned the task meanwhile.
    /// A screenshot the model asked for covers the whole display (not just the front window): what it looks
    /// for may be outside the window.
    private func observeOnce(_ current: AgentSettings, modelAsked: Bool, generation gen: Int) async -> ScreenObservation? {
        let upFront = Self.screenshotUpFront(policy: current.screenshotPolicy, modelAsked: modelAsked)
        var observation: ScreenObservation
        if upFront || current.screenshotPolicy == .never {
            observation = await perception.observe(includeScreenshot: upFront, wholeDisplay: modelAsked)
        } else {
            // `.auto`: only pay for a screenshot once the element list turns out not to be enough. The
            // perception layer decides that in the same pass, right after reading the tree.
            let policy = current.screenshotPolicy
            let threshold = current.sparseElementThreshold
            let needsScreenshot: @Sendable (ScreenObservation) -> Bool = { candidate in
                AgentController.needsScreenshot(policy: policy, modelAsked: false, observation: candidate,
                                                sparseThreshold: threshold)
            }
            observation = await perception.observe(screenshotIf: needsScreenshot, wholeDisplay: false)
        }
        guard gen == generation else { return nil }
        observation.isSoundPlaying = isSoundPlaying()
        observation.isSoundPaused = isSoundPaused()
        if current.screenshotPolicy == .never { observation.screenshotJPEG = nil }
        return observation
    }

    private struct Settled {
        var observation: ScreenObservation
        var reads: Int
        var lastReadStarted: ContinuousClock.Instant
    }

    /// Looks at the screen on `plan`'s schedule until it shows the batch's effect (or `goal` is met) or the
    /// plan runs out; the continuation and the done check share it. Looks after `first` carry a screenshot
    /// only when `screenshotIf` asks for one, and cover the whole display with `wholeDisplay` (see `observeOnce`).
    /// nil when a stop or steer abandoned the task meanwhile.
    private func settle(_ plan: SettleTracker.Plan, baseline: Int?, batchEnded: ContinuousClock.Instant,
                        first: (observation: ScreenObservation, started: ContinuousClock.Instant)?, generation gen: Int,
                        goal: ((ScreenObservation) -> Bool)? = nil,
                        screenshotIf: (@Sendable (ScreenObservation) -> Bool)? = nil,
                        wholeDisplay: Bool = false) async -> Settled? {
        let clock = ContinuousClock()
        var tracker = SettleTracker(baseline: baseline, plan: plan)
        var observation: ScreenObservation
        var started: ContinuousClock.Instant
        if let first {
            (observation, started) = first
        } else {
            started = clock.now
            observation = await perception.observe(includeScreenshot: false)
            guard gen == generation else { return nil }
        }
        while true {
            let step = tracker.record(fingerprint: ScreenFingerprint.of(observation), at: batchEnded.duration(to: clock.now),
                                      goalMet: goal?(observation))
            switch step {
            case .finish:
                return Settled(observation: observation, reads: tracker.reads, lastReadStarted: started)
            case let .wait(pause):
                try? await Task.sleep(for: pause)
                guard gen == generation else { return nil }
                started = clock.now
                if let screenshotIf {
                    observation = await perception.observe(screenshotIf: screenshotIf, wholeDisplay: wholeDisplay)
                } else {
                    observation = await perception.observe(includeScreenshot: false, wholeDisplay: wholeDisplay)
                }
                guard gen == generation else { return nil }
            }
        }
    }

    /// How a continuation settles after `batch` (see `SettleTracker`).
    private func continuationSettlePlan(after batch: [Action]) -> SettleTracker.Plan {
        let opensApp = batch.contains { if case .open = $0 { return true } else { return false } }
        return SettleTracker.Plan(recheckWaits: settleRechecks, quiet: settleQuiet,
                                  cap: opensApp ? settleCapAfterOpen : settleCap)
    }

    /// The `<screen>` block for `observation`: the full element list, or a change list against the full list
    /// the model last saw (see `ScreenListMemory`). A new task or instruction, a format reminder and the
    /// screen after a failed or refused step (`forceFull`) always carry the full list.
    private func screenText(_ observation: ScreenObservation, feedback: [String], forceFull: Bool) -> String {
        let full = forceFull || nextScreenInFull
        nextScreenInFull = false
        let visible = session.keepsEarlierScreens && contextTokens < Self.changeListTokenLimit
        return screenLists.render(observation, feedback: feedback, forceFull: full, baseVisible: visible).text
    }

    private func send(_ outgoing: Outgoing, observation: ScreenObservation, perceptionMs: Int, settleMs: Int? = nil,
                      openedEarly: [String] = [], didEarly: [String] = []) {
        var text: String
        switch outgoing {
        case .task:
            guard let instruction = unsentTaskInstruction else { return }
            lastScreenFingerprint = ScreenFingerprint.of(observation)
            let screen = screenText(observation, feedback: executor.takeFeedback(), forceFull: true)
            if let words = live?.words {
                text = TurnMessage.unfinishedTask(words, observation: screen, language: language, opened: openedEarly, did: didEarly,
                                                  dictated: dictationNote)
                live?.sent = words
                live?.hasNews = false
            } else {
                text = TurnMessage.task(instruction, observation: screen, language: language, opened: openedEarly, did: didEarly)
            }
        case .steer:
            guard let instruction = pendingSteer else { return }
            lastScreenFingerprint = ScreenFingerprint.of(observation)
            let screen = screenText(observation, feedback: executor.takeFeedback(), forceFull: true)
            text = TurnMessage.steer(instruction, observation: screen, language: language)
        case let .continuation(extraFeedback):
            // A step failed or was refused: the model may have misread the screen, so it gets the whole list.
            let stepFailed = drainedFailure != nil
            if let failure = drainedFailure, failedTurnsExhausted(failure, observation: observation) {
                pendingBatch = []
                say(.commandsKeptFailing(command: failure.command, error: failure.error))
                finishTask(.failed("a step kept failing"))
                return
            }
            let progress = progressNotes(for: observation, afterBatch: pendingBatch)
            pendingBatch = []
            if progress.stop {
                say(.stepsKeptRepeating)
                finishTask(.failed("your steps kept repeating without effect"))
                return
            }
            let feedback = executor.takeFeedback() + extraFeedback + progress.notes
            let screen = screenText(observation, feedback: feedback, forceFull: stepFailed)
            if let request = live {
                if request.isFinished || ahead != nil {
                    text = TurnMessage.finishedRequest(request.words, isCorrected: request.isCorrected, observation: screen,
                                                       language: language, dictated: dictationNote)
                    if ahead == nil {
                        live = nil
                    } else {
                        live?.sent = request.words
                        live?.hasNews = false
                    }
                } else {
                    text = TurnMessage.unfinishedContinuation(request.words, isMore: request.words != request.sent,
                                                              observation: screen, language: language, dictated: dictationNote)
                    heldWordsTold = SpokenCorrection.wordCount(dictation?.held ?? "")
                    live?.sent = request.words
                    live?.hasNews = false
                }
            } else {
                text = TurnMessage.continuation(observation: screen, language: language, added: added)
                if !added.isEmpty { stepCount = 0 }
                added = []
            }
        case let .formatReminder(problems):
            // The next batch acts on this screen: the done check and the settle compare with it.
            lastScreenFingerprint = ScreenFingerprint.of(observation)
            let screen = screenText(observation, feedback: executor.takeFeedback(), forceFull: true)
            text = TurnMessage.formatReminder(observation: screen, problems: problems, language: language)
        }

        text = takeShownFacts() + text + otherLanguageReminder
        if let unusedReply { text = TurnMessage.unusedReply(did: unusedReply) + text }
        switch outgoing {
        case .task, .steer:
            // Reminders and events need today's date; the screen has only the time.
            let dates = WidgetDates(language: .users, now: now())
            if case .task = outgoing { text = memory.news(now: now()) + text }
            let aboutSelf = describeSelf()
            if aboutSelf != toldAboutSelf, !aboutSelf.isEmpty { text = "<you>\n\(aboutSelf)\n</you>\n\n" + text }
            toldAboutSelf = aboutSelf
            let aboutUser = describeUser()
            if aboutUser != toldAboutUser { text = "<about-user>\n\(aboutUser.isEmpty ? "(nothing any more)" : aboutUser)\n</about-user>\n\n" + text }
            toldAboutUser = aboutUser
            text = "now: \(dates.string(now(), "EEEE")) \(Self.isoMinute(now())), \(TimeZone.current.identifier)\n\n" + text
        case .continuation, .formatReminder: break
        }

        Trace.note("asked the AI (\(ahead != nil ? "thinking ahead" : isStillTalking ? "mid-sentence" : "whole request"), "
                   + "\(Trace.wordCount(live?.words ?? "")) words so far, \(observation.elements.count) things on screen, "
                   + "looking took \(turn.perceptionMs ?? 0) ms)")
        do {
            try session.send(text: text, imageJPEG: observation.screenshotJPEG, priority: nil)
        } catch {
            screenLists.reset() // The model never got this screen.
            toldAboutSelf = ""
            toldAboutUser = ""
            if ahead != nil { dropAhead() } else { fail(with: error) } // Ahead: the request itself will say what is wrong.
            return
        }
        unusedReply = nil
        if ahead == nil { earlyCommand = nil }
        ahead?.isSent = true
        ahead?.app = frontmostBundleID()
        var gateScreen = observation
        gateScreen.screenshotJPEG = nil
        screenForGate = gateScreen

        switch outgoing {
        case .task:
            unsentTaskInstruction = nil
            earlyOpenings = nil
        case .steer: pendingSteer = nil
        case .continuation, .formatReminder: break
        }
        parser.reset()
        turn = TurnState(sentAt: ContinuousClock.now, perceptionMs: perceptionMs, settleMs: settleMs)
        batchFailure = nil // `takeFeedback()` above also ended the executor's dropping.
        outstandingTurns += 1
        conversationTurns += 1
        memory.modelWasTold()
        lastActivity = Date()
        setWorkingPhase(.thinking)
    }

    /// From now on Blinky answers in the language of these words.
    private func follow(_ words: String, source: InputSource) {
        let voice = settings().voiceLanguage
        language = .of(words, source: source, voice: voice)
        otherLanguageReminder = language == .users ? ReplyLanguage.reminder(for: words, source: source, voice: voice) : ""
    }

    /// Words for the user in a language they didn't use are not shown: the model writes them again. Only once in a
    /// task, because the user may have asked for that language.
    private func refusesLanguage(of action: Action) -> Bool {
        let words: String
        switch action {
        case let .say(text), let .confirm(text): words = text
        case let .annotate(drawing): words = [drawing.label, drawing.detail].compactMap { $0 }.joined(separator: " ")
        default: return false
        }
        guard !hasCorrectedLanguage, language.isWrong(words) else { return false }
        hasCorrectedLanguage = true
        let right = language == .georgian ? "in Georgian" : "in the reply language, not in Georgian"
        agentLog.info("Refused words in the wrong language")
        turn.hadValidOutput = true
        turn.invalid.append("the user did not see '\(action.shortDescription.truncatedForDisplay(80))': it is in the wrong language. If it was "
                            + "meant for them, write it again \(right), or as it was if they asked for that language; leave out notes to yourself")
        halt(command: action.shortDescription.truncatedForDisplay(40), error: "wrong language")
        return true
    }

    /// In `.auto` mode a screenshot is taken up front only when the model asked for one.
    nonisolated static func screenshotUpFront(policy: ScreenshotPolicy, modelAsked: Bool) -> Bool {
        switch policy {
        case .always: return true
        case .never: return false
        case .auto: return modelAsked
        }
    }

    /// Whether the message for `observation` should carry a screenshot.
    /// `.auto`: when the model asked, Accessibility is unavailable, or the element list (menu bar
    /// excluded) is sparser than `sparseThreshold` — typical of games, canvases and some web apps.
    nonisolated static func needsScreenshot(policy: ScreenshotPolicy, modelAsked: Bool, observation: ScreenObservation,
                                            sparseThreshold: Int) -> Bool {
        switch policy {
        case .always: return true
        case .never: return false
        case .auto:
            if modelAsked || !observation.accessibilityAvailable { return true }
            let count = observation.elements.reduce(0) { $1.isMenuBarItem ? $0 : $0 + 1 }
            return count < sparseThreshold
        }
    }

    // MARK: Stream events

    private struct TurnState {
        var sentAt: ContinuousClock.Instant?
        var perceptionMs: Int?
        /// Time spent looking again after the first look, until the screen showed the last batch's effect.
        var settleMs: Int?
        var firstTokenMs: Int?
        var firstActionMs: Int?
        /// Text deltas arrived for the current message (so its full `assistant` copy must not run again).
        var deltasInMessage = false
        var sawDone = false
        var sawLook = false
        var wantScreenshot = false
        var sawUIAction = false
        /// Any command.
        var hadValidOutput = false
        var invalid: [String] = []
        /// Lines that are no commands. The user doesn't get them.
        var prose: [String] = []
        /// A command other than those that end a reply.
        var hadAction = false
        /// Text of a CLI-generated (`<synthetic>`) message, usually an error notice.
        var syntheticText: String?
        /// The text of a `confirm` that is the latest command touching the UI: it stands in for the risk
        /// gate's question about the next command when it names the same step (`RiskGate.covers`).
        var lastConfirm: String?
        /// `done` or `look` ended the batch: later lines are not run (`look` means "show me first").
        var closedBy: String?
        /// `unfinished` ended it: what is left to do once the user has done their part.
        var left: String?
        var ignoredAfterEnd = 0
        /// Lines of tool-call markup in the reply (`isMarkup`).
        var markupLines = 0
        /// The reply was stopped there (`cutRunawayReply`): its result says "interrupted", and is no failure.
        var wasCut = false
        /// The app began to type what the user dictates while this reply was on its way: its commands are left out.
        var isOvertaken = false
        /// A line was refused before it ran (a missing id, an unterminated quote, an invalid line after
        /// commands): later lines are not run, since they were planned on it.
        var halted = false
        /// Short descriptions of the lines not run because of `halted`.
        var notRun: [String] = []
        /// The target of an `open` in this batch: later commands probably go to that app.
        var openedApp: String?
        /// No command touching the UI came after that `open`. A later click or key may hand off to another
        /// app on purpose (Calendar's Join opens Zoom), so only then must the opened app be in front.
        var openIsLastUI = false
        /// The opened app the done check expects in front.
        var doneCheckApp: String? { openIsLastUI ? openedApp : nil }
        /// The commands of this turn that touch the UI (for spotting a batch that repeats without effect).
        var uiActions: [Action] = []

        var ending: ConversationMemory.Ending { left.map { .waiting($0.isEmpty ? "the rest, after the user has done their part" : $0) } ?? .finished }
    }

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .messageStart:
            guard acceptingStream else { return }
            parser.reset()
            turn.deltasInMessage = false
        case let .textDelta(text):
            guard acceptingStream else { return }
            turn.deltasInMessage = true
            noteFirstToken()
            process(parser.feed(text))
            turn.markupLines += parser.takeMarkupLines()
            if turn.markupLines >= Self.runawayMarkupLines, ahead == nil { cutRunawayReply() }
        case .messageStop:
            guard acceptingStream else { return }
            process(parser.finish())
        case let .assistant(text, synthetic):
            guard acceptingStream else { return }
            if synthetic {
                turn.syntheticText = text
            } else if !turn.deltasInMessage, !text.isEmpty {
                // Partial messages are missing: run the complete message instead.
                noteFirstToken()
                process(parser.feed(text))
                process(parser.finish())
            }
        case let .result(result):
            handleResult(result)
        case .initialized, .blockStart, .controlResponse, .controlRequest, .other:
            break
        }
    }

    private func noteFirstToken() {
        guard turn.firstTokenMs == nil else { return }
        turn.firstTokenMs = Self.elapsedMilliseconds(since: turn.sentAt)
        Trace.note("AI began to answer after \(turn.firstTokenMs ?? 0) ms")
    }

    private func process(_ results: [ParseResult]) {
        for result in results {
            guard acceptingStream else { return } // A callback may have stopped or steered us.
            if let ahead {
                // Only harmless commands from the very start of the reply don't wait for the end of the sentence.
                guard ahead.held.isEmpty, case let .action(action) = result, InstantCommands.isHarmless(action) else {
                    self.ahead?.held.append(result)
                    continue
                }
                self.ahead?.did.append(action.shortDescription)
            }
            if turn.wasCut || turn.isOvertaken { continue }
            switch result {
            case let .action(.dictate(text)): Trace.note("AI: dictate (starts with \(text.count) characters)")
            case let .action(action): Trace.note("AI: \(Trace.name(of: action))")
            case .prose: Trace.note("AI: words that are no command")
            case .invalid: Trace.note("AI: a line that could not be run")
            }
            if let closedBy = turn.closedBy {
                if closedBy == "dictate", case .action(.done) = result { continue }
                turn.ignoredAfterEnd += 1
                agentLog.info("Ignored a line after \(closedBy, privacy: .public)")
                continue
            }
            switch result {
            case .action(.done):
                turn.hadValidOutput = true
                turn.sawDone = true
                turn.closedBy = "done"
            case .action(.bye):
                turn.hadValidOutput = true
                turn.sawDone = true
                turn.closedBy = "bye"
                // While they are still talking it isn't their last word.
                userSaidGoodbye = !isStillTalking
            case let .action(.unfinished(left)):
                turn.hadValidOutput = true
                turn.sawDone = true
                turn.left = left
                turn.closedBy = "unfinished"
            case let .action(.dictate(text)):
                if turn.halted {
                    turn.notRun.append(Action.dictate(text).shortDescription)
                } else if live == nil || batchFailure != nil {
                    // The sentence is over: it is all in the request, and this is just text to type.
                    if !text.isEmpty { enqueue(.type(text)) }
                } else {
                    if turn.sawUIAction, dictation != nil {
                        // The commands before it in this reply moved the cursor: another text begins.
                        stopDictating()
                        dictation = nil
                    }
                    startDictating(with: text)
                    turn.hadValidOutput = true
                    turn.sawDone = true
                    turn.closedBy = "dictate"
                }
            case let .action(.untype(text)):
                turn.hadValidOutput = true
                if turn.halted {
                    turn.notRun.append(Action.untype(text).shortDescription)
                } else if !takeBackDictated(text) {
                    let problem = "the dictated text doesn't end with these words; change the text with the other commands"
                    turn.invalid.append("could not run 'untype': \(problem)")
                    halt(command: Action.untype(text).shortDescription, error: problem)
                }
            case let .action(.look(screenshot)):
                turn.hadValidOutput = true
                turn.sawLook = true
                turn.wantScreenshot = turn.wantScreenshot || screenshot
                turn.closedBy = "look"
            case let .action(action):
                if turn.halted {
                    turn.notRun.append(action.shortDescription)
                } else if batchFailure == nil, let problem = ElementTargetCheck.problem(for: action, in: screenForGate) {
                    turn.hadValidOutput = true // A command, just not one that can run: no format reminder.
                    turn.invalid.append("could not run '\(action.shortDescription)': \(problem)")
                    halt(command: action.shortDescription, error: problem)
                } else if !refusesLanguage(of: action) {
                    enqueue(action)
                }
            case let .prose(text):
                if turn.halted {
                    turn.notRun.append(text.truncatedForDisplay(40))
                } else {
                    // Mostly the model thinking aloud. Whether it was an answer shows at the end (`turnDrained`).
                    turn.prose.append(text)
                }
            case let .invalid(line, reason):
                turn.invalid.append("could not run '\(line)': \(reason)")
                // Later lines may depend on this one: a half-typed message must not be sent by the next
                // `key enter`, and a step missing from the middle of a batch leaves the rest aimed wrong.
                if !turn.halted, turn.sawUIAction || reason == ActionParser.unterminatedQuoteReason {
                    halt(command: line.truncatedForDisplay(40), error: reason)
                }
            }
        }
    }

    /// Stops running the rest of the turn's lines and refuses its `done`.
    /// So many lines of tool-call markup, and the reply is cut: the model has no tools here, and once it
    /// starts on these it can repeat them for a long time while the user waits.
    static let runawayMarkupLines = 3

    /// The reply ends here, with the commands it had so far: the rest of it is not waited for.
    private func cutRunawayReply() {
        guard !turn.wasCut else { return }
        turn.wasCut = true
        agentLog.info("Cut a reply that ran off into markup")
        if turn.closedBy == nil {
            turn.invalid.append("your reply ran off into markup that is no command, so it was cut there; write command lines only")
        }
        session.interrupt()
    }

    private func halt(command: String, error: String) {
        turn.halted = true
        if batchFailure == nil { batchFailure = (command, error) }
    }

    private func enqueue(_ action: Action) {
        turn.hadValidOutput = true
        turn.hadAction = true
        if batchFailure != nil {
            // A command failed: the executor drops this one and reports it with the rest of the batch.
            executor.enqueue(action)
            return
        }
        if action.touchesUI {
            turn.sawUIAction = true
            turn.uiActions.append(action)
        }
        if turn.firstActionMs == nil { turn.firstActionMs = Self.elapsedMilliseconds(since: turn.sentAt) }
        // The prompt asks for `confirm` right before anything outward-facing or destructive; when the
        // model left it out, or its confirm names something else, ask the user anyway. A confirm over 200
        // characters scrolls in the bubble, so the words that matter could sit out of sight: it covers nothing.
        if let question = RiskGate.riskQuestion(for: action, screen: screenForGate, openedApp: turn.openedApp),
           !(turn.lastConfirm.map { $0.count <= 200 && RiskGate.covers($0, question) } ?? false) {
            executor.enqueueQuestion(question.text)
        }
        switch action {
        case let .confirm(text):
            turn.lastConfirm = text
        case let .open(target, _):
            turn.openedApp = target
            turn.openIsLastUI = true
            turn.lastConfirm = nil
        default:
            if action.touchesUI {
                turn.lastConfirm = nil
                turn.openIsLastUI = false
            }
        }
        executor.enqueue(action)
        setWorkingPhase(.acting)
    }

    private func handleResult(_ result: TurnResult) {
        guard outstandingTurns > 0 else { return }
        lastActivity = Date()
        if let tokens = result.conversationTokens, tokens > 0 { contextTokens = tokens }
        if ignoredTurns > 0 {
            // The result of a turn we interrupted.
            outstandingTurns -= 1
            ignoredTurns -= 1
            if ignoredTurns == 0, steerAwaitsInterruptedResult { sendPendingSteer() }
            return
        }
        if ahead != nil {
            ahead?.result = result // Whatever is left in the parser is judged with it, in `useAhead`.
            return
        }
        let wasCut = turn.wasCut
        Trace.note("AI finished its reply after \(Self.elapsedMilliseconds(since: turn.sentAt) ?? 0) ms\(ahead != nil ? " (kept for the end of the sentence)" : "")")
        if wasCut {
            parser.reset()
        } else if result.terminalReason == TurnResult.outputLimitReason {
            // The reply stopped at the output limit mid-line: running that line would run a cut-off command
            // (`click #1` of `click #12`, `type "hello wor`).
            let cutOff = parser.pending.trimmingCharacters(in: .whitespacesAndNewlines)
            parser.reset()
            if !cutOff.isEmpty {
                turn.invalid.append("your reply was cut off at the output limit, so its last line '\(cutOff)' was not run; keep replies short")
            }
        } else if result.isError {
            // The task ends: a half-received last line must not run.
            parser.reset()
        } else {
            process(parser.finish())
        }
        outstandingTurns -= 1
        let finished = turn
        let gen = generation

        // A CLI notice (e.g. "API Error: …") instead of any model output is a failure even if the
        // result isn't flagged as one.
        let onlyCLINotice = !(finished.syntheticText ?? "").isEmpty && !finished.hadValidOutput && finished.invalid.isEmpty
        if result.isError && !wasCut || onlyCLINotice {
            failTurn(result, syntheticText: finished.syntheticText)
            return
        }

        let metrics = TurnMetrics(firstTokenMs: finished.firstTokenMs, firstActionMs: finished.firstActionMs,
                                  turnMs: Self.elapsedMilliseconds(since: finished.sentAt),
                                  perceptionMs: finished.perceptionMs, settleMs: finished.settleMs)
        lastMetrics = metrics
        ui.agentMetrics(metrics)

        Task { [weak self, executor] in
            await executor.drain()
            self?.turnDrained(finished, generation: gen)
        }
    }

    /// Every command of the finished turn ran: decide whether to finish, pause or continue.
    private func turnDrained(_ finished: TurnState, generation gen: Int) {
        guard gen == generation else { return }
        if dictationIsLive, dictationApp == nil {
            dictationApp = .some(frontmostBundleID())
            dictationAppSince = time.now()
        }
        // Read live: a command can fail during the drain, after `finished` was copied.
        let failure = batchFailure
        drainedFailure = nil
        if failure == nil, finished.sawUIAction {
            consecutiveFailedTurns = 0
            lastFailure = nil
        }
        // Nothing but sentences: an answer in the wrong form, or thoughts without the steps. The user hears nothing of
        // it before the model has had a chance to say which. After real steps, a remark next to `done` is just dropped.
        let onlyProse = !finished.prose.isEmpty && !finished.hadAction && finished.invalid.isEmpty && !finished.sawLook && live == nil
            && (!finished.sawDone || finished.closedBy == "done" && memory.hasNothingToShow)
        if onlyProse, formatRetries > 0 {
            // It insists: these are its words for the user.
            let words = finished.prose.joined(separator: " ")
            if language.isWrong(words) { say(.unreadableReply) } else {
                memory.said(words)
                ui.agentSaid(words)
            }
            finishTask()
            return
        }
        let onlyInvalid = onlyProse || !finished.invalid.isEmpty && !finished.hadValidOutput
        let goesOn = (failure != nil && !onlyInvalid) || finished.sawUIAction || finished.sawLook
            || (onlyInvalid && formatRetries < 1)
        // With more of the request to come, `done` (or a reply without steps) only means "done so far".
        let isDoneSoFar = live != nil && !onlyInvalid && (finished.sawDone && failure == nil || !goesOn)
        if isDoneSoFar, live?.hasNews == false {
            live?.isWaiting = true
            pendingBatch = []
            setWorkingPhase(.thinking)
            ui.agentActivity(nil)
            waitForMoreWords()
            return
        }
        if finished.sawDone, failure == nil, !isDoneSoFar, !onlyProse {
            // `unfinished` claims no effect to check.
            let needsLook = !hasLookedAtResult && DoneCheck.needsLook(after: finished.uiActions)
            if finished.left == nil, executor.mayHaveUnfinishedStep || finished.sawUIAction && (needsLook
               || DoneCheck.needsCheck(lastUIAction: finished.uiActions.last, openedApp: finished.doneCheckApp,
                                       focused: screenForGate?.elements.first(where: \.focused))) {
                verifyDone(finished, needsLook: needsLook, generation: gen)
            } else {
                finishTask(finished.ending)
            }
            return
        }
        let proseNote = "the user did not see '\(finished.prose.joined(separator: " ").truncatedForDisplay(120))': it is not a command. If it answers "
            + "them, write it as `say`; if it was a note to yourself, write the commands instead"
        let problems = (onlyProse ? [proseNote] : finished.invalid) + Self.skippedLineNotes(finished, failure: failure)
        guard goesOn || isDoneSoFar else {
            if onlyInvalid { say(.unreadableReply) }
            // Only say/annotations: the model answered.
            finishTask(onlyInvalid ? .failed("your reply could not be run") : .finished)
            return
        }
        let current = settings()
        guard stepCount < current.maxStepsPerTask else {
            say(.stepLimit(stepCount))
            needsHistory = true
            // "keep going" should still hear what the last batch did.
            finishTask(.stepLimit, keepFeedback: true)
            return
        }
        stepCount += 1
        let outgoing: Outgoing
        if onlyInvalid {
            formatRetries += 1
            outgoing = .formatReminder(problems: problems)
        } else {
            outgoing = .continuation(extraFeedback: problems)
            // Judged with the screen read after the batch (`failedTurnsExhausted`), when it goes out.
            drainedFailure = failure
        }
        pendingBatch = finished.uiActions
        let batchEnded = ContinuousClock.now
        let firstLookMs = finished.sawUIAction ? max(0, current.settleDelayMs) : 0
        // Look again while the screen looks unchanged, unless nothing in the batch would show, a command
        // failed (the model hears about that anyway), or the element tree can't show the effect (a point
        // click or drag on a canvas, a sparse screen where pixels matter): those looks would only run to the cap.
        let sparse = screenForGate.map {
            Self.needsScreenshot(policy: .auto, modelAsked: false, observation: $0, sparseThreshold: current.sparseElementThreshold)
        } ?? true
        let settle = !onlyInvalid && failure == nil && SettleTracker.expectsVisibleChange(finished.uiActions)
            && SettleTracker.treeCanShowEffect(of: finished.uiActions, actedOnSparseScreen: sparse)
            ? (plan: continuationSettlePlan(after: finished.uiActions), batchEnded: batchEnded) : nil
        let time = self.time
        lookTask = Task { [weak self] in
            if firstLookMs > 0 {
                // Let the UI catch up before looking; a stop or steer abandons this via the generation.
                try? await time.sleep(.milliseconds(firstLookMs))
            }
            guard let self, gen == self.generation else { return }
            await self.observeAndSend(outgoing, wantScreenshot: finished.wantScreenshot, generation: gen, settle: settle)
        }
    }

    /// Feedback about lines of the turn that were not run: after a refused line, and after `done` or `look`.
    private static func skippedLineNotes(_ finished: TurnState, failure: (command: String, error: String)?) -> [String] {
        var notes: [String] = []
        if !finished.notRun.isEmpty {
            notes.append("\(finished.notRun.count) later line(s) were not run because an earlier one could not run: "
                         + finished.notRun.prefix(5).joined(separator: "; "))
        }
        if finished.ignoredAfterEnd > 0, let closedBy = finished.closedBy {
            let advice = closedBy == "look" ? ": write commands after you see the new screen" : ""
            notes.append("\(finished.ignoredAfterEnd) line(s) after \(closedBy) were not run\(advice)")
        }
        if finished.sawDone, let failure {
            notes.append("your done was not accepted because “\(failure.command)” did not run; check the screen: if the "
                         + "earlier commands already did the task, reply with done alone; don't repeat a step that may have worked")
        }
        return notes
    }

    // MARK: Checking done

    /// A `done` after a click, Return or app `open`: look until the screen shows the effect (or a short
    /// timeout), then finish, or tell the model once why the done was not accepted. This is the turn's
    /// only settle: the first look comes `settleDelayMs` after the batch, and the timeout counts from there too.
    private func verifyDone(_ finished: TurnState, needsLook: Bool, generation gen: Int) {
        let current = settings()
        let before = lastScreenFingerprint
        let batchEnded = ContinuousClock.now
        let firstLookMs = max(0, current.settleDelayMs)
        let lastUIAction = finished.uiActions.last
        let openedApp = finished.doneCheckApp
        // The app the executor's `open` actually brought forward: matched by pid, whatever its localized name.
        let openedPID = openedApp == nil ? nil : executor.openedAppPID
        let focused = screenForGate?.elements.first(where: \.focused)
        let threshold = current.sparseElementThreshold
        let plan = SettleTracker.Plan(recheckWaits: [doneCheckInterval], quiet: nil, cap: doneCheckTimeout)
        func refusal(_ observation: ScreenObservation) -> String? {
            DoneCheck.refusal(lastUIAction: lastUIAction, before: before, after: observation, openedApp: openedApp,
                              openedPID: openedPID, focused: focused, sparseThreshold: threshold)
        }
        let time = self.time
        lookTask = Task { [weak self] in
            if firstLookMs > 0 { try? await time.sleep(.milliseconds(firstLookMs)) }
            guard let self, gen == self.generation else { return }
            let unfinished = await self.unfinishedStep()
            guard gen == self.generation else { return }
            if unfinished == nil, !finished.sawUIAction { return self.finishTask(finished.ending) }
            guard let check = await self.settle(plan, baseline: before, batchEnded: batchEnded, first: nil, generation: gen,
                                                goal: { refusal($0) == nil }) else { return }
            guard let refusal = unfinished ?? refusal(check.observation) else {
                guard needsLook, self.stepCount < current.maxStepsPerTask else { return self.finishTask(finished.ending) }
                self.lookAtResult(finished, batchEnded: batchEnded, generation: gen)
                return
            }
            guard self.doneRefusals == 0 else {
                self.say(.uncertain)
                self.finishTask(.failed("not sure the last step worked")) // also drops the batch's feedback, so it can't reach the next task
                return
            }
            self.doneRefusals += 1
            self.stepCount += 1
            self.pendingBatch = [] // The refusal already says nothing changed.
            let feedback = ["You wrote done, but \(refusal). Look at the screen: if the task already took effect, reply "
                            + "with done alone; otherwise try another way. Don't repeat a send or submit that may have worked."]
            let outgoing = Outgoing.continuation(extraFeedback: feedback + finished.invalid
                                                 + Self.skippedLineNotes(finished, failure: nil))
            if Self.needsScreenshot(policy: current.screenshotPolicy, modelAsked: false, observation: check.observation,
                                    sparseThreshold: current.sparseElementThreshold) {
                // The check looked without a screenshot; this message should carry one.
                await self.observeAndSend(outgoing, wantScreenshot: false, generation: gen)
            } else {
                let readMs = Self.milliseconds(check.lastReadStarted.duration(to: ContinuousClock.now))
                self.send(outgoing, observation: check.observation, perceptionMs: readMs)
            }
        }
    }

    /// Polls the executor while a page is still on its way.
    private func unfinishedStep() async -> String? {
        guard executor.mayHaveUnfinishedStep else { return nil }
        let gen = generation
        let deadline = ContinuousClock.now + unfinishedStepTimeout
        while let step = await executor.unfinishedStep() {
            guard step.mayStillCome, gen == generation, ContinuousClock.now < deadline else { return step.problem }
            try? await Task.sleep(for: doneCheckInterval)
        }
        return nil
    }

    /// Shows the model the screen once more: it wrote `done` before it could see what its steps did.
    private func lookAtResult(_ finished: TurnState, batchEnded: ContinuousClock.Instant, generation gen: Int) {
        hasLookedAtResult = true
        stepCount += 1
        pendingBatch = [] // Whether something changed has been checked already.
        let plan = continuationSettlePlan(after: finished.uiActions)
        lookTask = Task { [weak self] in
            guard let self, gen == self.generation else { return }
            await self.observeAndSend(.continuation(extraFeedback: [DoneCheck.lookRequest]), wantScreenshot: false, generation: gen,
                                      settle: (plan: plan, batchEnded: batchEnded))
        }
    }

    /// Ends the task. The executor's leftover feedback (results, failures, skip notes) is dropped so it can't
    /// reach an unrelated next task's first screen, unless `keepFeedback` (the step-limit pause, where
    /// "keep going" continues the same work).
    private func finishTask(_ ending: ConversationMemory.Ending = .finished, keepFeedback: Bool = false) {
        if !keepFeedback { _ = executor.takeFeedback() }
        sayWhatWasShown()
        endTask(ending)
        if case .waiting = ending { needsHistory = true }
        executor.isPaused = false
        let next = added.joined(separator: "; ")
        forgetSpeech()
        phase = .idle
        ui.agentActivity(nil)
        // Asked for while this task was running, and not passed on to it yet.
        if !next.isEmpty { startTask(next) } else if userSaidGoodbye { ui.agentSaidGoodbye() }
        userSaidGoodbye = false
    }

    // MARK: Failures

    private func failTurn(_ result: TurnResult, syntheticText: String?) {
        let synthetic = syntheticText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An API model (HTTPModelSession): its message names the provider and what to fix. Provider details
        // in it ("requested 140123 tokens", "authorization") must not turn it into a Claude Code sign-in error.
        if result.terminalReason == TurnResult.modelAPIErrorReason {
            let text = (result.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            endTaskWithError(text.isEmpty ? (synthetic.isEmpty ? "The model returned an error" : synthetic) : text)
            return
        }
        let lowered = synthetic.lowercased()
        let isAuth = result.looksLikeAuthError || lowered.contains("login") || lowered.contains("log in")
            || lowered.contains("auth")
        let message: String
        let apiKeyText = [result.text ?? "", synthetic].first { $0.localizedCaseInsensitiveContains("api key") }
        if isAuth, let apiKeyText, !apiKeyText.isEmpty {
            // An API model (MiniMax, …): its own message names the provider and where to fix the key.
            message = apiKeyText.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if isAuth {
            message = "Claude Code rejected its sign-in. Open Terminal, run claude, and sign in again."
        } else if let text = result.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            message = text
        } else if !synthetic.isEmpty {
            message = synthetic
        } else {
            message = "Claude returned an error"
        }
        endTaskWithError(message)
    }

    private func fail(with error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        endTaskWithError(message)
    }

    private func endTaskWithError(_ message: String) {
        endTask(.failed(message))
        memory.modelForgot() // It may not have kept the turn that failed.
        forgetSpeech()
        generation += 1
        cancelLook()
        executor.cancelAll()
        _ = executor.takeFeedback()
        executor.isPaused = false
        clearSteer()
        unsentTaskInstruction = nil
        taskAwaitsCLI = false
        phaseBeforeConfirm = nil
        ui.agentError(message)
        phase = .error(message)
        ui.agentActivity(nil)
    }

    private func sessionTerminated(_ stderrTail: String?) {
        outstandingTurns = 0 // Nothing left to interrupt.
        ignoredTurns = 0
        dropAhead()
        resetConversation()
        launchSettings = nil
        guard phase.isBusy else { return }
        var message = "Claude Code stopped unexpectedly."
        if let tail = stderrTail?.trimmingCharacters(in: .whitespacesAndNewlines), !tail.isEmpty {
            message += " " + String(tail.suffix(400))
        }
        endTaskWithError(message)
    }

    // MARK: Helpers

    /// Forget the turn counters of the previous CLI process (after a restart or exit). Callers only
    /// do this while no task is mid-flight (it is ending, or a new one is starting).
    private func resetConversation() {
        screenLists.reset()
        toldAboutSelf = ""
        toldAboutUser = ""
        nextScreenInFull = false
        conversationTurns = 0
        contextTokens = 0
        needsHistory = false
        lastActivity = nil
        memory.modelForgot()
        unusedReply = nil
        awaitsUnusedTurn = false
        outstandingTurns = 0
        ignoredTurns = 0
    }

    /// Sets a working phase, or records it to restore after a confirmation. A pause stays until
    /// `userResumed()` (or a steer) moves on.
    private func setWorkingPhase(_ newPhase: AgentPhase) {
        guard ahead == nil else { return } // Nobody is to notice.
        switch phase {
        case .paused: break
        case .confirming: phaseBeforeConfirm = newPhase
        default: phase = newPhase
        }
    }

    static func sameLaunchSettings(_ a: AgentSettings, _ b: AgentSettings) -> Bool {
        a.model == b.model && a.effort == b.effort && a.customInstructions == b.customInstructions
            && a.claudePath == b.claudePath
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant?) -> Int? {
        start.map { milliseconds($0.duration(to: ContinuousClock.now)) }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }
}

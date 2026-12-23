import CoreGraphics
import Foundation

// MARK: - Shared value types

public enum AgentPhase: Equatable, Sendable {
    case idle
    /// Launching / connecting to the Claude CLI.
    case starting
    /// Waiting for the model's first tokens.
    case thinking
    /// Running commands (the model may still be streaming).
    case acting
    /// Waiting for the user to approve a `confirm`.
    case confirming
    /// The user took over the mouse/keyboard; actions are paused.
    case paused
    case error(String)

    public var isBusy: Bool {
        switch self {
        case .starting, .thinking, .acting, .confirming, .paused: return true
        case .idle, .error: return false
        }
    }
}

public enum InputSource: Sendable, Equatable {
    case typed, voice
}

public enum ScreenshotPolicy: String, Sendable, CaseIterable, Equatable {
    /// Attach a screenshot on the first look at a task, when the element list is sparse,
    /// and whenever the model asks for one.
    case auto
    case always
    case never
}

/// A snapshot of the settings the agent loop needs, read at the start of each turn.
public struct AgentSettings: Sendable, Equatable {
    public var model: String
    public var effort: String
    public var maxStepsPerTask: Int
    public var screenshotPolicy: ScreenshotPolicy
    public var customInstructions: String
    /// Path to the `claude` binary; empty = auto-detect.
    public var claudePath: String
    /// Pause after a batch of UI commands before the first look, so the UI can update. If that look still
    /// shows the screen the batch acted on, the loop looks again for a short while (see `SettleTracker`).
    public var settleDelayMs: Int
    /// In `.auto` screenshot mode, attach a screenshot when fewer elements than this were found.
    public var sparseElementThreshold: Int
    /// Run simple requests ("open Safari", "new tab") without a model turn (see `InstantCommands`).
    public var instantCommands: Bool
    /// The English name of the language the user has set for talking to Blinky, so spoken requests are answered in it
    /// (see `ReplyLanguage`). nil when it is detected.
    public var voiceLanguage: String?

    public init(model: String = "haiku", effort: String = "low", maxStepsPerTask: Int = 40,
                screenshotPolicy: ScreenshotPolicy = .auto, customInstructions: String = "",
                claudePath: String = "", settleDelayMs: Int = 120, sparseElementThreshold: Int = 12,
                instantCommands: Bool = true, voiceLanguage: String? = nil) {
        self.voiceLanguage = voiceLanguage
        self.instantCommands = instantCommands
        self.model = model
        self.effort = effort
        self.maxStepsPerTask = maxStepsPerTask
        self.screenshotPolicy = screenshotPolicy
        self.customInstructions = customInstructions
        self.claudePath = claudePath
        self.settleDelayMs = settleDelayMs
        self.sparseElementThreshold = sparseElementThreshold
    }
}

/// What we know about the local Claude Code CLI.
public struct ClaudeStatus: Sendable, Equatable {
    public var cliPath: String?
    public var version: String?
    public var loggedIn: Bool
    /// e.g. "claude.ai", "api_key", "none".
    public var authMethod: String?
    /// Human-readable detail or error.
    public var detail: String?

    public init(cliPath: String? = nil, version: String? = nil, loggedIn: Bool = false,
                authMethod: String? = nil, detail: String? = nil) {
        self.cliPath = cliPath
        self.version = version
        self.loggedIn = loggedIn
        self.authMethod = authMethod
        self.detail = detail
    }

    public var isInstalled: Bool { cliPath != nil }
}

/// Latency numbers for the most recent model turn.
public struct TurnMetrics: Sendable, Equatable {
    /// Message sent → first streamed token.
    public var firstTokenMs: Int?
    /// Message sent → first command started executing.
    public var firstActionMs: Int?
    /// Message sent → turn result.
    public var turnMs: Int?
    /// Time spent building the observation that started this turn.
    public var perceptionMs: Int?
    /// Time spent looking again after the first look, until the screen showed the previous batch's effect
    /// (or the wait ran out). nil when the first look was used.
    public var settleMs: Int?

    public init(firstTokenMs: Int? = nil, firstActionMs: Int? = nil, turnMs: Int? = nil, perceptionMs: Int? = nil,
                settleMs: Int? = nil) {
        self.firstTokenMs = firstTokenMs
        self.firstActionMs = firstActionMs
        self.turnMs = turnMs
        self.perceptionMs = perceptionMs
        self.settleMs = settleMs
    }
}

// MARK: - Component protocols (implemented in the app target, mocked in tests)

/// Builds `<screen>` observations.
@MainActor
public protocol Perceiving: AnyObject {
    /// Snapshot of the frontmost app. Should usually finish within ~250 ms.
    func observe(includeScreenshot: Bool) async -> ScreenObservation
    /// A snapshot that carries a screenshot only when `needsScreenshot` says the element list isn't
    /// enough (sparse, or no Accessibility), and Screen Recording is available. Implementations should
    /// decide right after reading the tree and capture in the same pass, for the display and canvas
    /// already worked out (any frame since the pass started will do), instead of observing twice.
    /// `needsScreenshot` is pure and may be called on any thread. The default implementation observes
    /// a second time with a screenshot.
    func observe(screenshotIf needsScreenshot: @escaping @Sendable (ScreenObservation) -> Bool) async -> ScreenObservation
    /// `observe(includeScreenshot:)`, or with `wholeDisplay` a canvas (and screenshot) covering the whole display,
    /// never cropped to the front window: for a screenshot the model asked for, since what it looks for may lie
    /// outside the window (the Dock, a menu bar extra, another app). The default ignores `wholeDisplay`.
    func observe(includeScreenshot: Bool, wholeDisplay: Bool) async -> ScreenObservation
    /// `observe(screenshotIf:)`, with `wholeDisplay` as in `observe(includeScreenshot:wholeDisplay:)`.
    func observe(screenshotIf needsScreenshot: @escaping @Sendable (ScreenObservation) -> Bool,
                 wholeDisplay: Bool) async -> ScreenObservation
}

extension Perceiving {
    @MainActor
    public func observe(includeScreenshot: Bool, wholeDisplay: Bool) async -> ScreenObservation {
        await observe(includeScreenshot: includeScreenshot)
    }

    @MainActor
    public func observe(screenshotIf needsScreenshot: @escaping @Sendable (ScreenObservation) -> Bool,
                        wholeDisplay: Bool) async -> ScreenObservation {
        await observe(screenshotIf: needsScreenshot)
    }

    @MainActor
    public func observe(screenshotIf needsScreenshot: @escaping @Sendable (ScreenObservation) -> Bool) async -> ScreenObservation {
        let first = await observe(includeScreenshot: false)
        guard first.screenshotJPEG == nil, first.screenRecordingAvailable, needsScreenshot(first) else { return first }
        return await observe(includeScreenshot: true)
    }
}

/// Runs actions in order, one at a time.
///
/// When a command that touches the UI fails, or the user declines a confirmation, the executor drops
/// the rest of the queue and every action enqueued after it until `takeFeedback` or `cancelAll`, and
/// reports what it skipped in the feedback (see `BatchDrop`). It still calls `executorDidFail`.
/// Something a command began that hasn't happened.
public struct UnfinishedStep: Equatable, Sendable {
    public var problem: String
    /// It may still come by itself (a page that is loading).
    public var mayStillCome: Bool

    public init(_ problem: String, mayStillCome: Bool) {
        self.problem = problem
        self.mayStillCome = mayStillCome
    }
}

@MainActor
public protocol ActionExecuting: AnyObject {
    var delegate: ActionExecutorDelegate? { get set }
    /// While true, the queue waits (user took over the mouse/keyboard).
    var isPaused: Bool { get set }
    /// Queue an action behind those already queued. Returns immediately. Control actions
    /// (`look`, `done`) are ignored by the executor; the agent loop handles them.
    func enqueue(_ action: Action)
    /// Queues Blinky's own question about the action queued next. It takes the place of a `confirm` right before it, so
    /// that the user is asked once.
    func enqueueQuestion(_ text: String)
    /// Suspends until every queued action has finished (or the queue was cancelled).
    func drain() async
    /// Drops queued actions and abandons the one in flight as soon as possible.
    func cancelAll()
    /// A new task begins: what the user approved in the last one doesn't count for it.
    func forgetApprovals()
    /// Results and errors since the last call, for the next `<screen>`'s feedback section.
    func takeFeedback() -> [String]
    /// The pid of the app the batch's last `open` brought (or was bringing) to the front, until
    /// `takeFeedback` or `cancelAll`; nil when no `open` ran or it opened nothing with a pid.
    var openedAppPID: Int32? { get }
    /// Something the last commands began may not have happened yet: a page was opened, an address typed. Worth asking `unfinishedStep`.
    var mayHaveUnfinishedStep: Bool { get }
    /// What is still missing, read from the app itself right now ("the address is typed but not opened"); nil when nothing is.
    func unfinishedStep() async -> UnfinishedStep?
}

extension ActionExecuting {
    public func enqueueQuestion(_ text: String) { enqueue(.confirm(text)) }
    public func forgetApprovals() {}
    public var openedAppPID: Int32? { nil }
    public var mayHaveUnfinishedStep: Bool { false }
    public func unfinishedStep() async -> UnfinishedStep? { nil }
}

@MainActor
public protocol ActionExecutorDelegate: AnyObject {
    func executorWillPerform(_ action: Action, description: String)
    func executorDidFail(_ action: Action, error: String)
    /// For `confirm`: return true to continue. Returning false makes the executor cancel the rest of the queue.
    func executorNeedsConfirmation(_ message: String) async -> Bool
    /// For `say`.
    func executorDidSay(_ text: String)
    /// For `explain`: `words` are being written on the screen.
    func executorDidExplain(_ words: String)
    /// For `show`: the card is ready.
    func executorDidShow(_ widget: BlinkyWidget, for request: WidgetRequest)
}

/// The user-facing surface the agent loop reports to (Blinky).
@MainActor
public protocol AgentUI: AnyObject {
    func agentPhaseChanged(_ phase: AgentPhase)
    /// What is happening right now ("Click #12 “Send”"), nil to clear.
    func agentActivity(_ text: String?)
    /// A message for the user (`say`, prose, or a status note).
    func agentSaid(_ text: String)
    /// He is pointing at something and these words are written next to it: they are only to be spoken.
    func agentExplained(_ text: String)
    /// A card to show with what he says (`show`), its words in `language`.
    func agentShowed(_ widget: BlinkyWidget, in language: ReplyLanguage)
    /// A remark that needs no voice: the user knows already.
    func agentNoted(_ text: String)
    func agentError(_ text: String)
    func agentConfirm(_ question: String) async -> Bool
    func agentMetrics(_ metrics: TurnMetrics)
    /// The task is over and the user has said goodbye.
    func agentSaidGoodbye()
    /// A new task started (old messages may go).
    func agentTaskStarted(_ instruction: String)
}

/// The model backend: a long-lived `claude -p --input-format stream-json` process.
@MainActor
public protocol ClaudeSessioning: AnyObject {
    /// Called on the main actor for every decoded stdout event.
    var eventHandler: ((ClaudeEvent) -> Void)? { get set }
    /// Called on the main actor when the process exits unexpectedly (message = last stderr lines).
    var terminationHandler: ((String?) -> Void)? { get set }
    var isRunning: Bool { get }
    /// Launch (or adopt a pre-warmed process) if not already running.
    func start() throws
    func send(text: String, imageJPEG: Data?, priority: MessagePriority?) throws
    /// Interrupt the current turn (control request). A `result` event follows.
    func interrupt()
    /// Drop the conversation and continue with a fresh process (pre-warmed if possible).
    func restart(config: ClaudeLaunchConfig?) throws
    func shutdown()
    /// Whether a full `<screen>` element list sent earlier in this conversation is still in what the model
    /// reads on its next turn. A session that drops or compacts older turns to fit a budget says false while
    /// it is close to doing so; then screens go out in full instead of as change lists (`ScreenListMemory`).
    var keepsEarlierScreens: Bool { get }
}

extension ClaudeSessioning {
    public var keepsEarlierScreens: Bool { true }
}

extension AgentUI {
    public func agentSaidGoodbye() {}
    public func agentNoted(_ text: String) { agentSaid(text) }
    public func agentExplained(_ text: String) { agentSaid(text) }
    public func agentShowed(_ widget: BlinkyWidget, in language: ReplyLanguage) {}
}

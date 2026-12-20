import AppKit
import Combine
import BlinkyCore
import SwiftUI

/// Blinky in the notch, which grows into an island around him: all there is of him on screen. He shows how things are
/// going with his expressions, and has words for a reply, a question before a risky step, or a problem. The user talks
/// to him, or types in the island. What the user says aloud is never shown.
///
/// The user's app stays in front the whole time. His window takes the keyboard only while the user types, and the
/// mouse only while the user's pointer is on the island.
@MainActor
final class PetController: AgentUI {
    var onToggleVoice: () -> Void = {}
    /// The user clicked him while he looked out from behind the notch.
    var onCall: () -> Void = {}
    var onType: () -> Void = {}
    /// The user typed something, or wants a failed task done again.
    var onSubmit: (String) -> Void = { _ in }
    /// Whether the field may have the keyboard again: the user hasn't turned to another app since then.
    var mayTakeKeyboard: (_ since: TimeInterval) -> Bool = { _ in true }
    var onStop: () -> Void = {}
    var onNewConversation: () -> Void = {}
    var onSettings: () -> Void = {}
    /// He left (dismissed, or nobody talked to him for a while): the microphone has to go off.
    var onLeave: () -> Void = {}
    /// The user closed what he is saying: he stops talking too.
    var onHush: () -> Void = {}
    /// Something on a card was pressed. Returns the card as it is now, nil when it is gone.
    var onWidget: (WidgetAction, BlinkyWidget) async -> BlinkyWidget? = { _, widget in widget }

    private let settings: AppSettings
    private let model = PetModel()
    private let performer = BlinkyPerformer()
    private let pointer = IslandPointer()
    private let window: PetWindow
    private let host: IslandHost
    private var subscriptions: Set<AnyCancellable> = []

    private var mood = PetMood() { didSet { if mood != oldValue { moodChanged() } } }
    private var bubble: PetBubble?
    /// The cards of the current task: what he says next goes with them.
    private var cards: (widgets: [BlinkyWidget], language: ReplyLanguage) = ([], .users)
    private static let cardLimit = 3
    private var setupHint: String?
    private var taskStartedAt: Date?
    private var instruction = ""
    private var stopRequested = false
    private var stoppedAt = -1.0

    /// The field is open. It can be there without the keyboard, under a reply, waiting for a click.
    private var hasField = false
    /// The user types rather than talks: the field comes back with each reply.
    private var isConversing = false
    private var hasKeyboard = false
    /// When the user sent something he typed (system uptime). The keyboard comes back to the field once Blinky is done;
    /// nil when the user has put the field away.
    private var sentAt: TimeInterval?
    private var typedAt = 0.0
    private var askedAt = 0.0
    private weak var field: NSTextField?

    private var isHovered = false
    private var isTalking = false
    /// He is pointing things out on the screen: he stays, and looks where he points (Cocoa coordinates).
    private var gaze: CGPoint?
    private var isGuiding = false
    /// He waits behind the notch while he isn't out, and looks out when the pointer comes.
    private var isWaiting = false
    /// He has just left with the pointer on the notch: it has to go away and come back first.
    private var staysBehind = false
    private var isSayingGoodbye = false
    /// The agent moved the pointer last: its clicks go through the island to what is under it.
    private var agentHasPointer = false
    private var hoverSuppressedUntil = 0.0
    private var emotionShownSince = 0.0

    private var emotionTask: Task<Void, Never>?
    private var beatTask: Task<Void, Never>?
    private var replyTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var restTask: Task<Void, Never>?
    private var bubbleTask: Task<Void, Never>?
    private var leaveTask: Task<Void, Never>?
    private var calmTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var mouseMonitors: [Any] = []
    private var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    private var pretendsMouse = false

    private var confirmContinuation: CheckedContinuation<Bool, Never>?
    private var confirmToken: UUID?

    private let isSnapshotMode = CommandLine.arguments.contains("--pet-snapshot") || CommandLine.arguments.contains("--glass-snapshot")
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(settings: AppSettings) {
        self.settings = settings
        window = PetWindow(size: CGSize(width: PetMetrics.windowWidth, height: 600))
        host = IslandHost(rootView: AnyView(IslandView(model: model, performer: performer).environmentObject(pointer)))
        // The notch is no safe area here: it is where the island begins.
        host.safeAreaRegions = []
        window.contentView = host

        model.onToggleVoice = { [weak self] in self?.toggleVoice() }
        model.onToggleLanguage = { [weak settings] in
            guard let settings else { return }
            settings.scribeLanguage = settings.scribeLanguage.toggled
        }
        model.onType = { [weak self] in self?.onType() }
        model.onStop = { [weak self] in self?.onStop() }
        model.onSettings = { [weak self] in self?.onSettings() }
        model.onDismiss = { [weak self] in self?.leave() }
        model.onClose = { [weak self] in
            self?.onHush()
            self?.closeBubble()
        }
        model.onAnswer = { [weak self] in self?.userAnswered($0) }
        model.onDraft = { [weak self] in self?.setDraft($0) }
        model.onReturn = { [weak self] in self?.pressedReturn() }
        model.onEscape = { [weak self] in self?.pressedEscape() }
        model.onFieldCreated = { [weak self] field in
            self?.field = field
            DispatchQueue.main.async { if self?.window.isKeyWindow == true { self?.focusField() } }
        }
        model.onRetry = { [weak self] in
            guard let self, !self.instruction.isEmpty else { return }
            self.onSubmit(self.instruction)
        }
        window.onReturn = { [weak self] in self?.pressedReturn() }
        window.onEscape = { [weak self] in self?.pressedEscape() }
        window.onToggleVoice = { [weak self] in self?.onToggleVoice() }
        UIActivation.startTracking()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name, object: window)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.keyboardMoved() } }
                .store(in: &subscriptions)
        }
        model.onWidget = { [weak self] in self?.pressed($0, at: $1) }
        host.onMenu = { [weak self] event in self?.showMenu(for: event) }

        performer.pointerOffset = { [weak self] in self?.pointerOffset }
        performer.onPointerMoved = { [weak self] in self?.quicken() }

        settings.$voiceAccuracy
            .combineLatest(settings.$scribeLanguage)
            .sink { [weak self] accuracy, language in
                self?.model.languageLabel = accuracy == .elevenLabs ? language.shortLabel : nil
                self?.model.languageName = language.displayName
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: UIAgentPointer.willMoveNotification)
            .sink { [weak self] note in
                guard let move = UIAgentPointer.move(from: note) else { return }
                MainActor.assumeIsolated { self?.agentPointerWillMove(duration: move.duration) }
            }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.isVisible { self.place(on: self.window.screen ?? NSScreen.main) } else { self.setPeeking(false) }
                }
            }
            .store(in: &subscriptions)
    }

    // MARK: - Coming and going

    var isVisible: Bool { model.isPresent }
    var isAsking: Bool { confirmContinuation != nil }
    /// What he is asking, nil when he isn't.
    private(set) var question: String?

    /// From now on he is never quite gone: the pointer on the notch brings him to look out, a click calls him.
    func waitBehindNotch() {
        isWaiting = true
        watchMouse(true)
    }

    private func toggleVoice() {
        if isVisible { onToggleVoice() } else { onCall() }
    }

    func appear(greeting: Bool = false) {
        leaveTask?.cancel()
        leaveTask = nil
        mood.isDrowsy = false
        if isSayingGoodbye {
            isSayingGoodbye = false
            beatTask?.cancel()
            mood.beat = nil
        }
        guard !model.isPresent else {
            rest()
            return
        }
        if !window.isVisible { place(on: Self.screenWithMouse()) }
        if isSnapshotMode { window.alphaValue = 0 }
        hoverTask?.cancel()
        hoverTask = nil
        model.isOnScreen = true
        quicken()
        window.orderFrontRegardless()
        // First the notch as it is, then it grows.
        window.contentView?.layoutSubtreeIfNeeded()
        model.isPresent = true
        model.isPeeking = false
        relayout()
        watchMouse(true)
        if greeting { play(.greeting) }
        if let setupHint, bubble == nil { say(PetBubble(kind: .hint, text: setupHint)) }
        moodChanged()
    }

    /// Leaves, unless a question is waiting: going away would answer it.
    func leave() {
        guard model.isPresent, !isAsking else { return }
        endTyping()
        closeBubble()
        restTask?.cancel()
        beatTask?.cancel()
        mood.beat = nil
        mood.isDrowsy = false
        isSayingGoodbye = false
        setHovered(false)
        hoverTask?.cancel()
        hoverTask = nil
        model.isPresent = false
        staysBehind = true
        if !isWaiting { watchMouse(false) }
        goBehind()
        onLeave()
    }

    /// The user has said goodbye: a warm look, and he is gone. What he is still working on gets finished first.
    func sayGoodbye() {
        guard isVisible, !isAsking else { return }
        endTyping()
        guard !mood.phase.isBusy else { return rest() }
        closeBubble()
        settleTask?.cancel()
        mood.isSettling = false
        play(.greeting)
        isSayingGoodbye = true
        beatTask?.cancel()
        beatTask = after(PetTiming.goodbye) { $0.leave() }
    }

    /// Shrinks back into the notch, and the window goes once nothing of him is to be seen.
    private func goBehind() {
        window.ignoresMouseEvents = true
        pointer.location = nil
        relayout()
        leaveTask = after(0.5) { pet in
            pet.leaveTask = nil
            pet.window.orderOut(nil)
            pet.model.isOnScreen = false
        }
    }

    private func setPeeking(_ peeking: Bool) {
        guard model.isPeeking != peeking, !isVisible else { return }
        model.isPeeking = peeking
        quicken()
        if peeking {
            model.isOnScreen = true
            relayout()
        } else {
            goBehind()
        }
    }

    /// The first-run window points at him: he doesn't leave by himself.
    var staysOut = false { didSet { if staysOut != oldValue { rest() } } }

    /// Restarts the countdown to getting sleepy and leaving. Anything going on stops it.
    private func rest() {
        restTask?.cancel()
        restTask = nil
        guard isVisible, !isSnapshotMode, !mood.phase.isBusy, bubble == nil, !isHovered, !isTalking, !isGuiding, !hasKeyboard, !staysOut,
              !mood.isHearing, !mood.isSettling, mood.beat == nil else { return }
        guard model.isListening else {
            restTask = after(PetTiming.leaveWhenIdle) { $0.leave() }
            return
        }
        restTask = after(mood.isDrowsy ? PetTiming.leaveAfterSilence - PetTiming.drowsyAfter : PetTiming.drowsyAfter) { pet in
            if pet.mood.isDrowsy { pet.leave() } else { pet.mood.isDrowsy = true }
        }
    }

    // MARK: - Voice

    func setListening(_ listening: Bool) {
        guard model.isListening != listening else { return }
        model.isListening = listening
        if listening {
            endTyping()
        } else {
            performer.setLevel(0)
            mood.isHearing = false
        }
        mood.isDrowsy = false
        if listening, bubble?.kind == .problem { closeBubble() }
        if isAsking, let bubble { show(bubble) } // With buttons, or without.
        updateLabel()
        rest()
    }

    func setVoiceLevel(_ level: Float) {
        guard model.isListening, isVisible else { return }
        performer.setLevel(Double(level))
    }

    /// His voice is audible, as loud as `level` says (nil: not known).
    func setTalking(_ talking: Bool) {
        guard isTalking != talking else { return }
        isTalking = talking
        performer.isTalking = talking
        replyTask?.cancel()
        mood.isReplying = talking
        mood.isDrowsy = false
        quicken()
        relayout()
        rest()
    }

    /// He points at something on the screen (its middle, in Cocoa coordinates), or is done pointing.
    func look(at point: CGPoint?) {
        gaze = point
        isGuiding = point != nil
        // The drawings dim the screen; he stays bright.
        window.level = isGuiding ? Self.guidingLevel : .statusBar
        if isGuiding {
            appear()
            closeBubble()
        }
        quicken()
        relayout()
        rest()
    }

    func followVoice(_ level: @escaping () -> Double?) { performer.voiceLevel = level }

    /// Words are coming in (which ones is nobody's business here).
    func setHearing(_ hearing: Bool) {
        guard mood.isHearing != hearing else { return }
        mood.isHearing = hearing
        if hearing { mood.isDrowsy = false }
        rest()
    }

    /// An utterance is complete, or its final text is on the way: he thinks until the task picks it up.
    func settle() {
        mood.isHearing = false
        mood.isDrowsy = false
        guard !mood.phase.isBusy else { return }
        mood.isSettling = true
        settleTask?.cancel()
        settleTask = after(PetTiming.settleLimit) { pet in
            pet.mood.isSettling = false
            pet.rest()
        }
        rest()
    }

    // MARK: - Typing

    /// Opens the field, or goes back to it, and takes the keyboard. The user's app stays the active one.
    func startTyping() {
        isConversing = true
        hasField = true
        appear()
        relayout()
        rest()
        guard !isSnapshotMode else {
            keyboardMoved()
            return
        }
        // The field may have only just been made: `onFieldCreated` then puts the caret into it.
        window.allowsKeyboard = true
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        focusField()
    }

    /// The shortcut for typing: opens the field, and puts it away when it is in use.
    func toggleTyping() {
        if hasKeyboard { putFieldAway() } else { onType() }
    }

    /// The user doesn't want to type now. Blinky carries on with what he does.
    private func putFieldAway() {
        sentAt = nil
        closeField()
    }

    /// Blinky is done, or asks something: the user who typed can go on typing at once. Not if they turned to another app
    /// meanwhile, where their next keys belong.
    private func takeKeyboardBack() {
        // On the next turn of the run loop: another request or a goodbye may follow right away.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isConversing, !self.hasKeyboard, !self.model.isListening, !self.mood.phase.isBusy || self.isAsking,
                  let sentAt = self.sentAt, self.mayTakeKeyboard(sentAt) else { return }
            self.startTyping()
        }
    }

    /// Puts the field away and gives the keyboard back. What was typed is kept for the next time.
    func endTyping() {
        isConversing = false
        putFieldAway()
    }

    private func closeField() {
        hasField = false
        releaseKeyboard()
        relayout()
        rest()
    }

    private func focusField() {
        guard let field, field.window === window else { return }
        guard field.currentEditor() == nil else { return }
        window.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    private func releaseKeyboard() {
        if isSnapshotMode {
            hasField = false
            keyboardMoved()
        } else if window.isKeyWindow {
            window.makeFirstResponder(nil)
            // Ordering it out and straight back in is what hands the keyboard over without hiding anything.
            window.orderOut(nil)
            window.orderFrontRegardless()
        }
    }

    /// The agent acts in the user's app next: the keyboard goes there, even if Blinky is the active app (after Settings).
    private func makeWay() {
        if model.draft.isEmpty { closeField() } else { releaseKeyboard() }
        if !isSnapshotMode { UIActivation.yieldToPreviousApp() }
    }

    private func keyboardMoved() {
        let has = isSnapshotMode ? hasField : window.isKeyWindow
        guard has != hasKeyboard else { return }
        hasKeyboard = has
        model.hasKeyboard = has
        dropUnusedField()
        relayout()
        rest()
    }

    /// The user went elsewhere: an empty field goes, unless it waits under something he said.
    private func dropUnusedField() {
        if hasField, !hasKeyboard, bubble == nil, model.draft.isEmpty { hasField = false }
    }

    private func setDraft(_ text: String) {
        guard text != model.draft else { return }
        model.draft = text
        typedAt = BlinkyPerformer.now
        quicken()
        relayout()
    }

    private func pressedReturn() {
        let now = ProcessInfo.processInfo.systemUptime
        switch TypedKeys.onReturn(draft: model.draft, askedFor: isAsking ? now - askedAt : nil, question: question ?? "") {
        case .nothing: break
        case .clear: setDraft("")
        case .approve, .decline:
            let approves = model.draft.isEmpty || SpokenAnswer.of(model.draft, to: question ?? "") == .yes
            setDraft("")
            userAnswered(approves)
        case let .send(words, declines):
            if declines { answer(false) }
            setDraft("")
            isConversing = true
            sentAt = now
            makeWay()
            onSubmit(words)
        }
    }

    private func pressedEscape() {
        // The second of two quick presses has just stopped the task: it must not send him away too.
        let isBusy = mood.phase.isBusy || ProcessInfo.processInfo.systemUptime - stoppedAt < 0.3
        switch TypedKeys.onEscape(draft: model.draft, isAsking: isAsking, isBusy: isBusy) {
        case .decline: userAnswered(false)
        case .clear: setDraft("")
        case .closeField: putFieldAway()
        case .leave:
            onHush()
            leave()
        }
    }

    func userAnswered(_ approved: Bool) {
        // A no ends the task: nothing to celebrate.
        if !approved { stopRequested = true }
        answer(approved)
        guard approved else { return }
        if hasKeyboard { sentAt = ProcessInfo.processInfo.systemUptime }
        makeWay()
    }

    // MARK: - Messages

    func setSetupHint(_ text: String?) {
        let value = text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let previous = setupHint
        setupHint = value
        guard value != previous else { return }
        if let value {
            if isVisible, bubble == nil { say(PetBubble(kind: .hint, text: value)) }
        } else if bubble?.kind == .hint, bubble?.text == previous {
            closeBubble()
        }
    }

    /// Nothing is in the island, and he is there to say something.
    var isFreeForHint: Bool { isVisible && bubble == nil && !hasField && !isTalking }

    /// Something small is done, without the agent.
    func didIt() { show(.done) }

    /// "Thank you": a warm look, and he goes on listening.
    func wasThanked() { show(.greeting) }

    private func show(_ beat: PetMood.Beat) {
        settleTask?.cancel()
        mood.isSettling = false
        guard !mood.phase.isBusy, isVisible else { return }
        play(beat)
        takeKeyboardBack()
    }

    func showHint(_ text: String) { say(PetBubble(kind: .hint, text: text)) }

    func showVoiceProblem(_ text: String) {
        appear()
        mood.problem = .voice
        say(PetBubble(kind: .problem, text: text, offersTyping: true))
    }

    func showProblem(_ text: String) {
        appear()
        mood.problem = .task
        say(PetBubble(kind: .problem, text: text, offersRetry: taskStartedAt != nil && !instruction.isEmpty))
    }

    private func say(_ next: PetBubble) {
        // A question stays until it is answered.
        if bubble?.kind == .question, next.kind != .question { return }
        if isConversing { hasField = true }
        show(next)
        if isSnapshotMode { return }
        if !next.text.isEmpty { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: next.text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ]) }
        startBubbleTimer()
        rest()
    }

    private func closeBubble() {
        bubbleTask?.cancel()
        bubbleTask = nil
        replyTask?.cancel()
        mood.isReplying = isTalking
        mood.problem = nil
        guard bubble != nil else { return }
        bubble = nil
        dropUnusedField()
        show(nil)
        rest()
    }

    /// Takes the text away after a fair reading time, counting only while the pointer is elsewhere.
    private func startBubbleTimer() {
        bubbleTask?.cancel()
        guard let bubble, bubble.kind != .question, !isSnapshotMode else { return }
        // A card takes a moment to take in, and a running timer is worth watching.
        let limit = PetTiming.reading(words: PetTiming.wordCount(bubble.text) + 20 * bubble.widgets.count)
            + (bubble.widgets.isEmpty ? 0 : 4)
        bubbleTask = Task { [weak self] in
            var elapsed = 0.0
            while elapsed < limit {
                do { try await Task.sleep(for: .seconds(0.25)) } catch { return }
                guard let self else { return }
                if !self.isHovered, !self.isTalking, !self.hasKeyboard || self.model.draft.isEmpty { elapsed += 0.25 }
            }
            self?.closeBubble()
        }
    }

    // MARK: - AgentUI

    func agentTaskStarted(_ instruction: String) {
        closeBubble()
        cards.widgets = []
        settleTask?.cancel()
        beatTask?.cancel()
        isSayingGoodbye = false
        mood.isSettling = false
        mood.beat = nil
        mood.isDrowsy = false
        taskStartedAt = Date()
        self.instruction = instruction
        stopRequested = false
        // Typed or spoken, the task acts in the user's app.
        makeWay()
    }

    func agentPhaseChanged(_ phase: AgentPhase) {
        let wasBusy = mood.phase.isBusy
        mood.phase = phase
        model.isBusy = phase.isBusy
        if phase.isBusy {
            settleTask?.cancel()
            mood.isSettling = false
        }
        defer {
            relayout()
            rest()
        }
        guard wasBusy, !phase.isBusy else { return }
        defer { takeKeyboardBack() }
        let duration = taskStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        taskStartedAt = nil
        if case .error = phase { return } // `agentError` brought the message.
        guard !stopRequested else { return }
        play(duration > PetTiming.longTask ? .doneAfterLongTask : .done)
        appear()
    }

    /// The user asked to stop: no celebration.
    func noteStopRequested() {
        stopRequested = true
        stoppedAt = ProcessInfo.processInfo.systemUptime
    }

    /// A new conversation: what he said last no longer applies.
    func clearMessages() {
        if !isAsking { closeBubble() }
    }

    /// Blinky shows that work is going on, not its steps.
    func agentActivity(_ text: String?) {}

    func agentSaid(_ text: String) { agentSaid(text, aloud: false) }

    /// `aloud`: his voice follows, and moves his mouth. Otherwise it moves for about as long as reading takes.
    func agentSaid(_ text: String, aloud: Bool) {
        appear()
        mood.problem = nil
        if !aloud, !isTalking {
            mood.isReplying = true
            replyTask?.cancel()
            replyTask = after(PetTiming.talking(words: PetTiming.wordCount(text))) { $0.mood.isReplying = false }
        }
        say(PetBubble(kind: .reply, text: text, widgets: cards.widgets, language: cards.language))
    }

    /// He explains something on the screen: the words are written there, so here he only moves his mouth.
    func agentExplained(_ text: String, aloud: Bool) {
        mood.problem = nil
        guard !aloud, !isTalking else { return }
        mood.isReplying = true
        replyTask?.cancel()
        replyTask = after(PetTiming.talking(words: PetTiming.wordCount(text))) { $0.mood.isReplying = false }
    }

    /// A card appears at once; the words for it follow.
    func agentShowed(_ widget: BlinkyWidget, in language: ReplyLanguage) {
        cards = ((cards.widgets + [widget]).suffix(Self.cardLimit), language)
        appear()
        mood.problem = nil
        say(PetBubble(kind: .reply, text: bubble?.kind == .reply ? bubble?.text ?? "" : "", widgets: cards.widgets, language: language))
    }

    /// News of his own (a timer is up), not part of a task: he comes with it wherever he was.
    func showCard(_ widget: BlinkyWidget, in language: ReplyLanguage) {
        appear()
        play(.greeting)
        say(PetBubble(kind: .reply, text: "", widgets: [widget], language: language))
    }

    private func pressed(_ action: WidgetAction, at index: Int) {
        guard let shown = bubble, shown.widgets.indices.contains(index) else { return }
        Task { [weak self] in
            let changed = await self?.onWidget(action, shown.widgets[index])
            // Something else may be showing by now.
            guard let self, var now = self.bubble, now.widgets.indices.contains(index), now.widgets[index] == shown.widgets[index] else { return }
            if let changed { now.widgets[index] = changed } else { now.widgets.remove(at: index) }
            self.cards.widgets = now.widgets
            guard !now.widgets.isEmpty else { return self.closeBubble() }
            self.show(now)
            self.startBubbleTimer()
        }
    }

    /// Why he can't be heard, in small print under what he is saying.
    func noteSilence(_ reason: String) {
        guard var current = bubble, current.kind == .reply || current.kind == .question else { return }
        current.note = reason
        show(current)
    }

    func agentError(_ text: String) { showProblem(text) }

    func agentNoted(_ text: String) {}

    func agentMetrics(_ metrics: TurnMetrics) {}

    /// Asks before a risky step. The user says or types yes, clicks Continue, or presses Return in the empty field.
    /// Asking takes the keyboard only from someone who typed the request and has touched nothing since: keys meant for
    /// another app would answer.
    func agentConfirm(_ question: String) async -> Bool {
        answer(false) // A newer question declines a pending one.
        let token = UUID()
        confirmToken = token
        appear()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                confirmContinuation = continuation
                self.question = question
                askedAt = ProcessInfo.processInfo.systemUptime
                say(PetBubble(kind: .question, text: question))
                takeKeyboardBack()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.confirmToken == token else { return }
                self.answer(false)
            }
        }
    }

    private func answer(_ approved: Bool) {
        guard let continuation = confirmContinuation else { return }
        confirmContinuation = nil
        confirmToken = nil
        question = nil
        closeBubble()
        continuation.resume(returning: approved)
    }

    // MARK: - Mood

    private func play(_ beat: PetMood.Beat) {
        isSayingGoodbye = false
        mood.beat = beat
        beatTask?.cancel()
        beatTask = after(PetTiming.beat) { pet in
            pet.mood.beat = nil
            pet.rest()
        }
    }

    private func moodChanged() {
        updateLabel()
        relayout()
        emotionTask?.cancel()
        emotionTask = nil
        let next = mood.emotion
        let current = performer.emotion
        guard next != current else { return }
        let now = BlinkyPerformer.now
        let wait = emotionShownSince + PetMood.minimumHold(from: current, to: next) - now
        if wait > 0, isVisible {
            emotionTask = after(wait) { $0.moodChanged() }
            return
        }
        emotionShownSince = now
        performer.change(to: next)
        quicken()
    }

    /// Full frame rate for the moment, and for as long as someone is talking to him.
    private func quicken() {
        if !model.isQuick { model.isQuick = true }
        calmTask?.cancel()
        calmTask = after(0.7) { pet in
            if pet.mood.isHearing || pet.isTalking { pet.quicken() } else { pet.model.isQuick = false }
        }
    }

    private func updateLabel() {
        model.spokenState = mood.spokenState(isListening: model.isListening)
    }

    /// The agent's pointer is not the user resting theirs on him, and its clicks are for what is under the island.
    private func agentPointerWillMove(duration: TimeInterval) {
        agentHasPointer = true
        window.ignoresMouseEvents = true
        pointer.location = nil
        hoverSuppressedUntil = ProcessInfo.processInfo.systemUptime + duration + PetTiming.hoverSuppression
        hoverTask?.cancel()
        setHovered(false)
    }

    /// From the middle of his face to what he looks at, y downward: the mouse pointer, whether the user or the
    /// agent is moving it, or the thing he is explaining.
    private var pointerOffset: SIMD2<Double>? {
        guard isVisible || model.isPeeking, !isSnapshotMode else { return nil }
        let face = model.layout.blinkyCenter
        // He reads along.
        if gaze == nil, hasKeyboard, let field = model.layout.field, BlinkyPerformer.now - typedAt < 1.5 {
            return SIMD2(field.midX - face.x, field.midY - face.y)
        }
        let target = gaze ?? mouseLocation()
        return SIMD2(target.x - (window.frame.midX + face.x), (window.frame.maxY - face.y) - target.y)
    }

    // MARK: - Pointer

    /// The window is much bigger than the island, so it takes the mouse only while the pointer is on the island.
    private func watchMouse(_ watch: Bool) {
        guard watch else {
            mouseMonitors.forEach(NSEvent.removeMonitor)
            mouseMonitors = []
            window.ignoresMouseEvents = true
            return
        }
        guard mouseMonitors.isEmpty else { return mouseMoved() }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let isAgent = UISyntheticInputFilter.isSynthetic(event)
            MainActor.assumeIsolated { if !isAgent { self?.userMovedMouse() } }
        }) { mouseMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if !UISyntheticInputFilter.isSynthetic(event) { self?.userMovedMouse() }
            return event
        }) { mouseMonitors.append(monitor) }
        mouseMoved()
    }

    private func userMovedMouse() {
        guard !pretendsMouse else { return }
        agentHasPointer = false
        mouseMoved()
    }

    private func mouseMoved() {
        guard !isSnapshotMode else { return }
        let mouse = mouseLocation()
        let point = CGPoint(x: mouse.x - window.frame.midX, y: window.frame.maxY - mouse.y)
        if isVisible {
            pointerIs(at: point)
        } else if model.isPeeking {
            keepLooking(isOver: !agentHasPointer && model.layout.contains(point))
        } else if isWaiting {
            lookOut(for: mouse)
        }
    }

    /// He is behind the notch. The pointer on it brings him to look out.
    private func lookOut(for mouse: CGPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        let isOver = screen.map { screen in
            let (notch, center) = Self.notch(of: screen)
            return notch.isUnder(CGPoint(x: mouse.x - center, y: screen.frame.maxY - mouse.y))
        } ?? false
        // Something dragged to the top of the screen is not for him.
        guard isOver, !agentHasPointer, NSEvent.pressedMouseButtons == 0 else {
            hoverTask?.cancel()
            hoverTask = nil
            if !isOver { staysBehind = false }
            if window.isVisible, leaveTask == nil { window.orderOut(nil) }
            return
        }
        guard !staysBehind, hoverTask == nil else { return }
        // His window is there at once, for a click that is quicker than he is.
        leaveTask?.cancel()
        leaveTask = nil
        place(on: screen)
        window.ignoresMouseEvents = false
        window.orderFrontRegardless()
        hoverTask = after(0.09) { pet in
            pet.hoverTask = nil
            pet.setPeeking(true)
        }
    }

    private func keepLooking(isOver: Bool) {
        guard !isOver else {
            hoverTask?.cancel()
            hoverTask = nil
            return
        }
        guard hoverTask == nil else { return }
        hoverTask = after(0.28) { pet in
            pet.hoverTask = nil
            pet.setPeeking(false)
        }
    }

    /// `point` from the top center of the window, y downward.
    private func pointerIs(at point: CGPoint) {
        let isOver = !agentHasPointer && model.layout.contains(point)
        if window.ignoresMouseEvents == isOver { window.ignoresMouseEvents = !isOver }
        let spot = isOver ? CGPoint(x: point.x + window.frame.width / 2, y: point.y) : nil
        if pointer.location != spot { pointer.location = spot }

        let wantsHover = isOver && ProcessInfo.processInfo.systemUptime >= hoverSuppressedUntil
        guard wantsHover != isHovered else {
            hoverTask?.cancel()
            hoverTask = nil
            return
        }
        // Passing over him on the way to a menu is no interest in him, and slipping off for a moment no goodbye.
        guard hoverTask == nil else { return }
        hoverTask = after(wantsHover ? 0.09 : 0.28) { pet in
            pet.hoverTask = nil
            pet.setHovered(wantsHover)
        }
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        if hovered { mood.isDrowsy = false }
        relayout()
        rest()
    }

    private func showMenu(for event: NSEvent) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(StatusMenuItem(title: model.isListening ? "Stop Listening" : "Listen") { [weak self] in self?.toggleVoice() })
        if model.languageLabel != nil {
            let other = settings.scribeLanguage.toggled
            menu.addItem(StatusMenuItem(title: "Switch to \(other.displayName)") { [weak self] in self?.settings.scribeLanguage = other })
        }
        let type = StatusMenuItem(title: "Type to Blinky…") { [weak self] in self?.onType() }
        type.show(shortcut: settings.typingKey == .off ? "" : settings.typingKey.displayName)
        menu.addItem(type)
        menu.addItem(.separator())
        let stop = StatusMenuItem(title: "Stop Task") { [weak self] in self?.onStop() }
        stop.isEnabled = mood.phase.isBusy
        menu.addItem(stop)
        menu.addItem(StatusMenuItem(title: "New Conversation") { [weak self] in self?.onNewConversation() })
        menu.addItem(.separator())
        menu.addItem(modelMenu())
        menu.addItem(StatusMenuItem(title: "Settings…") { [weak self] in self?.onSettings() })
        let hide = StatusMenuItem(title: "Hide Blinky") { [weak self] in self?.leave() }
        hide.isEnabled = isVisible && !isAsking
        menu.addItem(hide)
        NSMenu.popUpContextMenu(menu, with: event, for: host)
    }

    /// Claude Code's models and those of every provider that is set up. A new choice applies to the next task.
    private func modelMenu() -> NSMenuItem {
        let item = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for section in settings.modelMenuSections(keys: APIKeyStore.shared) {
            menu.addItem(.sectionHeader(title: section.title))
            for choice in section.choices {
                let entry = StatusMenuItem(title: choice.menuTitle) { [weak self] in self?.settings.model = choice.id }
                entry.state = choice.id == settings.model ? .on : .off
                menu.addItem(entry)
            }
        }
        item.submenu = menu
        return item
    }

    // MARK: - Geometry

    private static func screenWithMouse() -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    /// Above the dimmed screen and the remove button (`OverlayController`).
    private static let guidingLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 2)

    /// The notch of `screen` and the middle of it.
    private static func notch(of screen: NSScreen) -> (IslandNotch, center: CGFloat) {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, right.minX > left.maxX else {
            return (.pretend, screen.frame.midX)
        }
        let size = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        return (IslandNotch(size: size, isReal: true), (left.maxX + right.minX) / 2)
    }

    /// At the top center of `screen`, around its notch if it has one.
    private func place(on screen: NSScreen?) {
        guard let screen else { return }
        let (notch, center) = Self.notch(of: screen)
        model.notch = notch
        model.layout = IslandLayout(stage, notch: model.notch)
        let height = screen.frame.height - 60
        window.setFrame(NSRect(x: center - PetMetrics.windowWidth / 2, y: screen.frame.maxY - height,
                               width: PetMetrics.windowWidth, height: height), display: true)
        if bubble != nil { show(bubble) }
    }

    private var contentHeight: CGFloat = 0

    private var stage: IslandStage {
        guard model.isPresent else { return model.isPeeking ? .peek : .hidden }
        if bubble != nil || hasField {
            return .open(contentHeight: bubble == nil ? 0 : contentHeight, hasWords: bubble?.hasWords ?? false, fieldHeight: fieldHeight)
        }
        // Settings and the microphone, and the language while ElevenLabs listens.
        return .face(controls: !isHovered ? 0 : model.languageLabel == nil ? 2 : 3)
    }

    private var fieldHeight: CGFloat {
        guard hasField else { return 0 }
        return IslandFieldMetrics.height(of: model.draft, width: IslandLayout.fieldWidth)
    }

    private var placeholder: String {
        if bubble?.kind == .question { return "Or tell me what to do instead" }
        if mood.phase.isBusy { return "Add something…" }
        return bubble?.kind == .reply ? "Reply…" : "Type to Blinky…"
    }

    /// Moves the island to where it should be by now. Everything that changes ends up here, and each change
    /// carries on from wherever the last one had got to.
    private func relayout(changes: () -> Void = {}) {
        window.allowsKeyboard = hasField
        if hasField, model.placeholder != placeholder { model.placeholder = placeholder }
        let next = IslandLayout(stage, notch: model.notch)
        let grows = next.size.width * next.size.height >= model.layout.size.width * model.layout.size.height
        let motion: Animation = reduceMotion ? .easeOut(duration: 0.15)
            : grows ? .spring(response: 0.46, dampingFraction: 0.72) : .spring(response: 0.4, dampingFraction: 0.86)
        withAnimation(motion) {
            changes()
            if model.layout != next { model.layout = next }
            if model.showsControls != isHovered { model.showsControls = isHovered }
        }
        if !isSnapshotMode { DispatchQueue.main.async { [weak self] in self?.mouseMoved() } }
    }

    /// Puts `next` in the island (nil: takes away what is there).
    private func show(_ next: PetBubble?) {
        var next = next
        var scrolls = false
        if var shown = next {
            func height(scrolls: Bool) -> CGFloat {
                NSHostingView(rootView: PetBubbleView(bubble: shown, scrolls: scrolls, hasField: hasField, isListening: model.isListening)
                    .environmentObject(pointer).environment(\.colorScheme, .dark)).fittingSize.height
            }
            contentHeight = height(scrolls: false)
            if shown.text.count > 200, contentHeight > PetMetrics.bubbleTextHeight + 90 {
                scrolls = true
                contentHeight = height(scrolls: true)
            }
            // Cards that don't fit on the screen: the newest ones stay.
            let room = window.frame.height - model.notch.size.height - 60 - (hasField ? fieldHeight + 12 : 0)
            while shown.widgets.count > 1, contentHeight > room {
                shown.widgets.removeFirst()
                contentHeight = height(scrolls: scrolls)
            }
            next = shown
        }
        let before = bubble
        bubble = next
        relayout {
            if let next, let before, !Self.continues(next, before) { model.bubbleID += 1 }
            model.bubble = next
            model.bubbleScrolls = scrolls
        }
    }

    /// Words that join cards, or a card that changed: the same message, going on.
    private static func continues(_ next: PetBubble, _ before: PetBubble) -> Bool {
        next.kind == before.kind && (next.text == before.text || (before.text.isEmpty && !before.widgets.isEmpty))
    }

    private func after(_ seconds: Double, _ action: @escaping @MainActor (PetController) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }
            action(self)
        }
    }

    // MARK: - Debug

    /// `--pet-snapshot`: one emotion, frozen, on a transparent background.
    static func debugImage(of emotion: BlinkyEmotion, size: CGFloat, watching offset: SIMD2<Double>? = nil,
                           isTalking: Bool = false) -> NSBitmapImageRep? {
        let performer = BlinkyPerformer()
        var animator = BlinkyAnimator(emotion)
        if offset != nil { animator.follow(offset.map(BlinkyAnimator.direction(toward:)), elapsed: 10) }
        var look = animator.look(at: 0, lively: false)
        if isTalking { look.mouth = 1 }
        performer.frozenLook = look
        let renderer = ImageRenderer(content: BlinkyView(performer: performer, size: size, isPaused: true))
        renderer.scale = 2
        return renderer.cgImage.map(NSBitmapImageRep.init(cgImage:))
    }

    /// The island over a stand-in for a desktop. Returns its size. `live`: the window's own pixels, which include
    /// scrolling text and the moment of an animation, but turn some symbols black.
    func debugSnapshot(to url: URL, live: Bool = false) -> String {
        let area = CGSize(width: window.frame.width, height: min(780, window.frame.height))
        let island: NSImage
        if live, let rep = host.bitmapImageRepForCachingDisplay(in: CGRect(origin: .zero, size: area)) {
            host.cacheDisplay(in: CGRect(origin: .zero, size: area), to: rep)
            island = NSImage(size: area)
            island.addRepresentation(rep)
        } else {
            let renderer = ImageRenderer(content: IslandView(model: model, performer: performer).environmentObject(pointer)
                .frame(width: area.width, height: area.height))
            renderer.scale = 2
            guard let image = renderer.nsImage else { return "no image" }
            island = image
        }
        let image = NSImage(size: area, flipped: false) { rect in
            NSGradient(colors: [NSColor(srgbRed: 0.62, green: 0.74, blue: 0.9, alpha: 1), NSColor(srgbRed: 0.93, green: 0.87, blue: 0.82, alpha: 1)])?
                .draw(in: rect, angle: -70)
            island.draw(in: rect)
            return true
        }
        guard let tiff = image.tiffRepresentation, let flat = NSBitmapImageRep(data: tiff),
              let png = flat.representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil else { return "no file" }
        return "island \(Int(model.layout.size.width)) × \(Int(model.layout.size.height))"
    }

    private lazy var debugBackdrop: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }()

    /// The island with its real glass over `backdrop`, as the window server shows it. The only way to see glass in
    /// a picture: it shows both windows at the top of the screen for a moment, and takes only those two.
    func debugGlassSnapshot(to url: URL, over backdrop: NSImage, after settle: Double = 0.8) async -> String {
        let area = CGRect(x: window.frame.minX, y: window.frame.maxY - 420, width: window.frame.width, height: 420)
        let behind = debugBackdrop
        behind.level = NSWindow.Level(rawValue: window.level.rawValue - 1)
        behind.ignoresMouseEvents = true
        let picture = NSImageView(image: backdrop)
        picture.imageScaling = .scaleAxesIndependently
        behind.contentView = picture
        behind.setFrame(area, display: true)
        window.alphaValue = 1
        behind.orderFrontRegardless()
        window.orderFrontRegardless()
        defer { if settle > 0.2 { window.alphaValue = 0 } }
        try? await Task.sleep(for: .seconds(settle))
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return "no capture" }
        var ids: [UnsafeRawPointer?] = [window, behind].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        guard let list = CFArrayCreate(nil, &ids, ids.count, nil), let screen = NSScreen.screens.first else { return "no list" }
        let quartz = CGRect(x: area.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
        guard let image = unsafeBitCast(symbol, to: Capture.self)(quartz, list, 0, 0)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? png.write(to: url)) != nil
        else { return "no image" }
        return "\(image.width) × \(image.height)"
    }
    func debugHover(_ hovered: Bool) { setHovered(hovered) }
    /// The language button as it would be, without touching the settings.
    func debugLanguage(_ label: String?) {
        model.languageLabel = label
        relayout()
    }
    func debugPeek(_ peeking: Bool) {
        if peeking {
            leaveTask?.cancel()
            place(on: Self.screenWithMouse())
            window.orderFrontRegardless()
        }
        setPeeking(peeking)
    }
    /// `--notch-check`: as if the user's pointer went to `point`, from the notch's middle at the top of the screen.
    func debugPointer(at point: CGPoint) {
        guard let screen = NSScreen.screens.first else { return }
        let place = CGPoint(x: Self.notch(of: screen).center + point.x, y: screen.frame.maxY - point.y)
        mouseLocation = { place }
        pretendsMouse = true // The real one is somewhere else.
        agentHasPointer = false
        mouseMoved()
    }
    func debugAgentPointer() { agentPointerWillMove(duration: 0.1) }
    var debugPresence: String {
        "out \(isVisible), looking out \(model.isPeeking), window \(window.isVisible), takes clicks \(!window.ignoresMouseEvents), "
            + "island \(Int(model.layout.size.width)) × \(Int(model.layout.size.height))"
    }
    func debugDraft(_ text: String) { setDraft(text) }
    var debugEmotion: BlinkyEmotion { performer.emotion }
    /// `--typing-check`: what a key would do, without sending it through the system.
    func debugKey(_ characters: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        if flags.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
    }
    var debugTyping: String {
        "keyboard \(window.isKeyWindow), caret \(field?.currentEditor() != nil), field \(model.layout.field != nil), draft “\(model.draft)”, "
            + "there \(isVisible), in front: \(NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? "Blinky" : "the user's app")"
    }
    var debugFieldMiddle: CGPoint {
        let field = model.layout.field ?? .zero
        return CGPoint(x: model.layout.size.width / 2 + field.midX, y: model.layout.size.height - field.midY)
    }
    var debugNotchWidth: CGFloat { model.notch.size.width }
    var debugSize: CGSize { model.layout.size }

    /// Clicks in the island the way the user would (points from its bottom-left corner).
    func debugClick(at point: CGPoint) {
        window.ignoresMouseEvents = false
        let size = model.layout.size
        let place = CGPoint(x: (window.frame.width - size.width) / 2 + point.x, y: window.frame.height - size.height + point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: 1) else { return }
            NSApp.postEvent(event, atStart: false)
        }
    }
}

// MARK: - Window

/// A see-through window that floats over everything. It can have the keyboard while the field is open, without making
/// Blinky the active app.
private final class PetWindow: NSPanel {
    var allowsKeyboard = false
    var onReturn: () -> Void = {}
    var onEscape: () -> Void = {}
    var onToggleVoice: () -> Void = {}

    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .darkAqua)
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        worksWhenModal = true
        becomesKeyOnlyIfNeeded = true // A click on a button leaves the keyboard where it is.
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { allowsKeyboard }
    override var canBecomeMain: Bool { false }
    /// Up into the menu bar, where the notch is.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The agent must never press its own buttons (Continue included) or type to itself.
    override func sendEvent(_ event: NSEvent) {
        if UISyntheticInputFilter.isSynthetic(event) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if UISyntheticInputFilter.isSynthetic(event) { return true }
        // ⌘D: from typing to talking.
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "d" {
            onToggleVoice()
            return true
        }
        return super.performKeyEquivalent(with: event) || UIEditingShortcuts.perform(event)
    }

    // For when the field doesn't have the caret.
    override func cancelOperation(_ sender: Any?) { onEscape() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onReturn() } else { super.keyDown(with: event) }
    }

    /// The caret and the selection in Blinky's color.
    private lazy var editor: NSTextView = {
        let editor = NSTextView()
        editor.isFieldEditor = true
        editor.insertionPointColor = Brand.accent
        editor.selectedTextAttributes = [.backgroundColor: Brand.accent.withAlphaComponent(0.45)]
        return editor
    }()

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        object is NSTextField ? editor : super.fieldEditor(createFlag, for: object)
    }
}

private final class IslandHost: NSHostingView<AnyView> {
    var onMenu: (NSEvent) -> Void = { _ in }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { onMenu(event) }
}

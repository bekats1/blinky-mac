import AppKit
import ApplicationServices
import BlinkyCore
import os

/// Runs the model's actions strictly in order on a single worker task.
///
/// - `enqueue` returns immediately; a worker starts when the queue was idle.
/// - `drain()` waits until the queue is empty and nothing is in flight (any number of callers).
/// - `cancelAll()` drops the queue, cancels the in-flight action (input loops stop at their next
///   step, without leaving keys or buttons pressed) and resumes all drainers.
/// - While `isPaused`, the worker waits before starting the next action.
///
/// Failures (unresolvable elements, unknown keys, failed `open`) are reported to the delegate and
/// as feedback. A failure of a command that touches the UI, or a declined confirmation (explicit
/// `confirm`, typing into a password field, a guarded shortcut such as ⌘Q, or opening a file or
/// non-web URL), drops the rest of the queue, and later actions are dropped too until the agent loop
/// has read the feedback (`takeFeedback`) or called `cancelAll` (see `BatchDrop`): the rest of the
/// batch was planned on that command, and commands the model is still streaming can't run past the
/// user's "no".
///
/// Approvals are scoped: an approved `confirm` covers password checks in the next action only, and
/// only when it mentions a password (`PasswordCheck`); a password approval covers that field only;
/// guarded shortcuts and risky `open`s always ask with their own executor-written prompt.
///
/// One step brings one question: a `confirm` waits for the action after it, and gives way to that action's own
/// question unless it names the same step (`ask(_:before:)`).
///
/// Blinky's own windows are invisible to perception, so input acts as if they weren't there:
/// the island gives up keyboard focus before keys are posted, and its windows let mouse
/// events through at a pointer target (see `ActuationWindows`).
@MainActor
final class ActionExecutor: ActionExecuting {
    weak var delegate: ActionExecutorDelegate?
    /// Answers `show` (set by the app).
    /// What to ask the user before a `show` request, nil for nothing. Not up to the model.
    var questionBefore: (WidgetRequest) async throws -> String? = { _ in nil }
    var findWidget: (WidgetRequest) async throws -> BlinkyWidget? = { _ in throw WidgetProblem("not available here") }

    /// Returns when the user has heard or read the words of an `explain`, so the next one comes at their pace.
    var narrate: (String) async throws -> Void = { try await Task.sleep(for: .seconds(ExplanationLayout.readingTime($0))) }

    var isPaused = false {
        didSet {
            if !isPaused { resumePauseWaiters() }
        }
    }

    private let resolver: any ElementResolving
    private let overlay: any OverlayPresenting
    private let settings: AppSettings
    private let input: InputController
    private let launcher: AppLauncher

    private var queue: [Action] = []
    private var worker: Task<Void, Never>?
    /// Bumped by `cancelAll`; a worker or action from an older generation must not report back.
    private var generation = 0
    private var drainWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var pauseWaiters: [CheckedContinuation<Void, Never>] = []
    private var feedback: [String] = []
    /// A `confirm` that hasn't been asked yet: it waits for the action it is about.
    private var heldConfirm: String?
    /// The queued questions that are Blinky's own (`enqueueQuestion`): those are asked as they are.
    private var ownQuestions: Set<String> = []
    /// The last question the user said yes to, and the app then in front, until an action that wasn't asked about.
    private var approvedStep: (question: String, pid: pid_t?, uptime: TimeInterval)?
    /// When an explicit `confirm` was approved; the next action that touches the UI takes it.
    private var confirmApprovedAt: TimeInterval?
    /// The approved `confirm` mentioned a password, so it may cover the next action's password checks.
    private var confirmCoversPassword = false
    /// The `confirm` right before the action being performed covers its password checks.
    private var actionIsConfirmed = false
    /// The text of the last approved `confirm`, taken (like `confirmApprovedAt`) by the next action.
    private var approvedConfirmText: String?
    /// The approved `confirm` right before the action being performed, whatever it said: it can cover
    /// the live Return/Space question when it names the same button (`LiveKeyCheck.Question`).
    private var precedingConfirm: String?
    /// Password fields the user approved typing into, each approval for that field only.
    private var approvedPasswordFields: [(element: AXUIElement, uptime: TimeInterval)] = []
    /// The last approved guarded-shortcut or `open` prompt, cleared by any other approval. It covers the default button
    /// that the step brings up, once.
    private var lastExactApproval: (prompt: String, uptime: TimeInterval)?
    /// Drops the rest of the batch after a failure or a "no", until `takeFeedback` or `cancelAll`.
    private var batchDrop = BatchDrop()
    /// The app this batch's last `open` brought forward, for the agent loop's done check.
    private(set) var openedAppPID: Int32?
    /// Set when an `open` returned before its app came to the front: keys wait for that app (see
    /// `ensureKeyboardTarget`). It ends when the app is in front, at the next observation, when the
    /// agent loop reads the feedback (`takeFeedback`, the end of a batch or instant run), on
    /// `cancelAll` (a new generation), or after `KeyboardTarget.Hold.lifetime`.
    private var keyboardHold: KeyboardTarget.Hold?
    /// When ⌘T (or ⌘N) was pressed, until something else is done: the next page belongs in that new tab, even if
    /// another tab has it.
    private var newTabAt: TimeInterval?
    private var newTabIsWindow = false
    /// When ⌘L or ⌘T was pressed: typing right after it waits for the address bar.
    private var addressBarAskedAt: TimeInterval?
    /// An address or search Blinky typed into the address bar without Return.
    private var waitingAddress: String?
    /// The page opened last, until something else is done, and its browser.
    private var openedPage: (url: URL, pid: pid_t)?
    private let windowControl = WindowControl()
    private static let newTabLifetime: TimeInterval = 30

    private static let logger = Logger(subsystem: "app.blinky", category: "executor")
    /// How long an approval stays usable (a `confirm` for the next action, a password approval for
    /// its field, a guarded shortcut for the button it brings up).
    private static let approvalWindow: TimeInterval = 15
    private static let maxFeedbackItems = 20
    private static let maxWait = 15_000
    private static let passwordPrompt = "Type into a password field?"
    private static let unknownFieldPrompt = "Type into a field that may be a password field?"
    /// Half the side of the square drawn around a point target.
    private static let pointAnnotationRadius: CGFloat = 22

    private static let clickSettle: Duration = .milliseconds(35)
    private static let keySettle: Duration = .milliseconds(15)
    private static let typeSettle: Duration = .milliseconds(10)
    /// After the island gives keyboard focus back, before keys are posted.
    private static let focusSettle: Duration = .milliseconds(40)
    /// Around a pointer action whose target was under one of Blinky's windows.
    private static let passThroughSettle: Duration = .milliseconds(15)
    /// Polling for focus to move after a Tab or Return, and the longest wait for it.
    private static let focusPoll: Duration = .milliseconds(15)
    private static let focusMoveTimeout: Duration = .milliseconds(250)
    /// Polling for focus to land after `set` clicks its target or after ⌘L, and the longest wait.
    private static let focusLandPoll: Duration = .milliseconds(25)
    private static let focusLandTimeout: Duration = .milliseconds(250)
    /// An address bar that opens as a panel (Dia's) has the focus before it takes text.
    private static let addressBarSettle: Duration = .milliseconds(150)
    private static let suggestionSettle: Duration = .milliseconds(300)
    private static let addressLandTimeout: Duration = .milliseconds(500)
    /// Polling for a held app to come to the front before keys are sent, and the longest wait.
    private static let keyboardTargetPoll: Duration = .milliseconds(25)
    private static let keyboardTargetTimeout: Duration = .milliseconds(500)

    init(resolver: any ElementResolving, overlay: any OverlayPresenting, settings: AppSettings,
         input: InputController = InputController(), launcher: AppLauncher = AppLauncher()) {
        self.resolver = resolver
        self.overlay = overlay
        self.settings = settings
        self.input = input
        self.launcher = launcher
        launcher.prewarm()
    }

    // MARK: - ActionExecuting

    func enqueue(_ action: Action) {
        guard !action.isControl else { return }
        if batchDrop.isDropping {
            batchDrop.drop(action)
            Self.logger.info("Dropped \(action.actuationKind, privacy: .public) after a failed or declined command")
            return
        }
        queue.append(action)
        startWorkerIfNeeded()
    }

    func enqueueQuestion(_ text: String) {
        if case .confirm = queue.last { queue.removeLast() } else if queue.isEmpty { heldConfirm = nil }
        ownQuestions.insert(text)
        enqueue(.confirm(text))
    }

    func drain() async {
        // A question that ends the queue has no action to wait for: `look` does nothing here but let it be asked.
        var endsOnQuestion = queue.isEmpty && heldConfirm != nil
        if case .confirm = queue.last { endsOnQuestion = true }
        if endsOnQuestion {
            queue.append(.look(screenshot: false))
            startWorkerIfNeeded()
        }
        guard isBusy else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled || !isBusy {
                    continuation.resume()
                } else {
                    drainWaiters[id] = continuation
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in self?.resumeDrainWaiter(id) }
        }
    }

    func cancelAll() {
        generation &+= 1
        queue.removeAll()
        worker?.cancel()
        worker = nil
        batchDrop = BatchDrop()
        heldConfirm = nil
        ownQuestions = []
        confirmApprovedAt = nil
        confirmCoversPassword = false
        actionIsConfirmed = false
        approvedConfirmText = nil
        precedingConfirm = nil
        forgetApprovals()
        openedAppPID = nil
        waitingAddress = nil
        openedPage = nil
        addressBarAskedAt = nil
        resumePauseWaiters() // a paused (now stale) worker wakes up and exits
        resumeDrainWaiters()
    }

    func forgetApprovals() {
        approvedPasswordFields.removeAll()
        lastExactApproval = nil
        approvedStep = nil
    }

    func takeFeedback() -> [String] {
        var items = feedback
        if let note = batchDrop.takeNote() { items.append(note) }
        feedback.removeAll()
        keyboardHold = nil // the batch is over; the next one starts from a fresh look
        openedAppPID = nil
        // A `confirm` covers the next action of its own batch only. One whose action never ran (the line
        // after it was refused before reaching the queue) must not carry into the next turn.
        heldConfirm = nil
        ownQuestions = []
        confirmApprovedAt = nil
        confirmCoversPassword = false
        approvedConfirmText = nil
        precedingConfirm = nil
        return items
    }

    // MARK: - Queue

    private var isBusy: Bool { worker != nil || !queue.isEmpty }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        let generation = generation
        worker = Task { [weak self] in
            await self?.runQueue(generation: generation)
        }
    }

    private func runQueue(generation gen: Int) async {
        while gen == generation, !Task.isCancelled {
            if isPaused {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    pauseWaiters.append(continuation)
                }
                continue
            }
            guard !queue.isEmpty else { break }
            let action = queue.removeFirst()
            await perform(action, generation: gen)
        }
        // After cancelAll, the new generation owns `worker` and the drainers were already resumed.
        guard gen == generation else { return }
        worker = nil
        resumeDrainWaiters()
    }

    private func resumeDrainWaiters() {
        let waiters = drainWaiters
        drainWaiters.removeAll()
        for waiter in waiters.values { waiter.resume() }
    }

    private func resumeDrainWaiter(_ id: UUID) {
        drainWaiters.removeValue(forKey: id)?.resume()
    }

    private func resumePauseWaiters() {
        let waiters = pauseWaiters
        pauseWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func addFeedback(_ text: String) {
        feedback.append(text)
        if feedback.count > Self.maxFeedbackItems {
            feedback.removeFirst(feedback.count - Self.maxFeedbackItems)
        }
    }

    // MARK: - Performing

    private enum ExecutorError: Error {
        /// Reported to the delegate and fed back to the model.
        case failed(String)
        /// The user said no: feed back and drop the rest of the queue.
        case declined(String)
    }

    /// `verify` found a button or field disabled; `resolveEnabled` gives it a moment before refusing.
    private struct DisabledTarget: Error {
        let message: String
    }

    /// Where an action lands on screen.
    private struct ResolvedTarget {
        var point: CGPoint
        var element: ResolvedElement?
    }

    private func perform(_ action: Action, generation gen: Int) async {
        let started = ContinuousClock.now
        let outcome: String
        do {
            try await execute(action, generation: gen)
            outcome = "done"
        } catch ExecutorError.failed(let message) {
            outcome = "failed"
            if gen == generation {
                addFeedback(message)
                if BatchDrop.failureDropsRest(action) {
                    batchDrop.start(.failed(action.shortDescription), dropping: queue)
                    queue.removeAll()
                }
                delegate?.executorDidFail(action, error: message)
                // The message can carry an `open` target (a URL or search text): keep it out of the
                // persisted log.
                Self.logger.error("\(action.actuationKind, privacy: .public) failed: \(message, privacy: .private)")
            }
        } catch ExecutorError.declined(let message) {
            outcome = "declined"
            if gen == generation {
                addFeedback("User declined: \(message)")
                heldConfirm = nil
                batchDrop.start(.declined, dropping: queue)
                queue.removeAll()
            }
        } catch {
            outcome = "cancelled"
        }
        let elapsed = (ContinuousClock.now - started).actuationMilliseconds
        Self.logger.debug("\(action.actuationKind, privacy: .public) \(outcome, privacy: .public) in \(elapsed, format: .fixed(precision: 1)) ms")
    }

    private func execute(_ action: Action, generation gen: Int) async throws {
        if let held = heldConfirm {
            heldConfirm = nil
            if case let .confirm(next) = action { heldConfirm = next }
            try await ask(held, before: action, generation: gen)
        } else if case let .confirm(first) = action {
            heldConfirm = first
        }
        if action.touchesUI {
            // An approved `confirm` that mentioned a password covers the next action that does
            // something, and only that one.
            let confirmIsFresh = confirmApprovedAt.map {
                ProcessInfo.processInfo.systemUptime - $0 < Self.approvalWindow
            } ?? false
            actionIsConfirmed = confirmCoversPassword && confirmIsFresh
            precedingConfirm = confirmIsFresh ? approvedConfirmText : nil
            confirmApprovedAt = nil
            confirmCoversPassword = false
            approvedConfirmText = nil
            if precedingConfirm == nil { approvedStep = nil }
        }
        // What was pointed out may move or go away now.
        if action.touchesUI { overlay.endExplanation() }
        let hadNewTab = hasNewTab
        let addressBarAsked = addressBarAskedAt
        if action.touchesUI {
            if case .open = action {} else { newTabAt = nil }
            addressBarAskedAt = nil
            waitingAddress = nil
            openedPage = nil
        }
        switch action {
        case let .click(target, button, count, modifiers):
            let mods = modifiers.isEmpty ? "" : " with " + KeyCombo(modifiers: modifiers, key: "").displayName
            announce(action, "\(Self.clickVerb(button: button, count: count)) \(phrase(for: target))\(mods)")
            try await click(resolveEnabled(target), button: button, count: count, modifiers: modifiers, generation: gen)

        case .move(let target):
            announce(action, "Move to \(phrase(for: target))")
            let point = try resolve(target).point
            try await withPointerPassThrough(at: [point]) {
                await glide(to: point)
            }

        case let .drag(from, to):
            announce(action, "Drag \(phrase(for: from)) to \(phrase(for: to))")
            let start = try resolve(from)
            let end = try resolve(to)
            try await checkPoint(start, generation: gen) // Let go on the same button, a drag is a click.
            try await withPointerPassThrough(at: [start.point, end.point]) {
                await glide(to: start.point)
                try Task.checkCancellation()
                let duration = max(0.2, settings.mouseSpeed.glideDuration * 1.5)
                overlay.moveAgentCursor(to: end.point, duration: duration)
                await input.drag(from: start.point, to: end.point, duration: duration)
                await settle(Self.clickSettle)
            }

        case let .scroll(target, dx, dy):
            announce(action, Self.scrollDescription(dx: dx, dy: dy) + (target.map { " in \(phrase(for: $0))" } ?? ""))
            let point = try target.map { try resolve($0).point }
            // Without a target the wheel event goes wherever the pointer is, which may be the island
            // the user just clicked into.
            try await withPointerPassThrough(at: [point ?? input.mouseLocation]) {
                if let point {
                    await glide(to: point)
                    try Task.checkCancellation()
                }
                await input.scroll(at: point, dx: dx, dy: dy)
            }

        case .type(let text):
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            if let addressBarAsked, ProcessInfo.processInfo.systemUptime - addressBarAsked < 3 { try await waitForAddressBar() }
            let field = await ActuationAX.focusedField()
            try Task.checkCancellation()
            announce(action, Self.typeDescription(Self.firstPart(of: text), into: field))
            try await checkPasswordField(field, generation: gen)
            if hadNewTab { newTabAt = ProcessInfo.processInfo.systemUptime } // Still that tab, when an address goes into it.
            try await typeGuarded(text, firstField: field, action: action, generation: gen)
            if !text.contains(where: \.isNewline), let browser = AppLauncher.frontmostBrowserWithWindow(),
               await isAddressBarFocused(browserPID: browser.pid) { waitingAddress = text }

        case let .set(target, text):
            try await set(target, to: text, action: action, generation: gen)

        case .key(let combos):
            announce(action, "Press " + combos.map(\.displayName).joined(separator: " "))
            let unknown = input.unknownKeys(in: combos)
            guard unknown.isEmpty else {
                throw ExecutorError.failed("unknown key " + unknown.map { "\"\($0)\"" }.joined(separator: ", "))
            }
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            try Task.checkCancellation()
            if hadNewTab { newTabAt = ProcessInfo.processInfo.systemUptime }
            try await pressCheckingLiveTargets(combos, generation: gen)
            if combos.last == Self.selectAll { await makeSureAllIsSelected() }
            if hadNewTab, !combos.allSatisfy({ $0 == KeyCombo(modifiers: [.command], key: "l") }) { newTabAt = nil }
            if let last = combos.last, last.modifiers == [.command], ["t", "n", "l"].contains(last.key.lowercased()) {
                addressBarAskedAt = ProcessInfo.processInfo.systemUptime
            }
            if let last = combos.last, last.modifiers == [.command], ["t", "n"].contains(last.key.lowercased()) {
                newTabAt = ProcessInfo.processInfo.systemUptime
                newTabIsWindow = last.key.lowercased() == "n"
            }
            await settle(Self.keySettle)

        case .open(let target, let inNewTab):
            announce(action, "Open \(target.truncatedForDisplay(48))")
            if let url = await launcher.page(for: target) {
                try await openPage(url, inNewTab: inNewTab, generation: gen)
                break
            }
            let result = try await launcherResult {
                try await self.launcher.open(target) { prompt in
                    try await self.requireExactApproval(prompt, generation: gen)
                }
            }
            adoptOpenResult(result, note: nil, generation: gen)

        case .window(let command):
            announce(action, action.shortDescription)
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            try Task.checkCancellation()
            do { addFeedback(try await windowControl.perform(command)) } catch let problem as WindowControl.Problem {
                throw ExecutorError.failed(problem.message)
            }

        case .wait(let milliseconds):
            announce(action, action.shortDescription)
            try await Task.sleep(for: .milliseconds(min(max(milliseconds, 0), Self.maxWait)))

        case .say(let text):
            announce(action, CleanWords.clean(text).truncatedForDisplay(60))
            delegate?.executorDidSay(text)

        case .show(let request):
            announce(action, request.description)
            do {
                if let question = try await questionBefore(request) { try await askUser(question, generation: gen) }
                guard gen == generation else { throw CancellationError() }
                let widget = try await findWidget(request)
                guard gen == generation else { throw CancellationError() }
                if let widget { delegate?.executorDidShow(widget, for: request) }
            } catch let problem as WidgetProblem {
                throw ExecutorError.failed("\(request.description): \(problem.message)")
            }

        case .annotate(let asWritten):
            let annotation = CleanWords.clean(asWritten)
            announce(.annotate(annotation), Action.annotate(annotation).shortDescription)
            overlay.showAnnotation(try resolveAnnotation(annotation))
            if annotation.kind == .explain {
                delegate?.executorDidExplain(annotation.narration)
                try await narrate(annotation.narration)
            }

        case .clearAnnotations:
            announce(action, action.shortDescription)
            overlay.clearAnnotations()

        case .confirm:
            return // asked before the next action
        case .look, .done, .unfinished, .bye, .dictate, .untype:
            return // handled by the agent loop
        }
    }

    private func announce(_ action: Action, _ description: String) {
        delegate?.executorWillPerform(action, description: description)
    }

    // MARK: - Pointer actions

    private func click(_ target: ResolvedTarget, button: MouseButton, count: Int, modifiers: [KeyModifier],
                       generation gen: Int) async throws {
        if button == .left { try await checkPoint(target, generation: gen) }
        try await withPointerPassThrough(at: [target.point]) {
            await glide(to: target.point)
            try Task.checkCancellation()

            // Menu items respond reliably to AXPress (no hover/timing issues); fall back to clicking.
            if button == .left, count == 1, modifiers.isEmpty,
               let element = target.element, let axElement = element.axElement,
               element.info.isMenuBarItem || element.info.role == "AXMenuItem" || element.info.role == "AXMenuBarItem" {
                let outcome = await ActuationAX.press(axElement)
                try Task.checkCancellation()
                if outcome == .performed {
                    overlay.showClickRipple(at: target.point)
                    await settle(Self.clickSettle)
                    return
                }
            }

            await input.click(at: target.point, button: button, count: count, modifiers: modifiers)
            overlay.showClickRipple(at: target.point)
            await settle(Self.clickSettle)
        }
    }

    /// Asks before pressing at a bare position when what is there now sends, buys or deletes, or accepts a warning. The
    /// risk gate judged the screen the model saw, not a menu or dialog that came up since. The question may close that
    /// menu, so the spot is read again after it.
    private func checkPoint(_ target: ResolvedTarget, generation gen: Int) async throws {
        guard target.element == nil, let control = await ActuationAX.control(at: target.point) else { return }
        try Task.checkCancellation()
        guard let question = clickQuestion(control) else { return }
        if let confirm = precedingConfirm, question.isCovered(byConfirm: confirm) { return }
        try await askUser(question.text, generation: gen)
        lastExactApproval = nil
        guard await ActuationAX.control(at: target.point)?.label == control.label else {
            throw ExecutorError.failed("“\(control.label.truncatedForDisplay(30))” is no longer there; look again")
        }
        try Task.checkCancellation()
    }

    private func clickQuestion(_ control: UIElementInfo) -> LiveKeyCheck.Question? {
        LiveKeyCheck.clickQuestion(control, appName: NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app")
    }

    /// Focuses the target, checks that the focus landed on it, selects all, then types the text
    /// (or deletes when empty). A target that can never take text, or a focus that stays elsewhere
    /// (the click hit a label or padding), is refused before ⌘A, so a document or page around the
    /// field is never selected and replaced.
    private func set(_ target: Target, to text: String, action: Action, generation gen: Int) async throws {
        let info = elementInfo(for: target)
        if case .element(let id) = target, let refusal = SetFocusCheck.preflight(targetRole: info?.role, id: id) {
            throw ExecutorError.failed(refusal)
        }
        let knownSecure = info?.isSecure ?? false
        announce(action, knownSecure
                 ? "Fill password field \(phrase(for: target))"
                 : "Set \(phrase(for: target)) to “\(Self.firstPart(of: text).truncatedForDisplay(32))”")
        let resolved = try await resolveEnabled(target)
        if knownSecure {
            let field = ActuationAX.FocusedField(element: resolved.element?.axElement, role: nil, security: .secure)
            try await checkPasswordField(field, generation: gen)
        }

        let field: ActuationAX.FocusedField
        if !knownSecure, let focused = await focusWithoutClicking(resolved) {
            field = focused
        } else {
            try await checkPoint(resolved, generation: gen)
            try await withPointerPassThrough(at: [resolved.point]) {
                await glide(to: resolved.point)
                try Task.checkCancellation()
                await input.click(at: resolved.point, button: .left, count: 1, modifiers: [])
                overlay.showClickRipple(at: resolved.point)
                await settle(Self.clickSettle)
            }
            try Task.checkCancellation()
            await prepareKeyboard()
            field = try await focusAfterClick(on: resolved, target: target)
        }
        try Task.checkCancellation()
        try await ensureKeyboardTarget()
        // The element list may not have flagged it (e.g. a coordinate target): check what got focus.
        if !knownSecure { try await checkPasswordField(field, generation: gen) }
        await prepareKeyboard() // a question takes the keyboard
        try Task.checkCancellation()

        await input.press([KeyCombo(modifiers: [.command], key: "a")])
        await settle(Self.keySettle)
        try Task.checkCancellation()
        if text.isEmpty {
            await input.press([KeyCombo(key: "delete")])
            await settle(Self.keySettle)
        } else {
            try await typeGuarded(text, firstField: field, action: action, generation: gen)
        }
    }

    /// The fast way into a native field: ask the app to focus it through accessibility, skipping
    /// the glide and the click. Only for an element of the frontmost app (AX focus doesn't
    /// activate an app, so keys would go elsewhere), and only when reading the focus back shows
    /// the target has it. Nil means "click it instead".
    private func focusWithoutClicking(_ resolved: ResolvedTarget) async -> ActuationAX.FocusedField? {
        guard let element = resolved.element, let axElement = element.axElement,
              element.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        await prepareKeyboard()
        guard !Task.isCancelled, await ActuationAX.setFocused(axElement) else { return nil }
        let field = await ActuationAX.focusedField()
        let relation = await ActuationAX.relation(of: field.element, to: axElement)
        return SetFocusCheck.focusLanded(focusedRole: field.role, relation: relation) ? field : nil
    }

    /// After `set` clicked its target, reads the focus until it lands on the target (see
    /// `SetFocusCheck.decide`) and returns that reading; throws when it never does.
    private func focusAfterClick(on resolved: ResolvedTarget, target: Target) async throws -> ActuationAX.FocusedField {
        let axTarget = resolved.element?.axElement
        let name: String
        switch target {
        case .element(let id): name = "#\(id)"
        case .point(let point): name = Self.pointText(point)
        }
        let deadline = ContinuousClock.now + Self.focusLandTimeout
        while true {
            let deadlinePassed = ContinuousClock.now >= deadline
            let field = await ActuationAX.focusedField()
            try Task.checkCancellation()
            var relation = SetFocusCheck.FocusRelation.unknown
            if let axTarget { relation = await ActuationAX.relation(of: field.element, to: axTarget) }
            switch SetFocusCheck.decide(targetIsElement: axTarget != nil, focusedRole: field.role, relation: relation,
                                        deadlinePassed: deadlinePassed, targetName: name) {
            case .proceed:
                return field
            case .wait:
                await settle(Self.focusLandPoll)
                try Task.checkCancellation()
            case .refuse(let message):
                throw ExecutorError.failed(message)
            }
        }
    }

    /// Runs a pointer action while Blinky's own windows at `points` let mouse events through.
    /// Perception never shows those windows (the island at the top center of the screen),
    /// so the model aims at what is under them; without this the click, scroll or hover would land
    /// on the island, and a click would also give it keyboard focus.
    private func withPointerPassThrough(at points: [CGPoint], _ body: () async throws -> Void) async throws {
        let windows = ActuationWindows.letMouseThrough(at: points)
        guard !windows.isEmpty else { return try await body() }
        defer { ActuationWindows.restoreMouse(windows) }
        await settle(Self.passThroughSettle) // let the window server apply it before the first event
        try await body()
        await settle(Self.passThroughSettle) // route the last events before the island takes the mouse back
    }

    /// Glides the real pointer and the overlay's cursor badge together.
    private func glide(to point: CGPoint) async {
        let duration = glideDuration(to: point)
        overlay.moveAgentCursor(to: point, duration: duration)
        await input.moveMouse(to: point, duration: duration)
    }

    /// The configured glide, shortened for short hops (40 % minimum, full length from 600 pt).
    private func glideDuration(to point: CGPoint) -> TimeInterval {
        let base = settings.mouseSpeed.glideDuration
        guard base > 0 else { return 0 }
        let from = input.mouseLocation
        let distance = Double(hypot(point.x - from.x, point.y - from.y))
        guard distance >= 1 else { return 0 }
        return base * min(1, max(0.4, distance / 600))
    }

    /// Short sleep so the target app can keep up; cancellation is noticed by the next check.
    private func settle(_ duration: Duration) async {
        try? await Task.sleep(for: duration)
    }

    // MARK: - Keyboard actions

    /// The island keeps the keyboard while the user types or answers a
    /// question; hand it back to the app being controlled before posting keys.
    private func prepareKeyboard() async {
        if ActuationWindows.resignKeyFocus() { await settle(Self.focusSettle) }
    }

    /// Refuses to post keys when they would go to the wrong app: a system dialog the model hasn't
    /// seen is in front, or an `open` returned before its app came to the front (`keyboardHold`).
    /// In the second case it waits up to 500 ms for that app first. It never activates the app
    /// itself: that could pull focus away from a dialog the app just opened. Costs one frontmost
    /// lookup when nothing is held.
    private func ensureKeyboardTarget() async throws {
        let front = NSWorkspace.shared.frontmostApplication
        let observedBundle = resolver.lastObservation?.bundleID
        if KeyboardTarget.isUnseenSystemPrompt(frontBundle: front?.bundleIdentifier, observedBundle: observedBundle) {
            Self.logger.info("Keys refused: \(front?.bundleIdentifier ?? "?", privacy: .public) is in front, observed \(observedBundle ?? "?", privacy: .public)")
            throw ExecutorError.failed(KeyboardTarget.systemPromptMessage(front: front?.localizedName))
        }
        guard var hold = activeKeyboardHold() else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // After one refusal in this batch, later keys are refused at once instead of waiting again.
        let deadline = ContinuousClock.now + (hold.refused ? .zero : Self.keyboardTargetTimeout)
        while true {
            let front = NSWorkspace.shared.frontmostApplication
            switch KeyboardTarget.verdict(pending: hold.pid, front: front?.processIdentifier, ownPID: ownPID,
                                          deadlinePassed: ContinuousClock.now >= deadline) {
            case .proceed:
                keyboardHold = nil
                return
            case .wait:
                try await Task.sleep(for: Self.keyboardTargetPoll)
            case .refuse:
                hold.refused = true
                keyboardHold = hold
                let expectedBundle = NSRunningApplication(processIdentifier: hold.pid)?.bundleIdentifier
                Self.logger.info("Keys refused: \(front?.bundleIdentifier ?? "?", privacy: .public) is in front, not \(expectedBundle ?? "?", privacy: .public)")
                throw ExecutorError.failed(KeyboardTarget.refusalMessage(front: front?.localizedName, expected: hold.name))
            }
        }
    }

    /// The keyboard hold, unless it has ended (the model looked again, the queue was cancelled, or
    /// it expired).
    private func activeKeyboardHold() -> KeyboardTarget.Hold? {
        guard let hold = keyboardHold else { return nil }
        if hold.isStale(observationStamp: resolver.lastObservation?.timestamp, generation: generation,
                        now: ProcessInfo.processInfo.systemUptime) {
            keyboardHold = nil
            return nil
        }
        return hold
    }

    /// Shows a web page. An open tab that has it comes first (`AppLauncher.openPage`), else it gets a new one. It loads in
    /// the tab in front when that one was just made for it, is empty, or shows the same site: "open YouTube" and then
    /// "play a video" is one tab.
    private func openPage(_ url: URL, inNewTab: Bool, generation gen: Int) async throws {
        try await bringUp(url, inNewTab: inNewTab, generation: gen)
        if let pid = openedAppPID { openedPage = (url, pid) }
    }

    private var hasNewTab: Bool { newTabAt.map { ProcessInfo.processInfo.systemUptime - $0 < Self.newTabLifetime } ?? false }

    private func bringUp(_ url: URL, inNewTab: Bool, generation gen: Int) async throws {
        let hasNewTab = hasNewTab
        newTabAt = nil
        var emptyTab: AppLauncher.FrontBrowser?
        // While keys are held for another app, no keys: the page opens through the launcher.
        if activeKeyboardHold() == nil, let browser = AppLauncher.frontmostBrowserWithWindow() {
            let front = await OpenWindows.frontPage(of: browser.pid, asked: url)
            let hasCommandBar = browser.bundleID.map(KnownApps.commandBarBundleIDs.contains) ?? false
            if hasNewTab || inNewTab {
                // ⌘T was pressed for this page, or the tab in front is still empty: no third one.
                if hasNewTab || front.isEmpty, !hasCommandBar { return try await load(url, in: browser, generation: gen) }
                if hasNewTab, !newTabIsWindow, front.isEmpty { await closeOwnEmptyTab() }
                return adoptOpenResult(try await launcherResult { try await self.launcher.openWebPage(url, in: browser) }, note: nil, generation: gen)
            }
            if front.isSite, !front.isPage { return try await load(url, in: browser, generation: gen) }
            if front.isEmpty, !hasCommandBar { emptyTab = browser }
        }
        let result = try await launcherResult {
            inNewTab || hasNewTab ? try await self.launcher.openNewTab(url) : try await self.launcher.openPage(url, emptyTab: emptyTab)
        }
        if let browser = result.loadsIn { return try await load(url, in: browser, generation: gen) }
        adoptOpenResult(result, note: nil, generation: gen)
    }

    /// Loads `url` in the tab in front of `browser`, or in a new one when the address bar doesn't take the focus.
    private func load(_ url: URL, in browser: AppLauncher.FrontBrowser, generation gen: Int) async throws {
        if activeKeyboardHold() == nil, try await openInCurrentTab(url, in: browser) {
            openedAppPID = browser.pid
            addFeedback("opened \(url.absoluteString.truncatedForDisplay(80)) in the current \(browser.name) tab")
            return
        }
        adoptOpenResult(try await launcherResult { try await self.launcher.openWebPage(url, in: browser) }, note: nil, generation: gen)
    }

    /// Loads `url` in the frontmost browser's current tab: ⌘L, then the address and Return, but
    /// only once the focus is in the browser's address bar and not in a field of the page. False
    /// when it never got there (nothing was typed).
    private func openInCurrentTab(_ url: URL, in browser: AppLauncher.FrontBrowser) async throws -> Bool {
        await prepareKeyboard()
        try Task.checkCancellation()
        await input.press([KeyCombo(modifiers: [.command], key: "l")])
        await settle(Self.keySettle)
        let deadline = ContinuousClock.now + Self.focusLandTimeout
        while true {
            try Task.checkCancellation()
            if await isAddressBarFocused(browserPID: browser.pid) { break }
            guard ContinuousClock.now < deadline else { return false }
            await settle(Self.focusLandPoll)
        }
        try Task.checkCancellation()
        await settle(Self.addressBarSettle)
        await input.type(url.absoluteString)
        // A field that looks for suggestions may take the text in later: Return before that opens nothing, or the wrong page.
        let host = url.host ?? ""
        let typed = ContinuousClock.now + Self.addressLandTimeout
        while ContinuousClock.now < typed, let text = await addressBarText(), !text.contains(host) { await settle(Self.focusLandPoll) }
        return try await submitAddress(in: browser)
    }

    /// Presses Return in the address bar and makes sure that it took what is in it: false when it still waits there after a
    /// second try.
    private func submitAddress(in browser: AppLauncher.FrontBrowser) async throws -> Bool {
        for _ in 0..<2 {
            // Return takes the suggestion that is picked, at first the page that is there.
            if await isCommandBarFocused(browserPID: browser.pid) { await settle(Self.suggestionSettle) }
            try Task.checkCancellation()
            await input.press([KeyCombo(key: "return")])
            await settle(Self.keySettle)
            // The focus goes to the page once the address is taken; a bar of its own closes.
            let taken = ContinuousClock.now + Self.addressLandTimeout
            while ContinuousClock.now < taken {
                try Task.checkCancellation()
                guard await isAddressBarFocused(browserPID: browser.pid), await addressBarText()?.isEmpty == false else { return true }
                await settle(Self.focusLandPoll)
            }
        }
        // A normal address bar may keep the focus.
        return await !isCommandBarFocused(browserPID: browser.pid)
    }

    /// Return for an address or search that was typed into the address bar of the browser in front. False when the focus isn't there:
    /// then Return is a key like any other.
    private func submitTypedAddress(_ typed: String?, generation gen: Int) async throws -> Bool {
        guard let browser = AppLauncher.frontmostBrowserWithWindow(), await isAddressBarFocused(browserPID: browser.pid),
              let shown = await addressBarText(), !shown.isEmpty else { return false }
        if try await submitAddress(in: browser) {
            openedAppPID = browser.pid
            if let url = typed.flatMap(OpenPages.address(typed:)) ?? OpenPages.address(typed: shown) { openedPage = (url, browser.pid) }
            return true
        }
        // Dia's bar in an empty tab doesn't take a Return that Blinky presses: the page opens without it.
        guard let url = typed.flatMap(OpenPages.address(typed:)) ?? OpenPages.address(typed: shown) else {
            throw ExecutorError.failed("Return didn't open “\(shown.truncatedForDisplay(60))”: it is still in the address bar. Use `open` with the "
                + "address of the page or the search")
        }
        if hasNewTab, !newTabIsWindow, await OpenWindows.isFrontTabEmpty(of: browser.pid) { await closeOwnEmptyTab() } else {
            await input.press([KeyCombo(key: "escape")])
            await settle(Self.keySettle)
        }
        newTabAt = nil
        adoptOpenResult(try await launcherResult { try await self.launcher.openWebPage(url, in: browser) }, note: nil, generation: gen)
        openedPage = (url, browser.pid)
        return true
    }

    private static let selectAll = KeyCombo(modifiers: [.command], key: "a")

    /// The first ⌘A after typing a word that macOS wants to correct only accepts the correction. What is typed next would then be
    /// added to the text instead of replacing it.
    private func makeSureAllIsSelected() async {
        await settle(Self.focusSettle)
        guard let state = await ActuationAX.focusedTextProbe()?.state, (state.length ?? 0) > 0, state.selectionLength == 0 else { return }
        await input.press([Self.selectAll])
    }

    /// The tab ⌘T made, which Blinky can't load a page in.
    private func closeOwnEmptyTab() async {
        await prepareKeyboard()
        await input.press([KeyCombo(modifiers: [.command], key: "w")])
        await settle(Self.keySettle)
    }

    /// After ⌘L or ⌘T: the first letters typed before the address bar is ready would be lost.
    private func waitForAddressBar() async throws {
        guard let browser = AppLauncher.frontmostBrowserWithWindow() else { return }
        let deadline = ContinuousClock.now + Self.focusLandTimeout
        while !(await isAddressBarFocused(browserPID: browser.pid)) {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { return }
            await settle(Self.focusLandPoll)
        }
        if await isCommandBarFocused(browserPID: browser.pid) { await settle(Self.addressBarSettle) }
    }

    var mayHaveUnfinishedStep: Bool { waitingAddress != nil || openedPage != nil }

    func unfinishedStep() async -> UnfinishedStep? {
        if let typed = waitingAddress, let browser = AppLauncher.frontmostBrowserWithWindow(),
           await isAddressBarFocused(browserPID: browser.pid), await addressBarText()?.isEmpty == false {
            return UnfinishedStep("“\(typed.truncatedForDisplay(60))” is typed into the address bar but not opened: `key enter` opens it", mayStillCome: false)
        }
        if let openedPage, let app = NSRunningApplication(processIdentifier: openedPage.pid) {
            let name = app.localizedName ?? "the browser"
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != openedPage.pid { return UnfinishedStep("\(name) is not in front", mayStillCome: true) }
            if await OpenWindows.isFrontTabEmpty(of: openedPage.pid) {
                return UnfinishedStep("\(openedPage.url.absoluteString.truncatedForDisplay(80)) has not opened: the tab in front of \(name) is still empty",
                                      mayStillCome: true)
            }
        }
        return nil
    }

    private func addressBarText() async -> String? {
        guard let element = await ActuationAX.focusedField().element else { return nil }
        return await ActuationAX.identifierAndText(of: element).text
    }

    /// The address bar that opens as a panel and goes away once it has taken an address.
    private func isCommandBarFocused(browserPID: pid_t) async -> Bool {
        guard await isAddressBarFocused(browserPID: browserPID) else { return false }
        return await ActuationAX.focusedField().role == "AXTextArea"
    }

    /// Whether the keyboard focus is the address bar of the browser with `browserPID`.
    private func isAddressBarFocused(browserPID: pid_t) async -> Bool {
        let field = await ActuationAX.focusedField()
        guard let element = field.element else { return false }
        let pidMatches = ActuationAX.pid(of: element) == browserPID
        // Only walk the parents of something that could be an address bar.
        guard pidMatches, let role = field.role, AddressBarCheck.roles.contains(role) else { return false }
        let inWebArea = await ActuationAX.isInsideWebArea(element)
        let identifier = role == "AXTextArea" ? await ActuationAX.identifierAndText(of: element).identifier : nil
        return AddressBarCheck.accepts(role: role, identifier: identifier, inWebArea: inWebArea, pidMatches: pidMatches)
    }

    /// Runs a launcher call, turning its errors into feedback for the model; a decline and a
    /// cancellation pass through unchanged.
    private func launcherResult(_ body: () async throws -> AppLauncher.OpenResult) async throws -> AppLauncher.OpenResult {
        let result: AppLauncher.OpenResult
        do {
            result = try await body()
        } catch let error as ExecutorError {
            throw error // the user declined
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ExecutorError.failed(error.localizedDescription)
        }
        try Task.checkCancellation()
        return result
    }

    /// Reports what `open` did. When its app isn't in front yet, keys are held for it so they
    /// don't land in the previous app; an `open` that did bring its app forward ends any hold.
    private func adoptOpenResult(_ result: AppLauncher.OpenResult, note: String?, generation gen: Int) {
        var message = result.message
        if let note { message += " (\(note))" }
        openedAppPID = result.pid
        if let pending = result.notFrontmost {
            keyboardHold = KeyboardTarget.Hold(pid: pending.pid, name: pending.name,
                                               observationStamp: resolver.lastObservation?.timestamp, generation: gen,
                                               setAt: ProcessInfo.processInfo.systemUptime)
            message += "; keys wait for it and are refused if another app stays in front"
        } else {
            keyboardHold = nil
        }
        addFeedback(message)
    }

    /// Types `text` in parts that end after a run of Tabs or a Return, because those keys can move
    /// focus (from a user name to a password field, say). The caller has checked `firstField`, where
    /// the first part goes; before each later part the new focus is announced and checked the same
    /// way, so `type "name\tpassword"` can't skip the password question.
    private func typeGuarded(_ text: String, firstField: ActuationAX.FocusedField, action: Action,
                             generation gen: Int) async throws {
        let pastes = input.willPaste(text)
        let parts = pastes ? [text] : Self.focusParts(of: text)
        var field = firstField
        for (index, part) in parts.enumerated() {
            if index > 0 {
                field = await focusedField(after: parts[index - 1], previous: field)
                try Task.checkCancellation()
                announce(action, Self.typeDescription(part, into: field))
                try await checkPasswordField(field, generation: gen)
            }
            await prepareKeyboard()
            try Task.checkCancellation()
            if !pastes, LiveKeyCheck.typingPresses(part, role: field.role) { try await checkLiveKeyTarget("space", generation: gen) }
            // The part ends with its Return: check what it would press, once the keyboard is back with the
            // app (a password question just asked leaves the focus in Blinky's panel, which reads as
            // unknown), and after the text before it is in: typing can enable a default button ("Type the
            // name to confirm" sheets, a Send that stays disabled while empty). A paste inserts newlines as
            // text and presses nothing.
            if !pastes, let newline = part.firstIndex(where: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) {
                let before = String(part[..<newline])
                if !before.isEmpty {
                    await input.type(before)
                    await settle(Self.keySettle)
                    await prepareKeyboard()
                    try Task.checkCancellation()
                }
                if try await submitTypedAddress(before.isEmpty ? nil : before, generation: gen) { continue }
                try await checkLiveKeyTarget("return", generation: gen)
                await input.type(String(part[newline...]))
            } else {
                await input.type(part)
            }
        }
        await settle(Self.typeSettle)
    }

    /// Presses `combos` in order, checking the live target (`checkLiveKeyTarget`) right before each
    /// unmodified Return or Space, after the keys before it have been pressed. A guarded shortcut asks right before it
    /// too, each for itself, about the app that is in front by then.
    private func pressCheckingLiveTargets(_ combos: [KeyCombo], generation gen: Int) async throws {
        var pending: [KeyCombo] = []
        /// Presses what is waiting, so that a check sees where it led.
        func pressPending() async throws {
            guard !pending.isEmpty else { return }
            await input.press(pending)
            pending.removeAll()
            await settle(Self.keySettle)
            try Task.checkCancellation()
        }
        var mayDelete = false
        for combo in LiveKeyCheck.singlePresses(combos, frontBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) {
            if Self.guardedShortcuts.contains(where: { $0.matches(combo) }) { try await pressPending() }
            let front = NSWorkspace.shared.frontmostApplication
            if let prompt = Self.guardedShortcutPrompt(for: combo, bundleID: front?.bundleIdentifier, appName: front?.localizedName) {
                try await requireExactApproval(prompt, generation: gen)
                await prepareKeyboard() // a question takes the keyboard
                try Task.checkCancellation()
                mayDelete = false
            } else if !LiveKeyCheck.deletes(combo) {
                mayDelete = false // It may have moved the focus.
            } else if !mayDelete {
                try await pressPending()
                try await checkDeletion(generation: gen)
                mayDelete = true // One question for "delete delete".
            }
            if LiveKeyCheck.isGuarded(combo, frontBundleID: front?.bundleIdentifier) {
                try await pressPending()
                if combo == KeyCombo(key: "return"), try await submitTypedAddress(nil, generation: gen) { continue }
                try await checkLiveKeyTarget(combo.key, generation: gen)
            }
            pending.append(combo)
        }
        if !pending.isEmpty { await input.press(pending) }
    }

    /// The question before the Delete key when it would remove something other than text: a layer, a file, an email. A
    /// focus that can't be read asks too.
    private func deletionQuestion() async -> LiveKeyCheck.Question? {
        let focus = await ActuationAX.focusedField()
        let length = await ActuationAX.focusedTextProbe()?.state.length
        if LiveKeyCheck.editsText(role: focus.role, length: length) { return nil }
        return LiveKeyCheck.deletionQuestion(appName: NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app")
    }

    private func checkDeletion(generation gen: Int) async throws {
        let found = await deletionQuestion()
        try Task.checkCancellation()
        guard let question = found else { return }
        if let confirm = precedingConfirm, question.isCovered(byConfirm: confirm) { return }
        try await askUser(question.text, generation: gen)
        lastExactApproval = nil
        await prepareKeyboard() // a question takes the keyboard
        try Task.checkCancellation()
    }

    /// Asks before Return or Space (`key`) when what it would press now is a Send / Delete-style button,
    /// or a button accepting a warning in its sheet or dialog (`LiveKeyCheck`). The risk gate judged the
    /// screen from when the batch was sent; this sees a sheet an earlier command just opened and the
    /// window's default button. A target that can't be read asks nothing here (the gate's check stands),
    /// and an approved `confirm` or identical question right before covers it.
    private func checkLiveKeyTarget(_ key: String, generation gen: Int) async throws {
        let found = await liveQuestion(key)
        try Task.checkCancellation()
        guard let question = found else { return }
        if let confirm = precedingConfirm, question.isCovered(byConfirm: confirm) { return }
        // A guarded shortcut just approved covers the default button it brings up when its executor-written
        // prompt names it ("Empty the Trash (⇧⌘⌫)?" then Return on Finder's “Empty Trash”). Used up here: one
        // approval, one press. Model-written confirms never take this route.
        if let last = lastExactApproval, ProcessInfo.processInfo.systemUptime - last.uptime < Self.approvalWindow,
           question.isCovered(byConfirm: last.prompt) {
            lastExactApproval = nil
            return
        }
        // Every risky press is approved on its own: an identical question later (a second Send) asks again.
        try await askUser(question.text, generation: gen)
        lastExactApproval = nil
        await prepareKeyboard() // a question takes the keyboard
        try Task.checkCancellation()
    }

    private func liveQuestion(_ key: String) async -> LiveKeyCheck.Question? {
        let front = NSWorkspace.shared.frontmostApplication
        let appName = front?.localizedName ?? "the app"
        if let question = LiveKeyCheck.appQuestion(key: key, bundleID: front?.bundleIdentifier, appName: appName) { return question }
        guard let target = await ActuationAX.keyTarget(for: key) else { return nil }
        if let question = LiveKeyCheck.question(key: key, target: target, appName: appName) { return question }
        return key == "space" ? nil : LiveKeyCheck.formQuestion(focused: target.focused, screen: resolver.lastObservation,
                                                               frontBundleID: front?.bundleIdentifier, appName: appName)
    }

    /// The focus after typing `part`, which ended with Tabs or Returns. When the keys probably
    /// moved focus (a Tab, or Return in a single-line field, as in a two-step sign-in), polls until
    /// it changes, because apps (web views especially) update their accessibility focus a frame or
    /// more later. Multi-line text areas keep focus, so they get a single quick read.
    private func focusedField(after part: String, previous: ActuationAX.FocusedField) async -> ActuationAX.FocusedField {
        let role = previous.role
        let mayMoveFocus = role != kAXTextAreaRole
            && (part.contains("\t") || role == kAXTextFieldRole || role == kAXComboBoxRole)
        guard mayMoveFocus else { return await ActuationAX.focusedField() }
        let deadline = ContinuousClock.now + Self.focusMoveTimeout
        var field: ActuationAX.FocusedField
        repeat {
            await settle(Self.focusPoll)
            field = await ActuationAX.focusedField()
        } while field.isSameElement(as: previous) && ContinuousClock.now < deadline && !Task.isCancelled
        return field
    }

    /// Splits text after each run of Tabs and after every Return, because a Return can bring up what the next one
    /// answers: `"user\tpass\n\n"` → `["user\t", "pass\n", "\n"]`.
    static func focusParts(of text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        for character in text {
            let last = current.last
            if last == "\n" || last == "\r" || last == "\r\n" || (last == "\t" && !["\t", "\n", "\r", "\r\n"].contains(character)) {
                parts.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// The text up to the first Tab or Return run, for descriptions: later parts may go into a
    /// password field and are described when they are typed.
    private static func firstPart(of text: String) -> String {
        focusParts(of: text).first ?? text
    }

    /// The activity line for typing `text` into `field`; text bound for a field that is (or may
    /// be) a password field is never shown.
    private static func typeDescription(_ text: String, into field: ActuationAX.FocusedField) -> String {
        switch field.security {
        case .secure: return "Type into a password field"
        case .unknown: return "Type into the focused field"
        case .notSecure: return "Type “\(text.truncatedForDisplay(40))”"
        }
    }

    // MARK: - Targets

    /// Where `target` is now, for a click or `set`: a button or field whose live state says it is
    /// disabled is refused (acting on it would do nothing), after up to `ElementCheck.enabledWait` for
    /// it to turn enabled (a Next button that the text just typed enables can lag behind). An enabled
    /// or unreadable control costs nothing extra.
    private func resolveEnabled(_ target: Target) async throws -> ResolvedTarget {
        var refusal: String?
        let resolved = try await ElementCheck.untilEnabled { () -> ResolvedTarget? in
            do {
                return try resolve(target, requireEnabled: true)
            } catch let disabled as DisabledTarget {
                refusal = disabled.message
                return nil
            }
        }
        try Task.checkCancellation()
        guard let resolved else { throw ExecutorError.failed(refusal ?? "the target is disabled; look again") }
        return resolved
    }

    /// Where `target` is now. With `requireEnabled`, a button or field whose live state says it is
    /// disabled throws `DisabledTarget`.
    private func resolve(_ target: Target, requireEnabled: Bool = false) throws -> ResolvedTarget {
        switch target {
        case .element(let id):
            guard let element = resolver.resolve(elementID: id), let frame = currentFrame(of: element) else {
                throw ExecutorError.failed(Self.goneMessage(id))
            }
            guard let point = Self.onScreenPoint(in: frame) else {
                throw ExecutorError.failed("#\(id) is off screen; scroll it into view or look again")
            }
            try verify(element, id: id, at: point, requireEnabled: requireEnabled)
            return ResolvedTarget(point: point, element: element)
        case .point(let canvasPoint):
            let point = resolver.currentCanvas.toScreen(canvasPoint)
            guard ScreenGeometry.screen(containingQuartz: point) != nil else {
                throw ExecutorError.failed("\(Self.pointText(canvasPoint)) is outside the screen")
            }
            return ResolvedTarget(point: point, element: nil)
        }
    }

    /// Refuses to act on `#id` when it is no longer what the model saw: its role changed, its label changed in
    /// a way that matters (a "Cancel" that became "Delete": the risk gate judged the old label), it is a
    /// disabled button or field (with `requireEnabled`), or another window, sheet or app now covers it (the
    /// click would land on that instead). Reads that fail are not refusals.
    private func verify(_ element: ResolvedElement, id: Int, at point: CGPoint, requireEnabled: Bool) throws {
        guard let axElement = element.axElement else { return }
        if let live = ActuationAX.identity(of: axElement) {
            if requireEnabled,
               let refusal = ElementCheck.disabledRefusal(role: live.role ?? element.info.role, enabled: live.enabled,
                                                          id: id, label: live.label ?? element.info.label) {
                throw DisabledTarget(message: refusal)
            }
            if let role = live.role, !role.isEmpty, !element.info.role.isEmpty, role != element.info.role {
                throw ExecutorError.failed("#\(id) changed since you looked (it is now a different kind of element); look again")
            }
            if let label = live.label,
               ElementCheck.labelChangeMatters(role: element.info.role, old: element.info.label, new: label) {
                throw ExecutorError.failed("#\(id) changed from “\(element.info.label.truncatedForDisplay(30))” to “\(label.truncatedForDisplay(30))”; look again")
            }
        }
        switch ActuationAX.coverage(at: point, of: axElement, pid: element.pid) {
        case .coveredByApp(let name):
            throw ExecutorError.failed("#\(id) is covered by \(name); look again")
        case .coveredByWindow(let title):
            throw ExecutorError.failed("#\(id) is covered by \(title.map { "the window “\($0.truncatedForDisplay(30))”" } ?? "another window"); look again")
        case .coveredBySheet:
            throw ExecutorError.failed("#\(id) is behind an open sheet; use the sheet's buttons or close it, then look again")
        case .clear, .unknown:
            return
        }
    }

    /// The visible part of the element's live frame from its AX handle (falling back to the observed one); nil when
    /// the element is gone or has no size.
    private func currentFrame(of element: ResolvedElement) -> CGRect? {
        var frame = element.info.frame
        if let axElement = element.axElement {
            switch ActuationAX.currentFrame(of: axElement) {
            case .frame(let live):
                frame = ScreenAreas.visiblePart(of: live, full: element.fullFrame, seen: element.info.frame, clip: element.clip)
            case .gone: return nil
            case .unavailable: break
            }
        }
        return frame.width > 0 && frame.height > 0 ? frame : nil
    }

    /// The frame's center if it is on a display, else the center of its largest visible part.
    private static func onScreenPoint(in frame: CGRect) -> CGPoint? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if ScreenGeometry.screen(containingQuartz: center) != nil { return center }
        var best = CGRect.null
        for screen in NSScreen.screens {
            let visible = frame.intersection(ScreenGeometry.quartzFrame(of: screen))
            guard !visible.isNull, visible.width >= 1, visible.height >= 1 else { continue }
            if best.isNull || visible.width * visible.height > best.width * best.height { best = visible }
        }
        return best.isNull ? nil : CGPoint(x: best.midX, y: best.midY)
    }

    private func elementInfo(for target: Target) -> UIElementInfo? {
        guard case .element(let id) = target else { return nil }
        return resolver.resolve(elementID: id)?.info
    }

    /// `“Send”`, `button #12` (no label), `#12` (unknown) or `640,412`.
    private func phrase(for target: Target) -> String {
        switch target {
        case .element(let id):
            guard let info = resolver.resolve(elementID: id)?.info else { return "#\(id)" }
            let label = info.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty { return "“\(label.truncatedForDisplay(32))”" }
            return "\(ObservationFormatter.roleName(info.role, subrole: info.subrole)) #\(id)"
        case .point(let point):
            return Self.pointText(point)
        }
    }

    private static func pointText(_ point: CGPoint) -> String {
        "\(Int(point.x.rounded())),\(Int(point.y.rounded()))"
    }

    private static func goneMessage(_ id: Int) -> String {
        "#\(id) is no longer on screen; look again"
    }

    private static func clickVerb(button: MouseButton, count: Int) -> String {
        switch (button, count) {
        case (.right, _): return "Right-click"
        case (.middle, _): return "Middle-click"
        case (.left, 2): return "Double-click"
        case (.left, 3...): return "Triple-click"
        case (.left, _): return "Click"
        }
    }

    private static func scrollDescription(dx: Int, dy: Int) -> String {
        if dy != 0 { return "Scroll \(dy > 0 ? "down" : "up") \(abs(dy))" }
        return "Scroll \(dx > 0 ? "right" : "left") \(abs(dx))"
    }

    // MARK: - Annotations

    private func resolveAnnotation(_ annotation: Annotation) throws -> ResolvedAnnotation {
        let canvas = resolver.currentCanvas
        var rect: CGRect?
        if let canvasRect = annotation.rect {
            let written = canvas.toScreen(canvasRect.standardized)
            rect = ScreenAreas.match(written, in: resolver.areaFrames + resolver.elementFrames) ?? written
        } else if let target = annotation.target {
            switch target {
            case .element(let id):
                guard let element = resolver.resolve(elementID: id), let frame = currentFrame(of: element) else {
                    throw ExecutorError.failed(Self.goneMessage(id))
                }
                rect = frame
                if case .element(let last)? = annotation.through, let other = resolver.resolve(elementID: last),
                   let end = currentFrame(of: other) { rect = frame.union(end) }
            case .point(let canvasPoint):
                let point = canvas.toScreen(canvasPoint)
                let r = Self.pointAnnotationRadius
                rect = ScreenAreas.control(at: point, in: resolver.elementFrames)
                    ?? CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)
            }
        }
        return ResolvedAnnotation(kind: annotation.kind,
                                  rect: rect,
                                  points: annotation.points.map { canvas.toScreen($0) },
                                  label: annotation.label,
                                  detail: annotation.detail,
                                  color: Self.color(named: annotation.color))
    }

    /// Named system colors or `#RRGGBB` / `#RGB`; nil (overlay default) otherwise.
    private static func color(named raw: String?) -> NSColor? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty else {
            return nil
        }
        switch name {
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "blue": return .systemBlue
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "white": return .white
        case "black": return .black
        case "gray", "grey": return .systemGray
        case "cyan": return .systemCyan
        case "teal": return .systemTeal
        case "indigo": return .systemIndigo
        case "brown": return .systemBrown
        case "mint": return .systemMint
        default: break
        }
        guard name.hasPrefix("#") else { return nil }
        var hex = String(name.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255,
                       alpha: 1)
    }

    // MARK: - Confirmation

    /// Asks before typing into a password field, or into a field whose kind couldn't be read,
    /// unless the `confirm` right before this action covers it or the user already approved that
    /// very field. Approving a password field covers that field only.
    private func checkPasswordField(_ field: ActuationAX.FocusedField, generation gen: Int) async throws {
        let prompt: String
        switch field.security {
        case .notSecure:
            return
        case .secure:
            if actionIsConfirmed || isApprovedPasswordField(field.element) { return }
            prompt = Self.passwordPrompt
        case .unknown:
            if actionIsConfirmed { return }
            prompt = Self.unknownFieldPrompt
        }
        try await askUser(prompt, generation: gen)
        lastExactApproval = nil
        if field.security == .secure, let element = field.element {
            approvedPasswordFields.append((element: element, uptime: ProcessInfo.processInfo.systemUptime))
        }
    }

    /// Whether the user approved typing into this password field within the approval window.
    private func isApprovedPasswordField(_ element: AXUIElement?) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        approvedPasswordFields.removeAll { now - $0.uptime >= Self.approvalWindow }
        guard let element else { return false }
        return approvedPasswordFields.contains { CFEqual($0.element, element) }
    }

    /// Asks with an executor-written prompt naming the exact step (a guarded shortcut, or an
    /// `open` that could run something). Asks every time: the same words can mean another file or email by now, and
    /// other words in a `confirm` never count.
    private func requireExactApproval(_ prompt: String, generation gen: Int) async throws {
        // Asked a moment ago, in place of the `confirm` before this step. Used up: a second press asks again.
        if precedingConfirm == prompt { precedingConfirm = nil } else { try await askUser(prompt, generation: gen) }
        lastExactApproval = (prompt: prompt, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Asks the user; throws `.declined` on "no", or `CancellationError` if the queue was
    /// cancelled while the question was up. Callers record what the approval covers.
    private func askUser(_ message: String, generation gen: Int) async throws {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let approved = await delegate?.executorNeedsConfirmation(message) ?? false
        guard gen == generation, !Task.isCancelled else { throw CancellationError() }
        guard approved else { throw ExecutorError.declined(message) }
        approvedStep = (message, front, ProcessInfo.processInfo.systemUptime)
    }

    /// Asks the `confirm` that came right before `action`, or in its place the question that `action` would bring by
    /// itself. Nothing when the action only answers an app's own "Are you sure?" to what was approved just before.
    private func ask(_ confirm: String, before action: Action, generation gen: Int) async throws {
        if case let .click(.element(id), .left, _, _) = action, let step = approvedStep,
           step.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier,
           ProcessInfo.processInfo.systemUptime - step.uptime < Self.approvalWindow,
           let element = resolver.lastObservation?.elements.first(where: { $0.id == id }),
           LiveKeyCheck.repeatsDeletion(element, approved: step.question) { return }
        let own = ownQuestions.contains(confirm) ? nil : try await ownQuestion(of: action)
        let question = Action.confirm(own?.asked(insteadOf: confirm) ?? confirm)
        guard case let .confirm(text) = question else { return }
        announce(question, question.shortDescription)
        try await askUser(text, generation: gen)
        confirmApprovedAt = ProcessInfo.processInfo.systemUptime
        confirmCoversPassword = PasswordCheck.confirmCovers(text)
        approvedConfirmText = text
        lastExactApproval = nil
    }

    /// The question `action` would ask first if it ran now. The checks right before a press still run after it.
    private func ownQuestion(of action: Action) async throws -> LiveKeyCheck.Question? {
        switch action {
        case let .key(combos):
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            let front = NSWorkspace.shared.frontmostApplication
            let shortcut = combos.lazy.compactMap {
                Self.guardedShortcutPrompt(for: $0, bundleID: front?.bundleIdentifier, appName: front?.localizedName)
            }.first
            if let shortcut { return LiveKeyCheck.Question(text: shortcut) }
            guard let first = combos.first else { return nil }
            if LiveKeyCheck.deletes(first) { return await deletionQuestion() }
            return LiveKeyCheck.isGuarded(first, frontBundleID: front?.bundleIdentifier) ? await liveQuestion(first.key) : nil
        case let .type(text):
            await prepareKeyboard()
            try await ensureKeyboardTarget()
            switch await ActuationAX.focusedField().security {
            case .secure: return LiveKeyCheck.Question(text: Self.passwordPrompt, waiverWords: ["password"])
            case .unknown: return LiveKeyCheck.Question(text: Self.unknownFieldPrompt, waiverWords: ["password"])
            case .notSecure: return text.contains(where: \.isNewline) && !input.willPaste(text) ? await liveQuestion("return") : nil
            }
        case let .click(target, .left, _, _), let .drag(target, _), let .set(target, _):
            let target = try resolve(target)
            guard target.element == nil else { return nil }
            return await ActuationAX.control(at: target.point).flatMap(clickQuestion)
        case let .open(target, _):
            return AppLauncher.question(before: target).map { LiveKeyCheck.Question(text: $0) }
        default:
            return nil
        }
    }

    private struct GuardedShortcut {
        let modifiers: Set<KeyModifier>
        let key: String
        let finderOnly: Bool
        /// "{app}" is replaced with the frontmost app's name.
        let prompt: String

        func matches(_ combo: KeyCombo) -> Bool { key == combo.key && modifiers == combo.checkedModifiers }
    }

    private static let guardedShortcuts: [GuardedShortcut] = [
        GuardedShortcut(modifiers: [.command], key: "q", finderOnly: false, prompt: "Quit {app} (⌘Q)?"),
        GuardedShortcut(modifiers: [.command, .shift], key: "q", finderOnly: false, prompt: "Log out of your Mac (⇧⌘Q)?"),
        GuardedShortcut(modifiers: [.command, .option, .shift], key: "q", finderOnly: false,
                        prompt: "Log out of your Mac immediately (⌥⇧⌘Q)?"),
        GuardedShortcut(modifiers: [.control, .command], key: "q", finderOnly: false, prompt: "Lock the screen (⌃⌘Q)?"),
        GuardedShortcut(modifiers: [.command, .option], key: "escape", finderOnly: false,
                        prompt: "Open the Force Quit window (⌥⌘⎋)?"),
        GuardedShortcut(modifiers: [.command], key: "delete", finderOnly: true,
                        prompt: "Move the selected items to the Trash (⌘⌫)?"),
        GuardedShortcut(modifiers: [.command, .shift], key: "delete", finderOnly: true, prompt: "Empty the Trash (⇧⌘⌫)?"),
        GuardedShortcut(modifiers: [.command, .option, .shift], key: "delete", finderOnly: true,
                        prompt: "Empty the Trash without asking (⌥⇧⌘⌫)?"),
    ]

    /// The confirmation prompt for a guarded shortcut pressed in this app, if `combo` is one.
    static func guardedShortcutPrompt(for combo: KeyCombo, bundleID: String?, appName: String?) -> String? {
        guardedShortcuts.first { $0.matches(combo) && (!$0.finderOnly || bundleID == "com.apple.finder") }?.prompt.replacingOccurrences(of: "{app}", with: appName ?? "the app")
    }
}

private extension Action {
    /// Kind name for logs (never includes typed text or labels).
    var actuationKind: String {
        switch self {
        case .click: return "click"
        case .move: return "move"
        case .drag: return "drag"
        case .scroll: return "scroll"
        case .type: return "type"
        case .set: return "set"
        case .key: return "key"
        case .open: return "open"
        case .window: return "window"
        case .wait: return "wait"
        case .look: return "look"
        case .say: return "say"
        case .show: return "show"
        case .annotate: return "annotate"
        case .clearAnnotations: return "clear"
        case .confirm: return "confirm"
        case .done: return "done"
        case .unfinished: return "unfinished"
        case .dictate: return "dictate"
        case .untype: return "untype"
        case .bye: return "bye"
        }
    }
}

private extension Duration {
    var actuationMilliseconds: Double {
        let parts = components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }
}

import CoreGraphics
import XCTest
@testable import BlinkyCore

/// Blinky works out the answer before the sentence is certain to be over, and keeps it to himself until it is.
@MainActor
final class ThinkAheadTests: XCTestCase {
    private let session = MockSession()
    private let perception = MockPerception()
    private let executor = MockExecutor()
    private let ui = MockUI()
    private var front = "com.apple.Safari"
    private let settings = AgentSettings(settleDelayMs: 0, sparseElementThreshold: 5, instantCommands: true)
    private lazy var controller: AgentController = {
        let controller = AgentController(session: session, perception: perception, executor: executor, ui: ui,
                                         settings: { [unowned self] in self.settings })
        controller.frontmostBundleID = { [unowned self] in front }
        controller.settleRechecks = [.milliseconds(5)]
        controller.settleQuiet = .milliseconds(5)
        controller.settleCap = .milliseconds(20)
        controller.settleCapAfterOpen = .milliseconds(20)
        controller.doneCheckTimeout = .milliseconds(20)
        controller.doneCheckInterval = .milliseconds(5)
        return controller
    }()

    override func setUp() async throws { try session.start() }

    private func click(_ id: Int) -> Action { .click(.element(id), button: .left, count: 1, modifiers: []) }
    private let newTab = Action.key([KeyCombo(modifiers: [.command], key: "t")])
    private var last: String { session.sentTexts.last ?? "" }

    private func think(_ words: String) async {
        controller.hear(words)
        let before = session.sent.count
        controller.thinkAhead(words)
        await waitUntil("asked ahead") { session.sent.count == before + 1 }
    }
    private func idle() async { await waitUntil("idle") { controller.phase == .idle } }

    // MARK: The sentence was over

    func testAFinishedReplyRunsTheMomentTheSentenceIsOver() async {
        await think("click the blue button")
        XCTAssertTrue(last.contains("<user>click the blue button</user>"))
        session.reply("click #3\ndone\n")
        await settle()
        XCTAssertEqual(executor.enqueued, [])
        XCTAssertEqual(controller.phase, .idle, "nobody notices")
        XCTAssertEqual(ui.tasks, [])
        XCTAssertEqual(ui.phases.filter(\.isBusy).count, 0)

        controller.submit("Click the blue button.", source: .voice)
        XCTAssertEqual(executor.enqueued, [click(3)], "at once")
        await idle()
        XCTAssertEqual(session.sent.count, 1)
        XCTAssertEqual(session.interrupts, 0)
        XCTAssertEqual(ui.tasks, ["Click the blue button."])
    }

    func testAReplyThatIsStillComingGoesOnAsUsual() async {
        await think("click the blue button")
        session.push(.messageStart, .textDelta("click #3\n"))
        controller.submit("click the blue button", source: .voice)
        XCTAssertEqual(executor.enqueued, [click(3)])
        XCTAssertTrue(controller.phase.isBusy)
        session.push(.textDelta("click #4\ndone\n"), .messageStop, .result(.ok))
        await waitUntil("one more look") { session.sent.count == 2 }
        session.reply("done")
        await idle()
        XCTAssertEqual(executor.performed, [click(3), click(4)])
    }

    func testTheSentenceEndsWhileHeIsStillLooking() async {
        perception.holdNext = true
        controller.thinkAhead("click the blue button")
        await waitUntil("looking") { perception.isHolding }
        controller.submit("click the blue button", source: .voice)
        perception.release()
        await waitUntil("sent") { session.sent.count == 1 }
        session.reply("click #3\ndone\n")
        await idle()
        XCTAssertEqual(executor.performed, [click(3)])
        XCTAssertEqual(session.sent.count, 1)
    }

    // MARK: It wasn't

    func testGoingOnDropsTheReply() async {
        await think("delete the file")
        session.push(.messageStart, .textDelta("click #3\n"))
        controller.hear("delete the file name")
        XCTAssertEqual(session.interrupts, 1)
        session.push(.textDelta("click #4\n"), .result(.interrupted))
        controller.submit("delete the file name", source: .voice)
        await waitUntil("asked again") { session.sent.count == 2 }
        XCTAssertEqual(executor.enqueued, [])
        XCTAssertTrue(last.contains("did not run"))
        XCTAssertTrue(last.contains("<user>delete the file name</user>"))
        session.reply("click #5\ndone\n")
        await idle()
        XCTAssertEqual(executor.performed, [click(5)])
        XCTAssertEqual(ui.tasks, ["delete the file name"])
    }

    func testAFinishedReplyIsDroppedWithoutInterrupting() async {
        await think("delete the file")
        session.reply("click #3\ndone\n")
        controller.submit("delete the file name", source: .voice)
        await waitUntil("asked again") { session.sent.count == 2 }
        XCTAssertEqual(session.interrupts, 0)
        XCTAssertEqual(executor.enqueued, [])
        session.reply("click #5\ndone\n")
        await idle()
        XCTAssertEqual(executor.performed, [click(5)])
    }

    func testTheNextMessageWaitsForTheInterruptedTurn() async {
        await think("delete the file")
        controller.submit("delete the file name", source: .voice)
        await settle()
        XCTAssertEqual(session.sent.count, 1)
        session.push(.result(.interrupted))
        await waitUntil("asked again") { session.sent.count == 2 }
    }

    func testAnotherAppInFrontMeansLookingAgain() async {
        await think("click the blue button")
        session.reply("click #3\ndone\n")
        front = "com.apple.mail"
        controller.submit("click the blue button", source: .voice)
        await waitUntil("asked again") { session.sent.count == 2 }
        XCTAssertEqual(executor.enqueued, [])
    }

    func testDroppedSpeechLeavesNothingBehind() async {
        await think("click the blue button")
        session.reply("click #3\ndone\n")
        controller.speechWasDropped()
        controller.submit("click the red button", source: .typed)
        await waitUntil("asked") { session.sent.count == 2 }
        XCTAssertEqual(executor.enqueued, [])
        XCTAssertFalse(last.contains("<earlier>"), "it never was a task")
    }

    func testStopDropsIt() async {
        await think("click the blue button")
        controller.stop()
        session.push(.messageStart, .textDelta("click #3\ndone\n"), .result(.interrupted))
        await settle()
        XCTAssertEqual(executor.enqueued, [])
        XCTAssertEqual(controller.phase, .idle)
    }

    func testAnErrorIsOnlyToldIfTheReplyIsNeeded() async {
        let failed = TurnResult(isError: true, subtype: "error", text: "overloaded")
        await think("click the blue button")
        session.push(.result(failed))
        XCTAssertEqual(ui.errors, [])
        controller.submit("click the blue button", source: .voice)
        XCTAssertEqual(ui.errors, ["overloaded"])
    }

    // MARK: Safety

    func testNothingIsSaidAskedOrSentEarly() async {
        perception.labels = [9: "Send"]
        await think("send it to Sam")
        session.reply("say \"Sending.\"\nclick #9\ndone\n")
        await settle(60)
        XCTAssertEqual(ui.questions, [])
        XCTAssertEqual(ui.said, [])
        XCTAssertEqual(executor.enqueued, [])
        controller.submit("send it to Sam", source: .voice)
        await waitUntil("asked") { ui.questions.count == 1 }
        await idle()
        XCTAssertTrue(executor.performed.contains(click(9)))
    }

    func testHarmlessCommandsDontWaitAndTheRestDoes() async {
        await think("make a tab and look for cats")
        session.push(.messageStart, .textDelta("key cmd+t\nclick #3\nkey cmd+t\n"))
        XCTAssertEqual(executor.enqueued, [newTab], "only those before the first that isn't")
        controller.hear("make a tab and look for cats and dogs")
        session.push(.result(.interrupted))
        controller.submit("make a tab and look for cats and dogs", source: .voice)
        await waitUntil("asked again") { session.sent.count == 2 }
        XCTAssertEqual(executor.enqueued, [newTab])
        XCTAssertTrue(last.contains("except:"), "he knows the tab is there")
    }

    func testACutOffReplyDoesNotRunItsLastLine() async {
        await think("click the blue button")
        session.push(.messageStart, .textDelta("click #3\nclick #1"))
        session.push(.result(TurnResult(isError: false, subtype: "success", terminalReason: TurnResult.outputLimitReason)))
        controller.submit("click the blue button", source: .voice)
        await settle()
        XCTAssertEqual(executor.enqueued, [click(3)])
    }

    // MARK: When not to

    func testHeDoesNotThinkAheadOfWhatNeedsNoThinking() async {
        controller.thinkAhead("scroll down")
        controller.thinkAhead("ჩამოსქროლე")
        controller.thinkAhead("stop")
        await settle()
        XCTAssertEqual(session.sent.count, 0)
    }

    func testARunningTaskIsLeftAlone() async {
        controller.submit("click the blue button", source: .voice)
        await waitUntil("task") { session.sent.count == 1 }
        controller.thinkAhead("and the red one")
        await settle()
        XCTAssertEqual(session.sent.count, 1)
        XCTAssertEqual(session.interrupts, 0)
    }

    // MARK: After the first steps

    private func startedRequest() async {
        controller.hear("copy the logo and paste", hasNewStep: true)
        await waitUntil("first step") { session.sent.count == 1 }
        session.reply("click #3\ndone\n")
        await waitUntil("did it") { executor.performed == [click(3)] }
        await settle()
    }

    func testTheLastStepIsThoughtAboutToo() async {
        await startedRequest()
        controller.hear("copy the logo and paste it here")
        controller.thinkAhead("copy the logo and paste it here")
        await waitUntil("ahead") { session.sent.count == 2 }
        XCTAssertTrue(last.contains("finished talking"))
        session.reply("click #4\ndone\n")
        await settle()
        XCTAssertEqual(executor.enqueued, [click(3)])
        XCTAssertTrue(controller.isStillTalking)
        controller.submit("Copy the logo and paste it here.", source: .voice)
        XCTAssertEqual(executor.enqueued, [click(3), click(4)])
        await idle()
        XCTAssertEqual(session.sent.count, 2)
        XCTAssertEqual(ui.tasks.count, 1)
    }

    func testTheLastStepGoesOnDifferently() async {
        await startedRequest()
        controller.hear("copy the logo and paste it here")
        controller.thinkAhead("copy the logo and paste it here")
        await waitUntil("ahead") { session.sent.count == 2 }
        session.reply("click #4\ndone\n")
        controller.submit("copy the logo and paste it here twice", source: .voice)
        await waitUntil("asked again") { session.sent.count == 3 }
        XCTAssertEqual(executor.enqueued, [click(3)])
        XCTAssertTrue(last.contains("did not run"))
        XCTAssertTrue(last.contains("here twice</user>"))
        session.reply("click #5\ndone\n")
        await idle()
        XCTAssertEqual(executor.performed, [click(3), click(5)])
    }

    // MARK: Commands without the model

    private func scroll(_ lines: Int) -> Action { .scroll(nil, dx: 0, dy: lines) }

    func testAnEarlyCommandRunsOnce() async {
        controller.doEarly("scroll down")
        controller.doEarly("scroll down")
        XCTAssertEqual(executor.enqueued, [scroll(5)])
        controller.submit("Scroll down.", source: .voice)
        await idle()
        XCTAssertEqual(executor.performed, [scroll(5)])
        XCTAssertEqual(session.sent.count, 0)
        controller.doEarly("კიდევ")
        controller.submit("კიდევ", source: .voice)
        await idle()
        XCTAssertEqual(executor.performed, [scroll(5), scroll(5)], "again, once")
    }

    func testMoreOfTheSameScrollOnlyAddsTheRest() async {
        controller.doEarly("scroll down")
        controller.submit("scroll down a lot", source: .voice)
        await idle()
        XCTAssertEqual(executor.performed, [scroll(5), scroll(10)])
    }

    func testARequestThatGoesOnKnowsWhatRan() async {
        controller.doEarly("new tab")
        controller.submit("new tab with the weather in Paris", source: .voice)
        await waitUntil("asked") { session.sent.count == 1 }
        XCTAssertEqual(executor.enqueued, [newTab])
        XCTAssertTrue(last.contains("Already done while the user was still talking"))
        session.reply("done\n")
        await idle()
        controller.doEarly("scroll up")
        XCTAssertEqual(executor.enqueued.last, scroll(-5), "the next request has its own")
    }

    func testAnotherCommandAfterAnEarlyOneRunsAndFreesTheNext() async {
        controller.doEarly("scroll down")
        controller.submit("next tab", source: .voice)
        await idle()
        XCTAssertEqual(executor.performed.count, 2)
        XCTAssertTrue(controller.isEarlyCommand("scroll down"))
    }

    func testAFailedEarlyCommandGoesToTheModel() async {
        executor.failNext = "no"
        controller.doEarly("new tab")
        controller.submit("new tab", source: .voice)
        await waitUntil("asked") { session.sent.count == 1 }
        XCTAssertFalse(last.contains("Already done"))
    }

    func testOnlyHarmlessCommandsRunEarly() {
        for words in ["paste", "undo", "save", "close tab", "go back", "reload", "open Safari", "new window", "what time is it", "დახურე ტაბი", "ჩასვი"] {
            XCTAssertNil(InstantCommands.early(for: words, frontmostBundleID: front), words)
        }
        for words in ["scroll down", "page up", "new tab", "next tab", "zoom in", "ასქროლე", "გახსენი ახალი ტაბი", "წინა ჩანართი"] {
            XCTAssertNotNil(InstantCommands.early(for: words, frontmostBundleID: front), words)
        }
    }
}

@MainActor
final class QuietPacerTests: XCTestCase {
    private var quiet: [String] = []
    private var commands: [String] = []
    private var isHearing = false
    private let pacer = SpokenRequestPacer()
    private let time = ManualTime()

    override func setUp() async throws {
        pacer.time = time.source
        pacer.steadyFor = .milliseconds(40)
        pacer.quietFor = .milliseconds(30)
        pacer.quietPoll = .milliseconds(5)
        pacer.isCommand = { InstantCommands.early(for: $0) != nil }
        pacer.onQuiet = { [unowned self] in quiet.append($0) }
        pacer.onCommand = { [unowned self] in commands.append($0) }
        pacer.isHearingSpeech = { [unowned self] in isHearing }
    }

    /// The words stay as they are for this long (on the test's own clock).
    private func say(_ text: String, pausing ms: Int = 80) async {
        pacer.hear(text)
        await time.advance(by: .milliseconds(ms))
    }

    func testQuietAfterWordsThatCouldBeAll() async {
        await say("click the", pausing: 5)
        await say("click the button")
        XCTAssertEqual(quiet, ["click the button"])
        await say("Click the button.")
        XCTAssertEqual(quiet.count, 1, "the same words")
    }

    func testNotInTheMiddleOfAThought() async {
        for words in ["click", "click the", "copy this and", "დააკოპირე ეს და", "search for", "click send,"] { await say(words) }
        XCTAssertEqual(quiet, [])
    }

    func testNotWhileAVoiceIsHeard() async {
        isHearing = true
        await say("click the button")
        XCTAssertEqual(quiet, [])
        isHearing = false
        await time.advance(by: .milliseconds(50))
        XCTAssertEqual(quiet, ["click the button"])
    }

    func testAHesitantSentenceCostsOnlyAFewTurns() async {
        for n in 1...6 { await say("type " + Array(repeating: "word", count: n).joined(separator: " ")) }
        XCTAssertEqual(quiet.count, SpokenRequestPacer.maxThoughts)
        pacer.reset()
        await say("click the button")
        XCTAssertEqual(quiet.count, SpokenRequestPacer.maxThoughts + 1)
    }

    func testACommandHasToLastAndRunsOnce() async {
        await say("scroll down", pausing: 10)
        await say("scroll down to the end")
        XCTAssertEqual(commands, [])
        pacer.reset()
        await say("scroll down")
        await say("scroll down a lot")
        XCTAssertEqual(commands, ["scroll down"])
    }
}

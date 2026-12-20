import CoreGraphics
import XCTest
@testable import BlinkyCore

/// `dictate`: the model starts the text, and the words that follow are typed as the user says them.
@MainActor
final class DictationFlowTests: XCTestCase {
    private let session = MockSession()
    private let perception = MockPerception()
    private let executor = MockExecutor()
    private let ui = MockUI()
    private let settings = AgentSettings(settleDelayMs: 0, sparseElementThreshold: 5, instantCommands: true)
    private var front: String? = "notes"
    /// The live typing's clock: words are steady when the test says so, however busy the machine is.
    private let time = ManualTime()
    private lazy var controller: AgentController = {
        let controller = AgentController(session: session, perception: perception, executor: executor, ui: ui,
                                         settings: { [unowned self] in self.settings })
        controller.settleRechecks = [.milliseconds(5)]
        controller.settleQuiet = .milliseconds(5)
        controller.settleCap = .milliseconds(20)
        controller.settleCapAfterOpen = .milliseconds(20)
        controller.doneCheckTimeout = .milliseconds(20)
        controller.doneCheckInterval = .milliseconds(5)
        controller.dictationSteadyFor = .milliseconds(20)
        controller.dictationAppSettle = .zero
        controller.time = time.source
        controller.frontmostBundleID = { [unowned self] in self.front }
        return controller
    }()

    private func click(_ id: Int) -> Action { .click(.element(id), button: .left, count: 1, modifiers: []) }
    private func delete(_ count: Int) -> Action { .key([KeyCombo(key: "delete", repeatCount: count)]) }
    private var last: String { session.sentTexts.last ?? "" }
    /// What the keys pressed so far have left in the text field.
    private var text: String {
        executor.performed.reduce(into: "") { text, action in
            switch action {
            case let .type(more): text += more
            case let .key(combos): text = String(text.dropLast(combos.filter { $0.key == "delete" }.reduce(0) { $0 + $1.repeatCount }))
            default: break
            }
        }
    }

    private func start(_ words: String) async {
        controller.hear(words, hasNewStep: true)
        await waitUntil("first message") { session.sent.count == 1 }
    }
    private func sent(_ count: Int, _ what: String) async -> Bool {
        await waitUntil(what) { session.sent.count == count }
        return session.sent.count == count
    }
    /// The words stay for a moment, and the keys they lead to are pressed (the app's executor does that by itself).
    private func hear(_ words: String) async {
        controller.hear(words)
        await time.advance(by: .milliseconds(50))
        await settle(50)
        await executor.drain()
    }

    func testTheModelStartsTheTextAndTheRestIsTypedAsItIsSaid() async {
        await start("open Notes and write down milk,")
        XCTAssertTrue(last.contains("`dictate"), "the model is told how")
        session.reply("click #3\ndictate \"milk,\"\n")
        await waitUntil("lead") { executor.performed == [click(3), .type("milk,")] }
        XCTAssertTrue(controller.isDictating)

        await hear("open Notes and write down milk, paper,")
        XCTAssertEqual(text, "milk, paper,")
        controller.hear("open Notes and write down milk, paper, sci")
        await executor.drain()
        XCTAssertEqual(text, "milk, paper,", "the word being said waits")
        await hear("open Notes and write down milk, paper, scissors")
        XCTAssertEqual(text, "milk, paper, scissors")
        XCTAssertEqual(session.sent.count, 1, "no model turn for dictated words")

        controller.submit("Open Notes and write down milk, paper, scissors.", source: .voice)
        guard await sent(2, "whole request") else { return }
        XCTAssertFalse(controller.isDictating)
        XCTAssertTrue(last.contains("The user has finished talking"))
        XCTAssertTrue(last.contains("Typed already, as they dictated it: “milk, paper, scissors”"), last)
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(text, "milk, paper, scissors", "a list gets no full stop")
        XCTAssertEqual(ui.tasks.count, 1)
    }

    func testGeorgian() async {
        await start("გახსენი ნოუთსი და ჩაწერე რძე,")
        session.reply("dictate \"რძე,\"\n")
        await waitUntil("lead") { executor.performed == [.type("რძე,")] }
        await hear("გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი,")
        await hear("გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი, მაკრატელი")
        XCTAssertEqual(text, "რძე, ქაღალდი, მაკრატელი")
        XCTAssertEqual(session.sent.count, 1)
    }

    func testDictationCanStartBeforeTheText() async {
        await start("open Notes and write down")
        session.reply("dictate \"\"\n")
        await settle()
        XCTAssertEqual(executor.performed, [])
        await hear("open Notes and write down milk")
        await hear("open Notes and write down milk, paper")
        XCTAssertEqual(text, "milk, paper")
    }

    func testWordsSaidWhileTheModelThoughtAreTypedWithItsStart() async {
        await start("write down milk,")
        controller.hear("write down milk, paper, scissors")
        await time.advance(by: .milliseconds(40))
        session.reply("dictate \"milk,\"\n")
        await waitUntil("caught up") { text == "milk, paper, scissors" }
        XCTAssertEqual(session.sent.count, 1)
    }

    func testWordsAfterAJointWaitForTheModel() async {
        await start("write down milk,")
        session.reply("dictate \"milk\"\n")
        await waitUntil("lead") { text == "milk" }
        await hear("write down milk and eggs then")
        XCTAssertEqual(text, "milk", "may be the next step")
        guard await sent(2, "asks the model") else { return }
        XCTAssertTrue(last.contains("Typed so far: “milk”"), last)
        XCTAssertTrue(last.contains("Not typed: “and eggs then”"), last)

        session.reply("dictate \"milk and eggs\"\n")
        await waitUntil("more of the text") { text == "milk and eggs" }
        XCTAssertTrue(controller.isDictating)
    }

    func testAStepAfterTheTextIsDoneByTheModel() async {
        await start("write down milk,")
        session.reply("dictate \"milk\"\n")
        await waitUntil("lead") { text == "milk" }
        await hear("write down milk and close the")
        guard await sent(2, "asks the model") else { return }
        session.reply("done\n")
        await settle()
        controller.submit("Write down milk and close the window.", source: .voice)
        guard await sent(3, "whole request") else { return }
        XCTAssertTrue(last.contains("Typed already, as they dictated it: “milk”"), last)
        XCTAssertTrue(last.contains("Not typed: “and close the window”"), String(last.suffix(700)))
        session.reply("key cmd+w\ndone\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(text, "milk")
    }

    func testUntypeTakesBackWordsThatWereNotText() async {
        await start("write eggs")
        session.reply("dictate \"eggs\"\n")
        await waitUntil("lead") { text == "eggs" }
        await hear("write eggs in")
        await hear("write eggs in it")
        controller.submit("Write eggs in it.", source: .voice)
        guard await sent(2, "whole request") else { return }
        XCTAssertEqual(text, "eggs in it")
        session.reply("untype \" in it\"\ndone\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(text, "eggs")
        XCTAssertEqual(executor.performed.last, delete(6))
    }

    func testUntypeOfWordsThatAreNotThereIsRefused() async {
        await start("write eggs")
        session.reply("dictate \"eggs\"\n")
        await waitUntil("lead") { text == "eggs" }
        controller.submit("Write eggs.", source: .voice)
        guard await sent(2, "whole request") else { return }
        session.reply("untype \"milk\"\ndone\n")
        guard await sent(3, "told") else { return }
        XCTAssertTrue(last.contains("could not run 'untype'"), last)
        XCTAssertEqual(text, "eggs")
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
    }

    func testACorrectedWordIsRetyped() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        await hear("write down milk, paper, caesar")
        XCTAssertEqual(text, "milk, paper, caesar")
        await hear("write down milk, paper, scissors")
        XCTAssertEqual(text, "milk, paper, scissors")
    }

    func testTypingStopsWhenAnotherAppComesToTheFront() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        await settle()
        front = "safari"
        await hear("write down milk, paper, scissors")
        XCTAssertEqual(text, "milk,")
        XCTAssertFalse(controller.isDictating)
    }

    func testAnAppThatComesUpLateIsStillTheOneToTypeIn() async {
        controller.dictationAppSettle = .seconds(1)
        front = "safari"
        await start("open Notes and write down milk,")
        session.reply("open \"Notes\"\ndictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        await settle()
        front = "notes"
        await hear("open Notes and write down milk, paper,")
        XCTAssertEqual(text, "milk, paper,")
    }

    func testAShellCommandIsNotTypedLive() async {
        await start("type in the terminal sudo")
        session.reply("dictate \"\"\n")
        await settle()
        await hear("type in the terminal sudo rm -rf everything")
        XCTAssertEqual(text, "")
        XCTAssertFalse(controller.isDictating, "the model types it, with the usual question")
    }

    func testTypingStopsWhenTheUserTakesSomethingBack() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        controller.userCorrects(isAtStart: false)
        await hear("write down milk, no wait, bread")
        XCTAssertEqual(text, "milk,")
        XCTAssertFalse(controller.isDictating)
    }

    func testTypingStopsWhenTheUserTypes() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        controller.userTookOver()
        await hear("write down milk, paper, scissors")
        XCTAssertEqual(text, "milk,")
    }

    func testStopEndsIt() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        controller.stop()
        await hear("write down milk, paper, scissors")
        XCTAssertEqual(text, "milk,")
        XCTAssertFalse(controller.isDictating)
    }

    func testAfterTheSentenceIsOverDictateJustTypes() async {
        controller.submit("Write down milk.", source: .voice)
        guard await sent(1, "task") else { return }
        session.reply("dictate \"milk\"\ndone\n")
        guard await sent(2, "check") else { return }
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(executor.performed, [.type("milk")])
        XCTAssertFalse(controller.isDictating)
    }

    func testDoneAfterDictateIsNoMistake() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\ndone\n")
        await waitUntil("lead") { text == "milk," }
        await hear("write down milk, paper,")
        XCTAssertEqual(text, "milk, paper,")
        XCTAssertEqual(session.sent.count, 1)
    }

    func testWhatWasDictatedIsRememberedAsOneText() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        await hear("write down milk, paper")
        controller.submit("Write down milk, paper.", source: .voice)
        guard await sent(2, "whole request") else { return }
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(controller.recentDeeds.filter { $0.contains("milk") }.count, 1, "\(controller.recentDeeds)")
        XCTAssertTrue(controller.recentDeeds.contains { $0.contains("milk, paper") }, "\(controller.recentDeeds)")
    }

    func testThinkingAheadDoesNotTypeTheLastWordTwice() async {
        await start("write down milk,")
        session.reply("dictate \"milk,\"\n")
        await waitUntil("lead") { text == "milk," }
        await settle()
        controller.hear("write down milk, paper")
        // They have gone quiet: the model is asked about the rest before the sentence is closed.
        controller.thinkAhead("write down milk, paper")
        guard await sent(2, "ahead") else { return }
        XCTAssertEqual(text, "milk, paper", "typed before the model reads it")
        XCTAssertTrue(last.contains("Typed already, as they dictated it: “milk, paper”"), String(last.suffix(600)))
        session.reply("done\n")
        await settle()
        controller.submit("Write down milk, paper.", source: .voice)
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(text, "milk, paper")
        XCTAssertEqual(session.sent.count, 2, "its reply from before counts")
    }

    func testATextAfterOtherCommandsStartsAnew() async {
        await start("call it shopping and")
        session.reply("dictate \"shopping\"\n")
        await waitUntil("title") { text == "shopping" }
        await hear("call it shopping and write eggs today")
        XCTAssertEqual(text, "shopping", "after the “and” the model saw, words wait for it")
        guard await sent(2, "asks the model") else { return }
        session.reply("key enter\ndictate \"eggs\"\n")
        await waitUntil("body") { executor.performed.last == .type("eggs") }
        XCTAssertEqual(text, "shoppingeggs", "no space after the Return in between")
    }

    // MARK: A reply that runs off

    // MARK: Without the model

    /// As the app does it: the text begins after "write down", when Notes is in front with the cursor in a text.
    private func typeWithoutModel(when isReady: @escaping () -> Bool = { true }) {
        controller.earlyDictation = { words in
            guard isReady(), let at = words.range(of: "write down "), at.upperBound < words.endIndex else { return nil }
            return (String(words[..<at.upperBound]).trimmingCharacters(in: .whitespaces), "notes")
        }
    }

    func testTypingStartsWithoutWaitingForTheModel() async {
        typeWithoutModel()
        await start("open Notes and write down")
        XCTAssertFalse(last.contains("being typed already"))
        await hear("open Notes and write down milk,")
        XCTAssertEqual(text, "milk,", "typed before any reply")
        XCTAssertTrue(controller.isDictating)
        // The reply was written before the typing began.
        session.reply("click #3\ndictate \"milk,\"\n")
        await settle()
        await hear("open Notes and write down milk, paper, scissors")
        XCTAssertEqual(text, "milk, paper, scissors", "typed once")
        XCTAssertFalse(executor.performed.contains(click(3)), "nothing of that reply ran")
        XCTAssertEqual(session.sent.count, 1)

        controller.submit("Open Notes and write down milk, paper, scissors.", source: .voice)
        guard await sent(2, "whole request") else { return }
        XCTAssertTrue(last.contains("Typed already, as they dictated it: “milk, paper, scissors”"), String(last.suffix(600)))
        session.reply("done\n")
        await waitUntil("idle") { !controller.phase.isBusy }
        XCTAssertEqual(text, "milk, paper, scissors")
    }

    func testTheFirstMessageSaysThatTheTextIsBeingTyped() async {
        typeWithoutModel()
        await start("open Notes and write down milk, paper,")
        XCTAssertTrue(last.contains("being typed already"), String(last.suffix(600)))
        await executor.drain()
        XCTAssertEqual(text, "milk", "the word being said waits")
        session.reply("done\n")
        await hear("open Notes and write down milk, paper, scissors")
        XCTAssertEqual(text, "milk, paper, scissors")
    }

    func testItWaitsUntilTheAppHasACursorInAText() async {
        var isReady = false
        typeWithoutModel { isReady }
        await start("open Notes and write down")
        await hear("open Notes and write down milk,")
        XCTAssertEqual(text, "")
        isReady = true
        await hear("open Notes and write down milk, paper,")
        XCTAssertEqual(text, "milk, paper,")
    }

    func testTheModelsOwnStartStaysWhenItCameFirst() async {
        var isReady = false
        typeWithoutModel { isReady }
        await start("open Notes and write down milk,")
        session.reply("click #3\ndictate \"milk,\"\n")
        await waitUntil("lead") { executor.performed == [click(3), .type("milk,")] }
        isReady = true
        await hear("open Notes and write down milk, paper,")
        XCTAssertEqual(text, "milk, paper,", "typed once")
    }

    func testWordsAfterAJointStillWaitForTheModel() async {
        typeWithoutModel()
        await start("open Notes and write down milk")
        session.reply("done\n")
        await hear("open Notes and write down milk and then send it to")
        XCTAssertEqual(text, "milk")
        guard await sent(2, "held words") else { return }
        XCTAssertTrue(last.contains("Not typed: “and then send it to”"), String(last.suffix(600)))
    }

    func testAReplyThatRunsOffIntoMarkupIsCutAndAskedAgain() async {
        await start("open Safari and search for")
        session.push(.messageStart, .textDelta("click #3\nThey have moved on.\n<invoke name=\"x\">\n</invoke>\n"))
        await settle()
        XCTAssertEqual(session.interrupts, 0, "one such pair is let through")
        session.push(.textDelta("<invoke name=\"x\">\n</invoke>\n"))
        await settle()
        XCTAssertEqual(session.interrupts, 1)
        session.push(.textDelta("<invoke name=\"x\">\n</invoke>\nclick #9\n"), .result(.interrupted))
        guard await sent(2, "asked again") else { return }
        XCTAssertEqual(executor.performed, [click(3)], "what came before counts, what came after doesn't")
        XCTAssertTrue(last.contains("ran off into markup"), String(last.suffix(500)))
        XCTAssertTrue(controller.phase.isBusy)
    }

    func testMarkupAfterDoneJustEndsTheReply() async {
        controller.submit("Click the button.", source: .voice)
        guard await sent(1, "task") else { return }
        session.push(.messageStart, .textDelta("done\n<invoke name=\"x\">\n</invoke>\n<invoke name=\"x\">\n"))
        await settle()
        XCTAssertEqual(session.interrupts, 1)
        session.push(.result(.interrupted))
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(ui.errors, [])
    }

    // MARK: Keeping up

    func testTheModelIsShownWhatWasSaidWhileItWorked() async {
        await start("open Safari and search for")
        controller.hear("open Safari and search for the weather in")
        session.reply("click #3\ndone\n")
        guard await sent(2, "follows along") else { return }
        XCTAssertTrue(last.contains("<user>open Safari and search for the weather in…</user>"), last)
    }

    func testItWaitsWhenNothingWasSaidMeanwhile() async {
        await start("open Safari and search for")
        session.reply("click #3\ndone\n")
        await waitUntil("clicked") { executor.performed == [click(3)] }
        await settle()
        XCTAssertEqual(session.sent.count, 1)
        XCTAssertTrue(controller.waitsForMoreWords)
    }
}

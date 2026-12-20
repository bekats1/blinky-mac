import CoreGraphics
import XCTest
@testable import BlinkyCore

/// Blinky works on a request while it is still being spoken.
@MainActor
final class LiveRequestTests: XCTestCase {
    private let session = MockSession()
    private let perception = MockPerception()
    private let executor = MockExecutor()
    private let ui = MockUI()
    private let settings = AgentSettings(settleDelayMs: 0, sparseElementThreshold: 5, instantCommands: true)
    private lazy var controller: AgentController = {
        let controller = AgentController(session: session, perception: perception, executor: executor, ui: ui,
                                         settings: { [unowned self] in self.settings })
        controller.settleRechecks = [.milliseconds(5)]
        controller.settleQuiet = .milliseconds(5)
        controller.settleCap = .milliseconds(20)
        controller.settleCapAfterOpen = .milliseconds(20)
        controller.doneCheckTimeout = .milliseconds(20)
        controller.doneCheckInterval = .milliseconds(5)
        return controller
    }()

    private func click(_ id: Int) -> Action { .click(.element(id), button: .left, count: 1, modifiers: []) }
    private var last: String { session.sentTexts.last ?? "" }

    private func start(_ words: String = "copy the logo and paste") async {
        controller.hear(words, hasNewStep: true)
        await waitUntil("first message") { session.sent.count == 1 }
    }
    private func sent(_ count: Int, _ what: String) async -> Bool {
        await waitUntil(what) { session.sent.count == count }
        return session.sent.count == count
    }

    // MARK: Working along

    func testWorksOnFinishedStepsWhileTheUserTalksAndEndsAfterTheWholeRequest() async {
        controller.hear("copy the")
        XCTAssertEqual(controller.phase, .idle, "nothing is finished yet")
        await start()
        XCTAssertTrue(last.contains("The user is still talking"))
        XCTAssertTrue(last.contains("<user>copy the logo and paste…</user>"))

        session.reply("click #3\ndone\n")
        await waitUntil("did the first step") { executor.performed == [click(3)] }
        await settle()
        XCTAssertEqual(session.sent.count, 1, "waits for more words")
        XCTAssertTrue(controller.phase.isBusy)

        controller.hear("copy the logo and paste it there")
        await settle()
        XCTAssertEqual(session.sent.count, 1, "no finished step yet")
        controller.hear("copy the logo and paste it there and make", hasNewStep: true)
        guard await sent(2, "second step") else { return }
        XCTAssertTrue(last.contains("<user>copy the logo and paste it there and make…</user>"))

        session.reply("click #4\ndone\n")
        await waitUntil("did the second step") { executor.performed.count == 2 }
        controller.submit("Copy the logo and paste it there and make it blue.", source: .voice)
        guard await sent(3, "whole request") else { return }
        XCTAssertTrue(last.contains("The user has finished talking"))
        XCTAssertTrue(last.contains("<user>Copy the logo and paste it there and make it blue.</user>"))
        XCTAssertFalse(controller.isStillTalking)

        session.reply("click #5\nsay \"Blue.\"\ndone\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(executor.performed.filter { $0.touchesUI }, [click(3), click(4), click(5)])
        XCTAssertEqual(session.interrupts, 0)
        XCTAssertEqual(ui.tasks.count, 1, "one task")
    }

    func testFinishingDuringATurnGoesOutWithTheNextMessage() async {
        await start()
        session.push(.messageStart, .textDelta("click #3\n"))
        controller.submit("copy the logo and paste it here", source: .voice)
        await settle()
        XCTAssertEqual(session.sent.count, 1)
        session.push(.textDelta("done\n"), .messageStop, .result(.ok))
        guard await sent(2, "the rest") else { return }
        XCTAssertTrue(last.contains("finished talking"))
        XCTAssertEqual(session.interrupts, 0)
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
    }

    func testFinishingBeforeTheFirstMessageIsAnOrdinaryTask() async {
        perception.holdNext = true
        controller.hear("copy the logo and paste", hasNewStep: true)
        await waitUntil("looking") { perception.isHolding }
        controller.submit("copy the logo and paste it", source: .voice)
        perception.release()
        guard await sent(1, "message") else { return }
        XCTAssertTrue(last.contains("<user>copy the logo and paste it</user>"))
        XCTAssertFalse(last.contains("still talking"))
    }

    func testTheModelMayLookWhileTheUserTalks() async {
        await start()
        session.reply("click #3\nlook\n")
        guard await sent(2, "look") else { return }
        XCTAssertTrue(last.contains("there is nothing new yet"))
    }

    func testWhatOpenedEarlyIsMentioned() async {
        controller.hear("open Figma and copy the logo and", hasNewStep: true,
                        early: EarlyOpenings(isAll: false, count: 1, opened: Task { ["Figma"] }))
        guard await sent(1, "message") else { return }
        XCTAssertTrue(last.contains("opened Figma"))
        XCTAssertTrue(last.contains("still talking"))
    }

    // MARK: Safety

    func testNothingRiskyIsAskedOrDoneOnHalfARequest() async {
        perception.labels = [9: "Send"]
        await start("write to Sam and send it and")
        session.reply("click #9\ndone\n")
        await settle(100)
        XCTAssertEqual(ui.questions, [], "not while they talk")
        XCTAssertFalse(executor.performed.contains(click(9)))
        controller.submit("write to Sam and send it and close Mail", source: .voice)
        await waitUntil("asked") { ui.questions.count == 1 }
        await waitUntil("sent") { executor.performed.contains(click(9)) }
    }

    func testStoppingWhileTheUserTalksIgnoresTheRestOfThatSentenceOnly() async {
        await start()
        controller.stop()
        controller.hear("copy the logo and paste it and make", hasNewStep: true)
        controller.submit("copy the logo and paste it and make it blue", source: .voice)
        await settle()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertEqual(session.sent.count, 1)
        controller.submit("write a note", source: .voice)
        guard await sent(2, "the next request") else { return }
    }

    func testTurningTheMicrophoneOffMidSentenceStops() async {
        await start()
        controller.speechWasDropped()
        XCTAssertEqual(controller.phase, .idle)
        controller.submit("write a note", source: .voice)
        guard await sent(2, "the next request") else { return }
    }

    // MARK: Taking something back

    func testACorrectionStopsAtOnceAndWaitsForTheWholeSentence() async {
        await start()
        session.push(.messageStart, .textDelta("click #3\n"))
        controller.userCorrects(isAtStart: false)
        XCTAssertEqual(session.interrupts, 1)
        XCTAssertEqual(executor.cancelCount, 1)
        session.push(.textDelta("click #4\n"), .result(.interrupted))
        controller.hear("copy the logo and paste no wait the image and", hasNewStep: true)
        await settle()
        XCTAssertEqual(session.sent.count, 1, "waits for the end of the sentence")
        controller.submit("copy the logo and paste, no wait, the image", source: .voice)
        guard await sent(2, "corrected") else { return }
        XCTAssertTrue(last.contains("They changed their mind"))
        XCTAssertFalse(executor.enqueued.contains(click(4)))
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
    }

    func testACorrectionOfARunningTaskSteersIt() async {
        controller.submit("copy the logo to the second page", source: .voice)
        guard await sent(1, "task") else { return }
        controller.userCorrects(isAtStart: false)
        XCTAssertEqual(session.interrupts, 0, "an addition that corrects itself leaves the task alone")
        controller.userCorrects(isAtStart: true)
        XCTAssertEqual(session.interrupts, 1)
        session.push(.result(.interrupted))
        controller.submit("no, the third page", source: .voice)
        guard await sent(2, "steer") else { return }
        XCTAssertTrue(last.contains("New instruction while you were working"))
        XCTAssertEqual(session.interrupts, 1)
    }

    func testACorrectionThatWasMisheardGoesOn() async {
        controller.submit("copy the logo to the second page", source: .voice)
        guard await sent(1, "task") else { return }
        controller.userCorrects(isAtStart: true)
        session.push(.result(.interrupted))
        controller.speechWasDropped()
        guard await sent(2, "goes on") else { return }
        XCTAssertTrue(last.contains("Continue the task"))
    }

    func testStopIsJustStop() async {
        controller.submit("copy the logo to the second page", source: .voice)
        guard await sent(1, "task") else { return }
        controller.submit("გაჩერდი", source: .voice)
        XCTAssertEqual(controller.phase, .idle)
        await settle()
        XCTAssertEqual(session.sent.count, 1)
    }

    // MARK: Asking for more

    func testMoreRequestsWaitTheirTurn() async {
        controller.submit("copy the logo to the second page", source: .voice)
        guard await sent(1, "task") else { return }
        controller.submit("and make it blue", source: .voice)
        controller.submit("then save the file", source: .voice)
        XCTAssertEqual(session.interrupts, 0)
        session.reply("click #3\nlook\n")
        guard await sent(2, "both") else { return }
        XCTAssertTrue(last.contains("<user>and make it blue</user>\n<user>then save the file</user>"))
        session.reply("click #4\nlook\n")
        guard await sent(3, "next") else { return }
        XCTAssertFalse(last.contains("make it blue"), "said once")
    }

    func testARequestMadeInTheLastTurnIsDoneAfterIt() async {
        controller.submit("what does this button do", source: .voice)
        guard await sent(1, "task") else { return }
        controller.submit("and describe the other one", source: .voice)
        session.reply("say \"It saves.\"\ndone\n")
        guard await sent(2, "next request") else { return }
        XCTAssertTrue(last.contains("<user>and describe the other one</user>"))
        XCTAssertEqual(ui.said, ["It saves."])
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
    }

    func testTypingStillInterrupts() async {
        controller.submit("copy the logo to the second page", source: .voice)
        guard await sent(1, "task") else { return }
        controller.submit("and make it blue", source: .voice)
        controller.submit("use red", source: .typed)
        XCTAssertEqual(session.interrupts, 1)
        session.push(.result(.interrupted))
        guard await sent(2, "steer") else { return }
        XCTAssertTrue(last.contains("<user>and make it blue; use red</user>"))
    }
}

@MainActor
final class SpokenRequestPacerTests: XCTestCase {
    private var steps: [String] = []
    private var corrections: [Bool] = []
    private let pacer = SpokenRequestPacer()
    private let time = ManualTime()

    override func setUp() async throws {
        pacer.time = time.source
        pacer.names = SpokenOpeningTests.names
        pacer.steadyFor = .milliseconds(40)
        pacer.correctionSteadyFor = .milliseconds(20)
        pacer.onStep = { [unowned self] in steps.append($0) }
        pacer.onCorrection = { [unowned self] in corrections.append($0) }
    }

    /// The words stay as they are for this long (on the test's own clock).
    private func say(_ text: String, pausing ms: Int = 70) async {
        pacer.hear(text)
        await time.advance(by: .milliseconds(ms))
    }

    func testEachFinishedStepIsToldOnceWithTheLatestWords() async {
        await say("copy the logo and")
        XCTAssertEqual(steps, [])
        await say("copy the logo and make", pausing: 15)
        await say("copy the logo and make it")
        await say("copy the logo and make it blue")
        XCTAssertEqual(steps, ["copy the logo and make it"])
        await say("copy the logo and make it blue and save")
        XCTAssertEqual(steps.count, 2)
        pacer.reset()
        await say("copy the logo and paste")
        XCTAssertEqual(steps.count, 3)
        XCTAssertEqual(corrections, [])
    }

    func testWhatFollowsAnOpenedAppIsToldAtOnce() async {
        await say("open Notes and")
        await say("open Notes and write")
        XCTAssertEqual(steps, [], "one word says too little")
        await say("open Notes and write down")
        XCTAssertEqual(steps, ["open Notes and write down"])
        await say("open Notes and write down milk")
        XCTAssertEqual(steps.count, 1, "once")
        pacer.reset()
        await say("გახსენი ნოუთსი და ჩაწერე რძე")
        XCTAssertEqual(steps.count, 2)
    }

    func testALongRequestIsToldWithoutAnySignInItsWords() async {
        await say("find the cheapest direct flight to Tbilisi next")
        XCTAssertEqual(steps, [])
        await say("find the cheapest direct flight to Tbilisi next Friday")
        XCTAssertEqual(steps.count, 1)
        await say("find the cheapest direct flight to Tbilisi next Friday in the morning")
        XCTAssertEqual(steps.count, 1, "not for every few words")
        await say("find the cheapest direct flight to Tbilisi next Friday in the morning with one checked bag")
        XCTAssertEqual(steps.count, 2)
    }

    func testOnceTheModelFollowsItIsToldEveryFewWords() async {
        pacer.isFollowed = { true }
        await say("search for the")
        XCTAssertEqual(steps, ["search for the"])
        await say("search for the weather")
        XCTAssertEqual(steps.count, 1)
        await say("search for the weather in")
        XCTAssertEqual(steps.count, 2)
    }

    func testDictatedWordsAreNotTold() async {
        pacer.isDictated = { true }
        await say("write down milk, paper, scissors, bread, butter and two bottles of water and then")
        XCTAssertEqual(steps, [])
    }

    func testAnUtteranceGetsOnlySoManyTurns() async {
        pacer.isFollowed = { true }
        var words = "search"
        for index in 0..<40 {
            words += " word\(index)"
            await say(words, pausing: 50)
        }
        XCTAssertEqual(steps.count, SpokenRequestPacer.maxSteps)
    }

    func testWordsThatChangeInTimeSayNothing() async {
        await say("copy the bread and butter", pausing: 10)
        await say("copy the breadbutter")
        XCTAssertEqual(steps, [])
        await say("no", pausing: 5)
        await say("now copy")
        XCTAssertEqual(corrections, [])
    }

    func testCorrections() async {
        await say("copy the logo, no, the image")
        await say("copy the logo, no, the image please")
        XCTAssertEqual(corrections, [false], "once")
        pacer.reset()
        await say("არა, მეორე")
        XCTAssertEqual(corrections, [false, true])
    }
}

import XCTest
@testable import BlinkyCore

@MainActor
final class EarlyOpenerTests: XCTestCase {

    private var opened: [String] = []
    private var fails: Set<String> = []
    private var mayOpen = true
    private var earlierPending = false
    private var opener: EarlyOpener!
    private let time = ManualTime()

    override func setUp() async throws {
        opened = []
        fails = []
        mayOpen = true
        earlierPending = false
        opener = EarlyOpener { [unowned self] app in
            opened.append(app.name)
            return !fails.contains(app.name)
        }
        opener.names = SpokenOpeningTests.names
        opener.mayOpen = { [unowned self] in mayOpen }
        opener.earlierWordsArePending = { [unowned self] in earlierPending }
        opener.steadyFor = .milliseconds(40)
        opener.steadyForOpenEnded = .milliseconds(200)
        opener.time = time.source
    }

    /// The words stay as they are for this long (on the test's own clock).
    private func pause(_ ms: Int) async { await time.advance(by: .milliseconds(ms)) }

    func testOpensBeforeTheRequestIsFinishedAndOnlyOnce() async {
        for words in ["გახსენი", "გახსენი ფიგმა", "გახსენი ფიგმა და", "გახსენი ფიგმა და სურათი"] {
            opener.hear(words)
            await pause(30)
        }
        await pause(40)
        XCTAssertEqual(opened, ["Figma"], "open while the user is still talking")
        opener.hear("გახსენი ფიგმა და სურათი დააკოპირე")
        await pause(80)
        let early = opener.finish("გახსენი ფიგმა და სურათი დააკოპირე.")
        XCTAssertEqual(early?.isAll, false)
        let names = await early?.opened.value
        XCTAssertEqual(names, ["Figma"])
        XCTAssertEqual(opened, ["Figma"])
    }

    func testWordsThatAreCorrectedInTimeOpenNothing() async {
        opener.hear("open Slack")
        await pause(10)
        opener.hear("open Slacks and shoes")
        await pause(100)
        XCTAssertEqual(opened, [])
        opener.hear("open Notes")
        await pause(60)
        opener.hear("open Notes folder")
        await pause(250)
        XCTAssertEqual(opened, [])
        XCTAssertNil(opener.finish("open Notes folder"))
    }

    func testTheFinalWordsOpenWhatTheLiveWordsMissed() async {
        opener.hear("open pigment")
        await pause(60)
        let early = opener.finish("Open Figma.")
        XCTAssertEqual(early?.isAll, true)
        let names = await early?.opened.value
        XCTAssertEqual(names, ["Figma"])
    }

    func testAMisheardAppIsFollowedByTheRightOne() async {
        opener.hear("open Slack")
        await pause(80)
        let early = opener.finish("open Figma")
        XCTAssertEqual(early?.isAll, true, "Figma is in front")
        _ = await early?.opened.value
        XCTAssertEqual(opened, ["Slack", "Figma"])
        opener.hear("open Slack")
        await pause(80)
        XCTAssertEqual(opener.finish("what time is it")?.isAll, false)
    }

    func testSeveralOpenInTheOrderTheyWereSaid() async {
        opener.hear("open Figma, then open Slack and say hi")
        await pause(150)
        XCTAssertEqual(opened, ["Figma", "Slack"])
    }

    func testNothingOpensWhileBlinkyWorksOrEarlierWordsWait() async {
        mayOpen = false
        opener.hear("open Figma and")
        await pause(80)
        XCTAssertNil(opener.finish("open Figma and copy"))
        mayOpen = true
        earlierPending = true
        opener.hear("open Figma and")
        await pause(80)
        XCTAssertEqual(opened, [])
    }

    func testForgottenWordsOpenNothingAndDontCountNextTime() async {
        opener.hear("open Figma")
        opener.forget()
        await pause(80)
        XCTAssertEqual(opened, [])
        opener.hear("open Figma")
        await pause(80)
        opener.forget()
        _ = await opener.finish("open Figma")?.opened.value
        XCTAssertEqual(opened, ["Figma", "Figma"])
    }

    func testAFailureIsReported() async {
        fails = ["Slack"]
        let early = opener.finish("open Figma, then open Slack")
        let names = await early?.opened.value
        XCTAssertEqual(names, ["Figma"])
        XCTAssertEqual(early?.count, 2)
    }
}

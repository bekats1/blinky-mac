@testable import BlinkyCore
import XCTest

@MainActor
final class AnswerListenerTests: XCTestCase {
    private let time = ManualTime()
    private var listener: AnswerListener!
    private var answers: [Bool] = []
    private var signs = 0
    private let question = "Send the email to Sam?"

    override func setUp() async throws {
        listener = AnswerListener()
        listener.time = time.source
        listener.onSign = { [weak self] in self?.signs += 1 }
        listener.onAnswer = { [weak self] in self?.answers.append($0) }
        answers = []
        signs = 0
    }

    func testAnAnswerInterruptsHimAndCountsAfterAMoment() async {
        listener.hear("Send the", to: question, overHisVoice: true)
        XCTAssertEqual(signs, 0, "his own words")
        listener.hear("Send the yes", to: question, overHisVoice: true)
        XCTAssertEqual(signs, 1, "he stops talking at once")
        await time.advance(by: .milliseconds(400))
        listener.hear("Send the. Yes.", to: question, overHisVoice: true)
        await time.advance(by: .milliseconds(40))
        XCTAssertEqual(answers, [])
        await time.advance(by: .milliseconds(20))
        XCTAssertEqual(answers, [true], "punctuation is no new word")
        XCTAssertFalse(listener.isWaiting)
    }

    func testAYesThatGoesOnIsNoAnswer() async {
        listener.hear("Yes", to: question, overHisVoice: false)
        await time.advance(by: .milliseconds(300))
        listener.hear("Yes, but make it shorter", to: question, overHisVoice: false)
        await time.advance(by: .seconds(3))
        XCTAssertEqual(answers, [])

        listener.hear("Send it", to: question, overHisVoice: false)
        listener.hear("Send it?", to: question, overHisVoice: false)
        await time.advance(by: .seconds(3))
        XCTAssertEqual(answers, [], "asked back")
    }

    func testWaitsForWordsOnTheirWayButNotForNoise() async {
        var hears = true
        listener.isHearingSpeech = { hears }
        listener.hear("No", to: question, overHisVoice: false)
        await time.advance(by: .milliseconds(1000))
        XCTAssertEqual(answers, [])
        hears = false
        await time.advance(by: .milliseconds(100))
        XCTAssertEqual(answers, [false])
        hears = true
        listener.hear("Yes", to: question, overHisVoice: false)
        await time.advance(by: .seconds(2))
        XCTAssertEqual(answers, [false, true])
    }

    func testNothingCountsWithoutTheQuestion() async {
        listener.hear("Yes", to: nil, overHisVoice: false)
        listener.hear("Yes", to: question, overHisVoice: false)
        listener.reset() // Answered with a click.
        await time.advance(by: .seconds(3))
        XCTAssertEqual(answers, [])
    }
}

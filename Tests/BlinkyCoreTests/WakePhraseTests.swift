import XCTest
@testable import BlinkyCore

final class WakePhraseTests: XCTestCase {
    func testWhatWakesHim() {
        for text in ["Hey Blinky", "hey, blinky.", "Hey blinky, open my mail", "so I said hey Blinky", "Okay Blinky", "Hi Blinky!", "Play Blinky open my mail"] {
            XCTAssertTrue(WakePhrase.isHeard(in: text, isComplete: false), text)
        }
        for text in ["Hey Nikki", "Hey Becky.", "Hey, stop blinking", "the light is blinky", "Hey, pinky promise", "blinky", "hey", "", "Hey Lincoln", "Play it"] {
            XCTAssertFalse(WakePhrase.isHeard(in: text, isComplete: true), text)
        }
    }

    func testSoundAlikesOnlyCountOnTheirOwn() {
        XCTAssertTrue(WakePhrase.isHeard(in: "Hey, Blippi.", isComplete: true))
        XCTAssertFalse(WakePhrase.isHeard(in: "Hey blink", isComplete: false), "more may follow")
        XCTAssertFalse(WakePhrase.isHeard(in: "Hey Brinkley, how are you", isComplete: true))
    }

    func testTheGateOpensForAVoiceAndClosesAfterIt() {
        var gate = VoiceGate()
        func hear(_ level: Double, for seconds: Double) -> [VoiceGate.Change] {
            (0..<Int((seconds / 0.02).rounded())).compactMap { _ in gate.hear(level: level, seconds: 0.02) }
        }
        XCTAssertEqual(hear(-60, for: 5), [], "a quiet room")
        XCTAssertEqual(hear(-30, for: 0.6), [.opened])
        XCTAssertEqual(hear(-60, for: 0.5), [], "a pause between words")
        XCTAssertEqual(hear(-30, for: 0.4), [])
        XCTAssertEqual(hear(-60, for: 1), [.closed])
        XCTAssertEqual(hear(-25, for: 13).prefix(2), [.opened, .closed], "endless sound is cut up")
    }

    func testSteadyNoiseStopsCountingAsAVoice() {
        var gate = VoiceGate()
        _ = gate.hear(level: -70, seconds: 0.02)
        for _ in 0..<2000 { _ = gate.hear(level: -40, seconds: 0.02) } // A fan is switched on.
        XCTAssertFalse(gate.isOpen)
        XCTAssertNil(gate.hear(level: -38, seconds: 0.02))
        XCTAssertEqual(gate.hear(level: -20, seconds: 0.02), .opened)
    }
}

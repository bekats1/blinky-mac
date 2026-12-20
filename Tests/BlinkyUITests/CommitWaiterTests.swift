import XCTest
@testable import Blinky

/// Turning the microphone off right after speaking: the sentence and the closing connection both wait for its
/// final text. Were one forgotten, that sentence and every later one would never be sent.
@MainActor
final class CommitWaiterTests: XCTestCase {
    func testEveryoneWaitingGetsTheText() async {
        let waiter = CommitWaiter()
        var answers: [String?] = []
        let sentence = Task { answers.append(await waiter.wait()) }
        let closing = Task { answers.append(await waiter.wait()) }
        try? await Task.sleep(for: .milliseconds(30))
        waiter.resolve("open Figma")
        waiter.resolve("too late")
        for _ in 0..<100 where answers.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(answers, ["open Figma", "open Figma"])
        let late = await waiter.wait()
        XCTAssertEqual(late, "open Figma")
        sentence.cancel()
        closing.cancel()
    }
}

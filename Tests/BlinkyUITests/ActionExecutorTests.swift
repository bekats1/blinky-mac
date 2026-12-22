import BlinkyCore
import XCTest
@testable import Blinky

@MainActor
final class ActionExecutorTests: XCTestCase {
    func testFnDoesNotGetAShortcutPastItsQuestion() {
        for modifiers in [[.command], [.function, .command]] as [[KeyModifier]] {
            let prompt = ActionExecutor.guardedShortcutPrompt(for: [KeyCombo(modifiers: modifiers, key: "q")])
            XCTAssertEqual(prompt?.hasPrefix("Quit "), true)
        }
        XCTAssertEqual(ActionExecutor.guardedShortcutPrompt(for: [KeyCombo(modifiers: [.function, .command, .shift], key: "q")]),
                       "Log out of your Mac (⇧⌘Q)?")
        XCTAssertNil(ActionExecutor.guardedShortcutPrompt(for: [KeyCombo(modifiers: [.command], key: "t")]))
    }
}

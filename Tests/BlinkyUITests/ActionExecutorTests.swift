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

    func testEveryReturnIsCheckedOnItsOwn() {
        XCTAssertEqual(ActionExecutor.focusParts(of: "x\n\n"), ["x\n", "\n"])
        XCTAssertEqual(ActionExecutor.focusParts(of: "x\n\t\n"), ["x\n", "\t\n"])
        XCTAssertEqual(ActionExecutor.focusParts(of: "user\t\tpass\r\ny"), ["user\t\t", "pass\r\n", "y"])
        XCTAssertEqual(ActionExecutor.focusParts(of: ""), [])
        let tab = KeyCombo(key: "tab", repeatCount: 2), enter = KeyCombo(key: "return")
        XCTAssertEqual(LiveKeyCheck.singlePresses([tab, KeyCombo(key: "return", repeatCount: 2)], frontBundleID: nil), [tab, enter, enter])
    }
}

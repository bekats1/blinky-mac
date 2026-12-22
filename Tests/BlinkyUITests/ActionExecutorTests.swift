import BlinkyCore
import XCTest
@testable import Blinky

@MainActor
final class ActionExecutorTests: XCTestCase {
    private func prompt(_ modifiers: [KeyModifier], _ key: String, in bundleID: String = "com.apple.mail", _ appName: String? = "Mail") -> String? {
        ActionExecutor.guardedShortcutPrompt(for: KeyCombo(modifiers: modifiers, key: key), bundleID: bundleID, appName: appName)
    }

    func testFnDoesNotGetAShortcutPastItsQuestion() {
        XCTAssertEqual(prompt([.command], "q"), "Quit Mail (⌘Q)?")
        XCTAssertEqual(prompt([.function, .command], "q"), "Quit Mail (⌘Q)?")
        XCTAssertEqual(prompt([.function, .command, .shift], "q"), "Log out of your Mac (⇧⌘Q)?")
        XCTAssertNil(prompt([.command], "t"))
    }

    func testAShortcutIsJudgedByTheAppItGoesTo() {
        XCTAssertNil(prompt([.command], "delete"), "Mail's ⌘⌫ asks as a Delete key, not for the shortcut next to it")
        XCTAssertEqual(prompt([.command], "delete", in: "com.apple.finder", "Finder"), "Move the selected items to the Trash (⌘⌫)?")
        XCTAssertEqual(prompt([.command, .option, .shift], "delete", in: "com.apple.finder", "Finder"), "Empty the Trash without asking (⌥⇧⌘⌫)?")
        XCTAssertEqual(prompt([.command], "q", nil), "Quit the app (⌘Q)?")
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

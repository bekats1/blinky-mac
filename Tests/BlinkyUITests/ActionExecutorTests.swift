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

    // MARK: - One question for each step

    private func questions(yes: Bool = true, _ fill: (ActionExecutor) -> Void) async -> [String] {
        let nothing = Nothing(), asked = Asked(yes: yes)
        let executor = ActionExecutor(resolver: nothing, overlay: nothing,
                                      settings: AppSettings(defaults: UserDefaults(suiteName: "ActionExecutorTests")!))
        executor.delegate = asked
        fill(executor)
        await executor.drain()
        return asked.questions
    }

    func testOneStepBringsOneQuestion() async {
        let exact = "Type “ls ⏎ ” in Terminal? Return runs the command."
        var asked = await questions { $0.enqueue(.confirm("Run the command?")); $0.enqueue(.wait(milliseconds: 0)) }
        XCTAssertEqual(asked, ["Run the command?"])
        asked = await questions { $0.enqueue(.confirm("Run the command?")); $0.enqueueQuestion(exact); $0.enqueue(.wait(milliseconds: 0)) }
        XCTAssertEqual(asked, [exact], "Blinky's own question takes the place of the model's")
        asked = await questions { $0.enqueue(.confirm("Send it?")); $0.enqueue(.wait(milliseconds: 0)); $0.enqueueQuestion(exact); $0.enqueue(.wait(milliseconds: 0)) }
        XCTAssertEqual(asked, ["Send it?", exact], "two steps, two questions")
        asked = await questions { $0.enqueue(.confirm("Send it?")) }
        XCTAssertEqual(asked, ["Send it?"], "nothing after it: still asked")
    }

    func testTheExactQuestionIsAskedInPlaceOfAVagueOne() async {
        // Declined, so nothing opens.
        let asked = await questions(yes: false) { $0.enqueue(.confirm("Open the page?")); $0.enqueue(.open("blinky-test:run")) }
        XCTAssertEqual(asked, ["Open blinky-test:run?"])
    }
}

/// No screen, and nothing drawn.
@MainActor
private final class Nothing: ElementResolving, OverlayPresenting {
    func resolve(elementID: Int) -> ResolvedElement? { nil }
    var currentCanvas: Canvas { Canvas(displayFrame: .zero, size: .zero) }
    var areaFrames: [CGRect] { [] }
    var elementFrames: [CGRect] { [] }
    var lastObservation: ScreenObservation? { nil }
    func showAnnotation(_ annotation: ResolvedAnnotation) -> UUID { UUID() }
    func removeAnnotation(_ id: UUID) {}
    func clearAnnotations() {}
    func endExplanation() {}
    func moveAgentCursor(to point: CGPoint, duration: TimeInterval) {}
    func showClickRipple(at point: CGPoint) {}
    func hideAgentCursor() {}
}

@MainActor
private final class Asked: ActionExecutorDelegate {
    let yes: Bool
    private(set) var questions: [String] = []
    init(yes: Bool) { self.yes = yes }
    func executorNeedsConfirmation(_ message: String) async -> Bool { questions.append(message); return yes }
    func executorWillPerform(_ action: Action, description: String) {}
    func executorDidFail(_ action: Action, error: String) {}
    func executorDidSay(_ text: String) {}
    func executorDidExplain(_ words: String) {}
    func executorDidShow(_ widget: BlinkyWidget, for request: WidgetRequest) {}
}

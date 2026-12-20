import CoreGraphics
import XCTest
@testable import BlinkyCore

final class WindowCommandTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 40, width: 1600, height: 1000)
    private let window = CGRect(x: 100, y: 100, width: 800, height: 600)

    func testEveryCommandIsReadBack() {
        for command in WindowCommand.allCases {
            XCTAssertEqual(ActionParser.parse(line: "window \(command.rawValue)"), .action(.window(command)), command.rawValue)
        }
    }

    func testTheWaysAModelMayWriteIt() {
        for (line, command) in [("window top left", WindowCommand.topLeft), ("window \"left half\"", .left), ("window full screen", .fullscreen),
                                ("window fill", .maximize), ("maximize", .maximize), ("minimize", .minimize)] {
            XCTAssertEqual(ActionParser.parse(line: line), .action(.window(command)), line)
        }
        guard case .invalid = ActionParser.parse(line: "window sideways") else { return XCTFail("not a place") }
    }

    func testWhereWindowsGo() {
        XCTAssertEqual(WindowCommand.maximize.frame(for: window, in: screen), screen)
        XCTAssertEqual(WindowCommand.right.frame(for: window, in: screen), CGRect(x: 800, y: 40, width: 800, height: 1000))
        XCTAssertEqual(WindowCommand.bottomLeft.frame(for: window, in: screen), CGRect(x: 0, y: 540, width: 800, height: 500))
        XCTAssertEqual(WindowCommand.center.frame(for: window, in: screen), CGRect(x: 400, y: 240, width: 800, height: 600))
        XCTAssertNil(WindowCommand.minimize.frame(for: window, in: screen))
    }

    func testASmallGapStillCounts() {
        XCTAssertTrue(WindowCommand.left.isDone(CGRect(x: 8, y: 48, width: 788, height: 984), from: window, in: screen))
        XCTAssertFalse(WindowCommand.left.isDone(window, from: window, in: screen))
        XCTAssertFalse(WindowCommand.left.isDone(screen, from: window, in: screen))
    }

    func testSpokenInEnglishAndGeorgian() {
        let spoken: [(WindowCommand, [String])] = [
            (.maximize, ["Maximize the window", "maximize", "make it fill the screen", "გაშალე ფანჯარა", "ფანჯარა გაშალე", "გაშალე მთელ ეკრანზე"]),
            (.minimize, ["minimize this window", "Minimize it, please", "ჩაკეცე", "ჩაკეცე ეს ფანჯარა", "ფანჯარა ჩაკეცე"]),
            (.minimizeAll, ["minimize all windows", "ჩაკეცე ყველა ფანჯარა"]),
            (.fullscreen, ["make it full screen", "სრულ ეკრანზე გაშალე"]), (.exitFullscreen, ["exit full screen", "გამოდი სრული ეკრანიდან"]),
            (.left, ["put it on the left", "move the window to the left side", "გადაიტანე მარცხნივ", "ფანჯარა მარცხნივ გადაიტანე"]),
            (.topRight, ["snap this window to the top right corner"]), (.restore, ["ამოკეცე"]), (.close, ["close this window", "დახურე ფანჯარა"]),
        ]
        for (command, phrases) in spoken {
            for phrase in phrases { XCTAssertEqual(InstantCommands.actions(for: phrase), [.window(command)], phrase) }
        }
        for other in ["maximize profits", "close it", "დახურე", "put it on the left side of the page", "move it", "დააბრუნე"] {
            XCTAssertNil(InstantCommands.actions(for: other), other)
        }
        XCTAssertNil(InstantCommands.actions(for: "maximize", frontIsSelf: true), "not Blinky's own window")
    }

    func testShortcutsOfTheMacItself() {
        XCTAssertEqual(InstantCommands.actions(for: "show me the desktop"), [.key([KeyCombo(modifiers: [.function], key: "f11")])])
        XCTAssertEqual(InstantCommands.actions(for: "გადაიღე სქრინშოტი"), [.key([KeyCombo(modifiers: [.command, .shift], key: "3")])])
        XCTAssertEqual(InstantCommands.actions(for: "open the desktop"), [.open("~/Desktop")], "the folder, as before")
    }

    func testWhichTasksAreLookedAtOnceMore() {
        let click = Action.click(.element(1), button: .left, count: 1, modifiers: [])
        let copy = Action.key([KeyCombo(modifiers: [.command], key: "c")])
        for actions in [[Action.type("hi")], [click, click], [click, copy], [.open("Notes"), .set(.element(2), "x")]] {
            XCTAssertTrue(DoneCheck.needsLook(after: actions), "\(actions)")
        }
        for actions in [[click], [copy], [.open("Safari"), .window(.left), .open("Notes"), .window(.right)], [.key([KeyCombo(key: "nexttrack")]), .key([KeyCombo(key: "nexttrack")])],
                        [.scroll(nil, dx: 0, dy: 5)]] {
            XCTAssertFalse(DoneCheck.needsLook(after: actions), "\(actions)")
        }
    }
}

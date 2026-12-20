import CoreGraphics
import XCTest
@testable import BlinkyCore

/// Explanations light up what is really there: the app's own frames, not a guess at them.
final class ScreenAreasTests: XCTestCase {
    private let window = CGRect(x: 100, y: 50, width: 1000, height: 700)
    private let sidebar = ScreenArea(frame: CGRect(x: 100, y: 100, width: 220, height: 650), role: "AXScrollArea", label: "Folders")

    func testKeepsTheBigPartsOnce() {
        let wrapper = ScreenArea(frame: sidebar.frame.insetBy(dx: -2, dy: -2), role: "AXGroup")
        let whole = ScreenArea(frame: window, role: "AXSplitGroup")
        let card = ScreenArea(frame: CGRect(x: 400, y: 200, width: 90, height: 50), role: "AXGroup")
        let toolbar = ScreenArea(frame: CGRect(x: 100, y: 50, width: 1000, height: 50), role: "AXToolbar")
        let areas = ScreenAreas.choose([whole, wrapper, sidebar, card, toolbar], window: window)
        XCTAssertEqual(areas.map(\.role), ["AXToolbar", "AXScrollArea"])
        XCTAssertEqual(areas.last?.label, "Folders")
        XCTAssertTrue(ScreenAreas.choose([sidebar], window: .null).isEmpty)
    }

    func testTheListIsInCanvasPixelsAndCanBeCopiedIntoExplain() {
        let canvas = Canvas(displayFrame: CGRect(x: 0, y: 0, width: 2000, height: 1000), size: CGSize(width: 1000, height: 500))
        let obs = ScreenObservation(appName: "Notes", canvas: canvas)
        XCTAssertFalse(ObservationFormatter.format(obs).contains("areas"))
        var withAreas = obs
        withAreas.areas = [sidebar]
        XCTAssertTrue(ObservationFormatter.format(withAreas).contains("\nareas (x,y,w,h): 50,50,110,325 scroll \"Folders\"\n"))
        guard case let .action(.annotate(a))? = ActionParser.parse(line: #"explain 50,50,110,325 "Folders" "All of them.""#) else { return XCTFail("not read") }
        XCTAssertEqual(a.rect.map { canvas.toScreen($0) }, sidebar.frame)
    }

    func testARoughRectangleSnapsToTheRealOne() {
        let frames = [sidebar.frame, window, CGRect(x: 400, y: 200, width: 90, height: 50)]
        XCTAssertEqual(ScreenAreas.match(CGRect(x: 92, y: 118, width: 240, height: 610), in: frames), sidebar.frame)
        XCTAssertNil(ScreenAreas.match(CGRect(x: 600, y: 300, width: 200, height: 200), in: frames), "nothing is there: stays as written")
        XCTAssertNil(ScreenAreas.match(sidebar.frame, in: []))
    }

    func testAPointLightsTheControlItIsOnButNotAPanel() {
        let button = CGRect(x: 400, y: 200, width: 90, height: 30), row = CGRect(x: 380, y: 190, width: 300, height: 50)
        XCTAssertEqual(ScreenAreas.control(at: CGPoint(x: 410, y: 210), in: [row, button, window]), button)
        XCTAssertNil(ScreenAreas.control(at: CGPoint(x: 900, y: 600), in: [row, button, window]))
    }

    func testALongDocumentIsLitOnlyWhereItCanBeSeen() {
        let clip = CGRect(x: 300, y: 100, width: 500, height: 600)
        let full = CGRect(x: 300, y: -900, width: 500, height: 4000)
        func part(_ live: CGRect, full: CGRect, seen: CGRect) -> CGRect { ScreenAreas.visiblePart(of: live, full: full, seen: seen, clip: clip) }
        XCTAssertEqual(part(full, full: full, seen: clip), clip)
        XCTAssertEqual(part(full.offsetBy(dx: 0, dy: -200), full: full, seen: clip), clip, "scrolled on")
        let button = CGRect(x: 320, y: 120, width: 80, height: 30)
        XCTAssertEqual(part(button.offsetBy(dx: 900, dy: 0), full: button, seen: button), button.offsetBy(dx: 900, dy: 0), "moved with its window")
    }

    func testAGroupOfElements() {
        func parse(_ line: String) -> Annotation? {
            if case let .action(.annotate(a))? = ActionParser.parse(line: line) { return a }
            return nil
        }
        for line in [#"explain #3 #9 "Colors" "Pick one.""#, #"explain #3-#9 "Colors" "Pick one.""#, #"explain #3 to #9 "Colors" "Pick one.""#] {
            XCTAssertEqual(parse(line)?.target, .element(3), line)
            XCTAssertEqual(parse(line)?.through, .element(9), line)
            XCTAssertEqual(parse(line)?.label, "Colors", line)
        }
        XCTAssertNil(parse(#"explain #3 "Click" #ff8800"#)?.through)
        XCTAssertEqual(parse("explain #3 to save it")?.label, "to save it")
    }
}

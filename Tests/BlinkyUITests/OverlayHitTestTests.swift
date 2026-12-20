import AppKit
import XCTest
import BlinkyCore
@testable import Blinky

@MainActor
final class OverlayHitTestTests: XCTestCase {
    private func plan(_ kind: Annotation.Kind, _ elements: [OverlayAnnotationPlan.Element], bounds: CGRect) -> OverlayAnnotationPlan {
        OverlayAnnotationPlan(kind: kind, elements: elements, color: Brand.accent, bounds: bounds)
    }

    func testBubblesByFrame() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 60)
        let note = plan(.note, [.bubble("Hi", frame: frame)], bounds: frame)
        XCTAssertTrue(OverlayDrawing.hitTest(note, CGPoint(x: 150, y: 130)))
        XCTAssertFalse(OverlayDrawing.hitTest(note, CGPoint(x: 99, y: 130)))
    }

    func testShapesByBoundsWithSlack() {
        let oval = CGRect(x: 100, y: 100, width: 100, height: 40)
        let circle = plan(.circle, [.stroke(CGPath(ellipseIn: oval, transform: nil), width: 3, drawOn: true)], bounds: oval)
        XCTAssertTrue(OverlayDrawing.hitTest(circle, CGPoint(x: 150, y: 120)))
        XCTAssertTrue(OverlayDrawing.hitTest(circle, CGPoint(x: 94, y: 96)))
        XCTAssertFalse(OverlayDrawing.hitTest(circle, CGPoint(x: 90, y: 120)))
    }

    func testArrowsAlongTheStroke() {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 100, y: 100))
        let arrow = plan(.arrow, [.stroke(path, width: 3, drawOn: true)], bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(OverlayDrawing.hitTest(arrow, CGPoint(x: 50, y: 52)))
        XCTAssertFalse(OverlayDrawing.hitTest(arrow, CGPoint(x: 90, y: 10)))
    }

    func testDismissAnchorStaysOnScreen() {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 850)
        let inside = plan(.note, [], bounds: CGRect(x: 200, y: 300, width: 100, height: 50))
        XCTAssertEqual(OverlayDrawing.dismissAnchor(for: inside, visibleFrame: visible), CGPoint(x: 202, y: 302))
        let corner = plan(.note, [], bounds: CGRect(x: -20, y: 0, width: 100, height: 50))
        XCTAssertEqual(OverlayDrawing.dismissAnchor(for: corner, visibleFrame: visible), CGPoint(x: 15, y: 40))
    }
}

@MainActor
final class IslandFieldTests: XCTestCase {
    func testTheFieldGrowsWithTheWordsUpToALimit() {
        let width = IslandLayout.fieldWidth
        func height(_ text: String) -> CGFloat { IslandFieldMetrics.height(of: text, width: width) }
        let one = height("")
        XCTAssertEqual(height("open my calendar"), one)
        XCTAssertEqual(one, 36, accuracy: 3)
        let two = height("open my calendar and find a free hour tomorrow afternoon for lunch with Sam")
        XCTAssertGreaterThan(two, one + 10)
        XCTAssertEqual(height("one\n"), height("one\ntwo"), "an empty new line is a line")
        let long = String(repeating: "and then one more thing ", count: 60)
        XCTAssertEqual(height(long), height(long + long))
        XCTAssertLessThan(height(long), 120)
    }
}

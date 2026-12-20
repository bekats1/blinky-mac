import AppKit
import XCTest
@testable import Blinky
import BlinkyCore

@MainActor
final class OverlayExplanationTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let island = CGRect(x: 566, y: 0, width: 380, height: 129)

    private func step(_ rect: CGRect?, _ title: String) -> ResolvedAnnotation {
        ResolvedAnnotation(kind: .explain, rect: rect, points: [], label: title, detail: "What it does and when to use it.")
    }

    /// Fading to full opacity would flash the whole screen black for a moment.
    func testTheScreenNeverGetsDarkerThanTheDimming() {
        let container = CALayer()
        let stage = OverlayExplanationStage()
        let surface = OverlayExplanationStage.Surface(frame: screen, scale: 2, container: container)
        func check(_ moment: String) {
            let sheets = (container.sublayers ?? []).compactMap { $0 as? CAShapeLayer }
            XCTAssertFalse(sheets.isEmpty, moment)
            for sheet in sheets {
                XCTAssertLessThanOrEqual(sheet.opacity, OverlayExplanation.dimming, moment)
                for key in sheet.animationKeys() ?? [] {
                    guard let fade = sheet.animation(forKey: key) as? CABasicAnimation, fade.keyPath == "opacity" else { continue }
                    XCTAssertLessThanOrEqual((fade.toValue as? NSNumber)?.floatValue ?? 1, OverlayExplanation.dimming + 0.001, moment)
                }
            }
        }
        stage.add(step(CGRect(x: 262, y: 366, width: 196, height: 30), "First"), screen: screen, island: island, on: [surface], animated: true)
        check("first step")
        stage.add(step(CGRect(x: 940, y: 262, width: 120, height: 84), "Second"), screen: screen, island: island, on: [surface], animated: true)
        check("second step")
        stage.finish(on: [surface], animated: true)
        check("all steps")
        XCTAssertEqual(stage.steps.count, 2)
        XCTAssertFalse(stage.clear().isEmpty)
        XCTAssertTrue(stage.isEmpty)
    }

    func testWordsStayOnScreenAndOffTheTarget() {
        for target in [CGRect(x: 4, y: 4, width: 20, height: 20), CGRect(x: 1480, y: 950, width: 24, height: 24),
                       CGRect(x: 1400, y: 2, width: 60, height: 22), CGRect(x: 700, y: 500, width: 80, height: 24)] {
            let plan = OverlayExplanation.plan(step(target, "Here"), number: 1, taken: [island], screen: screen)
            XCTAssertTrue(screen.contains(plan.words), "\(target)")
            XCTAssertFalse(plan.words.intersects(target), "\(target)")
            XCTAssertFalse(plan.words.intersects(island), "\(target)")
            XCTAssertNotNil(plan.arrow, "\(target)")
        }
    }
}

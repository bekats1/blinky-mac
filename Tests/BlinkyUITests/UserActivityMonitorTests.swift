import AppKit
import XCTest
@testable import Blinky

@MainActor
final class UserActivityMonitorTests: XCTestCase {
    func testInputIsReportedUntilItPausesTheTask() throws {
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let monitor = UserActivityMonitor()
        monitor.agentActive = true
        var reports = 0, pauses = false
        monitor.onUserTakeover = {
            reports += 1
            return pauses
        }
        monitor.registerRealInput(click)
        monitor.registerRealInput(click)
        XCTAssertEqual(reports, 2, "a click on a question's answer must not hide the next one")
        pauses = true
        monitor.registerRealInput(click)
        monitor.registerRealInput(click)
        XCTAssertEqual(reports, 3, "one takeover, reported once")
        monitor.agentActive = false
    }
}

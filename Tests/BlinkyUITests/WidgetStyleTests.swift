import BlinkyCore
import XCTest
@testable import Blinky

final class WidgetStyleTests: XCTestCase {
    func testCalendarColorsCanBeSeenOnTheCard() {
        for color: UInt32 in [0xFFFFFF, 0xF5B321, 0x4F9DEB, 0x7F76E3, 0x323232, 0x000000] {
            XCTAssertGreaterThanOrEqual(WidgetColors.contrast(WidgetColors.visible(color, isDark: false), 0xFFFFFF), 3)
            XCTAssertGreaterThanOrEqual(WidgetColors.contrast(WidgetColors.visible(color, isDark: true), 0x323232), 3)
        }
        // One that can be seen already stays as the user chose it.
        XCTAssertEqual(WidgetColors.visible(0x7F76E3, isDark: false), 0x7F76E3)
        XCTAssertEqual(WidgetColors.visible(0xF5B321, isDark: true), 0xF5B321)
    }

    func testTheSkyByDayAndNight() {
        XCTAssertEqual(Sky.clear.icon().name, .sun)
        XCTAssertEqual(Sky.clear.icon(isDay: false).name, .moon)
        XCTAssertEqual(Sky.partlyCloudy.icon(isDay: false).name, .cloudMoon)
        XCTAssertEqual(Sky.storm.icon().name, .cloudRain)
        XCTAssertEqual(Sky.fog.icon().name, .cloud)
    }
}

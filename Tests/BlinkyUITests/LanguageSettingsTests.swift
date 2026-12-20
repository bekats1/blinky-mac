import XCTest
@testable import Blinky
import BlinkyCore

@MainActor
final class LanguageSettingsTests: XCTestCase {
    private let suite = "app.blinky.tests.language"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testANewInstallFollowsTheMac() {
        let english = AppSettings(defaults: defaults, preferredLanguages: ["en-GB"])
        XCTAssertEqual(english.scribeLanguage, .auto)
        XCTAssertEqual(english.blinkyVoice, BlinkyVoice.international[0].id)
        defaults.removePersistentDomain(forName: suite)
        let georgian = AppSettings(defaults: defaults, preferredLanguages: ["ka-GE"])
        XCTAssertEqual(georgian.scribeLanguage, .georgian)
        XCTAssertEqual(georgian.blinkyVoice, BlinkyVoice.georgian[0].id)
    }

    func testAnEarlierInstallKeepsGeorgian() {
        defaults.set(true, forKey: "hasCompletedOnboarding")
        let settings = AppSettings(defaults: defaults, preferredLanguages: ["en-US"])
        XCTAssertEqual(settings.scribeLanguage, .georgian)
        XCTAssertEqual(settings.blinkyVoice, BlinkyVoice.georgian[0].id)
        XCTAssertEqual(settings.elevenLabsVoice, BlinkyVoice.georgian[0].id)
        let again = AppSettings(defaults: defaults, preferredLanguages: ["en-US"])
        XCTAssertEqual(again.scribeLanguage, .georgian, "saved, so it stays")
    }

    func testChoicesStay() {
        let settings = AppSettings(defaults: defaults, preferredLanguages: ["ka-GE"])
        settings.scribeLanguage = .english
        settings.hasCompletedOnboarding = true
        XCTAssertEqual(AppSettings(defaults: defaults, preferredLanguages: ["ka-GE"]).scribeLanguage, .english)
    }
}

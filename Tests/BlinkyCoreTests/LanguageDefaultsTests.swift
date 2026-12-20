import XCTest
@testable import BlinkyCore

final class LanguageDefaultsTests: XCTestCase {
    func testGeorgianOnlyWhenTheMacPutsItFirst() {
        XCTAssertTrue(LanguageDefaults.prefersGeorgian(["ka-GE", "en-US"]))
        XCTAssertTrue(LanguageDefaults.prefersGeorgian(["ka"]))
        XCTAssertFalse(LanguageDefaults.prefersGeorgian(["en-US", "ka-GE"]))
        XCTAssertFalse(LanguageDefaults.prefersGeorgian(["de-DE"]))
        XCTAssertFalse(LanguageDefaults.prefersGeorgian([]))
    }

    func testEarlierInstallsKeepGeorgian() {
        XCTAssertTrue(LanguageDefaults.keepsGeorgian(hasCompletedOnboarding: true, isMarked: false))
        XCTAssertFalse(LanguageDefaults.keepsGeorgian(hasCompletedOnboarding: true, isMarked: true))
        XCTAssertFalse(LanguageDefaults.keepsGeorgian(hasCompletedOnboarding: false, isMarked: false))
    }

    func testStartingLanguageAndVoice() {
        XCTAssertEqual(LanguageDefaults.scribeLanguage(prefersGeorgian: false), .auto)
        XCTAssertEqual(LanguageDefaults.scribeLanguage(prefersGeorgian: true), .georgian)
        XCTAssertEqual(LanguageDefaults.voice(prefersGeorgian: false).shortName, "Eric")
        XCTAssertEqual(LanguageDefaults.voice(prefersGeorgian: true).shortName, "Giorgi")
        XCTAssertEqual(BlinkyVoice.suggested.first, BlinkyVoice.international.first)
        XCTAssertEqual(Set(BlinkyVoice.suggested.map(\.id)).count, BlinkyVoice.suggested.count)
    }
}

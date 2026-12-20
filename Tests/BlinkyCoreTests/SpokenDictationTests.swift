import XCTest
@testable import BlinkyCore

final class SpokenDictationTests: XCTestCase {
    private let names = SpokenNames(apps: ["Notes", "TextEdit", "Safari", "Messages", "Pages"])

    private func lead(_ words: String) -> String? { SpokenDictation.start(in: words, names: names)?.lead }

    func testAnAppAndThenTheText() {
        XCTAssertEqual(lead("Open Notes and write down milk, paper"), "Open Notes and write down")
        XCTAssertEqual(lead("Open Notes and write down milk"), "Open Notes and write down")
        XCTAssertEqual(lead("open TextEdit, then type hello world"), "open TextEdit, then type")
        XCTAssertEqual(lead("Open Notes, write milk"), "Open Notes, write")
        XCTAssertEqual(lead("Please open Notes and jot down eggs"), "Please open Notes and jot down")
        XCTAssertEqual(SpokenDictation.start(in: "Open Notes and write down milk", names: names)?.app.target, "Notes")
    }

    func testGeorgian() {
        XCTAssertEqual(lead("გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი"), "გახსენი ნოუთსი და ჩაწერე")
        XCTAssertEqual(lead("გახსენი ნოუთსი და დაწერე დღეს კარგი ამინდია"), "გახსენი ნოუთსი და დაწერე")
        XCTAssertNil(lead("გახსენი ნოუთსი და ჩაწერე"))
        XCTAssertNil(lead("გახსენი ნოუთსი და დაწერე რომ დღეს მოვალ"))
        XCTAssertNil(lead("გახსენი ნოუთსი, შექმენი ახალი ჩანაწერი და დაწერე დღეს კარგი ამინდია"), "a step in between is the model's")
    }

    func testNothingUntilTheTextBegins() {
        XCTAssertNil(lead("Open Notes"))
        XCTAssertNil(lead("Open Notes and"))
        XCTAssertNil(lead("Open Notes and write"))
        XCTAssertNil(lead("Open Notes and write down"))
    }

    func testWhatIsNotPlainlyTheTextIsLeftToTheModel() {
        XCTAssertNil(lead("Open Messages and write to Nino that I will be late"))
        XCTAssertNil(lead("Open Notes and write a poem about the sea"))
        XCTAssertNil(lead("Open Notes and write down what I say"))
        XCTAssertNil(lead("Open Notes and write me a shopping list"))
        XCTAssertNil(lead("Open Notes, make a new note and write down milk"), "a step in between")
        XCTAssertNil(lead("Open Notes and Safari and write down milk"), "two apps")
        XCTAssertNil(lead("Write down milk, paper, scissors"), "no app named: the model picks the place")
        XCTAssertNil(lead("Open Safari and search for the weather"))
        XCTAssertNil(lead("Open Notes write down milk"), "no joint")
        XCTAssertNil(lead("Open Notes and I want you to write down milk"))
    }
}

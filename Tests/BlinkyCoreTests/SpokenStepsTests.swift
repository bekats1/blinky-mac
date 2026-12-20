import XCTest
@testable import BlinkyCore

final class SpokenStepsTests: XCTestCase {

    func testAStepIsFinishedOnceTheNextOneBegins() {
        let cases: [(String, Int)] = [
            ("open Figma", 0), ("open Figma and", 0), ("open Figma and copy the image", 0), ("open Figma and copy the image and", 0),
            ("open Figma and copy the image and make", 1), ("open Figma and copy the image there, make it smaller", 1),
            ("copy the image, then paste it and then rotate", 2), ("copy the image", 0), ("okay, please, copy the image", 0),
            ("write an email to Sam about lunch", 0), ("click save and close", 1), ("", 0), ("and then", 0),
            ("გახსენი ფიგმა და სურათი დააკოპირე", 0), ("გახსენი ფიგმა და სურათი დააკოპირე და", 0),
            ("გახსენი ფიგმა და სურათი დააკოპირე და მერე", 0), ("გახსენი ფიგმა და სურათი დააკოპირე და მერე გაადიდე", 1),
            ("სურათი დააკოპირე, ჩასვი აქ და გაადიდე", 2), ("ფიგმა გახსენი, სურათი დააკოპირე, მერე ჩასვი", 1),
        ]
        for (text, steps) in cases { XCTAssertEqual(SpokenSteps.finished(in: text, names: SpokenOpeningTests.names), steps, text) }
    }

    func testWhatIsWorthShowingTheModel() {
        let cases: [(String, Int)] = [
            ("open Notes", 0), ("open Notes and", 0), ("open Notes and write", 0), ("open Notes and write down", 1),
            ("open Notes and write down milk, paper", 2), ("write down milk", 0), ("write down milk, paper", 1),
            ("გახსენი ნოუთსი და ჩაწერე", 0), ("გახსენი ნოუთსი და ჩაწერე რძე", 1), ("გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი", 2),
            ("please open Safari and then please", 0),
        ]
        for (text, count) in cases { XCTAssertEqual(SpokenSteps.headStarts(in: text, names: SpokenOpeningTests.names), count, text) }
        XCTAssertEqual(SpokenSteps.said(in: "please open Notes and then write down milk", names: SpokenOpeningTests.names), 3)
        XCTAssertEqual(SpokenSteps.said(in: "გახსენი ნოუთსი და ჩაწერე რძე", names: SpokenOpeningTests.names), 2)
    }

    func testCorrections() {
        for text in ["no wait, the other one", "Wait", "copy the logo, no, the image", "copy the logo no wait the image", "make it red, actually blue",
                     "hold on", "No, not that", "I meant Photoshop", "stop", "oh no", "არა, მეორე", "მოიცა", "დააკოპირე ლოგო, არა, სურათი",
                     "დააკოპირე ლოგო არა არა სურათი", "გაჩერდი", "ლურჯი, უფრო სწორად წითელი ვიგულისხმე", "hey Blinky, stop"] {
            XCTAssertTrue(SpokenCorrection.isHeard(in: text), text)
        }
        for text in ["wait for the page to load", "wait until it's done and click save", "stop the timer", "cancel the meeting", "find the one with no image",
                     "then make it smaller", "open Slack", "now send it", "მერე გაადიდე", "სურათი არ შეცვალო", "click the notes", "", "know what it is"] {
            XCTAssertFalse(SpokenCorrection.isHeard(in: text), text)
        }
        let text = "no wait copy the image and make it big"
        XCTAssertFalse(SpokenCorrection.isHeard(in: text, after: 2), "already dealt with")
        XCTAssertTrue(SpokenCorrection.isHeard(in: text + " no no smaller", after: 2))
    }

    func testCorrectionsAtTheStart() {
        for text in ["No, the other one", "no the blue one please", "okay wait, not there", "არა, მეორე", "მოიცა, ეგ არ მინდოდა", "stop", "Actually use Slack"] {
            XCTAssertTrue(SpokenCorrection.isAtStart(of: text), text)
        }
        for text in ["and make it red, no, blue", "then wait", "stop the timer", "wait for the page", "მერე გაადიდე, არა, დააპატარავე", "", "okay"] {
            XCTAssertFalse(SpokenCorrection.isAtStart(of: text), text)
        }
    }

    func testOnlyStop() {
        for text in ["Stop.", "stop stop", "no, stop it", "wait, cancel that", "Hey Blinky, stop please", "never mind", "გაჩერდი", "არა, გაჩერდი", "მოიცა, შეწყვიტე",
                     "აღარ მინდა"] {
            XCTAssertTrue(SpokenCorrection.isOnlyStop(text), text)
        }
        for text in ["stop the music", "wait", "no", "cancel the meeting", "stop, use the other one", "გაჩერდი და მეორე აიღე", "", "okay"] {
            XCTAssertFalse(SpokenCorrection.isOnlyStop(text), text)
        }
    }
}

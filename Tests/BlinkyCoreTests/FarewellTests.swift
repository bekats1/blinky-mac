import XCTest
@testable import BlinkyCore

final class FarewellTests: XCTestCase {
    func testGoodbyes() {
        for text in ["Goodbye.", "Bye-bye!", "That's it for now", "That’s it for now, thanks!", "Okay, thank you, Blinky. That's all.",
                     "good night blinky", "See you later!", "You can go now", "Stop listening", "Thanks, bye",
                     "ნახვამდის", "მადლობა, სულ ეს არის", "ჯერჯერობით სულ ესაა, გმადლობ", "ღამე მშვიდობისა",
                     "აბა კარგად", "მეტი არაფერი, მადლობა"] {
            XCTAssertEqual(Farewell.of(text), .goodbye, text)
        }
    }

    func testThanksInTheMiddleOfATalkAreNoGoodbye() {
        for text in ["Thank you.", "Thanks!", "Okay, thank you so much, Blinky", "Great, thanks so much for your help", "No, thanks", "Never mind.",
                     "That's it", "That's all", "Nothing", "That's enough", "Cheers",
                     "მადლობა", "კარგი, დიდი მადლობა ბლინკი!", "არა, მადლობა", "სულ ეს არის", "არაფერი", "მორჩა", "ეს იყო"] {
            XCTAssertEqual(Farewell.of(text), .thanks, text)
        }
    }

    func testAnythingElseIsARequest() {
        for text in ["", "Okay", "No", "Yes, good", "კარგი", "არა", "კარგად", "Thanks, now open Safari", "Say goodbye to Nino in Messages", "Write thank you",
                     "Close the tab", "That's it, send it", "Goodbye Yellow Brick Road", "I'm done", "Stop", "მადლობა მისწერე ნინოს", "გახსენი საფარი",
                     "კარგად არ მესმის", "Is that all?", "Nothing is working"] {
            XCTAssertNil(Farewell.of(text), text)
        }
    }
}

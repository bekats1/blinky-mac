import XCTest
@testable import BlinkyCore

final class CleanWordsTests: XCTestCase {
    func testSwearWordsAreNeitherWrittenNorSpoken() {
        for (text, clean) in [
            ("Luka says: where the fuck are you?", "Luka says: where the *** are you?"), ("That's BULLSHIT, asshole!", "That's ***, ***!"),
            ("f**k this", "*** this"), ("ლუკამ მოგწერა: სად ხარ ბოზო", "ლუკამ მოგწერა: სად ხარ ***"), ("შენ ნაბიჭვარო და ყლეო", "შენ *** და ***"),
            ("მოტყნული საქმეა, შეჩემისა", "*** საქმეა, ***"), ("ну ты и мудак, бля", "ну ты и ***, ***"), ("иди нахуй", "иди ***"),
        ] {
            XCTAssertEqual(CleanWords.clean(text), clean)
        }
        XCTAssertEqual(BlinkyVoice.spoken(CleanWords.clean("Where the fuck are you?")), "Where the are you?")
    }

    func testWordsThatOnlyLookAlikeStay() {
        for text in [
            "Scunthorpe passed the class assignment in Massachusetts", "Assess the cocktail at Dick's, pass the sashimi", "Shiitake, please", "Classic bass, hello assistant",
            "ტრაქტორი და ტრაკტორი", "სირია, სირბილი, სირთულე, სირაქლემა", "ბოზბაში გემრიელია", "ყლაპავს", "მუტაცია და მუტანტი", "ნაბიჯი ნაბიჯ", "ნაბოლარა", "ბოზონი",
            "победа, учеба, хлеба, ребёнок, небо, себя", "страхует, худой, сукно, ужин", "блюдо, соблазн, рубля", "https://github.com/pass",
        ] {
            XCTAssertEqual(CleanWords.clean(text), text)
        }
    }
}

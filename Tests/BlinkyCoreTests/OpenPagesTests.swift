import XCTest
@testable import BlinkyCore

final class OpenPagesTests: XCTestCase {
    func testWhatIsTypedInAnAddressBar() {
        XCTAssertEqual(OpenPages.address(typed: "facebook.com")?.absoluteString, "https://facebook.com")
        XCTAssertEqual(OpenPages.address(typed: " https://en.wikipedia.org/wiki/Jazz ")?.absoluteString, "https://en.wikipedia.org/wiki/Jazz")
        for words in ["", "jazz", "best jazz albums", "3.14", "me@example.com", "a..b"] { XCTAssertNil(OpenPages.address(typed: words), words) }
    }

    private func url(_ string: String) -> URL { URL(string: string)! }

    func testATabIsFoundByTheNameInItsTitle() {
        let titles = ["Inbox (3) - someone@example.com - Gmail", "(2) Facebook", "lo-fi beats - YouTube", "Song | YouTube Music", "Home / X",
                      "How Facebook works - Wikipedia", "Messenger | Facebook", "linkedin.com", "New Tab"]
        let cases: [(String, [Int])] = [
            ("https://www.facebook.com", [1, 6]), // its own tab before one that only belongs to it
            ("https://mail.google.com", [0]), ("https://www.youtube.com", [2]), ("https://music.youtube.com", [3]), ("https://x.com", [4]),
            ("https://twitter.com", [4]), ("https://www.wikipedia.org", [5]), ("https://www.linkedin.com", [7]),
            ("https://www.instagram.com", []), ("https://www.google.com", []), ("http://localhost:3000", []),
        ]
        for (address, expected) in cases {
            XCTAssertEqual(OpenPages.candidates(for: url(address), titles: titles), expected, address)
        }
    }

    func testOtherSitesAreNamedByTheirAddress() {
        XCTAssertEqual(OpenPages.candidates(for: url("https://docs.google.com"), titles: ["Plan - Google Docs", "Google"]), [0])
        XCTAssertEqual(OpenPages.candidates(for: url("https://app.paper.design"), titles: ["Blinky – Paper", "Paper trading"]), [0])
        XCTAssertEqual(OpenPages.candidates(for: url("https://www.bbc.co.uk/news"), titles: ["Home - BBC News", "BBC"]), [1])
    }

    func testAnyPageOfASiteIsTheSite() {
        let home = url("https://www.facebook.com")
        XCTAssertTrue(OpenPages.shows(url("https://www.facebook.com/messages/t/1"), asked: home))
        XCTAssertTrue(OpenPages.shows(url("https://facebook.com/"), asked: home))
        XCTAssertTrue(OpenPages.shows(url("https://en.wikipedia.org/wiki/Jazz"), asked: url("https://www.wikipedia.org")))
        XCTAssertTrue(OpenPages.shows(url("https://x.com/home"), asked: url("https://twitter.com")))
        XCTAssertFalse(OpenPages.shows(url("https://music.youtube.com"), asked: url("https://www.youtube.com")))
        XCTAssertFalse(OpenPages.shows(url("https://notfacebook.com"), asked: home))
        XCTAssertFalse(OpenPages.shows(url("http://localhost:3000"), asked: url("http://localhost:8080")))
    }

    func testAPageIsOnlyThatPage() {
        let video = url("https://www.youtube.com/watch?v=abc")
        XCTAssertTrue(OpenPages.shows(url("https://youtube.com/watch?v=abc&t=10"), asked: video))
        XCTAssertFalse(OpenPages.shows(url("https://www.youtube.com/watch?v=xyz"), asked: video))
        XCTAssertFalse(OpenPages.shows(url("https://www.youtube.com/"), asked: video))
        XCTAssertTrue(OpenPages.shows(url("https://github.com/a/b/"), asked: url("https://github.com/a/b")))
        XCTAssertFalse(OpenPages.shows(url("https://mail.google.com/mail/u/0/#inbox"), asked: url("https://mail.google.com/mail/u/0/#sent")))
    }

    func testSearches() {
        for address in ["https://www.youtube.com/results?search_query=jazz", "https://music.youtube.com/search?q=a", "https://www.google.com/search?q=b"] {
            XCTAssertTrue(OpenPages.isSearch(url(address)), address)
        }
        for address in ["https://www.youtube.com", "https://www.youtube.com/watch?v=abc", "https://research.example.com/researcher"] {
            XCTAssertFalse(OpenPages.isSearch(url(address)), address)
        }
    }

    func testOnlyAnEmptyTabIsEmpty() {
        XCTAssertTrue(OpenPages.isEmptyTab(title: "New Tab", pages: []))
        XCTAssertTrue(OpenPages.isEmptyTab(title: "New", pages: []), "Dia's")
        XCTAssertTrue(OpenPages.isEmptyTab(title: "x", pages: [url("chrome://newtab/")]))
        XCTAssertFalse(OpenPages.isEmptyTab(title: "New Tab", pages: [url("https://example.com")]))
        XCTAssertFalse(OpenPages.isEmptyTab(title: "My bank", pages: []), "not known to be empty")
    }

    func testFoldersOpenAtOnce() {
        for text in ["open the desktop", "Open my desktop.", "open desktop", "open the desktop folder", "გახსენი დესკტოპი", "დესკტოპი გახსენი",
                     "go to the desktop"] {
            XCTAssertEqual(InstantCommands.actions(for: text), [.open("~/Desktop")], text)
        }
        XCTAssertEqual(InstantCommands.actions(for: "open the downloads folder"), [.open("~/Downloads")])
        for text in ["open the desktop and delete the screenshots", "open the photo on my desktop", "open the desktop app", "open the folder"] {
            XCTAssertNil(InstantCommands.actions(for: text), text)
        }
        XCTAssertEqual(SpokenNames.address(ofSite: "Facebook"), "https://www.facebook.com")
        XCTAssertNil(SpokenNames.address(ofSite: "Desktop"))
    }
}

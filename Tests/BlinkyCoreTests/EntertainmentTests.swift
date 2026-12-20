import XCTest
@testable import BlinkyCore

final class EntertainmentTests: XCTestCase {
    private func plays(_ tabs: [Entertainment.Tab], _ page: String? = nil, marks: Bool = true) -> Bool {
        Entertainment.plays(tabs: tabs, pages: page.flatMap(URL.init(string:)).map { [$0] } ?? [], marks: marks)
    }

    func testPlayersAndSites() {
        for title in ["YouTube", "(3) Jazz - YouTube", "Blue in Green | YouTube Music", "Netflix", "Spotify – Web Player", "Dune - Twitch", "Stream Night by Nina | Listen on SoundCloud - SoundCloud"] {
            XCTAssertTrue(Entertainment.isSite(title: title), title)
        }
        for title in ["", "(2) Facebook", "Nino (@nino) • Instagram photos and videos", "Inbox (3) - Gmail", "How YouTube works - Wikipedia",
                      "youtube - Google Search", "Messenger", "LinkedIn", "Max Planck - Wikipedia"] {
            XCTAssertFalse(Entertainment.isSite(title: title), title)
        }
        for page in ["https://www.youtube.com/watch?v=1", "https://music.youtube.com/", "https://open.spotify.com/track/1", "https://www.netflix.com/watch/1", "https://music.apple.com/ge/album/1"] {
            XCTAssertTrue(Entertainment.isSite(URL(string: page)!), page)
        }
        for page in ["https://www.facebook.com/watch", "https://www.instagram.com/reels/", "https://notyoutube.com", "https://youtube.com.example.org", "https://studio.youtube.com/", "file:///youtube.com"] {
            XCTAssertFalse(Entertainment.isSite(URL(string: page)!), page)
        }
        XCTAssertTrue(Entertainment.isPlayer(bundleID: "com.spotify.client"))
        XCTAssertFalse(Entertainment.isPlayer(bundleID: "com.tinyspeck.slackmacgap"))
    }

    func testTheSoundsOfOtherSitesAreNoMusic() {
        XCTAssertFalse(plays([.init(title: "(2) Facebook", isSelected: true, isAudible: true), .init(title: "Jazz - YouTube")], "https://www.facebook.com/"),
                       "the paused video in the other tab makes no sound")
        XCTAssertFalse(plays([.init(title: "Reels • Instagram", isSelected: true, isAudible: true)], "https://www.instagram.com/reels/"))
        XCTAssertFalse(plays([.init(title: "Jazz - YouTube", isSelected: true)], "https://www.youtube.com/watch?v=1"), "no tab is marked: paused")
    }

    func testMusicIsFoundInAnyTab() {
        XCTAssertTrue(plays([.init(title: "Inbox - Gmail", isSelected: true), .init(title: "Jazz - YouTube", isAudible: true)], "https://mail.google.com/"))
        XCTAssertTrue(plays([.init(title: "(2) Facebook", isSelected: true, isAudible: true), .init(title: "Blue in Green | YouTube Music", isAudible: true)]))
        XCTAssertTrue(plays([.init(title: "Blue in Green • Miles Davis", isAudible: true)]), "Spotify while it plays")
        XCTAssertTrue(plays([.init(title: "Episode 3", isSelected: true, isAudible: true)], "https://www.netflix.com/watch/1"))
    }

    func testWithoutMarksThePageInFrontDecides() {
        XCTAssertTrue(plays([.init(title: "Jazz - YouTube", isSelected: true)], marks: false))
        XCTAssertTrue(plays([], "https://www.youtube.com/watch?v=1", marks: false))
        XCTAssertFalse(plays([.init(title: "(2) Facebook", isSelected: true), .init(title: "Jazz - YouTube")], "https://www.facebook.com/", marks: false))
    }
}

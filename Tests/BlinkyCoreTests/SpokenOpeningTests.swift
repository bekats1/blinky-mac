import XCTest
@testable import BlinkyCore

final class SpokenOpeningTests: XCTestCase {

    static let names = SpokenNames(apps: [
        "Figma", "Slack", "Safari", "Google Chrome", "Claude", "Claude Duet", "Notes", "Calendar", "Mail", "Music", "Photos",
        "Discord", "Telegram", "\u{200E}WhatsApp", "Blender", "Obsidian", "Xcode", "zoom.us", "Microsoft Word", "Microsoft Excel",
        "System Settings", "Home", "Paper", "Finder", "Blinky", "Dia", "Numbers", "ChatGPT", "App Store",
    ])

    private func read(_ text: String) -> SpokenOpening.Reading { SpokenOpening.read(text, names: Self.names) }
    private func opened(_ text: String) -> [String] { read(text).openings.map(\.app.name) }

    func testOpeningsInEnglish() {
        let cases: [(String, [String])] = [
            ("Open Figma", ["Figma"]),
            ("Open Figma and copy the image there and make some changes", ["Figma"]),
            ("Hey Blinky, can you please open up Slack for me?", ["Slack"]),
            ("okay so first open the Figma app, then find the logo", ["Figma"]),
            ("Switch to Chrome and reload", ["Google Chrome"]),
            ("open Claude Duet and say hi", ["Claude Duet"]),
            ("Open WhatsApp", ["\u{200E}WhatsApp".filter { $0 != "\u{200E}" }]),
            ("open zoom.us", ["zoom.us"]), ("Open Zoom and start a meeting", ["zoom.us"]),
            ("Open YouTube and find a song", ["YouTube"]),
            ("Open Figma. Then open Slack and write to Sam", ["Figma", "Slack"]),
            ("open my calendar and add lunch", ["Calendar"]), ("Open the Notes app and write a list", ["Notes"]),
            ("open Notes", ["Notes"]), ("open Word and Excel", ["Microsoft Word"]),
            ("I want you to open Excel", ["Microsoft Excel"]), ("open the App Store and update", ["App Store"]),
            ("open App Store", ["App Store"]),
        ]
        for (text, expected) in cases { XCTAssertEqual(opened(text), expected, text) }
    }

    func testOpeningsInGeorgian() {
        let cases: [(String, [String])] = [
            ("გახსენი ფიგმა", ["Figma"]), ("გახსენი Figma და დააკოპირე სურათი", ["Figma"]),
            ("ფიგმა გახსენი და იქ სურათი დააკოპირე", ["Figma"]), ("ფიგმა გამიხსენი რა", ["Figma"]),
            ("შეგიძლია გახსნა სლაკი?", ["Slack"]), ("მინდა რომ გახსნა სლექი და მიწერო სემს", ["Slack"]),
            ("გადადი სლაკში", ["Slack"]), ("შედი ფიგმაში და შეცვალე ფერი", ["Figma"]), ("შედი Figma-ში", ["Figma"]),
            ("გახსენი დისკორდი", ["Discord"]), ("ჩართე ტელეგრამი", ["Telegram"]), ("გახსენი ბლენდერი", ["Blender"]),
            ("გახსენი ობსიდიანი", ["Obsidian"]), ("გახსენი საფარი", ["Safari"]), ("გახსენი ვოთსაფი", ["WhatsApp"]),
            ("ჰეი ბლინკი, გახსენი ქრომი", ["Google Chrome"]), ("გახსენი იუთუბი და ჩართე სიმღერა", ["YouTube"]),
            ("გახსენი კალენდარი და დაამატე შეხვედრა", ["Calendar"]), ("კალენდარი გახსენი", ["Calendar"]),
            ("გახსენი აპლიკაცია ფიგმა", ["Figma"]), ("გახსენი ჩატ ჯიპიტი", ["ChatGPT"]), ("გახსენი ექსელი", ["Microsoft Excel"]),
            ("გახსენი სისტემის პარამეტრები", ["System Settings"]), ("ჯერ გახსენი ფიგმა, მერე გახსენი სლაკი", ["Figma", "Slack"]),
        ]
        for (text, expected) in cases { XCTAssertEqual(opened(text), expected, text) }
    }

    func testEverythingElseIsLeftToTheModel() {
        for text in [
            // Something comes first, or it isn't a request to open.
            "copy this image and open Figma", "don't open Figma", "never open Slack", "how do I open Figma", "when I open Figma it crashes",
            "can I open Figma here", "did you open Figma", "close Figma", "Figma is open", "write open Figma in the note",
            "დააკოპირე ეს და გახსენი ფიგმა", "ნუ გახსნი ფიგმას", "არ გახსნა ფიგმა", "როგორ გავხსნა ფიგმა", "დახურე ფიგმა", "ფიგმა არ გახსნა",
            "თუ გახსენი ფიგმა", "ფიგმა",
            // Everyday words that name something else.
            "open the settings", "open settings", "open Notes folder", "open mail from Sam", "open the notes", "open home page",
            "go to photos", "start music", "open music folder on my desktop", "ჩართე მუსიკა", "გახსენი ფოტოები საქაღალდიდან", "open paper trail",
            // Somewhere particular.
            "open YouTube in Safari", "open YouTube on Chrome", "გახსენი იუთუბი ქრომში", "ქრომში გახსენი იუთუბი", "გახსენი ქრომში იუთუბი",
            // Addresses, and apps that aren't here.
            "open figma.com", "open example.com", "open Photoshop", "open file.txt", "გახსენი ფოტოშოპი", "open Blinky", "open", "გახსენი", "",
        ] {
            XCTAssertEqual(opened(text), [], text)
        }
    }

    func testKnowsWhenNothingElseWasAsked() {
        for text in ["Open Figma.", "hey blinky please open Figma for me, thanks", "გახსენი ფიგმა", "ფიგმა გამიხსენი რა, გთხოვ", "open Figma and",
                     "Open Figma, then open Slack"] {
            XCTAssertTrue(read(text).isAll, text)
        }
        for text in ["open Figma and Slack", "open Figma and copy the logo", "გახსენი ფიგმა და სლაკი", "open Figma file budget", "hello", ""] {
            XCTAssertFalse(read(text).isAll, text)
        }
    }

    /// The words arrive one by one: nothing may be certain that the next word could turn into something else.
    func testNothingCertainIsTakenBackByTheNextWords() {
        for text in ["open Claude Duet and say hi", "open Notes folder", "open mail from Sam", "open YouTube in Safari", "open Figma and copy it",
                     "open Word document", "გახსენი იუთუბი ქრომში", "გახსენი ფოტოები საქაღალდიდან", "ქრომში გახსენი იუთუბი",
                     "ჯერ გახსენი ფიგმა, მერე გახსენი სლაკი და მიწერე სემს", "open my calendar event with Sam"] {
            let words = text.split(separator: " ")
            let final = opened(text)
            for count in 1...words.count {
                let live = read(words.prefix(count).joined(separator: " "))
                let certain = live.openings.prefix { $0.isCertain }.map(\.app.name)
                XCTAssertTrue(final.starts(with: certain), "\(text): \(certain) after \(count) words, \(final) in the end")
            }
        }
        XCTAssertEqual(read("open Figma").openings.map(\.isCertain), [true])
        XCTAssertEqual(read("open Notes").openings.map(\.isCertain), [false])
        XCTAssertEqual(read("open Claude").openings.map(\.isCertain), [false])
        XCTAssertEqual(read("გახსენი იუთუბი").openings.map(\.isCertain), [false])
        XCTAssertEqual(read("კალენდარი გახსენი").openings.map(\.isCertain), [true])
    }

    func testOnlyAppsAndHTTPSAddressesAreOpened() {
        XCTAssertEqual(read("open YouTube and").openings.first?.app.target, "https://www.youtube.com")
        XCTAssertEqual(read("open ChatGPT and").openings.first?.app.target, "ChatGPT", "the app comes before the site")
        XCTAssertEqual(SpokenOpening.read("open Figma", names: .empty).openings, [])
    }
}

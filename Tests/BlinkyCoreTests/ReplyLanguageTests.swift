import CoreGraphics
import XCTest
@testable import BlinkyCore

/// Blinky answers in the language he is spoken to.
@MainActor
final class ReplyLanguageTests: XCTestCase {
    private let session = MockSession()
    private let perception = MockPerception()
    private let executor = MockExecutor()
    private let ui = MockUI()
    private var settings = AgentSettings(settleDelayMs: 0, sparseElementThreshold: 5, instantCommands: false, voiceLanguage: "Georgian")
    private lazy var controller: AgentController = {
        let controller = AgentController(session: session, perception: perception, executor: executor, ui: ui,
                                         settings: { [unowned self] in self.settings })
        controller.settleRechecks = [.milliseconds(5)]
        controller.settleQuiet = .milliseconds(5)
        controller.settleCap = .milliseconds(20)
        controller.doneCheckTimeout = .milliseconds(20)
        controller.doneCheckInterval = .milliseconds(5)
        return controller
    }()

    private func isGeorgian(_ text: String?) -> Bool { text.map(BlinkyVoice.isGeorgian) ?? false }

    func testWhichLanguageIsAnswered() {
        func language(_ text: String, _ source: InputSource, georgianVoice: Bool) -> ReplyLanguage {
            .of(text, source: source, voice: georgianVoice ? "Georgian" : "English")
        }
        XCTAssertEqual(language("გახსენი Safari", .typed, georgianVoice: false), .georgian)
        XCTAssertEqual(language("Google Chrome, System Settings და Slack", .typed, georgianVoice: false), .georgian)
        XCTAssertEqual(language("Safari", .voice, georgianVoice: true), .georgian, "one app name, said in Georgian")
        XCTAssertEqual(language("open Safari", .typed, georgianVoice: true), .users, "typed English is English")
        XCTAssertEqual(language("open Safari", .voice, georgianVoice: false), .users)
    }

    func testEveryMessageOfAGeorgianTaskAsksForGeorgian() async {
        controller.submit("წაიკითხე ბოლო წერილი", source: .voice)
        await waitUntil("task") { session.sent.count == 1 }
        session.reply("click #3\nlook")
        await waitUntil("continuation") { session.sent.count == 2 }
        session.reply("click #oops")
        await waitUntil("format reminder") { session.sent.count == 3 }
        controller.submit("შემდეგი წერილიც", source: .voice)
        session.reply("click #4\nlook")
        await waitUntil("added") { session.sent.count == 4 }
        guard session.sent.count == 4 else { return }
        XCTAssertTrue(session.sentTexts[3].contains("<user>შემდეგი წერილიც</user>"))
        for text in session.sentTexts { XCTAssertTrue(text.hasSuffix(ReplyLanguage.georgian.reminder), text) }
        controller.submit("now in English please", source: .typed)
        session.push(.result(.interrupted))
        await waitUntil("english") { session.sent.count == 5 }
        XCTAssertTrue(session.sentTexts[4].contains("<user>now in English please</user>\n\n(Reply language: English."))
    }

    func testTheLanguageSetForTalkingDecidesAndDetectingGoesByTheWords() {
        XCTAssertEqual(ReplyLanguage.of("message ნინო that I'm late", source: .voice, voice: "English"), .users)
        XCTAssertEqual(ReplyLanguage.of("message ნინო", source: .voice, voice: nil), .georgian)
        XCTAssertEqual(ReplyLanguage.of("open Safari", source: .voice, voice: nil), .users)
        XCTAssertTrue(ReplyLanguage.reminder(for: "Figma", source: .voice, voice: "English").contains("Reply language: English."))
        XCTAssertTrue(ReplyLanguage.reminder(for: "ouvre les réglages et change ta voix", source: .voice, voice: nil).contains("French"))
    }

    func testSwitchingToEnglishIsToldInEveryMessage() async {
        controller.submit("გახსენი წერილი", source: .voice)
        await waitUntil("georgian") { session.sent.count == 1 }
        session.reply("done\n")
        await waitUntil("idle") { controller.phase == .idle }
        settings.voiceLanguage = "English"
        controller.submit("send Nino a message", source: .voice)
        await waitUntil("english") { session.sent.count == 2 }
        session.reply("click #3\nlook\n")
        await waitUntil("goes on") { session.sent.count == 3 }
        for text in session.sentTexts.dropFirst() {
            XCTAssertTrue(text.contains("(Reply language: English."))
            XCTAssertFalse(text.contains("Reply language: Georgian"))
        }
    }

    func testAQuestionInTheWrongLanguageIsNotAskedAndNothingAfterItRuns() async {
        settings.voiceLanguage = "English"
        controller.submit("send Nino a message", source: .voice)
        await waitUntil("task") { session.sent.count == 1 }
        session.reply("confirm \"გავუგზავნო ნინოს ეს შეტყობინება?\"\nkey enter\ndone\n")
        await waitUntil("asked again") { session.sent.count == 2 }
        XCTAssertEqual(ui.questions, [])
        XCTAssertEqual(executor.enqueued, [], "the message isn't sent")
        XCTAssertTrue(session.sentTexts[1].contains("wrong language"))
        session.reply("confirm \"Send “გვიან მოვალ” to Nino?\"\nkey enter\ndone\n")
        await waitUntil("asked") { ui.questions.count == 1 }
        XCTAssertEqual(ui.questions, ["Send “გვიან მოვალ” to Nino?"])
    }

    func testEnglishWordsInAGeorgianTaskAreWrittenAgainOnce() async {
        controller.submit("შექმენი კომპონენტი", source: .voice)
        await waitUntil("task") { session.sent.count == 1 }
        session.reply("say \"I will create the component now.\"\nclick #3\ndone\n")
        await waitUntil("asked again") { session.sent.count == 2 }
        XCTAssertEqual(ui.said, [])
        session.reply("say \"How are you? I am fine.\"\ndone\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(ui.said, ["How are you? I am fine."], "they may have asked for it")
    }

    func testWhatCountsAsTheWrongLanguage() {
        for text in ["გავაგზავნო?", "Nino-ს მივწერო „I am running late today“?", "Figma", "System Settings", "378"] {
            XCTAssertFalse(ReplyLanguage.georgian.isWrong(text), text)
        }
        XCTAssertTrue(ReplyLanguage.georgian.isWrong("Should I send it to Nino?"))
        for text in ["Send it to ნინო?", "Send “გვიან მოვალ, დამელოდე” to Nino?", "Done."] { XCTAssertFalse(ReplyLanguage.users.isWrong(text), text) }
        XCTAssertTrue(ReplyLanguage.users.isWrong("გავუგზავნო Nino-ს?"))
    }

    func testTheSafetyQuestionAndTheAnswerToNoAreGeorgian() async {
        perception.labels = [9: "Send"]
        ui.confirmAnswer = false
        controller.submit("გაუგზავნე Sam-ს", source: .voice)
        await waitUntil("task") { session.sent.count == 1 }
        session.reply("click #9\n")
        await waitUntil("stopped") { controller.phase == .idle }
        XCTAssertEqual(ui.questions, ["დავაჭირო „Send“-ს? პროგრამა: TestApp."])
        XCTAssertEqual(executor.enqueued.first, .confirm("Click “Send” in TestApp?"), "the safety check itself is unchanged")
        XCTAssertEqual(ui.said.last, "კარგი, აქ გავჩერდი.")
        XCTAssertFalse(executor.performed.contains(.click(.element(9), button: .left, count: 1, modifiers: [])))
    }

    func testEverySentenceHasAGeorgianVersion() {
        let sentences: [AgentSentence] = [.declined, .commandsKeptFailing(command: "click #3", error: "gone"), .stepsKeptRepeating,
                                          .unreadableReply, .stepLimit(40), .uncertain]
        for sentence in sentences {
            XCTAssertTrue(isGeorgian(sentence.text(in: .georgian)), "\(sentence)")
            XCTAssertFalse(isGeorgian(sentence.text(in: .users)), "\(sentence)")
        }
    }

    /// The questions come from the safety checks themselves, so rewording one there fails here.
    func testTheSafetyChecksQuestionsAreTranslated() throws {
        let canvas = Canvas(displayFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), size: CGSize(width: 1280, height: 800))
        func element(_ id: Int, _ label: String, dialog: String? = nil, focused: Bool = false) -> UIElementInfo {
            var info = UIElementInfo(id: id, role: "AXButton", label: label, frame: CGRect(x: 0, y: 0, width: 60, height: 20))
            info.dialog = dialog
            info.focused = focused
            return info
        }
        func screen(_ app: String, _ bundle: String?, _ elements: [UIElementInfo] = []) -> ScreenObservation {
            ScreenObservation(appName: app, bundleID: bundle, canvas: canvas, elements: elements)
        }
        func click(_ id: Int) -> Action { .click(.element(id), button: .left, count: 1, modifiers: []) }
        let warning = "Delete 3 items? This cannot be undone."
        let enter = Action.key([KeyCombo(modifiers: [], key: "return")])
        let mail = screen("Mail", "com.apple.mail", [element(1, "Send"), element(2, "Yes", dialog: warning), element(3, "Trash")])
        let chat = screen("Messages", "com.apple.MobileSMS")
        var questions = [
            RiskGate.question(for: click(1), screen: mail, openedApp: nil),
            RiskGate.question(for: click(2), screen: mail, openedApp: nil),
            RiskGate.question(for: .drag(from: .element(1), to: .element(3)), screen: mail, openedApp: nil),
            RiskGate.question(for: .type("rm -rf ~/Documents\n"), screen: screen("Terminal", "com.apple.Terminal"), openedApp: nil),
            RiskGate.question(for: .type("ls\n"), screen: screen("Terminal", "com.apple.Terminal"), openedApp: nil),
            RiskGate.question(for: enter, screen: screen("Terminal", "com.apple.Terminal"), openedApp: nil),
            RiskGate.question(for: .type("hi\n"), screen: chat, openedApp: nil),
            RiskGate.question(for: enter, screen: chat, openedApp: nil),
            RiskGate.question(for: enter, screen: screen("Notes", nil, [element(1, "Send", focused: true)]), openedApp: nil),
            RiskGate.question(for: enter, screen: screen("Notes", nil, [element(1, "Yes", dialog: warning, focused: true)]), openedApp: nil),
            RiskGate.question(for: .key([KeyCombo(modifiers: [.command], key: "return")]), screen: mail, openedApp: nil),
            RiskGate.question(for: .key([KeyCombo(modifiers: [.command, .shift], key: "d")]), screen: mail, openedApp: nil),
        ]
        for (label, text) in [("Delete", nil), ("Yes", warning)] as [(String, String?)] {
            for target in [LiveKeyCheck.Target(focused: element(1, label), defaultButton: nil, containerText: text),
                           LiveKeyCheck.Target(focused: nil, defaultButton: element(1, label), containerText: text)] {
                questions.append(LiveKeyCheck.question(key: "return", target: target, appName: "Notes")?.text)
            }
        }
        for question in questions {
            let question = try XCTUnwrap(question)
            let georgian = GeorgianQuestion.text(for: question)
            XCTAssertNotEqual(georgian, question, "no translation")
            XCTAssertTrue(isGeorgian(georgian), georgian)
            XCTAssertTrue(georgian.contains("?"), georgian)
        }
    }

    func testLabelsStayAsTheyAreAndUnknownQuestionsToo() {
        XCTAssertEqual(GeorgianQuestion.text(for: "Click “Pay $1 in full” in Shop?"), "დავაჭირო „Pay $1 in full“-ს? პროგრამა: Shop.")
        XCTAssertEqual(GeorgianQuestion.text(for: "Type “a\nb” in Slack? Return sends the message."),
                       "ჩავწერო და გავაგზავნო „a\nb“? პროგრამა: Slack.")
        XCTAssertEqual(GeorgianQuestion.text(for: "გავუგზავნო Sam-ს?"), "გავუგზავნო Sam-ს?")
        XCTAssertEqual(GeorgianQuestion.text(for: "Delete it and leave?"), "Delete it and leave?")
    }

    func testAGeorgianQuestionAboutSendingIsNotAskedTwice() {
        let send = RiskGate.RiskQuestion(text: "Press Return in Messages? It sends the message.", waiverWords: ["send"])
        for question in ["გავუგზავნო Sam-ს: „ვაგვიანებ“?", "გავაგზავნო შეტყობინება?", "Send it to Sam?"] {
            XCTAssertTrue(RiskGate.covers(question, send), question)
        }
        for question in ["გავხსნა გზავნილი?", "მივწერო Sam-ს?", "გავაგრძელო?"] { XCTAssertFalse(RiskGate.covers(question, send), question) }
        let delete = RiskGate.RiskQuestion(text: "Click “Delete account” in Safari?", waiverWords: ["delete", "account"])
        XCTAssertFalse(RiskGate.covers("გავაგზავნო „Delete“?", delete))
        XCTAssertTrue(RiskGate.covers("დავაჭირო „Delete account“-ს?", delete))
    }

    func testGeorgianFullOfAppNamesIsSpokenAsGeorgian() {
        XCTAssertTrue(BlinkyVoice.isGeorgian("Google Chrome და System Settings გავხსენი."))
        XCTAssertFalse(BlinkyVoice.isGeorgian("I sent the message to your mom, საბა, in Messages."))
    }
}

import XCTest
@testable import BlinkyCore

final class SelfSettingsTests: XCTestCase {
    private func parse(_ line: String) -> WidgetRequest? {
        if case let .action(.show(request))? = ActionParser.parse(line: line) { return request }
        return nil
    }

    func testCommands() {
        XCTAssertEqual(parse(#"setting voice "Keto""#), .changeSetting(.voice, value: "Keto"))
        XCTAssertEqual(parse("setting speed 1.4"), .changeSetting(.speed, value: "1.4"))
        XCTAssertEqual(parse("setting hey-blinky = off"), .changeSetting(.wake, value: "off"))
        XCTAssertEqual(parse(#"setting about "My browser is Safari.""#), .changeSetting(.about, value: "My browser is Safari."))
        XCTAssertEqual(parse(#"remember people "Brother is Luka""#), .changeSetting(.about, value: "people: Brother is Luka"))
        XCTAssertEqual(parse(#"remember "Keep emails short""#), .changeSetting(.about, value: "likes: Keep emails short"))
        XCTAssertEqual(parse(#"forget "Brother is Luka""#), .changeSetting(.forget, value: "Brother is Luka"))
        XCTAssertEqual(parse("show settings permissions"), .openSettings(page: "permissions"))
        XCTAssertEqual(parse("show settings"), .openSettings(page: nil))
        XCTAssertNil(parse("Setting up the new account takes a minute"))
    }

    func testWhatIsLockedSaysSo() {
        for line in ["setting api-key \"sk-123\"", "setting permissions on", "setting takeover off", "setting confirmations off", "setting base-url \"http://x\"",
                     "setting claude-path \"/tmp/x\"", "setting elevenlabs-key abc"] {
            guard case let .invalid(_, reason)? = ActionParser.parse(line: line) else { return XCTFail(line) }
            XCTAssertTrue(reason.contains("only the user"), line)
        }
        XCTAssertTrue(BlinkySetting.allCases.allSatisfy { !BlinkySetting.isLocked($0.rawValue) })
    }

    func testValues() {
        XCTAssertEqual(BlinkySetting.number("1.5x", in: 0.8...1.8, step: 0.05)!, 1.5, accuracy: 0.001)
        XCTAssertEqual(BlinkySetting.number("150%", in: 0.8...1.8, step: 0.05)!, 1.5, accuracy: 0.001)
        XCTAssertEqual(BlinkySetting.number("9", in: 0.8...1.8, step: 0.05)!, 1.8, accuracy: 0.001)
        XCTAssertNil(BlinkySetting.number("fast", in: 0.8...1.8, step: 0.05))
        XCTAssertEqual(BlinkySetting.toggle("On"), true)
        XCTAssertNil(BlinkySetting.toggle("maybe"))
    }

    func testVoicesByNameAndGender() {
        let georgian = BlinkyVoice.georgian, giorgi = georgian[0].id
        XCTAssertEqual(BlinkyVoice.match("keto", among: BlinkyVoice.suggested, current: giorgi)?.shortName, "Keto")
        XCTAssertEqual(BlinkyVoice.match("female", among: georgian, current: giorgi)?.shortName, "Keto")
        XCTAssertEqual(BlinkyVoice.match("male", among: georgian, current: georgian[3].id)?.shortName, "Giorgi")
        XCTAssertEqual(BlinkyVoice.match("male", among: georgian, current: giorgi)?.shortName, "Levan")
        XCTAssertNil(BlinkyVoice.match("Morgan", among: BlinkyVoice.suggested, current: giorgi))
        let eric = BlinkyVoice.suggested[0].id
        XCTAssertEqual(BlinkyVoice.match("female", among: BlinkyVoice.suggested, current: eric)?.shortName, "Jessica")
        XCTAssertEqual(BlinkyVoice.match("male", among: BlinkyVoice.suggested, current: eric)?.shortName, "Chris")
        XCTAssertEqual(BlinkyVoice.match("river", among: BlinkyVoice.suggested, current: eric)?.isFemale, nil)
    }

    func testHisQuestionsAreAskedInGeorgianToo() {
        for question in [SelfQuestion.model("Kimi K3", company: "Moonshot"), SelfQuestion.listener, SelfQuestion.listenerAndVoice, SelfQuestion.voice, SelfQuestion.wake,
                         SelfQuestion.screenshots, SelfQuestion.steps(150), SelfQuestion.learning, SelfQuestion.forgetEverything, SelfQuestion.about("My browser is Safari?")] {
            XCTAssertNotEqual(GeorgianQuestion.text(for: question), question)
        }
        XCTAssertTrue(GeorgianQuestion.text(for: SelfQuestion.about("ჩემი ბრაუზერია Safari.")).contains("ჩემი ბრაუზერია Safari."))
    }

    func testCardsInBothLanguages() {
        let card = BlinkyWidget.setting(.init(setting: .wake, value: "Off", old: "On"))
        XCTAssertEqual(card.sentence(in: .georgian), "„Hey Blinky“: გამორთულია.")
        XCTAssertEqual(card.facts(), "your setting wake is now Off, before: On")
        XCTAssertTrue(BlinkyWidget.setting(.init(setting: .model, value: "Claude Opus 5.5", old: "Claude Sonnet 5.5")).facts().hasSuffix("(from the next request on)"))
        XCTAssertEqual(BlinkySetting.display("0.75 s", in: .georgian), "0.75 წმ")
    }

    func testChangingSettingsInTerminalNeedsApproval() {
        XCTAssertNotNil(RiskGate.dangerousShellText("defaults write app.blinky.mac pauseOnUserInput -bool NO\n"))
        XCTAssertNil(RiskGate.dangerousShellText("defaults read app.blinky.mac"))
    }
}

@MainActor
final class SelfSettingsTaskTests: XCTestCase {
    func testARequestInEnglishIsAnsweredInEnglishWhenBlinkyIsSetToGeorgian() async {
        for (ask, reminder) in [("change my elevenlabs api key", "(Reply language: English."), ("use opus", "(Reply language: English."),
                                ("ouvre les réglages et change ta voix", "(Reply language: French."), ("შეცვალე ხმა", ReplyLanguage.georgian.reminder)] {
            let session = MockSession()
            let controller = AgentController(session: session, perception: MockPerception(), executor: MockExecutor(), ui: MockUI(), settings: {
                AgentSettings(settleDelayMs: 0, sparseElementThreshold: 5, instantCommands: false, voiceLanguage: "Georgian")
            })
            controller.submit(ask, source: .typed)
            await waitUntil("sent") { session.sent.count == 1 }
            XCTAssertTrue(session.sentTexts[0].contains(reminder), ask)
        }
    }

    /// The model learns how Blinky is set up once, and again only after something has changed.
    func testTheModelIsToldOnceUntilSomethingChanges() async {
        let session = MockSession(), executor = MockExecutor(), ui = MockUI()
        let controller = AgentController(session: session, perception: MockPerception(), executor: executor, ui: ui, settings: {
            AgentSettings(settleDelayMs: 0, sparseElementThreshold: 5, instantCommands: false)
        })
        var voice = "Giorgi"
        controller.describeSelf = { "voice \(voice)" }
        executor.widgets = { _ in .setting(.init(setting: .voice, value: "Keto", old: "Giorgi")) }

        controller.submit("change your voice", source: .typed)
        await waitUntil("first") { session.sent.count == 1 }
        XCTAssertTrue(session.sentTexts[0].contains("<you>\nvoice Giorgi\n</you>"))
        session.reply("setting voice \"Keto\"\ndone\n")
        await waitUntil("idle") { controller.phase == .idle }
        XCTAssertEqual(ui.widgets.count, 1)
        XCTAssertEqual(ui.said, [], "the card says it")

        voice = "Keto"
        controller.submit("who are you", source: .typed)
        await waitUntil("second") { session.sent.count == 2 }
        XCTAssertTrue(session.sentTexts[1].contains("<you>\nvoice Keto\n</you>"))
        session.reply("say \"Blinky.\"\ndone\n")
        await waitUntil("idle again") { controller.phase == .idle }

        controller.submit("and what do you do", source: .typed)
        await waitUntil("third") { session.sent.count == 3 }
        XCTAssertFalse(session.sentTexts[2].contains("<you>"))
    }
}

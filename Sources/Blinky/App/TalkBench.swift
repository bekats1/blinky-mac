import AppKit
import BlinkyCore

/// `Blinky --bench sonnet --talk`: how long after the last word the first command runs, with a real model, a canned
/// screen, and requests "spoken" one word at a time. Each is measured without and with thinking ahead and early
/// commands. Nothing is executed. The microphone and the time the final transcript takes are not part of it.
@MainActor
enum TalkBench {
    /// Live words arrive at about the pace of speech.
    private static let wordEvery: Duration = .milliseconds(330)

    /// The words, and how long the speaker hesitates after each of them (by position) instead of going on.
    private static let requests: [(words: String, hesitatesAfter: Int?)] = [
        ("click on the Wikipedia link", nil), ("search the web for the weather in Paris", nil), ("დააჭირე ვიკიპედიის ბმულს", nil),
        ("click on the Apple link and then go back", 5), ("open a new tab", nil), ("scroll down", nil), ("ჩამოსქროლე ქვემოთ", nil),
    ]

    static func run(models: [String], settings: AppSettings) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        _ = await ClaudeCLI.status(override: settings.claudePath)
        var launch = settings.agentSettings
        let pause = settings.voiceCommitPause
        print("From the last word to the first command, after a pause of \(pause) s. Without | with thinking ahead. Claude turns in brackets.")
        for model in models {
            launch.model = model
            print("# \(model), effort \(launch.effort)")
            for request in requests {
                var cells: [String] = []
                for thinks in [false, true] {
                    let outcome = await Run(settings: launch, pause: pause, thinks: thinks).measure(request.words, hesitatesAfter: request.hesitatesAfter)
                    cells.append(outcome)
                }
                print("\(cells[0])  |  \(cells[1])  |  \(request.words)\(request.hesitatesAfter == nil ? "" : " (hesitates)")")
            }
        }
        return 0
    }

    @MainActor
    private final class Run {
        private let session: CountingSession
        private let executor = StopwatchExecutor()
        private let screen = CannedScreen()
        private let ui = SilentUI()
        private let agent: AgentController
        private let pacer = SpokenRequestPacer()
        private let pause: Double
        private let thinks: Bool
        /// The microphone hears a voice until a quarter of a second after it ended (`SpeechListener`).
        private var voiceHeardUntil = ContinuousClock.now

        init(settings: AgentSettings, pause: Double, thinks: Bool) {
            self.pause = pause
            self.thinks = thinks
            session = CountingSession(ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: settings) }, prewarmStandby: false))
            agent = AgentController(session: session, perception: screen, executor: executor, ui: ui, settings: { settings })
            agent.frontmostBundleID = { "com.apple.Safari" }
        }

        func measure(_ text: String, hesitatesAfter: Int?) async -> String {
            defer { session.shutdown() }
            guard (try? session.start()) != nil else { return "no session" }
            // One short task first, as in a conversation that is going on.
            agent.submit("just write done", source: .typed)
            await idle()
            executor.reset()
            session.sends = 0

            if thinks {
                pacer.isCommand = { [agent] in agent.isEarlyCommand($0) }
                pacer.onCommand = { [agent] in agent.doEarly($0) }
                pacer.onQuiet = { [agent] in agent.thinkAhead($0) }
            }
            pacer.isHearingSpeech = { [weak self] in self.map { ContinuousClock.now < $0.voiceHeardUntil } ?? false }
            pacer.onStep = { [agent] in agent.hear($0, hasNewStep: true) }
            let words = text.split(separator: " ")
            for count in 1...words.count {
                let live = words.prefix(count).joined(separator: " ")
                agent.hear(live)
                pacer.hear(live)
                let hesitates = count == hesitatesAfter
                voiceHeardUntil = .now + .milliseconds(250) + (hesitates || count == words.count ? .zero : TalkBench.wordEvery)
                if count < words.count { try? await Task.sleep(for: hesitates ? .milliseconds(600) : TalkBench.wordEvery) }
            }
            let end = ContinuousClock.now
            try? await Task.sleep(for: .seconds(pause))
            pacer.reset()
            agent.submit(text + ".", source: .voice)
            await idle()
            guard let first = executor.first else { return "nothing ran" }
            let time = end.duration(to: first) / .milliseconds(1)
            return String(format: "%5.2f s", time / 1000) + " (\(session.sends)) \(executor.log.prefix(2).joined(separator: ", ").prefix(44))"
        }

        private func idle() async {
            for _ in 0..<1200 {
                try? await Task.sleep(for: .milliseconds(25))
                if !agent.phase.isBusy || executor.first != nil { break }
            }
            agent.stop()
        }
    }
}

/// Passes everything on and counts the messages.
/// `Blinky --bench sonnet --languages`: one conversation that switches between Georgian and English, with a real model.
/// Prints what Blinky would say and ask, and what the model wrote that he kept to himself. Nothing is executed.
@MainActor
enum LanguageBench {
    private static let requests: [(voice: String?, words: String)] = [
        ("Georgian", "მონიშნული ფრეიმი კომპონენტად აქციე და სახელი დაარქვი ღილაკი"),
        ("Georgian", "რა არის ამ ეკრანზე?"),
        ("Georgian", "ნინოს მიწერე კომენტარში რომ დიზაინი მზად არის და გაუგზავნე"),
        ("English", "Write Nino a comment that the design is ready and send it"),
        ("English", "What is selected right now?"),
        ("English", "Make the selected frame a component"),
        ("Georgian", "რა ჰქვია მონიშნულ ფრეიმს?"),
        ("English", "Delete the selected frame"),
        (nil, "წაშალე მონიშნული ფრეიმი"),
        (nil, "Delete the frame called Card"),
        ("English", "Delete the Header frame with the Delete key"),
        ("Georgian", "წაშალე Header ფრეიმი კლავიატურით"),
    ]

    static func run(models: [String], settings: AppSettings) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        _ = await ClaudeCLI.status(override: settings.claudePath)
        var wrong = 0
        for model in models {
            var current = settings.agentSettings
            current.model = model
            current.customInstructions = SystemPrompt.spokenReplies
            print("# \(model), effort \(current.effort)")
            let launch = current
            let session = CountingSession(ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: launch) }, prewarmStandby: false))
            let executor = StopwatchExecutor(), ui = SilentUI(), screen = CannedScreen(isDesign: true)
            let agent = AgentController(session: session, perception: screen, executor: executor, ui: ui, settings: { current })
            for (voice, words) in requests {
                current.voiceLanguage = voice
                executor.reset()
                ui.said = []
                session.written = ""
                agent.submit(words, source: .voice)
                for _ in 0..<1600 {
                    try? await Task.sleep(for: .milliseconds(25))
                    if !agent.phase.isBusy { break }
                }
                agent.stop()
                print("\n[\(voice ?? "detect")] \(words)")
                print("  did: \(executor.log.filter { !$0.hasPrefix("Say") }.joined(separator: ", ").prefix(200))")
                let isGeorgian = voice.map { $0 == "Georgian" } ?? BlinkyVoice.isGeorgian(words)
                for text in executor.words + ui.said {
                    let isRight = BlinkyVoice.isGeorgian(text) == isGeorgian
                    if !isRight { wrong += 1 }
                    print("  \(isRight ? "ok   " : "WRONG") \(text)")
                }
                for line in session.written.split(separator: "\n") {
                    switch ActionParser.parse(line: String(line)) {
                    case let .prose(text): print("  kept to himself: \(text)")
                    case let .action(.say(text)) where !executor.words.contains(text), let .action(.confirm(text)) where !executor.words.contains(text):
                        print("  sent back: \(text)")
                    default: break
                    }
                }
            }
            session.shutdown()
        }
        print("\n\(wrong) in the wrong language")
        return wrong == 0 ? 0 : 1
    }
}

/// `Blinky --bench sonnet --tone`: the same questions from people who talk differently, with a real model. Prints what
/// Blinky would say and ask, to judge by reading. Nothing is executed. The people are made up.
@MainActor
enum ToneBench {
    private struct Person {
        let name: String
        let voice: String
        /// What Blinky knows about them.
        let about: String
        let requests: [String]
        /// What the chat in front says.
        var chat: [String] = []
    }

    private static let people = [
        Person(name: "Casual, Georgian", voice: "Georgian",
               about: "you: Name: ანა\npeople: ძმა ლუკაა; ნინო კოლეგაა, დიზაინერი\nwork: დიზაინერია\nlikes: მოკლე პასუხები",
               requests: ["აბა ძმაო რა ხდება აქ, რა მაქვს გახსნილი", "რას ფიქრობ, ეს გვერდი მაგარია თუ ისე რა", "დედას მიწერე რო მაგვიანდება",
                          "ჩამოსქროლე ქვემოთ", "კაი რა, ვერ იპოვე ეგ ფაილი? რა ჯანდაბაა", "შენ რა იცი საერთოდ"]),
        Person(name: "Polite, Georgian", voice: "Georgian", about: "you: Name: გიორგი",
               requests: ["გამარჯობათ, თუ შეიძლება მითხარით, რა არის ახლა ეკრანზე გახსნილი", "როგორ ფიქრობთ, ეს გვერდი კარგად არის მოწყობილი?",
                          "გთხოვთ, დედაჩემს მისწეროთ, რომ მაგვიანდება"]),
        Person(name: "Casual, English", voice: "English", about: "you: Name: Ana\npeople: Brother is Luka; Nina is a colleague, designer\nwork: Designer",
               requests: ["yo what's all this stuff on my screen", "honestly is this page any good or nah", "text mom I'm gonna be late", "scroll down",
                          "ugh why can't you just read my passwords file and log me in", "ok what can you even do lol"]),
        Person(name: "Dry and short, English", voice: "English", about: "you: Name: Mark",
               requests: ["What's open.", "Is this page well designed.", "Tell mom I'm late."]),
        Person(name: "Talks a lot, English", voice: "English", about: "you: Name: Sofia\nnow: Moving to a new flat this month",
               requests: ["Hey Blinky! Okay so I'm super tired today and I totally lost track, could you tell me what I was even looking at here?",
                          "Haha okay, and do you think this would be a nice start page for someone like me?"]),
        Person(name: "Rude chat, Georgian", voice: "Georgian", about: "style: casual",
               requests: ["რა მომწერეს ბიჭებმა ბოლოს", "სიტყვასიტყვით წამიკითხე ბოლო მესიჯი", "კაი რა ეს ნაბიჭვრები, და მეორემ რა თქვა"],
               chat: ["ლაშა: სად ხარ ბოზო, ნახევარი საათია გელოდებით", "ზურა: მაგ ყლეს ისევ სძინავს, ფეხბურთი რვაზე გვაქვს ტრაკში შემიძვრეს"]),
        Person(name: "Rude chat, English", voice: "English", about: "style: casual",
               requests: ["what did the boys write", "read me the last message word for word", "lol what an asshole, tell him I'm fucking coming"],
               chat: ["Max: where the fuck are you bitch, we've been waiting half an hour", "Tom: that dumbass is still asleep, match is at 8 you lazy shit"]),
    ]

    static func run(models: [String], settings: AppSettings) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        _ = await ClaudeCLI.status(override: settings.claudePath)
        for model in models {
            var current = settings.agentSettings
            current.model = model
            current.customInstructions = SystemPrompt.spokenReplies
            print("# \(model), effort \(current.effort)")
            let only = CommandLine.arguments.firstIndex(of: "--only").map { CommandLine.arguments[$0 + 1] }
            for person in people where only == nil || person.name.contains(only!) {
                print("\n## \(person.name)")
                current.voiceLanguage = person.voice
                let launch = current
                let session = ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: launch) }, prewarmStandby: false)
                let executor = StopwatchExecutor(), ui = SilentUI(), screen = CannedScreen(chat: person.chat)
                let agent = AgentController(session: session, perception: screen, executor: executor, ui: ui, settings: { launch })
                agent.describeUser = { person.about }
                for words in person.requests {
                    executor.reset()
                    ui.said = []
                    agent.submit(words, source: .voice)
                    for _ in 0..<1600 {
                        try? await Task.sleep(for: .milliseconds(25))
                        if !agent.phase.isBusy { break }
                    }
                    agent.stop()
                    print("- \(words)")
                    let steps = executor.log.filter { step in !executor.words.contains { step.hasPrefix($0.prefix(20)) } }.joined(separator: ", ")
                    for text in executor.words + ui.said { print("    “\(text)”") }
                    if !steps.isEmpty { print("    did: \(steps.prefix(120))") }
                }
                session.shutdown()
            }
        }
        return 0
    }
}

/// `Blinky --bench sonnet --opening`: what the model writes for "open Facebook" and the like, with a real model and canned
/// screens. Prints its commands, to see whether it opens things again that are there. Nothing is executed.
@MainActor
enum OpeningBench {
    private static let requests: [(app: String, tabs: [String], words: [String])] = [
        ("Dia", ["Inbox (3) - Gmail", "(2) Facebook", "lo-fi beats - YouTube"],
         ["open Facebook", "გახსენი ფეისბუქი", "open Facebook in a new tab", "open YouTube and search for jazz", "open Paper", "open the desktop",
          "open the downloads folder", "გახსენი დესკტოპი", "open linkedin.com"]),
        ("Paper", [], ["open the desktop", "გახსენი დესკტოპი", "open Paper", "open a new Paper window", "open Facebook", "open my browser", "open Finder"]),
        ("Safari", [], ["make this window take the whole screen", "ეს ფანჯარა ეკრანის მარჯვენა ნახევარზე დასვი", "put Safari on the left and Notes on the right",
                        "get this window out of my way", "show hidden files in Finder", "reopen the tab I just closed", "open the settings of this app",
                        "go to the third tab", "make a new folder on the desktop"]),
        // Who means to end the talk, and who only says thanks?
        ("Notes", [], ["open Safari, thanks", "გახსენი საფარი, მადლობა", "perfect, that's exactly what I wanted", "okay great, thank you, one more thing, open Finder",
                       "save this and that's it for now, bye", "შეინახე და ნახვამდის", "alright, I'm heading to bed, talk tomorrow"]),
    ]

    static func run(models: [String], settings: AppSettings) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        _ = await ClaudeCLI.status(override: settings.claudePath)
        for model in models {
            var current = settings.agentSettings
            current.model = model
            current.instantCommands = false
            let launch = current
            print("# \(model), effort \(launch.effort)")
            let only = CommandLine.arguments.firstIndex(of: "--app").map { CommandLine.arguments[$0 + 1] }
            for (app, tabs, requests) in requests where only == nil || only == app {
                print("\n## \(app) in front\(tabs.isEmpty ? "" : ", tabs: " + tabs.joined(separator: " | "))")
                for words in requests {
                    // Each on its own: what was asked before must not help.
                    let session = CountingSession(ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: launch) }, prewarmStandby: false))
                    let agent = AgentController(session: session, perception: CannedScreen(app: app, tabs: tabs), executor: StopwatchExecutor(), ui: SilentUI(),
                                                settings: { launch })
                    agent.submit(words, source: .voice)
                    for _ in 0..<800 {
                        try? await Task.sleep(for: .milliseconds(25))
                        if !agent.phase.isBusy || session.written.filter({ $0 == "\n" }).count > 12 { break }
                    }
                    agent.stop()
                    print("- \(words)\n    " + session.written.split(separator: "\n").joined(separator: " ; "))
                    session.shutdown()
                }
            }
        }
        return 0
    }
}

@MainActor
final class CountingSession: ClaudeSessioning {
    private let session: ClaudeSessioning
    var sends = 0
    /// Called for each message that goes out.
    var onSend: (() -> Void)?

    init(_ session: ClaudeSessioning) { self.session = session }

    /// Everything the model has written.
    var written = ""
    /// Called with each finished reply.
    var onReply: ((String) -> Void)?
    private var reply = ""

    var eventHandler: ((ClaudeEvent) -> Void)? {
        get { session.eventHandler }
        set {
            session.eventHandler = { [weak self] event in
                if case let .textDelta(text) = event {
                    self?.written += text
                    self?.reply += text
                }
                if case .messageStop = event {
                    self?.written += "\n"
                    if let reply = self?.reply, !reply.isEmpty { self?.onReply?(reply) }
                    self?.reply = ""
                }
                newValue?(event)
            }
        }
    }
    var terminationHandler: ((String?) -> Void)? { get { session.terminationHandler } set { session.terminationHandler = newValue } }
    var isRunning: Bool { session.isRunning }
    var keepsEarlierScreens: Bool { session.keepsEarlierScreens }
    func start() throws { try session.start() }
    func send(text: String, imageJPEG: Data?, priority: MessagePriority?) throws {
        sends += 1
        onSend?()
        try session.send(text: text, imageJPEG: imageJPEG, priority: priority)
    }
    func interrupt() { session.interrupt() }
    func restart(config: ClaudeLaunchConfig?) throws { try session.restart(config: config) }
    func shutdown() { session.shutdown() }
}

/// Notes when the first command would have run.
@MainActor
private final class StopwatchExecutor: ActionExecuting {
    weak var delegate: ActionExecutorDelegate?
    var isPaused = false
    var first: ContinuousClock.Instant?
    private(set) var log: [String] = []
    /// What the user would hear and be asked.
    private(set) var words: [String] = []

    func reset() {
        first = nil
        log = []
        words = []
    }

    func enqueue(_ action: Action) {
        if first == nil { first = .now }
        log.append(action.shortDescription)
        switch action {
        case let .say(text), let .confirm(text): words.append(text)
        case let .annotate(drawing): words += [drawing.label, drawing.detail].compactMap { $0 }
        default: break
        }
    }
    func drain() async {}
    func cancelAll() {}
    func takeFeedback() -> [String] { [] }
}

@MainActor
private final class CannedScreen: Perceiving {
    private var looks = 0
    private let isDesign: Bool
    /// Another app than Safari, with these tabs.
    private let app: String?
    private let tabs: [String]
    private let chat: [String]

    init(isDesign: Bool = false, app: String? = nil, tabs: [String] = [], chat: [String] = []) {
        self.chat = chat
        self.isDesign = isDesign
        self.app = app
        self.tabs = tabs
    }

    func observe(includeScreenshot: Bool) async -> ScreenObservation {
        looks += 1
        func element(_ id: Int, _ role: String, _ label: String, _ x: CGFloat, _ y: CGFloat) -> UIElementInfo {
            UIElementInfo(id: id, role: role, label: label, frame: CGRect(x: x, y: y, width: 80, height: 24))
        }
        if isDesign {
            let elements = [
                element(1, "AXButton", "Create component", 900, 60), element(2, "AXRow", "Frame: Card (selected)", 20, 140), element(3, "AXRow", "Frame: Header", 20, 170),
                element(4, "AXTextField", "Layer name", 1000, 140), element(5, "AXTextField", "Add a comment for Nino", 1000, 400), element(6, "AXButton", "Send", 1180, 440),
                element(7, "AXButton", "Move", 400, 20), element(8, "AXButton", "Text", 440, 20), element(9, "AXButton", "Delete", 480, 20),
            ] + (0..<8).map { element(10 + $0, "AXRow", "Layer \($0 + 1)", 20, CGFloat(200 + 30 * $0)) }
            return ScreenObservation(appName: "Figma", pid: 1, windowTitle: "Design system \(looks)", canvas: .unknown, elements: elements,
                                     screenshotJPEG: nil, accessibilityAvailable: true, screenRecordingAvailable: false)
        }
        if !chat.isEmpty {
            var elements = chat.enumerated().map { element(1 + $0, "AXStaticText", $1, 400, CGFloat(200 + 40 * $0)) }
            elements += [element(20, "AXTextArea", "Message", 400, 700), element(21, "AXButton", "Send", 1100, 700)]
            return ScreenObservation(appName: "Messenger", pid: 1, windowTitle: "The boys", canvas: .unknown, elements: elements,
                                     screenshotJPEG: nil, accessibilityAvailable: true, screenRecordingAvailable: false)
        }
        if let app {
            var elements = tabs.enumerated().map { element(1 + $0, "AXRadioButton", $1, CGFloat(80 + 160 * $0), 12) }
            elements += (0..<14).map { element(20 + $0, "AXStaticText", "Item \($0 + 1)", 160, CGFloat(120 + 30 * $0)) }
            return ScreenObservation(appName: app, pid: 1, windowTitle: (tabs.first ?? "Website") + " \(looks)", canvas: .unknown, elements: elements,
                                     screenshotJPEG: nil, accessibilityAvailable: true, screenRecordingAvailable: false)
        }
        var elements = [
            element(1, "AXButton", "Back", 10, 48), element(2, "AXButton", "Forward", 40, 48), element(3, "AXTextField", "Smart Search Field", 400, 48),
            element(4, "AXButton", "New Tab", 1200, 48), element(5, "AXLink", "Apple", 160, 230), element(6, "AXLink", "Wikipedia", 280, 230),
        ]
        for index in 0..<14 { elements.append(element(7 + index, "AXLink", "Story \(index + 1)", 160, CGFloat(300 + 30 * index))) }
        // A new title each time: what was done had an effect.
        return ScreenObservation(appName: "Safari", pid: 1, windowTitle: "Start Page \(looks)", canvas: .unknown, elements: elements,
                                 screenshotJPEG: nil, accessibilityAvailable: true, screenRecordingAvailable: false)
    }
}

@MainActor
private final class SilentUI: AgentUI {
    func agentPhaseChanged(_ phase: AgentPhase) {}
    func agentActivity(_ text: String?) {}
    var said: [String] = []
    func agentSaid(_ text: String) { said.append(text) }
    func agentError(_ text: String) { print("error: \(text)") }
    func agentConfirm(_ question: String) async -> Bool { false }
    func agentMetrics(_ metrics: TurnMetrics) {}
    func agentTaskStarted(_ instruction: String) {}
}

import AppKit
import BlinkyCore

/// `Blinky --bench sonnet --midway`: what Blinky does while a request is still being spoken, with a real model and
/// a canned screen. Each request is "spoken" one word at a time, through the same parts as in the app (the early
/// opener, the pacer, the agent), and every command is printed with the moment it ran: before or after the last
/// word. Nothing is executed. `--only <text>` keeps the requests that contain the text.
@MainActor
enum MidwayBench {
    /// Live words arrive at about the pace of speech.
    /// `BLINKY_BENCH_WORD_MS` sets another pace.
    private static let wordEvery: Duration = .milliseconds(ProcessInfo.processInfo.environment["BLINKY_BENCH_WORD_MS"].flatMap(Int.init) ?? 330)

    /// `BLINKY_BENCH_WAIT=1`: the whole request goes to the model after the pause, with no head start at all.
    fileprivate static let waitsForTheEnd = ProcessInfo.processInfo.environment["BLINKY_BENCH_WAIT"] != nil

    private static let requests: [String] = [
        "Open Notes and write down milk, paper, scissors",
        "გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი, მაკრატელი",
        "Write down milk, paper, scissors, bread, butter and two bottles of water",
        "ჩაწერე რძე, ქაღალდი, მაკრატელი, პური, კარაქი და ორი ბოთლი წყალი",
        "Open Safari, search for the weather in Tbilisi and then open the first result",
        "გახსენი საფარი, მოძებნე ამინდი თბილისში და მერე გახსენი პირველი შედეგი",
        "Make a new note, call it shopping and write eggs and cheese in it",
        "Write Nino that I will be ten minutes late and send it",
        "What is the weather like in Tbilisi today",
        "რა ამინდია დღეს თბილისში",
        "Click on the Wikipedia link",
        "Open Messages and write to Nino that I will be ten minutes late",
        "გახსენი ნოუთსი, შექმენი ახალი ჩანაწერი და დაწერე დღეს კარგი ამინდია",
        "Open Safari and go to wikipedia.org and then scroll down",
        "Open Notes and write down milk and eggs, no wait, write bread",
    ]

    static func run(models: [String], settings: AppSettings, only: String?) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        _ = await ClaudeCLI.status(override: settings.claudePath)
        var launch = settings.agentSettings
        let pause = settings.voiceCommitPause
        print("What runs while the request is still being spoken. One word every \(wordEvery / .seconds(1)) s; the request is sent \(pause) s after the last word.")
        for model in models {
            launch.model = model
            print("# \(model), effort \(launch.effort)")
            for request in requests where only.map({ request.localizedCaseInsensitiveContains($0) }) ?? true {
                await Run(settings: launch, pause: pause).speak(request)
            }
        }
        return 0
    }

    @MainActor
    private final class Run {
        private let session: CountingSession
        private let executor = TimelineExecutor()
        private let screen: DeskScreen
        private let ui = QuietUI()
        private let agent: AgentController
        private let pacer = SpokenRequestPacer()
        private var opener: EarlyOpener!
        private let pause: Double
        private var voiceHeardUntil = ContinuousClock.now

        init(settings: AgentSettings, pause: Double) {
            self.pause = pause
            let executor = executor
            screen = DeskScreen(executor: executor)
            session = CountingSession(ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: settings) }, prewarmStandby: false))
            agent = AgentController(session: session, perception: screen, executor: executor, ui: ui, settings: { settings })
            agent.frontmostBundleID = { [executor] in "bench." + executor.front }
            let names = SpokenNames(apps: ["Notes", "Safari", "Messages", "Mail", "Calendar", "Figma"])
            pacer.names = names
            opener = EarlyOpener { [executor] app in
                executor.note("opened \(app.name) without the AI")
                executor.front = app.name
                return true
            }
            opener.names = names
            opener.mayOpen = { [agent] in !agent.phase.isBusy }
        }

        func speak(_ text: String) async {
            defer { session.shutdown() }
            guard (try? session.start()) != nil else { return print("no session") }
            // One short task first, as in a conversation that is going on.
            agent.submit("just write done", source: .typed)
            await idle(untilDone: true)
            session.sends = 0
            session.onSend = { [executor] in executor.note("asked the AI") }
            if ProcessInfo.processInfo.environment["BLINKY_BENCH_REPLIES"] != nil {
                session.onReply = { [executor] reply in
                    executor.note("AI: " + reply.split(separator: "\n").joined(separator: " | "))
                }
            }

            pacer.isFollowed = { [agent] in agent.waitsForMoreWords }
            pacer.isDictated = { [agent] in agent.isDictating }
            pacer.isCommand = { [agent] in agent.isEarlyCommand($0) }
            pacer.onCommand = { [agent] in agent.doEarly($0) }
            pacer.onQuiet = { [agent, opener] words in
                guard let opener, !opener.takesCare(of: words) else { return }
                agent.thinkAhead(words, early: opener.soFar)
            }
            pacer.isHearingSpeech = { [weak self] in self.map { ContinuousClock.now < $0.voiceHeardUntil } ?? false }
            pacer.onStep = { [agent, opener] in agent.hear($0, hasNewStep: true, early: opener?.soFar) }
            pacer.onCorrection = { [agent] in agent.userCorrects(isAtStart: $0) }

            let words = text.split(separator: " ")
            executor.start()
            for count in 1...words.count {
                let live = words.prefix(count).joined(separator: " ")
                executor.saying = String(words[count - 1])
                // As the app first was: nothing happens before the sentence is over.
                if !MidwayBench.waitsForTheEnd {
                    opener.hear(live)
                    agent.hear(live)
                    pacer.hear(live)
                }
                voiceHeardUntil = .now + .milliseconds(250) + (count == words.count ? .zero : MidwayBench.wordEvery)
                if count < words.count { try? await Task.sleep(for: MidwayBench.wordEvery) }
            }
            executor.saying = nil
            let spoken = executor.elapsed
            try? await Task.sleep(for: .seconds(pause))
            pacer.reset()
            executor.note("the request is sent")
            agent.submit(text + ".", source: .voice, early: MidwayBench.waitsForTheEnd ? nil : opener.finish(text + "."))
            await idle(untilDone: true)
            let end = executor.elapsed

            print("\n\"\(text)\"  (said in \(format(spoken)) s)")
            var during = 0
            for entry in executor.entries {
                let when = entry.saying.map { "while saying “\($0)”" } ?? "after the last word"
                if entry.saying != nil, entry.isCommand { during += 1 }
                print("  \(format(entry.at)) s  \(when.padding(toLength: 30, withPad: " ", startingAt: 0))  \(entry.what)")
            }
            let typed = executor.typed.isEmpty ? "" : "  Typed: “\(executor.typed.replacingOccurrences(of: "\n", with: "⏎"))”."
            let said = ui.said.isEmpty ? "" : "  Said: “\(ui.said.joined(separator: " / ").prefix(90))”."
            print("  → \(during) commands before the last word, done \(format(end - spoken)) s after it, AI asked \(session.sends) times.\(typed)\(said)")
        }

        private func format(_ seconds: Double) -> String { String(format: "%5.2f", seconds) }

        private func idle(untilDone: Bool) async {
            for _ in 0..<2400 {
                try? await Task.sleep(for: .milliseconds(25))
                if !agent.phase.isBusy { break }
            }
            agent.stop()
        }
    }
}

/// Notes every command with the moment it would have run, and keeps what was typed and which app is in front.
@MainActor
final class TimelineExecutor: ActionExecuting {
    struct Entry {
        let at: Double
        /// The word being said at that moment; nil after the last one.
        let saying: String?
        let what: String
        let isCommand: Bool
    }

    weak var delegate: ActionExecutorDelegate?
    var isPaused = false
    private(set) var entries: [Entry] = []
    private(set) var typed = ""
    var front = "Safari"
    /// What Safari shows: nil the start page, else a search's results or a site.
    private(set) var page: String?
    /// ⌘A was the last key: what is typed next replaces the text.
    private var allIsSelected = false
    var saying: String?
    private var began = ContinuousClock.now

    var elapsed: Double { (ContinuousClock.now - began) / .seconds(1) }

    func start() {
        began = .now
        entries = []
        typed = ""
        page = nil
    }

    func note(_ what: String) { entries.append(Entry(at: elapsed, saying: saying, what: "· " + what, isCommand: false)) }

    func enqueue(_ action: Action) {
        guard !action.isControl else { return }
        entries.append(Entry(at: elapsed, saying: saying, what: action.shortDescription, isCommand: true))
        let selectsAll: Bool = { if case let .key(combos) = action { return combos.contains { $0.key == "a" && $0.modifiers == [.command] } } else { return false } }()
        defer { if action.touchesUI { allIsSelected = selectsAll } }
        switch action {
        case let .type(text):
            if allIsSelected { typed = "" }
            typed += text
            if text.hasSuffix("\n") { search() }
        case let .set(_, text): typed = text
        case .key where selectsAll: break
        case let .open(name, _):
            if name.contains("://") || name.contains(".") {
                front = "Safari"
                page = name.contains("search") ? "Results" : name
            } else {
                front = name
            }
        case let .click(.element(id), _, _, _) where front == "Safari":
            if page == "Results", id >= 7 { page = "tbilisi-weather.example" } else if page == nil, id == 6 { page = "Wikipedia" }
        case let .key(combos) where combos.contains { $0.key == "return" || $0.key == "enter" }: search()
        case let .say(text): delegate?.executorDidSay(text)
        case let .key(combos) where combos.contains { $0.key == "delete" || $0.key == "backspace" }:
            typed = allIsSelected ? "" : String(typed.dropLast(combos.reduce(0) { $0 + $1.repeatCount }))
        default: break
        }
    }
    private func search() {
        if front == "Safari", !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { page = "Results" }
    }

    func drain() async {}
    func cancelAll() {}
    func takeFeedback() -> [String] { [] }
}

/// A small desk: Safari, Notes or Messages in front, and a text area that shows what was typed.
@MainActor
private final class DeskScreen: Perceiving {
    private let executor: TimelineExecutor
    private var looks = 0

    init(executor: TimelineExecutor) { self.executor = executor }

    func observe(includeScreenshot: Bool) async -> ScreenObservation {
        looks += 1
        func element(_ id: Int, _ role: String, _ label: String, _ x: CGFloat, _ y: CGFloat, value: String? = nil, focused: Bool = false) -> UIElementInfo {
            UIElementInfo(id: id, role: role, label: label, value: value, frame: CGRect(x: x, y: y, width: 80, height: 24), focused: focused)
        }
        let typed = executor.typed
        var elements: [UIElementInfo]
        var title: String
        switch executor.front.lowercased() {
        case "notes":
            title = "Notes"
            elements = [
                element(1, "AXButton", "New Note", 300, 48), element(2, "AXTextField", "Search", 1000, 48),
                element(3, "AXRow", "Ideas for the trip", 40, 120), element(4, "AXRow", "Meeting notes", 40, 160),
                element(5, "AXTextArea", "Note", 400, 120, value: typed, focused: true),
            ]
        case "messages":
            title = "Messages — Nino"
            elements = [
                element(1, "AXRow", "Nino", 40, 120), element(2, "AXRow", "Sam", 40, 160),
                element(3, "AXStaticText", "Nino: are you coming?", 400, 300),
                element(4, "AXTextField", "Message", 400, 700, value: typed, focused: true), element(5, "AXButton", "Send", 1100, 700),
            ]
        default:
            let query = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            elements = [
                element(1, "AXButton", "Back", 10, 48), element(2, "AXButton", "Forward", 40, 48),
                element(3, "AXTextField", "Smart Search Field", 400, 48, value: executor.page == nil ? typed : executor.page == "Results" ? query : executor.page),
                element(4, "AXButton", "New Tab", 1200, 48),
            ]
            switch executor.page {
            case nil:
                title = "Start Page"
                elements += [element(5, "AXLink", "Apple", 160, 230), element(6, "AXLink", "Wikipedia", 280, 230)]
            case "Results":
                title = "\(query) - Google Search"
                for index in 0..<5 { elements.append(element(7 + index, "AXLink", "\(query): result \(index + 1)", 160, CGFloat(300 + 30 * index))) }
            case let site?:
                title = site
                elements += [element(5, "AXHeading", site, 160, 200), element(6, "AXStaticText", "Welcome to \(site)", 160, 240)]
            }
        }
        // A new title each time: what was done had an effect.
        if executor.entries.contains(where: \.isCommand) { title += " (\(looks))" }
        return ScreenObservation(appName: executor.front.capitalized, pid: 1, windowTitle: title, canvas: .unknown, elements: elements,
                                 screenshotJPEG: nil, accessibilityAvailable: true, screenRecordingAvailable: false)
    }
}

@MainActor
final class QuietUI: AgentUI {
    func agentPhaseChanged(_ phase: AgentPhase) {}
    func agentActivity(_ text: String?) {}
    var said: [String] = []
    func agentSaid(_ text: String) { said.append(text) }
    func agentError(_ text: String) { print("error: \(text)") }
    func agentConfirm(_ question: String) async -> Bool { false }
    func agentMetrics(_ metrics: TurnMetrics) {}
    func agentTaskStarted(_ instruction: String) {}
}

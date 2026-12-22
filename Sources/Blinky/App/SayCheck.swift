import AppKit
import BlinkyCore

/// `Blinky --say "<request>"`: the request is "spoken" one word at a time (`BLINKY_BENCH_WORD_MS` apart, 400 by
/// default) to the real screen, through the same parts as in the app: the early opener, the pacer, the agent, the
/// real perception and the real actions. Only the microphone and the speech engine are left out. It opens apps,
/// clicks and types for real, and prints when each thing happened. Moving the mouse or typing stops it.
@MainActor
enum SayCheck {
    private static let wordEvery: Duration = .milliseconds(ProcessInfo.processInfo.environment["BLINKY_BENCH_WORD_MS"].flatMap(Int.init) ?? 400)

    static func run(arguments: [String], settings: AppSettings, perception: PerceptionEngine, executor: ActionExecuting,
                    permissions: PermissionsProviding, launcher: AppLauncher) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard let text = DebugOptions.value(after: "--say", in: arguments)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            print("usage: Blinky --say \"<request>\"")
            return 2
        }
        for kind in [PermissionKind.accessibility, .screenRecording] where permissions.state(kind) != .granted {
            print("warning: \(kind.displayName) isn't granted to this process; actions or screenshots may fail.")
        }
        _ = await ClaudeCLI.status(override: settings.claudePath)
        let frozen = settings.agentSettings
        guard ClaudeCLI.makeLaunchConfig(settings: frozen) != nil else {
            print("error: Claude Code CLI not found.")
            return 2
        }
        let session = CountingSession(ClaudeSession(configProvider: { ClaudeCLI.makeLaunchConfig(settings: frozen) }, prewarmStandby: false))
        defer { session.shutdown() }
        guard (try? session.start()) != nil else {
            print("error: no session")
            return 1
        }

        let ui = QuietUI()
        let proxy = PrintingExecutorProxy(inner: executor)
        let agent = AgentController(session: session, perception: perception, executor: proxy, ui: ui, settings: { frozen })
        agent.frontmostBundleID = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

        var began = ContinuousClock.now
        var saying: String?
        var isRecording = false
        var lines: [String] = []
        var beforeLastWord = 0
        func note(_ what: String, isCommand: Bool = false) {
            guard isRecording else { return }
            if isCommand, saying != nil { beforeLastWord += 1 }
            let when = (saying.map { "while saying “\($0)”" } ?? "after the last word").padding(toLength: 30, withPad: " ", startingAt: 0)
            lines.append(String(format: "  %5.2f s  ", (ContinuousClock.now - began) / .seconds(1)) + when + "  " + what)
        }
        Trace.sink = { note("· " + $0) }
        if ProcessInfo.processInfo.environment["BLINKY_BENCH_REPLIES"] != nil {
            session.onReply = { note("· AI wrote: " + $0.split(separator: "\n").joined(separator: " | ")) }
        }
        proxy.note = { note($0, isCommand: true) }

        // This run clicks and types into other apps: the user's own input stops it.
        let activity = UserActivityMonitor()
        var stoppedByUser = false
        activity.onUserTakeover = {
            guard isRecording, agent.phase.isBusy || saying != nil, !stoppedByUser else { return false }
            stoppedByUser = true
            agent.stop()
            return false
        }
        agent.onPhaseChange = { activity.agentActive = $0.isBusy }
        activity.start()
        defer { activity.stop() }

        func idle() async {
            for _ in 0..<2400 {
                try? await Task.sleep(for: .milliseconds(25))
                if !agent.phase.isBusy { break }
            }
        }
        // One short task first, as in a conversation that is going on.
        agent.submit("just write done", source: .typed)
        await idle()

        let names = SpokenNames(apps: await launcher.appNames())
        let pacer = SpokenRequestPacer()
        pacer.names = names
        let opener = EarlyOpener { app in
            let opened = await launcher.openEarly(app)
            note(opened ? "· opened an app without the AI" : "· could not open an app without the AI")
            return opened
        }
        opener.names = names
        opener.mayOpen = { settings.opensWhileTalking && !agent.phase.isBusy }
        agent.earlyDictation = { words in
            guard settings.worksWhileTalking, let start = SpokenDictation.start(in: words, names: names),
                  let app = TextFocus.app(named: start.app.target) else { return nil }
            return (start.lead, app)
        }
        var voiceHeardUntil = ContinuousClock.now
        pacer.isFollowed = { agent.waitsForMoreWords }
        pacer.isDictated = { agent.isDictating }
        pacer.isCommand = { agent.isEarlyCommand($0) }
        pacer.onCommand = { agent.doEarly($0) }
        pacer.isHearingSpeech = { ContinuousClock.now < voiceHeardUntil }
        pacer.onQuiet = { words in
            guard settings.thinksAhead, !(settings.opensWhileTalking && opener.takesCare(of: words)) else { return }
            note("· you went quiet")
            agent.thinkAhead(words, early: opener.soFar)
        }
        pacer.onStep = { words in
            guard settings.worksWhileTalking else { return }
            note("· something to start on (\(Trace.wordCount(words)) words)")
            agent.hear(words, hasNewStep: true, early: opener.soFar)
        }
        pacer.onCorrection = { agent.userCorrects(isAtStart: $0) }

        let words = text.split(separator: " ")
        began = .now
        isRecording = true
        for count in 1...words.count where !stoppedByUser {
            let live = words.prefix(count).joined(separator: " ")
            saying = String(words[count - 1])
            opener.hear(live)
            agent.hear(live)
            pacer.hear(live)
            voiceHeardUntil = .now + .milliseconds(250) + (count == words.count ? .zero : wordEvery)
            if count < words.count { try? await Task.sleep(for: wordEvery) }
        }
        saying = nil
        let spoken = (ContinuousClock.now - began) / .seconds(1)
        if !stoppedByUser {
            try? await Task.sleep(for: .seconds(settings.voiceCommitPause))
            pacer.reset()
            note("· the sentence is over")
            agent.submit(text + ".", source: .voice, early: opener.finish(text + "."))
            await idle()
        }
        let end = (ContinuousClock.now - began) / .seconds(1)
        isRecording = false
        if agent.phase.isBusy { agent.stop() }

        print("\"\(text)\"  (said in \(String(format: "%.2f", spoken)) s)")
        lines.forEach { print($0) }
        // What the text field in focus holds now: the real result.
        let screen = await perception.observe(includeScreenshot: false)
        let field = screen.elements.first { $0.focused && $0.value != nil }?.value
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        print("  → \(beforeLastWord) actions before the last word, done \(String(format: "%.2f", end - spoken)) s after it."
              + "  In front: \(front). Text in focus: \(field.map { "“\($0.suffix(120).replacingOccurrences(of: "\n", with: "⏎"))”" } ?? "none")."
              + (ui.said.isEmpty ? "" : "  Said: “\(ui.said.joined(separator: " / ").prefix(120))”.")
              + (stoppedByUser ? "  STOPPED: mouse or keyboard input." : ""))
        return stoppedByUser ? 5 : 0
    }
}

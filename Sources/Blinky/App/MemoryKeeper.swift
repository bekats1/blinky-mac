import AppKit
import Combine
import BlinkyCore
import os

/// Keeps what Blinky knows about the user: the file, the quiet learning, and which apps they use.
///
/// The file stays on this Mac. What he is sure of goes to the AI model with a new conversation, like "About you".
@MainActor
final class MemoryKeeper: ObservableObject {
    @Published private(set) var memory = UserMemory() { didSet { if memory != oldValue { save() } } }

    private let settings: AppSettings
    private let file: URL?
    /// One question to the model Blinky thinks with; nil when it can't be asked now.
    private let ask: (_ system: String, _ text: String) async -> String?
    /// Learning waits while he works.
    var isBusy: () -> Bool = { false }

    private var heard: [MemoryLesson.Heard] = []
    /// They asked to forget something: those words must not teach it again.
    private var ignoresThisTask = false
    /// Waiting for a quiet moment. A new request starts the wait again, but never stops a lesson under way.
    private var timer: Task<Void, Never>?
    private var lesson: Task<Void, Never>?
    private var lastLesson = Date.distantPast
    private var front: (name: String, since: Date)?
    private var cancellables: Set<AnyCancellable> = []
    private static let log = Logger(subsystem: "app.blinky", category: "memory")

    /// How long after the last request he thinks about what was said, and how often at most.
    var quiet: Duration = .seconds(90)
    var pause: TimeInterval = 10 * 60

    init(settings: AppSettings, file: URL?, ask: @escaping (_ system: String, _ text: String) async -> String?) {
        (self.settings, self.file, self.ask) = (settings, file, ask)
        load()
    }

    static var defaultFile: URL? {
        AppIdentity.supportURL("AboutYou.json")
    }

    // MARK: The file

    private func load() {
        guard let file else { return }
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            memory = try JSONDecoder().decode(UserMemory.self, from: data)
            memory.tidyUp(now: Date())
            memory.useNewName()
        } catch {
            // Never write over something that can't be read.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            Self.log.error("The memory file can't be read; set aside")
        }
    }

    private func save() {
        guard let file else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(memory).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            Self.log.error("Couldn't save the memory: \(error.localizedDescription, privacy: .private)")
        }
    }

    // MARK: Knowing

    /// For the model. The default browser is asked for, not remembered.
    var profile: String {
        let browser = URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
        return memory.profile(now: Date(), defaultBrowser: memory.isEmpty ? nil : browser)
    }

    /// The name of the Mac's account is a good start.
    func learnName(_ name: String = NSFullUserName()) {
        guard settings.learnsAboutUser, memory.facts.isEmpty, name.split(separator: " ").count > 1 else { return }
        memory.add("Name: \(name)", kind: .you, now: Date())
    }

    func knows(_ text: String) -> Bool { memory.find(text)?.text.lowercased() == text.lowercased() }
    func add(_ text: String, kind: UserMemory.Kind) -> UserMemory.Fact? { memory.add(text, kind: kind, isTold: true, now: Date()) }
    func change(_ id: UUID, to text: String) { memory.change(id, to: text, isTold: true, now: Date()) }
    func restore(_ fact: UserMemory.Fact) { memory.restore(fact) }
    func restore(_ old: UserMemory) { memory = old }
    func removeApp(_ name: String) { memory.removeApp(name) }

    func confirm(_ id: UUID) { memory.sawAgain(id, now: Date()) }

    /// `inTask`: they asked him to, so the words of that request don't count either.
    func forget(_ id: UUID, inTask: Bool = false) {
        stopThinking(inTask: inTask)
        memory.remove(id)
    }

    func forgetEverything(inTask: Bool = false) {
        stopThinking(inTask: inTask)
        memory = UserMemory()
        front = nil
    }

    private func stopThinking(inTask: Bool) {
        ignoresThisTask = inTask
        heard = []
        timer?.cancel()
        lesson?.cancel()
    }

    // MARK: Learning

    /// A task is over: these were the user's words.
    func taskEnded(_ requests: [String]) {
        defer { ignoresThisTask = false }
        guard settings.learnsAboutUser, !ignoresThisTask else { return }
        heard += requests.map { MemoryLesson.Heard(at: Date(), words: $0) }
        heard = heard.suffix(60)
        schedule()
    }

    private func schedule() {
        guard !heard.isEmpty else { return }
        timer?.cancel()
        let wait = max(0, pause - Date().timeIntervalSince(lastLesson))
        timer = Task { [weak self, quiet] in
            try? await Task.sleep(for: max(quiet, .seconds(wait)))
            while !Task.isCancelled, self?.isBusy() == true { try? await Task.sleep(for: .seconds(20)) }
            guard !Task.isCancelled, let self else { return }
            lesson = Task { await self.learn() }
        }
    }

    func learn() async {
        guard settings.learnsAboutUser else { return heard = [] }
        let words = heard
        // "Stop" and "yes" teach nothing.
        guard words.reduce(0, { $0 + $1.words.split(separator: " ").count }) >= 4 else { return }
        heard = []
        lastLesson = Date()
        let lesson = MemoryLesson(words, memory: memory, instructions: settings.customInstructions, now: Date())
        guard let answer = await ask(MemoryLesson.instructions, lesson.message) else {
            // Tried again after the next request, unless they asked to forget.
            if !Task.isCancelled { heard = (words + heard).suffix(60) }
            Self.log.info("Nothing learned: the model didn't answer")
            return
        }
        // They may have turned it off or asked to forget something meanwhile.
        guard !Task.isCancelled, settings.learnsAboutUser else { return }
        let before = memory.facts.count
        let changed = lesson.apply(answer, to: &memory, now: Date())
        memory.tidyUp(now: Date())
        Self.log.info("Learned from \(words.count) requests: \(changed ? "changed" : "nothing new", privacy: .public), \(before) to \(self.memory.facts.count) facts")
    }

    // MARK: Apps

    /// Which app is in front, and for how long. Only names and minutes: no windows, pages or files.
    func watchApps() {
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.cameToFront(app?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : app?.localizedName) }
            }
            .store(in: &cancellables)
        // What was said to one company's model isn't given to another's.
        settings.$model.map { ModelChoice.apiPreset(for: $0) }.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.heard = [] }
            .store(in: &cancellables)
        settings.$learnsAboutUser.removeDuplicates().dropFirst()
            .sink { [weak self] isOn in
                guard !isOn else { return }
                self?.heard = []
                self?.timer?.cancel()
                self?.lesson?.cancel()
                self?.front = nil
            }
            .store(in: &cancellables)
    }

    func cameToFront(_ name: String?, now: Date = Date()) {
        defer { front = settings.learnsAboutUser ? name.map { ($0, now) } : nil }
        guard settings.learnsAboutUser, let front else { return }
        // Half an hour at most: they may have walked away.
        let minutes = min(now.timeIntervalSince(front.since) / 60, 30)
        if minutes >= 0.5 { memory.used(front.name, minutes: minutes, now: now) }
    }
}

/// Asks a model one thing, in a session of its own that is over afterwards.
@MainActor
enum OneQuestion {
    static func ask(_ session: ClaudeSessioning, _ text: String, timeout: Duration = .seconds(90)) async -> String? {
        var reply = "", whole = ""
        defer {
            session.eventHandler = nil
            session.terminationHandler = nil
            session.shutdown()
        }
        let (results, end) = AsyncStream.makeStream(of: Bool.self)
        session.eventHandler = { event in
            switch event {
            case let .textDelta(text): reply += text
            case let .assistant(text, synthetic) where !synthetic: whole += text
            case let .result(result): end.yield(!result.isError); end.finish()
            default: break
            }
        }
        session.terminationHandler = { _ in end.finish() }
        let timer = Task { try? await Task.sleep(for: timeout); end.finish() }
        defer { timer.cancel() }
        do { try session.send(text: text, imageJPEG: nil, priority: nil) } catch { return nil }
        for await isGood in results { return isGood ? (reply.isEmpty ? whole : reply) : nil }
        return nil
    }
}

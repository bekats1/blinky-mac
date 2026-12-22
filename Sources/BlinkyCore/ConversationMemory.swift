import Foundation

/// What the user asked for, what Blinky did and said, and how each task ended.
///
/// The model's own conversation starts afresh now and then (it got long or old, or the model was changed). This
/// carries over what matters, so "continue" still means something. It is kept in memory only, never on disk.
struct ConversationMemory {
    enum Ending: Equatable {
        case finished
        /// The model stopped because the user has to do something first; the text is what is left.
        case waiting(String)
        case stopped
        case declined(String)
        case stepLimit
        case failed(String)

        var isFinished: Bool { self == .finished }

        var text: String {
            func clean(_ text: String) -> String { ObservationFormatter.clean(text, max: 300) }
            switch self {
            case .finished: return "finished"
            case let .waiting(left): return "NOT FINISHED, left to do: \(clean(left))"
            case .stopped: return "NOT FINISHED: the user stopped you"
            case let .declined(question): return "NOT FINISHED: the user said no to “\(clean(question))”"
            case .stepLimit: return "NOT FINISHED: you reached the step limit"
            case let .failed(reason): return "NOT FINISHED: \(clean(reason))"
            }
        }
    }

    struct Entry {
        let startedAt: Date
        var requests: [String]
        var did: [String] = []
        var didNotKept = 0
        var said: [String] = []
        var ending: Ending?
        /// The model's current conversation has it.
        var isKnown = false
    }

    private(set) var entries: [Entry] = []
    /// Who the entries were shared with. Another company doesn't get to read them.
    private var provider: String?

    static let maxEntries = 12
    static let maxAge: TimeInterval = 24 * 60 * 60
    static let maxSteps = 30
    /// Of everything the model is told.
    static let maxCharacters = 6_000

    private var isOpen: Bool { entries.last.map { $0.ending == nil } ?? false }
    /// Nothing has been done or said in the open task so far.
    var hasNothingToShow: Bool { entries.last.map { $0.did.isEmpty && $0.said.isEmpty } ?? true }
    /// How the latest task ended, nil if there was none.
    var lastEnding: Ending? { entries.last?.ending }

    // MARK: Taking notes

    /// A new task. The same one again (an instant command that the model has to do after all) goes on.
    mutating func begin(_ request: String, provider: String, now: Date) {
        if self.provider != provider { entries = [] }
        self.provider = provider
        if isOpen {
            if entries[entries.count - 1].requests == [request] { return }
            end(.stopped)
        }
        entries.removeAll { now.timeIntervalSince($0.startedAt) > Self.maxAge }
        entries.append(Entry(startedAt: now, requests: [request]))
        if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
    }

    /// The request was still being spoken: these are all of its words so far.
    mutating func correctRequest(_ words: String) { update { $0.requests = [words] } }
    mutating func add(_ request: String) { update { $0.requests.append(request) } }
    mutating func said(_ text: String) { update { $0.said.append(text) } }

    mutating func did(_ action: Action, _ description: String) {
        switch action {
        case .wait, .look, .say, .confirm, .clearAnnotations, .done, .unfinished, .bye, .move, .dictate, .untype: return
        case let .type(text), let .set(_, text):
            // Could be a PIN or a code.
            if text.contains(where: \.isNumber), !text.contains(where: \.isLetter) { return update { $0.keep("Type a number") } }
        default: break
        }
        update { $0.keep(description) }
    }

    /// Returns what was asked for if a task was open.
    @discardableResult
    mutating func end(_ ending: Ending) -> [String]? {
        guard isOpen else { return nil }
        update { $0.ending = ending }
        return entries.last?.requests
    }

    private mutating func update(_ change: (inout Entry) -> Void) {
        guard isOpen else { return }
        change(&entries[entries.count - 1])
    }

    // MARK: The model

    mutating func modelForgot() { for index in entries.indices { entries[index].isKnown = false } }
    mutating func modelWasTold() { for index in entries.indices { entries[index].isKnown = true } }
    mutating func forget() { entries = [] }
    /// What the user asked for in the latest task.
    var words: String { entries.last?.requests.joined(separator: "\n") ?? "" }

    /// What the model doesn't know yet, for the first message of the open task. "" if it knows everything.
    func news(now: Date) -> String {
        let earlier = entries.filter { $0.ending != nil }
        let unknown = earlier.filter { !$0.isKnown }
        guard !unknown.isEmpty else {
            guard let ending = earlier.last?.ending, !ending.isFinished else { return "" }
            return "<earlier>\nYour last task: \(ending.text)\n</earlier>\n\n"
        }
        var texts: [String] = []
        var left = Self.maxCharacters
        for (age, entry) in unknown.reversed().enumerated() {
            // The steps matter for going on with something, and for "the same for Sam".
            let text = Self.text(entry, withSteps: age < 2 || entry.ending?.isFinished == false, now: now)
            guard text.count <= left || texts.isEmpty else { break }
            left -= text.count
            texts.insert(text, at: 0)
        }
        return "<earlier>\n" + texts.joined(separator: "\n") + "\n</earlier>\n\n"
    }

    private static func text(_ entry: Entry, withSteps: Bool, now: Date) -> String {
        func clean(_ text: String, _ max: Int) -> String { ObservationFormatter.clean(text, max: max) }
        let minutes = max(0, Int(now.timeIntervalSince(entry.startedAt) / 60))
        let when = minutes < 1 ? "just now" : minutes < 90 ? "\(minutes) min ago" : "\((minutes + 30) / 60) h ago"
        var lines = ["- \(when) they asked: " + entry.requests.suffix(6).map { "“\(clean($0, 500))”" }.joined(separator: ", then ")]
        if withSteps, !entry.did.isEmpty {
            let more = entry.didNotKept > 0 ? "(\(entry.didNotKept) earlier steps) … " : ""
            lines.append("  you did: " + more + entry.did.map { clean($0, 90) }.joined(separator: "; "))
        }
        if !entry.said.isEmpty { lines.append("  you said: " + entry.said.suffix(3).map { "“\(clean($0, 200))”" }.joined(separator: " ")) }
        if let ending = entry.ending { lines.append("  " + ending.text) }
        return lines.joined(separator: "\n")
    }
}

private extension ConversationMemory.Entry {
    mutating func keep(_ step: String) {
        did.append(step)
        if did.count > ConversationMemory.maxSteps {
            did.removeFirst()
            didNotKept += 1
        }
    }
}

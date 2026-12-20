import Foundation

/// What was opened while the user was still talking, handed to the agent together with what they said.
public struct EarlyOpenings: Sendable {
    /// The request asked for nothing else.
    public let isAll: Bool
    /// Finishes when everything has opened (or failed to), with the names of what did.
    public let opened: Task<[String], Never>
    /// How many were tried.
    public let count: Int

    public init(isAll: Bool, count: Int, opened: Task<[String], Never>) {
        self.isAll = isAll
        self.count = count
        self.opened = opened
    }
}

/// Opens the apps a spoken request starts with while the rest is still being said.
///
/// `hear` gets the live words each time they change. Live words are guesses that get corrected, so an
/// opening has to stay in them for a moment first; the only harm left is a wrong app in front.
/// `finish` gets the utterance's final words and opens what they ask for and hasn't opened yet.
@MainActor
public final class EarlyOpener {
    /// How long an opening has to stay in the live words.
    var steadyFor: Duration = .milliseconds(300)
    /// The same when the next word could still change what it means ("open Notes… folder").
    var steadyForOpenEnded: Duration = .milliseconds(700)
    /// The clock the waits run on (tests move theirs forward themselves).
    var time = TimeSource.real

    public var names = SpokenNames.empty
    /// Asked right before opening: not while Blinky works on something, whose clicks would land in the new app.
    public var mayOpen: @MainActor () -> Bool = { true }
    /// Something said earlier hasn't reached the agent yet: it comes first.
    public var earlierWordsArePending: @MainActor () -> Bool = { false }
    private let open: @MainActor (Openable) async -> Bool

    private var heard = SpokenOpening.Reading()
    /// Opened (or tried) in this utterance, in order.
    private var started: [Openable] = []
    private var work: Task<[String], Never>?
    private var timer: Task<Void, Never>?
    private var waitingFor: Openable?
    private var timerIsShort = false

    public init(open: @escaping @MainActor (Openable) async -> Bool) {
        self.open = open
    }

    public func hear(_ liveWords: String) {
        heard = SpokenOpening.read(liveWords, names: names)
        considerNext()
    }

    /// What has been opened for the request so far, when the rest of it starts before it is finished.
    public var soFar: EarlyOpenings? { work.map { EarlyOpenings(isAll: false, count: started.count, opened: $0) } }

    /// The words ask for nothing but openings, which need no thinking.
    public func takesCare(of words: String) -> Bool { SpokenOpening.read(words, names: names).isAll }

    /// The utterance is over. Returns nil when nothing was opened for it.
    public func finish(_ finalWords: String) -> EarlyOpenings? {
        stopWaiting()
        let reading = SpokenOpening.read(finalWords, names: names)
        if mayOpen() {
            for opening in reading.openings where !started.contains(opening.app) { start(opening.app) }
        }
        defer { forget() }
        guard let work else { return nil }
        // Corrected words may ask for something else than what opened. The last one is the app in front.
        let isAll = reading.isAll && reading.openings.allSatisfy { started.contains($0.app) }
            && reading.openings.last?.app == started.last
        return EarlyOpenings(isAll: isAll, count: started.count, opened: work)
    }

    /// Forgets the utterance (it won't be sent). What has opened stays open.
    public func forget() {
        stopWaiting()
        heard = SpokenOpening.Reading()
        started = []
        work = nil
    }

    // MARK: Waiting for the words to settle

    private func considerNext() {
        guard let next = heard.openings.first(where: { !started.contains($0.app) }) else {
            stopWaiting()
            return
        }
        // Already waiting for it: more words only make an open-ended one certain sooner.
        if waitingFor == next.app, !next.isCertain || timerIsShort { return }
        stopWaiting()
        waitingFor = next.app
        timerIsShort = next.isCertain
        let wait = next.isCertain ? steadyFor : steadyForOpenEnded
        let time = self.time
        timer = Task { [weak self] in
            try? await time.sleep(wait)
            guard !Task.isCancelled, let self else { return }
            self.stopWaiting()
            guard self.mayOpen(), !self.earlierWordsArePending() else { return }
            self.start(next.app)
            self.considerNext()
        }
    }

    private func stopWaiting() {
        timer?.cancel()
        timer = nil
        waitingFor = nil
    }

    /// One after the other, so the last one said ends up in front.
    private func start(_ app: Openable) {
        started.append(app)
        let earlier = work
        let open = self.open
        work = Task { @MainActor in
            let names = await earlier?.value ?? []
            return await open(app) ? names + [app.name] : names
        }
    }
}

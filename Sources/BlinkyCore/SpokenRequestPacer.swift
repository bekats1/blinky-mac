import Foundation

/// Follows the live words of one utterance and says when they are worth acting on: there is something the
/// model could start on (`SpokenSteps.headStarts`), the user takes something back, said a simple command, or has
/// gone quiet. Live words get corrected, so each of these has to last for a moment.
@MainActor
public final class SpokenRequestPacer {
    var steadyFor: Duration = .milliseconds(300)
    /// Shorter: what Blinky is doing right now may be wrong.
    var correctionSteadyFor: Duration = .milliseconds(150)

    /// How long the words have to stay the same before they are worth thinking about.
    var quietFor: Duration = .milliseconds(200)
    var quietPoll: Duration = .milliseconds(50)
    /// The clock the waits run on (tests move theirs forward themselves).
    var time = TimeSource.real
    /// Thinking about an unfinished sentence costs a model turn each time, so a hesitant one gets only a few.
    static let maxThoughts = 3
    /// The same for showing the model a request that is still going on.
    static let maxSteps = 6

    public var names = SpokenNames.empty
    /// The model has started on the request and waits for more of it.
    public var isFollowed: () -> Bool = { false }
    /// The words are being typed as they come (`LiveDictation`): nothing to show the model.
    public var isDictated: () -> Bool = { false }
    /// There is something to start on that wasn't there before. Gets the words so far.
    public var onStep: (String) -> Void = { _ in }
    /// The user takes something back. `isAtStart`: the utterance begins with it ("No, wait…").
    public var onCorrection: (_ isAtStart: Bool) -> Void = { _ in }

    /// Whether the words so far are a command that can run right away (see `InstantCommands.early`).
    public var isCommand: (String) -> Bool = { _ in false }
    /// They have been one for a moment. Once per utterance.
    public var onCommand: (String) -> Void = { _ in }
    /// The microphone still hears a voice, whose words haven't arrived yet.
    public var isHearingSpeech: () -> Bool = { false }
    /// The user has gone quiet after words that could be a whole request. They may still go on.
    public var onQuiet: (String) -> Void = { _ in }

    private var words = ""
    private var key = ""
    private var thoughts = 0
    private var commandTold = false
    private var commandTimer: Task<Void, Never>?
    private var quietTimer: Task<Void, Never>?
    private var stepsTold = 0
    private var stepsShown = 0
    private var saidTold = 0
    private var correctionsTold = 0
    private var stepTimer: Task<Void, Never>?
    private var correctionTimer: Task<Void, Never>?

    public init() {}

    public func hear(_ liveWords: String) {
        words = liveWords
        if !hasNewStep {
            stepTimer?.cancel()
            stepTimer = nil
        } else if stepTimer == nil {
            stepTimer = after(steadyFor) { pacer in
                pacer.stepTimer = nil
                pacer.stepsTold = SpokenSteps.headStarts(in: pacer.words, names: pacer.names)
                pacer.saidTold = SpokenSteps.said(in: pacer.words, names: pacer.names)
                pacer.stepsShown += 1
                pacer.onStep(pacer.words)
            }
        }
        if !hasNewCorrection {
            correctionTimer?.cancel()
            correctionTimer = nil
        } else if correctionTimer == nil {
            correctionTimer = after(correctionSteadyFor) { pacer in
                pacer.correctionTimer = nil
                pacer.correctionsTold = SpokenCorrection.wordCount(pacer.words)
                pacer.onCorrection(SpokenCorrection.isAtStart(of: pacer.words))
            }
        }
        if commandTold || !isCommand(words) {
            commandTimer?.cancel()
            commandTimer = nil
        } else if commandTimer == nil {
            commandTimer = after(steadyFor) { pacer in
                pacer.commandTimer = nil
                pacer.commandTold = true
                pacer.onCommand(pacer.words)
            }
        }
        waitForQuiet()
    }

    private func waitForQuiet() {
        let newKey = SpokenSteps.key(words)
        guard newKey != key else { return } // Only its punctuation changed.
        key = newKey
        quietTimer?.cancel()
        quietTimer = nil
        guard thoughts < Self.maxThoughts, newKey.contains(" "), !SpokenSteps.soundUnfinished(words) else { return }
        let first = quietFor, poll = quietPoll, time = self.time
        quietTimer = Task { [weak self] in
            try? await time.sleep(first)
            while !Task.isCancelled, self?.isHearingSpeech() == true { try? await time.sleep(poll) }
            guard !Task.isCancelled, let self else { return }
            self.quietTimer = nil
            // The recognizer may have put a comma there by now.
            guard !SpokenSteps.soundUnfinished(self.words) else { return }
            self.thoughts += 1
            self.onQuiet(self.words)
        }
    }

    /// The utterance is over, or dropped.
    public func reset() {
        stepTimer?.cancel()
        correctionTimer?.cancel()
        commandTimer?.cancel()
        quietTimer?.cancel()
        stepTimer = nil
        correctionTimer = nil
        commandTimer = nil
        quietTimer = nil
        words = ""
        key = ""
        thoughts = 0
        commandTold = false
        stepsTold = 0
        stepsShown = 0
        saidTold = 0
        correctionsTold = 0
    }

    private var hasNewStep: Bool {
        guard stepsShown < Self.maxSteps, !isDictated() else { return false }
        if SpokenSteps.headStarts(in: words, names: names) > stepsTold { return true }
        // Without a sign in the words: when enough of them have been added.
        let due = isFollowed() ? SpokenSteps.followStride : stepsShown == 0 ? SpokenSteps.longRequest : SpokenSteps.longRequestStride
        return SpokenSteps.said(in: words, names: names) - saidTold >= due
    }
    private var hasNewCorrection: Bool { SpokenCorrection.isHeard(in: words, after: correctionsTold) }

    private func after(_ wait: Duration, _ act: @escaping @MainActor (SpokenRequestPacer) -> Void) -> Task<Void, Never> {
        let time = self.time
        return Task { [weak self] in
            try? await time.sleep(wait)
            guard !Task.isCancelled, let self else { return }
            act(self)
        }
    }
}

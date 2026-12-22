import Foundation

/// Hears the answer to Blinky's question in the live words, also while he is still reading it out. The end of the
/// utterance would come much later: it waits for a longer pause and for the final text.
@MainActor
public final class AnswerListener {
    /// How long nothing may follow a yes or no: "Yes, but make it shorter" is neither.
    var steadyFor: Duration = .milliseconds(450)
    var poll: Duration = .milliseconds(50)
    /// Steady noise can sound like a voice.
    var longestHold: Duration = .milliseconds(1200)
    /// The clock the waits run on (tests move theirs forward themselves).
    var time = TimeSource.real

    /// The microphone still hears a voice, whose words haven't arrived yet.
    public var isHearingSpeech: () -> Bool = { false }
    /// It sounds like an answer: he needn't read on.
    public var onSign: () -> Void = {}
    public var onAnswer: (_ isYes: Bool) -> Void = { _ in }

    /// There is an answer, unless the user goes on.
    public var isWaiting: Bool { timer != nil }

    private var key = ""
    private var timer: Task<Void, Never>?

    public init() {}

    /// - Parameter overHisVoice: `words` can be Blinky's own, from the speakers.
    public func hear(_ words: String, to question: String?, overHisVoice: Bool) {
        let answer = question.flatMap { overHisVoice ? SpokenAnswer.over(words, question: $0) : SpokenAnswer.of(words, to: $0) }
        let newKey = SpokenSteps.key(words)
        if let answer, answer != .nothing, newKey == key { return } // Only its punctuation changed.
        reset()
        guard let answer, answer != .nothing else { return }
        key = newKey
        onSign()
        timer = Task { [weak self, steadyFor, poll, longestHold, time] in
            try? await time.sleep(steadyFor)
            let end = time.now() + longestHold
            while !Task.isCancelled, time.now() < end, self?.isHearingSpeech() == true { try? await time.sleep(poll) }
            guard !Task.isCancelled, let self else { return }
            self.reset()
            self.onAnswer(answer == .yes)
        }
    }

    public func reset() {
        timer?.cancel()
        timer = nil
        key = ""
    }
}

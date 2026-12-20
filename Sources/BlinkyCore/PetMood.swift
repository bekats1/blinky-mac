import Foundation

/// What Blinky knows about the moment, and the emotion he shows for it.
public struct PetMood: Equatable, Sendable {
    /// A short reaction that plays over whatever else is going on.
    public enum Beat: Equatable, Sendable {
        case greeting, done, doneAfterLongTask
    }

    /// A problem whose message is on screen.
    public enum Problem: Equatable, Sendable {
        case task, voice
    }

    public var phase: AgentPhase = .idle {
        didSet {
            if phase == .acting { isAtWork = true }
            if phase == .starting || !phase.isBusy { isAtWork = false }
        }
    }
    /// The task has begun to do things. From then on he stays at his laptop until it is over, also while he thinks
    /// about the next step.
    public private(set) var isAtWork = false
    /// Words are being spoken right now.
    public var isHearing = false
    /// Words were sent and the task hasn't started yet.
    public var isSettling = false
    /// A reply is on screen and fresh enough that he is still "saying" it.
    public var isReplying = false
    public var isDrowsy = false
    public var beat: Beat?
    public var problem: Problem?

    public init() {}

    public var emotion: BlinkyEmotion {
        if phase == .confirming { return .curious }
        // Listening wins over everything but a question: the only sign that the words are getting through.
        if isHearing { return .attentive }
        switch beat {
        case .greeting: return .warm
        case .done: return .delighted
        case .doneAfterLongTask: return .excited
        case nil: break
        }
        switch problem {
        case .task: return .sad
        case .voice: return .confused
        case nil: break
        }
        if phase == .paused { return .surprised }
        if isReplying { return .talking }
        switch phase {
        case .starting, .thinking: return isAtWork ? .working : .thoughtful
        case .acting: return .working
        default: break
        }
        if isSettling { return .thoughtful }
        return isDrowsy ? .sleepy : .idle
    }

    /// How he is doing, in words (VoiceOver and the tooltip).
    public func spokenState(isListening: Bool) -> String {
        switch emotion {
        case .curious: return "Blinky is asking"
        case .attentive: return "Blinky hears you"
        case .thoughtful: return "Blinky is thinking"
        case .working: return "Blinky is working"
        case .surprised: return "Blinky paused while you use the Mac"
        case .sad, .confused: return "Blinky ran into a problem"
        case .delighted, .excited: return "Done"
        default: return isListening ? "Blinky is listening" : "Blinky"
        }
    }

    /// The first step can follow the thinking at once. Seconds `from` stays on screen before he may change to `to`,
    /// so the one doesn't just flash by before the other.
    public static func minimumHold(from: BlinkyEmotion, to: BlinkyEmotion) -> Double {
        let working: Set<BlinkyEmotion> = [.thoughtful, .working]
        return working.contains(from) && working.contains(to) ? 0.7 : 0
    }
}

/// How long Blinky waits around.
public enum PetTiming {
    /// Listening, but nobody has said anything for this long: he gets sleepy…
    public static let drowsyAfter: Double = 30
    /// …and then leaves, which turns the microphone off.
    public static let leaveAfterSilence: Double = 45
    /// Not listening and nothing going on.
    public static let leaveWhenIdle: Double = 2.5
    /// Words were sent with the microphone already off: wait this long for the task to start.
    public static let settleLimit: Double = 6
    public static let beat: Double = 2.2
    /// A task longer than this ends with the bigger celebration.
    public static let longTask: Double = 25

    /// A last look after the user's goodbye.
    public static let goodbye: Double = 1.1

    /// How long his words stay: at least 8 s, about 3.5 words a second, at most 30 s.
    public static func reading(words: Int) -> Double { min(30, max(8, Double(words) / 3.5)) }
    public static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
    /// The pointer counts as the agent's for this long after it starts moving.
    public static let hoverSuppression: Double = 0.6

    /// How long his mouth moves for a reply.
    public static func talking(words: Int) -> Double { min(6, max(1.4, Double(words) / 3.5)) }
}

/// What the global shortcut does.
public enum PetShortcut: Equatable, Sendable {
    /// Bring Blinky out and listen.
    case listen
    /// Send what was said and stop listening; he leaves when there is nothing left to do.
    case stopListening
    /// He is talking: be quiet and listen.
    case interrupt

    public static func action(isListening: Bool, petIsVisible: Bool, isTalking: Bool = false) -> PetShortcut {
        if isTalking { return .interrupt }
        return isListening && petIsVisible ? .stopListening : .listen
    }
}

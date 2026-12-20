import Foundation

/// Keeps songs and videos from counting as requests.
///
/// While another app's sound comes out of the speakers, the microphone can't tell its words from the user's. So Blinky only
/// takes words then when he was called ("Hey Blinky", the shortcut, a click) or the user was already talking; otherwise
/// he rests until he is called or it is quiet again. Pure: the app feeds it and turns the microphone on and off.
public struct SoundGuard: Sendable {
    public enum Change: Equatable, Sendable {
        /// Stop taking in words; only "Hey Blinky" and the shortcut reach him.
        case rest
        /// It has been quiet for a while: listen as before.
        case resume
    }

    public struct Moment: Sendable {
        public var now: TimeInterval
        /// The apps (processes) whose sound comes out of the speakers.
        public var sources: Set<Int32>
        public var isListening: Bool
        /// He rests because of sound.
        public var isResting: Bool
        /// Words of the user's are on their way, or he waits for an answer to a question.
        public var isSpeaking: Bool
        /// Blinky is talking: the user's turn comes after it.
        public var isBlinkyTalking: Bool
        /// How long the microphone has heard next to nothing while he rests: an app can keep its sound on without
        /// making any. Nil when not known.
        public var quietFor: TimeInterval?

        public init(now: TimeInterval, sources: Set<Int32>, isListening: Bool, isResting: Bool, isSpeaking: Bool = false,
                    isBlinkyTalking: Bool = false, quietFor: TimeInterval? = nil) {
            self.now = now
            self.sources = sources
            self.isListening = isListening
            self.isResting = isResting
            self.isSpeaking = isSpeaking
            self.isBlinkyTalking = isBlinkyTalking
            self.quietFor = quietFor
        }
    }

    /// Shorter sounds are notifications: their words are ignored, but he goes on listening.
    static let longSound: TimeInterval = 2
    /// Quiet this long is more than the gap between two songs.
    static let quietToResume: TimeInterval = 2.5
    /// How long he listens for the request after he was called, and for more after each one.
    static let waitsForRequest: TimeInterval = 8
    static let waitsForMore: TimeInterval = 5
    /// Nobody talks this long: it is the song.
    static let longestRequest: TimeInterval = 25
    static let inaudibleAfter: TimeInterval = 10
    /// In dB below full scale. Low, so that quiet music isn't taken for none: then its words would count again.
    public static let silence = -62.0

    /// Parts of macOS that keep their sound on all the time, or only beep: Siri's listener, which turns it on whenever
    /// a microphone is in use, and the service behind alert sounds, also in the iOS Simulator.
    private static let services: Set<String> = ["corespeechd", "systemsoundserverd", "systemsoundserver-simd", "assistantd"]

    /// Whether a program can be playing music or a video at all.
    public static func canPlayMusic(_ executable: String) -> Bool {
        !services.contains(executable.split(separator: "/").last.map(String.init) ?? "")
    }

    private var soundSince: TimeInterval?
    private var quietSince: TimeInterval?
    /// There is sound, or there was a moment ago.
    private var isOn = false
    private var isLong = false
    private var isCalled = false
    private var calledAt: TimeInterval = 0
    private var lastSpoke: TimeInterval = 0
    private var hasRequest = false
    /// Apps that keep their sound on without making any. Forgotten once they turn it off.
    public private(set) var inaudible: Set<Int32> = []

    public init() {}

    /// Whatever the microphone makes out now is not the user.
    public var ignoresWords: Bool { isOn && !isCalled }
    /// He was called over the sound, so it should be turned down.
    public var wantsQuiet: Bool { isOn && isCalled }
    public var hasSound: Bool { isOn }

    /// The user called him: the words that follow are for him.
    public mutating func called(now: TimeInterval) {
        isCalled = true
        calledAt = now
        lastSpoke = now
        hasRequest = false
    }

    /// A request has been heard completely.
    public mutating func heardRequest(now: TimeInterval) {
        hasRequest = true
        calledAt = now
        lastSpoke = now
    }

    /// A media key was pressed: the user is done with him for now, and an app that was silent may play again.
    public mutating func pressedMediaKey() {
        isCalled = false
        inaudible = []
    }

    public mutating func update(_ moment: Moment) -> Change? {
        let now = moment.now
        inaudible.formIntersection(moment.sources)
        if moment.isResting, let quietFor = moment.quietFor, quietFor >= Self.inaudibleAfter {
            inaudible = moment.sources
            (isOn, isLong, isCalled) = (false, false, false)
        }
        if !moment.sources.subtracting(inaudible).isEmpty {
            quietSince = nil
            if soundSince == nil { soundSince = now }
            if !isOn {
                isOn = true
                // Somebody in the middle of a sentence gets to finish it.
                if moment.isListening, moment.isSpeaking { called(now: now) } else { isCalled = false }
            }
            if let soundSince, now - soundSince >= Self.longSound { isLong = true }
        } else {
            soundSince = nil
            if quietSince == nil { quietSince = now }
            if isOn, let quietSince, !isLong || now - quietSince >= Self.quietToResume {
                isOn = false
                isLong = false
                isCalled = false
            }
        }
        if moment.isResting { return isOn ? nil : .resume }
        guard moment.isListening, isOn else { return nil }
        guard isCalled else { return isLong ? .rest : nil }
        if moment.isSpeaking { lastSpoke = now }
        if moment.isBlinkyTalking { (lastSpoke, calledAt) = (now, now) }
        guard now - lastSpoke >= (hasRequest ? Self.waitsForMore : Self.waitsForRequest) || now - calledAt >= Self.longestRequest else { return nil }
        isCalled = false
        return isLong ? .rest : nil
    }
}

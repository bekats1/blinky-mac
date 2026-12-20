import Foundation

// Pure pieces of waking Blinky by voice: whether some recognized words call him, and when the microphone
// hears something worth recognizing. The microphone and the recognizer live in the app (`WakeListener`).

public enum WakePhrase {
    /// What the recognizer is told to expect.
    public static let expected = ["Hey Blinky", "Blinky"]

    private static let greetings: Set<String> = ["hey", "hay", "hi", "ok", "okay", "hello"]
    /// What "Hey" is taken for. Believed before his name, which is hardly ever said otherwise.
    private static let greetingsBeforeName = greetings.union(["play", "hide", "high", "she", "a", "pay", "they"])
    private static let names: Set<String> = ["blinky", "blinkie", "blinkey", "blinki"]
    /// What "Blinky" is taken for when it is said on its own or with an accent. Only believed when nothing else
    /// was said. Not "Nikki" and "Mickey", which are people's names.
    private static let soundAlikes: Set<String> = ["blippi", "blippy", "binky", "linky", "blakey", "blink", "blinks", "blinken", "brinkley", "bingley", "blanky"]

    /// Whether `text` calls him. `isComplete`: the speaker has stopped, so nothing will be added to it.
    public static func isHeard(in text: String, isComplete: Bool) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
        for (greeting, name) in zip(words, words.dropFirst()) where greetingsBeforeName.contains(greeting) && names.contains(name) {
            return true
        }
        return isComplete && words.count == 2 && greetings.contains(words[0]) && soundAlikes.contains(words[1])
    }

    /// Two short words over noise are sometimes heard one at a time: "Hey", or else "Blinky". `guesses` are the ways in
    /// which everything that was said could have been heard.
    public static func isHeard(inGuesses guesses: [String]) -> Bool {
        let single = guesses.map { $0.lowercased().split { !$0.isLetter }.map(String.init) }.filter { $0.count == 1 }.map { $0[0] }
        return single.contains(where: greetings.contains) && single.contains(where: names.contains)
    }
}

/// Decides from loudness alone when somebody may be speaking, so the recognizer rests in a quiet room.
public struct VoiceGate: Sendable {
    public enum Change: Equatable, Sendable { case opened, closed }

    /// Seconds of quiet that end what was said.
    static let quietToClose = 0.7
    /// Constant sound (music, a film) is cut into pieces this long.
    static let longest = 12.0
    /// How far above the room's own noise a voice is, in dB, and the quietest that counts at all.
    static let margin = 9.0
    public static let floorOfHearing = -52.0

    public private(set) var isOpen = false
    private var noise: Double?
    private var openFor = 0.0
    private var quietFor = 0.0

    public init() {}

    /// - Parameters:
    ///   - level: The loudness of the next piece of sound, in dB below full scale (negative).
    ///   - seconds: How long that piece is.
    public mutating func hear(level: Double, seconds: Double) -> Change? {
        // The room's noise is followed down at once, and up slowly (about 3 dB a second).
        let room = noise.map { level < $0 ? level : min(level, $0 + 3 * seconds) } ?? level
        noise = room
        let isVoice = level > max(room + Self.margin, Self.floorOfHearing)
        guard isOpen else {
            guard isVoice else { return nil }
            isOpen = true
            openFor = seconds
            quietFor = 0
            return .opened
        }
        openFor += seconds
        quietFor = isVoice ? 0 : quietFor + seconds
        guard quietFor >= Self.quietToClose || openFor >= Self.longest else { return nil }
        isOpen = false
        return .closed
    }
}

/// Finds the moments when somebody speaks over music: what is clearly louder than the song was in the last seconds.
/// Only that is recognized, since next to a singer's words the recognizer loses "Hey Blinky".
public struct VoiceOverMusicGate: Sendable {
    /// How far above the song's loud parts a voice is, in dB.
    static let margin = 3.0
    static let quietToClose = 0.3
    static let longest = 2.5
    /// The song's loudness is learned from this many seconds.
    static let memory = 6.0

    public private(set) var isOpen = false
    private var recent: [(level: Double, seconds: Double)] = []
    private var smooth: Double?
    private var openFor = 0.0
    private var quietFor = 0.0

    public init() {}

    public mutating func hear(level: Double, seconds: Double) -> VoiceGate.Change? {
        let power = pow(10, level / 10)
        let smoothed = smooth.map { $0 + (power - $0) * min(1, seconds / 0.05) } ?? power
        smooth = smoothed
        let now = 10 * log10(max(smoothed, 1e-12))
        let song = loudParts
        // His own voice doesn't count as the song, unless it goes on for so long that it must be.
        recent.append((isOpen && openFor < 1.5 ? min(now, song ?? now) : now, seconds))
        var kept = recent.reduce(0) { $0 + $1.seconds }
        while let first = recent.first, kept - first.seconds > Self.memory {
            kept -= first.seconds
            recent.removeFirst()
        }
        guard let song else { return nil }
        let isVoice = now > max(song + Self.margin, VoiceGate.floorOfHearing)
        guard isOpen else {
            guard isVoice else { return nil }
            isOpen = true
            openFor = seconds
            quietFor = 0
            return .opened
        }
        openFor += seconds
        quietFor = isVoice ? 0 : quietFor + seconds
        guard quietFor >= Self.quietToClose || openFor >= Self.longest else { return nil }
        isOpen = false
        return .closed
    }

    /// Nil until enough of the song has been heard.
    private var loudParts: Double? {
        guard recent.reduce(0, { $0 + $1.seconds }) >= 0.5 else { return nil }
        let levels = recent.map(\.level).sorted()
        return levels[Int(Double(levels.count - 1) * 0.9)]
    }
}

import Foundation

// Pure pieces of the ElevenLabs Scribe v3 Live client: the WebSocket URL, the messages sent and
// received, what each server error means for the session, and how partial and committed transcripts
// add up to the text of one utterance. The socket, the microphone audio and the timing live in the app
// (`ScribeSpeechEngine`).

public enum ScribeRealtime {
    /// The realtime model. Detects the spoken language by itself (English, Georgian and 90+ others).
    public static let modelID = "scribe_v3_live"
    /// Audio is sent as 16 kHz mono 16-bit little-endian PCM.
    public static let sampleRate = 16_000
    /// The Keychain account (and provider id) of the ElevenLabs API key.
    public static let keychainAccount = "elevenlabs"
    /// Where API keys are made.
    public static let keyHelpURL = URL(string: "https://elevenlabs.io/app/settings/api-keys")!

    /// The WebSocket URL. With no `languageCode` Scribe detects the language of each utterance; manual
    /// commits, because Blinky decides when an utterance ends; `no_verbatim` drops "um"s and false starts.
    public static func url(languageCode: String? = nil, host: String = "api.elevenlabs.io") -> URL {
        var components = URLComponents()
        components.scheme = "wss"
        components.host = host
        components.path = "/v1/speech-to-text/realtime"
        components.queryItems = [
            URLQueryItem(name: "model_id", value: modelID),
            URLQueryItem(name: "audio_format", value: "pcm_\(sampleRate)"),
            URLQueryItem(name: "commit_strategy", value: "manual"),
            URLQueryItem(name: "no_verbatim", value: "true"),
        ]
        if let languageCode, !languageCode.isEmpty {
            components.queryItems?.append(URLQueryItem(name: "language_code", value: languageCode))
        }
        return components.url!
    }

    /// An `input_audio_chunk` message carrying `pcm` (16-bit little-endian mono at `sampleRate`).
    /// `commit: true` ends the current segment: the server answers with its `committed_transcript`.
    public static func audioMessage(pcm: Data, commit: Bool) -> String {
        let payload: [String: Any] = [
            "message_type": "input_audio_chunk",
            "audio_base_64": pcm.base64EncodedString(),
            "commit": commit,
            "sample_rate": sampleRate,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// A server message, reduced to what the client acts on.
    public enum ServerMessage: Equatable, Sendable {
        case sessionStarted
        /// The words of the segment so far (replaces the previous partial).
        case partial(String)
        /// The final words of a segment, after a commit.
        case committed(String)
        /// One of the documented error message types (`auth_error`, `quota_exceeded`…) with its text.
        case error(type: String, message: String)
        /// Anything else (warnings, timestamps, keyterm updates): ignored.
        case other(String)
    }

    /// Parses a text frame. Nil when it isn't a JSON object with a `message_type`.
    public static func parse(_ text: String) -> ServerMessage? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let type = object["message_type"] as? String else { return nil }
        let body = object["text"] as? String ?? ""
        switch type {
        case "session_started": return .sessionStarted
        case "partial_transcript": return .partial(body)
        case "committed_transcript": return .committed(body)
        default:
            if errorTypes.contains(type) {
                let message = object["error"] as? String ?? object["message"] as? String ?? ""
                return .error(type: type, message: message)
            }
            return .other(type)
        }
    }

    /// The error message types the realtime API documents.
    public static let errorTypes: Set<String> = [
        "error", "auth_error", "quota_exceeded", "commit_throttled", "unaccepted_terms", "rate_limited",
        "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "input_error",
        "invalid_request", "chunk_size_exceeded", "insufficient_audio_activity", "transcriber_error",
    ]

    /// What a server error means for the session.
    public enum ErrorAction: Equatable, Sendable {
        /// Listening stops with this message.
        case fail(String)
        /// The session ran out of time: open a new one and carry on.
        case reconnect
        /// The last commit won't be answered: use the live words for that utterance.
        case dropCommit
    }

    public static func action(forError type: String, message: String) -> ErrorAction {
        switch type {
        case "auth_error":
            return .fail(missingOrRejectedKey)
        case "quota_exceeded":
            return .fail("Your ElevenLabs quota is used up. Add credits at elevenlabs.io, or choose Apple in Blinky Settings > Talking.")
        case "unaccepted_terms":
            return .fail("Accept the ElevenLabs terms at elevenlabs.io, then turn the microphone on again.")
        case "rate_limited", "queue_overflow", "resource_exhausted":
            return .fail("ElevenLabs is busy or limiting this key right now. Try again in a moment.")
        case "session_time_limit_exceeded":
            return .reconnect
        case "commit_throttled", "insufficient_audio_activity":
            return .dropCommit
        default:
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return .fail("ElevenLabs couldn't transcribe" + (detail.isEmpty ? " (\(type))." : ": \(detail)"))
        }
    }

    public static let missingOrRejectedKey =
        "ElevenLabs didn't accept the API key. Check it in Blinky Settings > Talking."
    public static let missingKey =
        "Add your ElevenLabs API key in Blinky Settings > Talking to talk to Blinky with ElevenLabs Scribe."

    /// The message for a WebSocket handshake that the server refused with this HTTP status.
    public static func handshakeFailure(status: Int) -> String? {
        switch status {
        case 401, 403: return missingOrRejectedKey
        case 402: return action(forError: "quota_exceeded", message: "").failureMessage
        case 429: return action(forError: "rate_limited", message: "").failureMessage
        default: return nil
        }
    }
}

extension ScribeRealtime.ErrorAction {
    public var failureMessage: String? {
        if case .fail(let message) = self { return message }
        return nil
    }
}

/// The language Scribe transcribes: one chosen by the user, or detected per utterance.
public enum ScribeLanguage: String, CaseIterable, Identifiable, Sendable {
    case english
    case georgian
    case auto

    public var id: String { rawValue }

    /// The `language_code` sent to Scribe (ISO 639-3), nil to detect it.
    public var code: String? {
        switch self {
        case .english: return "eng"
        case .georgian: return "kat"
        case .auto: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .english: return "English"
        case .georgian: return "Georgian (ქართული)"
        case .auto: return "Detect automatically"
        }
    }

    /// The label of the island's language button.
    public var shortLabel: String {
        switch self {
        case .english: return "EN"
        case .georgian: return "KA"
        case .auto: return "Auto"
        }
    }

    /// What the island's language button switches to: English and Georgian alternate, and detecting
    /// gives way to English.
    public var toggled: ScribeLanguage {
        self == .english ? .georgian : .english
    }
}

/// The text of the current utterance from Scribe's partial and committed transcripts, and the final text
/// of each utterance Blinky commits.
///
/// Blinky decides when an utterance ends (a pause) and sends a commit; the server then sends that
/// segment's `committed_transcript`. Until it arrives, partials still describe the old segment, so they
/// are ignored. A segment the server commits by itself (manual mode should never need to, but it may for
/// very long speech) stays part of the current utterance.
public struct ScribeTranscript: Equatable, Sendable {
    /// Segments the server committed by itself during the current utterance.
    public private(set) var committed: [String] = []
    /// The current segment's words so far.
    public private(set) var partial = ""

    private struct PendingCommit: Equatable, Sendable {
        let id: Int
        /// The utterance's server-committed segments before the commit, which its final text starts with.
        let prefix: [String]
    }
    private var pending: [PendingCommit] = []
    private var nextID = 1
    /// Commits given up on (`expire`) whose answer may still arrive: that answer is dropped.
    private var lateAnswers = 0

    public init() {}

    /// The current utterance's text.
    public var text: String { Self.join(committed + [partial]) }

    /// Whether a commit is waiting for its answer.
    public var isAwaitingCommit: Bool { !pending.isEmpty }

    public mutating func receivePartial(_ text: String) {
        guard pending.isEmpty else { return }
        partial = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A committed segment. Returns the commit it answers and that utterance's final text, or nil when
    /// the server committed by itself (the segment stays in the current utterance).
    public mutating func receiveCommitted(_ text: String) -> (id: Int, text: String)? {
        let segment = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pending.isEmpty {
            let commit = pending.removeFirst()
            return (commit.id, Self.join(commit.prefix + [segment]))
        }
        if lateAnswers > 0 {
            lateAnswers -= 1
            return nil
        }
        if !segment.isEmpty { committed.append(segment) }
        partial = ""
        return nil
    }

    /// Blinky ends the utterance: returns the id its answer will carry. The next utterance starts empty.
    public mutating func beginCommit() -> Int {
        let id = nextID
        nextID += 1
        pending.append(PendingCommit(id: id, prefix: committed))
        committed = []
        partial = ""
        return id
    }

    /// Stops waiting for a commit's answer (too slow, or the server said it won't come). Returns false
    /// if it was already answered.
    @discardableResult
    public mutating func expire(_ id: Int, answerMayStillArrive: Bool = true) -> Bool {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return false }
        pending.remove(at: index)
        if answerMayStillArrive { lateAnswers += 1 }
        return true
    }

    /// Gives up the oldest waiting commit, whose answer won't come. Returns its id.
    public mutating func dropOldestCommit() -> Int? {
        guard let commit = pending.first else { return nil }
        expire(commit.id, answerMayStillArrive: false)
        return commit.id
    }

    /// A new session replaces a closed one: no answer to an earlier commit will come, and the words heard
    /// so far stay in the current utterance (unless `keepingWords` is false, as after switching language,
    /// when they were likely transcribed in the wrong one). Returns the ids of the commits given up.
    public mutating func carryOverToNewSession(keepingWords: Bool = true) -> [Int] {
        let ids = pending.map(\.id)
        pending = []
        lateAnswers = 0
        if keepingWords {
            if !partial.isEmpty { committed.append(partial) }
        } else {
            committed = []
        }
        partial = ""
        return ids
    }

    private static func join(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

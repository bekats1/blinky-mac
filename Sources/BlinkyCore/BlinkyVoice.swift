import Foundation

// Pure pieces of Blinky's spoken voice: the ElevenLabs text-to-speech request, the voices to choose from,
// what each failure means, and how loud the sound is from moment to moment (for his mouth). The network
// and the playback live in the app (`ReplySpeaker`).

public enum BlinkyVoice {
    /// The real-time model of ElevenLabs' v4 family (about 0.1 s to the first sound). Flash v2.5 and
    /// Multilingual v2 don't speak Georgian.
    public static let modelID = "eleven_v4_turbo"
    /// Audio arrives as 24 kHz mono 16-bit little-endian PCM, which every ElevenLabs plan may ask for.
    public static let sampleRate = 24_000

    /// How fast he may talk, as a multiple of the voice's own pace. The app speeds the sound up itself (at the
    /// same pitch): ElevenLabs' own setting stops at 1.2.
    public static let speeds = 0.8...1.8
    /// The Georgian voices read at a storyteller's pace, which is slow for short answers.
    public static let defaultSpeed = 1.25

    public struct Voice: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        /// Nil: ElevenLabs doesn't say.
        public let isFemale: Bool?

        public init(id: String, name: String, isFemale: Bool? = nil) {
            self.id = id
            self.name = name
            self.isFemale = isFemale
        }

        /// "Keto" of "Keto, friendly".
        public var shortName: String {
            String(name.components(separatedBy: " - ")[0].prefix { !",–—(|".contains($0) }).trimmingCharacters(in: .whitespaces)
        }
    }

    /// ElevenLabs' own voices, in every account: American English, and the other languages its models speak.
    public static let international: [Voice] = [
        Voice(id: "cjVigY5qzO86Huf0OWal", name: "Eric, smooth", isFemale: false),
        Voice(id: "iP95p4xoKVk53GoZ742B", name: "Chris, down-to-earth", isFemale: false),
        Voice(id: "cgSgspJ2msm6clMCkdW9", name: "Jessica, playful", isFemale: true),
        Voice(id: "SAz9YHcvj6GT2YYXdXww", name: "River, relaxed"),
    ]
    /// Native Georgian voices from ElevenLabs' library. They speak English too, with a Georgian accent.
    public static let georgian: [Voice] = [
        Voice(id: "Nv45676mL9ReG4hX7uGA", name: "Giorgi, warm", isFemale: false),
        Voice(id: "rCGWvP23pRalhFaroDEW", name: "Levan, calm", isFemale: false),
        Voice(id: "92zC1TCpGMkJBJnVz5Mk", name: "Luka, storyteller", isFemale: false),
        Voice(id: "aq72Z76MKoXKqX3Su0AJ", name: "Keto, friendly", isFemale: true),
    ]
    /// The voices offered in Settings, before the user's own.
    public static let suggested: [Voice] = international + georgian
    /// Chosen instead of an ElevenLabs voice: the Mac speaks, and nothing is sent anywhere.
    public static let macVoiceID = "mac"

    /// The voice the user means: a name ("Keto"), or "male" / "female" (another one if he sounds like that already).
    public static func match(_ text: String, among voices: [Voice], current: String) -> Voice? {
        let wanted = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return nil }
        if let gender = ["male": false, "man": false, "female": true, "woman": true][wanted] {
            let fitting = voices.filter { $0.isFemale == gender }
            guard let now = fitting.firstIndex(where: { $0.id == current }) else { return fitting.first }
            return fitting[(now + 1) % fitting.count]
        }
        return voices.first { $0.id == text || $0.name.lowercased() == wanted || $0.shortName.lowercased() == wanted }
            ?? voices.first { $0.name.lowercased().hasPrefix(wanted) }
    }

    // MARK: Requests

    public static func speechRequest(text: String, voiceID: String, apiKey: String) -> URLRequest {
        var components = URLComponents(string: "https://api.elevenlabs.io")!
        components.path = "/v1/text-to-speech/\(voiceID)/stream"
        components.queryItems = [URLQueryItem(name: "output_format", value: "pcm_\(sampleRate)")]
        var request = URLRequest(url: components.url!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["text": text, "model_id": modelID]
        // Short Georgian sentences are easy to mistake for something else; other languages it hears itself.
        if isGeorgian(text) { body["language_code"] = "ka" }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return request
    }

    /// The voices the user added, cloned or designed (the key may not be allowed to list them).
    public static func voicesRequest(apiKey: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/v2/voices?voice_type=non-default&page_size=100")!,
                                 timeoutInterval: 10)
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        return request
    }

    public static func parseVoices(_ data: Data) -> [Voice] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["voices"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["voice_id"] as? String, let name = item["name"] as? String else { return nil }
            let gender = (item["labels"] as? [String: Any])?["gender"] as? String
            return Voice(id: id, name: name, isFemale: gender == "female" ? true : gender == "male" ? false : nil)
        }
        .filter { voice in !suggested.contains { $0.id == voice.id } }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Failures

    /// What a refused request means, as a sentence for the user.
    public static func problem(status: Int, body: Data) -> String {
        let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        let detail = object?["detail"] as? [String: Any]
        let kinds = [detail?["status"], detail?["code"]].compactMap { $0 as? String }
        func isAny(_ names: String...) -> Bool { names.contains(where: kinds.contains) }

        if isAny("missing_permissions") {
            return "I can't speak yet: turn on Text to Speech for your API key at elevenlabs.io."
        }
        if isAny("quota_exceeded") || status == 402 {
            return "I can't speak: your ElevenLabs credits are used up, or your plan doesn't include this voice."
        }
        if isAny("voice_not_found") || status == 404 {
            return "I can't speak: ElevenLabs doesn't have that voice any more. Pick another in Blinky Settings > Voice."
        }
        switch status {
        case 401, 403: return "I can't speak: ElevenLabs didn't accept the API key. Check it in Blinky Settings > Voice."
        case 429: return "I can't speak: ElevenLabs is busy or limiting this key right now."
        default:
            let message = (detail?["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return "I can't speak: " + (message.isEmpty ? "ElevenLabs answered with an error (\(status))." : message)
        }
    }

    // MARK: Text

    /// `text` the way it should be read out: without markup, links shortened to the site, and not endless.
    public static func spoken(_ text: String, limit: Int = 900) -> String {
        var result = text
            .replacingOccurrences(of: #"https?://(?:www\.)?([^/\s]+)\S*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[`*#]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if result.count > limit {
            let start = result.prefix(limit)
            let end = start.lastIndex { ".!?…".contains($0) } ?? start.lastIndex(of: " ")
            result = end.map { String(start[...$0]) } ?? String(start)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Whether `text` is a Georgian sentence. A quarter of the letters is enough: one about "Google Chrome"
    /// and "System Settings" is mostly Latin, while an English one at most mentions a Georgian name.
    public static func isGeorgian(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        return !letters.isEmpty && letters.filter(isGeorgianLetter).count * 4 >= letters.count
    }

    static func isGeorgianLetter(_ letter: Unicode.Scalar) -> Bool {
        (0x10A0...0x10FF).contains(letter.value) || (0x1C90...0x1CBF).contains(letter.value)
    }

    // MARK: Loudness

    /// Values per second in `levels`.
    public static let levelsPerSecond = 25

    /// How loud each 1/25 s of `samples` (-1...1) is, 0...1, for his mouth.
    public static func levels(of samples: [Float]) -> [Double] {
        let window = sampleRate / levelsPerSecond
        return stride(from: 0, to: samples.count, by: window).map { start in
            let part = samples[start..<min(samples.count, start + window)]
            let power = part.reduce(0.0) { $0 + Double($1 * $1) } / Double(part.count)
            guard power > 0 else { return 0 }
            // -45 dB is a closed mouth, -12 dB wide open.
            return min(1, max(0, (10 * log10(power) + 45) / 33))
        }
    }

    public static func samples(fromPCM data: Data) -> [Float] {
        data.withUnsafeBytes { raw in
            (0..<raw.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
        }
    }
}

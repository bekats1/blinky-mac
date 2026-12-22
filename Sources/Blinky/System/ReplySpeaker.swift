import AVFoundation
import Combine
import BlinkyCore
import os

/// Blinky's voice: says the agent's replies and questions out loud when "Blinky talks" is on, one after
/// the other.
///
/// Speaks with ElevenLabs when a voice there is chosen and its key is saved. Otherwise, or when that
/// fails, the Mac speaks: with the best installed (non-novelty) voice for the language, honoring the
/// user's Spoken Content / VoiceOver voice and rate when an assistive technology is active.
@MainActor
final class ReplySpeaker: NSObject, AVSpeechSynthesizerDelegate {
    /// He starts and stops being audible.
    var onTalking: (Bool) -> Void = { _ in }
    /// ElevenLabs couldn't speak, and why. Said once until it works again.
    var onProblem: (String) -> Void = { _ in }
    /// False while the user is in the middle of a sentence: he doesn't talk over them.
    var mayTalk: () -> Bool = { true }

    /// The user types: he answers in writing, until they talk to him again.
    var isSilent = false { didSet { if isSilent, !oldValue { stop() } } }

    /// Something is being said or waits to be.
    var isBusy: Bool { worker != nil }
    private(set) var isTalking = false { didSet { if isTalking != oldValue { onTalking(isTalking) } } }
    /// What he says now or is about to.
    private var current: String?
    /// He is audible, and it is `text` that he says.
    func isSaying(_ text: String) -> Bool { isTalking && current == BlinkyVoice.spoken(text) }
    /// How loud he is right now (0...1), or nil when the Mac's voice speaks: its loudness isn't known.
    var level: Double? { player.isPlaying ? player.level : nil }

    private let settings: AppSettings
    private let synthesizer = AVSpeechSynthesizer()
    private let player = SpeechPlayer()
    private let network: URLSession
    private let key: @MainActor () -> String?
    private let log = Logger(subsystem: "app.blinky", category: "voice")
    private var queue: [String] = []
    private var worker: Task<String?, Never>?
    private var macVoiceDone: CheckedContinuation<Void, Never>?
    private var lastProblem: String?
    private var cachedVoice: (language: String, voice: AVSpeechSynthesisVoice?)?
    private var subscriptions: Set<AnyCancellable> = []

    init(settings: AppSettings, network: URLSession = URLSession(configuration: .ephemeral),
         key: @escaping @MainActor () -> String? = ReplySpeaker.savedKey) {
        self.settings = settings
        self.network = network
        self.key = key
        super.init()
        synthesizer.delegate = self

        // Turning the setting off silences a reply that is already playing.
        settings.$speakReplies
            .removeDuplicates()
            .sink { [weak self] enabled in
                if !enabled { self?.stop() }
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.cachedVoice = nil }
            .store(in: &subscriptions)
    }

    /// Says `text` after whatever he is still saying. False when replies are muted or there is nothing to say.
    @discardableResult
    func speak(_ text: String) -> Bool {
        let spoken = BlinkyVoice.spoken(text)
        guard settings.speakReplies, !isSilent, !spoken.isEmpty else { return false }
        queue.append(spoken)
        work()
        return true
    }

    private func work() {
        guard worker == nil, !queue.isEmpty else { return }
        worker = Task { [weak self] in
            while let self, !Task.isCancelled, !self.queue.isEmpty {
                let text = self.queue.removeFirst()
                self.current = text
                let problem = await self.say(text)
                guard !Task.isCancelled else { return nil }
                if let problem, problem != self.lastProblem { self.onProblem(problem) }
                self.lastProblem = problem
            }
            if !Task.isCancelled { self?.worker = nil }
            return nil
        }
    }

    /// Settings: says hello with the chosen voice, and returns what went wrong, if anything.
    func sayHello(inGeorgian: Bool) async -> String? {
        stop()
        let hello = inGeorgian ? "გამარჯობა, მე ბლინკი ვარ. რით დაგეხმარო?" : "Hi, I'm Blinky. What can I do for you?"
        let task = Task { await say(hello) }
        worker = task
        let problem = await task.value
        if worker == task {
            worker = nil
            work()
        }
        return problem
    }

    func stop() {
        queue = []
        worker?.cancel()
        worker = nil
        player.stop()
        if synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
        finishMacVoice()
        isTalking = false
    }

    /// Says one thing and returns when it has been heard, with the reason if ElevenLabs couldn't say it.
    private func say(_ text: String) async -> String? {
        var problem: String?
        if settings.blinkyVoice != BlinkyVoice.macVoiceID, let key = key() {
            do {
                try await sayWithElevenLabs(text, key: key)
                return nil
            } catch {
                guard !Task.isCancelled else { return nil }
                let heardSome = player.isPlaying
                player.stop()
                isTalking = false
                problem = (error as? SpeechProblem)?.message
                    ?? "I can't speak: ElevenLabs couldn't be reached (\(error.localizedDescription))"
                log.error("ElevenLabs speech failed: \(problem ?? "", privacy: .public)")
                if heardSome { return problem }
            }
        }
        await sayWithMacVoice(text)
        return problem
    }

    // MARK: - ElevenLabs

    private struct SpeechProblem: Error { let message: String }

    /// The voices the user added at ElevenLabs, when their key may list them.
    static func ownVoices() async -> [BlinkyVoice.Voice] {
        guard let key = savedKey(), let (data, response) = try? await URLSession.shared.data(for: BlinkyVoice.voicesRequest(apiKey: key)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return BlinkyVoice.parseVoices(data)
    }

    static func savedKey() -> String? {
        let key = KeychainStore.read(account: ScribeRealtime.keychainAccount)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return key?.isEmpty == false ? key : nil
    }

    private func sayWithElevenLabs(_ text: String, key: String) async throws {
        let request = BlinkyVoice.speechRequest(text: text, voiceID: settings.blinkyVoice, apiKey: key)
        let asked = ProcessInfo.processInfo.systemUptime
        player.stop()
        player.speed = settings.blinkyVoiceSpeed
        for try await chunk in Self.audio(for: request, on: network) {
            try Task.checkCancellation()
            player.queue(BlinkyVoice.samples(fromPCM: chunk))
            // A little in hand, so a slow moment on the network isn't heard.
            if !player.isPlaying, player.duration >= 0.2 {
                guard try begin() else { return }
                log.info("Voice: first sound after \(Int((ProcessInfo.processInfo.systemUptime - asked) * 1000)) ms")
            }
        }
        try Task.checkCancellation()
        guard player.duration > 0 else { throw SpeechProblem(message: "I can't speak: ElevenLabs sent no sound.") }
        if !player.isPlaying { guard try begin() else { return } }
        await player.waitUntilPlayed()
        try Task.checkCancellation()
        player.stop()
        isTalking = false
    }

    /// Starts the sound, unless the user has begun to speak meanwhile: then the text on screen has to do.
    private func begin() throws -> Bool {
        guard mayTalk() else {
            player.stop()
            return false
        }
        isTalking = true
        try player.start()
        return true
    }

    /// The PCM as it arrives, in pieces of about 0.1 s. Read away from the main thread.
    nonisolated private static func audio(for request: URLRequest, on network: URLSession) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached {
                do {
                    let (bytes, response) = try await network.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    var piece = Data()
                    if status != 200 {
                        for try await byte in bytes.prefix(8192) { piece.append(byte) }
                        throw SpeechProblem(message: BlinkyVoice.problem(status: status, body: piece))
                    }
                    let size = BlinkyVoice.sampleRate / 10 * 2
                    for try await byte in bytes {
                        piece.append(byte)
                        if piece.count == size {
                            continuation.yield(piece)
                            piece = Data(capacity: size)
                        }
                    }
                    if piece.count > 1 { continuation.yield(piece) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - The Mac's voice

    private func sayWithMacVoice(_ text: String) async {
        let isGeorgian = BlinkyVoice.isGeorgian(text)
        let voice = voice(for: isGeorgian ? "ka-GE" : speechLanguage)
        // Without a Georgian voice the Mac would only spell out punctuation.
        guard mayTalk(), !(isGeorgian && voice == nil) else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        // The Mac's scale is not a multiple: 0.5 is normal and about 0.6 already sounds half as fast again.
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                             AVSpeechUtteranceDefaultSpeechRate * Float(1 + (settings.blinkyVoiceSpeed - 1) * 0.4))
        utterance.prefersAssistiveTechnologySettings = true
        isTalking = true
        await withCheckedContinuation { continuation in
            macVoiceDone = continuation
            synthesizer.speak(utterance)
        }
        if !Task.isCancelled { isTalking = false }
    }

    private func finishMacVoice() {
        macVoiceDone?.resume()
        macVoiceDone = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finishMacVoice() }
    }

    /// BCP-47 language for speech: the voice locale setting, or the system language.
    private var speechLanguage: String {
        let identifier = settings.voiceLocale.trimmingCharacters(in: .whitespacesAndNewlines)
        return identifier.isEmpty
            ? AVSpeechSynthesisVoice.currentLanguageCode()
            : identifier.replacingOccurrences(of: "_", with: "-")
    }

    /// The highest-quality installed voice for `language` (exact match first, then the same
    /// base language), skipping novelty and personal voices. Cached per language.
    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let cachedVoice, cachedVoice.language == language { return cachedVoice.voice }

        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        let baseLanguage = Self.baseLanguage(of: language)
        let exact = voices.filter { $0.language.caseInsensitiveCompare(language) == .orderedSame }
        let candidates = exact.isEmpty ? voices.filter { Self.baseLanguage(of: $0.language) == baseLanguage } : exact
        let best = candidates.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: language)

        cachedVoice = (language, best)
        return best
    }

    private static func baseLanguage(of identifier: String) -> String {
        (identifier.split(separator: "-").first.map(String.init) ?? identifier).lowercased()
    }
}

import AVFoundation
import Foundation
import BlinkyCore
import os

/// Live words from ElevenLabs Scribe v3 Live, over a WebSocket.
///
/// Microphone audio is converted to 16 kHz mono 16-bit PCM and streamed in ~100 ms chunks, only while
/// the microphone hears voice (with half a second of lead-in), since ElevenLabs bills for the audio it
/// receives. The language is the user's choice (`setLanguage`, e.g. Georgian) or detected by Scribe.
/// Partial transcripts become the live words; when `SpeechListener` decides an utterance has ended it
/// calls `commitUtterance()`, and the segment's committed transcript becomes that utterance's final text.
/// A session the server ends (time limit, dropped connection) is replaced by a new one, keeping the words.
@MainActor
final class ScribeSpeechEngine: LiveSpeechEngine {
    var onText: ((String) -> Void)?
    var onFailure: ((String) -> Void)?

    private enum Tuning {
        /// How long a committed utterance waits for Scribe's final text before the live words are sent.
        static let commitAnswerDeadline: Duration = .milliseconds(2500)
        /// Connection attempts in a row that may fail before listening stops.
        static let maxConnectFailures = 3
        static let reconnectDelay: Duration = .milliseconds(600)
        /// Audio is streamed while the microphone heard voice this recently.
        static let voiceWindow: TimeInterval = 1.5
    }

    private let apiKey: String
    private var languageCode: String?
    private let session = URLSession(configuration: .ephemeral)
    private let pump = ScribeAudioPump()
    private let log = Logger(subsystem: "app.blinky", category: "speech")

    private var socket: URLSessionWebSocketTask?
    private var sessionStarted = false
    private var failedConnects = 0
    private var sink: SpeechAudioSink?
    private var transcript = ScribeTranscript()
    private var waiters: [Int: CommitWaiter] = [:]
    private var ended = false

    init(apiKey: String, languageCode: String?) {
        self.apiKey = apiKey
        self.languageCode = languageCode
    }

    /// Switches the transcription language (nil: detect it). The session is replaced, and the words of
    /// the current utterance are dropped: they were heard in the other language.
    func setLanguage(_ code: String?) {
        guard code != languageCode else { return }
        languageCode = code
        guard !ended, socket != nil else { return }
        log.info("Scribe: language switched to \(code ?? "auto", privacy: .public)")
        pump.discardPending()
        reconnect(keepingWords: false)
        publish()
    }

    // MARK: - LiveSpeechEngine

    func attach(_ sink: SpeechAudioSink) {
        guard !ended else { return }
        self.sink = sink
        sink.setConsumer(Self.consumer(pump: pump, sink: sink, voiceWindow: Tuning.voiceWindow))
        if socket == nil { connect() }
    }

    func startNextUtterance() {
        _ = commitUtterance()
    }

    /// Stops sending audio. A commit still waiting for its final text keeps the connection open until the
    /// text arrives or its deadline passes.
    func end() {
        guard !ended else { return }
        ended = true
        sink?.setConsumer(nil)
        sink = nil
        pump.setSender(nil)
        let open = Array(waiters.values)
        let socket = self.socket
        guard !open.isEmpty else {
            close(socket)
            return
        }
        Task { [self] in
            for waiter in open { _ = await waiter.wait() }
            close(socket)
        }
    }

    // MARK: - Utterances

    /// Ends the current utterance: Scribe finalizes it, and the next utterance starts empty. The task
    /// returns Scribe's final text, or nil if it didn't come in time (then the live words are used).
    func commitUtterance() -> Task<String?, Never> {
        let id = transcript.beginCommit()
        let waiter = CommitWaiter()
        if !ended, pump.commit() {
            waiters[id] = waiter
            Task { [weak self] in
                try? await Task.sleep(for: Tuning.commitAnswerDeadline)
                guard let self else {
                    waiter.resolve(nil)
                    return
                }
                if self.transcript.expire(id) {
                    self.waiters[id] = nil
                    self.log.info("Scribe: final text came too late; sent the live words")
                    waiter.resolve(nil)
                }
            }
        } else {
            // Not connected right now (reconnecting): nothing will answer this commit.
            transcript.expire(id, answerMayStillArrive: false)
            waiter.resolve(nil)
        }
        return Task { await waiter.wait() }
    }

    // MARK: - Connection

    private func connect() {
        var request = URLRequest(url: ScribeRealtime.url(languageCode: languageCode))
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        let task = session.webSocketTask(with: request)
        socket = task
        sessionStarted = false
        task.resume()
        receive(on: task)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in self?.received(result, from: task) }
        }
    }

    private func received(_ result: Result<URLSessionWebSocketTask.Message, Error>, from task: URLSessionWebSocketTask) {
        guard task === socket else { return }
        switch result {
        case .failure(let error):
            connectionLost(task, error: error)
        case .success(let message):
            if case .string(let text) = message, let parsed = ScribeRealtime.parse(text) {
                handle(parsed, from: task)
            }
            if task === socket { receive(on: task) }
        }
    }

    private func handle(_ message: ScribeRealtime.ServerMessage, from task: URLSessionWebSocketTask) {
        switch message {
        case .sessionStarted:
            sessionStarted = true
            failedConnects = 0
            if !ended { pump.setSender(Self.sender(for: task)) }
        case .partial(let text):
            transcript.receivePartial(text)
            publish()
        case .committed(let text):
            if let answer = transcript.receiveCommitted(text) {
                waiters.removeValue(forKey: answer.id)?.resolve(answer.text)
            }
            publish()
        case .error(let type, let detail):
            log.error("Scribe error \(type, privacy: .public)")
            switch ScribeRealtime.action(forError: type, message: detail) {
            case .fail(let text):
                fail(text)
            case .reconnect:
                reconnect()
            case .dropCommit:
                if let id = transcript.dropOldestCommit() { waiters.removeValue(forKey: id)?.resolve(nil) }
                publish()
            }
        case .other:
            break
        }
    }

    private func connectionLost(_ task: URLSessionWebSocketTask, error: Error) {
        guard !ended else {
            resolveAllWaiters()
            return
        }
        if let status = (task.response as? HTTPURLResponse)?.statusCode,
           let message = ScribeRealtime.handshakeFailure(status: status) {
            fail(message)
            return
        }
        failedConnects = sessionStarted ? 1 : failedConnects + 1
        log.error("Scribe connection lost: \(error.localizedDescription, privacy: .public)")
        guard failedConnects < Tuning.maxConnectFailures else {
            fail("Couldn't reach ElevenLabs (\(error.localizedDescription)). Check your internet connection and try again.")
            return
        }
        reconnect()
    }

    /// Replaces the session, keeping the words heard so far unless told otherwise.
    private func reconnect(keepingWords: Bool = true) {
        pump.setSender(nil)
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        for id in transcript.carryOverToNewSession(keepingWords: keepingWords) {
            waiters.removeValue(forKey: id)?.resolve(nil)
        }
        Task { [weak self] in
            try? await Task.sleep(for: Tuning.reconnectDelay)
            guard let self, !self.ended, self.socket == nil else { return }
            self.connect()
        }
    }

    private func fail(_ message: String) {
        resolveAllWaiters()
        guard !ended else { return }
        onFailure?(message)
    }

    private func resolveAllWaiters() {
        let open = waiters.values
        waiters = [:]
        for waiter in open { waiter.resolve(nil) }
    }

    private func publish() {
        guard !ended else { return }
        onText?(transcript.text)
    }

    private func close(_ socket: URLSessionWebSocketTask?) {
        socket?.cancel(with: .normalClosure, reason: nil)
        if self.socket === socket { self.socket = nil }
        session.finishTasksAndInvalidate()
    }

    // MARK: - Callback factories (nonisolated: they run on the audio and network threads)

    nonisolated private static func consumer(pump: ScribeAudioPump, sink: SpeechAudioSink,
                                             voiceWindow: TimeInterval) -> SpeechAudioSink.Consumer {
        { [weak sink] buffer in
            pump.consume(buffer, voiced: sink?.heardVoice(within: voiceWindow) ?? true)
        }
    }

    nonisolated private static func sender(for task: URLSessionWebSocketTask) -> @Sendable (String) -> Void {
        { [weak task] text in
            task?.send(.string(text)) { _ in } // A failed send also ends `receive`, which reconnects.
        }
    }
}

/// One committed utterance's final text, which may arrive before or after someone waits for it. Two wait when
/// the microphone goes off right after speaking: the utterance's delivery, and the connection about to close.
@MainActor
final class CommitWaiter {
    private var done = false
    private var value: String?
    private var continuations: [CheckedContinuation<String?, Never>] = []

    func resolve(_ text: String?) {
        guard !done else { return }
        done = true
        value = text
        let waiting = continuations
        continuations = []
        for continuation in waiting { continuation.resume(returning: text) }
    }

    func wait() async -> String? {
        if done { return value }
        return await withCheckedContinuation { continuation in
            if done {
                continuation.resume(returning: value)
            } else {
                continuations.append(continuation)
            }
        }
    }
}

/// Turns captured buffers into 16 kHz 16-bit PCM messages for Scribe. Audio is sent only while the
/// microphone hears voice, with the last half second before the voice started; while there is no
/// session to send to (connecting, reconnecting) up to 10 s is held and sent once there is.
/// `consume` runs on the audio tap's thread; the rest on the main actor.
final class ScribeAudioPump: @unchecked Sendable {
    private static let bytesPerSecond = ScribeRealtime.sampleRate * 2
    /// ~100 ms per message.
    private static let chunkBytes = bytesPerSecond / 10
    private static let leadInBytes = bytesPerSecond / 2
    private static let maxHeldBytes = bytesPerSecond * 10

    private let lock = NSLock()
    // Guarded by `lock`.
    private let converter = StreamingAudioConverter(
        outputFormat: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(ScribeRealtime.sampleRate),
                                    channels: 1, interleaved: true)!)
    private var send: (@Sendable (String) -> Void)?
    /// Voiced audio not sent yet.
    private var pending = Data()
    /// The most recent unvoiced audio, sent as lead-in when voice starts.
    private var leadIn = Data()
    private var streaming = false

    func setSender(_ sender: (@Sendable (String) -> Void)?) {
        lock.lock()
        send = sender
        let messages = sender == nil ? [] : drainChunks(all: !streaming)
        lock.unlock()
        for message in messages { sender?(message) }
    }

    func consume(_ buffer: AVAudioPCMBuffer, voiced: Bool) {
        lock.lock()
        guard let converted = converter.convert(buffer), let channels = converted.int16ChannelData else {
            lock.unlock()
            return
        }
        let bytes = Data(bytes: channels[0], count: Int(converted.frameLength) * 2)
        var messages: [String] = []
        if voiced {
            if !streaming {
                streaming = true
                pending.append(leadIn)
                leadIn.removeAll(keepingCapacity: true)
            }
            pending.append(bytes)
            if send != nil { messages = drainChunks(all: false) }
        } else {
            if streaming {
                streaming = false
                pending.append(bytes)
                if send != nil { messages = drainChunks(all: true) }
            } else {
                leadIn.append(bytes)
                if leadIn.count > Self.leadInBytes { leadIn.removeFirst(leadIn.count - Self.leadInBytes) }
            }
        }
        if pending.count > Self.maxHeldBytes { pending.removeFirst(pending.count - Self.maxHeldBytes) }
        let sender = send
        lock.unlock()
        for message in messages { sender?(message) }
    }

    /// Drops audio not sent yet (it was spoken in the language just switched away from).
    func discardPending() {
        lock.lock()
        pending.removeAll(keepingCapacity: true)
        leadIn.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    /// Sends what's pending with `commit: true` (100 ms of silence if nothing is). False when there is no
    /// session to send it to.
    func commit() -> Bool {
        lock.lock()
        guard let sender = send else {
            lock.unlock()
            return false
        }
        var messages = drainChunks(all: false)
        let rest = pending.isEmpty ? Data(count: Self.chunkBytes) : pending
        pending.removeAll(keepingCapacity: true)
        messages.append(ScribeRealtime.audioMessage(pcm: rest, commit: true))
        lock.unlock()
        for message in messages { sender(message) }
        return true
    }

    /// Whole chunks of `pending` as messages (every byte when `all`). Caller holds `lock`.
    private func drainChunks(all: Bool) -> [String] {
        var messages: [String] = []
        while pending.count >= Self.chunkBytes || (all && !pending.isEmpty) {
            let count = min(Self.chunkBytes, pending.count)
            messages.append(ScribeRealtime.audioMessage(pcm: pending.prefix(count), commit: false))
            pending.removeFirst(count)
        }
        return messages
    }
}

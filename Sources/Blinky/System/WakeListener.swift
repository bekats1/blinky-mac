import AVFoundation
import Foundation
import BlinkyCore
import os
import Speech

/// Listens for "Hey Blinky" while Blinky isn't listening otherwise.
///
/// Everything stays on this Mac: the sound is recognized by Apple's on-device dictation model, only while the
/// microphone hears something like a voice, and is forgotten right after. Needs macOS 26.
@MainActor
final class WakeListener {
    /// Somebody said "Hey Blinky".
    var onWake: () -> Void = {}
    /// Listening ended by itself, and why.
    var onFailure: (String) -> Void = { _ in }

    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    private(set) var isRunning = false
    /// Throws away what it hears: set while Blinky talks.
    var isHeld = false { didSet { microphone?.setHeld(isHeld) } }

    /// Music is playing: only what is louder than it is recognized.
    var isInMusic = false { didSet { if isInMusic != oldValue { microphone?.setInMusic(isInMusic) } } }
    /// How long the microphone has heard next to nothing. Nil while it is off.
    var quietFor: TimeInterval? { isRunning ? microphone?.quietFor : nil }

    private let log = Logger(subsystem: "app.blinky", category: "wake")
    private var microphone: WakeMicrophone?
    private var recognition: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// Starts listening (asking for the microphone, and downloading Apple's model, if needed).
    func start() {
        guard !isRunning, starting == nil else { return }
        #if compiler(>=6.2)
        guard #available(macOS 26, *) else { return }
        starting = Task { [weak self] in
            do {
                guard await SystemAuthorization.requestMicrophone() == .authorized else { throw SpeechListenerError.microphoneDenied }
                let format = try await WakeRecognizer.prepare()
                guard !Task.isCancelled, let self else { return }
                try self.listen(format: format)
                self.starting = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.starting = nil
                self.fail(error.localizedDescription)
            }
        }
        #endif
    }

    func stop() {
        starting?.cancel()
        starting = nil
        recognition?.cancel()
        recognition = nil
        microphone?.stop()
        microphone = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        isRunning = false
    }

    private func fail(_ message: String) {
        log.error("Wake phrase: \(message, privacy: .public)")
        stop()
        onFailure(message)
    }

    #if compiler(>=6.2)
    @available(macOS 26, *)
    private func listen(format: AVAudioFormat) throws {
        let (utterances, heard) = AsyncStream.makeStream(of: AsyncStream<SendableBuffer>.self)
        let microphone = try WakeMicrophone(format: format, utterances: heard)
        microphone.setHeld(isHeld)
        microphone.setInMusic(isInMusic)
        self.microphone = microphone
        isRunning = true
        log.info("Wake phrase: listening")

        recognition = Task { [weak self] in
            for await sound in utterances {
                let called = (try? await WakeRecognizer.callsBlinky(sound)) ?? false
                guard !Task.isCancelled else { return }
                if called {
                    self?.log.info("Wake phrase: heard")
                    self?.stop()
                    self?.onWake()
                    return
                }
            }
        }
        // Another microphone was plugged in or the one in use is gone: choose again.
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification,
                     AVCaptureSession.runtimeErrorNotification] {
            let object = name == AVCaptureSession.runtimeErrorNotification ? microphone.session : nil
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isRunning else { return }
                    self.stop()
                    self.starting = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled, let self else { return }
                        self.starting = nil
                        self.start()
                    }
                }
            })
        }
    }
    #endif
}

/// A buffer nobody else writes to once it is sent.
struct SendableBuffer: @unchecked Sendable { let buffer: AVAudioPCMBuffer }

#if compiler(>=6.2)
/// Apple's on-device dictation, told to expect "Hey Blinky".
@available(macOS 26, *)
enum WakeRecognizer {
    private static let locale = Locale(identifier: "en_US")

    private static func transcriber() -> DictationTranscriber {
        DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [],
                             reportingOptions: [.volatileResults, .alternativeTranscriptions], attributeOptions: [])
    }

    /// Makes sure the model is on this Mac, and returns the sound format it wants.
    static func prepare() async throws -> AVAudioFormat {
        let probe = transcriber()
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            try await download.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [probe]) else {
            throw SpeechListenerError.recognizerUnavailable(language: "English")
        }
        return format
    }

    /// Whether `sound`, one stretch of speech, calls Blinky. Returns as soon as it is clear.
    static func callsBlinky(_ sound: AsyncStream<SendableBuffer>) async throws -> Bool {
        let transcriber = transcriber()
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        let context = AnalysisContext()
        context.contextualStrings[.general] = WakePhrase.expected
        try await analyzer.setContext(context)

        let feeding = Task {
            do {
                if let end = try await analyzer.analyzeSequence(sound.map { AnalyzerInput(buffer: $0.buffer) }) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch {
                await analyzer.cancelAndFinishNow()
            }
        }
        defer {
            feeding.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
        // Finished pieces, each with the other ways it could have been heard.
        var finished: [(start: CMTime, guesses: [String])] = []
        for try await result in transcriber.results {
            let guesses = ([result.text] + result.alternatives).map { String($0.characters) }
            if readings(finished.map(\.guesses) + [guesses]).contains(where: { WakePhrase.isHeard(in: $0, isComplete: false) }) { return true }
            guard result.isFinal else { continue }
            // When the sound ends, pieces come a second time.
            finished.removeAll { $0.start >= result.range.start }
            finished.append((result.range.start, guesses))
        }
        if finished.count == 1, WakePhrase.isHeard(inGuesses: finished[0].guesses) { return true }
        return readings(finished.map(\.guesses)).contains { WakePhrase.isHeard(in: $0, isComplete: true) }
    }

    /// The text with each piece in its best reading, and with one piece at a time read another way.
    private static func readings(_ pieces: [[String]]) -> [String] {
        let best = pieces.map { $0.first ?? "" }
        var all = [best.joined(separator: " ")]
        for (index, guesses) in pieces.enumerated() {
            for guess in guesses.dropFirst() {
                var other = best
                other[index] = guess
                all.append(other.joined(separator: " "))
            }
        }
        return all
    }
}
#endif

/// The microphone, cut into stretches of speech (`SpeechCutter`).
final class WakeMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.blinky.wake")
    private let format: AVAudioFormat
    // Used on `queue` only.
    private let cutter: SpeechCutter
    private var isHeld = false
    private let heard = OSAllocatedUnfairLock(initialState: ProcessInfo.processInfo.systemUptime)

    var quietFor: TimeInterval { ProcessInfo.processInfo.systemUptime - heard.withLock { $0 } }

    init(format: AVAudioFormat, utterances: AsyncStream<AsyncStream<SendableBuffer>>.Continuation) throws {
        self.format = format
        cutter = SpeechCutter(utterances: utterances)
        super.init()
        guard let device = Self.device() else { throw SpeechListenerError.noInputDevice }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = format.settings
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw SpeechListenerError.noInputDevice }
        session.addInput(input)
        session.addOutput(output)
        queue.async { [session] in session.startRunning() }
    }

    /// The default microphone, unless it is a Bluetooth headset's: using that one all day would keep the
    /// headset in its low-quality call mode, so the Mac's own is used instead when there is one.
    private static func device() -> AVCaptureDevice? {
        let standard = AVCaptureDevice.default(for: .audio)
        let bluetooth: Set<Int32> = [Int32(bitPattern: kAudioDeviceTransportTypeBluetooth), Int32(bitPattern: kAudioDeviceTransportTypeBluetoothLE)]
        guard let standard, bluetooth.contains(standard.transportType) else { return standard }
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        return all.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) } ?? standard
    }

    func setHeld(_ held: Bool) {
        queue.async { [self] in
            isHeld = held
            if held { cutter.forget() }
        }
    }

    func setInMusic(_ isInMusic: Bool) {
        queue.async { [self] in cutter.isInMusic = isInMusic }
    }

    func stop() {
        queue.async { [self] in
            session.stopRunning()
            cutter.finish()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isHeld, let buffer = Self.copy(sampleBuffer, format: format) else { return }
        if cutter.hear(buffer) > SoundGuard.silence { heard.withLock { $0 = ProcessInfo.processInfo.systemUptime } }
    }

    private static func copy(_ sample: CMSampleBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}

/// Passes sound on only while `VoiceGate` is open, with a moment from before it opened. Not thread-safe.
final class SpeechCutter {
    private let utterances: AsyncStream<AsyncStream<SendableBuffer>>.Continuation
    private var gate = VoiceGate()
    private var current: AsyncStream<SendableBuffer>.Continuation?
    private var recent: [AVAudioPCMBuffer] = []
    private var recentSeconds = 0.0
    private var musicGate = VoiceOverMusicGate()

    /// Passes on only what is louder than the music.
    var isInMusic = false { didSet {
        guard isInMusic != oldValue else { return }
        forget()
        musicGate = .init()
    } }

    /// Sound kept from before a voice is noticed, so the "h" of "hey" isn't lost.
    private var lead: Double { isInMusic ? 0.3 : 0.5 }

    init(utterances: AsyncStream<AsyncStream<SendableBuffer>>.Continuation) {
        self.utterances = utterances
    }

    /// Returns how loud it was.
    @discardableResult
    func hear(_ buffer: AVAudioPCMBuffer) -> Double {
        let level = Self.level(of: buffer)
        let change = isInMusic ? musicGate.hear(level: level, seconds: Self.seconds(buffer)) : gate.hear(level: level, seconds: Self.seconds(buffer))
        if change == .opened {
            let (sound, continuation) = AsyncStream.makeStream(of: SendableBuffer.self)
            recent.forEach { continuation.yield(SendableBuffer(buffer: $0)) }
            current = continuation
            utterances.yield(sound)
        }
        current?.yield(SendableBuffer(buffer: buffer))
        recent.append(buffer)
        recentSeconds += Self.seconds(buffer)
        while let first = recent.first, recentSeconds - Self.seconds(first) >= lead {
            recentSeconds -= Self.seconds(first)
            recent.removeFirst()
        }
        if change == .closed {
            current?.finish()
            current = nil
        }
        return level
    }

    func forget() {
        current?.finish()
        current = nil
        recent = []
        recentSeconds = 0
        gate = VoiceGate()
    }

    func finish() {
        forget()
        utterances.finish()
    }

    private static func seconds(_ buffer: AVAudioPCMBuffer) -> Double { Double(buffer.frameLength) / buffer.format.sampleRate }

    /// Loudness in dB below full scale.
    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        let count = Int(buffer.frameLength)
        var sum = 0.0
        if let samples = buffer.int16ChannelData?[0] {
            for i in 0..<count { let x = Double(samples[i]) / 32768; sum += x * x }
        } else if let samples = buffer.floatChannelData?[0] {
            for i in 0..<count { let x = Double(samples[i]); sum += x * x }
        }
        return sum > 0 ? 10 * log10(sum / Double(count)) : -120
    }
}

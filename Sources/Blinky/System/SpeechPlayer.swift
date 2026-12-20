import AVFoundation
import BlinkyCore

/// Plays Blinky's voice while it is still arriving, and knows how loud it is right now.
@MainActor
final class SpeechPlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    /// Plays faster or slower at the same pitch.
    private let pace = AVAudioUnitTimePitch()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Double(BlinkyVoice.sampleRate), channels: 1)!
    private var levels: [Double] = []
    private var queuedSeconds = 0.0
    private var startedAt: Double?
    private var unplayed = 0
    /// Bumped by `stop()`, so buffers of an earlier sentence no longer count.
    private var round = 0
    private var wasInterrupted = false
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init() {
        engine.attach(node)
        engine.attach(pace)
        engine.connect(node, to: pace, format: format)
        engine.connect(pace, to: engine.mainMixerNode, format: format)
        // The output device changed: the engine has stopped itself, and what was queued is gone.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wasInterrupted = true }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// How fast to play: 1 is as recorded. Set before `start()`.
    var speed = 1.0 { didSet { pace.rate = Float(speed) } }
    /// Seconds it takes to hear what was queued since the last `stop()`.
    var duration: Double { queuedSeconds / speed }
    var isPlaying: Bool { startedAt != nil }

    func queue(_ samples: [Float]) {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        levels += BlinkyVoice.levels(of: samples)
        queuedSeconds += Double(samples.count) / Double(BlinkyVoice.sampleRate)
        unplayed += 1
        let round = self.round
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack, completionHandler: Self.completion { [weak self] in
            guard let self, self.round == round else { return }
            self.unplayed -= 1
        })
    }

    func start() throws {
        guard !isPlaying else { return }
        wasInterrupted = false
        engine.prepare()
        try engine.start()
        node.play()
        startedAt = ProcessInfo.processInfo.systemUptime
    }

    /// Returns when everything queued has been heard (or can't be any more).
    func waitUntilPlayed() async {
        guard let startedAt else { return }
        // Buffers report back when they have been heard; the clock is there in case they never do.
        while unplayed > 0, !wasInterrupted, !Task.isCancelled,
              ProcessInfo.processInfo.systemUptime < startedAt + duration + 3 {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    func stop() {
        round += 1
        node.stop()
        engine.stop()
        startedAt = nil
        levels = []
        queuedSeconds = 0
        unplayed = 0
    }

    /// How loud he is at this moment, 0...1.
    var level: Double {
        guard isPlaying, engine.isRunning, let now = node.lastRenderTime, let time = node.playerTime(forNodeTime: now) else { return 0 }
        let index = Int(Double(time.sampleTime) / time.sampleRate * Double(BlinkyVoice.levelsPerSecond))
        return levels.indices.contains(index) ? levels[index] : 0
    }

    /// Built outside the main actor: the player calls it on a thread of its own.
    nonisolated private static func completion(_ action: @escaping @MainActor @Sendable () -> Void) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        { _ in Task { @MainActor in action() } }
    }
}

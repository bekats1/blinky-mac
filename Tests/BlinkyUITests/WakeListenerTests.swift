#if compiler(>=6.2)
import AVFoundation
import XCTest
@testable import Blinky

/// Sentences spoken by the Mac's own voices, through everything after the microphone.
@available(macOS 26, *)
final class WakeListenerTests: XCTestCase {
    private func samples(of text: String, voice: String, format: AVAudioFormat) throws -> [Int16] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wake-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", file.path, text]
        say.standardError = FileHandle.nullDevice
        try say.run()
        say.waitUntilExit()
        guard let audio = try? AVAudioFile(forReading: file), audio.length > 0 else { throw XCTSkip("no voice \(voice)") }
        let spoken = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
        try audio.read(into: spoken)

        let converted = try XCTUnwrap(StreamingAudioConverter(outputFormat: format).convert(spoken))
        let voiceSamples = try XCTUnwrap(converted.int16ChannelData)[0]
        return (0..<Int(converted.frameLength)).map { voiceSamples[$0] }
    }

    /// Whether he wakes for `text`, said in a quiet but not silent room.
    private func wakes(_ text: String, voice: String) async throws -> Bool {
        let format = try await WakeRecognizer.prepare()
        let quiet = { Int16.random(in: -15...15) }
        let pause = Int(format.sampleRate)
        let spoken = try samples(of: text, voice: voice, format: format)
        return try await wakes((0..<pause).map { _ in quiet() } + spoken.map { $0 &+ quiet() } + (0..<pause * 3 / 2).map { _ in quiet() },
                               isInMusic: false, format: format)
    }

    /// Whether he wakes while a song with chords, a beat and a singer plays. `level` is its loudness, the user's being about 1.
    private func wakesInMusic(_ text: String?, at second: Double, voice: String, level: Double, singer singerLevel: Double = 0.6) async throws -> Bool {
        let format = try await WakeRecognizer.prepare()
        let rate = format.sampleRate
        let singer = try samples(of: "I walk along the river when the lights are low, and I sing for you until the morning comes. Dancing all night, don't let me go, hey, don't you know.",
                                 voice: "Samantha", format: format)
        let user = try text.map { try samples(of: $0, voice: voice, format: format) } ?? []
        let chords = [[220.0, 277.2, 329.6], [196.0, 246.9, 293.7], [174.6, 220.0, 261.6], [196.0, 246.9, 293.7]]
        let start = Int(second * rate)
        let mixed = (0..<Int(14 * rate)).map { i -> Int16 in
            let t = Double(i) / rate
            let chord = chords[Int(t / 2) % 4].reduce(0) { $0 + sin(2 * .pi * $1 * t) + 0.4 * sin(4 * .pi * $1 * t) } * 900
            let beat = t.truncatingRemainder(dividingBy: 0.5)
            let drum = sin(2 * .pi * 60 * beat) * exp(-beat * 18) * 6000 + Double.random(in: -1...1) * exp(-beat * 60) * 2500
            let song = chord + drum + Double(singer[i % singer.count]) * singerLevel
            let said = i >= start && i - start < user.count ? Double(user[i - start]) : 0
            return Int16(max(-32000, min(32000, song * level + said)))
        }
        return try await wakes(mixed, isInMusic: true, format: format)
    }

    private func wakes(_ samples: [Int16], isInMusic: Bool, format: AVAudioFormat) async throws -> Bool {
        let (utterances, heard) = AsyncStream.makeStream(of: AsyncStream<SendableBuffer>.self)
        let cutter = SpeechCutter(utterances: heard)
        cutter.isInMusic = isInMusic
        let step = Int(format.sampleRate / 50)
        for start in stride(from: 0, to: samples.count - step, by: step) {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(step))!
            buffer.frameLength = AVAudioFrameCount(step)
            for i in 0..<step { buffer.int16ChannelData![0][i] = samples[start + i] }
            cutter.hear(buffer)
        }
        cutter.finish()
        for await sound in utterances where try await WakeRecognizer.callsBlinky(sound) { return true }
        return false
    }

    override func setUp() async throws {
        do { _ = try await WakeRecognizer.prepare() } catch { throw XCTSkip("no dictation model: \(error.localizedDescription)") }
    }

    func testHeyBlinkyWakesHim() async throws {
        for (text, voice) in [("Hey Blinky", "Samantha"), ("Hey Blinky, open my mail", "Daniel"), ("Hey Blinky", "Rishi"), ("Hey Blinky", "Tessa")] {
            let woke = try await wakes(text, voice: voice)
            XCTAssertTrue(woke, "\(voice): \(text)")
        }
    }

    func testHeyBlinkyWakesHimOverMusic() async throws {
        for (voice, second, singer) in [("Daniel", 2.3, 0.0), ("Samantha", 5.6, 0), ("Rishi", 5.6, 0.6), ("Tessa", 2.3, 0.6)] {
            let woke = try await wakesInMusic("Hey Blinky", at: second, voice: voice, level: 0.1, singer: singer)
            XCTAssertTrue(woke, "\(voice) at \(second), singer \(singer)")
        }
    }

    func testASongDoesNotWakeHim() async throws {
        for level in [0.3, 1] {
            let woke = try await wakesInMusic(nil, at: 0, voice: "Daniel", level: level)
            XCTAssertFalse(woke, "level \(level)")
        }
    }

    func testOtherTalkDoesNot() async throws {
        for (text, voice) in [("Hey dad, how are you", "Samantha"), ("Hey, don't do that", "Daniel"), ("Hey Nikki", "Samantha"),
                              ("Hey, stop blinking", "Daniel"), ("The light is blinky", "Samantha"), ("Hey, pinky promise", "Daniel")] {
            let woke = try await wakes(text, voice: voice)
            XCTAssertFalse(woke, "\(voice): \(text)")
        }
    }
}
#endif

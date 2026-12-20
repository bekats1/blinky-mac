import AVFoundation
import XCTest
import BlinkyCore
@testable import Blinky

/// Plays silent audio from a made-up server through the real player.
@MainActor
final class ReplySpeakerTests: XCTestCase {
    private var settings: AppSettings!
    private var speaker: ReplySpeaker!
    private var events: [String] = []

    override func setUp() async throws {
        let engine = AVAudioEngine()
        let channels = withExtendedLifetime(engine) { engine.outputNode.outputFormat(forBus: 0).channelCount }
        try XCTSkipIf(channels == 0, "no audio output")
        let suite = "app.blinky.tests.voice"
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        settings.speakReplies = true
        settings.blinkyVoiceSpeed = 1
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeVoiceServer.self]
        speaker = ReplySpeaker(settings: settings, network: URLSession(configuration: configuration), key: { "key" })
        speaker.onTalking = { [weak self] in self?.events.append($0 ? "talks" : "quiet") }
        speaker.onProblem = { [weak self] in self?.events.append($0) }
        FakeVoiceServer.reply = (200, Data(count: BlinkyVoice.sampleRate)) // Half a second.
        events = []
    }

    private func wait(upTo seconds: Double, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testSilentWhileTheUserTypes() async {
        XCTAssertTrue(speaker.speak("One."))
        await wait(upTo: 2) { events.contains("talks") }
        speaker.isSilent = true
        XCTAssertFalse(speaker.isTalking, "stops in the middle of a word")
        XCTAssertFalse(speaker.speak("Two."), "told that nobody hears it, the reply stays up to be read")
        XCTAssertFalse(speaker.isBusy)
        speaker.isSilent = false
        XCTAssertTrue(speaker.speak("Three."))
        speaker.stop()
    }

    func testSaysOneThingAfterAnother() async {
        let start = Date()
        XCTAssertTrue(speaker.speak("პირველი"))
        XCTAssertTrue(speaker.speak("მეორე"))
        await wait(upTo: 8) { events.count == 4 }
        XCTAssertEqual(events, ["talks", "quiet", "talks", "quiet"])
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(elapsed, 0.95, "each is heard to its end")
        XCTAssertLessThan(elapsed, 4, "without waiting for the fallback clock")
    }

    func testTalksAsFastAsAskedAndHisMouthKeepsUp() async {
        // A second of quiet, then a second of sound.
        // Alternating samples are 12 kHz: loud to the meter, hardly audible.
        let loud = (0..<BlinkyVoice.sampleRate).flatMap { i in
            withUnsafeBytes(of: Int16(i % 2 == 0 ? 2500 : -2500).littleEndian, Array.init)
        }
        FakeVoiceServer.reply = (200, Data(count: BlinkyVoice.sampleRate * 2) + Data(loud))
        settings.blinkyVoiceSpeed = 1.8
        speaker.speak("სწრაფად")
        await wait(upTo: 4) { speaker.isTalking }
        let start = Date()
        var opened: Double?
        await wait(upTo: 6) {
            if opened == nil, (speaker.level ?? 0) > 0.3 { opened = Date().timeIntervalSince(start) }
            return !speaker.isTalking
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(elapsed, 0.9)
        XCTAssertLessThan(elapsed, 1.7, "two seconds of sound take about 1.1")
        XCTAssertEqual(opened ?? 0, 1 / 1.8, accuracy: 0.25, "the mouth opens when the sound is heard")
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: "app.blinky.tests.voice")!).blinkyVoiceSpeed, 1.8, "remembered")
    }

    func testStopsAtOnceAndSpeaksAgain() async {
        speaker.speak("გრძელი")
        speaker.speak("აღარ ითქმება")
        await wait(upTo: 4) { speaker.isTalking }
        speaker.stop()
        XCTAssertEqual(events, ["talks", "quiet"])
        try? await Task.sleep(for: .seconds(0.8))
        XCTAssertEqual(events, ["talks", "quiet"], "the rest was dropped")
        speaker.speak("ისევ")
        await wait(upTo: 4) { events.count == 4 }
        XCTAssertEqual(events, ["talks", "quiet", "talks", "quiet"])
    }

    func testStaysQuietWhileTheUserSpeaksOrRepliesAreOff() async {
        speaker.mayTalk = { false }
        speaker.speak("არა")
        try? await Task.sleep(for: .seconds(0.4))
        XCTAssertEqual(events, [])
        settings.speakReplies = false
        XCTAssertFalse(speaker.speak("არა"))
    }

    func testAProblemIsToldOnce() async {
        speaker.mayTalk = { false } // Keeps the Mac's voice from filling in.
        FakeVoiceServer.reply = (401, Data(#"{"detail":{"status":"missing_permissions"}}"#.utf8))
        speaker.speak("ერთი")
        speaker.speak("ორი")
        await wait(upTo: 4) { !events.isEmpty }
        try? await Task.sleep(for: .seconds(0.3))
        XCTAssertEqual(events, ["I can't speak yet: turn on Text to Speech for your API key at elevenlabs.io."])
    }
}

private final class FakeVoiceServer: URLProtocol {
    nonisolated(unsafe) static var reply: (status: Int, body: Data) = (200, Data())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

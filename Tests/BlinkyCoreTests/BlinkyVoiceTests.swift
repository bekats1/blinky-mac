import XCTest
@testable import BlinkyCore

final class BlinkyVoiceTests: XCTestCase {
    func testTheRequestAsksForGeorgianOnlyWhenTheTextIs() throws {
        func body(_ text: String) throws -> [String: String] {
            let request = BlinkyVoice.speechRequest(text: text, voiceID: "abc", apiKey: "k")
            XCTAssertEqual(request.url?.absoluteString, "https://api.elevenlabs.io/v1/text-to-speech/abc/stream?output_format=pcm_24000")
            XCTAssertEqual(request.value(forHTTPHeaderField: "xi-api-key"), "k")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
        }
        XCTAssertEqual(try body("გავხსენი Safari."), ["text": "გავხსენი Safari.", "model_id": "eleven_v4_turbo", "language_code": "ka"])
        XCTAssertNil(try body("I opened Safari.")["language_code"])
        XCTAssertFalse(BlinkyVoice.isGeorgian("12:30"))
    }

    func testFailuresSayWhatToDo() {
        func problem(_ status: Int, _ kind: String, _ message: String = "") -> String {
            BlinkyVoice.problem(status: status, body: Data(#"{"detail":{"status":"\#(kind)","message":"\#(message)"}}"#.utf8))
        }
        XCTAssertTrue(problem(401, "missing_permissions").contains("turn on Text to Speech"))
        XCTAssertTrue(problem(401, "quota_exceeded").contains("credits"))
        XCTAssertTrue(problem(401, "invalid_api_key").contains("didn't accept the API key"))
        XCTAssertTrue(problem(400, "voice_not_found").contains("Pick another"))
        XCTAssertEqual(problem(500, "oops", "Something broke."), "I can't speak: Something broke.")
        XCTAssertEqual(BlinkyVoice.problem(status: 503, body: Data("<html>".utf8)), "I can't speak: ElevenLabs answered with an error (503).")
    }

    func testTextIsTidiedForTheEar() {
        XCTAssertEqual(BlinkyVoice.spoken("  Done: **see** `notes`\nat https://www.apple.com/mac?x=1 now "), "Done: see notes at apple.com now")
        XCTAssertEqual(BlinkyVoice.spoken("One two. Three four five", limit: 14), "One two.")
        XCTAssertEqual(BlinkyVoice.spoken("\n "), "")
    }

    func testVoicesAreSortedWithoutTheSuggestedOnes() {
        let known = BlinkyVoice.suggested[0].id
        let data = Data(#"{"voices":[{"voice_id":"2","name":"Zoe"},{"voice_id":"1","name":"anna"},{"voice_id":"\#(known)","name":"G"},{"name":"x"}]}"#.utf8)
        XCTAssertEqual(BlinkyVoice.parseVoices(data).map(\.name), ["anna", "Zoe"])
        XCTAssertEqual(BlinkyVoice.parseVoices(Data("no".utf8)), [])
    }

    func testLoudness() {
        let window = BlinkyVoice.sampleRate / BlinkyVoice.levelsPerSecond
        let tone = (0..<window).map { 0.4 * sin(Float($0) * 0.2) }
        let levels = BlinkyVoice.levels(of: [Float](repeating: 0, count: window) + tone + [0.4])
        XCTAssertEqual(levels.count, 3)
        XCTAssertEqual(levels[0], 0)
        XCTAssertGreaterThan(levels[1], 0.9)
        XCTAssertEqual(BlinkyVoice.samples(fromPCM: Data([0x00, 0x40, 0x00, 0xC0, 0x01])), [0.5, -0.5])
    }

    func testTheShortcutInterruptsHim() {
        XCTAssertEqual(PetShortcut.action(isListening: true, petIsVisible: true, isTalking: true), .interrupt)
    }
}

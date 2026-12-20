import Foundation
@testable import BlinkyCore
import XCTest

final class ScribeRealtimeTests: XCTestCase {
    // MARK: - URL and messages

    func testURLAsksForTheRealtimeModelWithManualCommitsAndNoLanguage() throws {
        let url = ScribeRealtime.url()
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "wss")
        XCTAssertEqual(components.host, "api.elevenlabs.io")
        XCTAssertEqual(components.path, "/v1/speech-to-text/realtime")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["model_id"], "scribe_v3_live")
        XCTAssertEqual(query["audio_format"], "pcm_16000")
        XCTAssertEqual(query["commit_strategy"], "manual")
        XCTAssertEqual(query["no_verbatim"], "true")
        XCTAssertNil(query["language_code"], "no language: Scribe detects English, Georgian…")
    }

    func testURLCarriesTheChosenLanguage() throws {
        let url = ScribeRealtime.url(languageCode: ScribeLanguage.georgian.code)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "language_code" }?.value, "kat")
        XCTAssertEqual(items.first { $0.name == "model_id" }?.value, "scribe_v3_live")
    }

    func testScribeLanguages() {
        XCTAssertEqual(ScribeLanguage.georgian.code, "kat")
        XCTAssertEqual(ScribeLanguage.english.code, "eng")
        XCTAssertNil(ScribeLanguage.auto.code)
        XCTAssertEqual(ScribeLanguage.georgian.shortLabel, "KA")
        XCTAssertEqual(ScribeLanguage.english.shortLabel, "EN")
        XCTAssertEqual(ScribeLanguage.georgian.toggled, .english)
        XCTAssertEqual(ScribeLanguage.english.toggled, .georgian)
        XCTAssertEqual(ScribeLanguage.auto.toggled, .english)
        XCTAssertEqual(ScribeLanguage(rawValue: "georgian"), .georgian)
    }

    func testSwitchingLanguageDropsTheWordsHeardInTheOldOne() {
        var transcript = ScribeTranscript()
        XCTAssertNil(transcript.receiveCommitted("garbled"))
        transcript.receivePartial("more garbled")
        let id = transcript.beginCommit()
        transcript.receivePartial("still garbled")
        XCTAssertEqual(transcript.carryOverToNewSession(keepingWords: false), [id])
        XCTAssertEqual(transcript.text, "")
        transcript.receivePartial("გამარჯობა")
        XCTAssertEqual(transcript.text, "გამარჯობა")
    }

    func testAudioMessage() throws {
        let pcm = Data([0x01, 0x00, 0xFF, 0x7F])
        let json = ScribeRealtime.audioMessage(pcm: pcm, commit: true)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(object["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(object["audio_base_64"] as? String, pcm.base64EncodedString())
        XCTAssertEqual(object["commit"] as? Bool, true)
        XCTAssertEqual(object["sample_rate"] as? Int, 16_000)
        XCTAssertEqual((try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(ScribeRealtime.audioMessage(pcm: pcm, commit: false).utf8)) as? [String: Any]))["commit"] as? Bool, false)
    }

    func testParsesServerMessages() {
        XCTAssertEqual(ScribeRealtime.parse(#"{"message_type":"session_started","session_id":"s1","config":{}}"#), .sessionStarted)
        XCTAssertEqual(ScribeRealtime.parse(#"{"message_type":"partial_transcript","text":"გამარჯობა"}"#), .partial("გამარჯობა"))
        XCTAssertEqual(ScribeRealtime.parse(#"{"message_type":"committed_transcript","text":"Open Safari."}"#), .committed("Open Safari."))
        XCTAssertEqual(ScribeRealtime.parse(#"{"message_type":"auth_error","error":"Invalid API key"}"#),
                       .error(type: "auth_error", message: "Invalid API key"))
        XCTAssertEqual(ScribeRealtime.parse(#"{"message_type":"committed_transcript_with_timestamps","text":"x"}"#),
                       .other("committed_transcript_with_timestamps"))
        XCTAssertNil(ScribeRealtime.parse("not json"))
        XCTAssertNil(ScribeRealtime.parse(#"{"text":"no type"}"#))
    }

    func testErrorActions() {
        XCTAssertEqual(ScribeRealtime.action(forError: "auth_error", message: ""), .fail(ScribeRealtime.missingOrRejectedKey))
        XCTAssertNotNil(ScribeRealtime.action(forError: "quota_exceeded", message: "").failureMessage)
        XCTAssertEqual(ScribeRealtime.action(forError: "session_time_limit_exceeded", message: ""), .reconnect)
        XCTAssertEqual(ScribeRealtime.action(forError: "commit_throttled", message: ""), .dropCommit)
        XCTAssertEqual(ScribeRealtime.action(forError: "insufficient_audio_activity", message: ""), .dropCommit)
        XCTAssertEqual(ScribeRealtime.action(forError: "transcriber_error", message: "boom"),
                       .fail("ElevenLabs couldn't transcribe: boom"))
        XCTAssertEqual(ScribeRealtime.action(forError: "input_error", message: " "),
                       .fail("ElevenLabs couldn't transcribe (input_error)."))
    }

    func testHandshakeFailures() {
        XCTAssertEqual(ScribeRealtime.handshakeFailure(status: 401), ScribeRealtime.missingOrRejectedKey)
        XCTAssertEqual(ScribeRealtime.handshakeFailure(status: 403), ScribeRealtime.missingOrRejectedKey)
        XCTAssertNotNil(ScribeRealtime.handshakeFailure(status: 429))
        XCTAssertNil(ScribeRealtime.handshakeFailure(status: 500), "other failures are retried")
    }

    func testElevenLabsVoiceAccuracy() {
        XCTAssertEqual(VoiceAccuracy(rawValue: "elevenLabs"), .elevenLabs)
        XCTAssertTrue(VoiceAccuracy.elevenLabs.sendsAudioToCloud)
        XCTAssertFalse(VoiceAccuracy.best.sendsAudioToCloud)
        XCTAssertFalse(VoiceAccuracy.appleOnly.sendsAudioToCloud)
    }

    // MARK: - Transcript

    func testPartialsAreTheLiveWords() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("Open")
        transcript.receivePartial(" Open Safari ")
        XCTAssertEqual(transcript.text, "Open Safari")
    }

    func testACommitIsAnsweredWithTheFinalTextAndTheNextUtteranceStartsEmpty() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("გახსენი საფარი")
        let id = transcript.beginCommit()
        XCTAssertEqual(transcript.text, "")
        XCTAssertTrue(transcript.isAwaitingCommit)

        // Partials before the answer still describe the committed segment.
        transcript.receivePartial("გახსენი საფარი")
        XCTAssertEqual(transcript.text, "")

        let answer = transcript.receiveCommitted("გახსენი Safari.")
        XCTAssertEqual(answer?.id, id)
        XCTAssertEqual(answer?.text, "გახსენი Safari.")
        XCTAssertFalse(transcript.isAwaitingCommit)

        transcript.receivePartial("new tab")
        XCTAssertEqual(transcript.text, "new tab")
    }

    func testServerCommitsStayInTheUtteranceAndPrefixItsFinalText() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("open the first")
        XCTAssertNil(transcript.receiveCommitted("Open the first"))
        transcript.receivePartial("email")
        XCTAssertEqual(transcript.text, "Open the first email")

        let id = transcript.beginCommit()
        let answer = transcript.receiveCommitted("email.")
        XCTAssertEqual(answer?.id, id)
        XCTAssertEqual(answer?.text, "Open the first email.")
    }

    func testCommitsAreAnsweredInOrder() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("one")
        let first = transcript.beginCommit()
        let second = transcript.beginCommit()
        XCTAssertEqual(transcript.receiveCommitted("One.")?.id, first)
        XCTAssertEqual(transcript.receiveCommitted("Two.")?.id, second)
    }

    func testAnExpiredCommitsLateAnswerIsDropped() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("hello")
        let id = transcript.beginCommit()
        XCTAssertTrue(transcript.expire(id))
        XCTAssertFalse(transcript.expire(id), "already gone")

        transcript.receivePartial("next words")
        XCTAssertEqual(transcript.text, "next words", "live words resume once the commit is given up")
        XCTAssertNil(transcript.receiveCommitted("Hello."), "the late answer isn't a new segment")
        XCTAssertEqual(transcript.text, "next words")
    }

    func testADroppedCommitExpectsNoAnswer() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("hi")
        let id = transcript.beginCommit()
        XCTAssertEqual(transcript.dropOldestCommit(), id)
        XCTAssertNil(transcript.dropOldestCommit())
        // A later server commit counts again.
        XCTAssertNil(transcript.receiveCommitted("Later words"))
        XCTAssertEqual(transcript.text, "Later words")
    }

    func testANewSessionKeepsTheWordsAndGivesUpWaitingCommits() {
        var transcript = ScribeTranscript()
        transcript.receivePartial("first")
        let id = transcript.beginCommit()
        transcript.receivePartial("ignored while waiting")
        XCTAssertEqual(transcript.carryOverToNewSession(), [id])
        XCTAssertFalse(transcript.isAwaitingCommit)

        transcript.receivePartial("second part")
        XCTAssertEqual(transcript.carryOverToNewSession(), [])
        XCTAssertEqual(transcript.text, "second part", "the old session's words stay")
        transcript.receivePartial("more")
        XCTAssertEqual(transcript.text, "second part more")
    }
}

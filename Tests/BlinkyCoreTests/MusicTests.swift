import XCTest
@testable import BlinkyCore

final class SoundGuardTests: XCTestCase {
    private let song: Set<Int32> = [10]

    /// Runs `seconds` of the same situation, four looks a second, and returns what changed first and when.
    private func run(_ sound: inout SoundGuard, from start: Double, for seconds: Double, sources: Set<Int32>, listening: Bool = true, resting: Bool = false,
                     speaking: Bool = false, talking: Bool = false, quietFor: Double? = nil) -> (SoundGuard.Change, Double)? {
        for step in 0...Int(seconds * 4) {
            let now = start + Double(step) / 4
            if let change = sound.update(.init(now: now, sources: sources, isListening: listening, isResting: resting, isSpeaking: speaking,
                                               isBlinkyTalking: talking, quietFor: quietFor)) { return (change, now - start) }
        }
        return nil
    }

    func testRestsWhenASongStartsAndListensAgainAfterIt() {
        var sound = SoundGuard()
        XCTAssertNil(run(&sound, from: 0, for: 5, sources: []))
        XCTAssertFalse(sound.ignoresWords)
        let rest = run(&sound, from: 6, for: 5, sources: song)
        XCTAssertEqual(rest?.0, .rest)
        XCTAssertEqual(rest?.1 ?? 0, 2, accuracy: 0.3)
        XCTAssertTrue(sound.ignoresWords)
        XCTAssertNil(run(&sound, from: 9, for: 200, sources: song, listening: false, resting: true, quietFor: 0))
        let resume = run(&sound, from: 210, for: 5, sources: [], listening: false, resting: true)
        XCTAssertEqual(resume?.0, .resume)
        XCTAssertEqual(resume?.1 ?? 0, 2.5, accuracy: 0.3)
        XCTAssertFalse(sound.ignoresWords)
    }

    func testPartsOfMacOSAreNoMusic() {
        for service in ["/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd", "/usr/sbin/systemsoundserverd",
                        "/Runtimes/iOS.simruntime/Contents/Resources/RuntimeRoot/System/Library/Frameworks/AudioToolbox.framework/systemsoundserver-simd"] {
            XCTAssertFalse(SoundGuard.canPlayMusic(service), service)
        }
        for player in ["/System/Applications/Music.app/Contents/MacOS/Music", "/Applications/Spotify.app/Contents/MacOS/Spotify", "",
                       "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU"] {
            XCTAssertTrue(SoundGuard.canPlayMusic(player), player)
        }
    }

    func testTheFirstWordsOfASongAreNotTheUsers() {
        var sound = SoundGuard()
        _ = run(&sound, from: 0, for: 1, sources: [])
        _ = run(&sound, from: 2, for: 0, sources: song)
        XCTAssertTrue(sound.ignoresWords)
    }

    func testANotificationDoesNotStopHim() {
        var sound = SoundGuard()
        _ = run(&sound, from: 0, for: 1, sources: [])
        XCTAssertNil(run(&sound, from: 2, for: 1, sources: song))
        XCTAssertTrue(sound.ignoresWords)
        XCTAssertNil(run(&sound, from: 3.25, for: 0, sources: []))
        XCTAssertFalse(sound.ignoresWords)
    }

    func testASentenceThatHadBegunIsFinished() {
        var sound = SoundGuard()
        _ = run(&sound, from: 0, for: 1, sources: [])
        XCTAssertNil(run(&sound, from: 2, for: 6, sources: song, speaking: true))
        XCTAssertFalse(sound.ignoresWords)
        XCTAssertTrue(sound.wantsQuiet)
        sound.heardRequest(now: 8)
        XCTAssertEqual(run(&sound, from: 8, for: 5, sources: song)?.0, .rest)
    }

    func testCalledOverMusicHeTakesOneRequest() {
        var sound = SoundGuard()
        _ = run(&sound, from: 0, for: 5, sources: song, listening: false, resting: true, quietFor: 0)
        sound.called(now: 6)
        XCTAssertTrue(sound.wantsQuiet)
        XCTAssertNil(run(&sound, from: 6, for: 3, sources: song))
        XCTAssertNil(run(&sound, from: 9, for: 3, sources: song, speaking: true))
        sound.heardRequest(now: 12)
        XCTAssertNil(run(&sound, from: 12, for: 6, sources: song, talking: true), "his own answer isn't the user's silence")
        let rest = run(&sound, from: 18.25, for: 8, sources: song)
        XCTAssertEqual(rest?.0, .rest)
        XCTAssertEqual(rest?.1 ?? 0, 4.75, accuracy: 0.3)
        XCTAssertFalse(sound.wantsQuiet)
    }

    func testCalledAndSilentOrSungOver() {
        var sound = SoundGuard()
        _ = run(&sound, from: 0, for: 5, sources: song, listening: false, resting: true, quietFor: 0)
        sound.called(now: 6)
        XCTAssertEqual(run(&sound, from: 6, for: 20, sources: song)?.1 ?? 0, 8, accuracy: 0.3)
        sound.called(now: 40)
        XCTAssertEqual(run(&sound, from: 40, for: 60, sources: song, speaking: true)?.1 ?? 0, 25, accuracy: 0.3)
    }

    func testAnAppWithSilentSoundDoesNotKeepHimFromListening() {
        var sound = SoundGuard()
        _ = run(&sound, from: 0, for: 5, sources: song)
        XCTAssertEqual(run(&sound, from: 6, for: 1, sources: song, listening: false, resting: true, quietFor: 11)?.0, .resume)
        XCTAssertNil(run(&sound, from: 8, for: 30, sources: song))
        XCTAssertFalse(sound.ignoresWords)
        // Another app plays, or the first one after it had turned its sound off.
        XCTAssertEqual(run(&sound, from: 40, for: 5, sources: [10, 11])?.0, .rest)
        var again = SoundGuard()
        _ = run(&again, from: 0, for: 5, sources: song)
        _ = run(&again, from: 6, for: 0, sources: song, listening: false, resting: true, quietFor: 11)
        _ = run(&again, from: 7, for: 3, sources: [])
        XCTAssertEqual(run(&again, from: 11, for: 5, sources: song)?.0, .rest)
    }
}

final class MusicCommandTests: XCTestCase {
    private func key(_ text: String, isPlaying: Bool = true, wasPlaying: Bool = true, isBusy: Bool = false) -> MediaKey? {
        MusicCommand.of(text, isPlaying: isPlaying, wasPlaying: wasPlaying, isBusy: isBusy)?.key
    }

    func testEnglishAndGeorgian() {
        for text in ["Pause the music.", "stop the music", "Pause", "Please pause the song", "გააჩერე მუსიკა.", "მუსიკა გამორთე", "დააპაუზე"] {
            XCTAssertEqual(key(text), .playPause, text)
        }
        for text in ["Next song", "Skip this song.", "next", "შემდეგი სიმღერა", "შემდეგი სიმღერა ჩართე", "სიმღერა გადართე"] { XCTAssertEqual(key(text), .next, text) }
        for text in ["Previous song", "წინა სიმღერა", "ჩართე წინა სიმღერა"] { XCTAssertEqual(key(text), .previous, text) }
        for text in ["Turn it up", "volume up", "აუწიე ხმას", "ხმას ცოტა აუწიე", "ცოტა აუწიე ხმას"] { XCTAssertEqual(key(text), .volumeUp, text) }
        for text in ["Turn down the music a bit", "ხმას დაუწიე"] { XCTAssertEqual(key(text), .volumeDown, text) }
    }

    /// The play key is a switch: it must never do the opposite of what was asked.
    func testPlayKeyOnlyWhenItDoesWhatWasAsked() {
        XCTAssertNil(key("pause the music", isPlaying: false))
        XCTAssertNil(key("resume the music", isPlaying: true))
        XCTAssertEqual(key("resume the music", isPlaying: false), .playPause)
        XCTAssertEqual(key("გააგრძელე მუსიკა", isPlaying: false), .playPause)
        XCTAssertNil(key("resume the music", isPlaying: false, wasPlaying: false))
        XCTAssertNil(key("next", isPlaying: false), "could be anything when nothing plays")
    }

    func testPausedPlayerNeedsNoWebsite() {
        for text in ["Play.", "play music", "Play the music", "ჩართე მუსიკა", "მუსიკა ჩამირთე", "დაუკარი"] {
            XCTAssertEqual(key(text, isPlaying: false), .playPause, text)
            XCTAssertNil(key(text, isPlaying: true), text)
            XCTAssertNil(key(text, isPlaying: false, wasPlaying: false), text)
        }
        for isPlaying in [true, false] {
            for text in ["Next song on YT Music.", "next song", "იუთუბზე შემდეგი სიმღერა"] { XCTAssertEqual(key(text, isPlaying: isPlaying), .next, text) }
            for text in ["previous song on YouTube Music", "წინა სიმღერა"] { XCTAssertEqual(key(text, isPlaying: isPlaying), .previous, text) }
        }
        XCTAssertEqual(key("previous"), .previous)
        XCTAssertEqual(key("pause the music on Spotify"), .playPause)
        XCTAssertNil(key("play music on Spotify", isPlaying: false), "another player may have been the last one")
    }

    func testOtherRequestsGoToTheModel() {
        for text in ["play some jazz on YT Music", "play some music", "ჩამირთე რამე მუსიკა", "pause the music and open my mail", "stop the timer", "next meeting", "next page"] {
            XCTAssertNil(key(text), text)
            XCTAssertNil(key(text, isPlaying: false), text)
        }
        XCTAssertNil(key("stop", isBusy: true), "for him, not for the music")
        XCTAssertEqual(key("stop the music", isBusy: true), .playPause)
    }

    func testMediaKeysAreKeys() {
        XCTAssertEqual(KeyCodes.canonicalKey("PlayPause"), "playpause")
        XCTAssertEqual(KeyCodes.canonicalKey("play/pause"), "playpause")
        XCTAssertEqual(KeyCodes.canonicalKey("volumeup"), "volumeup")
        XCTAssertNil(KeyCodes.keyCode(for: "playpause"))
        for line in ["playpause", "key playpause", "key pause"] {
            XCTAssertEqual(ActionParser.parse(line: line), .action(.key([KeyCombo(key: "playpause")])), line)
        }
    }
}

final class VoiceOverMusicTests: XCTestCase {
    func testOnlyWhatIsLouderThanTheSong() {
        var gate = VoiceOverMusicGate()
        func changes(_ level: Double, _ seconds: Double) -> [VoiceGate.Change] {
            (0..<Int(seconds * 50)).compactMap { gate.hear(level: level + ($0 % 25 < 5 ? 3 : 0), seconds: 0.02) }
        }
        XCTAssertEqual(changes(-30, 8), [])
        XCTAssertEqual(changes(-15, 0.8), [.opened])
        XCTAssertEqual(changes(-30, 1), [.closed])
        // A louder part of the song isn't a voice for long.
        XCTAssertLessThanOrEqual(changes(-15, 20).count, 6)
        XCTAssertEqual(changes(-15, 5), [])
    }

    func testTwoWordsHeardAsOne() {
        XCTAssertTrue(WakePhrase.isHeard(inGuesses: ["Hey", "Hey", "Blinky", "Hey dad"]))
        XCTAssertFalse(WakePhrase.isHeard(inGuesses: ["Hey", "Hey dad"]))
        XCTAssertFalse(WakePhrase.isHeard(inGuesses: ["Blinky"]))
    }
}

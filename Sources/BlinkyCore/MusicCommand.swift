import Foundation

/// The keys for music and sound on a keyboard's top row. They reach whatever is playing, in any app or browser tab.
public enum MediaKey: String, CaseIterable, Sendable {
    case playPause = "playpause", next = "nexttrack", previous = "previoustrack"
    case volumeUp = "volumeup", volumeDown = "volumedown", mute

    /// `NX_KEYTYPE_…` in IOKit's ev_keymap.h.
    public var code: Int {
        switch self {
        case .volumeUp: return 0
        case .volumeDown: return 1
        case .mute: return 7
        case .playPause: return 16
        case .next: return 17
        case .previous: return 18
        }
    }

    var isVolume: Bool { [.volumeUp, .volumeDown, .mute].contains(self) }
}

/// "Pause the music", "next song", "აუწიე ხმას": done with a media key, without asking the model and also while Blinky
/// is busy with something else.
public struct MusicCommand: Equatable, Sendable {
    public var key: MediaKey
    public var times: Int

    /// Nil when the words are something else, or need the model ("play some jazz").
    /// - Parameters:
    ///   - isPlaying: Another app is making sound now. The play key pauses then, and plays otherwise.
    ///   - wasPlaying: Something played before and its app is still open: without that the play key would open the Music app.
    ///   - isBusy: Blinky is working, so a bare "stop" is for him.
    public static func of(_ text: String, isPlaying: Bool, wasPlaying: Bool, isBusy: Bool) -> MusicCommand? {
        let words = InstantCommands.normalized(text)
        let control = withoutPlayer(words)
        // The keys reach a paused player too, so no website has to be opened for them.
        if isPlaying || wasPlaying {
            if next.contains(control) { return MusicCommand(key: .next, times: 1) }
            if previous.contains(control) { return MusicCommand(key: .previous, times: 1) }
        }
        if isPlaying {
            if pause.contains(control) || (!isBusy && barePause.contains(words)) { return MusicCommand(key: .playPause, times: 1) }
            if bareNext.contains(words) { return MusicCommand(key: .next, times: 1) }
            if barePrevious.contains(words) { return MusicCommand(key: .previous, times: 1) }
            if bareLouder.contains(words) { return MusicCommand(key: .volumeUp, times: 3) }
            if bareQuieter.contains(words) { return MusicCommand(key: .volumeDown, times: 3) }
        } else if wasPlaying, resume.contains(words) || (!isBusy && barePlay.contains(words)) {
            return MusicCommand(key: .playPause, times: 1)
        }
        for (phrases, key) in [(louder, MediaKey.volumeUp), (quieter, .volumeDown)] {
            if phrases.contains(words) { return MusicCommand(key: key, times: 3) }
            if phrases.contains(withoutLittle(words)) { return MusicCommand(key: key, times: 1) }
        }
        return nil
    }

    /// "Next song on YT Music" without the player: the keys go to the one that played last.
    private static func withoutPlayer(_ words: String) -> String {
        for player in ["youtube music", "yt music", "youtube", "spotify", "apple music"] {
            for place in [" on \(player)", " in \(player)"] where words.hasSuffix(place) { return String(words.dropLast(place.count)) }
        }
        for place in ["იუთუბ მუსიკზე", "იუთუბ მიუზიკზე", "იუთუბში", "იუთუბზე", "სპოტიფაიზე", "სპოტიფაიში"] {
            if words.hasPrefix(place + " ") { return String(words.dropFirst(place.count + 1)) }
            if words.hasSuffix(" " + place) { return String(words.dropLast(place.count + 1)) }
        }
        return words
    }

    /// "Turn it up a bit", "ხმას ცოტა აუწიე" without the "a bit".
    private static func withoutLittle(_ words: String) -> String {
        for end in [" a bit", " a little", " a little bit"] where words.hasSuffix(end) { return String(words.dropLast(end.count)) }
        return words.split(separator: " ").filter { !["ცოტა", "ცოტათი", "ოდნავ"].contains($0) }.joined(separator: " ")
    }

    /// Georgian says "pause the music" and "the music pause" alike.
    private static func both(_ verbs: [String], _ nouns: [String]) -> [String] {
        verbs.flatMap { verb in nouns.flatMap { ["\(verb) \($0)", "\($0) \(verb)"] } }
    }

    private static let things = ["music", "the music", "song", "the song", "this song", "the video", "video", "playback"]
    private static let georgianThings = ["მუსიკა", "სიმღერა", "ვიდეო", "ეს სიმღერა"]
    private static let pause = Set(["pause", "stop", "turn off", "shut off", "stop playing"].flatMap { verb in things.map { "\(verb) \($0)" } }
        + ["turn the music off", "stop playing", "press pause"]
        + both(["დააპაუზე", "გააჩერე", "შეაჩერე", "გამორთე", "დაასტოპე", "შეწყვიტე"], georgianThings))
    private static let barePause: Set<String> = ["pause", "pause it", "stop", "stop it", "დააპაუზე", "პაუზა", "გააჩერე", "გაჩერდი", "შეაჩერე", "გამორთე", "სტოპ"]
    private static let resume = Set(["resume", "continue", "unpause"].flatMap { verb in things.map { "\(verb) \($0)" } }
        + ["resume", "unpause", "keep playing", "play the music again", "press play", "play music", "play the music", "play the song",
           "play the video", "start the music", "turn the music on", "turn on the music", "turn the music back on", "turn the music on again"]
        + both(["გააგრძელე", "განაგრძე", "ჩართე", "ჩამირთე", "დაუკარი", "ისევ ჩართე", "დააფლეივე"], georgianThings))
    private static let barePlay: Set<String> = ["play", "play it", "play again", "unpause it", "დაუკარი", "ჩართე", "გააგრძელე", "განაგრძე", "დააფლეივე", "ფლეი"]
    private static let next = Set(["next song", "next track", "the next song", "next video", "play the next song", "play next song", "play the next one", "skip song", "skip the song",
                                   "skip this song", "skip this one", "skip this track", "skip to the next song", "change the song",
                                   "შემდეგი სიმღერა", "შემდეგი მუსიკა", "შემდეგი ტრეკი", "სხვა სიმღერა", "შემდეგზე გადართე", "გადართე შემდეგზე",
                                   "გადართე შემდეგ სიმღერაზე", "შემდეგ სიმღერაზე გადართე", "გადადი შემდეგ სიმღერაზე", "შემდეგ სიმღერაზე გადადი"]
        + both(["ჩართე", "ჩამირთე", "დაუკარი"], ["შემდეგი სიმღერა", "შემდეგი მუსიკა", "შემდეგი", "სხვა სიმღერა"])
        + both(["გადართე", "გადაახვიე", "შეცვალე", "გამოტოვე"], ["სიმღერა", "მუსიკა", "ეს სიმღერა"]))
    private static let bareNext: Set<String> = ["next", "skip", "skip it", "skip this", "next one", "the next one", "შემდეგი", "გადართე"]
    private static let barePrevious: Set<String> = ["previous", "previous one", "the previous one", "go back one", "წინა"]
    private static let previous = Set(["previous song", "previous track", "the previous song", "play the previous song", "go back a song", "go back to the previous song",
                                       "წინა სიმღერა", "წინა მუსიკა", "წინა ტრეკი", "გადართე წინა სიმღერაზე", "წინა სიმღერაზე გადართე", "დაბრუნდი წინა სიმღერაზე"]
        + both(["ჩართე", "ჩამირთე", "დააბრუნე"], ["წინა სიმღერა", "წინა მუსიკა"]))
    private static let louder = Set(["volume up", "turn up the volume", "turn the volume up", "turn up the music", "turn the music up", "make the music louder",
                                     "increase the volume", "raise the volume", "turn the sound up"] + both(["აუწიე", "აუმაღლე", "მოუმატე"], ["ხმას", "ხმა", "მუსიკას", "სიმღერას"]))
    private static let quieter = Set(["volume down", "turn down the volume", "turn the volume down", "turn down the music", "turn the music down", "make the music quieter",
                                      "decrease the volume", "lower the volume", "turn the sound down"] + both(["დაუწიე", "დაუდაბლე", "მოუკელი"], ["ხმას", "ხმა", "მუსიკას", "სიმღერას"]))
    private static let bareLouder: Set<String> = ["louder", "turn it up", "make it louder", "აუწიე", "ხმამაღლა"]
    private static let bareQuieter: Set<String> = ["quieter", "turn it down", "make it quieter", "დაუწიე", "ჩუმად"]
}

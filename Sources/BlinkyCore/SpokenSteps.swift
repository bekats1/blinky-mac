import Foundation

// What can be told from live words alone, without asking the model: that the user has gone on to the next
// thing (so the one before can be done), and that they are taking something back.

public enum SpokenSteps {
    private static let joints: Set<String> = [
        "and", "then", "next", "afterwards", "also", "plus", "და", "მერე", "შემდეგ", "შემდგომ", "ასევე", "თან", "ბოლოს", "კიდევ",
    ]

    /// A word that may begin the next thing to do.
    static func isJoint(_ word: String) -> Bool { joints.contains(word) }

    /// How many things were asked for and left behind for a next one, not counting apps to open at the start
    /// (`EarlyOpener` has those). Only a hint that it is worth asking the model: "bread and butter" counts as one too.
    static func finished(in text: String, names: SpokenNames) -> Int {
        let (words, ends) = SpokenOpening.split(text)
        var steps = 0
        /// Words of the step being said so far, and whether a joint or a comma came after it.
        var length = 0
        var isClosed = false
        var at = SpokenOpening.read(text, names: names).words
        while at < words.count {
            if ends.contains(at), length > 0 { isClosed = true }
            let next = SpokenOpening.skipLeadIn(words, from: at)
            let isJoint = joints.contains(words[at])
            if isJoint, length > 0 { isClosed = true }
            if next > at || isJoint {
                at = max(next, at + 1)
                continue
            }
            if isClosed, length >= 2 {
                steps += 1
                length = 0
            }
            isClosed = false
            length += 1
            at += 1
        }
        return steps
    }

    /// From this many words on, a request is long enough that the model can do something before it is over,
    /// even if its first steps or its text can't be told from the words alone.
    static let longRequest = 8
    /// It is shown a long request again each time this many words have been added,
    static let longRequestStride = 5
    /// or this many, once it has started on the request and waits for more of it.
    static let followStride = 2

    /// How many times so far the live words were worth showing to the model: for each finished step, and when
    /// more follows an app that was opened ("open Notes and write down…"). Goes up as the user talks.
    static func headStarts(in text: String, names: SpokenNames) -> Int {
        let hasOpening = !SpokenOpening.read(text, names: names).openings.isEmpty
        return finished(in: text, names: names) + (hasOpening && said(in: text, names: names) >= 2 ? 1 : 0)
    }

    /// How many words ask for something, after the apps to open and without "please", "and" and the like.
    static func said(in text: String, names: SpokenNames) -> Int {
        let words = SpokenOpening.split(text).words
        var said = 0
        var at = SpokenOpening.read(text, names: names).words
        while at < words.count {
            let next = SpokenOpening.skipLeadIn(words, from: at)
            if next > at {
                at = next
            } else {
                if !joints.contains(words[at]) { said += 1 }
                at += 1
            }
        }
        return said
    }

    /// Words nobody ends a request with: more is coming, however long the pause.
    private static let openEnds: Set<String> = joints.union([
        "the", "a", "an", "to", "in", "on", "of", "for", "with", "my", "your", "from", "at", "by", "into", "called", "named", "or", "but",
        "because", "which", "if", "when", "where", "that's", "new", "um", "uh", "like", "between",
        "რომ", "თუ", "ან", "მაგრამ", "რომელიც", "რომელსაც", "სადაც", "როცა", "იმიტომ", "ჩემი", "ახალი",
    ]).subtracting(["next", "also", "afterwards", "ასევე", "კიდევ", "ბოლოს"])

    /// Whether the live words stop where a sentence can't.
    static func soundUnfinished(_ text: String) -> Bool {
        guard let last = SpokenOpening.split(text).words.last else { return true }
        return openEnds.contains(last) || text.trimmingCharacters(in: .whitespaces).hasSuffix(",")
    }

    private static let politeWords: Set<String> = ["hey", "blinky", "please", "ok", "okay", "um", "uh", "ჰეი", "ბლინქი", "ბლინკი", "გთხოვ"]

    /// The words that say what is asked for. Two hearings of a sentence are the same request when these match,
    /// whatever the recognizer did with capitals and punctuation.
    static func key(_ text: String) -> String {
        SpokenOpening.split(text).words.filter { !politeWords.contains($0) }.joined(separator: " ")
    }
}

/// "No, wait", "არა, მოიცა": the user takes back what they said or what Blinky is doing.
public enum SpokenCorrection {
    private static let stops: [[String]] = phrases([
        "stop", "stop it", "stop that", "cancel", "cancel that", "cancel it", "never mind", "nevermind", "forget it",
        "გაჩერდი", "შეჩერდი", "შეწყვიტე", "გააჩერე", "გააუქმე", "საკმარისია", "აღარ მინდა", "აღარ გინდა", "დაივიწყე",
    ])
    private static let cues: [[String]] = phrases([
        "no wait", "no no", "no not", "no stop", "wait", "hold on", "hang on", "actually", "scratch that", "i meant", "i mean", "not that",
        "never mind", "nevermind", "stop it", "stop that", "cancel that", "my mistake", "oops",
        "მოიცა", "მოიცადე", "დაიცა", "დაიცადე", "მოითმინე", "გაჩერდი", "შეჩერდი", "შეწყვიტე", "გააუქმე", "ვიგულისხმე", "შემეშალა", "არა არა",
        "ეგ არა", "ეს არა", "აღარ მინდა", "უკაცრავად",
    ])
    /// Only at the start of a sentence: "there is no image" takes nothing back.
    private static let openers: [[String]] = phrases(["no", "nope", "stop", "cancel", "instead", "არა", "ნუ"])
    private static let fillers: Set<String> = [
        "please", "blinky", "hey", "ok", "okay", "oh", "now", "ბლინქი", "ბლინკი", "გთხოვ", "ჰეი", "რა", "კარგი", "ოჰ", "ახლა",
    ]

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }

    /// The user only wants Blinky to stop.
    public static func isOnlyStop(_ text: String) -> Bool {
        var rest = SpokenOpening.split(text).words.filter { !fillers.contains($0) }[...]
        var stopped = false
        while !rest.isEmpty {
            if let stop = stops.filter({ rest.starts(with: $0) }).max(by: { $0.count < $1.count }) {
                rest = rest.dropFirst(stop.count)
                stopped = true
            } else if let cue = (cues + openers).first(where: { $0 != ["no", "stop"] && rest.starts(with: $0) }) {
                rest = rest.dropFirst(cue.count)
            } else {
                return false
            }
        }
        return stopped
    }

    /// Whether `text` begins by taking something back ("No, the other one"), so it is about what Blinky is doing.
    static func isAtStart(of text: String) -> Bool {
        let words = SpokenOpening.split(text).words
        let start = words.prefix { fillers.contains($0) }.count
        // Two more words are enough to tell "stop" from "stop the timer" and "wait" from "wait for it".
        return isHeard(in: words.dropFirst(start).prefix(3).joined(separator: " "), upTo: 1)
    }

    /// Whether the words after the first `known` ones take something back.
    static func isHeard(in text: String, after known: Int = 0, upTo limit: Int = .max) -> Bool {
        let (words, ends) = SpokenOpening.split(text)
        guard known < words.count else { return false }
        for at in known..<min(words.count, limit) {
            let rest = words[at...]
            if let cue = cues.first(where: { rest.starts(with: $0) }) {
                // "Wait for the page", "wait until it loads" is something to do.
                let next = at + cue.count < words.count ? words[at + cue.count] : ""
                if cue == ["wait"], ["for", "until", "till"].contains(next) { continue }
                return true
            }
            let startsSentence = words[..<at].allSatisfy(fillers.contains) || ends.contains(at)
            guard startsSentence, let opener = openers.first(where: { rest.starts(with: $0) }) else { continue }
            // So is "stop the timer".
            if ["stop", "cancel"].contains(opener[0]), rest.count > 1, !ends.contains(at + 1) { continue }
            return true
        }
        return false
    }

    static func wordCount(_ text: String) -> Int { SpokenOpening.split(text).words.count }
}

import Foundation

/// "Open Notes and write down milk, paper…": a request that opens one app and then dictates. Where its text begins
/// can be read from the words alone, so the app can start typing without waiting for the model, which checks the
/// result once the sentence is over. Anything less plain ("write to Nino that…", "write a poem", a step in between)
/// is left to the model.
public enum SpokenDictation {
    public struct Start: Equatable, Sendable {
        /// The words before the text: "Open Notes and write down".
        public let lead: String
        /// The app the text is for.
        public let app: Openable
    }

    /// Ways to say "type what follows", longest first.
    private static let verbs: [[String]] = [
        ["write", "down"], ["write", "out"], ["note", "down"], ["jot", "down"], ["type", "in"], ["type", "out"],
        ["write"], ["type"],
        ["ჩაწერე"], ["დაწერე"], ["ჩამიწერე"], ["დამიწერე"], ["ჩაიწერე"], ["აკრიფე"], ["ჩაინიშნე"], ["ჩამინიშნე"],
        ["ჩაწერეთ"], ["დაწერეთ"], ["აკრიფეთ"],
    ]

    /// After the verb these begin something other than the text itself: who it is for, what it is about, a thing to
    /// make up ("a poem"), a place.
    private static let notText: Set<String> = [
        "to", "a", "an", "the", "me", "him", "her", "them", "us", "my", "your", "his", "their", "our", "that", "what",
        "whatever", "something", "anything", "everything", "about", "in", "into", "on", "onto", "it", "this", "these",
        "those", "for", "with", "some", "down", "up", "back", "there", "here", "please", "how", "why", "when", "where",
        "who", "which", "if", "i", "you", "he", "she", "we", "they",
        "რომ", "რამე", "რაღაც", "რაც", "რა", "ის", "ეს", "ამას", "იმას", "მას", "მე", "შენ", "ჩემი", "ჩემს", "ჩემთვის",
        "იქ", "აქ", "გთხოვ", "თუ", "როგორ", "რატომ", "როდის", "სად", "ვინ", "წერილი", "მეილი", "იმეილი", "შეტყობინება",
        "მესიჯი", "ლექსი", "ტექსტი", "სია", "კოდი",
    ]

    /// Where the text of `words` begins, when they open one app and go straight on to dictate. Live words work as
    /// well as a finished sentence; nil until the first word of the text is there.
    public static func start(in words: String, names: SpokenNames) -> Start? {
        let reading = SpokenOpening.read(words, names: names)
        guard reading.openings.count == 1, let app = reading.openings.first?.app, !app.isSite, !reading.isAll else { return nil }
        let chunks = words.split(whereSeparator: \.isWhitespace).map(String.init)
        // The first chunk after the opening.
        var at = 0, counted = 0
        while at < chunks.count, counted < reading.words {
            counted += SpokenOpening.split(chunks[at]).words.count
            at += 1
        }
        guard counted == reading.words, at > 0 else { return nil }
        let plain = chunks.map { $0.lowercased().trimmingCharacters(in: CharacterSet.letters.union(.decimalDigits).inverted) }
        // "…Notes and write", "…Notes, then write", "…Notes, write".
        let afterApp = at
        while at < chunks.count, SpokenSteps.isJoint(plain[at]) { at += 1 }
        guard at > afterApp || chunks[afterApp - 1].last.map({ ",.;:".contains($0) }) == true else { return nil }
        guard let verb = verbs.first(where: { plain[at...].starts(with: $0) }) else { return nil }
        at += verb.count
        guard at < chunks.count, !plain[at].isEmpty, !notText.contains(plain[at]), !SpokenSteps.isJoint(plain[at]) else { return nil }
        return Start(lead: chunks[..<at].joined(separator: " "), app: app)
    }
}

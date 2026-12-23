import Foundation
import NaturalLanguage

// Everything Blinky says aloud follows the language the user speaks: what the model writes (it is reminded on
// every turn, because one line in a long English prompt wears off after a few English screens) and the
// sentences and questions this app writes itself.

public enum ReplyLanguage: Sendable, Equatable {
    /// Whatever the user writes in: the model follows them, and the app's own sentences are in English.
    case users
    case georgian

    /// The language to answer `instruction` in. The language the user has set for talking decides for everything
    /// they say ("Safari" is Georgian then, and a Georgian name in an English sentence is English). Typed words, and
    /// spoken ones when the language is detected, decide for themselves: any Georgian letter makes them Georgian.
    /// - Parameter voice: The English name of the language set for talking, nil when it is detected.
    static func of(_ instruction: String, source: InputSource, voice: String?) -> ReplyLanguage {
        if source == .voice, let voice { return voice == georgianName ? .georgian : .users }
        return instruction.unicodeScalars.contains(where: BlinkyVoice.isGeorgianLetter) ? .georgian : .users
    }

    public static let georgianName = "Georgian"

    /// For a request that isn't Georgian. Every message names the language, or the model goes on in the one of
    /// the conversation so far, of the user's preferences or of the screen.
    static func reminder(for instruction: String, source: InputSource, voice: String?) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(instruction)
        let sure = recognizer.languageHypotheses(withMaximum: 1).first { $0.value > 0.9 } // "open Figma" is too short to tell.
        let name = (source == .voice ? voice : nil)
            ?? sure.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0.key.rawValue) } ?? "English"
        return "\n\n(Reply language: \(name). Write all `say` and `confirm` text and drawing labels in \(name), whatever language "
            + "came before or is on the screen, unless the user asks for another one. \(tone))"
    }

    /// The same goes for the tone: without this, answers turn into reports after a while.
    private static let tone = "Talk to them in the tone of their own words: just as casual, polite, dry or playful, never like a report."

    /// Whether words for the user are clearly in the wrong language. Quoted names and messages don't count.
    func isWrong(_ text: String) -> Bool {
        let own = text.replacingOccurrences(of: #"“[^”]*”|„[^“”]*[“”]|"[^"]*"|«[^»]*»"#, with: " ", options: .regularExpression)
        let letters = own.unicodeScalars.filter(CharacterSet.letters.contains)
        let georgian = letters.filter(BlinkyVoice.isGeorgianLetter).count
        switch self {
        case .users: return georgian * 2 > letters.count
        // Names of apps and people alone are fine: "Figma", "System Settings".
        case .georgian: return georgian == 0 && own.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).count >= 4
        }
    }

    /// Ends every message to the model, "" when there is nothing to add.
    var reminder: String {
        switch self {
        case .users: return ""
        case .georgian:
            return "\n\n(Reply language: Georgian. Write all `say` and `confirm` text and drawing labels in Georgian (ქართულად), "
                + "the way they speak it to you, never in English, unless the user asks for another language. In a `confirm` about pressing "
                + "a button, name it exactly as on screen, in quotes. \(Self.tone) შენ if they say შენ or talk casually, თქვენ only if they do.)"
        }
    }
}

/// The sentences the agent loop says itself.
enum AgentSentence: Equatable {
    case declined
    case commandsKeptFailing(command: String, error: String)
    case stepsKeptRepeating
    case unreadableReply
    case stepLimit(Int)
    case uncertain

    func text(in language: ReplyLanguage) -> String {
        switch (self, language) {
        case (.declined, .users): return "Okay, I stopped there."
        case (.declined, .georgian): return "კარგი, აქ გავჩერდი."
        case let (.commandsKeptFailing(command, error), .users):
            return "I stopped: commands kept failing. The last one, “\(command)”, failed: \(error)"
        // The command and the error are only in English.
        case (.commandsKeptFailing, .georgian): return "გავჩერდი: ერთი და იგივე ნაბიჯი რამდენჯერმე ვერ შევასრულე."
        case (.stepsKeptRepeating, .users): return "I stopped: the same steps kept repeating without changing anything."
        case (.stepsKeptRepeating, .georgian): return "გავჩერდი: ერთსა და იმავე ნაბიჯებს ვიმეორებდი და არაფერი იცვლებოდა."
        case (.unreadableReply, .users): return "I couldn't turn Claude's reply into commands, so I stopped."
        case (.unreadableReply, .georgian): return "პასუხი ბრძანებებად ვერ ვაქციე, ამიტომ გავჩერდი."
        case let (.stepLimit(steps), .users): return "I paused after \(steps) steps. Say \"keep going\" to continue."
        case let (.stepLimit(steps), .georgian): return "\(steps) ნაბიჯის შემდეგ შევჩერდი. თუ გინდა, რომ გავაგრძელო, მითხარი „გააგრძელე“."
        case (.uncertain, .users): return "I'm not certain the last step worked."
        case (.uncertain, .georgian): return "დარწმუნებული არ ვარ, რომ ბოლო ნაბიჯმა იმუშავა."
        }
    }
}

/// The app's own questions (`RiskGate`, `LiveKeyCheck`, the executor's guarded steps) in Georgian.
///
/// Only what the user reads and hears is translated, at the moment of asking: which step needs approval and
/// what an approval covers is decided on the English text. Names and labels stay as they are on screen.
/// A question without a translation, the model's own included, is asked as it is.
enum GeorgianQuestion {
    static func text(for question: String) -> String {
        for (pattern, georgian) in templates {
            guard let regex = try? NSRegularExpression(pattern: "^" + pattern + "$", options: .dotMatchesLineSeparators) else { continue }
            let range = NSRange(question.startIndex..., in: question)
            guard let match = regex.firstMatch(in: question, range: range) else { continue }
            // Pieces are joined, not substituted, so "$1" or "{2}" in a label is only text.
            return georgian.map { piece in
                switch piece {
                case let .text(text): return text
                case let .part(index):
                    let part = Range(match.range(at: index), in: question).map { String(question[$0]) } ?? ""
                    return part == "the app" ? "უცნობია" : part // `RiskGate` and the executor, when they don't know it
                }
            }.joined()
        }
        return question
    }

    private enum Piece: ExpressibleByStringLiteral {
        case text(String)
        case part(Int)
        init(stringLiteral value: String) { self = .text(value) }
    }

    /// Most specific first: each is tried in order against the whole question.
    private static let templates: [(String, [Piece])] = [
        (#"Click “(.*)” in (.*)\? The (?:screen|dialog) says “(.*)”\."#,
         ["დავაჭირო „", .part(1), "“-ს? პროგრამა: ", .part(2), ". ეკრანზე წერია: „", .part(3), "“."]),
        (#"Click “(.*)” in (.*)\?"#, ["დავაჭირო „", .part(1), "“-ს? პროგრამა: ", .part(2), "."]),
        (#"Drag to “(.*)” in (.*)\? It deletes what you drop\."#,
         ["გადავიტანო „", .part(1), "“-ში? პროგრამა: ", .part(2), ". რასაც იქ გადავიტან, წაიშლება."]),
        (#"Type “(.*)” in (.*)\? It can change or delete files\."#,
         ["ჩავწერო „", .part(1), "“? პროგრამა: ", .part(2), ". ამან შეიძლება ფაილები შეცვალოს ან წაშალოს."]),
        (#"Type “(.*)” in (.*)\? Return sends the message\."#,
         ["ჩავწერო და გავაგზავნო „", .part(1), "“? პროგრამა: ", .part(2), "."]),
        (#"Type “(.*)” in (.*)\? Return runs the command\. It can change or delete files\."#,
         ["ჩავწერო და გავუშვა ბრძანება „", .part(1), "“? პროგრამა: ", .part(2), ". ამან შეიძლება ფაილები შეცვალოს ან წაშალოს."]),
        (#"Type “(.*)” in (.*)\? Return runs the command\."#,
         ["ჩავწერო და გავუშვა ბრძანება „", .part(1), "“? პროგრამა: ", .part(2), "."]),
        (#"Press Return in (.*)\? It runs the command\."#, ["გავუშვა ბრძანება? პროგრამა: ", .part(1), "."]),
        (#"Press Return in (.*)\? It clicks “(.*)”, the default button\."#,
         ["დავაჭირო „", .part(2), "“-ს? პროგრამა: ", .part(1), "."]),
        (#"Press Return in (.*)\? It clicks “(.*)”, and the dialog says “(.*)”\."#,
         ["დავაჭირო „", .part(2), "“-ს? პროგრამა: ", .part(1), ". ეკრანზე წერია: „", .part(3), "“."]),
        (#"Press Return in (.*)\? It can submit the form with “(.*)”\."#,
         ["დავაჭირო Return-ს? პროგრამა: ", .part(1), ". ამან შეიძლება ფორმა გაგზავნოს ღილაკით „", .part(2), "“."]),
        (#"Press Return in (.*)\? It sends the message\."#, ["გავაგზავნო შეტყობინება? პროგრამა: ", .part(1), "."]),
        (#"Press “(.*)” in (.*)\? It's the focused button\."#, ["დავაჭირო „", .part(1), "“-ს? პროგრამა: ", .part(2), "."]),
        (#"Press “(.*)” in (.*)\? The dialog says “(.*)”\."#,
         ["დავაჭირო „", .part(1), "“-ს? პროგრამა: ", .part(2), ". ეკრანზე წერია: „", .part(3), "“."]),
        (#"Press (.*) in (.*)\? It usually sends or submits\."#,
         ["დავაჭირო ", .part(1), "-ს? პროგრამა: ", .part(2), ". ეს ჩვეულებრივ რაღაცას აგზავნის."]),
        (#"Send the message \(⇧⌘D\)\?"#, ["გავაგზავნო წერილი?"]),
        (#"Quit (.*) \(⌘Q\)\?"#, ["დავხურო ", .part(1), "?"]),
        (#"Log out of your Mac \(⇧⌘Q\)\?"#, ["გამოვიდე შენი ანგარიშიდან ამ Mac-ზე?"]),
        (#"Log out of your Mac immediately \(⌥⇧⌘Q\)\?"#, ["გამოვიდე შენი ანგარიშიდან ამ Mac-ზე ახლავე, დამატებითი კითხვის გარეშე?"]),
        (#"Lock the screen \(⌃⌘Q\)\?"#, ["დავბლოკო ეკრანი?"]),
        (#"Open the Force Quit window \(⌥⌘⎋\)\?"#, ["გავხსნა პროგრამების იძულებით დახურვის ფანჯარა?"]),
        (#"Move the selected items to the Trash \(⌘⌫\)\?"#, ["გადავიტანო მონიშნული ფაილები სანაგვეში?"]),
        (#"Empty the Trash \(⇧⌘⌫\)\?"#, ["დავცალო სანაგვე? ფაილები სამუდამოდ წაიშლება."]),
        (#"Empty the Trash without asking \(⌥⇧⌘⌫\)\?"#, ["დავცალო სანაგვე დამატებითი კითხვის გარეშე? ფაილები სამუდამოდ წაიშლება."]),
        (#"Delete what's selected in (.*)\?"#, ["წავშალო მონიშნული? პროგრამა: ", .part(1), "."]),
        (#"Type into a password field\?"#, ["ჩავწერო პაროლის ველში?"]),
        (#"Type into a field that may be a password field\?"#, ["ჩავწერო ველში, რომელიც შეიძლება პაროლის იყოს?"]),
        (#"Use (.*) from now on\? What I see on your screen and know about you then goes to (.*)\."#,
         ["გადავიდე ამ მოდელზე: ", .part(1), "? რასაც შენს ეკრანზე ვხედავ და შენზე ვიცი, გაეგზავნება: ", .part(2), "."]),
        (#"Let ElevenLabs write down what you say\? .*"#,
         ["შენი ნათქვამი ElevenLabs-მა ჩაიწეროს? სანამ მიკროფონი გისმენს, შენი ხმა მათთან იგზავნება."]),
        (#"Let ElevenLabs write down what you say, and talk with its voice again\? .*"#,
         ["შენი ნათქვამი ElevenLabs-მა ჩაიწეროს და ისევ მისი ხმით ვილაპარაკო? შენი ხმაც და ისიც, რასაც ხმამაღლა ვამბობ, მათთან გაიგზავნება."]),
        (#"Talk with an ElevenLabs voice\? .*"#, ["ElevenLabs-ის ხმით ვილაპარაკო? რასაც ხმამაღლა ვამბობ, მათთან გაიგზავნება."]),
        (#"Listen for “Hey Blinky” all the time\? .*"#, ["სულ მოვუსმინო „Hey Blinky“-ს? მიკროფონი ჩართული დარჩება."]),
        (#"Take a screenshot at every step\? .*"#, ["ყოველ ნაბიჯზე გადავიღო ეკრანი? სურათები AI მოდელს ეგზავნება."]),
        (#"Work for up to (.*) steps before I check with you\?"#, ["ვიმუშაო ", .part(1), " ნაბიჯამდე, სანამ შეგეკითხები?"]),
        (#"Learn about you from what you tell me\? .*"#,
         ["ვისწავლო შენზე იმისგან, რასაც მეუბნები? რასაც ვისწავლი, ამ Mac-ზე რჩება და შენს თხოვნებთან ერთად AI მოდელს ეგზავნება."]),
        (#"Forget everything I know about you\?"#, ["დავივიწყო ყველაფერი, რაც შენზე ვიცი?"]),
        (#"Remember this for good: “(.*)”\?"#, ["სამუდამოდ დავიმახსოვრო: „", .part(1), "“?"]),
        (#"Open (.*)\?"#, ["გავხსნა ", .part(1), "?"]),
    ]
}

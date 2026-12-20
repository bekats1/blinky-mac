import Foundation

/// "Goodbye", "ნახვამდის": the user is done with Blinky, so he goes back behind the notch. Only when that is all they say,
/// and only when they clearly mean it: "thank you" or "that's all" also comes in the middle of a talk, and speech
/// recognition makes up a "thank you" out of noise. Anything else goes to the model, which can tell a goodbye too (`bye`).
public enum Farewell: Equatable, Sendable {
    /// Blinky leaves.
    case goodbye
    /// Thanks, or nothing to do right now. There is nothing to answer, and he goes on listening.
    case thanks

    private static let goodbyes: [[String]] = phrases([
        "bye", "goodbye", "good bye", "good night", "goodnight", "see you", "see ya", "see you later", "see you soon", "see you tomorrow",
        "talk to you later", "talk later", "catch you later", "have a good one", "have a good day", "have a nice day", "have a good evening",
        "have a good night", "that's it for now", "thats it for now", "that is it for now", "that's it for today", "thats it for today",
        "that's all for now", "thats all for now", "that is all for now", "that's all for today", "thats all for today",
        "that'll be all", "that will be all", "i don't need you anymore", "i don't need you",
        "you can go", "you can go now", "you can leave", "you can rest", "go away", "go to sleep", "go back to sleep", "close yourself",
        "hide yourself", "stop listening", "leave me alone",
        "ნახვამდის", "კარგად იყავი", "აბა კარგად", "კარგად ბრძანდებოდე", "დროებით", "შეხვედრამდე", "მომავალ შეხვედრამდე", "ღამე მშვიდობისა",
        "ძილი ნებისა", "მოგვიანებით გნახავ", "მერე გნახავ", "ბაი", "ბაი ბაი", "ჯერჯერობით სულ ეს არის", "ჯერჯერობით სულ ესაა", "დღეისთვის სულ ეს არის",
        "დღეისთვის სულ ესაა", "წადი", "შეგიძლია წახვიდე", "თავისუფალი ხარ", "დაისვენე", "დაიძინე", "დაიმალე", "დაიხურე", "აღარ მჭირდები",
    ])
    private static let thankYous: [[String]] = phrases([
        "thank you", "thanks", "thank you very much", "thanks a lot", "many thanks", "cheers",
        "მადლობა", "დიდი მადლობა", "უღრმესი მადლობა", "გმადლობ", "გმადლობთ", "მადლობელი ვარ",
    ])
    /// A goodbye only together with thanks: "that's all, thank you".
    private static let endings: [[String]] = phrases([
        "that's it", "thats it", "that is it", "that's all", "thats all", "that is all", "that was it", "that was all", "that's everything",
        "nothing else", "nothing more", "we're done", "we are done", "i don't need anything else",
        "სულ ეს არის", "ეს არის სულ", "სულ ეს იყო", "ეს იყო სულ", "ესაა სულ", "სულ ესაა", "ეგ არის სულ", "სულ ეგ არის", "ეგაა სულ",
        "სულ ეგაა", "სულ ეგ იყო", "ეგ იყო სულ", "მორჩა", "მოვრჩით", "დავამთავრეთ", "დავასრულეთ", "მეტი არაფერი", "სხვა არაფერი",
        "მეტი არაფერი მინდა", "სხვა არაფერი მინდა", "აღარაფერი მინდა",
    ])
    private static let nothing: [[String]] = phrases([
        "that's enough", "nothing", "no more", "never mind", "nevermind",
        "ეს იყო", "ეგ იყო", "არაფერი", "აღარაფერი", "აღარ მინდა", "საკმარისია",
    ])
    /// What people say around a goodbye. On its own it is none: "okay" can be an answer.
    private static let around: [[String]] = phrases([
        "ok", "okay", "alright", "all right", "right", "great", "perfect", "cool", "nice", "good", "awesome", "well", "well done", "good job",
        "and", "so", "then", "oh", "no", "yes", "yeah", "hey", "blinky", "please", "so much", "now", "for now", "for today", "for the moment",
        "from me", "for your help", "for the help", "for helping", "for everything", "my friend", "buddy", "i think", "i guess",
        "და", "აბა", "კი", "არა", "ჰო", "კარგი", "ოკეი", "ძალიან კარგი", "კარგია", "სუპერ", "მაგარია", "ბლინქი", "ბლინკი", "ჩემო", "მეგობარო", "ძალიან", "მაშინ",
        "ახლა", "ჯერ", "ჯერჯერობით", "ამჯერად", "დღეს", "დღეისთვის", "ამ ეტაპზე", "დახმარებისთვის", "ყველაფრისთვის", "მგონი",
    ])

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }

    /// Nil when there is more in `text` than that.
    public static func of(_ text: String) -> Farewell? {
        var rest = SpokenOpening.split(text).words[...]
        var heard: Set<Int> = []
        while !rest.isEmpty {
            let lengths = [goodbyes, thankYous, endings, nothing, around].map { list in
                list.filter { rest.starts(with: $0) }.map(\.count).max() ?? 0
            }
            guard let longest = lengths.max(), longest > 0, let kind = lengths.firstIndex(of: longest) else { return nil }
            heard.insert(kind)
            rest = rest.dropFirst(longest)
        }
        heard.remove(4)
        guard !heard.isEmpty else { return nil }
        return heard.contains(0) || heard.isSuperset(of: [1, 2]) ? .goodbye : .thanks
    }
}

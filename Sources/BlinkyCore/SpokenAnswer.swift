import Foundation

/// What the user's words mean to a question Blinky is asking ("Send the email to Sam?"). Only words that are nothing
/// but an answer count: "Yes, but make it shorter" is a new request, never a yes.
public enum SpokenAnswer: Equatable, Sendable {
    case yes
    case no
    /// Only "hm" or "thanks": the question stays.
    case nothing

    /// Nil when the words say something else.
    public static func of(_ text: String, to question: String) -> SpokenAnswer? {
        let words = SpokenOpening.split(text).words
        let asked = Set(SpokenOpening.split(question).words)
        guard !words.isEmpty else { return nil }
        // "Don't save" to "Click “Don't Save”?" could be either.
        guard asked.isDisjoint(with: negations) || negations.isDisjoint(with: words) else { return nil }

        var isYes = false, isWeakYes = false, isNo = false, namesStep = false, startsWithStep = false, repeatsWords = false
        var at = 0
        while at < words.count {
            let rest = words[at...]
            func match(_ phrases: [[String]]) -> Int? { phrases.filter { rest.starts(with: $0) }.map(\.count).max() }
            if let count = match(noes) {
                isNo = true
                at += count
            } else if let count = match(yeses) {
                isYes = true
                at += count
            } else if let count = match(weakYeses) {
                isWeakYes = true
                at += count
            } else if steps.contains(where: { $0.isNamed(by: words[at]) && asked.contains(where: $0.isNamed(by:)) }) {
                if !isYes, !isNo, !repeatsWords, !namesStep { startsWithStep = isImperative(words[at]) }
                namesStep = true
                at += 1
            } else if fillers.contains(words[at]) {
                at += 1
            } else if asked.contains(words[at]) {
                repeatsWords = true
                at += 1
            } else {
                return nil
            }
        }
        if isNo { return isYes ? nil : .no }
        if isYes { return .yes }
        // "Send it?" is the user asking back.
        if startsWithStep { return text.contains("?") ? nil : .yes }
        if namesStep || repeatsWords { return nil }
        return isWeakYes ? .yes : .nothing
    }

    /// A step a question can be about, so "send it" answers "Send the email?" and not "Delete the email?".
    private struct Step {
        let english: Set<String>
        /// Parts every form of the Georgian verb has.
        let georgian: [String]

        func isNamed(by word: String) -> Bool {
            english.contains(word) || (word.hasSuffix("s") && english.contains(String(word.dropLast()))) || georgian.contains(where: word.contains)
        }
    }

    private static let steps: [Step] = [
        Step(english: ["send"], georgian: ["გზავნ"]),
        Step(english: ["delete", "remove", "erase", "trash", "empty"], georgian: ["წაშალ", "წაშლ", "წავშალ", "წავშლ", "წაიშალ", "წაიშლ", "სანაგვ", "დაცალ"]),
        Step(english: ["post", "publish", "share"], georgian: ["აქვეყნ", "აზიარ"]),
        Step(english: ["submit", "confirm"], georgian: ["დასტურ"]),
        Step(english: ["buy", "purchase", "pay", "order"], georgian: ["იყიდ", "იხად", "იხდ", "შეუკვეთ", "შევუკვეთ"]),
        Step(english: ["click", "press"], georgian: ["აჭირ"]),
        Step(english: ["open"], georgian: ["ახსენ", "ახსნ"]),
        Step(english: ["quit", "close"], georgian: ["დახურ", "დავხურ"]),
        Step(english: ["save"], georgian: ["შეინახ", "შევინახ"]),
        Step(english: ["type", "write"], georgian: ["წერე", "წერო"]),
    ]

    /// "გააგზავნე" tells him to; "გავაგზავნო" asks whether to.
    private static func isImperative(_ word: String) -> Bool {
        !word.unicodeScalars.contains(where: BlinkyVoice.isGeorgianLetter) || word.hasSuffix("ე") || word.hasSuffix("ეთ")
    }

    private static func phrases(_ list: [String]) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) } }

    private static let yeses = phrases([
        "yes", "yeah", "yep", "yup", "yea", "go ahead", "go for it", "do it", "do that", "please do", "of course", "absolutely", "definitely",
        "certainly", "sounds good", "looks good", "i'm sure", "i am sure", "i confirm", "confirmed", "approved", "that's right", "that's correct",
        "კი", "დიახ", "ჰო", "ხო", "კი ბატონო", "რა თქმა უნდა", "აუცილებლად", "რასაკვირველია", "ნამდვილად", "თანახმა ვარ", "დარწმუნებული ვარ",
        "ვადასტურებ", "მიდი", "გააკეთე", "გააგრძელე", "აბა რა",
    ])
    /// Also said to mean "I see".
    private static let weakYeses = phrases(["ok", "okay", "sure", "alright", "all right", "fine", "correct", "exactly", "continue",
                                            "კარგი", "ოკ", "ოკეი", "სწორია", "ზუსტად"])
    private static let noes = phrases([
        "no", "nope", "nah", "don't", "dont", "do not", "don't do it", "don't do that", "no need", "not now", "not yet", "never mind", "nevermind", "cancel",
        "stop", "forget it", "i don't want to", "i don't",
        "არა", "არ", "ნუ", "არ მინდა", "აღარ მინდა", "არ გინდა", "აღარ გინდა", "არ არის საჭირო", "არაა საჭირო", "საჭირო არ არის", "ჯერ არა", "ახლა არა",
        "არ გააკეთო", "გააუქმე", "გაჩერდი", "შეჩერდი", "დაივიწყე",
    ])
    private static let negations: Set<String> = ["no", "not", "don't", "dont", "cancel", "stop", "without", "არ", "არა", "ნუ", "აღარ", "გარეშე"]
    private static let fillers: Set<String> = [
        "please", "blinky", "hey", "oh", "um", "uh", "hm", "hmm", "mm", "now", "it", "that", "this", "them", "him", "her", "thanks", "thank", "you", "just",
        "well", "so", "the", "to",
        "გთხოვ", "ბლინქი", "ბლინკი", "ჰეი", "აუ", "ოჰ", "ჰმ", "ახლა", "ეს", "ეგ", "ის", "მადლობა", "გმადლობ", "უბრალოდ",
    ]
}

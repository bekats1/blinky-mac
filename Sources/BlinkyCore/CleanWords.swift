import Foundation

/// Keeps swear words out of what Blinky says and writes to the user. He reads other people's messages, and reads them out
/// loud, maybe with someone next to the user. The model is told to retell such things in clean words (`SystemPrompt`);
/// this catches what slips through. Not for what he types into an app for the user: those are the user's own words.
public enum CleanWords {
    /// What stands for a swear word. The voice leaves it out (`BlinkyVoice.spoken`).
    static let mask = "***"

    public static func clean(_ text: String) -> String {
        guard let pattern else { return text }
        return pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: mask)
    }

    public static func clean(_ annotation: Annotation) -> Annotation {
        var clean = annotation
        clean.label = annotation.label.map(Self.clean)
        clean.detail = annotation.detail.map(Self.clean)
        return clean
    }

    /// Cards show the user's own calendar, reminders and timers as they are; an answer is Blinky's.
    public static func clean(_ widget: BlinkyWidget) -> BlinkyWidget {
        guard case let .answer(title, value) = widget else { return widget }
        return .answer(title: Self.clean(title), value: Self.clean(value))
    }

    /// Each one matches whole words, from a beginning or with the endings it takes. Words that only look alike must stay:
    /// "Scunthorpe", "ტრაქტორი", "სირია", "победа".
    private static let words = [
        // English
        #"(?:mother|mutha|bull|horse|dip|cluster|un)?(?:fuck|fck|fuk|shit)\p{L}*"#, #"f[*#@_\-.]{1,3}k\p{L}*"#, #"sh[*#@!]t\p{L}*"#,
        #"(?:dumb|jack|smart|bad|fat|lard)?ass(?:hole)?s?"#, #"arseholes?"#, #"bitch\p{L}*"#, #"cunt\p{L}*"#, #"dick(?:head)s?"#, #"cock(?:sucker|head)s?"#,
        #"pric?ks?"#, #"pussy|pussies"#, #"whores?"#, #"sluts?\p{L}*"#, #"bastards?"#, #"twats?"#, #"wank(?:er|ers|ing)?"#, #"bollocks"#, #"nigg(?:a|er)\p{L}*"#,
        #"fag(?:got)?s?"#, #"retard(?:s|ed)?"#, #"stfu|gtfo|wtf|milfs?"#,
        // Georgian, with its endings
        #"\p{L}*(?:ტყნ|ტყვნ)\p{L}*"#, #"ყლე(?:ა|ო|ს|ებ\p{L}*|ობ\p{L}*)?"#, #"ყლ(?:ის|ით)\p{L}*"#, #"ტრაკ(?:ი|ს|ზე|ში|ის|ით|ო|ია|ებ\p{L}*|იან\p{L}*)?"#, #"მუტ(?:ელ|ლ)\p{L}*"#,
        #"ნაბ(?:ო|ი)ზ\p{L}*"#, #"ნაბიჭვ\p{L}*"#, #"(?:გა|და)?ბოზ(?:ი|ო|ს|ის|ია|მა|ებ\p{L}*|ობ\p{L}*|ურ\p{L}*)"#, #"სირ(?:ო|ები|ებო|ებს)"#, #"ჩათლა[ხღ]\p{L}*"#, #"პიდ[აე]რ\p{L}*"#, #"კახპ\p{L}*"#,
        #"შეჩემ\p{L}*"#, #"ყვერებ\p{L}*"#, #"მძღნერ\p{L}*"#, #"ჯმუჭ\p{L}*"#,
        // Georgian in Latin letters
        #"\p{L}*(?:tkvn|tyvn|tynav)\p{L}*"#, #"nabo(?:z|zv)ar\p{L}*"#, #"chatla(?:x|kh)\p{L}*"#, #"pidaras\p{L}*"#, #"(?:she|she )chemisa"#,
        // Russian
        #"(?:на|по|о|до|ни|а)?ху[йеёяию]\p{L}*"#, #"\p{L}*пизд\p{L}*"#, #"бля(?:д|т)?\p{L}*"#, #"(?:за|у|вы|на|от|про|долбо|до|съ|разъ|по|подъ)?[её]б(?:а|у|л|н|и|ё|о|ть)\p{L}*"#,
        #"сук(?:а|и|у|ин\p{L}*)"#, #"суч(?:ка|ки|ара)"#, #"муда[кч]\p{L}*"#, #"пид[оа]р\p{L}*"#, #"гандон\p{L}*"#, #"шлюх\p{L}*"#,
    ]

    private static let pattern = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(?:"# + words.joined(separator: "|") + #")(?![\p{L}\p{N}])"#,
                                                          options: [.caseInsensitive])
}

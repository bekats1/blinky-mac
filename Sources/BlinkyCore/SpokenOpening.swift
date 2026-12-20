import Foundation

// "Open Figma and copy the image there" / "გახსენი ფიგმა და სურათი დააკოპირე": finds the openings a spoken
// request starts with, so the app can be opened while the rest is still being said (see `EarlyOpener`).
//
// Only what comes first counts: in "copy this and open Figma" the copy has to happen before. Anything the
// grammar doesn't recognize ends it, and the rest is the model's. Only apps that are on this Mac and a few
// well-known sites are ever opened, never an address: half of a spoken address is another address.

/// Something that can be opened by saying its name.
public struct Openable: Hashable, Sendable {
    /// The name to show, and to tell the model.
    public let name: String
    /// What to open: the app's exact name, or a site's https address.
    public let target: String
    /// Its name is also an everyday word ("Notes", "Music", "Home"), so what follows it decides.
    public let isEverydayWord: Bool

    public var isSite: Bool { target.hasPrefix("https://") }
}

/// The apps on this Mac and the well-known sites, by the ways they are said in English and Georgian.
public struct SpokenNames: Sendable {
    private var latin: [String: Openable] = [:]
    /// By sound (`sound(of:)`): how Georgian writes the name down.
    private var georgian: [String: Openable] = [:]
    private var prefixes: Set<String> = []
    private(set) var longest = 1

    public static let empty = SpokenNames(apps: [])

    /// - Parameter apps: The names of the apps on this Mac.
    public init(apps: [String]) {
        for app in apps {
            let name = String(app.unicodeScalars.filter { $0.properties.generalCategory != .format }) // WhatsApp's begins with one
            let key = Self.key(name)
            guard !key.isEmpty, !Self.neverByName.contains(key), latin[key] == nil else { continue }
            let app = Openable(name: name, target: name, isEverydayWord: Self.everydayWords.contains(key))
            add(app, latin: [key] + Self.aliases.filter { $0.value == key }.map(\.key), georgian: Self.georgianNames[key] ?? [])
            // Names spelled the way they sound need no table: "Telegram" is "ტელეგრამი".
            let sound = Self.sound(of: key)
            if !app.isEverydayWord, sound.count >= 4, georgian[sound] == nil { georgian[sound] = app }
        }
        for (key, site) in Self.sites where latin[key] == nil { // An app of that name comes first.
            let site = Openable(name: site.name, target: site.address, isEverydayWord: false)
            add(site, latin: [key], georgian: Self.georgianNames[key] ?? [])
        }
        for key in Array(latin.keys) + Array(georgian.keys) {
            let words = key.split(separator: " ")
            longest = max(longest, words.count)
            for count in 1..<max(words.count, 1) { prefixes.insert(words.prefix(count).joined(separator: " ")) }
        }
    }

    private mutating func add(_ app: Openable, latin keys: [String], georgian names: [String]) {
        for key in keys where latin[key] == nil { latin[key] = app }
        for name in names {
            let sound = Self.sound(of: name)
            if georgian[sound] == nil { georgian[sound] = app }
        }
    }

    /// The address of a well-known site, by its name: "Facebook", "youtube".
    public static func address(ofSite name: String) -> String? { sites[key(name)]?.address }

    struct Match {
        var app: Openable
        var words: Int
        /// "ფიგმაში", "in Figma".
        var isPlace: Bool
        /// More words could make it another name ("Claude" and "Claude Duet").
        var couldGoOn: Bool
    }

    /// The longest name that starts at `words[0]`.
    func match(_ words: ArraySlice<String>) -> Match? {
        for count in stride(from: min(longest, words.count), through: 1, by: -1) {
            let candidate = words.prefix(count)
            // "Figma-ში": the case ending is a word of its own after a Latin name.
            var ending: String?
            if count < words.count, Self.endings.contains(words[words.startIndex + count]) { ending = words[words.startIndex + count] }
            let joined = candidate.joined(separator: " ")
            if let app = latin[joined] {
                return Match(app: app, words: count + (ending == nil ? 0 : 1), isPlace: ending.map(Self.placeEndings.contains) ?? false,
                             couldGoOn: prefixes.contains(joined))
            }
            guard candidate.allSatisfy(BlinkyVoice.isGeorgian), let last = candidate.last else { continue }
            let stem = Self.stem(last)
            let sound = Self.sound(of: (candidate.dropLast() + [stem.word]).joined(separator: " "))
            if let app = georgian[sound] {
                return Match(app: app, words: count, isPlace: stem.isPlace, couldGoOn: prefixes.contains(sound))
            }
        }
        return nil
    }

    // MARK: Spelling

    static func key(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
    }

    private static let placeEndings: Set<String> = ["ში", "ზე"]
    private static let endings: Set<String> = ["ში", "ზე", "ს", "ი", "ის", "თან"]

    /// A Georgian word without its case ending: "სლაკში" → "სლაკ", "ფიგმას" → "ფიგმა".
    private static func stem(_ word: String) -> (word: String, isPlace: Bool) {
        for ending in ["ში", "ზე", "ს"] where word.hasSuffix(ending) && word.count - ending.count >= 3 {
            return (String(word.dropLast(ending.count)), placeEndings.contains(ending))
        }
        return (word, false)
    }

    /// How a name sounds, the same for both alphabets: "Discord" and "დისკორდი" are "diskord".
    static func sound(of name: String) -> String {
        var s = name.lowercased().map { georgianSounds[$0] ?? String($0) }.joined()
        for (spelling, sound) in [("ph", "p"), ("ck", "k"), ("ch", "C"), ("c", "k"), ("C", "ch"), ("q", "k"), ("x", "ks"), ("f", "p"),
                                  ("w", "v"), ("oo", "u"), ("ee", "i"), ("y", "i")] {
            s = s.replacingOccurrences(of: spelling, with: sound)
        }
        var out = ""
        for c in s where c != out.last || c == " " { out.append(c) }
        while out.hasSuffix("i"), out.count > 3 { out.removeLast() } // The nominative ending.
        return out
    }

    private static let georgianSounds: [Character: String] = [
        "ა": "a", "ბ": "b", "გ": "g", "დ": "d", "ე": "e", "ვ": "v", "ზ": "z", "თ": "t", "ი": "i", "კ": "k", "ლ": "l",
        "მ": "m", "ნ": "n", "ო": "o", "პ": "p", "ჟ": "zh", "რ": "r", "ს": "s", "ტ": "t", "უ": "u", "ფ": "p", "ქ": "k",
        "ღ": "gh", "ყ": "k", "შ": "sh", "ჩ": "ch", "ც": "ts", "ძ": "dz", "წ": "ts", "ჭ": "ch", "ხ": "kh", "ჯ": "j", "ჰ": "h",
    ]

    // MARK: Names

    /// Never opened by name alone: "open settings" is usually a place inside the app in front, and
    /// Migration Assistant closes every other app.
    private static let neverByName: Set<String> = ["settings", "preferences", "input", "apps", "tips", "siri", "siri ai", "blinky", "screenshot",
                                                  "migration assistant"]

    private static let everydayWords: Set<String> = [
        "books", "calculator", "calendar", "chess", "clock", "console", "contacts", "developer", "dictionary", "games", "home", "journal",
        "mail", "maps", "messages", "music", "news", "notes", "numbers", "pages", "paper", "passwords", "phone", "photos",
        "podcasts", "preview", "reminders", "ring", "shortcuts", "stickies", "stocks", "terminal", "time machine", "tv", "weather",
        "microsoft word",
    ]

    /// Short names, by what they stand for.
    private static let aliases: [String: String] = [
        "chrome": "google chrome", "word": "microsoft word", "excel": "microsoft excel", "powerpoint": "microsoft powerpoint",
        "outlook": "microsoft outlook", "onenote": "microsoft onenote", "teams": "microsoft teams", "zoom": "zoom us",
        "vscode": "visual studio code", "vs code": "visual studio code", "what's app": "whatsapp", "whats app": "whatsapp",
        "chat gpt": "chatgpt", "x code": "xcode", "face time": "facetime", "unity": "unity hub",
    ]

    private static let sites: [String: (name: String, address: String)] = [
        "youtube": ("YouTube", "https://www.youtube.com"), "gmail": ("Gmail", "https://mail.google.com"),
        "google": ("Google", "https://www.google.com"), "github": ("GitHub", "https://github.com"),
        "facebook": ("Facebook", "https://www.facebook.com"), "instagram": ("Instagram", "https://www.instagram.com"),
        "linkedin": ("LinkedIn", "https://www.linkedin.com"), "netflix": ("Netflix", "https://www.netflix.com"),
        "reddit": ("Reddit", "https://www.reddit.com"), "tiktok": ("TikTok", "https://www.tiktok.com"),
        "twitter": ("X", "https://x.com"), "chatgpt": ("ChatGPT", "https://chatgpt.com"),
        "spotify": ("Spotify", "https://open.spotify.com"), "wikipedia": ("Wikipedia", "https://www.wikipedia.org"),
    ]

    /// Georgian names that don't follow from the English spelling.
    private static let georgianNames: [String: [String]] = [
        "app store": ["აპ სტორი", "ეპ სტორი", "აფ სტორი", "აპსტორი", "ეპსტორი"],
        "bambu studio": ["ბამბუ სტუდიო"], "calculator": ["კალკულატორი"], "calendar": ["კალენდარი", "ქალენდარი"],
        "chatgpt": ["ჩატ ჯიპიტი", "ჩატჯიპიტი", "ჩეთ ჯიპიტი", "ჩეთჯიპიტი", "ჩატ ჯი პი ტი"],
        "claude": ["კლოდი", "ქლოდი", "კლაუდი"], "clock": ["საათი"], "dia": ["დია", "დაია"], "discord": ["დისქორდი"],
        "facebook": ["ფეისბუქი", "ფეისბუკი"], "facetime": ["ფეისთაიმი", "ფეის თაიმი"], "finder": ["ფაინდერი"],
        "github": ["გითჰაბი", "გიტჰაბი", "გითხაბი"], "gmail": ["ჯიმეილი", "ჯიმეილს"], "google": ["გუგლი", "გუგლ"],
        "google chrome": ["ქრომი", "გუგლ ქრომი"], "instagram": ["ინსტაგრამი", "ინსტა"], "linkedin": ["ლინკედინი", "ლინქდინი"],
        "mail": ["მეილი", "ფოსტა"], "maps": ["რუკა", "რუკები"], "messages": ["მესიჯები", "მესიჯესი"],
        "microsoft excel": ["ექსელი"], "microsoft outlook": ["აუთლუქი"], "microsoft powerpoint": ["პაუერპოინტი", "ფაუერფოინთი"],
        "microsoft word": ["ვორდი"], "music": ["მუსიკა", "მიუზიკი"], "netflix": ["ნეტფლიქსი"],
        "notes": ["ნოუთსი", "ნოუთები", "ჩანაწერები", "შენიშვნები"], "photos": ["ფოტოები"], "reddit": ["რედიტი"],
        "reminders": ["შეხსენებები"], "safari": ["საფარი"], "screen studio": ["სკრინ სტუდიო"], "slack": ["სლექი", "სლეკი"],
        "spotify": ["სპოთიფაი", "სპოტიფაი"], "steam": ["სტიმი"], "system settings": ["სისტემის პარამეტრები"],
        "terminal": ["ტერმინალი"], "tiktok": ["ტიკტოკი", "თიქთოქი"], "twitter": ["ტვიტერი", "თვითერი"],
        "unity hub": ["იუნითი", "იუნითი ჰაბი"], "weather": ["ამინდი"],
        "whatsapp": ["ვოთსაპი", "ვოცაპი", "ვაცაპი", "ვატსაპი", "უოთსაპი", "ვოთს აპი"], "wikipedia": ["ვიკიპედია"],
        "xcode": ["იქსკოდი", "ექსკოდი", "იქს კოდი"], "youtube": ["იუთუბი", "იუტუბი", "იუთიუბი", "იუტუბ"], "zoom us": ["ზუმი"],
    ]
}

public enum SpokenOpening {

    public struct Found: Equatable, Sendable {
        public let app: Openable
        /// Nothing said next can change what this opens. False at the end of live words that could go on
        /// ("open Notes…" folder?), where it takes a moment of nothing more.
        public let isCertain: Bool
    }

    public struct Reading: Equatable, Sendable {
        /// The openings the request starts with, in order.
        public var openings: [Found] = []
        /// The request asks for nothing else.
        public var isAll = false
        /// How many words the openings take up.
        var words = 0
    }

    /// The openings `text` starts with. Live words work as well as a finished sentence.
    public static func read(_ text: String, names: SpokenNames) -> Reading {
        let (words, ends) = split(text)
        var reading = Reading()
        var at = 0
        while true {
            at = skipLeadIn(words, from: at)
            guard let (found, next) = opening(words, ends, at: at, names: names) else { break }
            reading.openings.append(found)
            reading.words = next
            at = next
        }
        reading.isAll = !reading.openings.isEmpty && skipLeadIn(words, from: at) == words.count
        return reading
    }

    // MARK: One opening

    private static func opening(_ words: [String], _ ends: Set<Int>, at start: Int, names: SpokenNames) -> (Found, next: Int)? {
        // "Open Figma", "გახსენი ფიგმა".
        if let verb = verb(words, at: start) {
            var at = start + verb.words
            var saysThe = false
            while at < words.count, articles.contains(words[at]), names.match(words[at...]) == nil { // "App Store"
                saysThe = saysThe || words[at] == "the"
                at += 1
            }
            guard let match = names.match(words[at...]), !match.isPlace || verb.goes else { return nil }
            at += match.words
            var saysApp = words[at - match.words - 1].isAppWord // "აპლიკაცია ფიგმა"
            if at < words.count, words[at].isAppWord {
                saysApp = true
                at += 1
            }
            if match.app.isEverydayWord, verb.isLoose || (saysThe && !saysApp) { return nil }
            return found(match, words, ends, next: at, names: names, isNamed: saysApp)
        }
        // "ფიგმა გახსენი". In "ქრომში გახსენი…" Chrome is where, not what.
        var at = start
        while at < words.count, articles.contains(words[at]), names.match(words[at...]) == nil { at += 1 }
        guard let match = names.match(words[at...]) else { return nil }
        at += match.words
        if at < words.count, words[at].isAppWord { at += 1 }
        guard let verb = verb(words, at: at), verb.isGeorgian, !match.isPlace || verb.goes,
              !(match.app.isEverydayWord && verb.isLoose) else { return nil }
        return found(match, words, ends, next: at + verb.words, names: names, isNamed: true)
    }

    private static func found(_ match: SpokenNames.Match, _ words: [String], _ ends: Set<Int>, next: Int,
                              names: SpokenNames, isNamed: Bool) -> (Found, next: Int)? {
        guard next < words.count else {
            // The last word so far. A site may still get "in Safari", a common word almost anything.
            let mayGoOn = !isNamed && (match.app.isEverydayWord || match.couldGoOn) || match.app.isSite
            return (Found(app: match.app, isCertain: !mayGoOn), next)
        }
        if ends.contains(next) { return (Found(app: match.app, isCertain: true), next) } // "Open Figma. In it…"
        let word = words[next]
        // "Open YouTube in Safari", "გახსენი იუთუბი ქრომში": not simply that.
        if elsewhere.contains(word) || names.match(words[next...])?.isPlace == true { return nil }
        // "Open Notes folder".
        if match.app.isEverydayWord, !isNamed, skipLeadIn(words, from: next) == next { return nil }
        return (Found(app: match.app, isCertain: true), next)
    }

    // MARK: Words

    private struct Verb {
        var words: Int
        var isGeorgian = false
        /// Takes a place: "go to Slack", "გადადი სლაკში".
        var goes = false
        /// Also said about things that aren't apps: "start", "go to", "ჩართე" (which plays music).
        var isLoose = false
    }

    private static func verb(_ words: [String], at index: Int) -> Verb? {
        guard index < words.count else { return nil }
        if georgianOpen.contains(words[index]) { return Verb(words: 1, isGeorgian: true) }
        if georgianStart.contains(words[index]) { return Verb(words: 1, isGeorgian: true, isLoose: true) }
        if georgianGo.contains(words[index]) { return Verb(words: 1, isGeorgian: true, goes: true, isLoose: true) }
        let next = index + 1 < words.count ? words[index + 1] : ""
        switch (words[index], next) {
        case ("open", "up"), ("bring", "up"), ("pull", "up"): return Verb(words: 2)
        case ("switch", "to"), ("go", "to"): return Verb(words: 2, goes: true, isLoose: true)
        case ("open", _): return Verb(words: 1)
        case ("launch", _), ("start", _): return Verb(words: 1, isLoose: true)
        default: return nil
        }
    }

    private static let georgianOpen: Set<String> = ["გახსენი", "გახსენით", "გამიხსენი", "გამიხსენით", "გახსნა", "გამიხსნა", "გახსნი", "გააღე"]
    private static let georgianStart: Set<String> = ["ჩართე", "ჩამირთე", "ჩართო", "გაუშვი", "დასტარტე"]
    private static let georgianGo: Set<String> = ["გადადი", "შედი", "გადახვიდე", "შეხვიდე"]

    private static let articles: Set<String> = ["the", "my", "app", "ჩემი", "აპლიკაცია", "აპი", "პროგრამა", "საიტი"]
    private static let elsewhere: Set<String> = ["in", "on", "using", "with", "inside", "from", "via", "ბრაუზერში", "ახალ", "ფანჯარაში"]

    /// Said around a request without changing it. Phrases first, so "can you" counts and "can I" doesn't.
    private static let leadIns: [[String]] = [
        "can you", "could you", "would you", "will you", "i want you to", "i need you to", "i'd like you to", "go ahead and",
        "for me", "thank you", "right now", "შეგიძლია რომ", "თუ შეიძლება", "მინდა რომ", "let's",
        "hey", "hi", "hello", "blinky", "ok", "okay", "um", "uh", "so", "well", "now", "please", "just", "first", "alright", "and",
        "then", "also", "but", "yes", "yeah", "thanks", "quickly",
        "ჰეი", "ბლინქი", "ბლინკი", "გამარჯობა", "აბა", "კარგი", "მოდი", "ახლა", "ეხლა", "ჯერ", "გთხოვ", "და", "მერე", "შემდეგ", "კი", "ხო",
        "შეგიძლია", "შეგიძლიათ", "მინდა", "რომ", "რა", "ერთი", "მაშინ", "სწრაფად", "მადლობა",
    ].map { $0.split(separator: " ").map(String.init) }

    static func skipLeadIn(_ words: [String], from start: Int) -> Int {
        var at = start
        while let phrase = leadIns.first(where: { words[at...].starts(with: $0) }) { at += phrase.count }
        return at
    }

    /// The words, lowercased, and the places where a comma or a sentence ends before the next one.
    static func split(_ text: String) -> (words: [String], ends: Set<Int>) {
        var words: [String] = []
        var ends: Set<Int> = []
        for chunk in text.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace) {
            let parts = chunk.split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
            // "figma.com" is an address, not Figma.
            if parts.count > 1, chunk.dropLast().contains(where: { "./:@".contains($0) }), parts != ["zoom", "us"] {
                words.append(String(chunk))
            } else {
                words += parts
            }
            if let last = chunk.last, ",.!?;:…".contains(last) { ends.insert(words.count) }
        }
        return (words, ends)
    }
}

private extension String {
    var isAppWord: Bool { ["app", "application", "website", "აპლიკაცია", "აპი", "პროგრამა", "საიტი"].contains(self) }
}

import Foundation

// "Open Facebook" when a Facebook tab is there means that tab, not another one. Browsers show their tabs to
// assistive apps by title only, so the title says which tabs are worth a look and the address of the page that
// comes up says whether it was the right one.

/// Which open page is the one that was asked for.
public enum OpenPages {
    /// The page for what is in an address bar: "facebook.com", "https://…". nil for words to search for.
    public static func address(typed text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { return url.host == nil ? nil : url }
        guard let url = URL(string: "https://" + text), let host = url.host, url.user == nil else { return nil }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }), let end = parts.last, end.count >= 2, end.allSatisfy(\.isLetter) else { return nil }
        return url
    }


    /// The site itself ("https://www.facebook.com"), not a page on it.
    public static func isHome(_ url: URL) -> Bool {
        ["", "/"].contains(url.path) && (url.query ?? "").isEmpty && (url.fragment ?? "").isEmpty
    }

    /// A search on a site. It takes the place of what the site's tab shows, as when a person searches there.
    public static func isSearch(_ url: URL) -> Bool {
        let path = url.path.lowercased().split(separator: "/")
        if path.contains("search") || path.contains("results") { return true }
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { $0.name.lowercased() } ?? []
        return names.contains { ["q", "query", "search", "search_query", "keywords"].contains($0) }
    }

    /// What a site is compared by: its host, without what only says which version of it ("www.", "m.").
    public static func site(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        for prefix in ["www.", "m."] where host.hasPrefix(prefix) && host.split(separator: ".").count > 2 {
            host.removeFirst(prefix.count)
        }
        if host.hasSuffix(".wikipedia.org") { host = "wikipedia.org" } // One for each language.
        if let port = url.port { return "\(otherHosts[host] ?? host):\(port)" }
        return otherHosts[host] ?? host
    }

    public static func isSameSite(_ a: URL, _ b: URL) -> Bool {
        guard let site = site(of: a) else { return false }
        return site == self.site(of: b)
    }

    /// Whether `open` already is what `asked` would load. Any page of a site will do when the site itself was asked for.
    public static func shows(_ open: URL, asked: URL) -> Bool {
        guard isSameSite(open, asked) else { return false }
        if isHome(asked) { return true }
        func page(_ url: URL) -> String {
            var path = url.path
            while path.hasSuffix("/") { path.removeLast() }
            return path
        }
        func items(_ url: URL) -> Set<URLQueryItem> {
            Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
        }
        // Sites add their own ("&si=…"), and a fragment can be a page of its own (Gmail's "#sent").
        return page(open) == page(asked) && items(open).isSuperset(of: items(asked))
            && (asked.fragment == nil || asked.fragment == open.fragment)
    }

    /// The tabs whose titles name the site of `asked`, the likeliest first.
    public static func candidates(for asked: URL, titles: [String]) -> [Int] {
        let names = Set(self.names(of: asked).map(squeezed))
        guard !names.isEmpty else { return [] }
        var whole: [Int] = [], part: [Int] = []
        for (index, title) in titles.enumerated() {
            let parts = self.parts(of: title).map(squeezed).filter { !$0.isEmpty }
            guard parts.contains(where: names.contains) else { continue }
            if parts.count == 1 { whole.append(index) } else { part.append(index) }
        }
        return whole + part
    }

    /// A tab with nothing in it yet, which a page can load in.
    public static func isEmptyTab(title: String, pages: [URL]) -> Bool {
        if let page = pages.first { return !["http", "https", "file"].contains(page.scheme?.lowercased() ?? "") }
        return ["new tab", "new", "start page", "about:blank", "favorites"].contains(title.trimmingCharacters(in: .whitespaces).lowercased())
    }

    // MARK: Names

    /// The ways a site calls itself in its titles.
    static func names(of url: URL) -> [String] {
        guard let site = site(of: url) else { return [] }
        if let known = titles[site] { return known + [site] }
        guard site.contains(where: \.isLetter), !site.contains(":") else { return [site] }
        var labels = site.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return [site] }
        labels.removeLast()
        if labels.count >= 2, let last = labels.last, ["co", "com", "org", "net", "gov", "edu", "ac"].contains(last) { labels.removeLast() }
        guard let name = labels.last else { return [site] }
        let parts = labels.dropLast().filter { !["app", "web", "open", "my", "go"].contains($0) }
        return (parts.isEmpty ? [name] : ["\(name) \(parts.joined(separator: " "))", "\(parts.joined(separator: " ")) \(name)"]) + [site]
    }

    /// Where the address doesn't tell the name.
    private static let titles: [String: [String]] = [
        "mail.google.com": ["Gmail"], "x.com": ["X", "Twitter"], "music.youtube.com": ["YouTube Music"],
        "open.spotify.com": ["Spotify", "Web Player", "Spotify Web Player"], "web.whatsapp.com": ["WhatsApp", "WhatsApp Web"],
        "web.telegram.org": ["Telegram", "Telegram Web"], "news.ycombinator.com": ["Hacker News"],
        "drive.google.com": ["Google Drive", "My Drive"], "mail.yahoo.com": ["Yahoo Mail"],
    ]

    /// Addresses that lead to another one.
    private static let otherHosts: [String: String] = [
        "twitter.com": "x.com", "gmail.com": "mail.google.com", "fb.com": "facebook.com", "youtu.be": "youtube.com",
        "chat.openai.com": "chatgpt.com", "mobile.x.com": "x.com", "web.facebook.com": "facebook.com",
    ]

    /// The parts of a title, ready to be compared with names.
    static func names(inTitle title: String) -> [String] { parts(of: title).map(squeezed).filter { !$0.isEmpty } }

    /// "(2) Jazz - YouTube" → "Jazz", "YouTube".
    private static func parts(of title: String) -> [String] {
        var text = title.replacingOccurrences(of: #"\(\d+\+?\)"#, with: " ", options: .regularExpression)
        for separator in [" - ", " – ", " — ", " | ", " · ", " • ", " / ", ": "] {
            text = text.replacingOccurrences(of: separator, with: "\u{1}")
        }
        return text.split(separator: "\u{1}").map(String.init)
    }

    static func squeezed(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// The folders people open by name. The folder itself is opened, not the Finder first: the Finder then brings
/// the window that shows it forward instead of making another.
public enum SpokenFolders {
    /// "desktop", "my Downloads folder", "დესკტოპი" → "~/Desktop", "~/Downloads". nil for any other name.
    public static func path(named name: String) -> String? {
        var words = name.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        while let first = words.first, ["the", "my", "ჩემი"].contains(first) { words.removeFirst() }
        if words.count > 1, let last = words.last, ["folder", "ფოლდერი", "საქაღალდე"].contains(last) { words.removeLast() }
        return names[words.joined(separator: " ")].map { "~/" + $0 }
    }

    /// What `request` asks to open when it is only that: "open the desktop", "გახსენი დესკტოპი", "დესკტოპი გახსენი".
    static func path(openedBy request: String) -> String? {
        for verb in ["open up ", "open ", "go to ", "გახსენი ", "გამიხსენი "] where request.hasPrefix(verb) {
            return path(named: String(request.dropFirst(verb.count)))
        }
        for verb in [" გახსენი", " გამიხსენი"] where request.hasSuffix(verb) {
            return path(named: String(request.dropLast(verb.count)))
        }
        return nil
    }

    private static let names: [String: String] = [
        "desktop": "Desktop", "downloads": "Downloads", "documents": "Documents", "pictures": "Pictures", "movies": "Movies",
        "დესკტოპი": "Desktop", "დესქტოპი": "Desktop", "დესკტოპის": "Desktop", "სამუშაო მაგიდა": "Desktop",
        "ჩამოტვირთვები": "Downloads", "ჩამოტვირთვების": "Downloads", "გადმოწერილები": "Downloads", "დოკუმენტები": "Documents",
        "დოკუმენტების": "Documents",
    ]
}

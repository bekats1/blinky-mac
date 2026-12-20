import Foundation

// A song or a film that plays in the room would be taken for requests, so Blinky stops listening over it. Any website can
// make a sound, though: only what is there to be listened to or watched counts.

/// The apps and websites that play music, films and shows.
public enum Entertainment {
    /// A tab of a browser whose sound is on.
    public struct Tab: Equatable, Sendable {
        public var title: String
        public var isSelected: Bool
        /// The browser marks the tab as the one that makes the sound.
        public var isAudible: Bool

        public init(title: String, isSelected: Bool = false, isAudible: Bool = false) {
            self.title = title
            self.isSelected = isSelected
            self.isAudible = isAudible
        }
    }

    // MARK: Apps

    public static func isPlayer(bundleID: String) -> Bool { players.contains(bundleID) }

    private static let players: Set<String> = [
        "com.apple.Music", "com.apple.iTunes", "com.apple.TV", "com.apple.podcasts", "com.apple.QuickTimePlayerX", "com.apple.iBooksX",
        "com.spotify.client", "com.tidal.desktop", "com.deezer.deezer-desktop", "com.amazon.music", "com.amazon.aiv.AIVApp", "com.qobuz.desktop.client",
        "com.soundcloud.desktop", "com.netflix.Netflix", "com.roon.Roon", "com.coppertino.Vox", "com.swinsian.Swinsian", "org.videolan.vlc",
        "com.colliderli.iina", "io.mpv", "com.firecore.infuse", "tv.plex.desktop", "tv.plex.plexamp", "tv.plex.plex-media-player", "com.github.th-ch.youtube-music",
        "sh.cider.genten", "au.com.shiftyjelly.PocketCasts", "org.jellyfin.jellyfin-media-player",
    ]

    // MARK: Websites

    public static func isSite(_ page: URL) -> Bool {
        guard ["http", "https"].contains(page.scheme?.lowercased() ?? ""), let host = page.host?.lowercased() else { return false }
        if excluded.contains(host) { return false }
        return sites.keys.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// A title names its site at the end: "Jazz - YouTube", "Netflix". "youtube - Google Search" is another one.
    public static func isSite(title: String) -> Bool {
        OpenPages.names(inTitle: title).last.map(names.contains) ?? false
    }

    /// Whether what a browser plays is music or a film. `pages` are the addresses that are in view.
    ///
    /// Browsers that mark the tab with the sound settle it: a paused video in another tab has nothing to do with the
    /// sounds of the page in front. `marks` says that this one does, so that no mark means nothing is heard.
    public static func plays(tabs: [Tab], pages: [URL], marks: Bool) -> Bool {
        let audible = tabs.filter(\.isAudible)
        let inView = pages.contains(where: isSite)
        guard audible.isEmpty else {
            return audible.contains { isSite(title: $0.title) || ($0.isSelected && inView) || isSong($0.title) }
        }
        if marks, !tabs.isEmpty { return false }
        // Without marks only what is in front can be told.
        return inView || tabs.contains { $0.isSelected && isSite(title: $0.title) }
    }

    /// While Spotify plays in a browser, its title is only "Song • Artist".
    private static func isSong(_ title: String) -> Bool {
        let parts = title.components(separatedBy: " • ")
        return parts.count == 2 && !["instagram", "facebook", "threads", "messenger"].contains { title.lowercased().contains($0) }
    }

    private static let names = Set(sites.values.joined().map(OpenPages.squeezed))

    /// Parts of these sites where nothing plays.
    private static let excluded: Set<String> = ["studio.youtube.com", "developer.spotify.com", "artists.spotify.com", "help.netflix.com", "support.spotify.com"]

    /// Their addresses, and what they call themselves in their titles.
    private static let sites: [String: [String]] = [
        // Music and podcasts
        "music.youtube.com": ["YouTube Music"], "open.spotify.com": ["Spotify", "Spotify Web Player", "Web Player"],
        "music.apple.com": ["Apple Music", "Apple Music Web Player"], "podcasts.apple.com": ["Apple Podcasts"], "soundcloud.com": ["SoundCloud"],
        "music.amazon.com": ["Amazon Music"], "deezer.com": ["Deezer"], "tidal.com": ["TIDAL"], "bandcamp.com": ["Bandcamp"],
        "pandora.com": ["Pandora"], "mixcloud.com": ["Mixcloud"], "audiomack.com": ["Audiomack"], "qobuz.com": ["Qobuz"], "last.fm": ["Last.fm"],
        "music.yandex.ru": ["Yandex Music", "Яндекс Музыка"], "music.yandex.com": ["Yandex Music"], "tunein.com": ["TuneIn"], "iheart.com": ["iHeart", "iHeartRadio"],
        "radio.garden": ["Radio Garden"], "audible.com": ["Audible", "Audible.com"],
        // Video
        "youtube.com": ["YouTube"], "youtu.be": [], "youtubekids.com": ["YouTube Kids"], "vimeo.com": ["Vimeo"], "dailymotion.com": ["Dailymotion"],
        "twitch.tv": ["Twitch"], "kick.com": ["Kick"], "tiktok.com": ["TikTok"], "rutube.ru": ["Rutube"], "bilibili.com": ["bilibili"],
        // Films, shows and sport
        "netflix.com": ["Netflix"], "disneyplus.com": ["Disney+", "Disney Plus"], "primevideo.com": ["Prime Video", "Amazon Prime Video"],
        "max.com": ["Max", "HBO Max"], "hbomax.com": ["HBO Max"], "tv.apple.com": ["Apple TV", "Apple TV+"], "hulu.com": ["Hulu"],
        "peacocktv.com": ["Peacock"], "paramountplus.com": ["Paramount+", "Paramount Plus"], "crunchyroll.com": ["Crunchyroll"],
        "mubi.com": ["MUBI"], "plex.tv": ["Plex"], "tubitv.com": ["Tubi"], "pluto.tv": ["Pluto TV"], "dazn.com": ["DAZN"], "kinopoisk.ru": ["Кинопоиск"],
        "adjaranet.com": ["Adjaranet"], "imovies.cc": ["iMovies", "iMovies.cc"], "ge.movie": ["GE.MOVIE"], "myvideo.ge": ["MyVideo", "Myvideo.ge"],
    ]
}

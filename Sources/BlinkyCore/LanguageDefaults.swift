import Foundation

/// The language Blinky starts in. English is the default, and Georgian (which Blinky speaks as well as English)
/// when the Mac's first preferred language is Georgian. Only the starting values: whatever the user chooses
/// in Settings stays.
///
/// Installs from before English became the default started in Georgian, and keep it (`keepsGeorgian`).
public enum LanguageDefaults {
    /// Set at the first launch with these defaults. An install that finished onboarding without it is older.
    public static let markerKey = "languageDefaults.followTheMac"

    /// Whether the Mac's first preferred language (`Locale.preferredLanguages`) is Georgian.
    public static func prefersGeorgian(_ preferredLanguages: [String]) -> Bool {
        guard let first = preferredLanguages.first else { return false }
        return Locale(identifier: first).language.languageCode?.identifier == "ka"
    }

    /// An earlier install, used before these defaults came: it keeps the Georgian it started with.
    public static func keepsGeorgian(hasCompletedOnboarding: Bool, isMarked: Bool) -> Bool {
        hasCompletedOnboarding && !isMarked
    }

    /// What ElevenLabs listens for at first: Georgian for Georgian, otherwise detected (English and 90+ more).
    public static func scribeLanguage(prefersGeorgian: Bool) -> ScribeLanguage {
        prefersGeorgian ? .georgian : .auto
    }

    /// The ElevenLabs voice Blinky has at first.
    public static func voice(prefersGeorgian: Bool) -> BlinkyVoice.Voice {
        prefersGeorgian ? BlinkyVoice.georgian[0] : BlinkyVoice.international[0]
    }
}

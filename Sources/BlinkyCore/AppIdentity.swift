import Foundation

/// Blinky's own names on the Mac: its bundle id (also its preferences domain and the Keychain service of
/// the API keys) and its folder under ~/Library/Application Support. Blinky used Glide's names until it
/// took its own; `RenameMigration` carries the data over from those older names.
public enum AppIdentity {
    /// The bundle id `scripts/build_app.sh` builds with, which is also the preferences domain.
    public static let bundleID = "app.blinky.mac"
    /// The Keychain service under which the API keys are stored, one item per provider.
    public static let keychainService = bundleID
    /// The folder under ~/Library/Application Support.
    public static let supportFolderName = "Blinky"

    /// ~/Library/Application Support/Blinky, or a path inside it (`"Models"`, `"AboutYou.json"`).
    /// Not created here: callers that write create what they need.
    public static func supportURL(_ path: String = "", isDirectory: Bool = false) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = base.appendingPathComponent(supportFolderName, isDirectory: true)
        return path.isEmpty ? folder : folder.appendingPathComponent(path, isDirectory: isDirectory)
    }
}

import Foundation

/// What to carry over from the app's older names to its own (`AppIdentity`). Blinky was built as Glide
/// (`app.glide.mac`, folder "Glide") before it took its own names, and Glide was once called Freefall.
/// Pure: the app target reads the old preferences, Keychain items and folders, asks these functions what to
/// copy, and does the copying (`LegacyDataMigration`). Nothing old is ever deleted or moved (an upstream
/// Glide installed on the same Mac keeps working), and nothing under the new name is overwritten.
public enum RenameMigration {
    /// One older name of the app.
    public struct LegacyName: Equatable, Sendable {
        /// The old bundle id, which is also the old preferences domain.
        public let defaultsDomain: String
        /// The old Keychain service of the API keys.
        public let keychainService: String
        /// The old folder name under ~/Library/Application Support.
        public let supportFolder: String
    }

    /// The names Blinky used before its own, newest first: a value found under a newer name wins over the
    /// same value under an older one.
    public static let legacyNames: [LegacyName] = [
        LegacyName(defaultsDomain: "app.glide.mac", keychainService: "app.glide.mac", supportFolder: "Glide"),
        LegacyName(defaultsDomain: "app.freefall.mac", keychainService: "app.freefall.mac", supportFolder: "Freefall"),
    ]

    /// Set in the new preferences once the preferences and the folder have been migrated.
    public static let defaultsDoneKey = "migration.renamedToBlinky.defaults"
    /// Set in the new preferences once the Keychain items have been migrated (or the user declined).
    public static let keychainDoneKey = "migration.renamedToBlinky.keychain"

    /// Whether a build with this bundle id should migrate: only the app under its own name does. `swift run`
    /// has no bundle id and keeps its own preferences, and a build still under an old name must not copy
    /// its data into itself.
    public static func migrates(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return !legacyNames.contains { $0.defaultsDomain == bundleID }
    }

    /// The old preferences to copy: every key the new domain doesn't have yet, except migration flags (this
    /// migration's and the earlier ones'). A value the user already set under the new name always wins.
    public static func defaultsToCopy(old: [String: Any], new: [String: Any]) -> [String: Any] {
        var copy: [String: Any] = [:]
        for (key, value) in old where new[key] == nil && !isMigrationFlag(key) {
            copy[key] = value
        }
        return copy
    }

    /// The Keychain accounts (provider ids) to copy: those under the old service with no item under the
    /// new one, each once, in a stable order.
    public static func accountsToCopy(old: [String], existingNew: Set<String>) -> [String] {
        var seen = Set<String>()
        return old.filter { !$0.isEmpty && !existingNew.contains($0) && seen.insert($0).inserted }.sorted()
    }

    public enum FolderAction: Equatable, Sendable {
        /// Copy the old folder whole to the new location.
        case copy
        /// Both folders exist (a `swift run` build, an earlier launch or a newer old name already created the
        /// new one): copy only the old items the new folder lacks (`itemsToCopy`).
        case copyMissing
        /// Leave everything where it is: there is no old folder.
        case none
    }

    /// The old Application Support folder is copied whole when the new one doesn't exist yet; when both
    /// exist, only the old items missing from the new one are copied, so nothing under the new name is
    /// overwritten. On APFS a copy is a clone, so the voice model's files take no extra space.
    public static func folderAction(oldExists: Bool, newExists: Bool) -> FolderAction {
        guard oldExists else { return .none }
        return newExists ? .copyMissing : .copy
    }

    /// The top-level items of the old folder to copy into an existing new one: those it doesn't have yet,
    /// in a stable order. Hidden files (.DS_Store) stay behind.
    public static func itemsToCopy(old: [String], existingNew: Set<String>) -> [String] {
        Set(old.filter { !$0.isEmpty && !$0.hasPrefix(".") && !existingNew.contains($0) }).sorted()
    }

    /// How a Keychain step ended, and whether it should be tried again at the next launch.
    public enum KeychainOutcome: Equatable, Sendable {
        /// Done: every item was copied or already present (or there were none).
        case finished
        /// The user declined access to the old items: don't ask again.
        case declined
        /// Couldn't read the old items now (keychain locked, interaction not allowed…): try next launch.
        case retryLater
    }

    /// The outcome of the Keychain step over every old name: a decline ends it, otherwise any name that
    /// has to be retried makes the whole step retry.
    public static func combined(_ outcomes: [KeychainOutcome]) -> KeychainOutcome {
        if outcomes.contains(.declined) { return .declined }
        if outcomes.contains(.retryLater) { return .retryLater }
        return .finished
    }

    /// Whether the Keychain migration is over: everything but `retryLater` records the flag.
    public static func recordsKeychainDone(_ outcome: KeychainOutcome) -> Bool {
        outcome != .retryLater
    }

    /// The flags of this and earlier renames (`migration.renamedFromFreefall.defaults`, …), which belong
    /// to the domain that set them and are never copied.
    private static func isMigrationFlag(_ key: String) -> Bool {
        key.hasPrefix("migration.renamed")
    }
}

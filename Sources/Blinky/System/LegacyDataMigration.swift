import Foundation
import BlinkyCore
import os
import Security

/// Carries the user's data over from the app's older names (`RenameMigration.legacyNames`: Glide, then
/// Freefall) at launch, before any setting or key is read: preferences (old domains such as
/// `app.glide.mac`), API keys (old Keychain services) and the old folders under ~/Library/Application
/// Support. One-time and idempotent: it only adds what is missing under the new name, never overwrites, and
/// never deletes or moves the old data, so an upstream Glide on the same Mac keeps its own. Key values are
/// never logged.
///
/// `RenameMigration` (BlinkyCore) decides what to copy; this type does the reading and writing.
enum LegacyDataMigration {
    private static let log = Logger(subsystem: "app.blinky", category: "migration")

    /// Runs the steps that haven't finished yet. Only the bundled app under its own name migrates, and
    /// `touchKeychain: false` skips the Keychain step for debug modes that must never show a Keychain prompt.
    static func runIfNeeded(defaults: UserDefaults = .standard, touchKeychain: Bool = true) {
        guard RenameMigration.migrates(bundleID: Bundle.main.bundleIdentifier) else { return }

        if !defaults.bool(forKey: RenameMigration.defaultsDoneKey) {
            for legacy in RenameMigration.legacyNames {
                migrateDefaults(from: legacy, into: defaults)
                migrateSupportFolder(from: legacy)
            }
            defaults.set(true, forKey: RenameMigration.defaultsDoneKey)
        }
        if touchKeychain, !defaults.bool(forKey: RenameMigration.keychainDoneKey) {
            var outcomes: [RenameMigration.KeychainOutcome] = []
            for legacy in RenameMigration.legacyNames {
                let outcome = migrateKeychain(from: legacy)
                outcomes.append(outcome)
                // The user said no: don't ask about the older names' items either.
                if outcome == .declined { break }
            }
            if RenameMigration.recordsKeychainDone(RenameMigration.combined(outcomes)) {
                defaults.set(true, forKey: RenameMigration.keychainDoneKey)
            }
        }
    }

    // MARK: Preferences

    private static func migrateDefaults(from legacy: RenameMigration.LegacyName, into defaults: UserDefaults) {
        guard let old = defaults.persistentDomain(forName: legacy.defaultsDomain), !old.isEmpty else { return }
        // Read the new domain again for each old name, so a value copied from a newer name wins.
        let new = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        let copy = RenameMigration.defaultsToCopy(old: old, new: new)
        for (key, value) in copy { defaults.set(value, forKey: key) }
        log.info("Copied \(copy.count, privacy: .public) preferences from \(legacy.defaultsDomain, privacy: .public)")
    }

    // MARK: Application Support

    private static func migrateSupportFolder(from legacy: RenameMigration.LegacyName) {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let old = support.appendingPathComponent(legacy.supportFolder, isDirectory: true)
        let new = AppIdentity.supportURL()
        let action = RenameMigration.folderAction(oldExists: fm.fileExists(atPath: old.path),
                                                  newExists: fm.fileExists(atPath: new.path))
        switch action {
        case .none:
            return
        case .copy:
            do {
                // A clone on APFS: the voice model's 600 MB take no extra space.
                try fm.copyItem(at: old, to: new)
                log.info("Copied the \(legacy.supportFolder, privacy: .public) folder to the new one")
            } catch {
                log.error("Couldn't copy the \(legacy.supportFolder, privacy: .public) folder: \(error.localizedDescription, privacy: .public)")
            }
        case .copyMissing:
            // The new folder already exists (e.g. `swift run` created its workspace, or a newer old name was
            // copied first): bring over only what it lacks, and never replace an item that is already there.
            let oldItems = (try? fm.contentsOfDirectory(atPath: old.path)) ?? []
            let newItems = Set((try? fm.contentsOfDirectory(atPath: new.path)) ?? [])
            var copied = 0
            for name in RenameMigration.itemsToCopy(old: oldItems, existingNew: newItems) {
                do {
                    try fm.copyItem(at: old.appendingPathComponent(name), to: new.appendingPathComponent(name))
                    copied += 1
                } catch {
                    log.error("Couldn't copy an Application Support item: \(error.localizedDescription, privacy: .public)")
                }
            }
            log.info("Copied \(copied, privacy: .public) items from the \(legacy.supportFolder, privacy: .public) folder")
        }
    }

    // MARK: Keychain

    private static func migrateKeychain(from legacy: RenameMigration.LegacyName) -> RenameMigration.KeychainOutcome {
        // Attributes only: listing the old items never asks the user for access.
        var listQuery = baseQuery(service: legacy.keychainService)
        listQuery[kSecMatchLimit as String] = kSecMatchLimitAll
        listQuery[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let listStatus = SecItemCopyMatching(listQuery as CFDictionary, &result)
        switch listStatus {
        case errSecSuccess: break
        case errSecItemNotFound: return .finished
        case errSecUserCanceled, errSecAuthFailed: return .declined
        default:
            log.error("Couldn't list the old Keychain items: \(listStatus, privacy: .public)")
            return .retryLater
        }
        let items = (result as? [[String: Any]]) ?? []
        let oldAccounts = items.compactMap { $0[kSecAttrAccount as String] as? String }
        let existing = Set(oldAccounts.filter { KeychainStore.exists(account: $0) })
        let accounts = RenameMigration.accountsToCopy(old: oldAccounts, existingNew: existing)

        var outcome = RenameMigration.KeychainOutcome.finished
        var copied = 0
        for account in accounts {
            // Reading the value of an item another build created may show one Keychain prompt per item.
            var readQuery = baseQuery(service: legacy.keychainService)
            readQuery[kSecAttrAccount as String] = account
            readQuery[kSecReturnData as String] = true
            readQuery[kSecMatchLimit as String] = kSecMatchLimitOne
            var data: CFTypeRef?
            let status = SecItemCopyMatching(readQuery as CFDictionary, &data)
            switch status {
            case errSecSuccess:
                guard let value = data as? Data, !value.isEmpty else { continue }
                if add(value, account: account) { copied += 1 } else { outcome = .retryLater }
            case errSecItemNotFound:
                continue
            case errSecUserCanceled, errSecAuthFailed:
                // The user said no: don't ask for the remaining items, now or at the next launch.
                log.info("Copied \(copied, privacy: .public) API keys; the user declined access to the rest")
                return .declined
            default:
                log.error("Couldn't read an old Keychain item: \(status, privacy: .public)")
                outcome = .retryLater
            }
        }
        log.info("Copied \(copied, privacy: .public) API keys from \(legacy.keychainService, privacy: .public)")
        return outcome
    }

    /// Adds the item under the new service, leaving any existing one alone.
    private static func add(_ value: Data, account: String) -> Bool {
        var item = baseQuery(service: KeychainStore.service)
        item[kSecAttrAccount as String] = account
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        return status == errSecSuccess || status == errSecDuplicateItem
    }

    private static func baseQuery(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
        ]
    }
}

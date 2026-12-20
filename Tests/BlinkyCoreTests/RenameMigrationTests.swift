import XCTest
@testable import BlinkyCore

final class RenameMigrationTests: XCTestCase {

    func testCopiesOnlyKeysTheNewDomainLacks() {
        let old: [String: Any] = ["model": "haiku", "effort": "high", "speakReplies": true]
        let new: [String: Any] = ["effort": "low"]
        let copy = RenameMigration.defaultsToCopy(old: old, new: new)
        XCTAssertEqual(Set(copy.keys), ["model", "speakReplies"])
        XCTAssertEqual(copy["model"] as? String, "haiku")
        XCTAssertEqual(copy["speakReplies"] as? Bool, true)
    }

    func testNewValuesAlwaysWin() {
        let copy = RenameMigration.defaultsToCopy(old: ["model": "sonnet"], new: ["model": "haiku"])
        XCTAssertTrue(copy.isEmpty)
    }

    func testEmptyOldDomainCopiesNothing() {
        XCTAssertTrue(RenameMigration.defaultsToCopy(old: [:], new: ["model": "haiku"]).isEmpty)
    }

    func testMigrationFlagsAreNeverCopied() {
        let old: [String: Any] = [RenameMigration.defaultsDoneKey: true, RenameMigration.keychainDoneKey: true,
                                  "migration.renamedFromFreefall.defaults": true,
                                  "migration.renamedFromFreefall.keychain": true, "model": "haiku"]
        XCTAssertEqual(Set(RenameMigration.defaultsToCopy(old: old, new: [:]).keys), ["model"])
    }

    func testANewerOldNameWinsOverAnOlderOne() {
        // Glide's values are copied first; Freefall's only fill what is still missing.
        var new: [String: Any] = [:]
        for old in [["model": "opus"], ["model": "haiku", "effort": "high"]] as [[String: Any]] {
            for (key, value) in RenameMigration.defaultsToCopy(old: old, new: new) { new[key] = value }
        }
        XCTAssertEqual(new["model"] as? String, "opus")
        XCTAssertEqual(new["effort"] as? String, "high")
    }

    func testCopyingTwiceIsANoOp() {
        let old: [String: Any] = ["model": "haiku", "providerBaseURLs": ["ollama": "http://localhost:11434"]]
        var new: [String: Any] = [:]
        for (key, value) in RenameMigration.defaultsToCopy(old: old, new: new) { new[key] = value }
        XCTAssertTrue(RenameMigration.defaultsToCopy(old: old, new: new).isEmpty)
        XCTAssertEqual(new["providerBaseURLs"] as? [String: String], ["ollama": "http://localhost:11434"])
    }

    func testAccountsToCopySkipsExistingEmptyAndDuplicates() {
        let accounts = RenameMigration.accountsToCopy(old: ["openrouter", "minimax", "", "minimax", "deepseek"],
                                                      existingNew: ["deepseek"])
        XCTAssertEqual(accounts, ["minimax", "openrouter"])
    }

    func testAccountsToCopyWhenEverythingExists() {
        XCTAssertTrue(RenameMigration.accountsToCopy(old: ["minimax"], existingNew: ["minimax"]).isEmpty)
    }

    func testFolderIsCopiedWholeOnlyWhenTheNewOneIsMissing() {
        XCTAssertEqual(RenameMigration.folderAction(oldExists: true, newExists: false), .copy)
        XCTAssertEqual(RenameMigration.folderAction(oldExists: true, newExists: true), .copyMissing)
        XCTAssertEqual(RenameMigration.folderAction(oldExists: false, newExists: false), .none)
        XCTAssertEqual(RenameMigration.folderAction(oldExists: false, newExists: true), .none)
    }

    func testMergeCopiesOnlyItemsTheNewFolderLacks() {
        let items = RenameMigration.itemsToCopy(old: ["workspace", "AppNotes.json", "OpenCode", ".DS_Store", ""],
                                                existingNew: ["workspace"])
        XCTAssertEqual(items, ["AppNotes.json", "OpenCode"])
        XCTAssertTrue(RenameMigration.itemsToCopy(old: ["workspace"], existingNew: ["workspace"]).isEmpty)
    }

    func testKeychainFlagIsRecordedUnlessRetrying() {
        XCTAssertTrue(RenameMigration.recordsKeychainDone(.finished))
        XCTAssertTrue(RenameMigration.recordsKeychainDone(.declined))
        XCTAssertFalse(RenameMigration.recordsKeychainDone(.retryLater))
    }

    func testKeychainOutcomeOverEveryOldName() {
        XCTAssertEqual(RenameMigration.combined([]), .finished)
        XCTAssertEqual(RenameMigration.combined([.finished, .finished]), .finished)
        XCTAssertEqual(RenameMigration.combined([.finished, .retryLater]), .retryLater)
        XCTAssertEqual(RenameMigration.combined([.retryLater, .declined]), .declined)
    }

    func testOnlyTheAppUnderItsOwnNameMigrates() {
        XCTAssertTrue(RenameMigration.migrates(bundleID: AppIdentity.bundleID))
        XCTAssertFalse(RenameMigration.migrates(bundleID: nil))
        XCTAssertFalse(RenameMigration.migrates(bundleID: "app.glide.mac"))
        XCTAssertFalse(RenameMigration.migrates(bundleID: "app.freefall.mac"))
    }

    func testIdentifiers() {
        XCTAssertEqual(AppIdentity.bundleID, "app.blinky.mac")
        XCTAssertEqual(AppIdentity.keychainService, "app.blinky.mac")
        XCTAssertEqual(AppIdentity.supportFolderName, "Blinky")
        XCTAssertEqual(AppIdentity.supportURL("Models", isDirectory: true).pathComponents.suffix(2), ["Blinky", "Models"])
        XCTAssertEqual(RenameMigration.legacyNames.map(\.defaultsDomain), ["app.glide.mac", "app.freefall.mac"])
        XCTAssertEqual(RenameMigration.legacyNames.map(\.keychainService), ["app.glide.mac", "app.freefall.mac"])
        XCTAssertEqual(RenameMigration.legacyNames.map(\.supportFolder), ["Glide", "Freefall"])
    }
}

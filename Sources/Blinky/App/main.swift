import AppKit

if CommandLine.arguments.contains("--version") {
    print("Blinky 0.1.0")
    exit(0)
}

// Carry settings, API keys and app files over from the older names (Glide, Freefall) before anything reads them.
LegacyDataMigration.runIfNeeded(touchKeychain: !KeychainStore.isClosed)

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // Menu-bar utility: no Dock icon, and Blinky never steals focus from the app you're using.
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) {
        app.run()
    }
}

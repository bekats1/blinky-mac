import AppKit
import SwiftUI
import BlinkyCore

/// The Settings window, bound directly to `AppSettings` (see `SettingsView`).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: UIEditableWindow
    private let permissionMonitor: UIPermissionMonitor
    private let claudeStatus: UIClaudeStatusModel
    private let model = SettingsWindowModel()
    private var hasBeenShown = false
    private let autosavesFrame: Bool

    /// `autosavesFrame: false` (debug snapshots) leaves the user's saved window frame alone.
    init(settings: AppSettings, keeper: MemoryKeeper, claudeStatus: @escaping () async -> ClaudeStatus, permissions: PermissionsProviding,
         sayHello: @escaping () async -> String? = { nil }, onForgetEverything: @escaping () -> Void = {}, autosavesFrame: Bool = true) {
        self.autosavesFrame = autosavesFrame
        permissionMonitor = UIPermissionMonitor(permissions: permissions)
        self.claudeStatus = UIClaudeStatusModel(fetch: claudeStatus)
        window = UIEditableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 806, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true)
        super.init()

        window.title = "Blinky Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty toolbar makes the title bar taller: the window buttons then sit inside the sidebar, as in the design.
        let toolbar = NSToolbar(identifier: "BlinkySettings")
        toolbar.allowsUserCustomization = false
        if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = NSColor(SettingsStyle.page)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 700, height: 480)
        if autosavesFrame { window.setFrameAutosaveName(Self.frameName) }
        let host = NSHostingView(rootView: SettingsView(
            window: model, settings: settings, permissions: permissionMonitor, claude: self.claudeStatus, keeper: keeper, sayHello: sayHello,
            onForgetEverything: onForgetEverything,
            onClose: { [weak window] in window?.close() }))
        // Only enforce the minimum size; the user may resize the window freely.
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.delegate = self
        model.blinky.pointerOffset = { [weak window] in
            guard let window else { return nil }
            let mouse = NSEvent.mouseLocation, blinky = SettingsStyle.blinkyCenter
            return SIMD2(mouse.x - window.frame.minX - blinky.x, window.frame.maxY - blinky.y - mouse.y)
        }
    }

    /// Not the old window's name: that one was narrow and tall.
    private static let frameName = "DotSettingsWindow"

    /// Shows the window and activates Blinky (it is a normal window).
    func show(_ page: SettingsPage? = nil) {
        if let page { model.page = page }
        if !hasBeenShown {
            hasBeenShown = true
            if !autosavesFrame || !window.setFrameUsingName(Self.frameName) { window.center() }
        }
        keepOnScreen()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        permissionMonitor.setActive(true)
        model.isVisible = true
        if !claudeStatus.isChecking { claudeStatus.recheck() }
    }

    /// A saved frame from another display, or one taller than this screen, can put the title bar
    /// (and its close button) out of reach: shrink and move the window into the visible area.
    private func keepOnScreen() {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: false) }
    }

    /// Debug (`--window-snapshot`): renders the window's content to a PNG.
    func debugSnapshot(to url: URL) -> String {
        model.isVisible = true
        return window.uiDebugSnapshot(to: url)
    }

    func debugResize(height: CGFloat) { window.setContentSize(NSSize(width: window.frame.width, height: height)) }

    func close() { window.close() }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        permissionMonitor.setActive(false)
        model.isVisible = false
        // Don't leave Blinky active without a window: typing (the user's and the agent's) would
        // go nowhere instead of to the app they were using.
        if !NSApp.windows.contains(where: { $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) }) {
            UIActivation.yieldToPreviousApp()
        }
    }

    /// The empty toolbar would be a bar across the full screen.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposed.union([.fullScreen, .autoHideMenuBar, .autoHideDock, .autoHideToolbar])
    }

    /// Polls permissions only while the window can actually be seen.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        let isVisible = window.isVisible && window.occlusionState.contains(.visible)
        permissionMonitor.setActive(isVisible)
        if model.isVisible != isVisible { model.isVisible = isVisible }
    }
}

/// State of the on-device voice model: download progress, preparing, ready, or an error with Retry.
struct UIVoiceModelStatusRow: View {
    @ObservedObject var store: VoiceModelStore
    /// Whether the model covers the speech language (otherwise Apple's text is used).
    let languageSupported: Bool

    var body: some View {
        LabeledContent("Voice model") {
            HStack(spacing: 8) {
                if store.state.isBusy {
                    ProgressView().controlSize(.small)
                }
                Text(languageSupported ? store.state.statusText : "Not used for this language")
                    .foregroundStyle(store.state == .ready ? BlinkyTheme.text : BlinkyTheme.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                if languageSupported { action }
            }
        }
    }

    @ViewBuilder
    private var action: some View {
        switch store.state {
        case .failed:
            Button("Retry") { store.retry() }
        case .notDownloaded:
            Button("Download") { store.prepare() }
        case .notLoaded:
            Button("Load now") { store.prepare() }
        case .downloading, .preparing, .ready:
            EmptyView()
        }
    }
}

/// Path, version and sign-in state of the local Claude Code CLI, with a Re-check button.
struct UIClaudeStatusRows: View {
    @ObservedObject var claude: UIClaudeStatusModel

    var body: some View {
        LabeledContent("Status") {
            HStack(spacing: 8) {
                if claude.isChecking {
                    ProgressView().controlSize(.small)
                }
                Text(summary).foregroundStyle(claude.isReady ? BlinkyTheme.text : BlinkyTheme.secondary)
                Button("Re-check") { claude.recheck() }
                    .disabled(claude.isChecking)
            }
        }
        if let status = claude.status {
            LabeledContent("Path") {
                Text(status.cliPath ?? "Not found")
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let version = status.version {
                LabeledContent("Version", value: version)
            }
            if let detail = status.detail, !detail.isEmpty, !claude.isReady {
                SettingNote(detail).textSelection(.enabled)
            }
        }
    }

    private var summary: String {
        guard let status = claude.status else { return claude.isChecking ? "Checking…" : "Not checked" }
        guard status.isInstalled else { return "Not installed" }
        guard status.loggedIn else { return "Not signed in" }
        if let method = status.authMethod, !method.isEmpty, method != "none" {
            return "Signed in (\(method))"
        }
        return "Signed in"
    }
}

import AppKit
import ApplicationServices
import BlinkyCore

/// Does what `WindowCommand` says to the window in front: with the item in the app's Window menu, the one behind macOS's own
/// shortcut, pressed without opening the menu, or by setting the window itself where an app has no such item.
@MainActor
final class WindowControl {
    struct Problem: Error { var message: String }

    private struct Window: @unchecked Sendable { let ax: AXUIElement }

    /// What Blinky did to a window last, so that `restore` can undo it.
    private var last: (window: Window, pid: pid_t, frame: CGRect?)?

    nonisolated private static let queryTimeout: Float = 0.3
    private static let poll: Duration = .milliseconds(40)
    /// How long a window may take to get where it was sent. macOS animates it.
    private static let moveTimeout: Duration = .milliseconds(700)
    private static let fullScreenTimeout: Duration = .milliseconds(2000)
    /// A window says it has left full screen before it has: until then it can't be moved.
    private static let leaveFullScreen: Duration = .milliseconds(900)

    /// Returns what was done, or throws why it couldn't be. It is only over when the window is where it should be.
    func perform(_ command: WindowCommand) async throws -> String {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            throw Problem(message: "no app window is in front")
        }
        let pid = app.processIdentifier, name = app.localizedName ?? "the app"
        if command == .hide {
            guard app.hide() else { throw Problem(message: "\(name) can't be hidden") }
            return "hid \(name)"
        }
        // "Bring it back" right after minimizing: the window is in the Dock, and another one may be in front.
        if command == .restore, let (hidden, owner) = minimizedWindow(of: pid) {
            Self.set(hidden, kAXMinimizedAttribute, kCFBooleanFalse)
            NSRunningApplication(processIdentifier: owner)?.activate()
            try await wait(Self.moveTimeout, "the window stayed in the Dock") { Self.bool(hidden, kAXMinimizedAttribute) == false }
            return command.summary
        }
        if command == .minimizeAll {
            let windows = Self.windows(of: pid).filter { Self.bool($0, kAXMinimizedAttribute) == false }
            guard !windows.isEmpty else { throw Problem(message: "\(name) has no open window") }
            for window in windows { Self.set(window, kAXMinimizedAttribute, kCFBooleanTrue) }
            return command.summary
        }
        guard let window = Self.focusedWindow(of: pid) else { throw Problem(message: "\(name) has no window in front") }
        switch command {
        case .minimize:
            last = (window, pid, nil)
            Self.set(window, kAXMinimizedAttribute, kCFBooleanTrue)
            try await wait(Self.moveTimeout, "\(name)'s window can't be minimized") { Self.bool(window, kAXMinimizedAttribute) != false }
        case .close:
            guard let button = Self.element(window, kAXCloseButtonAttribute) else { throw Problem(message: "the window has no close button") }
            AXUIElementPerformAction(button, kAXPressAction as CFString)
            try await wait(Self.moveTimeout, "the window is still open: it may be asking something") { Self.frame(window) == nil }
        case .fullscreen, .exitFullscreen:
            try await setFullScreen(window, command == .fullscreen, name: name)
        default:
            if Self.bool(window, "AXFullScreen") == true {
                try await setFullScreen(window, false, name: name)
                try await Task.sleep(for: Self.leaveFullScreen)
            }
            try await arrange(window, command, pid: pid, name: name)
        }
        return command.summary
    }

    /// The window Blinky minimized last, or when the app in front shows none, its first one in the Dock.
    private func minimizedWindow(of pid: pid_t) -> (Window, pid_t)? {
        if let last, Self.bool(last.window, kAXMinimizedAttribute) == true { return (last.window, last.pid) }
        let windows = Self.windows(of: pid)
        guard let first = windows.first, windows.allSatisfy({ Self.bool($0, kAXMinimizedAttribute) == true }) else { return nil }
        return (first, pid)
    }

    private func setFullScreen(_ window: Window, _ isOn: Bool, name: String) async throws {
        guard Self.bool(window, "AXFullScreen") != isOn else { return }
        Self.set(window, "AXFullScreen", isOn ? kCFBooleanTrue : kCFBooleanFalse)
        try await wait(Self.fullScreenTimeout, "\(name)'s window doesn't go \(isOn ? "into" : "out of") full screen") {
            Self.bool(window, "AXFullScreen") == isOn
        }
    }

    private func arrange(_ window: Window, _ command: WindowCommand, pid: pid_t, name: String) async throws {
        guard let before = Self.frame(window), let screen = Self.freeScreen(around: before) else {
            throw Problem(message: "\(name)'s window can't be moved")
        }
        func isThere() -> Bool {
            guard let now = Self.frame(window) else { return false }
            return command == .restore ? now != before : command.isDone(now, from: before, in: screen)
        }
        if command != .restore, isThere() { return }
        if let id = command.menuItem, let item = await Self.menuItem(id, of: pid) {
            AXUIElementPerformAction(item.ax, kAXPressAction as CFString)
            if await settles(isThere) {
                if command != .restore { last = (window, pid, before) }
                return
            }
        }
        // The app has no such item (Paper), or it did nothing.
        let saved = last.flatMap { CFEqual($0.window.ax, window.ax) ? $0.frame : nil }
        guard let target = command == .restore ? saved : command.frame(for: before, in: screen) else {
            throw Problem(message: "there is no earlier size to go back to")
        }
        Self.place(window, target)
        if await settles({ isThere() }) {
            last = (window, pid, command == .restore ? nil : before)
            return
        }
        // Windows with a smallest size, or a fixed one, go as far as they can.
        guard let now = Self.frame(window), now != before else { throw Problem(message: "\(name)'s window can't be moved or resized") }
        last = (window, pid, before)
    }

    private func settles(_ isThere: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + Self.moveTimeout
        while !isThere() {
            guard ContinuousClock.now < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: Self.poll)
        }
        return true
    }

    private func wait(_ time: Duration, _ problem: String, until isThere: () -> Bool) async throws {
        let deadline = ContinuousClock.now + time
        while !isThere() {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw Problem(message: problem) }
            try await Task.sleep(for: Self.poll)
        }
    }

    // MARK: Reading

    /// The part of a window's screen that isn't the menu bar or the Dock, with y growing downwards as in Accessibility.
    private static func freeScreen(around window: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first else { return nil }
        func flipped(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height) }
        func shared(_ screen: NSScreen) -> CGFloat {
            let common = flipped(screen.frame).intersection(window)
            return common.isNull ? 0 : common.width * common.height
        }
        return NSScreen.screens.max { shared($0) < shared($1) }.map { flipped($0.visibleFrame) }
    }

    /// Finds the item by its action's name, which is the same in every language. The Window menu is one of the last.
    nonisolated private static func menuItem(_ id: String, of pid: pid_t) async -> Window? {
        await Task.detached(priority: .userInitiated) { () -> Window? in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, queryTimeout)
            guard let bar = value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.5
            func search(_ element: AXUIElement, depth: Int) -> Window? {
                for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
                    if value(child, kAXIdentifierAttribute) as? String == id { return Window(ax: child) }
                    if depth < 4, let found = search(child, depth: depth + 1) { return found }
                }
                return nil
            }
            for menu in (value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []).reversed() {
                if let found = search(menu, depth: 1) { return found }
            }
            return nil
        }.value
    }

    private static func focusedWindow(of pid: pid_t) -> Window? {
        let app = Window(ax: AXUIElementCreateApplication(pid))
        let found = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
        return found.map(Window.init) ?? windows(of: pid).first { bool($0, kAXMinimizedAttribute) == false }
    }

    private static func windows(of pid: pid_t) -> [Window] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, queryTimeout)
        return (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).map(Window.init).filter {
            // In the Dock a window calls itself a dialog.
            value($0.ax, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole || bool($0, kAXMinimizedAttribute) == true
        }
    }

    private static func frame(_ window: Window) -> CGRect? {
        if case let .frame(frame) = ActuationAX.currentFrame(of: window.ax) { return frame }
        return nil
    }

    private static func place(_ window: Window, _ frame: CGRect) {
        var origin = frame.origin, size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return }
        // The size twice: a window can't grow past the edge of the screen before it has moved, nor move there before it has shrunk.
        set(window, kAXSizeAttribute, extent)
        set(window, kAXPositionAttribute, position)
        set(window, kAXSizeAttribute, extent)
    }

    private static func set(_ window: Window, _ attribute: String, _ value: CFTypeRef) {
        AXUIElementSetMessagingTimeout(window.ax, queryTimeout)
        AXUIElementSetAttributeValue(window.ax, attribute as CFString, value)
    }

    private static func bool(_ window: Window, _ attribute: String) -> Bool? { value(window.ax, attribute) as? Bool }

    private static func element(_ parent: Window, _ attribute: String) -> AXUIElement? {
        guard let found = value(parent.ax, attribute), CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        return (found as! AXUIElement)
    }

    nonisolated private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, queryTimeout)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }
}

import AppKit
import ApplicationServices
import BlinkyCore

/// What is open already: an app's windows, and the tabs and pages in a browser's. Read through Accessibility, which
/// Blinky has anyway, off the main thread and for a short time only: an app that doesn't answer counts as "nothing found".
enum OpenWindows {
    /// The longest one look at an app may take.
    private static let budget: TimeInterval = 0.6
    private static let maxElements = 1500
    private static let queryTimeout: Float = 0.25
    /// How long a tab has to show its address after it came forward. One that has been asleep loads first.
    private static let pageTimeout: Duration = .milliseconds(900)
    /// How long to wait for an address from a browser that gives none.
    private static let titleTimeout: Duration = .milliseconds(250)
    private static let poll: Duration = .milliseconds(60)
    /// Tabs tried before giving up: each one the user sees.
    private static let maxTries = 3

    fileprivate struct Element: @unchecked Sendable { let ax: AXUIElement }

    // MARK: Windows

    /// An app's windows on this desktop. Full-screen windows and those on other desktops aren't listed.
    struct Windows: Sendable {
        var open = 0
        var minimized = 0
        fileprivate var firstMinimized: Element?
    }

    static func windows(of pid: pid_t) async -> Windows {
        await Task.detached(priority: .userInitiated) {
            var found = Windows()
            for window in windowElements(pid) {
                if bool(window, kAXMinimizedAttribute) == true {
                    found.minimized += 1
                    if found.firstMinimized == nil { found.firstMinimized = Element(ax: window) }
                } else {
                    found.open += 1
                }
            }
            return found
        }.value
    }

    /// Takes a minimized window out of the Dock.
    static func restore(_ windows: Windows) async {
        guard let window = windows.firstMinimized else { return }
        await Task.detached(priority: .userInitiated) { show(window.ax) }.value
    }

    /// Whether the app has a window somewhere else: on another desktop or in full screen. Apps also keep
    /// windows that nobody sees, so "true" only means it is worth waiting for one.
    static func mayHaveWindowsElsewhere(_ pid: pid_t) -> Bool {
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid, window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 0) > 0, window[kCGWindowIsOnscreen as String] as? Bool != true,
                  let bounds = window[kCGWindowBounds as String] as? [String: Double] else { return false }
            return (bounds["Width"] ?? 0) >= 300 && (bounds["Height"] ?? 0) >= 200
        }
    }

    /// Brings the app forward without telling it to open anything, which some answer with another window.
    static func bringForward(_ pid: pid_t) async {
        await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, queryTimeout)
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }.value
    }

    // MARK: Tabs

    private struct Tab: Sendable {
        var element: Element
        var title: String
        var isSelected: Bool
        /// Only known when asked for.
        var isAudible = false
    }

    private struct BrowserWindow: Sendable {
        var element: Element
        var title = ""
        var tabs: [Tab] = []
        /// The addresses of the pages it shows (more than one in a split view).
        var pages: [URL] = []
    }

    enum Found: Sendable {
        /// The page is in front in its window now.
        case page
        /// The site's tab is in front, with another page of it.
        case site
    }

    /// Brings the tab that shows `url` forward in its window, or for a search the tab with that site. nil when there is none.
    /// The browser itself isn't activated.
    static func showTab(with url: URL, in pid: pid_t) async -> Found? {
        let windows = await browserWindows(pid)
        // Pages in view first: they need no guess.
        if let window = windows.first(where: { $0.pages.contains { OpenPages.shows($0, asked: url) } }) {
            await Task.detached(priority: .userInitiated) { show(window.element.ax) }.value
            return .page
        }
        // No address, but the title of the tab in front names the site.
        if OpenPages.isHome(url), let window = windows.first(where: { window in
            window.pages.isEmpty && OpenPages.candidates(for: url, titles: window.tabs.map(\.title)).contains { window.tabs[$0].isSelected }
        }) {
            await Task.detached(priority: .userInitiated) { show(window.element.ax) }.value
            return .page
        }
        let takesSite = OpenPages.isSearch(url)
        if takesSite, let window = windows.first(where: { $0.pages.contains { OpenPages.isSameSite($0, url) } }) {
            await Task.detached(priority: .userInitiated) { show(window.element.ax) }.value
            return .site
        }
        // A title tells the site but not which page of it.
        guard takesSite || OpenPages.isHome(url) else { return nil }
        var tries = 0
        for window in windows {
            let selected = window.tabs.first(where: \.isSelected)
            for index in OpenPages.candidates(for: url, titles: window.tabs.map(\.title)) {
                let isInView = window.tabs[index].isSelected
                if isInView, takesSite, window.pages.isEmpty {
                    await Task.detached(priority: .userInitiated) { show(window.element.ax) }.value
                    return .site
                }
                if isInView { continue }
                guard tries < maxTries, !Task.isCancelled else { return nil }
                tries += 1
                // Not by what the press reports: Dia switches and still answers with an error.
                _ = await ActuationAX.press(window.tabs[index].element.ax)
                if await comesUp(url, tab: window.tabs[index], in: window) {
                    await Task.detached(priority: .userInitiated) { show(window.element.ax) }.value
                    return takesSite ? .site : .page
                }
                if let selected { _ = await ActuationAX.press(selected.element.ax) } // Another site: leave things as they were.
            }
        }
        return nil
    }

    /// Whether `tab` is in front now with a page of `url`'s site. Browsers don't always give the page's address: then
    /// the tab's title, which named the site, has to do.
    private static func comesUp(_ url: URL, tab: Tab, in window: BrowserWindow) async -> Bool {
        let began = ContinuousClock.now
        var pages: [URL] = []
        var isSelected = false
        while true {
            try? await Task.sleep(for: poll)
            (pages, isSelected) = await Task.detached(priority: .userInitiated) {
                (read(window.element.ax).pages, (value(tab.element.ax, kAXValueAttribute) as? NSNumber)?.boolValue ?? false)
            }.value
            if pages.contains(where: { OpenPages.isSameSite($0, url) }) { return true }
            let waited = began.duration(to: .now)
            if Task.isCancelled || waited >= pageTimeout || (isSelected && pages.isEmpty && waited >= titleTimeout) { break }
        }
        return isSelected && pages.allSatisfy { !["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }

    struct FrontPage: Sendable {
        /// It shows the site of the page that was asked for, or that page itself.
        var isSite = false
        var isPage = false
        /// Its tab has nothing in it yet.
        var isEmpty = false
    }

    /// What the front window of a browser shows, compared with `url`.
    static func frontPage(of pid: pid_t, asked url: URL) async -> FrontPage {
        await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, queryTimeout)
            guard let window = element(app, kAXFocusedWindowAttribute) else { return FrontPage() }
            var found = read(window)
            let title = found.tabs.first(where: \.isSelected)?.title ?? found.title
            if found.pages.isEmpty, !OpenPages.isHome(url), !OpenPages.isEmptyTab(title: title, pages: []) {
                // Chromium shows the page, and with it the address, only on request (as for `PerceptionAXReader`).
                AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                for _ in 0..<5 where found.pages.isEmpty {
                    usleep(60_000)
                    found = read(window)
                }
            }
            var front = FrontPage(isEmpty: OpenPages.isEmptyTab(title: title, pages: found.pages))
            if found.pages.isEmpty { // No address: the title tells the site.
                front.isSite = !OpenPages.candidates(for: url, titles: [title]).isEmpty
                front.isPage = front.isSite && OpenPages.isHome(url)
            } else {
                front.isSite = found.pages.contains { OpenPages.isSameSite($0, url) }
                front.isPage = found.pages.contains { OpenPages.shows($0, asked: url) }
            }
            return front
        }.value
    }

    /// Whether the tab in front has nothing in it: a page that was sent there hasn't come.
    static func isFrontTabEmpty(of pid: pid_t) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, queryTimeout)
            guard let window = element(app, kAXFocusedWindowAttribute) else { return false }
            let found = read(window)
            return OpenPages.isEmptyTab(title: found.tabs.first(where: \.isSelected)?.title ?? found.title, pages: found.pages)
        }.value
    }

    /// Counts only, for `--open-check`.
    static func summary(of pid: pid_t) async -> String {
        let began = ContinuousClock.now
        let windows = await browserWindows(pid)
        let time = Int(began.duration(to: .now) / .milliseconds(1))
        return "trusted \(AXIsProcessTrusted()), windows \(windows.count), tabs \(windows.map(\.tabs.count)), pages \(windows.map(\.pages.count)), \(time) ms"
    }

    /// Whether the sound of a browser is music or a film. nil when it shows no window here to tell by.
    static func playsEntertainment(_ pid: pid_t, marksTabs: Bool) -> Bool? {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        let windows = windowElements(pid).map { read($0, until: deadline, withSound: true) }
        guard windows.contains(where: { !$0.tabs.isEmpty || !$0.pages.isEmpty }) else { return nil }
        let tabs = windows.flatMap(\.tabs).map { Entertainment.Tab(title: $0.title, isSelected: $0.isSelected, isAudible: $0.isAudible) }
        return Entertainment.plays(tabs: tabs, pages: windows.flatMap(\.pages), marks: marksTabs)
    }

    /// Chrome says it in the tab's name, Safari has a button to mute the tab, and Dia and Arc one without a name in
    /// front of the title.
    private static func makesSound(_ tab: AXUIElement, title: String) -> Bool {
        if title.lowercased().contains("audio playing") { return true }
        var last = ""
        for child in value(tab, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            let role = string(child, kAXRoleAttribute) ?? ""
            if role == kAXButtonRole {
                let name = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { string(child, $0) }.joined(separator: " ").lowercased()
                if name.contains("mute") || name.contains("audio") { return !name.contains("unmute") }
                last = name.trimmingCharacters(in: .whitespaces).isEmpty ? "unnamed" : ""
            } else if role == kAXStaticTextRole {
                return last == "unnamed"
            }
        }
        return false
    }

    private static func browserWindows(_ pid: pid_t) async -> [BrowserWindow] {
        await Task.detached(priority: .userInitiated) {
            let deadline = ProcessInfo.processInfo.systemUptime + budget
            return windowElements(pid).map { read($0, until: deadline) }
        }.value
    }

    // MARK: Reading

    private static func windowElements(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, queryTimeout)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return windows.filter { // The Finder lists the desktop as well, and panels aren't windows to go back to.
            string($0, kAXRoleAttribute) == kAXWindowRole && ([kAXStandardWindowSubrole, "AXFullScreenWindow"].contains(string($0, kAXSubroleAttribute))
                || bool($0, kAXMinimizedAttribute) == true) // In the Dock a window calls itself a dialog.
        }
    }

    /// The tabs and pages of one window. The pages' own content isn't entered.
    private static func read(_ window: AXUIElement, until deadline: TimeInterval = ProcessInfo.processInfo.systemUptime + budget,
                             withSound: Bool = false) -> BrowserWindow {
        var found = BrowserWindow(element: Element(ax: window), title: string(window, kAXTitleAttribute) ?? "")
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXChildrenAttribute] as CFArray
        var queue = [window]
        var next = 0
        while next < queue.count, next < maxElements, ProcessInfo.processInfo.systemUptime < deadline {
            let element = queue[next]
            next += 1
            AXUIElementSetMessagingTimeout(element, queryTimeout)
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, names, AXCopyMultipleAttributeOptions(), &values) == .success,
                  let list = values as? [AnyObject], list.count == 3 else { continue }
            let role = list[0] as? String ?? ""
            if role == "AXWebArea" {
                if let page = value(element, kAXURLAttribute) as? URL { found.pages.append(page) }
                continue
            }
            if list[1] as? String == "AXTabButton" {
                let title = [string(element, kAXTitleAttribute), string(element, kAXDescriptionAttribute)].compactMap { $0 }.first { !$0.isEmpty }
                let isSelected = (value(element, kAXValueAttribute) as? NSNumber)?.boolValue ?? false
                found.tabs.append(Tab(element: Element(ax: element), title: title ?? "", isSelected: isSelected,
                                      isAudible: withSound && makesSound(element, title: title ?? "")))
                continue
            }
            if let children = list[2] as? [AXUIElement] { queue += children }
        }
        return found
    }

    /// Puts the window in front of the app's others.
    private static func show(_ window: AXUIElement) {
        if bool(window, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? { value(element, attribute) as? String }
    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? { value(element, attribute) as? Bool }

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let found = value(parent, attribute), CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        return (found as! AXUIElement)
    }
}

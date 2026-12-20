import AppKit

/// The menu bar item: talk, type, stop the task, start over, settings, setup, quit.
@MainActor
final class StatusItemController {
    private let statusItem: NSStatusItem
    private let talkItem: StatusMenuItem
    private let typeItem: StatusMenuItem
    private let stopItem: StatusMenuItem
    private var isBusy = false

    init(talkShortcut: String,
         typeShortcut: String,
         onTalk: @escaping () -> Void,
         onType: @escaping () -> Void,
         onStopTask: @escaping () -> Void,
         onNewConversation: @escaping () -> Void,
         onSettings: @escaping () -> Void,
         onSetup: @escaping () -> Void,
         onQuit: @escaping () -> Void) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        talkItem = StatusMenuItem(title: "Talk to Blinky", handler: onTalk)
        typeItem = StatusMenuItem(title: "Type to Blinky…", handler: onType)
        stopItem = StatusMenuItem(title: "Stop Task", handler: onStopTask)
        stopItem.isEnabled = false
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(talkItem)
        menu.addItem(typeItem)
        menu.addItem(.separator())
        menu.addItem(stopItem)
        menu.addItem(StatusMenuItem(title: "New Conversation", handler: onNewConversation))
        menu.addItem(.separator())
        menu.addItem(StatusMenuItem(title: "Settings…", keyEquivalent: ",", handler: onSettings))
        menu.addItem(StatusMenuItem(title: "Setup & Permissions…", handler: onSetup))
        menu.addItem(.separator())
        menu.addItem(StatusMenuItem(title: "Quit Blinky", keyEquivalent: "q", handler: onQuit))
        statusItem.menu = menu

        updateShortcuts(talk: talkShortcut, type: typeShortcut)
        applySymbol()
    }

    /// While a task runs he is thinking in the icon, and Stop Task is enabled.
    func setBusy(_ busy: Bool) {
        guard busy != isBusy else { return }
        isBusy = busy
        stopItem.isEnabled = busy
        applySymbol()
    }

    private func applySymbol() {
        guard let button = statusItem.button else { return }
        let image = StatusIcon.image(isBusy: isBusy)
        image.accessibilityDescription = isBusy ? "Blinky is working" : "Blinky"
        button.image = image
        button.toolTip = isBusy ? "Blinky is working" : "Blinky"
    }

    /// Shows the current global shortcuts next to "Talk to Blinky" and "Type to Blinky…".
    func updateShortcuts(talk: String, type: String) {
        talkItem.show(shortcut: talk)
        typeItem.show(shortcut: type)
    }
}

/// A menu item that runs a closure (the menu bar and Blinky's own menu).
final class StatusMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    /// Writes a global shortcut at the right, the way menus do. Empty: none.
    func show(shortcut: String) {
        guard !shortcut.isEmpty else {
            attributedTitle = nil
            return
        }
        let font = NSFont.menuFont(ofSize: 0)
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: 200)]
        let text = NSMutableAttributedString(string: title, attributes: [.font: font, .paragraphStyle: paragraph])
        text.append(NSAttributedString(string: "\t\(shortcut)", attributes: [
            .font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph,
        ]))
        attributedTitle = text
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        handler()
    }
}

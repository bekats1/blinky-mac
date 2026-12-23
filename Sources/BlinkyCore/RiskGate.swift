import CoreGraphics
import Foundation

/// A safety net that doesn't depend on the model: the prompt asks for `confirm` right before
/// anything outward-facing or destructive, and when that line is missing the agent loop asks the
/// user itself. Covers clicking a Send / Delete / Buy-style button or a button that accepts a warning
/// dialog, ⌘Return (send or submit in most apps), ⇧⌘D in Mail, and Return or a `\n` in a messaging
/// app, where Return sends, or in a terminal, where it runs the command. Right before a Return or Space, the executor checks again what it would
/// press live, and before Delete whether it would remove more than text (`LiveKeyCheck`).
///
/// Labels are matched in English only; this backs up the model's own `confirm`, it doesn't replace it.
///
/// A model-written `confirm` right before the risky command waives the gate's own question only when
/// it names the same step (see `covers`): otherwise an injected `confirm "Open settings?"` followed by
/// a click on "Delete account" would get the harmless text approved and the deletion run unasked.
enum RiskGate {

    /// A question for the user, and the words a model-written `confirm` must contain to stand in for it.
    struct RiskQuestion: Equatable {
        var text: String
        /// Every one of these words must appear in the confirm. Empty: no confirm can stand in for it.
        var waiverWords: Set<String>
    }

    /// The question to ask before `action`, or nil when it needs no approval.
    static func question(for action: Action, screen: ScreenObservation?, openedApp: String?) -> String? {
        riskQuestion(for: action, screen: screen, openedApp: openedApp)?.text
    }

    /// The question to ask before `action`, with what a model-written `confirm` must say to cover it.
    /// - Parameters:
    ///   - screen: The observation the model is acting on (element ids refer to it).
    ///   - openedApp: The target of an `open` earlier in the same batch: later keys and typing
    ///     probably go to that app rather than the one on `screen`.
    static func riskQuestion(for action: Action, screen: ScreenObservation?, openedApp: String?) -> RiskQuestion? {
        let appName = openedApp ?? screen?.appName ?? "the app"
        switch action {
        case let .click(target, button, _, _):
            guard button == .left, let screen, let element = element(at: target, in: screen) else { return nil }
            if let label = riskyLabel(element) {
                return RiskQuestion(text: "Click “\(label)” in \(screen.appName)?", waiverWords: waiverWords(label))
            }
            if let warning = confirmsWarning(element, in: screen) {
                let source = element.dialog == nil ? "screen" : "dialog"
                return RiskQuestion(text: "Click “\(ObservationFormatter.clean(element.label, max: 40))” in \(screen.appName)? The \(source) says “\(warning)”.",
                                    waiverWords: [])
            }
            return nil

        case let .drag(from, to):
            guard let screen, let element = element(at: to, in: screen, roles: nil), isTrash(element.label) else {
                // Let go on the button it began on, a drag is a click.
                return riskQuestion(for: .click(from, button: .left, count: 1, modifiers: []), screen: screen, openedApp: openedApp)
            }
            return RiskQuestion(text: "Drag to “\(ObservationFormatter.clean(element.label, max: 40))” in \(screen.appName)? It deletes what you drop.",
                                waiverWords: [])

        case let .set(target, text):
            // `set` clicks its target to focus it, and a position can be on a button.
            return riskQuestion(for: .click(target, button: .left, count: 1, modifiers: []), screen: screen, openedApp: openedApp)
                ?? riskQuestion(for: .type(text), screen: screen, openedApp: openedApp)

        case let .type(text):
            if let command = dangerousShellText(text) {
                // One question for the text and its Return, when it can show all that will run.
                if text.contains(where: \.isNewline), text.trimmingCharacters(in: .whitespacesAndNewlines) == command, command.count <= 160,
                   isTerminal(screen: screen, openedApp: openedApp) {
                    return RiskQuestion(text: "Type “\(command.truncatedForDisplay(160))” in \(appName)? Return runs the command. It can change or delete files.",
                                        waiverWords: [])
                }
                return RiskQuestion(text: "Type “\(command.truncatedForDisplay(40))” in \(appName)? It can change or delete files.",
                                    waiverWords: [])
            }
            guard text.contains(where: \.isNewline) else { return nil }
            if isTerminal(screen: screen, openedApp: openedApp) {
                return RiskQuestion(text: "Type “\(text.truncatedForDisplay(160))” in \(appName)? Return runs the command.", waiverWords: [])
            }
            guard isMessagingApp(screen: screen, openedApp: openedApp) else { return nil }
            return RiskQuestion(text: "Type “\(text.truncatedForDisplay(40))” in \(appName)? Return sends the message.",
                                waiverWords: ["send"])

        case let .key(combos):
            // Return or Space on a focused Send / Delete button presses it. This judges the screen the model
            // saw; the executor checks the live focus and the default button again right before the key.
            if let screen, openedApp == nil, combos.contains(where: { LiveKeyCheck.isGuarded($0) }),
               let focused = screen.elements.first(where: \.focused) {
                if let label = riskyLabel(focused) {
                    return RiskQuestion(text: "Press “\(label)” in \(screen.appName)? It's the focused button.",
                                        waiverWords: waiverWords(label))
                }
                if focused.dialog != nil, let warning = confirmsWarning(focused, in: nil) {
                    return RiskQuestion(text: "Press “\(ObservationFormatter.clean(focused.label, max: 40))” in \(screen.appName)? The dialog says “\(warning)”.",
                                        waiverWords: [])
                }
            }
            if isTerminal(screen: screen, openedApp: openedApp), combos.contains(where: runsLine) {
                return RiskQuestion(text: "Press Return in \(appName)? It runs the command.", waiverWords: [])
            }
            for combo in combos where combo.key == "return" || combo.key == "keypadenter" {
                let modifiers = combo.checkedModifiers
                if modifiers.contains(.command) || modifiers.contains(.control) {
                    let shortcut = KeyCombo(modifiers: combo.modifiers, key: "Return").displayName
                    return RiskQuestion(text: "Press \(shortcut) in \(appName)? It usually sends or submits.", waiverWords: ["send"])
                }
                if modifiers.isDisjoint(with: [.shift, .option]), isMessagingApp(screen: screen, openedApp: openedApp) {
                    return RiskQuestion(text: "Press Return in \(appName)? It sends the message.", waiverWords: ["send"])
                }
            }
            let inMail = openedApp.map { normalizedAppName($0) == "mail" } ?? (screen?.bundleID == "com.apple.mail")
            if inMail, combos.contains(where: { $0.key == "d" && $0.checkedModifiers == [.command, .shift] }) {
                return RiskQuestion(text: "Send the message (⇧⌘D)?", waiverWords: ["send"])
            }
            return nil

        default:
            return nil
        }
    }

    // MARK: Model-written confirms

    /// Small words a confirm may leave out ("Delete account" is covered by "Delete my account?").
    private static let waiverStopwords: Set<String> = ["to", "the", "a", "an", "your", "my", "now", "this", "it"]

    /// The words of a risky label a confirm must repeat: all of them but the stopwords. Hints that web
    /// apps put in a button's accessible name are left out: a parenthesized or bracketed part and anything
    /// from a modifier glyph on ("Send (⌘Enter)" needs only "send").
    static func waiverWords(_ label: String) -> Set<String> {
        var core = String(String.UnicodeScalarView(label.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        core = core.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        if let glyph = core.firstIndex(where: { "⌘⌥⇧⌃".contains($0) }) { core = String(core[..<glyph]) }
        let needed = Set(words(core)).subtracting(waiverStopwords)
        return needed.isEmpty ? Set(words(label)).subtracting(waiverStopwords) : needed
    }

    /// Whether a model-written `confirm` names the same step as the gate's question, so asking again
    /// would be redundant. A wrong "no" costs one extra prompt; a wrong "yes" skips a safety question,
    /// so this matches the target's own words rather than synonyms ("Remove this notification?" does
    /// not cover "Delete account", and "Delete the draft?" doesn't either).
    static func covers(_ confirmText: String, _ question: RiskQuestion) -> Bool {
        !question.waiverWords.isEmpty && named(in: confirmText).isSuperset(of: question.waiverWords)
    }

    /// The words of a question, with "send" and "delete" for what Georgian calls them.
    private static func named(in confirmText: String) -> Set<String> {
        var named = Set(words(confirmText))
        // The gate's own words: "It sends the message."
        if named.contains("sends") { named.insert("send") }
        // Blinky asks in Georgian when he is spoken to in it: every form of "to send" has this stem
        // (გავაგზავნო, გავუგზავნო, გაგზავნა), and so does the noun "parcel" (გზავნილი), which isn't one.
        if named.contains(where: { $0.contains("გზავნ") && !$0.hasPrefix("გზავნილ") }) { named.insert("send") }
        // So do all forms of "to delete" (წავშალო, წაიშალოს, წაშლა).
        if named.contains(where: { word in ["წაშალ", "წაშლ", "წავშალ", "წავშლ", "წაიშალ", "წაიშლ"].contains(where: word.hasPrefix) }) { named.insert("delete") }
        return named
    }

    /// Whether clicking `element` only answers the "Are you sure?" of an app about the deletion the user approved right
    /// before (`approved`): asking again would be the same question twice. It is not the same when the dialog names a
    /// thing, a number or a reach ("all") that the approved question didn't, nor for an account.
    /// shortcut: a name without quotation marks isn't noticed; compare all words if an app turns out to write it so.
    static func repeatsDeletion(_ element: UIElementInfo, approved: String) -> Bool {
        guard let dialog = element.dialog, riskyLabel(element) != nil || confirmsWarning(element, in: nil) != nil else { return false }
        let deletions: Set<String> = ["delete", "erase", "remove", "empty"]
        let said = named(in: approved), asked = Set(words(element.label + " " + dialog))
        guard !said.isDisjoint(with: deletions), !asked.isDisjoint(with: deletions.union(["deleted", "erased", "removed"])) else { return false }
        let further: Set<String> = ["all", "every", "everything", "everyone", "send", "sent", "pay", "purchase", "buy", "replace", "uninstall"]
        guard asked.intersection(further).isSubset(of: said), !asked.contains("account") else { return false }
        let lowered = approved.lowercased()
        // What stands in quotation marks, and numbers other than one.
        var rest = Substring(dialog), things: [String] = []
        while let match = rest.range(of: #"“[^”]+”|‘[^’]+’|"[^"]+"|«[^»]+»|\d+"#, options: .regularExpression) {
            things.append(rest[match].trimmingCharacters(in: CharacterSet(charactersIn: "“”‘’\"«»")).lowercased())
            rest = rest[match.upperBound...]
        }
        return things.allSatisfy { $0 == "1" || lowered.contains($0) }
    }

    // MARK: Buttons

    /// Roles that commit something when clicked. Text fields are left out on purpose: a chat
    /// field's placeholder ("Send a message") is not a send button.
    static let committingRoles: Set<String> = ["AXButton", "AXMenuItem", "AXMenuButton", "AXLink"]

    /// Label beginnings (whole words) of buttons that send, publish, pay or delete.
    private static let riskyPhrases: [[String]] = [
        ["send"], ["post"], ["publish"], ["submit"], ["reply"], ["tweet"],
        ["buy"], ["purchase"], ["pay"], ["place", "order"], ["place", "your", "order"], ["order", "now"],
        ["checkout"], ["check", "out"], ["proceed", "to", "checkout"], ["transfer"],
        ["delete"], ["remove"], ["erase"], ["discard"], ["empty", "trash"], ["empty", "bin"],
        ["move", "to", "trash"], ["move", "to", "bin"], ["uninstall"], ["sign", "out"], ["log", "out"],
    ]

    /// The element a click lands on: by id, or the smallest element of `roles` (any role for nil) under a point.
    static func element(at target: Target, in screen: ScreenObservation,
                        roles: Set<String>? = committingRoles) -> UIElementInfo? {
        switch target {
        case let .element(id):
            return screen.elements.first { $0.id == id }
        case let .point(canvasPoint):
            let point = screen.canvas.toScreen(canvasPoint)
            return screen.elements
                .filter { (roles?.contains($0.role) ?? true) && $0.frame.contains(point) }
                .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        }
    }

    /// The words of a label, lowercased, with invisible characters removed ("Se\u{200B}nd" is "send").
    static func words(_ label: String) -> [String] {
        let visible = String(String.UnicodeScalarView(label.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        return visible.lowercased().split { !$0.isLetter }.map(String.init)
    }

    /// The element's label (cleaned for display) when clicking it looks outward-facing or destructive.
    static func riskyLabel(_ element: UIElementInfo) -> String? {
        guard committingRoles.contains(element.role), !element.isTextInput else { return nil }
        let words = words(element.label)
        // Short labels only: a long link text that merely mentions "delete" is not a Delete button.
        guard !words.isEmpty, words.count <= 4, riskyPhrases.contains(where: { words.starts(with: $0) }) else { return nil }
        return ObservationFormatter.clean(element.label, max: 40)
    }

    // MARK: Confirmation dialogs

    /// Generic confirm buttons: harmless alone, risky when they answer a warning.
    private static let confirmLabels: Set<String> = ["ok", "yes", "continue", "confirm", "proceed", "agree", "allow", "i understand"]

    /// Phrases of a warning that a confirm button would accept.
    private static let warningPhrases = [
        "delete", "erase", "permanently", "cannot be undone", "can't be undone", "can not be undone",
        "remove", "discard", "overwrite", "replace the existing", "replace it", "will be lost", "send", "purchase", "pay",
        "empty the trash", "uninstall", "factory reset", "sign out", "log out",
    ]

    /// Words that start a confirm button in a dialog ("Yes, delete it", "OK, got it").
    private static let confirmWords: Set<String> = ["yes", "ok", "continue", "confirm", "proceed"]

    /// Verbs that make a short dialog button destructive or outward-facing wherever they are in its
    /// label ("Delete anyway", "Replace", "Yes, empty it").
    private static let committingVerbs: Set<String> = [
        "delete", "erase", "remove", "discard", "replace", "overwrite", "empty", "uninstall", "send", "pay", "purchase",
    ]

    /// Label beginnings of buttons that back out of a dialog. "Don't Save" is in here because it doesn't
    /// match the verbs above anyway; it is not judged safe, only not asked about (as before).
    private static let backOutPhrases: [[String]] = [
        ["cancel"], ["no"], ["not", "now"], ["close"], ["back"], ["go", "back"], ["dismiss"], ["keep"],
        ["don", "t"], ["do", "not"],
    ]

    /// Whether a button with this label in a warning dialog accepts the warning: a generic confirm label,
    /// a label starting with a confirm word, or a short label with a destructive or outward verb. "Save",
    /// "Stop", "Skip" or "Show Details" don't; "Cancel", "Keep Both" or "Don't Delete" back out.
    static func acceptsDialogWarning(_ label: String) -> Bool {
        let words = words(label)
        guard !words.isEmpty, !backOutPhrases.contains(where: { words.starts(with: $0) }) else { return false }
        if confirmLabels.contains(words.joined(separator: " ")) { return true }
        if confirmWords.contains(words[0]) { return true }
        return words.count <= 5 && words.contains(where: committingVerbs.contains)
    }

    /// `text` (cleaned and shortened for a question) when it warns of deleting, sending or paying.
    static func warning(in text: String) -> String? {
        let cleaned = ObservationFormatter.clean(text, max: 200)
        let lowered = cleaned.lowercased()
        let warns = warningPhrases.contains { phrase in
            lowered.range(of: "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b", options: .regularExpression) != nil
        }
        return warns ? cleaned.truncatedForDisplay(60) : nil
    }

    /// The warning a click on `element` would accept, or nil.
    ///
    /// When perception gave the element its dialog's text, only that text counts, and any button that
    /// accepts it (`acceptsDialogWarning`) asks: "Yes, delete it" in "Delete 3 items? This cannot be
    /// undone." asks, while OK in "Software Update is available" doesn't, whatever else is on screen.
    /// Without dialog text, only a generic confirm button ("OK", "Yes") asks, and when any visible text or
    /// the window title warns (it may be elsewhere on the screen: asking once too often is cheaper than
    /// confirming a deletion unasked).
    static func confirmsWarning(_ element: UIElementInfo, in screen: ScreenObservation?) -> String? {
        guard committingRoles.contains(element.role), !element.isTextInput else { return nil }
        if let dialog = element.dialog {
            return acceptsDialogWarning(element.label) ? warning(in: dialog) : nil
        }
        guard let screen, confirmLabels.contains(words(element.label).joined(separator: " ")) else { return nil }
        let texts = screen.elements.filter { $0.role == "AXStaticText" || $0.role == "AXHeading" }
            .map { [$0.label, $0.value ?? ""].joined(separator: " ") }
            + [screen.windowTitle ?? ""]
        for text in texts {
            if let warning = warning(in: text) { return warning }
        }
        return nil
    }

    // MARK: Trash

    static func isTrash(_ label: String) -> Bool {
        let w = words(label)
        return w.contains("trash") || w.contains("bin") || w.contains("delete")
    }

    // MARK: Shell commands

    /// Typed text that runs a command able to change or delete files: `sudo`, `rm -r`/`-f`, piping a download
    /// into a shell, disk erasing, `chmod -R`, … Returns the matching command.
    static func dangerousShellText(_ text: String) -> String? {
        let patterns = [
            #"(^|[\s;&|(])sudo\s"#, #"(^|[\s;&|(])rm\s+-[a-zA-Z]*[rf]"#, #"(curl|wget)[^\n|]*\|\s*(sudo\s+)?(ba|z)?sh\b"#,
            #"(^|[\s;&|(])mkfs"#, #"diskutil\s+(erase|partition|zero)"#, #"(^|[\s;&|(])dd\s+if="#,
            #"chmod\s+-R\s"#, #"chown\s+-R\s"#, #":\(\)\s*\{"#, #"git\s+push\s+(-f|--force)"#,
            // Settings of apps, Blinky's own included: he has `setting` for those he may change.
            #"(^|[\s;&|(])defaults\s+(-\S+\s+)*(write|delete|import)\s"#,
        ]
        for pattern in patterns {
            if let match = text.range(of: pattern, options: .regularExpression) {
                // The match may begin with the whitespace before the command.
                let start = text[match].firstIndex { !$0.isWhitespace } ?? match.lowerBound
                let range = start..<match.upperBound
                let lineStart = text[..<range.lowerBound].lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
                let lineEnd = text[range.lowerBound...].firstIndex(where: \.isNewline) ?? text.endIndex
                return String(text[lineStart..<lineEnd]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    // MARK: Messaging apps (Return sends)

    private static let messagingBundleIDs: Set<String> = [
        "com.apple.MobileSMS", "com.apple.iChat", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
        "com.microsoft.teams", "com.microsoft.teams2", "org.whispersystems.signal-desktop",
        "com.facebook.archon.developerID", "jp.naver.line.mac", "com.tencent.xinWeChat", "com.skype.skype",
    ]

    private static let messagingAppNames: Set<String> = [
        "messages", "slack", "discord", "whatsapp", "telegram", "microsoft teams", "teams", "signal",
        "messenger", "line", "wechat", "skype",
    ]

    static func isMessagingApp(bundleID: String?) -> Bool { bundleID.map(messagingBundleIDs.contains) ?? false }

    static func isMessagingApp(screen: ScreenObservation?, openedApp: String?) -> Bool {
        if let openedApp { return messagingAppNames.contains(normalizedAppName(openedApp)) }
        guard let screen else { return false }
        return isMessagingApp(bundleID: screen.bundleID)
            || messagingAppNames.contains(normalizedAppName(screen.appName))
    }

    // MARK: Terminals (Return runs what is typed)

    private static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
    ]

    private static let terminalAppNames: Set<String> = [
        "terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm",
    ]

    static func isTerminal(bundleID: String?) -> Bool { bundleID.map(terminalBundleIDs.contains) ?? false }

    static func isTerminal(screen: ScreenObservation?, openedApp: String?) -> Bool {
        if let openedApp { return terminalAppNames.contains(normalizedAppName(openedApp)) }
        return isTerminal(bundleID: screen?.bundleID)
    }

    /// Return with any modifiers, and ⌃M and ⌃J, which send a terminal the same character.
    static func runsLine(_ combo: KeyCombo) -> Bool {
        ["return", "keypadenter"].contains(combo.key) || (combo.modifiers.contains(.control) && ["m", "j"].contains(combo.key))
    }

    private static func normalizedAppName(_ name: String) -> String {
        var n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n.hasSuffix(".app") { n.removeLast(4) }
        return n
    }
}

/// Checks the executor runs on an element right before acting on it.
public enum ElementCheck {
    /// Whether an element's label changed in a way that matters for safety between the observation the model
    /// acted on and now: one of the labels is a Send / Delete-style one and the other isn't, or they start with
    /// different words ("Cancel" became "Delete", "Save" became "Send"). Cosmetic changes ("Send" vs
    /// "Send message") and changes between harmless labels don't count.
    public static func labelChangeMatters(role: String, old: String, new: String) -> Bool {
        let oldWords = RiskGate.words(old)
        let newWords = RiskGate.words(new)
        guard !oldWords.isEmpty, !newWords.isEmpty, oldWords != newWords else { return false }
        let oldRisky = RiskGate.riskyLabel(UIElementInfo(id: 0, role: role, label: old, frame: .zero)) != nil
        let newRisky = RiskGate.riskyLabel(UIElementInfo(id: 0, role: role, label: new, frame: .zero)) != nil
        if oldRisky != newRisky { return true }
        return oldRisky && newRisky && oldWords.first != newWords.first
    }
}

extension ElementCheck {
    /// Roles where a disabled control does nothing when clicked or typed into.
    public static let enabledStateRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXTextArea",
        "AXComboBox", "AXMenuItem",
    ]

    /// The refusal for clicking or setting `#id` when its live state says it is disabled, or nil. Only for
    /// button-like and field roles; an unknown or unreadable state (`enabled` nil) never refuses.
    public static func disabledRefusal(role: String?, enabled: Bool?, id: Int, label: String) -> String? {
        guard enabled == false, let role, enabledStateRoles.contains(role) else { return nil }
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = name.isEmpty ? "#\(id)" : "#\(id) “\(name.truncatedForDisplay(30))”"
        return "\(shown) is disabled (greyed out), so it would do nothing; do what enables it first (fill in a required field, select something) or look again"
    }

    /// How long a control that reads disabled gets to turn enabled before the refusal. A button that a
    /// field typed into a moment ago enables (web forms validate on input) can lag a frame or two behind.
    /// Only the disabled path pays it; an enabled control is acted on at once.
    public static let enabledWait: Duration = .milliseconds(300)
    public static let enabledPoll: Duration = .milliseconds(30)

    /// Runs `attempt` until it returns a value (the control is usable) or `timeout` passes; nil when the
    /// control still read disabled at the end. `attempt` returns nil for "disabled", and is always tried
    /// at least once. A cancelled task stops polling at once.
    public static func untilEnabled<T>(timeout: Duration = enabledWait, poll: Duration = enabledPoll,
                                       _ attempt: () async throws -> T?) async throws -> T? {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            if let value = try await attempt() { return value }
            guard clock.now < deadline, !Task.isCancelled else { return nil }
            try await Task.sleep(for: max(.zero, min(poll, deadline - clock.now)))
        }
    }
}

/// The executor's check right before Return or Space, against the live keyboard focus and the default
/// button of the window or sheet the keys go to. The risk gate judged the screen the model saw when the
/// batch was sent, which misses a sheet that an earlier command of the same batch opened (`click #7`
/// then `key return` presses the sheet's default "Delete").
///
/// Space presses the focused element only. Return presses the focused element when it is a button (web
/// pages, Full Keyboard Access), and AppKit also sends it to the default button even when another
/// control has focus, so both are checked, unless focus is in a text area, where Return types a newline.
public enum LiveKeyCheck {

    /// What a Return or Space would reach, read live.
    public struct Target: Sendable {
        /// The focused element (role, label, enabled), nil when nothing is focused.
        public var focused: UIElementInfo?
        /// The default button of the sheet or window the keys go to.
        public var defaultButton: UIElementInfo?
        /// The text of that sheet or window, nil when it wasn't read (see `needsContainerText`).
        public var containerText: String?

        public init(focused: UIElementInfo?, defaultButton: UIElementInfo?, containerText: String? = nil) {
            self.focused = focused
            self.defaultButton = defaultButton
            self.containerText = containerText
        }
    }

    /// A question for the user before the key, and which approvals already cover it.
    public struct Question: Equatable, Sendable {
        public let text: String
        let waiverWords: Set<String>

        /// `waiverWords`: what a `confirm` must say to stand in for it. Empty: only these very words do.
        public init(text: String, waiverWords: Set<String> = []) {
            self.text = text
            self.waiverWords = waiverWords
        }

        /// The one thing to ask when a `confirm` comes right before a step that has this question: the user isn't
        /// asked twice, and hears the exact step unless the `confirm` names it too.
        public func asked(insteadOf confirm: String) -> String { isCovered(byConfirm: confirm) ? confirm : text }

        /// Whether an approved `confirm` right before this key covers it: the same text (the risk gate
        /// already asked the same question), or a confirm naming the button (`RiskGate.covers`).
        public func isCovered(byConfirm confirm: String) -> Bool {
            confirm == text || RiskGate.covers(confirm, RiskGate.RiskQuestion(text: text, waiverWords: waiverWords))
        }
    }

    /// Whether clicking `element` only repeats a deletion the user has just approved (`RiskGate.repeatsDeletion`).
    public static func repeatsDeletion(_ element: UIElementInfo, approved: String) -> Bool {
        RiskGate.repeatsDeletion(element, approved: approved)
    }

    /// Whether a click on an element of this role presses something.
    public static func isPressed(role: String) -> Bool { RiskGate.committingRoles.contains(role) }

    /// The question before clicking `element`, found under the pointer just now: the one the risk gate asks about it.
    public static func clickQuestion(_ element: UIElementInfo, appName: String) -> Question? {
        let screen = ScreenObservation(appName: appName, canvas: Canvas(displayFrame: .zero, size: .zero), elements: [element])
        let click = Action.click(.element(element.id), button: .left, count: 1, modifiers: [])
        return RiskGate.riskQuestion(for: click, screen: screen, openedApp: nil).map { Question(text: $0.text, waiverWords: $0.waiverWords) }
    }

    /// Return, keypad Enter or Space without modifiers: keys that press a button. In a terminal, every key that
    /// runs the typed line.
    public static func isGuarded(_ combo: KeyCombo, frontBundleID: String? = nil) -> Bool {
        (combo.checkedModifiers.isEmpty && ["return", "keypadenter", "space"].contains(combo.key))
            || (RiskGate.isTerminal(bundleID: frontBundleID) && RiskGate.runsLine(combo))
    }

    /// First words of the buttons that submit a form with consequences.
    private static let submitWords: Set<String> = [
        "send", "post", "publish", "submit", "reply", "tweet", "buy", "purchase", "pay", "place", "order", "checkout", "check",
        "proceed", "transfer",
    ]

    /// The question for Return in a one-line field of a web page, where it submits the form. A page doesn't say by which
    /// button, so any such button in sight counts. Not in a search field, nor a combo box, where Return picks a suggestion.
    public static func formQuestion(focused: UIElementInfo?, screen: ScreenObservation?, frontBundleID: String?, appName: String) -> Question? {
        guard let focused, focused.role == "AXTextField", focused.subrole != "AXSearchField", !RiskGate.words(focused.label).contains("search"),
              let screen, let frontBundleID, screen.bundleID == frontBundleID, KnownApps.browserBundleIDs.contains(frontBundleID),
              let label = screen.elements.lazy.filter({ $0.role == "AXButton" }).compactMap(RiskGate.riskyLabel)
                  .first(where: { RiskGate.words($0).first.map(submitWords.contains) == true }) else { return nil }
        return Question(text: "Press Return in \(appName)? It can submit the form with “\(label)”.", waiverWords: RiskGate.waiverWords(label))
    }

    /// Whether typing `text` can press a button: with no text field focused, a space in it does.
    public static func typingPresses(_ text: String, role: String?) -> Bool {
        text.contains(" ") && !editsText(role: role, length: nil)
    }

    /// `combos` with a repeated guarded key (`return*3`) written out, so that each press is checked.
    public static func singlePresses(_ combos: [KeyCombo], frontBundleID: String?) -> [KeyCombo] {
        combos.flatMap { combo in
            isGuarded(combo, frontBundleID: frontBundleID)
                ? Array(repeating: KeyCombo(modifiers: combo.modifiers, key: combo.key), count: combo.repeatCount) : [combo]
        }
    }

    /// The question for a key that does something in this app whatever has the focus, asked of the app really in
    /// front: the risk gate only knows the name the model opened it by. For a terminal it is covered by the gate's own
    /// question, which says that Return runs the command; a model-written `confirm` doesn't say that.
    public static func appQuestion(key: String, bundleID: String?, appName: String) -> Question? {
        guard key != "space" else { return nil }
        if RiskGate.isTerminal(bundleID: bundleID) {
            return Question(text: "Press Return in \(appName)? It runs the command.", waiverWords: ["return", "runs", "command"])
        }
        guard RiskGate.isMessagingApp(bundleID: bundleID) else { return nil }
        return Question(text: "Press Return in \(appName)? It sends the message.", waiverWords: ["send"])
    }

    /// Delete or Forward Delete, also with modifiers (⌘⌫ deletes an email or a file).
    public static func deletes(_ combo: KeyCombo) -> Bool { ["delete", "forwarddelete"].contains(combo.key) }

    /// Whether Delete only takes away text. Not in an empty field: there is none, and design apps and spreadsheets
    /// keep an empty hidden one for the keys meant for what is selected.
    public static func editsText(role: String?, length: Int?) -> Bool {
        role.map(UIElementInfo.textInputRoles.contains) == true && length != 0
    }

    public static func deletionQuestion(appName: String) -> Question {
        Question(text: "Delete what's selected in \(appName)?", waiverWords: ["delete"])
    }

    /// Whether `key` could press the window's or sheet's default button: Return and keypad Enter do,
    /// unless focus is in a text area (they type a newline there); Space never does. When false (and
    /// `needsContainerText` is false too) the executor skips reading the default button and the sheet.
    public static func defaultButtonCounts(key: String, focused: UIElementInfo?) -> Bool {
        key != "space" && focused?.role != "AXTextArea"
    }

    /// The buttons `key` would press: the focused one, and for Return the default button too.
    private static func candidates(key: String, focused: UIElementInfo?,
                                   defaultButton: UIElementInfo?) -> [(element: UIElementInfo, isDefault: Bool)] {
        var result: [(UIElementInfo, Bool)] = []
        if let focused, RiskGate.committingRoles.contains(focused.role), !focused.isTextInput {
            result.append((focused, false))
        }
        if defaultButtonCounts(key: key, focused: focused), let defaultButton, defaultButton.enabled {
            result.append((defaultButton, true))
        }
        return result
    }

    /// Whether the container's text could change the answer: a button the key presses would accept a
    /// warning (`RiskGate.acceptsDialogWarning`) and isn't already risky by its own label. Saves reading
    /// texts for the common Return in a text field with no default button.
    public static func needsContainerText(key: String, focused: UIElementInfo?, defaultButton: UIElementInfo?) -> Bool {
        candidates(key: key, focused: focused, defaultButton: defaultButton).contains { candidate in
            RiskGate.riskyLabel(candidate.element) == nil && RiskGate.acceptsDialogWarning(candidate.element.label)
        }
    }

    /// The question to ask before pressing `key` ("return", "keypadenter" or "space"), or nil.
    public static func question(key: String, target: Target, appName: String) -> Question? {
        for (element, isDefault) in candidates(key: key, focused: target.focused, defaultButton: target.defaultButton) {
            let label = ObservationFormatter.clean(element.label, max: 40)
            if let risky = RiskGate.riskyLabel(element) {
                let text = isDefault
                    ? "Press Return in \(appName)? It clicks “\(risky)”, the default button."
                    : "Press “\(risky)” in \(appName)? It's the focused button."
                return Question(text: text, waiverWords: RiskGate.waiverWords(risky))
            }
            guard let containerText = target.containerText else { continue }
            var inDialog = element
            inDialog.dialog = containerText
            if let warning = RiskGate.confirmsWarning(inDialog, in: nil) {
                let text = isDefault
                    ? "Press Return in \(appName)? It clicks “\(label)”, and the dialog says “\(warning)”."
                    : "Press “\(label)” in \(appName)? The dialog says “\(warning)”."
                return Question(text: text, waiverWords: [])
            }
        }
        return nil
    }
}

/// Which approvals cover typing into a password field.
public enum PasswordCheck {
    /// Whether an approved `confirm` covers the executor's password-field prompt for the next command:
    /// only when it says it is about a password. The gate's own questions never do, and neither does a
    /// generic "Fill in the form?".
    public static func confirmCovers(_ message: String) -> Bool {
        let words = Set(RiskGate.words(message))
        return words.contains("password") || words.contains("passcode") || words.contains("passwords")
    }
}

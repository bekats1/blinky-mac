import CoreGraphics
import Foundation

/// Where an action points.
public enum Target: Equatable, Sendable {
    /// `#12` — element 12 from the most recent `<screen>` element list.
    case element(Int)
    /// `640,412` — a point in canvas pixels.
    case point(CGPoint)
}

public enum MouseButton: String, Equatable, Sendable {
    case left, right, middle
}

public enum KeyModifier: String, Equatable, Sendable, CaseIterable {
    case command, shift, option, control, function
}

/// One key press with modifiers, e.g. `cmd+shift+t`, optionally repeated (`tab*3`).
public struct KeyCombo: Equatable, Sendable {
    public var modifiers: [KeyModifier]
    /// Normalized key name understood by `KeyCodes` (e.g. "t", "return", "left", "f5", "=").
    public var key: String
    public var repeatCount: Int

    public init(modifiers: [KeyModifier] = [], key: String, repeatCount: Int = 1) {
        self.modifiers = modifiers
        self.key = key
        self.repeatCount = max(1, repeatCount)
    }

    /// The modifiers as the safety checks compare them. Apps take fn+⌘Q for ⌘Q, so fn doesn't make it another shortcut.
    public var checkedModifiers: Set<KeyModifier> { Set(modifiers).subtracting([.function]) }

    public var displayName: String {
        let mods = modifiers.map { m -> String in
            switch m {
            case .command: return "⌘"
            case .shift: return "⇧"
            case .option: return "⌥"
            case .control: return "⌃"
            case .function: return "fn "
            }
        }.joined()
        let base = mods + key
        return repeatCount > 1 ? "\(base)×\(repeatCount)" : base
    }
}

/// An on-screen drawing the agent uses to point things out to the user.
public struct Annotation: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case circle, arrow, box, highlight, note, path
        /// One step of an explanation: the screen dims, the target is lit up and the words are written beside it.
        case explain
    }

    public var kind: Kind
    /// What the annotation refers to (element or canvas point), if any.
    public var target: Target?
    /// For `explain #3 #9`: the other end of a group; everything from one to the other is lit.
    public var through: Target?
    /// An explicit rectangle in canvas pixels (`box x,y,w,h`).
    public var rect: CGRect?
    /// Polyline points in canvas pixels (`draw x,y x,y ...`).
    public var points: [CGPoint]
    /// Text shown next to / inside the annotation (for `note`, the note text; for `explain`, the heading).
    public var label: String?
    /// For `explain`: the sentence under the heading.
    public var detail: String?
    /// Optional color name ("red") or hex ("#FF8800").
    public var color: String?

    public init(kind: Kind, target: Target? = nil, rect: CGRect? = nil, points: [CGPoint] = [],
                label: String? = nil, detail: String? = nil, color: String? = nil, through: Target? = nil) {
        self.kind = kind
        self.target = target
        self.through = through
        self.rect = rect
        self.points = points
        self.label = label
        self.detail = detail
        self.color = color
    }

    /// What Blinky reads aloud for an `explain`.
    public var narration: String {
        guard let label else { return detail ?? "" }
        guard let detail else { return label }
        return label + (label.last.map { ".!?…:".contains($0) } == true ? " " : ". ") + detail
    }
}

/// One command from the model's reply. Each line of the reply is exactly one action.
public enum Action: Equatable, Sendable {
    case click(Target, button: MouseButton, count: Int, modifiers: [KeyModifier])
    case move(Target)
    case drag(from: Target, to: Target)
    /// Scroll by lines. `dy > 0` scrolls down (reveals content below), `dx > 0` scrolls right.
    /// With no target, scrolls wherever the mouse currently is.
    case scroll(Target?, dx: Int, dy: Int)
    /// Type text into whatever has keyboard focus. `\n` presses Return.
    case type(String)
    /// Replace the contents of a text element (focus it, select all, type).
    case set(Target, String)
    case key([KeyCombo])
    /// Launch/activate an app by name, or open a URL. `inNewTab`: a page gets a new tab even if one has it already.
    case open(String, inNewTab: Bool = false)
    /// Arranges the window in front: maximize, minimize, a half of the screen.
    case window(WindowCommand)
    case wait(milliseconds: Int)
    /// End of this batch: Blinky will send a fresh `<screen>` and the model continues.
    case look(screenshot: Bool)
    /// Show text to the user in the Blinky panel.
    case say(String)
    /// Look up or change everyday information natively and show it as a card (see `WidgetRequest`).
    case show(WidgetRequest)
    case annotate(Annotation)
    case clearAnnotations
    /// Pause and ask the user to approve before running the following actions.
    case confirm(String)
    /// The task is complete.
    case done
    /// The task stops here until the user has done something (signed in, say); the text is what is left.
    case unfinished(String)
    /// Done, and the user has said goodbye: Blinky leaves.
    case bye
    /// Type the text, then keep typing what the user dictates next, as they say it (see `LiveDictation`).
    case dictate(String)
    /// Take back these words from the end of what was dictated live: they were not meant as text.
    case untype(String)

    /// Control actions are handled by the agent loop and never reach the executor's input layer.
    public var isControl: Bool {
        switch self {
        case .look, .done, .unfinished, .bye, .dictate, .untype: return true
        default: return false
        }
    }

    /// True for actions that change the UI or move the pointer (used to decide whether to keep looping).
    public var touchesUI: Bool {
        switch self {
        case .click, .move, .drag, .scroll, .type, .set, .key, .open, .window: return true
        case .wait, .look, .say, .show, .annotate, .clearAnnotations, .confirm, .done, .unfinished, .bye, .dictate, .untype: return false
        }
    }

    /// A short human-readable description, for the log.
    public var shortDescription: String {
        switch self {
        case let .click(t, button, count, mods):
            var verb = count == 2 ? "Double-click" : count >= 3 ? "Triple-click" : "Click"
            if button == .right { verb = "Right-click" }
            let m = mods.isEmpty ? "" : " with " + KeyCombo(modifiers: mods, key: "").displayName
            return "\(verb) \(t.shortDescription)\(m)"
        case let .move(t): return "Move to \(t.shortDescription)"
        case let .drag(a, b): return "Drag \(a.shortDescription) → \(b.shortDescription)"
        case let .scroll(t, dx, dy):
            let dir = dy > 0 ? "down" : dy < 0 ? "up" : dx > 0 ? "right" : "left"
            let amount = max(abs(dx), abs(dy))
            return "Scroll \(dir) \(amount)" + (t.map { " at \($0.shortDescription)" } ?? "")
        case let .type(s): return "Type “\(s.truncatedForDisplay(40))”"
        case let .set(t, s): return "Set \(t.shortDescription) to “\(s.truncatedForDisplay(32))”"
        case let .key(combos): return "Press " + combos.map(\.displayName).joined(separator: " ")
        case let .open(s, _): return "Open \(s.truncatedForDisplay(48))"
        case let .window(command): return "Window \(command.rawValue.replacingOccurrences(of: "-", with: " "))"
        case let .wait(ms): return "Wait \(ms) ms"
        case let .look(shot): return shot ? "Take a screenshot" : "Look at the screen"
        case let .say(s): return s.truncatedForDisplay(60)
        case let .show(request): return request.description
        case let .annotate(a) where a.kind == .explain: return "Explain" + (a.label.map { " “\($0.truncatedForDisplay(40))”" } ?? "")
        case let .annotate(a): return "Draw \(a.kind.rawValue)" + (a.label.map { " “\($0.truncatedForDisplay(30))”" } ?? "")
        case .clearAnnotations: return "Clear drawings"
        case let .confirm(s): return "Confirm: \(s.truncatedForDisplay(60))"
        case .done: return "Done"
        case .bye: return "Goodbye"
        case let .unfinished(left): return "Not finished: \(left.truncatedForDisplay(60))"
        case let .dictate(s): return s.isEmpty ? "Take dictation" : "Take dictation from “\(s.truncatedForDisplay(40))”"
        case let .untype(s): return "Take back “\(s.truncatedForDisplay(40))”"
        }
    }
}

public extension Target {
    var shortDescription: String {
        switch self {
        case let .element(id): return "#\(id)"
        case let .point(p): return "\(Int(p.x.rounded())),\(Int(p.y.rounded()))"
        }
    }
}

public extension String {
    func truncatedForDisplay(_ max: Int) -> String {
        let flat = replacingOccurrences(of: "\n", with: " ⏎ ")
        guard flat.count > max else { return flat }
        return String(flat.prefix(max - 1)) + "…"
    }
}

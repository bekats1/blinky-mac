import CoreGraphics
import Foundation

/// What can be done with the window in front, in one step and without clicking: the same as macOS's own window
/// shortcuts and the Window menu (`window maximize`, `window left`).
public enum WindowCommand: String, CaseIterable, Equatable, Sendable {
    /// Fills the screen and keeps the menu bar ("Fill" in the Window menu).
    case maximize
    case fullscreen
    case exitFullscreen = "exit-fullscreen"
    case minimize
    case minimizeAll = "minimize-all"
    /// Back to the size it had, or out of the Dock when it was just minimized.
    case restore
    case left, right, top, bottom
    case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
    case center
    case hide
    case close

    /// The word after `window`, also in the ways a model may write it ("top left", "left half", "full screen").
    public init?(name: String) {
        var key = name.lowercased().filter { $0.isLetter }
        for word in ["window", "half", "quarter", "corner", "side"] { key = key.replacingOccurrences(of: word, with: "") }
        if let same = Self.allCases.first(where: { $0.rawValue.filter(\.isLetter) == key }) { self = same; return }
        switch key {
        case "max", "fill", "zoom": self = .maximize
        case "enterfullscreen": self = .fullscreen
        case "leavefullscreen", "exit": self = .exitFullscreen
        case "min": self = .minimize
        case "unminimize", "previous", "previoussize", "unmaximize": self = .restore
        case "middle", "centre": self = .center
        case "leftupper", "upperleft": self = .topLeft
        case "upperright": self = .topRight
        case "lowerleft": self = .bottomLeft
        case "lowerright": self = .bottomRight
        default: return nil
        }
    }

    /// The menu item macOS puts in the Window menu of most apps. The same in every language.
    public var menuItem: String? {
        switch self {
        case .maximize: return "_zoomFill:"
        case .left: return "_zoomLeft:"
        case .right: return "_zoomRight:"
        case .top: return "_zoomTop:"
        case .bottom: return "_zoomBottom:"
        case .topLeft: return "_zoomTopLeft:"
        case .topRight: return "_zoomTopRight:"
        case .bottomLeft: return "_zoomBottomLeft:"
        case .bottomRight: return "_zoomBottomRight:"
        case .center: return "_zoomCenter:"
        case .restore: return "_zoomUntile:"
        case .fullscreen, .exitFullscreen, .minimize, .minimizeAll, .hide, .close: return nil
        }
    }

    /// Where the window goes on a screen whose free part is `screen` (y grows downwards); nil when that isn't what it does.
    public func frame(for window: CGRect, in screen: CGRect) -> CGRect? {
        let half = CGSize(width: screen.width / 2, height: screen.height / 2)
        switch self {
        case .maximize: return screen
        case .left: return CGRect(x: screen.minX, y: screen.minY, width: half.width, height: screen.height)
        case .right: return CGRect(x: screen.midX, y: screen.minY, width: half.width, height: screen.height)
        case .top: return CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: half.height)
        case .bottom: return CGRect(x: screen.minX, y: screen.midY, width: screen.width, height: half.height)
        case .topLeft: return CGRect(origin: screen.origin, size: half)
        case .topRight: return CGRect(origin: CGPoint(x: screen.midX, y: screen.minY), size: half)
        case .bottomLeft: return CGRect(origin: CGPoint(x: screen.minX, y: screen.midY), size: half)
        case .bottomRight: return CGRect(origin: CGPoint(x: screen.midX, y: screen.midY), size: half)
        case .center:
            let size = CGSize(width: min(window.width, screen.width), height: min(window.height, screen.height))
            return CGRect(origin: CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2), size: size)
        case .fullscreen, .exitFullscreen, .minimize, .minimizeAll, .restore, .hide, .close: return nil
        }
    }

    /// Whether `frame` is where this command puts a window. macOS may leave a small gap around it.
    public func isDone(_ frame: CGRect, from window: CGRect, in screen: CGRect) -> Bool {
        guard let wanted = self.frame(for: window, in: screen) else { return false }
        let gap: CGFloat = 24
        if self == .center { return abs(frame.midX - wanted.midX) <= gap && abs(frame.midY - wanted.midY) <= gap }
        return abs(frame.minX - wanted.minX) <= gap && abs(frame.minY - wanted.minY) <= gap
            && abs(frame.maxX - wanted.maxX) <= gap && abs(frame.maxY - wanted.maxY) <= gap
    }

    /// What was done, for the model and the log.
    public var summary: String {
        switch self {
        case .maximize: return "maximized the window"
        case .fullscreen: return "put the window in full screen"
        case .exitFullscreen: return "took the window out of full screen"
        case .minimize: return "minimized the window"
        case .minimizeAll: return "minimized the app's windows"
        case .restore: return "put the window back as it was"
        case .center: return "centered the window"
        case .hide: return "hid the app"
        case .close: return "closed the window"
        default: return "moved the window to the \(rawValue.replacingOccurrences(of: "-", with: " "))"
        }
    }

    // MARK: Spoken

    /// The command a whole request stands for: "maximize the window", "ჩაკეცე ფანჯარა".
    public static func spoken(_ text: String) -> WindowCommand? { phrases[text] }

    private static let phrases: [String: WindowCommand] = {
        var all: [String: WindowCommand] = [:]
        /// "maximize", "maximize it", "maximize the window"; particles go after that ("make it full screen").
        func english(_ command: WindowCommand, verbs: [String] = [], whole: [String] = []) {
            for verb in verbs {
                for object in ["", " it", " this", " that", " window", " the window", " this window", " my window"] { all[verb + object] = command }
            }
            for phrase in whole { all[phrase] = command }
        }
        let things = ["it", "this", "that", "the window", "this window", "window", "my window"]
        english(.maximize, verbs: ["maximize", "maximise"], whole: things.flatMap { ["make \($0) as big as possible", "make \($0) fill the screen"] }
            + ["fill the screen"])
        english(.minimize, verbs: ["minimize", "minimise"])
        english(.minimizeAll, whole: ["minimize all windows", "minimize all the windows", "minimize everything", "minimize all"])
        english(.fullscreen, whole: ["full screen", "fullscreen", "go full screen", "go fullscreen", "enter full screen", "enter fullscreen"]
            + things.flatMap { ["make \($0) full screen", "make \($0) fullscreen", "put \($0) in full screen"] })
        english(.exitFullscreen, whole: ["exit full screen", "exit fullscreen", "leave full screen", "leave fullscreen", "close full screen",
                                         "get out of full screen"])
        english(.center, verbs: ["center", "centre"])
        english(.hide, whole: ["hide the window", "hide this window", "hide window", "hide this app", "hide the app"])
        english(.close, whole: ["close the window", "close this window", "close window"])
        english(.restore, verbs: ["unminimize", "unminimise", "restore"], whole: ["bring the window back", "put the window back"])
        for (side, command) in [("left", WindowCommand.left), ("right", .right), ("top", .top), ("bottom", .bottom),
                                ("top left", .topLeft), ("top right", .topRight), ("bottom left", .bottomLeft), ("bottom right", .bottomRight)] {
            for thing in things {
                for verb in ["move", "put", "snap"] {
                    for place in ["to the \(side)", "on the \(side)", "to the \(side) half", "on the \(side) half", "to the \(side) side",
                                  "on the \(side) side", "to the \(side) corner", "in the \(side) corner", side] {
                        all["\(verb) \(thing) \(place)"] = command
                    }
                }
            }
        }

        /// Georgian puts the verb first or last, with or without "ფანჯარა".
        func georgian(_ command: WindowCommand, _ verbs: [String], alone: Bool = true, place: String? = nil) {
            for verb in verbs {
                for object in ["", "ეს", "ფანჯარა", "ეს ფანჯარა", "ფანჯარას"] where alone || object.contains("ფანჯარა") {
                    let parts = [object, place ?? "", verb].filter { !$0.isEmpty }
                    let orders = [parts, [verb, object, place ?? ""], [verb, place ?? "", object], [place ?? "", verb, object], [place ?? "", object, verb]]
                    for order in orders { all[order.filter { !$0.isEmpty }.joined(separator: " ")] = command }
                }
            }
        }
        georgian(.maximize, ["გაშალე", "გაადიდე", "გაზარდე"], alone: false)
        georgian(.maximize, ["გაშალე", "გახადე", "გაადიდე"], place: "მთელ ეკრანზე")
        georgian(.maximize, ["დაამაქსიმაიზე", "გაამაქსიმაიზე"])
        georgian(.minimize, ["ჩაკეცე", "დაამინიმაიზე", "ჩამინიმალე"])
        georgian(.minimize, ["დააპატარავე"], alone: false)
        for phrase in ["ჩაკეცე ყველაფერი", "ყველაფერი ჩაკეცე", "ჩაკეცე ყველა ფანჯარა", "ყველა ფანჯარა ჩაკეცე"] { all[phrase] = .minimizeAll }
        for phrase in ["სრულ ეკრანზე", "სრული ეკრანი", "ფულ სქრინი", "ფულსქრინი", "ფულ სქრინზე გაშალე", "გაშალე ფულ სქრინზე"] { all[phrase] = .fullscreen }
        georgian(.fullscreen, ["გაშალე", "გახსენი", "გადაიყვანე", "გახადე"], place: "სრულ ეკრანზე")
        for phrase in ["გამოდი სრული ეკრანიდან", "სრული ეკრანიდან გამოდი", "გამოდი ფულ სქრინიდან", "ფულ სქრინიდან გამოდი"] { all[phrase] = .exitFullscreen }
        georgian(.restore, ["ამოკეცე"])
        georgian(.restore, ["დააბრუნე"], alone: false)
        georgian(.close, ["დახურე"], alone: false)
        georgian(.hide, ["დამალე"], alone: false)
        let move = ["გადაიტანე", "გადაწიე", "დააყენე", "გასწიე", "მოათავსე"]
        for (places, command) in [(["მარცხნივ", "მარცხენა მხარეს"], WindowCommand.left), (["მარჯვნივ", "მარჯვენა მხარეს"], .right),
                                  (["ზემოთ"], .top), (["ქვემოთ"], .bottom), (["ცენტრში", "შუაში"], .center)] {
            for place in places { georgian(command, move, place: place) }
        }
        return all
    }()
}

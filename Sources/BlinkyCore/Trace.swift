import Foundation

/// A record of when things happened while a request was spoken, to see where the time goes: what was
/// heard, when the model was asked, what it answered with, what was typed. Times, counts and command names
/// only, never the words themselves. Nothing is recorded unless the app sets `sink`.
@MainActor
public enum Trace {
    public static var sink: ((String) -> Void)?

    public static func note(_ what: @autoclosure () -> String) {
        if let sink { sink(what()) }
    }

    /// "click", "type", "dictate": the command without what it carries.
    static func name(of action: Action) -> String {
        String(String(describing: action).prefix { $0 != "(" })
    }

    public static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
}

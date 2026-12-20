import Foundation

/// Types what the user dictates while they are still saying it.
///
/// The model starts it with `dictate "text so far"` once it has put the cursor where the text goes. From then on
/// the model isn't asked for each word: the words that come after the ones it was shown are typed as they arrive.
///
/// Live words are guesses that get corrected, so the newest word waits until it has stayed for a moment, and a
/// word that changes after it was typed is taken back and typed again. Words that may be the next thing to do
/// instead of text ("…and send it") are held back from the first joint ("and", "then", "და", "მერე") on, until
/// the model has read them or the sentence is over.
public struct LiveDictation: Sendable {
    /// Keys to press to make what is typed match what was said.
    public struct Edit: Equatable, Sendable {
        /// Characters to take back from the end of what was typed.
        public var delete = 0
        public var insert = ""

        public var isEmpty: Bool { delete == 0 && insert.isEmpty }
    }

    /// The words the model had been shown when it started the dictation (`SpokenOpening.split`).
    private let shown: [String]
    /// What the model typed itself to begin with.
    public private(set) var lead: String
    /// What has been typed since, of the words after `shown`.
    public private(set) var typed = ""
    /// The words after the typed ones that wait for the model.
    public private(set) var held = ""

    /// - Parameters:
    ///   - shown: The live words the model was shown.
    ///   - lead: What it typed itself.
    public init(after shown: String, lead: String) {
        self.shown = Self.words(of: shown).map(\.word)
        self.lead = lead
    }

    /// Everything typed for the dictation.
    public var text: String { lead + typed }

    /// What to type now that the live words are `words`.
    /// - Parameter isSteady: They have stayed the same for a moment (or are final), so the last word counts too.
    /// - Parameter mayDelete: The most characters a correction may take back. A bigger one is left for later.
    public mutating func hear(_ words: String, isSteady: Bool, mayDelete: Int = .max) -> Edit {
        // The words it began after can't be found right now: they may come back with the next correction.
        guard let tail = tail(of: words) else { return Edit() }
        let (ready, rest) = split(tail)
        held = rest
        var target = ready
        if !isSteady, rest.isEmpty { target = Self.withoutLastWord(target) }
        if Self.continues(typed, with: target) {
            let more = String(target.dropFirst(typed.count))
            typed = target
            return Edit(insert: more)
        }
        // An earlier word was corrected. While they are still talking it may change again.
        guard isSteady else { return Edit() }
        let common = typed.commonPrefix(with: target)
        let edit = Edit(delete: typed.count - common.count, insert: String(target.dropFirst(common.count)))
        guard edit.delete <= mayDelete else { return Edit() }
        typed = target
        return edit
    }

    /// The sentence is over: `words` are its final words. A single phrase or list gets no full stop.
    public mutating func finish(_ words: String, mayDelete: Int = .max) -> Edit {
        var final = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if final.hasSuffix("."), !final.hasSuffix("..") {
            let body = lead + (tail(of: String(final.dropLast())) ?? "")
            if !body.contains(where: { ".!?".contains($0) }) { final.removeLast() }
        }
        let edit = hear(final, isSteady: true, mayDelete: mayDelete)
        // Too much had changed to put it right by keys.
        if let wanted = tail(of: final).map({ split($0).ready }), wanted != typed { said = lead + wanted } else { said = nil }
        return edit
    }

    /// What they said, when what is typed couldn't be made to match it.
    public private(set) var said: String?

    /// The typed words turned out not to be text: takes back `text` from the end. Nil when it doesn't end with it.
    public mutating func takeBack(_ text: String) -> Edit? {
        // The words may reach back into what the model typed itself.
        let all = lead + typed
        let wanted = Self.words(of: text).map(\.word)
        let have = Self.words(of: all)
        guard !wanted.isEmpty, have.count >= wanted.count, Array(have.suffix(wanted.count).map(\.word)) == wanted else { return nil }
        var from = have[have.count - wanted.count].range.lowerBound
        // With the comma or space before it.
        while from > all.startIndex, !all[all.index(before: from)].isWordCharacter, !".!?".contains(all[all.index(before: from)]) {
            from = all.index(before: from)
        }
        var rest = String(all[..<from])
        // What is left may be a single phrase now, which gets no full stop.
        if rest.hasSuffix("."), !rest.dropLast().contains(where: { ".!?".contains($0) }) { rest.removeLast() }
        let count = all.count - rest.count
        if rest.count >= lead.count {
            typed = String(rest.dropFirst(lead.count))
        } else {
            lead = rest
            typed = ""
        }
        return Edit(delete: count)
    }

    /// `target` is `typed` with more words after it ("ten" doesn't go on as "tent").
    private static func continues(_ typed: String, with target: String) -> Bool {
        guard target.hasPrefix(typed) else { return false }
        guard target.count > typed.count, let last = typed.last, last.isWordCharacter else { return true }
        return !target[target.index(target.startIndex, offsetBy: typed.count)].isWordCharacter
    }

    /// The part of `text` that isn't typed yet, when the model starts again after `before` and repeats what is there.
    public static func new(_ text: String, after before: String) -> String {
        let old = words(of: before).map(\.word), new = words(of: text)
        guard !old.isEmpty, !new.isEmpty else { return text }
        // All of it is there already.
        if new.count <= old.count, Array(old.suffix(new.count)) == new.map(\.word) { return "" }
        // It begins with everything that is there.
        if new.count > old.count, Array(new.prefix(old.count).map(\.word)) == old {
            return String(text[new[old.count - 1].range.upperBound...])
        }
        return text
    }

    // MARK: Reading the live words

    /// What was said after the words the model was shown, as it is written.
    private func tail(of words: String) -> String? {
        let all = Self.words(of: words)
        guard let end = Self.end(of: shown, in: all.map(\.word)) else { return nil }
        let from = end == 0 ? words.startIndex : all[end - 1].range.upperBound
        var tail = String(words[from...])
        if lead.isEmpty || lead.last?.isWhitespace == true {
            // Nothing before it: no comma or space to carry over.
            tail = String(tail.drop { !$0.isWordCharacter })
        } else if let last = lead.last, !last.isWordCharacter {
            // The model typed the comma already ("milk,").
            tail = String(tail.drop { !$0.isWordCharacter })
            if !tail.isEmpty { tail = " " + tail }
        } else if let first = tail.first, first.isWordCharacter {
            tail = " " + tail // "milk" + "paper": the recognizer left the space out.
        }
        return tail.replacingOccurrences(of: "\n", with: " ")
    }

    /// Where the shown words end in `all`: they may have been corrected a little since.
    private static func end(of shown: [String], in all: [String]) -> Int? {
        guard let last = shown.last else { return 0 }
        func fits(_ end: Int, withTheWordBefore: Bool) -> Bool {
            guard end >= 1, end <= all.count, all[end - 1] == last else { return false }
            return !withTheWordBefore || shown.count < 2 || end < 2 || all[end - 2] == shown[shown.count - 2]
        }
        let near = max(1, shown.count - 3)...(shown.count + 3)
        for strict in [true, false] {
            let candidates = near.filter { fits($0, withTheWordBefore: strict) }
            if let best = candidates.min(by: { abs($0 - shown.count) < abs($1 - shown.count) }) { return best }
        }
        // Not there any more: nothing can be said about what follows.
        return nil
    }

    /// The part to type, and the part from the first joint on.
    private func split(_ tail: String) -> (ready: String, held: String) {
        let words = Self.words(of: tail)
        // The model was shown "… and": what follows is as likely the next step.
        if let last = shown.last, SpokenSteps.isJoint(last) { return ("", tail.trimmingCharacters(in: .whitespaces)) }
        guard let joint = words.first(where: { SpokenSteps.isJoint($0.word) }) else {
            return (tail.trimmingTrailingSpace, "")
        }
        var cut = joint.range.lowerBound
        while cut > tail.startIndex, !tail[tail.index(before: cut)].isWordCharacter { cut = tail.index(before: cut) }
        return (String(tail[..<cut]), String(tail[joint.range.lowerBound...]).trimmingTrailingSpace)
    }

    private static func withoutLastWord(_ text: String) -> String {
        guard let last = words(of: text).last else { return "" }
        var cut = last.range.lowerBound
        while cut > text.startIndex, !text[text.index(before: cut)].isWordCharacter { cut = text.index(before: cut) }
        return String(text[..<cut])
    }

    private static func words(of text: String) -> [(word: String, range: Range<String.Index>)] {
        var words: [(String, Range<String.Index>)] = []
        var start: String.Index?
        for index in text.indices {
            if text[index].isWordCharacter {
                if start == nil { start = index }
            } else if let from = start {
                words.append((key(text[from..<index]), from..<index))
                start = nil
            }
        }
        if let from = start { words.append((key(text[from...]), from..<text.endIndex)) }
        return words
    }

    private static func key(_ word: Substring) -> String { word.lowercased().replacingOccurrences(of: "’", with: "'") }
}

private extension Character {
    var isWordCharacter: Bool { isLetter || isNumber || self == "'" || self == "’" }
}

private extension String {
    var trimmingTrailingSpace: String {
        var text = self
        while text.last?.isWhitespace == true { text.removeLast() }
        return text
    }
}

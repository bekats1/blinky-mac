import CoreGraphics
import Foundation

/// Result of parsing one line of the model's reply.
public enum ParseResult: Equatable, Sendable {
    case action(Action)
    /// Not a command — natural language the model wrote anyway. The user doesn't get it.
    case prose(String)
    /// Looked like a command but could not be parsed. Reported back to the model.
    case invalid(line: String, reason: String)
}

/// Parses the Blinky action language, one command per line.
///
/// The parser is deliberately lenient: models sometimes add list markers, backticks,
/// curly quotes or unquoted strings, and those still parse. See `SystemPrompt` for the
/// grammar the model is taught.
public enum ActionParser {

    // MARK: Public API

    /// DeepSeek models sometimes wrap commands in their own tool-call markup ("DSML") instead of writing
    /// plain lines: `<｜DSML｜ invoke name="click #15</｜DSML｜ parameter>`. For such a line this returns
    /// the command inside `invoke name="…"`, or "" for the markup around it (`<｜DSML｜ calls>`, parameters,
    /// closing tags), which is skipped. nil for any other line. Recovered commands are parsed and
    /// risk-checked like any other line.
    static func toolCallMarkup(_ line: String) -> String? {
        guard line.contains("DSML"), line.contains("<") else { return nil }
        guard let start = line.range(of: "invoke name=\"") else { return "" }
        var payload = String(line[start.upperBound...])
        if let close = payload.range(of: "</") { payload = String(payload[..<close.lowerBound]) }
        payload = payload.trimmingCharacters(in: .whitespaces)
        while payload.hasSuffix(">") || payload.hasSuffix("/") { payload.removeLast() }
        // The attribute's own closing quote: drop it when it leaves the quotes unbalanced.
        if payload.hasSuffix("\""), payload.filter({ $0 == "\"" }).count % 2 == 1 { payload.removeLast() }
        payload = payload.trimmingCharacters(in: .whitespaces)
        // Never recurse into more markup.
        return payload.contains("DSML") ? "" : payload
    }

    /// A line of tool-call markup: an opening or closing tag as models write them when they reach for a tool.
    /// (Not DeepSeek's own wrapping, which carries its commands: `toolCallMarkup`.)
    static func isMarkup(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["<invoke", "</invoke", "<function_calls", "</function_calls", "<parameter", "</parameter", "<tool_use", "</tool_use"]
            .contains { line.hasPrefix($0) }
    }

    /// Parses one line. Returns nil for blank lines, comments and code fences.
    public static func parse(line raw: String) -> ParseResult? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty || line.hasPrefix("```") || line.hasPrefix("//") || line == "#" || line.hasPrefix("# ") {
            return nil
        }
        // "- click #3", "* click #3", "1. click #3", "2) click #3"
        if let r = line.range(of: #"^(?:[-*•]\s+|\d{1,2}[.)]\s+)"#, options: .regularExpression) {
            line.removeSubrange(r)
        }
        // `click #3`
        if line.count >= 2, line.hasPrefix("`"), line.hasSuffix("`") {
            line = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        guard !line.isEmpty else { return nil }
        if let markup = toolCallMarkup(line) {
            return markup.isEmpty ? nil : parse(line: markup)
        }

        let tokens = tokenize(line)
        guard let first = tokens.first else { return nil }
        var command = first.text.lowercased()
        // "click:", "done." and "Done!" are still commands.
        while command.count > 1, let last = command.last, ":.!".contains(last) { command.removeLast() }
        let args = Array(tokens.dropFirst())
        var cursor = ArgCursor(line: line, tokens: args)

        switch command {
        case "click", "tap", "leftclick", "left-click", "left_click":
            return parseClick(&cursor, line: line, count: 1, button: .left)
        case "doubleclick", "double-click", "double_click", "dblclick":
            return parseClick(&cursor, line: line, count: 2, button: .left)
        case "tripleclick", "triple-click", "triple_click":
            return parseClick(&cursor, line: line, count: 3, button: .left)
        case "rightclick", "right-click", "right_click", "contextclick":
            return parseClick(&cursor, line: line, count: 1, button: .right)
        case "middleclick", "middle-click":
            return parseClick(&cursor, line: line, count: 1, button: .middle)

        case "move", "hover", "mouse", "moveto", "mouseto":
            guard let t = cursor.target() else { return .invalid(line: line, reason: "move needs a target like #12 or 640,400") }
            return .action(.move(t))

        case "drag", "dragto":
            guard let a = cursor.target() else { return .invalid(line: line, reason: "drag needs two targets: drag #3 #9") }
            cursor.skip(words: ["to", "->", "→"])
            guard let b = cursor.target() else { return .invalid(line: line, reason: "drag needs two targets: drag #3 #9") }
            return .action(.drag(from: a, to: b))

        case "scroll", "swipe":
            return parseScroll(&cursor, line: line)

        case "type", "write", "input", "enter_text", "typetext":
            if looksLikeSentence(verb: first, rest: cursor, line: line) { return .prose(line) }
            guard let (text, unterminated) = cursor.restAsStringChecked(), !text.isEmpty else {
                return .invalid(line: line, reason: "type needs text: type \"hello\"")
            }
            if unterminated { return .invalid(line: line, reason: unterminatedQuoteReason) }
            return .action(.type(text))

        case "set", "fill", "replace", "settext":
            guard let t = cursor.target() else { return .invalid(line: line, reason: "set needs a target and text: set #7 \"hello\"") }
            cursor.skip(words: ["to", "="])
            let (text, unterminated) = cursor.restAsStringChecked() ?? ("", false)
            if unterminated { return .invalid(line: line, reason: unterminatedQuoteReason) }
            return .action(.set(t, text))

        case "key", "keys", "press", "hotkey", "shortcut", "keypress", "keystroke":
            return parseKeys(&cursor, line: line)

        case "playpause", "nexttrack", "previoustrack", "volumeup", "volumedown":
            // A media key without `key` in front.
            return cursor.peek() == nil ? .action(.key([KeyCombo(key: first.text.lowercased())])) : .prose(line)

        case "open", "launch", "goto", "go", "navigate", "visit", "activate":
            cursor.skip(words: ["to", "app"])
            if first.text.first?.isUppercase == true, let next = cursor.peek(), !next.quoted,
               sentenceStarters.contains(next.text.lowercased()) {
                return .prose(line) // "Open the settings app to change it."
            }
            guard var target = cursor.restAsString(), !target.isEmpty else {
                return .invalid(line: line, reason: "open needs an app name or URL: open \"Safari\"")
            }
            // open "https://…" new / new tab
            var isNew = cursor.peek().map { !$0.quoted && $0.text.lowercased() == "new" } ?? false
            // Unquoted, the rest of the line is the target: `open x.com new tab`. Only a URL-like target, so
            // an app whose name ends in "New" stays whole.
            for suffix in [" new tab", " new"] where !isNew && target.lowercased().hasSuffix(suffix) {
                let url = String(target.dropLast(suffix.count))
                if url.contains("."), !url.contains(" ") { target = url; isNew = true }
            }
            return .action(.open(target, inNewTab: isNew))

        case "window":
            let name = cursor.restAsString() ?? ""
            if let window = WindowCommand(name: name) { return .action(.window(window)) }
            let names = WindowCommand.allCases.map(\.rawValue).joined(separator: ", ")
            return .invalid(line: line, reason: "window needs one of: \(names)")

        case "maximize", "minimize", "fullscreen":
            // Without `window` in front.
            return cursor.peek() == nil ? WindowCommand(name: command).map { .action(.window($0)) } : .prose(line)

        case "wait", "sleep", "pause", "delay":
            let ms = cursor.duration() ?? 500
            return .action(.wait(milliseconds: min(max(ms, 0), 15_000)))

        case "look", "observe", "refresh", "inspect":
            let rest = (cursor.restAsString() ?? "").lowercased()
            let shot = rest.contains("screenshot") || rest.contains("image") || rest.contains("shot") || rest.contains("screen")
            return .action(.look(screenshot: shot))

        case "screenshot", "snap", "capture":
            return .action(.look(screenshot: true))

        case "show", "widget", "timer", "remind", "reminder", "checkoff", "check-off", "check_off", "event":
            return parseWidget(command: command, words: args.map(\.text), line: line)

        case "remember", "memorize", "forget":
            let words = args.map(\.text)
            let kind = words.count > 1 ? words.first.flatMap(UserMemory.Kind.init(name:)) : nil
            let text = words.dropFirst(kind == nil ? 0 : 1).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return .invalid(line: line, reason: "\(command) needs a text: \(command) \"Brother is Luka\"") }
            if command == "forget" { return .action(.show(.changeSetting(.forget, value: text))) }
            return .action(.show(.changeSetting(.about, value: (kind ?? .likes).rawValue + ": " + text)))

        case "setting", "settings":
            return parseSetting(words: args.map(\.text), line: line)

        case "say", "tell", "reply", "answer", "respond", "speak":
            guard let text = cursor.restAsString(), !text.isEmpty else { return nil }
            return .action(.say(text))

        case "circle", "ring", "mark":
            return parseAnnotation(.circle, &cursor, line: line)
        case "arrow", "point", "pointer", "pointto", "point-to", "point_to", "indicate":
            return parseAnnotation(.arrow, &cursor, line: line)
        case "box", "rect", "rectangle", "outline", "frame":
            return parseAnnotation(.box, &cursor, line: line)
        case "highlight", "hl", "emphasize":
            return parseAnnotation(.highlight, &cursor, line: line)
        case "explain", "spotlight", "teach", "guide":
            return parseExplain(&cursor, line: line)
        case "note", "label", "caption", "bubble", "annotate", "text":
            return parseNote(&cursor, line: line)
        case "draw", "path", "line", "scribble", "sketch", "polyline":
            return parseDraw(&cursor, line: line)
        case "clear", "erase", "cleanup", "clearall", "clear-annotations", "clear_annotations":
            return .action(.clearAnnotations)

        case "confirm", "ask", "approve", "askuser", "ask_user":
            guard let text = cursor.restAsString(), !text.isEmpty else {
                return .action(.confirm("Continue?"))
            }
            return .action(.confirm(text))

        case "done", "finish", "finished", "complete", "completed", "end", "stop", "exit":
            return .action(.done)

        case "bye", "goodbye":
            return .action(.bye)

        case "unfinished", "not-finished", "blocked":
            return .action(.unfinished(cursor.restAsString() ?? ""))

        case "dictate", "dictation", "take-dictation":
            if looksLikeSentence(verb: first, rest: cursor, line: line) { return .prose(line) }
            let (text, unterminated) = cursor.restAsStringChecked() ?? ("", false)
            if unterminated { return .invalid(line: line, reason: unterminatedQuoteReason) }
            return .action(.dictate(text))

        case "untype", "take-back":
            guard let (text, unterminated) = cursor.restAsStringChecked(), !text.isEmpty else {
                return .invalid(line: line, reason: "untype needs the words to take back: untype \"and send it\"")
            }
            if unterminated { return .invalid(line: line, reason: unterminatedQuoteReason) }
            return .action(.untype(text))

        default:
            // Natural language slipped in ("Sure! Opening Safari."). Show it rather than fail.
            if first.text.first?.isLetter == true, line.contains(" ") || line.last.map({ ".!?".contains($0) }) == true {
                return .prose(line)
            }
            return .invalid(line: line, reason: "unknown command \"\(first.text)\"")
        }
    }

    /// Why a `type` or `set` line whose quote never closes is not run. Typing the part before the line
    /// break and pressing a later `key enter` would send a half-written message.
    public static let unterminatedQuoteReason = "unterminated quote: nothing was typed; close the quote and use \\n for line breaks"

    /// Words that start a sentence rather than an app name after a capitalized "Open".
    private static let sentenceStarters: Set<String> = ["the", "a", "an", "it", "this", "that", "your", "my", "up", "into"]

    /// A capitalized `Type` followed by unquoted words is a sentence the model wrote ("Type the name of the
    /// file"), not a command: two or more words, or a line ending like a sentence.
    private static func looksLikeSentence(verb: Token, rest: ArgCursor, line: String) -> Bool {
        guard verb.text.first?.isUppercase == true, let next = rest.peek(), !next.quoted else { return false }
        let remaining = rest.tokens.count - rest.index
        return remaining >= 2 || line.last.map { ".!?:".contains($0) } == true
    }

    // MARK: Commands

    private static func parseClick(_ c: inout ArgCursor, line: String, count: Int, button: MouseButton) -> ParseResult {
        guard let t = c.target() else {
            return .invalid(line: line, reason: "click needs a target like #12 or 640,400")
        }
        var count = count
        var button = button
        var mods: [KeyModifier] = []
        while let tok = c.next() {
            let w = tok.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",;"))
            switch w {
            case "double", "twice", "x2", "2x", "dbl": count = 2
            case "triple", "thrice", "x3", "3x": count = 3
            case "right", "secondary", "context": button = .right
            case "middle": button = .middle
            case "left", "primary", "once", "with", "holding", "and": break
            default:
                let parts = w.split(separator: "+").map(String.init)
                let parsed = parts.compactMap(KeyCodes.modifier(named:))
                if !parsed.isEmpty, parsed.count == parts.count {
                    for m in parsed where !mods.contains(m) { mods.append(m) }
                }
            }
        }
        return .action(.click(t, button: button, count: count, modifiers: mods))
    }

    private static func parseScroll(_ c: inout ArgCursor, line: String) -> ParseResult {
        var target = c.target()
        var dx = 0, dy = 0
        var direction: String?
        var amount: Int?
        var numbers: [Int] = []
        while !c.isAtEnd {
            // The target may also come last: "scroll down 3 at #5".
            if target == nil, let t = c.target() {
                target = t
                continue
            }
            guard let tok = c.next() else { break }
            let w = tok.text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",;"))
            switch w {
            case "up", "down", "left", "right": direction = w
            case "by", "lines", "line", "ticks", "times", "at": break
            default:
                if let n = Int(w) { numbers.append(n) }
            }
        }
        if let direction {
            amount = numbers.first.map { Int(min($0.magnitude, 100)) } ?? 5 // magnitude: abs(Int.min) traps
            let a = min(amount ?? 5, 100)
            switch direction {
            case "up": dy = -a
            case "down": dy = a
            case "left": dx = -a
            default: dx = a
            }
        } else if numbers.count >= 2 {
            dx = max(-100, min(100, numbers[0]))
            dy = max(-100, min(100, numbers[1]))
        } else if numbers.count == 1 {
            dy = max(-100, min(100, numbers[0]))
        } else {
            dy = 5
        }
        return .action(.scroll(target, dx: dx, dy: dy))
    }

    private static func parseKeys(_ c: inout ArgCursor, line: String) -> ParseResult {
        var combos: [KeyCombo] = []
        while let tok = c.next() {
            var t = tok.text
            if !tok.quoted {
                // Separators ("cmd+s, enter") are dropped, but a comma that is the key itself ("cmd+,") is kept.
                while t.hasPrefix(",") { t.removeFirst() }
                while t.hasSuffix(","), !t.hasSuffix("+,") { t.removeLast() }
                if t.isEmpty || t.lowercased() == "then" || t.lowercased() == "and" { continue }
            }
            guard let combo = KeyCodes.parseCombo(t) else {
                return .invalid(line: line, reason: "unknown key \"\(tok.text)\" (use names like cmd+shift+t, enter, tab, esc, up, f5)")
            }
            combos.append(combo)
        }
        guard !combos.isEmpty else { return .invalid(line: line, reason: "key needs at least one key, e.g. key cmd+s") }
        return .action(.key(combos))
    }

    private static func parseAnnotation(_ kind: Annotation.Kind, _ c: inout ArgCursor, line: String) -> ParseResult {
        var rect: CGRect?
        var target: Target?
        if (kind == .box || kind == .highlight || kind == .circle), let r = c.rectLiteral() {
            rect = r
        } else {
            target = c.target()
        }
        guard target != nil || rect != nil else {
            return .invalid(line: line, reason: "\(kind.rawValue) needs a target like #12, 640,400 or x,y,w,h")
        }
        let (label, color) = c.labelAndColor()
        return .action(.annotate(Annotation(kind: kind, target: target, rect: rect, label: label, color: color)))
    }

    /// `explain #12 "Title" "Text"`, also with a point or `x,y,w,h`, or without a target (words in the middle).
    private static func parseExplain(_ c: inout ArgCursor, line: String) -> ParseResult {
        let rect = c.rectLiteral()
        // `#3 #9`, `#3-#9` or `#3 to #9`: a group of elements, from one to the other.
        var target: Target?, through: Target?
        if rect == nil {
            if let ends = c.elementRange() { (target, through) = ends } else { target = c.target() }
        }
        if through == nil, case .element? = target {
            let start = c
            c.skip(words: ["-", "–", "to", "through", "and"])
            through = c.target()
            if case .element? = through {} else { (c, through) = (start, nil) }
        }
        var quoted: [String] = [], loose: [String] = [], color: String?
        while let token = c.next() {
            if token.quoted {
                let text = token.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { quoted.append(text) }
            } else if color == nil, ArgCursor.isColor(token.text) {
                color = token.text.lowercased()
            } else {
                loose.append(token.text)
            }
        }
        if quoted.isEmpty, !loose.isEmpty {
            // "Explain how this works" without a target is a sentence, not a command.
            if target == nil, rect == nil { return .prose(line) }
            quoted = [loose.joined(separator: " ")]
        }
        guard let first = quoted.first else {
            return .invalid(line: line, reason: "explain needs a target and words: explain #12 \"Open Sound\" \"Every sound setting is in here.\"")
        }
        let detail = quoted.dropFirst().joined(separator: " ")
        // One long sentence is the explanation, not a heading.
        let isSentence = detail.isEmpty && first.count > 44
        return .action(.annotate(Annotation(kind: .explain, target: target, rect: rect, label: isSentence ? nil : first,
                                            detail: isSentence ? first : (detail.isEmpty ? nil : detail), color: color, through: through)))
    }

    private static func parseNote(_ c: inout ArgCursor, line: String) -> ParseResult {
        // note "text" | note #12 "text" | note "text" #12 | note 640,400 "text"
        var target = c.target()
        var label: String?
        var color: String?
        if target == nil, let tok = c.peek(), tok.quoted {
            label = tok.text
            _ = c.next()
            target = c.target()
            let (_, col) = c.labelAndColor()
            color = col
        } else {
            let (l, col) = c.labelAndColor()
            label = l
            color = col
        }
        guard let text = label, !text.isEmpty else {
            return .invalid(line: line, reason: "note needs text: note \"Click here\" #12")
        }
        return .action(.annotate(Annotation(kind: .note, target: target, label: text, color: color)))
    }

    private static func parseDraw(_ c: inout ArgCursor, line: String) -> ParseResult {
        var points: [CGPoint] = []
        while let p = c.pointLiteral() { points.append(p); c.skip(words: ["->", "→", "to", "-"]) }
        guard points.count >= 2 else {
            return .invalid(line: line, reason: "draw needs at least two points: draw 100,100 200,150 300,100")
        }
        let (label, color) = c.labelAndColor()
        return .action(.annotate(Annotation(kind: .path, points: points, label: label, color: color)))
    }

    // MARK: Tokenizer

    struct Token: Equatable {
        var text: String
        var quoted: Bool
        /// Offset (in Characters) of the token's first character in the line.
        var offset: Int
        /// A quoted token whose closing quote never came: it took the rest of the line.
        var unterminated = false
    }

    static func tokenize(_ line: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(line)
        var i = 0
        let openQuotes: [Character: Character] = ["\"": "\"", "“": "”", "„": "“", "«": "»"]
        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace { i += 1; continue }
            if let close = openQuotes[ch] {
                let start = i
                i += 1
                var s = ""
                var closed = false
                while i < chars.count {
                    let c = chars[i]
                    if c == "\\", i + 1 < chars.count {
                        let n = chars[i + 1]
                        switch n {
                        case "n": s.append("\n")
                        case "t": s.append("\t")
                        case "r": s.append("\r")
                        case "\\": s.append("\\")
                        case "\"": s.append("\"")
                        case "”", "“": s.append(n)
                        default: s.append("\\"); s.append(n)
                        }
                        i += 2
                        continue
                    }
                    if c == close || (close != "\"" && c == "\"") || (ch == "\"" && c == "\"") {
                        closed = true
                        i += 1
                        break
                    }
                    s.append(c)
                    i += 1
                }
                // An unterminated quote takes the rest of the line; text commands refuse it.
                tokens.append(Token(text: s, quoted: true, offset: start, unterminated: !closed))
                continue
            }
            let start = i
            var s = ""
            while i < chars.count, !chars[i].isWhitespace {
                s.append(chars[i])
                i += 1
            }
            tokens.append(Token(text: s, quoted: false, offset: start))
        }
        return tokens
    }

    // MARK: Argument cursor

    struct ArgCursor {
        let line: String
        let tokens: [Token]
        var index = 0

        init(line: String, tokens: [Token]) {
            self.line = line
            self.tokens = tokens
        }

        var isAtEnd: Bool { index >= tokens.count }

        func peek(_ offset: Int = 0) -> Token? {
            let i = index + offset
            return i < tokens.count ? tokens[i] : nil
        }

        mutating func next() -> Token? {
            guard index < tokens.count else { return nil }
            defer { index += 1 }
            return tokens[index]
        }

        mutating func skip(words: Set<String>) {
            while let t = peek(), !t.quoted, words.contains(t.text.lowercased()) { index += 1 }
        }

        /// `#12` or a point literal.
        mutating func target() -> Target? {
            guard let t = peek(), !t.quoted else { return nil }
            var text = t.text
            if text.hasPrefix("#") {
                text = String(text.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ",;:.)]"))
                if let id = Int(text), id >= 0, text.count <= 5 {
                    index += 1
                    return .element(id)
                }
                return nil
            }
            if text.hasPrefix("[") && text.hasSuffix("]"), let id = Int(text.dropFirst().dropLast()) {
                index += 1
                return .element(id)
            }
            if let p = pointLiteral() { return .point(p) }
            return nil
        }

        /// `#3-#9` in one token.
        mutating func elementRange() -> (Target, Target)? {
            guard let t = peek(), !t.quoted, t.text.hasPrefix("#") else { return nil }
            let ends = t.text.split(whereSeparator: { "-–".contains($0) }).map { $0.hasPrefix("#") ? $0.dropFirst() : $0 }
            guard ends.count == 2, let first = Int(ends[0]), let last = Int(ends[1]) else { return nil }
            index += 1
            return (.element(first), .element(last))
        }

        /// `640,412` / `@640,412` / `(640,412)` / `640, 412`.
        mutating func pointLiteral() -> CGPoint? {
            guard let t = peek(), !t.quoted else { return nil }
            let nums = Self.numbers(in: t.text)
            if nums.count == 2, t.text.contains(",") {
                index += 1
                return CGPoint(x: nums[0], y: nums[1])
            }
            // "640," "412"
            if nums.count == 1, t.text.hasSuffix(","), let n = peek(1), !n.quoted {
                let more = Self.numbers(in: n.text)
                if more.count == 1 {
                    index += 2
                    return CGPoint(x: nums[0], y: more[0])
                }
            }
            return nil
        }

        /// `x,y,w,h` in one token (or split by spaces after commas).
        mutating func rectLiteral() -> CGRect? {
            guard let t = peek(), !t.quoted else { return nil }
            var nums = Self.numbers(in: t.text)
            var consumed = 1
            while nums.count < 4, let n = peek(consumed), !n.quoted, (peek(consumed - 1)?.text.hasSuffix(",") ?? false) {
                let more = Self.numbers(in: n.text)
                guard !more.isEmpty else { break }
                nums += more
                consumed += 1
            }
            guard nums.count == 4, t.text.contains(",") else { return nil }
            index += consumed
            return CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3])
        }

        /// Milliseconds from `500`, `500ms`, `0.5s`, `2s`, `1.5 s`.
        mutating func duration() -> Int? {
            guard let t = peek(), !t.quoted else { return nil }
            let w = t.text.lowercased()
            var value: Double?
            var unitSeconds = false
            if w.hasSuffix("ms") {
                value = Double(w.dropLast(2))
            } else if w.hasSuffix("s"), let v = Double(w.dropLast()) {
                value = v
                unitSeconds = true
            } else if let v = Double(w) {
                value = v
                if let u = peek(1)?.text.lowercased(), ["s", "sec", "secs", "second", "seconds"].contains(u) {
                    unitSeconds = true
                    index += 1
                } else if let u = peek(1)?.text.lowercased(), u == "ms" {
                    index += 1
                }
            }
            guard let v = value, v.isFinite else { return nil }
            index += 1
            let day = 86_400_000.0 // Beyond a day is a mistake, and Int(1e19) traps.
            return Int(max(-day, min(day, unitSeconds ? v * 1000 : v)).rounded())
        }

        /// The remaining text: the first quoted token if it comes next, otherwise the raw rest of the line
        /// (with single quotes or backticks around it removed and the same escapes as quoted strings).
        mutating func restAsString() -> String? {
            guard let t = peek() else { return nil }
            if t.quoted {
                index += 1
                return t.text
            }
            let chars = Array(line)
            let start = min(t.offset, chars.count)
            index = tokens.count
            let rest = String(chars[start...]).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : Self.unescape(Self.stripEnclosingQuotes(rest))
        }

        /// `restAsString()`, and whether its text came from a quote that was never closed.
        mutating func restAsStringChecked() -> (String, unterminated: Bool)? {
            let unterminated = peek().map { $0.quoted && $0.unterminated } ?? false
            return restAsString().map { ($0, unterminated) }
        }

        /// `'text'`, `‘text’` or `` `text` `` → `text`.
        static func stripEnclosingQuotes(_ s: String) -> String {
            let pairs: [Character: Character] = ["'": "'", "‘": "’", "`": "`"]
            guard s.count >= 2, let first = s.first, let last = s.last, pairs[first] == last else { return s }
            return String(s.dropFirst().dropLast())
        }

        /// `\n`, `\t`, `\r`, `\\` and `\"` as in quoted strings; other backslashes are kept.
        static func unescape(_ s: String) -> String {
            guard s.contains("\\") else { return s }
            var out = ""
            var pendingBackslash = false
            for ch in s {
                if pendingBackslash {
                    pendingBackslash = false
                    switch ch {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    case "\\", "\"": out.append(ch)
                    default: out.append("\\"); out.append(ch)
                    }
                } else if ch == "\\" {
                    pendingBackslash = true
                } else {
                    out.append(ch)
                }
            }
            if pendingBackslash { out.append("\\") }
            return out
        }

        /// Remaining tokens split into a label (quoted or loose words) and an optional color.
        mutating func labelAndColor() -> (String?, String?) {
            var label: String?
            var words: [String] = []
            var color: String?
            while let t = next() {
                if t.quoted {
                    if label == nil { label = t.text } else { words.append(t.text) }
                } else if color == nil, Self.isColor(t.text) {
                    color = t.text.lowercased()
                } else if !["in", "with", "color", "colour", "labeled", "labelled", "saying"].contains(t.text.lowercased()) {
                    words.append(t.text)
                }
            }
            if label == nil, !words.isEmpty { label = words.joined(separator: " ") }
            return (label, color)
        }

        static let colorNames: Set<String> = [
            "red", "orange", "yellow", "green", "blue", "purple", "pink", "white", "black",
            "gray", "grey", "cyan", "teal", "indigo", "brown", "mint",
        ]

        static func isColor(_ s: String) -> Bool {
            let w = s.lowercased()
            if colorNames.contains(w) { return true }
            if w.hasPrefix("#"), w.count == 7 {
                let hex = w.dropFirst()
                return hex.allSatisfy(\.isHexDigit) && hex.contains(where: \.isLetter)
            }
            return false
        }

        static func numbers(in s: String) -> [CGFloat] {
            let cleaned = s.trimmingCharacters(in: CharacterSet(charactersIn: "@()[]"))
            return cleaned.split(separator: ",", omittingEmptySubsequences: true).compactMap { part -> CGFloat? in
                let p = part.trimmingCharacters(in: CharacterSet(charactersIn: " ;)("))
                // Far outside any screen, or nan/inf, would trap later in Int(x.rounded()).
                return Double(p).flatMap { $0.isFinite && abs($0) <= 100_000 ? CGFloat($0) : nil }
            }
        }
    }
}

/// Splits a streaming reply into lines and parses each complete line as soon as it arrives,
/// so actions can run while the model is still writing.
public struct StreamingActionParser: Sendable {
    private var buffer = ""
    private var markupLines = 0

    /// How many lines since the last call were tool-call markup. A model without tools that starts on these
    /// can repeat them for a long time.
    public mutating func takeMarkupLines() -> Int {
        defer { markupLines = 0 }
        return markupLines
    }

    public init() {}

    /// Feed a text delta; returns results for every line completed by it.
    public mutating func feed(_ chunk: String) -> [ParseResult] {
        buffer += chunk
        // The buffer holds no newline before this chunk, so a chunk without one completes nothing: skipping
        // the scan keeps a long line from being rescanned on every delta.
        guard chunk.contains(where: \.isNewline) else { return [] }
        var results: [ParseResult] = []
        while let nl = buffer.firstIndex(where: { $0.isNewline }) {
            let line = String(buffer[..<nl])
            buffer.removeSubrange(...nl)
            if ActionParser.isMarkup(line) { markupLines += 1 }
            if let r = ActionParser.parse(line: line) { results.append(r) }
        }
        return results
    }

    /// Parse whatever is left (the last line usually has no trailing newline).
    public mutating func finish() -> [ParseResult] {
        defer { buffer = "" }
        guard let r = ActionParser.parse(line: buffer) else { return [] }
        return [r]
    }

    public mutating func reset() { buffer = "" }

    /// Text received but not yet terminated by a newline.
    public var pending: String { buffer }
}

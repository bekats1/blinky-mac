import CoreGraphics

/// A part of the window that holds other things: a sidebar, a list, a toolbar, a panel.
public struct ScreenArea: Sendable, Equatable {
    /// The visible part, in Quartz global points.
    public var frame: CGRect
    /// Raw AX role, e.g. "AXScrollArea".
    public var role: String
    public var label: String

    public init(frame: CGRect, role: String, label: String = "") {
        self.frame = frame
        self.role = role
        self.label = label
    }
}

/// Where the parts of a window really are, so an explanation of one lights up that part and not a guess at it.
public enum ScreenAreas {
    /// Areas listed on one `<screen>`.
    public static let limit = 16
    /// Smaller parts (single cards, fields) are elements, not areas.
    private static let minimumShare: CGFloat = 0.02
    private static let wholeWindowShare: CGFloat = 0.95

    /// The areas worth naming: the biggest ones, each place once, in reading order.
    public static func choose(_ found: [ScreenArea], window: CGRect) -> [ScreenArea] {
        let whole = window.width * window.height
        guard whole > 0 else { return [] }
        var kept: [ScreenArea] = []
        let sized = found.enumerated().filter {
            let share = area($0.element.frame) / whole
            return share >= minimumShare && share < wholeWindowShare && min($0.element.frame.width, $0.element.frame.height) >= 20
        }
        for (_, candidate) in sized.sorted(by: { (area($0.element.frame), $1.offset) > (area($1.element.frame), $0.offset) }) {
            if let same = kept.firstIndex(where: { overlap($0.frame, candidate.frame) > 0.92 }) {
                // A wrapper and its content: one place, with whichever name there is.
                if kept[same].label.isEmpty { kept[same].label = candidate.label }
                if kept[same].role == "AXGroup" { kept[same].role = candidate.role }
            } else if kept.count < limit {
                kept.append(candidate)
            }
        }
        return kept.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    /// What a hand-written rectangle most likely means: the area or element it nearly covers. nil when nothing
    /// is close, so a rectangle around something the app doesn't report stays as written.
    public static func match(_ rect: CGRect, in frames: [CGRect]) -> CGRect? {
        let best = frames.map { (frame: $0, overlap: overlap($0, rect)) }.max { $0.overlap < $1.overlap }
        return best.flatMap { $0.overlap >= 0.6 ? $0.frame : nil }
    }

    /// The control a point lies on: the smallest one, unless it is as big as a panel.
    public static func control(at point: CGPoint, in frames: [CGRect]) -> CGRect? {
        frames.filter { $0.contains(point) && $0.width <= 420 && $0.height <= 140 }.min { area($0) < area($1) }
    }

    /// The part of an element that can be seen now. `seen` is the visible part when the screen was read and `full`
    /// its whole frame then; `live` is its whole frame now. An element cut off by its scroll area stays cut off.
    public static func visiblePart(of live: CGRect, full: CGRect, seen: CGRect, clip: CGRect) -> CGRect {
        guard !near(full, seen) else { return live }
        if near(live, full) { return seen }
        let visible = live.intersection(clip)
        return visible.isNull || visible.width < 1 || visible.height < 1 ? live : visible
    }

    /// `areas (x,y,w,h): 0,40,220,700 list "Notes"; …`, in canvas pixels, or nil without any.
    static func line(_ areas: [ScreenArea], canvas: Canvas) -> String? {
        guard !areas.isEmpty else { return nil }
        return "areas (x,y,w,h): " + areas.map { area in
            let r = canvas.toCanvas(area.frame)
            var text = [r.minX, r.minY, r.width, r.height].map { "\(Int($0.rounded()))" }.joined(separator: ",")
            if area.role != "AXGroup", area.role != "AXUnknown" { text += " " + ObservationFormatter.roleName(area.role) }
            let label = ObservationFormatter.clean(area.label, max: 40)
            return label.isEmpty ? text : text + " \"\(label)\""
        }.joined(separator: "; ")
    }

    /// Shared surface as a share of both together: 1 for the same rectangle.
    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = area(a.intersection(b)), all = area(a) + area(b) - shared
        return all > 0 ? shared / all : 0
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    private static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1.5 && abs(a.minY - b.minY) < 1.5 && abs(a.maxX - b.maxX) < 1.5 && abs(a.maxY - b.maxY) < 1.5
    }
}

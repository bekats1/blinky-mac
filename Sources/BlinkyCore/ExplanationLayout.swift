import CoreGraphics

/// Finds room on the screen for the words of an explanation, and draws the line from them to what they are about.
/// Everything is in points with y downward.
public enum ExplanationLayout {
    public struct Place: Equatable, Sendable {
        public var frame: CGRect
        /// No room beside it (it fills most of the screen): the words lie on top and need a surface of their own.
        public var coversTarget: Bool
    }

    public struct Arrow: Equatable, Sendable {
        public var start: CGPoint
        public var control: CGPoint
        public var end: CGPoint
    }

    /// - Parameters:
    ///   - gap: The distance to keep from the target; an arrow needs more of it than a label.
    ///   - taken: What the words must not cover, such as earlier steps and Blinky himself.
    public static func place(_ size: CGSize, near target: CGRect, gap: CGFloat, avoiding taken: [CGRect], in screen: CGRect,
                             margin: CGFloat = 16) -> Place {
        let room = screen.insetBy(dx: margin, dy: margin)
        func clamped(_ frame: CGRect) -> CGRect {
            var frame = frame
            frame.origin.x = min(max(frame.minX, room.minX), max(room.minX, room.maxX - frame.width))
            frame.origin.y = min(max(frame.minY, room.minY), max(room.minY, room.maxY - frame.height))
            return frame
        }
        let keepClear = target.insetBy(dx: -min(gap, 14), dy: -min(gap, 14))
        let centers: [CGPoint] = {
            let dx = target.width / 2 + gap + size.width / 2, dy = target.height / 2 + gap + size.height / 2
            let x = target.midX, y = target.midY
            var all = [CGPoint(x: x + dx, y: y), CGPoint(x: x - dx, y: y), CGPoint(x: x, y: y + dy), CGPoint(x: x, y: y - dy)]
            // Beside it but shifted, then around the corners.
            for shift in [0.6, -0.6, 1.2, -1.2, 2, -2] as [CGFloat] {
                all += [CGPoint(x: x + dx, y: y + shift * size.height), CGPoint(x: x - dx, y: y + shift * size.height),
                        CGPoint(x: x + shift * size.width, y: y + dy), CGPoint(x: x + shift * size.width, y: y - dy)]
            }
            // Anywhere, when everything close is taken.
            for column in 0..<7 {
                for row in 0..<9 {
                    all.append(CGPoint(x: room.minX + room.width * (CGFloat(column) + 0.5) / 7,
                                       y: room.minY + room.height * (CGFloat(row) + 0.5) / 9))
                }
            }
            return all
        }()

        var best: (frame: CGRect, cost: CGFloat)?
        for (index, center) in centers.enumerated() {
            let frame = clamped(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height))
            guard !frame.intersects(keepClear) else { continue }
            let overlap = taken.reduce(CGFloat(0)) { $0 + area($1.insetBy(dx: -10, dy: -10).intersection(frame)) }
            let away = abs(distance(frame, target) - gap)
            // The middle of the screen reads better than its edges; earlier candidates win a draw.
            let offCenter = hypot(frame.midX - screen.midX, frame.midY - screen.midY) / max(1, hypot(screen.width, screen.height))
            let cost = overlap * 10 + away + offCenter * 90 + CGFloat(index) * 0.5
            if best == nil || cost < best!.cost { best = (frame, cost) }
        }
        if let best { return Place(frame: best.frame.integral, coversTarget: false) }
        let visible = target.intersection(room)
        let frame = clamped(CGRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 40, width: size.width, height: size.height))
        return Place(frame: frame.integral, coversTarget: true)
    }

    /// A gently bent arrow from the words to just outside `target`; nil when they are too close for one.
    public static func arrow(from words: CGRect, to target: CGRect, gap: CGFloat = 8) -> Arrow? {
        let outside = target.insetBy(dx: -gap, dy: -gap)
        let box = words.insetBy(dx: -10, dy: -8)
        // Leave from the side that faces the target, level with it where possible.
        let start = nearest(in: box, to: CGPoint(x: target.midX, y: target.midY))
        let end = nearest(in: outside, to: start)
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 22, !box.intersects(outside) else { return nil }
        let bend = min(34, length * 0.22) * (dx * dy >= 0 ? -1 : 1)
        let control = CGPoint(x: start.x + dx / 2 - dy / length * bend, y: start.y + dy / 2 + dx / length * bend)
        return Arrow(start: start, control: control, end: end)
    }

    /// For targets under each other, such as the rows of a sidebar: the words in one column beside them, in the same
    /// order. nil when the targets aren't a list or the column doesn't fit.
    public static func column(_ sizes: [CGSize], beside targets: [CGRect], avoiding taken: CGRect, in screen: CGRect,
                              margin: CGFloat = 28, spacing: CGFloat = 20) -> [CGRect]? {
        guard targets.count > 2, targets.count == sizes.count else { return nil }
        let all = targets.reduce(CGRect.null) { $0.union($1) }
        // How much of their width they share. Not a CGRect: its width is never negative.
        let shared = (targets.map(\.maxX).min() ?? 0) - (targets.map(\.minX).max() ?? 0)
        guard targets.allSatisfy({ shared > $0.width * 0.4 }) else { return nil }
        let order = targets.indices.sorted { targets[$0].midY < targets[$1].midY }
        guard zip(order, order.dropFirst()).allSatisfy({ targets[$0].midY + 4 < targets[$1].midY }) else { return nil }

        let width = sizes.map(\.width).max() ?? 0, room = screen.insetBy(dx: margin, dy: margin)
        let gap: CGFloat = 92
        var x = all.maxX + gap
        let isRight = x + width <= room.maxX
        if !isRight { x = all.minX - gap - width }
        guard x >= room.minX else { return nil }
        let height = sizes.reduce(0) { $0 + $1.height } + spacing * CGFloat(sizes.count - 1)
        let top = taken.maxX > x && taken.minX < x + width ? max(room.minY, taken.maxY + spacing) : room.minY
        guard top + height <= room.maxY else { return nil }
        var y = min(max(all.midY - height / 2, top), room.maxY - height)
        var frames = [CGRect](repeating: .zero, count: sizes.count)
        for index in order {
            frames[index] = CGRect(x: isRight ? x : x + width - sizes[index].width, y: y, width: sizes[index].width, height: sizes[index].height).integral
            y += sizes[index].height + spacing
        }
        return frames
    }

    /// An arrow between a column of words and its target: it leaves and arrives sideways, so neighbors don't cross.
    public static func sidewaysArrow(from words: CGRect, to target: CGRect, gap: CGFloat = 8) -> Arrow {
        let isRight = words.midX > target.midX
        let start = CGPoint(x: isRight ? words.minX - 12 : words.maxX + 12, y: words.midY)
        let end = CGPoint(x: isRight ? target.maxX + gap : target.minX - gap, y: target.midY)
        return Arrow(start: start, control: CGPoint(x: end.x + (start.x - end.x) * 0.55, y: end.y), end: end)
    }

    /// The point of the rectangle's edge closest to `point`, kept off its corners.
    static func nearest(in rect: CGRect, to point: CGPoint) -> CGPoint {
        let inset = CGSize(width: min(14, rect.width / 2), height: min(12, rect.height / 2))
        var p = CGPoint(x: min(max(point.x, rect.minX + inset.width), rect.maxX - inset.width),
                        y: min(max(point.y, rect.minY + inset.height), rect.maxY - inset.height))
        let beyondX = max(rect.minX - point.x, point.x - rect.maxX), beyondY = max(rect.minY - point.y, point.y - rect.maxY)
        if beyondX >= beyondY { p.x = point.x < rect.midX ? rect.minX : rect.maxX } else { p.y = point.y < rect.midY ? rect.minY : rect.maxY }
        return p
    }

    static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(max(a.minX - b.maxX, b.minX - a.maxX, 0), max(a.minY - b.maxY, b.minY - a.maxY, 0))
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    /// Seconds to leave a step on screen when nobody reads it aloud.
    public static func readingTime(_ text: String) -> Double {
        let words = text.split(whereSeparator: \.isWhitespace).count
        return min(9, max(2.2, 1.2 + Double(words) / 3))
    }

    /// How long a finished explanation stays.
    public static func lingering(steps: Int) -> Double { min(40, 10 + Double(steps) * 5) }
}

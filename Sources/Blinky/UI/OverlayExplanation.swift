import AppKit
import BlinkyCore
import QuartzCore

/// Blinky's explanations on the screen: everything dims except what he is talking about, which gets a glowing
/// outline, and the words are written straight onto the screen with a bent arrow to it. Several steps are
/// numbered; the light glides from one to the next, and at the end they can all be read together.
///
/// Builds layers only, in Quartz global points (y down). `OverlayController` puts them on the screens.
@MainActor
enum OverlayExplanation {
    struct Step {
        var number: Int
        /// What is lit up; nil when the words stand alone.
        var target: CGRect?
        var title: String?
        var detail: String?
        var color: NSColor
        var words: CGRect
        var coversTarget: Bool
        var alignment: CATextLayerAlignmentMode
        var arrow: ExplanationLayout.Arrow?

        var hole: CGRect? { target.map { OverlayExplanation.hole(for: $0) } }

        /// Everything it draws, for choosing the screens.
        var bounds: CGRect { (hole?.insetBy(dx: -40, dy: -40) ?? .null).union(words.insetBy(dx: -24, dy: -24)) }
    }

    /// The layers of one step on one screen.
    struct Layers {
        let group: CALayer
        let badge: CALayer?
    }

    static let dimming: Float = 0.6
    private static let maxWidth: CGFloat = 330
    private static let lineGap: CGFloat = 5
    private static let cardPadding: CGFloat = 16
    private static let titleFont = rounded(size: 23, weight: .bold)
    private static let detailFont = rounded(size: 16.5, weight: .medium)

    private static func rounded(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    nonisolated static func hole(for target: CGRect) -> CGRect { target.insetBy(dx: -7, dy: -6) }

    // MARK: - Planning

    /// - Parameter taken: Earlier words and targets, and Blinky's island.
    static func plan(_ annotation: ResolvedAnnotation, number: Int, taken: [CGRect], screen: CGRect) -> Step {
        func clean(_ text: String?) -> String? {
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
            return text?.isEmpty == false ? text : nil
        }
        let title = clean(annotation.label), detail = clean(annotation.detail)
        // A control that hangs over the edge of the screen is lit where it can be seen.
        let target = annotation.rect.flatMap { rect in
            let visible = rect.intersection(screen.insetBy(dx: 8, dy: 6))
            return visible.isNull || visible.width < 2 || visible.height < 2 ? nil : visible
        }
        let step = Step(number: number, target: target, title: title, detail: detail, color: annotation.color ?? Brand.accent,
                        words: .zero, coversTarget: false, alignment: .center, arrow: nil)
        return arrange(step, avoiding: taken, on: screen)
    }

    /// Puts the words of `step` where there is room, and draws the arrow.
    static func arrange(_ step: Step, avoiding taken: [CGRect], on screen: CGRect) -> Step {
        var step = step
        let titleSize = size(of: step.title, font: titleFont), detailSize = size(of: step.detail, font: detailFont)
        let size = CGSize(width: max(titleSize.width, detailSize.width),
                          height: titleSize.height + detailSize.height + (step.title != nil && step.detail != nil ? lineGap : 0))
        guard let target = step.target else {
            step.words = CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height).integral
            return step
        }
        let place = ExplanationLayout.place(size, near: hole(for: target), gap: 62, avoiding: taken, in: screen, margin: 28)
        step.words = place.frame
        step.coversTarget = place.coversTarget
        step.alignment = place.coversTarget ? .center : place.frame.minX >= target.maxX ? .left : place.frame.maxX <= target.minX ? .right : .center
        step.arrow = place.coversTarget ? nil : ExplanationLayout.arrow(from: step.words, to: hole(for: target))
        return step
    }

    /// With all the targets known, the words can keep clear of every one of them. nil when they do already.
    static func rearranged(_ steps: [Step], island: CGRect, on screen: CGRect) -> [Step]? {
        func collisions(_ steps: [Step]) -> Int {
            steps.indices.reduce(0) { sum, i in
                sum + steps.indices.filter { j in
                    j != i && (steps[j].hole.map(steps[i].words.intersects) == true || (j > i && steps[j].words.intersects(steps[i].words)))
                }.count
            }
        }
        let before = collisions(steps)
        guard before > 0 else { return nil }
        var next = steps
        let holes = steps.compactMap(\.hole)
        if holes.count == steps.count,
           let frames = ExplanationLayout.column(steps.map(\.words.size), beside: holes, avoiding: island, in: screen) {
            for index in steps.indices {
                next[index].words = frames[index]
                next[index].coversTarget = false
                next[index].alignment = frames[index].minX > holes[index].midX ? .left : .right
                next[index].arrow = ExplanationLayout.sidewaysArrow(from: frames[index], to: holes[index])
            }
            return next
        }
        var placed: [CGRect] = []
        // From top to bottom, so that the arrows don't cross.
        for index in steps.indices.sorted(by: { (steps[$0].target?.midY ?? 0, steps[$0].target?.midX ?? 0) < (steps[$1].target?.midY ?? 0, steps[$1].target?.midX ?? 0) }) {
            let others = steps.indices.filter { $0 != index }.compactMap { steps[$0].hole }
            next[index] = arrange(steps[index], avoiding: others + placed + [island], on: screen)
            placed.append(next[index].words)
        }
        return collisions(next) < before ? next : nil
    }

    /// As narrow as the text can be without another line, so no word is left alone on the last one.
    private static func size(of text: String?, font: NSFont) -> CGSize {
        guard let text else { return .zero }
        let string = NSAttributedString(string: text, attributes: [.font: font])
        func measure(_ width: CGFloat) -> CGSize {
            string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).size
        }
        var best = measure(maxWidth)
        var width = best.width
        while width > 120 {
            width -= 8
            let narrower = measure(width)
            guard narrower.height <= best.height + 0.5, narrower.width <= width else { break }
            best = narrower
        }
        // CATextLayer sets lines slightly wider than measured.
        return CGSize(width: ceil(best.width) + 4, height: ceil(best.height) + 2)
    }

    // MARK: - The dimmed screen

    /// The dark sheet over `screen` with its lights cut out. The same number of `holes` always gives the same kind
    /// of path, so that Core Animation can slide the light from one place to another.
    static func dimPath(screen: CGRect, holes: [CGRect]) -> CGPath {
        let path = CGMutablePath()
        path.addRect(screen)
        for hole in holes {
            let radius = max(0.5, min(12, hole.width / 2 - 0.5, hole.height / 2 - 0.5))
            path.addRoundedRect(in: hole, cornerWidth: radius, cornerHeight: radius)
        }
        return path
    }

    static func dimLayer(screen: CGRect, holes: [CGRect], scale: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = .zero
        layer.path = dimPath(screen: screen, holes: holes)
        layer.fillRule = .evenOdd
        layer.fillColor = NSColor(srgbRed: 0.02, green: 0.02, blue: 0.05, alpha: 1).cgColor
        layer.opacity = dimming
        layer.contentsScale = scale
        return layer
    }

    // MARK: - A step

    /// - Parameter screen: Keeps the number inside when the target sits in a corner.
    static func layers(for step: Step, on screen: CGRect, scale: CGFloat, animated: Bool) -> Layers {
        let group = CALayer()
        group.frame = .zero
        let now = CACurrentMediaTime()
        var badge: CALayer?

        if let hole = step.hole {
            let ring = outline(of: hole, color: step.color, scale: scale)
            group.addSublayer(ring)
            if animated {
                draw(ring, for: 0.5, after: 0.12, now: now)
                group.addSublayer(pulse(around: hole, color: step.color, scale: scale, now: now + 0.6))
            }
            let label = number(step.number, color: step.color, scale: scale)
            let room = screen.insetBy(dx: 16, dy: 16)
            label.position = CGPoint(x: min(max(hole.minX + 2, room.minX), room.maxX), y: min(max(hole.minY + 2, room.minY), room.maxY))
            label.opacity = 0
            badge = label
        }
        if let arrow = step.arrow {
            let (shaft, head) = self.arrow(arrow, scale: scale)
            group.addSublayer(shaft)
            group.addSublayer(head)
            if animated {
                draw(shaft, for: 0.38, after: 0.42, now: now)
                draw(head, for: 0.16, after: 0.74, now: now)
            }
        }

        let words = CALayer()
        words.frame = step.words
        if step.coversTarget {
            let card = CALayer()
            card.frame = CGRect(origin: .zero, size: step.words.size).insetBy(dx: -cardPadding, dy: -cardPadding + 3)
            card.backgroundColor = NSColor.black.withAlphaComponent(0.86).cgColor
            card.cornerRadius = 20
            card.cornerCurve = .continuous
            words.addSublayer(card)
            if animated { OverlayDrawing.fadeIn(card, duration: 0.25, delay: 0.1, now: now) }
        }
        var y: CGFloat = 0
        for (text, font, alpha, delay) in [(step.title, titleFont, 1.0, 0.2), (step.detail, detailFont, 0.9, 0.5)] {
            guard let text else { continue }
            let height = size(of: text, font: font).height
            let line = OverlayDrawing.textLayer(text, font: font, color: .white.withAlphaComponent(alpha), wrapped: true, scale: scale)
            line.truncationMode = .none
            line.alignmentMode = step.alignment
            line.frame = CGRect(x: 0, y: y, width: step.words.width, height: height)
            line.shadowColor = NSColor.black.cgColor
            line.shadowOpacity = 0.55
            line.shadowRadius = 5
            line.shadowOffset = .zero
            words.addSublayer(line)
            if animated { write(line, for: min(0.9, 0.3 + Double(text.count) * 0.008), after: delay, now: now) }
            y += height + lineGap
        }
        group.addSublayer(words)
        if let badge { group.addSublayer(badge) }
        return Layers(group: group, badge: badge)
    }

    private static func outline(of hole: CGRect, color: NSColor, scale: CGFloat) -> CAShapeLayer {
        let radius = max(0.5, min(12, hole.width / 2 - 0.5, hole.height / 2 - 0.5))
        let ring = stroke(CGPath(roundedRect: hole, cornerWidth: radius, cornerHeight: radius, transform: nil), color: color, width: 3, scale: scale)
        ring.shadowColor = color.cgColor
        ring.shadowOpacity = 0.9
        ring.shadowRadius = 9
        ring.shadowOffset = .zero
        return ring
    }

    private static func arrow(_ arrow: ExplanationLayout.Arrow, scale: CGFloat) -> (shaft: CAShapeLayer, head: CAShapeLayer) {
        let shaft = CGMutablePath()
        shaft.move(to: arrow.start)
        shaft.addQuadCurve(to: arrow.end, control: arrow.control)
        let angle = atan2(arrow.control.y - arrow.end.y, arrow.control.x - arrow.end.x)
        let head = CGMutablePath()
        head.addLines(between: [0.5, 0, -0.5].map { (spread: CGFloat) in
            spread == 0 ? arrow.end : CGPoint(x: arrow.end.x + cos(angle + spread) * 13, y: arrow.end.y + sin(angle + spread) * 13)
        })
        return (stroke(shaft, color: .white, width: 3, scale: scale), stroke(head, color: .white, width: 3, scale: scale))
    }

    private static func stroke(_ path: CGPath, color: NSColor, width: CGFloat, scale: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = .zero
        layer.path = path
        layer.fillColor = nil
        layer.strokeColor = color.cgColor
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.contentsScale = scale
        return layer
    }

    private static func number(_ value: Int, color: NSColor, scale: CGFloat) -> CALayer {
        let side: CGFloat = 27
        let badge = CALayer()
        badge.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        badge.backgroundColor = color.cgColor
        badge.cornerRadius = side / 2
        badge.borderColor = NSColor.white.cgColor
        badge.borderWidth = 2
        let font = rounded(size: 15, weight: .heavy)
        let height = ceil(font.ascender - font.descender + font.leading)
        let label = OverlayDrawing.textLayer("\(value)", font: font, color: OverlayDrawing.legibleTextColor(on: color), wrapped: false, scale: scale)
        label.alignmentMode = .center
        label.frame = CGRect(x: 0, y: (side - height) / 2, width: side, height: height)
        badge.addSublayer(label)
        return badge
    }

    // MARK: - Motion

    private static func add(_ animation: CABasicAnimation, to layer: CALayer, for duration: Double, after delay: Double, now: CFTimeInterval, key: String) {
        animation.duration = duration
        animation.beginTime = now + delay
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.6, 0.2, 1)
        layer.add(animation, forKey: key)
    }

    private static func draw(_ layer: CAShapeLayer, for duration: Double, after delay: Double, now: CFTimeInterval) {
        let trace = CABasicAnimation(keyPath: "strokeEnd")
        trace.fromValue = 0
        trace.toValue = 1
        add(trace, to: layer, for: duration, after: delay, now: now, key: "draw")
        // A round cap shows as a dot before the line starts.
        OverlayDrawing.fadeIn(layer, duration: 0.05, delay: delay, now: now)
    }

    /// The words appear from left to right, as if written.
    private static func write(_ line: CALayer, for duration: Double, after delay: Double, now: CFTimeInterval) {
        let mask = CAGradientLayer()
        mask.frame = line.bounds.insetBy(dx: -12, dy: -12)
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        mask.locations = [0, 1, 1.3]
        line.mask = mask
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.4, -0.3, 0]
        sweep.toValue = [0, 1, 1.3]
        add(sweep, to: mask, for: duration, after: delay, now: now, key: "write")
    }

    /// Two soft waves leave the outline: "here".
    private static func pulse(around hole: CGRect, color: NSColor, scale: CGFloat, now: CFTimeInterval) -> CALayer {
        let wave = outline(of: CGRect(origin: .zero, size: hole.size), color: color, scale: scale)
        wave.bounds = CGRect(origin: .zero, size: hole.size)
        wave.position = CGPoint(x: hole.midX, y: hole.midY)
        wave.opacity = 0
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = CATransform3DIdentity
        grow.toValue = CATransform3DMakeScale(1 + 34 / max(34, hole.width), 1 + 34 / max(34, hole.height), 1)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.7
        fade.toValue = 0
        let both = CAAnimationGroup()
        both.animations = [grow, fade]
        both.duration = 1.1
        both.repeatCount = 2
        both.beginTime = now
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        wave.add(both, forKey: "pulse")
        return wave
    }

    static func pop(_ badge: CALayer, animated: Bool, delay: Double = 0) {
        guard badge.opacity == 0 else { return }
        badge.opacity = 1
        guard animated else { return }
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.2
        spring.toValue = 1
        spring.damping = 13
        spring.stiffness = 260
        spring.duration = spring.settlingDuration
        spring.beginTime = CACurrentMediaTime() + delay
        spring.fillMode = .backwards
        badge.add(spring, forKey: "pop")
        OverlayDrawing.fadeIn(badge, duration: 0.12, delay: delay, now: CACurrentMediaTime())
    }
}

// MARK: - On the screens

/// The explanation that is showing, on every screen it touches.
@MainActor
final class OverlayExplanationStage {
    /// One screen to draw on.
    struct Surface {
        var frame: CGRect
        var scale: CGFloat
        var container: CALayer
    }

    private(set) var steps: [OverlayExplanation.Step] = []
    private var layers: [[OverlayExplanation.Layers]] = []
    private var island = CGRect.zero
    private var home = CGRect.zero
    private var dims: [(layer: CAShapeLayer, frame: CGRect)] = []
    /// Steps of the same task keep counting after the screen has changed.
    private var count = 0
    private var isFinished = false

    var isEmpty: Bool { steps.isEmpty }

    func startOver() { count = 0 }

    func add(_ annotation: ResolvedAnnotation, screen: CGRect, island: CGRect, on surfaces: [Surface], animated: Bool) {
        count += 1
        self.island = island
        home = screen
        let taken = steps.flatMap { [$0.words.insetBy(dx: -14, dy: -12), $0.target?.insetBy(dx: -12, dy: -12)].compactMap(\.self) } + [island]
        let step = OverlayExplanation.plan(annotation, number: count, taken: taken, screen: screen)
        isFinished = false

        // The light moves on; what came before stays readable in the half-dark.
        for (index, group) in layers.enumerated() { for layer in group { fade(layer.group, to: 0.28, animated: animated); showNumber(of: index, animated: animated) } }
        light(step.hole.map { [$0] } ?? [], of: screen, on: surfaces, animated: animated)

        steps.append(step)
        layers.append(draw(step, on: surfaces, animated: animated))
        if count > 1 { showNumber(of: steps.count - 1, animated: animated, delay: 0.35) }
    }

    private func draw(_ step: OverlayExplanation.Step, on surfaces: [Surface], animated: Bool) -> [OverlayExplanation.Layers] {
        surfaces.filter { $0.frame.intersects(step.bounds) }.map { surface in
            let made = OverlayExplanation.layers(for: step, on: home, scale: surface.scale, animated: animated)
            surface.container.addSublayer(made.group)
            return made
        }
    }

    /// He has said it all: every step can be seen at once.
    func finish(on surfaces: [Surface], animated: Bool) {
        guard steps.count > 1, !isFinished else { return }
        isFinished = true
        if let better = OverlayExplanation.rearranged(steps, island: island, on: home) {
            for index in steps.indices where better[index].words != steps[index].words {
                for layer in layers[index].map(\.group) { fade(layer, to: 0, animated: animated) { layer.removeFromSuperlayer() } }
                layers[index] = draw(better[index], on: surfaces, animated: false)
                showNumber(of: index, animated: false)
                if animated { for layer in layers[index] { OverlayDrawing.fadeIn(layer.group, duration: 0.35, delay: 0.1, now: CACurrentMediaTime()) } }
            }
            steps = better
        }
        for layer in layers.joined() { fade(layer.group, to: 1, animated: animated) }
        for dim in dims {
            let holes = steps.compactMap(\.hole).filter { dim.frame.intersects($0) }
            // A different number of lights can't slide: the old sheet fades into the new one.
            guard let parent = dim.layer.superlayer else { continue }
            let next = OverlayExplanation.dimLayer(screen: dim.frame, holes: holes, scale: dim.layer.contentsScale)
            parent.insertSublayer(next, below: dim.layer)
            if animated { OverlayDrawing.fadeIn(next, duration: 0.35, delay: 0, now: CACurrentMediaTime()) }
            let old = dim.layer
            fade(old, to: 0, animated: animated, for: 0.35) { old.removeFromSuperlayer() }
            if let index = dims.firstIndex(where: { $0.layer === old }) { dims[index].layer = next }
        }
    }

    /// Forgets everything and returns the layers for fading out.
    func clear() -> [CALayer] {
        defer {
            steps = []
            layers = []
            dims = []
        }
        return layers.joined().map(\.group) + dims.map(\.layer)
    }

    private func showNumber(of index: Int, animated: Bool, delay: Double = 0) {
        for layer in layers[index] { if let badge = layer.badge { OverlayExplanation.pop(badge, animated: animated, delay: delay) } }
    }

    /// Dims the screen with the target on it, except for `holes`.
    private func light(_ holes: [CGRect], of screen: CGRect, on surfaces: [Surface], animated: Bool) {
        for surface in surfaces where surface.frame.contains(screen.center) {
            // Nothing lit yet: the light closes in from the whole screen.
            let start = [surface.frame.insetBy(dx: -20, dy: -20)]
            let path = OverlayExplanation.dimPath(screen: surface.frame, holes: holes)
            if let dim = dims.first(where: { $0.frame == surface.frame })?.layer {
                let wasSingle = steps.last?.hole != nil && !isFinished && holes.count == 1
                let from = dim.presentation()?.path ?? dim.path
                dim.path = path
                if animated, wasSingle { slide(dim, from: from, to: path, for: 0.5) }
            } else {
                let dim = OverlayExplanation.dimLayer(screen: surface.frame, holes: holes, scale: surface.scale)
                surface.container.insertSublayer(dim, at: 0)
                dims.append((dim, surface.frame))
                if animated {
                    OverlayDrawing.fadeIn(dim, duration: 0.3, delay: 0, now: CACurrentMediaTime())
                    if !holes.isEmpty { slide(dim, from: OverlayExplanation.dimPath(screen: surface.frame, holes: start), to: path, for: 0.55) }
                }
            }
        }
    }

    private func slide(_ dim: CAShapeLayer, from: CGPath?, to path: CGPath, for duration: Double) {
        let move = CABasicAnimation(keyPath: "path")
        move.fromValue = from
        move.toValue = path
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.1, 1)
        dim.add(move, forKey: "light")
    }

    private func fade(_ layer: CALayer, to value: Float, animated: Bool, for duration: Double = 0.3, then: (() -> Void)? = nil) {
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = value
        guard animated else {
            then?()
            return
        }
        CATransaction.begin()
        if let then { CATransaction.setCompletionBlock(then) }
        let change = CABasicAnimation(keyPath: "opacity")
        change.fromValue = from
        change.toValue = value
        change.duration = duration
        layer.add(change, forKey: "fade")
        CATransaction.commit()
    }
}

// MARK: - Debug

extension OverlayExplanationStage {
    /// `--explain-snapshot`: explanations over a made-up window, as the overlay shows them after each step.
    static func debugSnapshots(to base: String) {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let island = CGRect(x: 566, y: 0, width: 380, height: 129)
        func step(_ rect: CGRect?, _ title: String?, _ detail: String?) -> ResolvedAnnotation {
            ResolvedAnnotation(kind: .explain, rect: rect, points: [], label: title, detail: detail)
        }
        func row(_ index: Int) -> CGRect { CGRect(x: 262, y: 252 + CGFloat(index) * 38, width: 196, height: 30) }
        let shows: [(String, [ResolvedAnnotation])] = [
            ("one", [step(row(3), "Open Appearance", "Everything about how your Mac looks is in here.")]),
            ("steps", [step(row(3), "გახსენი „გარეგნობა“", "აქ არის ყველაფერი, რაც Mac-ის იერს ეხება."),
                       step(CGRect(x: 940, y: 262, width: 120, height: 84), "აირჩიე მუქი", "როგორც კი დააჭერ, მთელი სისტემა გამუქდება."),
                       step(CGRect(x: 1190, y: 420, width: 46, height: 24), "ჩართე ავტომატური", "დღისით ღია იქნება, საღამოს კი მუქი.")]),
            ("sidebar", (0..<6).map { step(row($0), "Section \($0 + 1)", "What you find here and when you would need it.") }),
            ("edges", [step(CGRect(x: 14, y: 6, width: 20, height: 20), "Apple menu", "Sleep, restart and System Settings are in here."),
                       step(CGRect(x: 1470, y: 8, width: 24, height: 18), "Control Center", "Wi-Fi, sound and brightness."),
                       step(CGRect(x: 730, y: 930, width: 44, height: 44), "The Dock", "Click an app to open it.")]),
            ("window", [step(CGRect(x: 2, y: 34, width: 1508, height: 946), "This is your whole desktop", "There is no room beside it, so the words lie on top.")]),
            ("words", [step(nil, nil, "Nothing on this screen does that. It is in System Settings, under Displays.")]),
        ]
        for (name, annotations) in shows {
            let container = CALayer()
            container.frame = CGRect(origin: .zero, size: screen.size)
            let stage = OverlayExplanationStage()
            let surface = Surface(frame: screen, scale: 2, container: container)
            for (index, annotation) in annotations.enumerated() {
                stage.add(annotation, screen: screen, island: island, on: [surface], animated: false)
                if annotations.count < 4 { save(container, size: screen.size, to: "\(base)-\(name)-\(index + 1).png") }
            }
            stage.finish(on: [surface], animated: false)
            if annotations.count > 1 { save(container, size: screen.size, to: "\(base)-\(name)-all.png") }
        }
    }

    private static func save(_ content: CALayer, size: CGSize, to path: String) {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: CGRect(origin: .zero, size: size), angle: -60)
        func fill(_ rect: CGRect, _ color: NSColor, _ radius: CGFloat) {
            color.setFill()
            NSBezierPath(roundedRect: CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height), xRadius: radius, yRadius: radius).fill()
        }
        fill(CGRect(x: 0, y: 0, width: size.width, height: 33), .white.withAlphaComponent(0.4), 0)
        fill(CGRect(x: 240, y: 130, width: 1030, height: 700), .white, 14)
        fill(CGRect(x: 240, y: 130, width: 240, height: 700), NSColor(white: 0.93, alpha: 1), 14)
        for (index, name) in ["General", "Accessibility", "Sound", "Appearance", "Displays", "Wallpaper", "Battery", "Lock Screen"].enumerated() {
            let y = 252 + CGFloat(index) * 38
            fill(CGRect(x: 272, y: y + 5, width: 20, height: 20), [.systemGray, .systemBlue, .systemPink, .black, .systemBlue, .systemCyan, .systemGreen, .darkGray][index], 5)
            (name as NSString).draw(at: CGPoint(x: 302, y: size.height - y - 23), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
        }
        for (index, name) in ["Light", "Dark", "Auto"].enumerated() {
            let x = 790 + CGFloat(index) * 150
            fill(CGRect(x: x, y: 262, width: 120, height: 84), [NSColor(white: 0.88, alpha: 1), NSColor(white: 0.2, alpha: 1), NSColor(white: 0.55, alpha: 1)][index], 8)
            (name as NSString).draw(at: CGPoint(x: x + 42, y: size.height - 372), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        }
        fill(CGRect(x: 1190, y: 420, width: 46, height: 24), .systemGreen, 12)
        NSGraphicsContext.restoreGraphicsState()
        let root = CALayer(), flipped = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        flipped.frame = root.frame
        flipped.isGeometryFlipped = true
        root.addSublayer(flipped)
        let parent = content.superlayer
        flipped.addSublayer(content)
        root.render(in: context.cgContext)
        content.removeFromSuperlayer()
        parent?.addSublayer(content)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

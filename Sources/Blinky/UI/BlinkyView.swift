import BlinkyCore
import SwiftUI

/// Holds Blinky's live performance. `BlinkyView` reads it once per frame, so changes here need no SwiftUI update.
@MainActor
final class BlinkyPerformer {
    private var animator = BlinkyAnimator()
    /// Microphone level 0...1; he swells with it.
    private var level = 0.0
    private var shownLevel = 0.0
    private var lastFrame = 0.0
    /// Debug snapshots: a fixed moment, without drifting.
    var frozenLook: BlinkyLook?

    /// How far the mouse pointer is from his face, in points with y downward. Asked once per frame.
    var pointerOffset: () -> SIMD2<Double>? = { nil }
    /// The pointer moved: worth drawing at full rate for a moment.
    var onPointerMoved: () -> Void = {}
    private var lastOffset: SIMD2<Double>?

    /// His voice is audible: the mouth shows on any face and moves with `voiceLevel` (0...1; nil when the
    /// loudness isn't known, and then it just chatters).
    var isTalking = false
    var voiceLevel: () -> Double? = { nil }
    private var shownMouth = 0.0
    private var shownVoice = 0.0

    static var now: Double { Date.timeIntervalSinceReferenceDate }

    var emotion: BlinkyEmotion { animator.emotion }

    func change(to emotion: BlinkyEmotion) { animator.change(to: emotion, at: Self.now) }
    func setLevel(_ value: Double) { level = min(1, max(0, value)) }

    func frame(at time: Double, lively: Bool) -> BlinkyFrame {
        if let frozenLook { return BlinkyFrame(look: frozenLook) }
        let elapsed = min(0.1, max(0, time - lastFrame))
        lastFrame = time
        func glide(_ value: inout Double, to target: Double, in seconds: Double) {
            value += (target - value) * (1 - exp(-elapsed / seconds))
        }

        let offset = pointerOffset()
        animator.follow(offset.map(BlinkyAnimator.direction(toward:)), elapsed: elapsed)
        if let offset, let lastOffset, abs(offset.x - lastOffset.x) + abs(offset.y - lastOffset.y) > 1 {
            // Not from inside a frame: this changes what SwiftUI is drawing.
            DispatchQueue.main.async { [weak self] in self?.onPointerMoved() }
        }
        lastOffset = offset

        // The level arrives about 20 times a second: glide between the values.
        glide(&shownLevel, to: level, in: level > shownLevel ? 0.05 : 0.14)
        glide(&shownMouth, to: isTalking ? 1 : 0, in: 0.07)
        let voice = isTalking ? voiceLevel() : 0
        glide(&shownVoice, to: voice ?? 0, in: 0.035)

        var look = animator.look(at: time, lively: lively)
        look.mouth = max(look.mouth, shownMouth)
        return BlinkyFrame(look: look, level: shownLevel, mouthOpen: voice == nil || shownMouth < 0.05 ? nil : shownVoice)
    }
}

/// What to draw at one moment.
struct BlinkyFrame {
    var look: BlinkyLook
    /// How much he swells with the user's voice.
    var level = 0.0
    /// How far his mouth is open (0...1); nil: it moves by itself.
    var mouthOpen: Double?
}

/// Draws Blinky: a soft body that is sharp on top and melts into a glow at the bottom, with black eyes.
struct BlinkyView: View {
    let performer: BlinkyPerformer
    let size: CGFloat
    /// Stops the clock while he is off screen.
    let isPaused: Bool
    /// 60 frames a second, for quick changes. Floating about looks the same at 30 and costs half.
    var isQuick = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: isQuick ? 1.0 / 60 : 1.0 / 30, paused: isPaused)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, _ in
                let frame = performer.frame(at: time, lively: !reduceMotion)
                BlinkyPainter(look: frame.look, level: frame.level, mouthOpen: frame.mouthOpen, time: performer.frozenLook == nil ? time : 0,
                           lively: !reduceMotion && performer.frozenLook == nil, unit: size / 512)
                    .draw(in: context)
            }
        }
        .frame(width: size, height: size)
    }
}

/// One frame of Blinky. His 512 × 512 space is scaled by `unit`.
private struct BlinkyPainter {
    let look: BlinkyLook
    let level: Double
    let mouthOpen: Double?
    let time: Double
    let lively: Bool
    let unit: Double

    func draw(in context: GraphicsContext) {
        drawGear(in: context, behind: true)
        drawBody(in: context)
        drawFace(in: context)
        drawGear(in: context, behind: false)
        drawExtras(in: context)
    }

    // MARK: Body

    /// Squash and stretch while morphing, swelling with the voice, and a gentle float.
    private var stretch: SIMD2<Double> {
        SIMD2(1 + 0.05 * look.morph, 1 - 0.05 * look.morph) * (1 + 0.11 * level)
    }
    private var float: Double { lively ? 5 * sin(1.3 * time) : 0 }

    private func place(_ p: SIMD2<Double>) -> CGPoint {
        let q = (p - look.centre) * stretch + look.centre
        return CGPoint(x: q.x * unit, y: (q.y + float) * unit)
    }

    private func drawBody(in context: GraphicsContext) {
        let points = look.points.map(place)
        let path = Self.smooth(points)
        let top = points.map(\.y).min() ?? 0
        let height = (points.map(\.y).max() ?? 0) - top

        let body = GraphicsContext.Shading.linearGradient(
            Gradient(stops: [
                .init(color: color(0.3), location: 0),
                .init(color: color(0.8), location: 0.5),
                .init(color: color(1), location: 1),
            ]),
            startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + height))

        // Progressive blur: three copies of the body, each seen through its own vertical band.
        // Melted glow first, sharp top last. Offsets are fractions of the body height and may run past 1.
        let bands: [(blur: Double, stops: [(Double, Double)])] = [
            (24, [(0.55, 0), (0.85, 1), (1.0, 1), (1.6, 0)]),
            (9, [(0.38, 0), (0.55, 1), (0.72, 1), (0.95, 0)]),
            (0, [(0, 1), (0.5, 1), (0.72, 0)]),
        ]
        for band in bands {
            context.drawLayer { layer in
                let mask = GraphicsContext.Shading.linearGradient(
                    Gradient(stops: band.stops.map { .init(color: .white.opacity($0.1), location: $0.0 / 2) }),
                    startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + 2 * height))
                layer.clipToLayer { $0.fill(Path(CGRect(x: -2000, y: -2000, width: 4000, height: 4000)), with: mask) }
                layer.drawLayer { inner in
                    if band.blur > 0 { inner.addFilter(.blur(radius: band.blur * unit)) }
                    inner.fill(path, with: body)
                }
            }
        }

        let shine = place(SIMD2(look.centre.x - 34 - look.yaw * 90 * (1 - look.gear), look.centre.y - 70 - look.pitch * 90))
        context.fill(path, with: .radialGradient(
            Gradient(colors: [.white.opacity(0.55), .white.opacity(0)]), center: shine, startRadius: 0, endRadius: 130 * unit))
        if look.gear > 0 {
            // The screen lights his face.
            let light = Color(.sRGB, red: 1, green: 0.984, blue: 0.918)
            context.fill(path, with: .radialGradient(
                Gradient(colors: [light.opacity(0.75 * look.gear), light.opacity(0)]), center: place(SIMD2(316, 322)),
                startRadius: 0, endRadius: 104 * unit))
        }
    }

    private func color(_ t: Double) -> Color {
        let c = look.top + (look.bottom - look.top) * t
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    /// Closed Catmull-Rom spline through the points.
    private static func smooth(_ p: [CGPoint]) -> Path {
        var path = Path()
        guard p.count > 2 else { return path }
        path.move(to: p[0])
        for i in p.indices {
            let before = p[(i + p.count - 1) % p.count], a = p[i]
            let b = p[(i + 1) % p.count], after = p[(i + 2) % p.count]
            path.addCurve(to: b,
                          control1: CGPoint(x: a.x + (b.x - before.x) / 6, y: a.y + (b.y - before.y) / 6),
                          control2: CGPoint(x: b.x - (after.x - a.x) / 6, y: b.y - (after.y - a.y) / 6))
        }
        path.closeSubpath()
        return path
    }

    // MARK: Face

    private func drawFace(in context: GraphicsContext) {
        var face = context
        let centre = place(look.centre)
        face.translateBy(x: centre.x, y: centre.y)
        face.scaleBy(x: stretch.x * unit, y: stretch.y * unit)
        face.rotate(by: .degrees(look.roll))
        face.scaleBy(x: look.face, y: look.face)
        let blink = lively ? BlinkyAnimator.blink(at: time) : 0
        drawEye(look.left, side: -1, blink: blink, in: face)
        drawEye(look.right, side: 1, blink: blink, in: face)

        guard look.mouth > 0.01 else { return }
        let wave = mouthOpen ?? (lively ? abs(sin(time * 9) * sin(time * 3.3 + 0.7)) : 0.4)
        let open = look.mouth * (0.25 + 0.75 * wave)
        let (position, scale) = BlinkyFace.project(x: 0, y: 46, yaw: look.yaw, pitch: look.pitch)
        let half = SIMD2(18, 6 + 14 * open) * scale
        let rect = CGRect(x: position.x - half.x, y: position.y - half.y, width: 2 * half.x, height: 2 * half.y)
        face.fill(Path(roundedRect: rect, cornerRadius: min(half.x, half.y)), with: .color(.black.opacity(min(1, look.mouth))))
    }

    private func drawEye(_ eye: BlinkyEye, side: Double, blink: Double, in face: GraphicsContext) {
        let (position, scale) = BlinkyFace.project(x: side * BlinkyFace.eyeGap + eye.dx, y: eye.dy, yaw: look.yaw, pitch: look.pitch)
        var context = face
        context.translateBy(x: position.x, y: position.y)
        context.scaleBy(x: scale.x, y: scale.y)
        if look.smile < 1 {
            var pill = context
            pill.rotate(by: .degrees(eye.rotation))
            let h = max(eye.width * 0.25, eye.height * (1 - 0.85 * blink))
            let rect = CGRect(x: -eye.width / 2, y: -h / 2, width: eye.width, height: h)
            pill.fill(Path(roundedRect: rect, cornerRadius: min(eye.width, h) / 2), with: .color(.black.opacity(1 - look.smile)))
        }
        if look.smile > 0 {
            let w = 44 * (1 - 0.3 * blink)
            var arc = Path()
            arc.move(to: CGPoint(x: -w / 2, y: 10))
            arc.addQuadCurve(to: CGPoint(x: w / 2, y: 10), control: CGPoint(x: 0, y: 10 - w * 0.9 * (1 - blink * 0.6)))
            context.stroke(arc, with: .color(.black.opacity(look.smile)), style: StrokeStyle(lineWidth: 18, lineCap: .round))
        }
    }

    // MARK: Headphones and laptop

    /// They come as he sits down to work: the headphones from above, the laptop from below.
    private func drawGear(in context: GraphicsContext, behind: Bool) {
        guard look.gear > 0.01 else { return }
        let away = 1 - look.gear
        func layer(movedBy y: Double, _ filter: GraphicsContext.Filter? = nil, _ paint: (GraphicsContext) -> Void) {
            var group = context
            group.opacity = min(1, look.gear)
            if let filter { group.addFilter(filter) }
            group.drawLayer { layer in
                let origin = place(SIMD2(0, 0))
                layer.translateBy(x: origin.x, y: origin.y + y * unit)
                layer.scaleBy(x: stretch.x * unit, y: stretch.y * unit)
                paint(layer)
            }
        }
        let up = -70 * away, down = 70 * away
        if behind {
            layer(movedBy: up) { Self.paintFarHeadphones(in: $0) }
        } else {
            layer(movedBy: up, .blur(radius: 6 * unit)) { Self.paintHeadphoneShade(in: $0) }
            layer(movedBy: up) { Self.paintHeadphones(in: $0) }
            layer(movedBy: down, .shadow(color: .black.opacity(0.32), radius: 12 * unit, y: 4 * unit)) { Self.paintLaptop(in: $0) }
        }
    }

    private static let band = StrokeStyle(lineWidth: BlinkyGear.bandWidth, lineJoin: .round)
    private static let cushion = GraphicsContext.Shading.color(color(0x2B2B2E))

    private static func paintFarHeadphones(in context: GraphicsContext) {
        context.stroke(line(BlinkyGear.farBand), with: fade([0xDCDDE1, 0xA4A5AC], from: (280, 0), to: (340, 0)), style: band)
        context.fill(shape(BlinkyGear.farCushion), with: cushion)
        context.fill(shape(BlinkyGear.farShell), with: .color(color(0xB9BAC1)))
    }

    private static func paintHeadphoneShade(in context: GraphicsContext) {
        let brown = GraphicsContext.Shading.color(color(0x7A4E00).opacity(0.32))
        var shade = context
        shade.translateBy(x: 6, y: 8)
        shade.stroke(line(BlinkyGear.bandShade), with: brown, style: StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round))
        shade.fill(shape(BlinkyGear.cushionShade), with: brown)
    }

    private static func paintHeadphones(in context: GraphicsContext) {
        context.stroke(line(BlinkyGear.nearBand), with: .linearGradient(
            Gradient(stops: [.init(color: color(0xC4C5CB), location: 0), .init(color: color(0xFAFAFB), location: 0.45),
                             .init(color: color(0xDCDDE1), location: 1)]),
            startPoint: CGPoint(x: 88, y: 0), endPoint: CGPoint(x: 280, y: 0)), style: band)
        context.fill(shape(BlinkyGear.nearCushion), with: cushion)
        context.fill(shape(BlinkyGear.nearShell), with: .color(color(0xA6A7AE)))
        context.fill(shape(BlinkyGear.nearFace), with: fade([0xFFFFFF, 0xCFD0D6], from: (50, 230), to: (96, 322)))
    }

    private static func paintLaptop(in context: GraphicsContext) {
        context.fill(shape(BlinkyGear.deckEdge), with: .color(color(0x93949B)))
        context.fill(shape(BlinkyGear.deckTop), with: .color(color(0xDCDDE1)))
        context.fill(shape(BlinkyGear.keyboard), with: .color(color(0x3A3A3E)))
        context.fill(shape(BlinkyGear.lidEdge), with: .color(color(0x8E8F96)))
        context.fill(shape(BlinkyGear.lidBack), with: fade([0xFCFCFD, 0xC6C7CD], from: (290, 310), to: (420, 420)))
        context.fill(shape(BlinkyGear.logo), with: .color(color(0xFFCF33)))
    }

    private static func line(_ points: BlinkyGear.Outline) -> Path {
        Path { $0.addLines(points.map { CGPoint(x: $0.x, y: $0.y) }) }
    }

    private static func shape(_ points: BlinkyGear.Outline) -> Path {
        var path = line(points)
        path.closeSubpath()
        return path
    }

    private static func fade(_ colors: [UInt32], from a: (Double, Double), to b: (Double, Double)) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors.map(color)), startPoint: CGPoint(x: a.0, y: a.1), endPoint: CGPoint(x: b.0, y: b.1))
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    // MARK: Extras

    private func drawExtras(in context: GraphicsContext) {
        guard !look.extras.isEmpty else { return }
        // White marks, with a soft shadow for light backgrounds.
        var marks = context
        marks.scaleBy(x: unit, y: unit)
        func at(_ x: Double, _ y: Double, _ extra: BlinkyExtra, _ phase: Double, shadow: Bool = true,
                _ paint: (GraphicsContext) -> Void) {
            guard let weight = look.extras[extra], weight > 0 else { return }
            var mark = marks
            let bob = lively ? 6 * sin(2.2 * time + phase) : 0
            let scale = 0.6 + 0.4 * min(1, weight)
            mark.translateBy(x: x, y: y + bob)
            mark.scaleBy(x: scale, y: scale)
            mark.opacity = min(1, weight)
            if shadow { mark.addFilter(.shadow(color: .black.opacity(0.7), radius: 5, y: 2)) }
            paint(mark)
        }
        func question(_ k: Double) -> (GraphicsContext) -> Void {
            { context in
                var hook = Path()
                hook.move(to: CGPoint(x: -9 * k, y: -14 * k))
                hook.addQuadCurve(to: CGPoint(x: k, y: -25 * k), control: CGPoint(x: -9 * k, y: -25 * k))
                hook.addQuadCurve(to: CGPoint(x: 11 * k, y: -15 * k), control: CGPoint(x: 11 * k, y: -25 * k))
                hook.addQuadCurve(to: CGPoint(x: k, y: -3 * k), control: CGPoint(x: 11 * k, y: -8 * k))
                hook.addLine(to: CGPoint(x: k, y: 4 * k))
                context.drawLayer { layer in
                    layer.stroke(hook, with: .color(.white), style: StrokeStyle(lineWidth: 6.5 * k, lineCap: .round, lineJoin: .round))
                    layer.fill(Self.circle(x: k, y: 15 * k, r: 4 * k), with: .color(.white))
                }
            }
        }
        func letterZ(_ w: Double, _ h: Double, _ line: Double) -> (GraphicsContext) -> Void {
            { context in
                var z = Path()
                z.addLines([CGPoint(x: -w / 2, y: -h / 2), CGPoint(x: w / 2, y: -h / 2),
                            CGPoint(x: -w / 2, y: h / 2), CGPoint(x: w / 2, y: h / 2)])
                context.stroke(z, with: .color(.white), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
            }
        }
        func sparkle(_ s: Double, _ phase: Double, _ color: Color) -> (GraphicsContext) -> Void {
            { context in
                let r = s * (lively ? 0.85 + 0.15 * sin(5 * time + phase) : 1)
                var star = Path()
                star.move(to: CGPoint(x: 0, y: -r))
                for corner in [CGPoint(x: r, y: 0), CGPoint(x: 0, y: r), CGPoint(x: -r, y: 0), CGPoint(x: 0, y: -r)] {
                    star.addQuadCurve(to: corner, control: .zero)
                }
                context.fill(star, with: .color(color))
            }
        }
        func bubble(_ r: Double) -> (GraphicsContext) -> Void {
            { $0.fill(Self.circle(x: 0, y: 0, r: r), with: .color(.white)) }
        }

        at(410, 118, .question, 0, question(1.6))
        at(112, 120, .questions, 1, question(1.1))
        at(410, 112, .questions, 2.5, question(1.5))
        at(378, 132, .thought, 0.2, bubble(8))
        at(398, 104, .thought, 0.9, bubble(11))
        at(424, 74, .thought, 1.6, bubble(15))
        at(414, 96, .sparkles, 0, shadow: false, sparkle(24, 0, Color(.sRGB, red: 0.961, green: 0.702, blue: 0.129)))
        at(98, 140, .sparkles, 2, shadow: false, sparkle(16, 2, Color(.sRGB, red: 1, green: 0.824, blue: 0.369)))
        at(403, 119, .zzz, 0, letterZ(22, 22, 6))
        at(435, 83, .zzz, 1.4, letterZ(14, 14, 4.5))
    }

    private static func circle(x: Double, y: Double, r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
}

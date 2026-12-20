import Foundation

// Blinky, the Hidden Design character, as plain maths: body shapes, emotions and the morph between them.
// The character's design is Hidden Design's and not covered by the MIT License: see TRADEMARKS.md.
// Ported from the Remotion original (my-video/src/dot: shapes.ts, states.ts, Dot.tsx), with the same
// numbers, so he moves the same here; his black eyes, fewer body shapes and what he works with (`BlinkyGear`) are our own. Everything is in his own 512 × 512 drawing space,
// y growing downward. `BlinkyView` in the app draws the result.

// MARK: - Emotions

public enum BlinkyEmotion: String, CaseIterable, Sendable {
    case idle, curious, skeptical, thoughtful, delighted, warm, surprised, angry, sad, confused, excited, sleepy, talking
    /// Only in Blinky: Curious without the question mark, for hearing someone out.
    case attentive
    /// Only in Blinky: headphones on, at his laptop.
    case working

    /// Resting states melt in more slowly than the others, and let his eyes wander.
    public var isRest: Bool { self == .idle || self == .talking }
}

public enum BlinkyExtra: CaseIterable, Sendable {
    case question, questions, thought, sparkles, zzz
}

/// A black eye: a rounded pill relative to the face centre. `rotation` in degrees.
public struct BlinkyEye: Equatable, Sendable {
    public var dx, dy, width, height, rotation: Double

    init(_ width: Double, _ height: Double, _ dx: Double = 0, _ dy: Double = 0, _ rotation: Double = 0) {
        (self.width, self.height, self.dx, self.dy, self.rotation) = (width, height, dx, dy, rotation)
    }

    static func blend(_ a: BlinkyEye, _ b: BlinkyEye, _ t: Double) -> BlinkyEye {
        BlinkyEye(mix(a.width, b.width, t), mix(a.height, b.height, t), mix(a.dx, b.dx, t), mix(a.dy, b.dy, t),
               mix(a.rotation, b.rotation, t))
    }
}

func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

// MARK: - Look

/// Everything needed to draw one frame of Blinky.
public struct BlinkyLook: Sendable {
    /// The outline, one point per angle around `centre`.
    public var points: [SIMD2<Double>]
    public var centre: SIMD2<Double>
    /// Body gradient, sRGB 0...1: light on top, deep at the bottom.
    public var top, bottom: SIMD3<Double>
    /// Head pose. Yaw and pitch (radians) turn the face on a sphere; roll (degrees) tilts it.
    public var yaw, pitch, roll: Double
    public var left, right: BlinkyEye
    /// 0 = pill eyes, 1 = happy arcs.
    public var smile: Double
    /// 0 = no mouth, 1 = a small talking mouth.
    public var mouth: Double
    /// How visible each extra (question mark, sparkles…) is, 0...1.
    public var extras: [BlinkyExtra: Double]
    /// How much he is in a resting state, 0...1.
    public var rest: Double
    /// How much of his headphones and laptop is there, 0...1.
    public var gear: Double
    /// The size of his face.
    public var face: Double
    /// 0…1…0 while a morph is under way: squash and stretch.
    public var morph: Double = 0

    public static func blend(_ a: BlinkyLook, _ b: BlinkyLook, _ t: Double) -> BlinkyLook {
        var extras: [BlinkyExtra: Double] = [:]
        for extra in BlinkyExtra.allCases {
            let weight = mix(a.extras[extra] ?? 0, b.extras[extra] ?? 0, t)
            if weight > 0 { extras[extra] = weight }
        }
        return BlinkyLook(points: zip(a.points, b.points).map { $0 + ($1 - $0) * t },
                       centre: a.centre + (b.centre - a.centre) * t,
                       top: a.top + (b.top - a.top) * t,
                       bottom: a.bottom + (b.bottom - a.bottom) * t,
                       yaw: mix(a.yaw, b.yaw, t), pitch: mix(a.pitch, b.pitch, t), roll: mix(a.roll, b.roll, t),
                       left: .blend(a.left, b.left, t), right: .blend(a.right, b.right, t),
                       smile: mix(a.smile, b.smile, t), mouth: mix(a.mouth, b.mouth, t),
                       extras: extras, rest: mix(a.rest, b.rest, t), gear: mix(a.gear, b.gear, t), face: mix(a.face, b.face, t))
    }

    public static func of(_ emotion: BlinkyEmotion) -> BlinkyLook { looks[emotion]! }

    private static let looks: [BlinkyEmotion: BlinkyLook] = Dictionary(uniqueKeysWithValues: BlinkyEmotion.allCases.map { ($0, make($0)) })

    private static func make(_ emotion: BlinkyEmotion) -> BlinkyLook {
        func look(_ shape: BlinkyShape, _ top: UInt32, _ bottom: UInt32, yaw: Double = 0, pitch: Double = 0, roll: Double = 0,
                  _ left: BlinkyEye, _ right: BlinkyEye, smile: Double = 0, mouth: Double = 0, _ extra: BlinkyExtra? = nil,
                  gear: Double = 0, face: Double = 1) -> BlinkyLook {
            let outline = BlinkyShape.outlines[shape]!
            return BlinkyLook(points: outline.points, centre: outline.centre, top: rgb(top), bottom: rgb(bottom),
                           yaw: yaw, pitch: pitch, roll: roll, left: left, right: right, smile: smile, mouth: mouth,
                           extras: extra.map { [$0: 1] } ?? [:], rest: emotion.isRest ? 1 : 0, gear: gear, face: face)
        }
        switch emotion {
        case .idle:
            return look(.circle, 0xFFF0B8, 0xF5B321, BlinkyEye(26, 60), BlinkyEye(26, 60))
        case .curious:
            return look(.drop, 0xCFF4F7, 0x38B9CC, yaw: 0.32, pitch: -0.05, roll: 12,
                        BlinkyEye(24, 52, 0, 4), BlinkyEye(28, 64, 0, -4), .question)
        case .attentive:
            return look(.drop, 0xCFF4F7, 0x38B9CC, yaw: 0.2, pitch: -0.05, roll: 8,
                        BlinkyEye(26, 58, 0, 2), BlinkyEye(28, 64, 0, -2))
        case .skeptical:
            return look(.roundedSquare, 0xE2F7C9, 0x6FBF4A, yaw: -0.22, roll: -6, BlinkyEye(26, 52), BlinkyEye(26, 26, 4, 6))
        case .thoughtful:
            return look(.cloud, 0xE6E3FF, 0x7F76E3, yaw: 0.34, pitch: -0.34, roll: 4, BlinkyEye(24, 46), BlinkyEye(24, 46), .thought)
        case .working:
            return look(.seat, 0xFFF0B8, 0xF5B321, yaw: 0.58, pitch: 0.2, roll: -5, BlinkyEye(28, 54, 0, 4), BlinkyEye(28, 54, 0, -2),
                        gear: 1, face: 0.88)
        case .delighted:
            return look(.flower, 0xFFF1B0, 0xFFAE12, pitch: -0.12, BlinkyEye(30, 30, -4, 10), BlinkyEye(30, 30, 4, 10),
                        smile: 1, .sparkles)
        case .warm:
            return look(.heart, 0xFFE0E3, 0xFF6F86, pitch: 0.18, roll: 8, BlinkyEye(22, 38, 10, 22, -8), BlinkyEye(22, 38, -10, 22, 8))
        case .surprised:
            return look(.burst, 0xFFF0B8, 0xF5B321, pitch: -0.14, BlinkyEye(42, 42, -2), BlinkyEye(42, 42, 2))
        case .angry:
            return look(.cross, 0xFFD0C6, 0xE5402E, pitch: 0.16, BlinkyEye(52, 22, 0, 0, 20), BlinkyEye(52, 22, 0, 0, -20))
        case .sad:
            return look(.drop, 0xDCEEFF, 0x4F9DEB, pitch: 0.3, roll: -4, BlinkyEye(24, 50, 0, 16, -28), BlinkyEye(24, 50, 0, 16, 28))
        case .confused:
            return look(.wobble, 0xF1E4FF, 0xA97BE6, yaw: -0.12, roll: -12,
                        BlinkyEye(24, 52, 0, -2, -6), BlinkyEye(42, 22, 2, 4, -28), .questions)
        case .excited:
            return look(.star, 0xFFDDF0, 0xF0509E, pitch: -0.14, BlinkyEye(44, 62, -4), BlinkyEye(44, 62, 4), .sparkles)
        case .sleepy:
            return look(.drop, 0xF4EFE3, 0xB9A985, pitch: 0.22, roll: 6, BlinkyEye(40, 20, 0, 16), BlinkyEye(40, 20, 0, 16), .zzz)
        case .talking:
            return look(.circle, 0xFFF0B8, 0xF5B321, BlinkyEye(26, 56, 0, -12), BlinkyEye(26, 56, 0, -12), mouth: 1)
        }
    }

    private static func rgb(_ hex: UInt32) -> SIMD3<Double> {
        SIMD3(Double(hex >> 16 & 0xFF), Double(hex >> 8 & 0xFF), Double(hex & 0xFF)) / 255
    }
}

// MARK: - Shapes

/// Body shapes. Each is resampled to the same number of points, one per angle around its own centroid,
/// so any two can be morphed point by point.
enum BlinkyShape: CaseIterable {
    case circle, roundedSquare, cloud, flower, heart, burst, cross, drop, wobble, star, seat

    struct Outline: Sendable {
        var points: [SIMD2<Double>]
        var centre: SIMD2<Double>
    }

    static let pointCount = 144
    static let outlines: [BlinkyShape: Outline] = Dictionary(uniqueKeysWithValues: allCases.map { shape in
        let raw = shape.raw
        let centre = centroid(raw)
        return (shape, Outline(points: resample(raw, around: centre), centre: centre))
    })

    private static let middle = 256.0
    private static let samples = 720

    private var raw: [SIMD2<Double>] {
        let c = Self.middle
        switch self {
        case .circle: return Self.polar { _ in 168 }
        case .roundedSquare:
            return Self.polar(rotation: 9) { t in
                pow(pow(abs(cos(t)) / 150, 4) + pow(abs(sin(t)) / 150, 4), -0.25)
            }
        case .cloud: return Self.polar(y: c + 8) { 138 + 26 * abs(cos(3.5 * $0)) }
        case .flower: return Self.polar(rotation: -90) { 150 + 22 * cos(6 * $0) }
        case .heart:
            return Self.angles.map { t in
                let x = 16 * pow(sin(t), 3)
                let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
                return SIMD2(c + x * 10.5, c + 10 - y * 10.5)
            }
        case .burst: return Self.polar(rotation: -90) { 146 + 30 * pow(max(0, cos(12 * $0)), 2) }
        case .cross: return Self.polar(rotation: 45) { 140 + 34 * cos(4 * $0) }
        case .drop:
            return Self.angles.map { t in
                let y = 150 * sin(t)
                let x = 160 * cos(t) * (y > 0 ? 1 + 0.16 * (y / 150) : 1) // sags and widens at the bottom
                return SIMD2(c + x, c + 16 + y)
            }
        case .wobble:
            return Self.polar { t in
                let lobes = 14 * cos(3 * t + 0.5) + 10 * cos(5 * t + 2)
                return 156 + lobes + 7 * sin(2 * t)
            }
        case .star: return Self.polar(rotation: -90) { 132 + 40 * cos(5 * $0) }
        case .seat: return Self.angles.map { BlinkyGear.seat.centre + SIMD2(cos($0), sin($0)) * BlinkyGear.seat.radius }
        }
    }

    private static var angles: [Double] { (0..<samples).map { 2 * .pi * Double($0) / Double(samples) } }

    private static func polar(rotation: Double = 0, y: Double = middle, _ radius: (Double) -> Double) -> [SIMD2<Double>] {
        let a = rotation * .pi / 180
        return angles.map { t in
            let p = SIMD2(cos(t), sin(t)) * radius(t)
            return SIMD2(middle + p.x * cos(a) - p.y * sin(a), y + p.x * sin(a) + p.y * cos(a))
        }
    }

    private static func centroid(_ points: [SIMD2<Double>]) -> SIMD2<Double> {
        var area = 0.0
        var sum = SIMD2(0.0, 0.0)
        for (i, p) in points.enumerated() {
            let q = points[(i + 1) % points.count]
            let k = p.x * q.y - q.x * p.y
            area += k
            sum += (p + q) * k
        }
        return sum / (3 * area)
    }

    /// Casts rays from the centroid, starting at the top and going clockwise, and keeps the outermost hit on each.
    private static func resample(_ points: [SIMD2<Double>], around centre: SIMD2<Double>) -> [SIMD2<Double>] {
        (0..<pointCount).map { i in
            let a = -Double.pi / 2 + 2 * .pi * Double(i) / Double(pointCount)
            let d = SIMD2(cos(a), sin(a))
            var best = 0.0
            for j in points.indices {
                let p = points[j]
                let e = points[(j + 1) % points.count] - p
                let den = d.x * e.y - d.y * e.x
                guard abs(den) > 1e-9 else { continue }
                let q = p - centre
                let t = (q.x * e.y - q.y * e.x) / den
                let u = (q.x * d.y - q.y * d.x) / den
                if t > best, u >= 0, u <= 1 { best = t }
            }
            return centre + d * best
        }
    }
}

// MARK: - Performance

/// Plays Blinky live. The original knows its whole script in advance; here the next emotion can arrive at any
/// moment, so a change always morphs from however he looks right then.
public struct BlinkyAnimator: Sendable {
    public private(set) var emotion: BlinkyEmotion
    private var from: BlinkyLook
    private var changedAt = -Double.infinity
    private var swing = 1.0

    /// Where his eyes point (each axis -1...1, y downward).
    private var gaze = SIMD2(0.0, 0.0)
    /// 0: his eyes wander by themselves. 1: they stay on what he is watching.
    private var attention = 0.0

    private static let morphIn = 0.35
    private static let meltBack = 0.55
    /// How far his eyes lag behind what they follow, in seconds.
    private static let gazeLag = 0.09

    public init(_ emotion: BlinkyEmotion = .idle) {
        self.emotion = emotion
        from = .of(emotion)
    }

    public mutating func change(to next: BlinkyEmotion, at time: Double) {
        guard next != emotion else { return }
        from = settled(at: time)
        emotion = next
        changedAt = time
        swing = -swing
    }

    /// Moves his eyes toward a direction (each axis -1...1, y downward), or back to wandering with nil.
    /// Called once per frame, `elapsed` seconds after the last.
    public mutating func follow(_ direction: SIMD2<Double>?, elapsed: Double) {
        let share = 1 - exp(-max(0, elapsed) / Self.gazeLag)
        let target = (direction ?? SIMD2(0, 0)).clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1))
        gaze += (target - gaze) * share
        attention += ((direction == nil ? 0 : 1) - attention) * share
    }

    /// The direction for `follow` to look at something `offset` points away from his face (y downward).
    /// Far away only the angle matters; close by his eyes come back to the middle.
    public static func direction(toward offset: SIMD2<Double>) -> SIMD2<Double> {
        offset / (offset.x * offset.x + offset.y * offset.y + 140 * 140).squareRoot()
    }

    /// The frame to draw at `time`. `lively` false (Reduce Motion) leaves out the drifting, swinging and glancing.
    public func look(at time: Double, lively: Bool = true) -> BlinkyLook {
        let t = progress(at: time)
        var look = settled(at: time)
        // At work he keeps his eyes on the screen and only glances at the pointer.
        let follows = 1 - 0.75 * look.gear
        look.yaw += gaze.x * 0.42 * follows
        look.pitch += gaze.y * 0.36 * follows
        guard lively else { return look }

        look.morph = sin(.pi * t)
        let swing = self.swing * 0.22 * look.morph
        // Idle glances: a new spot every 2.4 s, reached quickly.
        let slot = (time / 2.4).rounded(.down)
        let into = Self.ease(min(1, (time - slot * 2.4) / 0.14), 0.3, 0, 0.1, 1)
        func target(_ n: Double) -> Double { (Self.random(n) - 0.5) * 0.5 }
        let wander = look.rest * (1 - attention)
        // Reading: along the line, and quickly back to the start of the next.
        let line = time / 1.7 - (time / 1.7).rounded(.down)
        look.yaw += 0.1 * (line < 0.85 ? line / 0.85 - 0.5 : 0.5 - (line - 0.85) / 0.15) * look.gear
        look.yaw += 0.07 * sin(1.1 * time) + 0.035 * sin(2.3 * time + 1) + swing
            + mix(target(slot - 1), target(slot), into) * wander
        look.pitch += 0.045 * sin(0.9 * time + 2) + 0.02 * sin(1.7 * time)
            + mix(target(slot + 99), target(slot + 100), into) * 0.4 * wander
        look.roll += 2.5 * sin(0.8 * time + 0.5) + swing * 18
        return look
    }

    /// One quick blink about every 3 s: 0 open, 1 closed.
    public static func blink(at time: Double) -> Double {
        let period = 3.1
        let n = (time / period).rounded(.down)
        let local = time - n * period - 0.6 - random(n + 0.5) * 1.8
        return local < 0 || local > 0.17 ? 0 : sin(local / 0.17 * .pi)
    }

    private func settled(at time: Double) -> BlinkyLook {
        .blend(from, .of(emotion), progress(at: time))
    }

    private func progress(at time: Double) -> Double {
        let duration = emotion.isRest ? Self.meltBack : Self.morphIn
        return Self.ease(min(1, max(0, (time - changedAt) / duration)), 0.45, 0, 0.2, 1)
    }

    /// CSS-style cubic Bézier easing.
    static func ease(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        func curve(_ a: Double, _ b: Double, _ t: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if curve(x1, x2, middle) < x { low = middle } else { high = middle }
        }
        return curve(y1, y2, (low + high) / 2)
    }

    /// A steady pseudo-random number 0..<1 for `n`.
    static func random(_ n: Double) -> Double {
        let v = sin(n * 12.9898 + 78.233) * 43758.5453
        return v - v.rounded(.down)
    }
}

// MARK: - Face

/// The imaginary head the face is painted on.
public enum BlinkyFace {
    public static let radius = 175.0
    /// Half the distance between the eyes.
    public static let eyeGap = 36.0

    /// Puts a point of the face on the turned head. `scale` is the foreshortening there.
    public static func project(x: Double, y: Double, yaw: Double, pitch: Double) -> (position: SIMD2<Double>, scale: SIMD2<Double>) {
        let ax = asin(max(-1, min(1, x / radius))) + yaw
        let ay = asin(max(-1, min(1, y / radius))) + pitch
        return (SIMD2(sin(ax), sin(ay)) * radius, SIMD2(max(0.05, cos(ax)), max(0.05, cos(ay))))
    }
}

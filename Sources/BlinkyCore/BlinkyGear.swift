import Foundation

/// What Blinky works with: headphones on his ears and an open laptop in front of him.
///
/// They are placed in space around him (x his side, y up, z in front of him) and seen from the side and a little
/// above. All outlines are in his own 512 × 512 drawing space, ready to fill or stroke.
public enum BlinkyGear {
    public typealias Outline = [SIMD2<Double>]

    /// At work he is a little smaller and to the left, so the laptop fits in the same square.
    static let seat = (centre: SIMD2(212.0, 238.0), radius: 148.0)

    // MARK: Headphones

    public static let bandWidth = 20.0
    /// The band over his head, from the near ear until it goes out of sight behind him, and the rest of it.
    public static let nearBand = band(from: 0, to: 120)
    public static let farBand = band(from: 112, to: 180)
    /// The part of the band that lies on his head and shades it.
    public static let bandShade = band(from: 8, to: 100)

    public static let nearCushion = pad(from: -138, to: -160, radius: 44)
    public static let nearShell = pad(from: -160, to: -184, radius: 48)
    public static let nearFace = disc(x: -184, radius: 48)
    public static let cushionShade = pad(from: -136, to: -150, radius: 42)
    public static let farCushion = pad(from: 146, to: 158, radius: 42)
    public static let farShell = pad(from: 158, to: 184, radius: 46)

    // MARK: Laptop

    public static let deckEdge = hull(deck(desk) + deck(desk - 12))
    public static let deckTop = deck(desk)
    public static let keyboard = sheet(x: 86, from: 134, to: 200, corner: 8) { see($0, desk, $1) }
    public static let lidEdge = hull(lid(0) + lid(8))
    public static let lidBack = lid(8)
    public static let logo = circle { onLid(15 * cos($0), 68 + 15 * sin($0), 8) }

    private static let desk = -120.0
    private static let hinge = 214.0
    private static let lean = 14 * Double.pi / 180

    private static func deck(_ height: Double) -> Outline {
        sheet(x: 102, from: 84, to: hinge + 6, corner: 14) { see($0, height, $1) }
    }

    private static func lid(_ out: Double) -> Outline { sheet(x: 102, from: 0, to: 136, corner: 14) { onLid($0, $1, out) } }

    private static func onLid(_ x: Double, _ up: Double, _ out: Double) -> SIMD2<Double> {
        see(x, desk + up * cos(lean), hinge + up * sin(lean) + out)
    }

    // MARK: Drawing in space

    private static let turn = 38 * Double.pi / 180
    private static let above = 20 * Double.pi / 180

    private static func see(_ x: Double, _ y: Double, _ z: Double) -> SIMD2<Double> {
        let depth = z * cos(turn) - x * sin(turn)
        return seat.centre + SIMD2(x * cos(turn) + z * sin(turn), depth * sin(above) - y * cos(above))
    }

    private static func circle(_ point: (Double) -> SIMD2<Double>) -> Outline {
        (0..<48).map { point(2 * .pi * Double($0) / 48) }
    }

    /// Standing on edge beside his head.
    private static func disc(x: Double, radius: Double) -> Outline {
        circle { see(x, radius * cos($0), radius * 0.86 * sin($0)) }
    }

    private static func pad(from a: Double, to b: Double, radius: Double) -> Outline {
        hull(disc(x: a, radius: radius) + disc(x: b, radius: radius))
    }

    private static func band(from a: Double, to b: Double) -> Outline {
        (0...32).map { i in
            let t = (a + (b - a) * Double(i) / 32) * .pi / 180
            return see(-157 * cos(t), 157 * sin(t), 0)
        }
    }

    /// A rectangle with round corners, `x` to either side, laid on a plane.
    private static func sheet(x: Double, from low: Double, to high: Double, corner r: Double,
                              on plane: (Double, Double) -> SIMD2<Double>) -> Outline {
        [(x - r, high - r, 0.0), (r - x, high - r, 90), (r - x, low + r, 180), (x - r, low + r, 270)].flatMap { u, v, start in
            (0...6).map { i in
                let t = (start + Double(i) * 15) * .pi / 180
                return plane(u + r * cos(t), v + r * sin(t))
            }
        }
    }

    /// The outline around all the points: what a thick thing looks like from outside.
    private static func hull(_ points: Outline) -> Outline {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func half(_ points: some Sequence<SIMD2<Double>>) -> Outline {
            var out: Outline = []
            for p in points {
                while out.count > 1 {
                    let a = out[out.count - 2], u = out[out.count - 1] - a, v = p - a
                    guard u.x * v.y - u.y * v.x <= 0 else { break }
                    out.removeLast()
                }
                out.append(p)
            }
            return out.dropLast()
        }
        return half(sorted) + half(sorted.reversed())
    }
}

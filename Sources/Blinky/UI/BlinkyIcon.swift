import AppKit
import SwiftUI

/// Blinky's own outline icons: one 24-point grid, one line, round ends, no fills. Drawn in Paper ("Icons"); the paths are SVG path data.
struct BlinkyIcon: View {
    let name: Name
    /// Size of the text beside it. The drawing is a quarter larger.
    var size: CGFloat = 16
    /// Second color of the weather icons: sun, rain, snow. nil: the same color as the rest.
    var accent: Color?

    init(_ name: Name, size: CGFloat = 16, accent: Color? = nil) {
        self.name = name
        self.size = size
        self.accent = accent
    }

    var body: some View {
        let drawing = name.drawing, unit = size * 1.25 / 24
        let style = StrokeStyle(lineWidth: Self.lineWidth(size: size) * unit, lineCap: .round, lineJoin: .round)
        ZStack {
            if let second = drawing.second {
                let line = IconLine(data: second, box: drawing.box).stroke(style: style)
                if let accent { line.foregroundStyle(accent) } else { line }
            }
            if let first = drawing.first { IconLine(data: first, box: drawing.box).stroke(style: style) }
        }
        .frame(width: drawing.box.width * unit, height: drawing.box.height * unit)
        .accessibilityHidden(true)
    }

    /// On the 24-point grid. Thinner when it is large, so that all sizes look equally heavy.
    static func lineWidth(size: CGFloat) -> CGFloat { max(1.6, min(2, 2.45 - size * 0.0285)) }

    enum Name: String, CaseIterable {
        case alert, bell, bolt, bookmark, brain, calendar, check, checkCircle, checklist, chevronDown, chevronRight, circle, click, close
        case cloud, cloudMoon, cloudRain, cloudSnow, cloudSun, copy, cursor, gear, grid, hand, hare, humidity, info, key, keyboard, location
        case lock, mic, micSlash, moon, pause, play, scale, screen, sparkles, speaker, stop, sun, thermometer, timer, updown
        case waveform, wind, laptop, arrowUp

        /// The line, the line in the accent color, and the part of the grid it takes.
        var drawing: (first: String?, second: String?, box: CGRect) {
            let whole = CGRect(x: 0, y: 0, width: 24, height: 24)
            let ring = "M12 3a9 9 0 1 0 0 18a9 9 0 0 0 0-18Z"
            let lowCloud = "M6.3 20h8.4a3.6 3.6 0 0 0 .6-7.1A5 5 0 0 0 5.7 12.2A4 4 0 0 0 6.3 20Z"
            let highCloud = "M7 15.4h10a4.1 4.1 0 0 0 .7-8.1A6 6 0 0 0 6.2 6.6A4.45 4.45 0 0 0 7 15.4Z"
            let arrow = "M11.6 10.6l8.6 3.3c.7.3.7 1.2 0 1.5l-3.1 1.2c-.2.1-.4.3-.5.5l-1.2 3.1c-.3.7-1.2.7-1.5 0l-3.3-8.6c-.2-.6.4-1.2 1-1Z"
            switch self {
            case .alert: return (ring + "M12 7.8v4.7M12 16.2h.01", nil, whole)
            case .bell: return ("M12 3.2a6 6 0 0 0-6 6c0 3.4-1 5-2 6.3c-.5.7 0 1.6.8 1.6h14.4c.8 0 1.3-.9.8-1.6c-1-1.3-2-2.9-2-6.3a6 6 0 0 0-6-6ZM9.8 20.4a2.6 2.6 0 0 0 4.4 0", nil, whole)
            case .bolt: return ("M13.2 3L5 13.4c-.3.4 0 .9.5.9H11l-1 6.4c-.1.6.6.9 1 .4l8-10.4c.3-.4 0-.9-.5-.9H13l1-6.4c.1-.6-.5-.9-.8-.4Z", nil, whole)
            case .bookmark: return ("M8 3.5h8A2 2 0 0 1 18 5.5v14.1c0 .6-.7.9-1.2.6L12 16.8l-4.8 3.4c-.5.3-1.2 0-1.2-.6V5.5a2 2 0 0 1 2-2Z", nil, whole)
            case .brain: return ("M12 5.5a2.6 2.6 0 0 0-5.1-.5A3.2 3.2 0 0 0 4 9.3a3.4 3.4 0 0 0 0 5.6a3.2 3.2 0 0 0 3 4.2a2.6 2.6 0 0 0 5-.9ZM12 5.5a2.6 2.6 0 0 1 5.1-.5A3.2 3.2 0 0 1 20 9.3a3.4 3.4 0 0 1 0 5.6a3.2 3.2 0 0 1-3 4.2a2.6 2.6 0 0 1-5-.9M7.6 13.4a2.6 2.6 0 0 1 2.2-2M16.4 13.4a2.6 2.6 0 0 0-2.2-2", nil, whole)
            case .calendar: return ("M6 5h12a2.5 2.5 0 0 1 2.5 2.5V18a2.5 2.5 0 0 1-2.5 2.5H6A2.5 2.5 0 0 1 3.5 18V7.5A2.5 2.5 0 0 1 6 5ZM3.5 10.2h17M8 3v3.4M16 3v3.4", nil, whole)
            case .check: return ("M5 12.8l4.6 4.7L19.2 7", nil, whole)
            case .checkCircle: return (ring + "M8 12.3l2.8 2.8L16 9.6", nil, whole)
            case .checklist: return ("M3.5 6.6l1.7 1.7L8.4 5M3.5 16.6l1.7 1.7L8.4 15M12.5 6.8h8M12.5 16.8h8", nil, whole)
            case .chevronDown: return ("M5.5 9l6.5 6.5L18.5 9", nil, CGRect(x: 4, y: 6.5, width: 16, height: 11.5))
            case .chevronRight: return ("M9 5.5l6.5 6.5L9 18.5", nil, CGRect(x: 6.5, y: 4, width: 11.5, height: 16))
            case .circle: return (ring, nil, whole)
            case .click: return (arrow + "M7.6 16.6A7 7 0 1 1 16.6 7.6", nil, whole)
            case .close: return ("M6 6l12 12M18 6L6 18", nil, whole)
            case .cloud: return ("M7 18.8h10a4.3 4.3 0 0 0 .7-8.5A6 6 0 0 0 6.2 9.6A4.7 4.7 0 0 0 7 18.8Z", nil, whole)
            case .cloudMoon: return (lowCloud + "M11.8 6.5A5.4 5.4 0 0 1 15 2.6a4.7 4.7 0 0 0 6 6.1A5.4 5.4 0 0 1 18.5 11.4", nil, whole)
            case .cloudRain: return (highCloud, "M8.6 18.6l-1 2.5M12.6 18.6l-1 2.5M16.6 18.6l-1 2.5", whole)
            case .cloudSnow: return (highCloud, "M8 18.7h.01M12 18.7h.01M16 18.7h.01M10 21.6h.01M14 21.6h.01", whole)
            case .cloudSun: return (lowCloud, "M12.3 7A3.4 3.4 0 1 1 17.9 10.4M15.5 1.7v.6M19.9 3.6l-.4.4M21.8 8h-.6M11.1 3.6l.4.4M19.9 12.4l-.2-.2", whole)
            case .copy: return ("M10.5 8.5h7a2.5 2.5 0 0 1 2.5 2.5v7a2.5 2.5 0 0 1-2.5 2.5h-7A2.5 2.5 0 0 1 8 18v-7a2.5 2.5 0 0 1 2.5-2.5ZM4.8 15.2A2.3 2.3 0 0 1 4 13.5V6A2.5 2.5 0 0 1 6.5 3.5H14c.7 0 1.3.3 1.7.8", nil, whole)
            case .cursor: return ("M5.9 4.6l13.9 5.4c.7.3.7 1.2 0 1.5l-5.6 2.2c-.2.1-.4.3-.5.5l-2.2 5.6c-.3.7-1.2.7-1.5 0L4.6 5.9c-.3-.8.5-1.6 1.3-1.3Z", nil, whole)
            case .gear: return ("M10.39 5.29L10.64 2.9A9.2 9.2 0 0 1 13.36 2.9L13.61 5.29A6.9 6.9 0 0 1 15.61 6.12L17.47 4.6A9.2 9.2 0 0 1 19.4 6.53L17.88 8.39A6.9 6.9 0 0 1 18.71 10.39L21.1 10.64A9.2 9.2 0 0 1 21.1 13.36L18.71 13.61A6.9 6.9 0 0 1 17.88 15.61L19.4 17.47A9.2 9.2 0 0 1 17.47 19.4L15.61 17.88A6.9 6.9 0 0 1 13.61 18.71L13.36 21.1A9.2 9.2 0 0 1 10.64 21.1L10.39 18.71A6.9 6.9 0 0 1 8.39 17.88L6.53 19.4A9.2 9.2 0 0 1 4.6 17.47L6.12 15.61A6.9 6.9 0 0 1 5.29 13.61L2.9 13.36A9.2 9.2 0 0 1 2.9 10.64L5.29 10.39A6.9 6.9 0 0 1 6.12 8.39L4.6 6.53A9.2 9.2 0 0 1 6.53 4.6L8.39 6.12A6.9 6.9 0 0 1 10.39 5.29ZM12 9.2a2.8 2.8 0 1 0 0 5.6a2.8 2.8 0 0 0 0-5.6Z", nil, whole)
            case .grid: return (["5.5 3.5", "15.5 3.5", "5.5 13.5", "15.5 13.5"].map { "M\($0)h3a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2h-3a2 2 0 0 1-2-2v-3a2 2 0 0 1 2-2Z" }.joined(), nil, whole)
            case .hand: return ("M8 13.8V6.2a1.6 1.6 0 0 1 3.2 0V11M11.2 11V4.6a1.6 1.6 0 0 1 3.2 0V11M14.4 11V6.2a1.6 1.6 0 0 1 3.2 0V11.5M17.6 11.5V9a1.5 1.5 0 0 1 3 0v5.2a6.8 6.8 0 0 1-6.8 6.8h-1.2c-2.4 0-4.2-1-5.5-3.1l-3.7-4.9a1.6 1.6 0 0 1 2.5-2L8 13.8", nil, whole)
            case .hare: return ("M8.6 11.2C7.2 8.2 6.4 2.9 8.6 2.9S11.6 7.6 11.8 10h.4C12.4 7.6 13.2 2.9 15.4 2.9S16.8 8.2 15.4 11.2A5.6 5.6 0 1 1 8.6 11.2ZM9.9 15.3h.01M14.1 15.3h.01", nil, whole)
            case .humidity: return ("M12 3.2c3 3.2 6.3 7 6.3 11a6.3 6.3 0 0 1-12.6 0C5.7 10.2 9 6.4 12 3.2ZM9.2 14.6a2.8 2.8 0 0 0 2.6 2.6", nil, whole)
            case .info: return (ring + "M12 11.4v4.9M12 7.8h.01", nil, whole)
            case .key: return ("M8 11.5a4.5 4.5 0 1 0 0 9a4.5 4.5 0 0 0 0-9ZM11.2 12.8L20.5 3.5M15.2 8.8l2.9 2.9M18.6 5.4l2 2", nil, whole)
            case .keyboard: return ("M5.3 5.8h13.4a2.6 2.6 0 0 1 2.6 2.6v7.2a2.6 2.6 0 0 1-2.6 2.6H5.3a2.6 2.6 0 0 1-2.6-2.6V8.4a2.6 2.6 0 0 1 2.6-2.6ZM7 10h.01M10.3 10h.01M13.7 10h.01M17 10h.01M8.8 14.2h6.4", nil, whole)
            case .location: return ("M19.4 3.9L4 10.1c-.8.3-.8 1.4.1 1.6l6.4 1.8l1.8 6.4c.2.9 1.3.9 1.6.1L20.1 4.6c.2-.5-.2-.9-.7-.7Z", nil, whole)
            case .lock: return ("M7.5 10.5h9A2.5 2.5 0 0 1 19 13v5a2.5 2.5 0 0 1-2.5 2.5h-9A2.5 2.5 0 0 1 5 18v-5a2.5 2.5 0 0 1 2.5-2.5ZM8 10.5V7.3a4 4 0 0 1 8 0v3.2", nil, whole)
            case .mic: return ("M12 3a3.2 3.2 0 0 0-3.2 3.2v5a3.2 3.2 0 0 0 6.4 0v-5A3.2 3.2 0 0 0 12 3ZM5.6 11.2a6.4 6.4 0 0 0 12.8 0M12 17.6V21M9 21h6", nil, whole)
            case .micSlash: return ("M15.2 10.6V6.2a3.2 3.2 0 0 0-6.1-1.4M8.8 8.8v2.4a3.2 3.2 0 0 0 4.6 2.9M5.6 11.2a6.4 6.4 0 0 0 10 5.3M18.4 11.2c0 .9-.2 1.7-.5 2.4M12 17.6V21M9 21h6M4 3.8l16 16.4", nil, whole)
            case .moon: return ("M20.5 14.2A8.6 8.6 0 1 1 9.8 3.5a8 8 0 0 0 10.7 10.7Z", nil, whole)
            case .pause: return ("M8.5 5v14M15.5 5v14", nil, whole)
            case .play: return ("M7 5.3c0-1.2 1.3-1.9 2.3-1.3l10 6.7c.9.6.9 2 0 2.6l-10 6.7c-1 .6-2.3-.1-2.3-1.3Z", nil, whole)
            case .scale: return ("M12 3.5v17M8 20.5h8M5 7h14M5 7l-2.5 6a2.7 2.7 0 0 0 5 0ZM19 7l-2.5 6a2.7 2.7 0 0 0 5 0Z", nil, whole)
            case .screen: return ("M5 4h14a2.5 2.5 0 0 1 2.5 2.5v8A2.5 2.5 0 0 1 19 17H5a2.5 2.5 0 0 1-2.5-2.5v-8A2.5 2.5 0 0 1 5 4ZM12 17v3.5M8 20.5h8", nil, whole)
            case .sparkles: return ("M10 5.5c.9 5 2.5 6.6 7.5 7.5c-5 .9-6.6 2.5-7.5 7.5c-.9-5-2.5-6.6-7.5-7.5c5-.9 6.6-2.5 7.5-7.5ZM18.5 3v4.6M16.2 5.3h4.6", nil, whole)
            case .speaker: return ("M11 5.2v13.6c0 .8-.9 1.2-1.5.7L5.6 16H4a1.5 1.5 0 0 1-1.5-1.5v-5A1.5 1.5 0 0 1 4 8h1.6l3.9-3.5c.6-.5 1.5-.1 1.5.7ZM14.8 9a4.5 4.5 0 0 1 0 6M17.8 6a9 9 0 0 1 0 12", nil, whole)
            case .stop: return ("M8 5h8a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3H8a3 3 0 0 1-3-3V8a3 3 0 0 1 3-3Z", nil, whole)
            case .sun: return (nil, "M12 8a4 4 0 1 0 0 8a4 4 0 0 0 0-8ZM12 2.6v1.8M12 19.6v1.8M2.6 12h1.8M19.6 12h1.8M5.35 5.35l1.3 1.3M17.35 17.35l1.3 1.3M18.65 5.35l-1.3 1.3M6.65 17.35l-1.3 1.3", whole)
            case .thermometer: return ("M14.9 13.2V5.9a2.9 2.9 0 0 0-5.8 0v7.3a4.6 4.6 0 1 0 5.8 0ZM12 9.6v7.2", nil, whole)
            case .timer: return ("M12 6a7.5 7.5 0 1 0 0 15a7.5 7.5 0 0 0 0-15ZM12 9.8v3.9M9.5 2.8h5M18.4 7.1l1.2-1.2", nil, whole)
            case .updown: return ("M7.5 9l4.5-4.5L16.5 9M7.5 15l4.5 4.5l4.5-4.5", nil, CGRect(x: 5.5, y: 2.5, width: 13, height: 19))
            case .waveform: return ("M3.5 10v4M7.75 6.5v11M12 3.5v17M16.25 7.5v9M20.5 10.5v3", nil, whole)
            case .wind: return ("M3 9h8.8a2.7 2.7 0 1 0-2.5-3.7M3 12.5h15.3a2.8 2.8 0 1 0-2-4.76M3 16h10.6a2.6 2.6 0 1 1-2.4 3.5", nil, whole)
            case .laptop: return ("M6.5 5h11a1.8 1.8 0 0 1 1.8 1.8v8.4H4.7V6.8A1.8 1.8 0 0 1 6.5 5ZM2.5 18.6h19", nil, whole)
            case .arrowUp: return ("M12 20V4.5M5.5 11L12 4.5l6.5 6.5", nil, whole)
            }
        }
    }
}

private struct IconLine: Shape {
    let data: String
    let box: CGRect

    func path(in rect: CGRect) -> Path {
        let unit = rect.width / box.width
        return Path(SVGPath.path(data)).applying(CGAffineTransform(scaleX: unit, y: unit).translatedBy(x: -box.minX, y: -box.minY))
    }
}

/// Reads SVG path data: the commands M L H V C S A Z, absolute and relative.
enum SVGPath {
    private static let cache = NSCache<NSString, CGPath>()

    static func path(_ data: String) -> CGPath {
        if let known = cache.object(forKey: data as NSString) { return known }
        let path = parse(data) ?? CGMutablePath()
        cache.setObject(path, forKey: data as NSString)
        return path
    }

    /// nil when there is something in it that can't be read.
    static func parse(_ data: String) -> CGPath? {
        let text = Array(data.utf8)
        var index = 0

        func skipSpace() { while index < text.count, text[index] == 32 || text[index] == 44 { index += 1 } }
        func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
        func number() -> Double? {
            skipSpace()
            let start = index
            var hasDot = false
            if index < text.count, text[index] == 45 { index += 1 }
            while index < text.count {
                if text[index] == 46, !hasDot { hasDot = true } else if !(48...57).contains(text[index]) { break }
                index += 1
            }
            return Double(String(decoding: text[start..<index], as: UTF8.self))
        }

        let path = CGMutablePath()
        var here = CGPoint.zero, start = CGPoint.zero
        /// The second control point of the curve before, for S.
        var control: CGPoint?
        var command: UInt8 = 0
        while true {
            skipSpace()
            guard index < text.count else { return path }
            if isLetter(text[index]) {
                command = text[index]
                index += 1
            } else if command == 0 || command == 90 || command == 122 {
                return nil
            }
            let isRelative = command >= 97
            func point() -> CGPoint? {
                guard let x = number(), let y = number() else { return nil }
                return isRelative ? CGPoint(x: here.x + x, y: here.y + y) : CGPoint(x: x, y: y)
            }
            var nextControl: CGPoint?
            switch command | 32 {
            case UInt8(ascii: "m"):
                guard let to = point() else { return nil }
                path.move(to: to)
                (here, start) = (to, to)
                command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                guard let to = point() else { return nil }
                path.addLine(to: to)
                here = to
            case UInt8(ascii: "h"):
                guard let x = number() else { return nil }
                here.x = isRelative ? here.x + x : x
                path.addLine(to: here)
            case UInt8(ascii: "v"):
                guard let y = number() else { return nil }
                here.y = isRelative ? here.y + y : y
                path.addLine(to: here)
            case UInt8(ascii: "c"):
                guard let first = point(), let second = point(), let to = point() else { return nil }
                path.addCurve(to: to, control1: first, control2: second)
                (here, nextControl) = (to, second)
            case UInt8(ascii: "s"):
                let first = control.map { CGPoint(x: 2 * here.x - $0.x, y: 2 * here.y - $0.y) } ?? here
                guard let second = point(), let to = point() else { return nil }
                path.addCurve(to: to, control1: first, control2: second)
                (here, nextControl) = (to, second)
            case UInt8(ascii: "a"):
                guard let width = number(), number() != nil, number() != nil, let isLarge = number(), let sweeps = number(), let to = point() else { return nil }
                addArc(to: path, from: here, to: to, radius: width, isLarge: isLarge != 0, sweeps: sweeps != 0)
                here = to
            case UInt8(ascii: "z"):
                path.closeSubpath()
                here = start
            default:
                return nil
            }
            control = nextControl
        }
    }

    /// Only circles: the icons have no other ellipses.
    private static func addArc(to path: CGMutablePath, from: CGPoint, to: CGPoint, radius: Double, isLarge: Bool, sweeps: Bool) {
        let half = CGPoint(x: (to.x - from.x) / 2, y: (to.y - from.y) / 2)
        let distance = hypot(half.x, half.y)
        guard distance > 0 else { return }
        let radius = max(radius, distance)
        let height = (radius * radius - distance * distance).squareRoot() * (isLarge == sweeps ? -1 : 1)
        let center = CGPoint(x: from.x + half.x - half.y / distance * height, y: from.y + half.y + half.x / distance * height)
        path.addArc(center: center, radius: radius, startAngle: atan2(from.y - center.y, from.x - center.x),
                    endAngle: atan2(to.y - center.y, to.x - center.x), clockwise: !sweeps)
    }
}

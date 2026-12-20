import CoreGraphics

/// The notch Blinky lives in. A display without one gets a small pretend notch at the top center.
public struct IslandNotch: Equatable, Sendable {
    public var size: CGSize
    public var isReal: Bool

    public init(size: CGSize, isReal: Bool) {
        self.size = size
        self.isReal = isReal
    }

    public static let pretend = IslandNotch(size: CGSize(width: 120, height: 26), isReal: false)

    /// Whether the pointer is where Blinky waits: on the notch, or at the very edge of the screen where a display
    /// without one would have it (the menu bar below belongs to other apps). `point` as in `IslandLayout`.
    public func isUnder(_ point: CGPoint) -> Bool {
        abs(point.x) <= size.width / 2 && point.y >= 0 && point.y <= (isReal ? size.height : 3)
    }
}

/// What the island is showing.
public enum IslandStage: Equatable, Sendable {
    /// As big as the notch itself, so nothing is to be seen.
    case hidden
    /// The pointer is on the notch: Blinky looks out from behind it.
    case peek
    /// Blinky under the notch. `controls`: room for this many buttons on each side of it.
    case face(controls: Int)
    /// Blinky with something to say. Without words the cards get the whole width, and he sits beside the notch.
    /// `fieldHeight`: the user can type, always along the bottom. With nothing else there (`contentHeight` 0) Blinky stays where he is in `face`.
    case open(contentHeight: CGFloat, hasWords: Bool, fieldHeight: CGFloat = 0)
}

/// The size of the island and Blinky's place in it. x is measured from the island's center, y from the top of the screen.
public struct IslandLayout: Equatable, Sendable {
    public var size: CGSize
    public var bottomRadius: CGFloat
    /// The small outward curves where the island meets the edge of the screen.
    public var flare: CGFloat
    public var blinkyCenter: CGPoint
    /// Side of Blinky's square. His body fills two thirds of it; the rest is for his glow and the marks around him.
    public var blinkySize: CGFloat
    public var contentTop: CGFloat
    /// Where the user types, x from the island's center like everything here.
    public var field: CGRect?
    /// The island is black down to the notch's lower edge. From there the black melts evenly into the glass, down to
    /// this much at the bottom edge.
    public static let glassShade = 0.12
    /// Blinky's square at his largest, which is what he is drawn at.
    public static let fullBlinky: CGFloat = 96
    public static let openWidth: CGFloat = 408
    /// Room for Blinky to the left of his words.
    public static let wordsInset: CGFloat = 88
    public static let edge: CGFloat = 14
    /// The least room for words: enough for Blinky beside them, with the same space below him as in `face`.
    public static let wordsHeight: CGFloat = 66
    private static let fieldGap: CGFloat = 12

    public static let fieldWidth = openWidth - 2 * edge
    private static let faceMiddle: CGFloat = 31
    private static func faceCenter(below notchHeight: CGFloat) -> CGPoint { CGPoint(x: 0, y: notchHeight + 36) }
    /// The strip beside the notch that holds `count` buttons.
    public static func wing(buttons count: Int) -> CGFloat { 10 + 32 * CGFloat(count) }
    /// Blinky sits beside the notch, to the left of the buttons there. It leaves room for two of them.
    public var blinkyIsBesideNotch: Bool { blinkyCenter.x < 0 && blinkyCenter.y < contentTop }

    public init(_ stage: IslandStage, notch: IslandNotch) {
        let width = notch.size.width, height = notch.size.height
        contentTop = height + 6
        switch stage {
        case .hidden:
            size = CGSize(width: width, height: notch.isReal ? height : 0)
            bottomRadius = 10
            flare = 0
            blinkyCenter = CGPoint(x: 0, y: height / 2)
            blinkySize = 24
        case .peek:
            size = CGSize(width: width + 20, height: height + 46)
            bottomRadius = 24
            flare = 8
            blinkyCenter = CGPoint(x: 0, y: height + 13) // The top of his head is still behind it.
            blinkySize = 66
        case .face(let controls):
            size = CGSize(width: max(controls > 0 ? width + 2 * Self.wing(buttons: controls) : width + 34, 212), height: height + 88)
            bottomRadius = 32
            flare = 9
            blinkyCenter = Self.faceCenter(below: height)
            blinkySize = Self.fullBlinky
        case let .open(contentHeight, hasWords, fieldHeight):
            let isAlone = fieldHeight > 0 && contentHeight == 0
            let showsFace = hasWords || isAlone
            var bottom = contentTop + max(contentHeight, showsFace ? Self.wordsHeight : 0)
            if fieldHeight > 0 {
                field = CGRect(x: -Self.fieldWidth / 2, y: bottom + Self.fieldGap, width: Self.fieldWidth, height: fieldHeight)
                bottom += Self.fieldGap + fieldHeight
            }
            size = CGSize(width: Self.openWidth, height: bottom + Self.edge)
            bottomRadius = 32
            flare = 9
            blinkyCenter = isAlone ? Self.faceCenter(below: height) : showsFace ? CGPoint(x: -Self.openWidth / 2 + 45, y: contentTop + Self.faceMiddle)
                : CGPoint(x: -Self.openWidth / 2 + 32, y: height / 2 + 2)
            blinkySize = isAlone ? Self.fullBlinky : showsFace ? 86 : 38
        }
    }

    /// Whether `point` (same coordinates) is on the island, with a little slack around it.
    public func contains(_ point: CGPoint, slack: CGFloat = 3) -> Bool {
        size.height > 0 && abs(point.x) <= size.width / 2 + slack && point.y >= 0 && point.y <= size.height + slack
    }
}

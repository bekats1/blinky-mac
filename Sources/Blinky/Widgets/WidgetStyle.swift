import BlinkyCore
import SwiftUI

/// Blinky's own colors (the ones he turns into), for his cards and his Settings.
enum BlinkyPalette {
    static let honey = rgb(0xF5B321), sky = rgb(0x4F9DEB), teal = rgb(0x38B9CC), violet = rgb(0x7F76E3)
    static let leaf = rgb(0x6FBF4A), coral = rgb(0xFF6F86), red = rgb(0xE5402E), sand = rgb(0xB9A985)
    /// Text on honey, in light and dark alike.
    static let ink = rgb(0x1D1D1F)

    static func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The neutral colors of the cards. Dark is also what they wear on the island's glass, so its text is brighter than in windows.
enum WidgetColors {
    static let text = BlinkyTheme.dynamic(0x1C1C1C, 0xF0F0F0), secondary = BlinkyTheme.dynamic(0x616161, 0xB4B4B8)
    /// White words stand on it, so it is the same in light and dark.
    static let redPill = BlinkyPalette.rgb(0xC4281A)
    static let yellow = BlinkyPalette.rgb(0xFFD23F)

    /// Black on light, white on dark: edges, tracks and thin lines.
    static func shade(_ scheme: ColorScheme, light: Double, dark: Double) -> Color {
        scheme == .dark ? .white.opacity(dark) : .black.opacity(light)
    }

    /// A calendar's own color, only as much darker (or lighter) as it needs to be seen on the card.
    static func calendar(_ hex: UInt32, _ scheme: ColorScheme) -> Color { BlinkyPalette.rgb(visible(hex, isDark: scheme == .dark)) }

    static func visible(_ hex: UInt32, isDark: Bool) -> UInt32 {
        let card: UInt32 = isDark ? 0x323232 : 0xFFFFFF, end = isDark ? 255.0 : 0
        func mixed(_ amount: Double) -> UInt32 {
            [16, 8, 0].reduce(0) { result, shift in
                let part = Double(hex >> UInt32(shift) & 0xFF)
                return result | UInt32((part + (end - part) * amount).rounded()) << UInt32(shift)
            }
        }
        return stride(from: 0, to: 1, by: 0.05).lazy.map(mixed).first { contrast($0, card) >= 3 } ?? mixed(1)
    }

    /// As WCAG counts it: 1 for the same color, 21 for black on white.
    static func contrast(_ one: UInt32, _ other: UInt32) -> Double {
        func light(_ hex: UInt32) -> Double {
            func part(_ shift: UInt32) -> Double {
                let value = Double(hex >> shift & 0xFF) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        let pair = [light(one), light(other)]
        return (pair.max()! + 0.05) / (pair.min()! + 0.05)
    }
}

extension Sky {
    static let wet = BlinkyPalette.rgb(0x9BE8FF)

    /// White on the weather card, with the sun, rain or snow in its own color.
    /// Storm, fog and sleet have no drawing of their own; the word beside it says which it is.
    func icon(isDay: Bool = true) -> (name: BlinkyIcon.Name, accent: Color) {
        let sun = BlinkyPalette.rgb(0xFFDD33)
        switch self {
        case .clear: return isDay ? (.sun, sun) : (.moon, .white)
        case .partlyCloudy: return isDay ? (.cloudSun, sun) : (.cloudMoon, .white)
        case .cloudy, .fog: return (.cloud, .white)
        case .drizzle, .rain, .storm: return (.cloudRain, Self.wet)
        case .sleet: return (.cloudSnow, Self.wet)
        case .snow: return (.cloudSnow, .white)
        }
    }
}

private struct WidgetNowKey: EnvironmentKey { static let defaultValue: Date? = nil }

extension EnvironmentValues {
    /// Only for the sheets of samples: the moment the cards stand still at. nil: now.
    var widgetNow: Date? {
        get { self[WidgetNowKey.self] }
        set { self[WidgetNowKey.self] = newValue }
    }
}

extension View {
    /// One line of text in a row of this height, whatever height its font asks for (Georgian letters ask for more).
    func line(_ height: CGFloat) -> some View {
        lineLimit(1).fixedSize(horizontal: false, vertical: true).frame(height: height)
    }
}

/// The surface of a card that has no picture of its own: white with a thin edge, or nearly solid gray,
/// so that small print can be read whatever is behind the glass.
struct WidgetCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(WidgetColors.text)
            .background(shape.fill(colorScheme == .dark ? BlinkyPalette.rgb(0x323232).opacity(0.86) : .white))
            .overlay(shape.strokeBorder(WidgetColors.shade(colorScheme, light: 0.07, dark: 0.06)).allowsHitTesting(false))
    }
}

/// A small heading: a colored icon and a title, with something on the right.
struct WidgetHeading<Trailing: View>: View {
    let icon: BlinkyIcon.Name
    let color: Color
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            BlinkyIcon(icon, size: 13).foregroundStyle(color)
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(WidgetColors.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(minHeight: 16)
            Spacer(minLength: 2)
            trailing
        }
        .frame(minHeight: 18)
    }
}

extension WidgetHeading where Trailing == EmptyView {
    init(icon: BlinkyIcon.Name, color: Color, title: String) { self.init(icon: icon, color: color, title: title) { EmptyView() } }
}

/// A quiet text button: "Undo". Works in windows that never take the keyboard.
struct WidgetTextButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(height: 26)
                .foregroundStyle(colorScheme == .dark ? .white : WidgetColors.text)
                .background(Capsule().fill(WidgetColors.shade(colorScheme, light: isHovered ? 0.14 : 0.08, dark: isHovered ? 0.26 : 0.16)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

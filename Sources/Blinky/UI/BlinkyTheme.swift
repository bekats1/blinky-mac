import SwiftUI

/// The neutral colors of Blinky's windows and cards, in light and dark (the color tokens in Paper). Only Blinky himself is colorful.
enum BlinkyTheme {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.uiIsDark ? color(dark) : color(light) })
    }

    static let page = dynamic(0xFFFFFF, 0x1A1A1A)
    /// Sidebars and groups of settings.
    static let card = dynamic(0xF5F5F5, 0x242424)
    static let control = dynamic(0xE6E6E6, 0x383838)
    /// The chosen part of a control.
    static let selected = dynamic(0xFFFFFF, 0x5C5C5C)
    static let text = dynamic(0x1C1C1C, 0xEDEDED)
    static let secondary = dynamic(0x616161, 0xA3A3A3)
    /// The main button, switches that are on.
    static let strong = dynamic(0x1C1C1C, 0xF0F0F0)
    static let onStrong = dynamic(0xFFFFFF, 0x1C1C1C)

    // For text, icons and thin lines: darker on light, lighter on dark. All but the green keep a contrast of 4.5 and can be
    // read as small text.
    static let red = dynamic(0xC4281A, 0xFF7A6B)
    static let violet = dynamic(0x6357D3, 0xA9A2FF)
    static let teal = dynamic(0x0B7A8C, 0x5BD0E0)
    static let green = dynamic(0x2B9A41, 0x30D158)
}

extension View {
    /// Every page that uses `BlinkyTheme`: its text color. Small print says `BlinkyTheme.secondary` itself: `.secondary` in a
    /// `Text` stays the system's lighter gray.
    func blinkyTheme() -> some View { foregroundStyle(BlinkyTheme.text, BlinkyTheme.secondary) }
}

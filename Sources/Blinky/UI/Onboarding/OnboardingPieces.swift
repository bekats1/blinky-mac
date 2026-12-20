import AppKit
import BlinkyCore
import SwiftUI

/// Colors that only the first-run window needs: thin edges, keys, and the switch of System Settings.
enum OnboardingColor {
    static let edge = shade(light: .black.withAlphaComponent(0.08), dark: .white.withAlphaComponent(0.12))
    static let field = Color(white: 0.5).opacity(0.35)
    static let idleButton = shade(light: .black.withAlphaComponent(0.12), dark: .white.withAlphaComponent(0.18))
    /// Buttons beside the main one.
    static let quiet = BlinkyTheme.dynamic(0xF5F5F5, 0x383838)
    static let key = BlinkyTheme.dynamic(0xFFFFFF, 0x444444)
    static let keyRing = shade(light: .black.withAlphaComponent(0.08), dark: .clear)
    static let keyShine = shade(light: .clear, dark: .white.withAlphaComponent(0.14))
    static let keyFoot = shade(light: .black.withAlphaComponent(0.16), dark: NSColor(white: 0x12 / 255, alpha: 1))
    static let keyName = shade(light: .black.withAlphaComponent(0.62), dark: .white.withAlphaComponent(0.72))
    static let row = BlinkyTheme.dynamic(0xFFFFFF, 0x2E2E2E)
    static let rowEdge = shade(light: .black.withAlphaComponent(0.06), dark: .white.withAlphaComponent(0.08))
    static let switchOn = Color(nsColor: NSColor(srgbRed: 0x0A / 255, green: 0x84 / 255, blue: 1, alpha: 1))
    static let ink = Color(nsColor: NSColor(srgbRed: 0x1C / 255, green: 0x1C / 255, blue: 0x1C / 255, alpha: 1))
    static let close = Color(nsColor: NSColor(srgbRed: 1, green: 0x5F / 255, blue: 0x57 / 255, alpha: 1))

    private static func shade(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.uiIsDark ? dark : light })
    }
}

/// Close, and the two that this window doesn't have.
struct OnboardingWindowButtons: View {
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onClose) {
                Circle().fill(OnboardingColor.close)
                    .overlay { if isHovered { BlinkyIcon(.close, size: 7).foregroundStyle(.black.opacity(0.6)) } }
                    .frame(width: 12, height: 12)
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityLabel("Close")
            ForEach(0..<2, id: \.self) { _ in Circle().fill(OnboardingColor.idleButton).frame(width: 12, height: 12).accessibilityHidden(true) }
        }
        .onHover { isHovered = $0 }
    }
}

struct OnboardingProgress: View {
    let step: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1..<7) { mark in
                Capsule(style: .circular).fill(BlinkyTheme.text).opacity(mark <= step ? 1 : 0.18).frame(width: mark == step ? 22 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step) of 6")
    }
}

/// One of the buttons at the bottom.
struct OnboardingAnswer: View {
    let answer: OnboardingPage.Answer
    let isOnly: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(answer.label).tracking(OnboardingStyle.textTracking).lineLimit(1) }
            .buttonStyle(Style(isMain: answer.isMain, grows: answer.grows))
            .disabled(!answer.isEnabled)
            // Return is the main answer.
            .keyboardShortcut(answer.isMain || isOnly ? .defaultAction : nil)
    }

    private struct Style: ButtonStyle {
        let isMain: Bool
        let grows: Bool
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 16, weight: isMain ? .semibold : .medium))
                .foregroundStyle(isMain ? BlinkyTheme.onStrong : BlinkyTheme.text)
                .fixedSize()
                .padding(.horizontal, 24)
                .frame(maxWidth: grows ? .infinity : nil)
                .frame(height: 48)
                .background(isMain ? BlinkyTheme.strong : OnboardingColor.quiet, in: Capsule(style: .circular))
                .contentShape([.interaction, .focusEffect], Capsule(style: .circular))
                .compositingGroup()
                .opacity(isEnabled ? configuration.isPressed ? 0.8 : 1 : 0.35)
        }
    }
}

/// An AI to think with.
struct OnboardingChoice: View {
    let name: String
    var detail: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { OnboardingChoiceLabel(name: name, detail: detail, isSelected: isSelected) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct OnboardingChoiceLabel: View {
    let name: String
    var detail: String?
    let isSelected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: detail == nil ? 21 : 20, style: .circular)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 15, weight: isSelected || detail != nil ? .semibold : .medium)).frame(height: 20)
                if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(BlinkyTheme.secondary).frame(height: 17) }
            }
            .lineLimit(1)
            if detail != nil {
                Spacer(minLength: 8)
                if isSelected { BlinkyIcon(.checkCircle, size: 14.4) }
            }
        }
        .foregroundStyle(BlinkyTheme.text)
        .padding(.leading, detail == nil ? 10 : 18).padding(.trailing, detail == nil ? 10 : 16)
        .frame(maxWidth: .infinity)
        .frame(height: detail == nil ? 42 : 66)
        .background(BlinkyTheme.card, in: shape)
        .overlay { if isSelected { shape.strokeBorder(BlinkyTheme.strong, lineWidth: 2) } }
        .contentShape([.interaction, .focusEffect], shape)
    }
}

/// Something to paste into Terminal.
struct OnboardingCommand: View {
    let command: String
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(command).font(.custom("Menlo", size: 12)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                isCopied = true
            } label: {
                BlinkyIcon(isCopied ? .check : .copy, size: 9.6).foregroundStyle(BlinkyTheme.text)
                    .frame(width: 28, height: 28).background(BlinkyTheme.control, in: Circle())
                    .contentShape([.interaction, .focusEffect], Circle())
            }
            .buttonStyle(.plain)
            .help(isCopied ? "Copied" : "Copy")
            .accessibilityLabel(isCopied ? "Copied" : "Copy \(command)")
        }
        .padding(.leading, 18).padding(.trailing, 8)
        .frame(height: 44)
        .background(BlinkyTheme.card, in: Capsule(style: .circular))
        .task(id: isCopied) {
            guard isCopied else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            isCopied = false
        }
    }
}

/// The row to look for in System Settings.
struct OnboardingHint: View {
    var body: some View {
        HStack(spacing: 12) {
            OnboardingBadge()
            Text("Blinky").font(.system(size: 15, weight: .medium))
            Spacer()
            Capsule(style: .circular).fill(OnboardingColor.switchOn).frame(width: 42, height: 24)
                .overlay(alignment: .trailing) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).frame(width: 20, height: 20).padding(2)
                }
        }
        .padding(.leading, 14).padding(.trailing, 16)
        .frame(width: 300, height: 60)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .circular).fill(OnboardingColor.row).shadow(color: .black.opacity(0.08), radius: 12, y: 8)
        }
        .overlay(RoundedRectangle(cornerRadius: 20, style: .circular).strokeBorder(OnboardingColor.rowEdge))
        .overlay(alignment: .topLeading) {
            OnboardingPointer.arrow(fill: .black, line: 2).frame(width: 26, height: 32).offset(x: 268, y: 34)
        }
        .accessibilityElement()
        .accessibilityLabel("Look for Blinky in the list and turn on the switch next to it")
    }
}

/// Blinky on black, as his app icon.
private struct OnboardingBadge: View {
    @State private var blinky: BlinkyPerformer = {
        let blinky = BlinkyPerformer()
        blinky.frozenLook = BlinkyAnimator(.idle).look(at: 0, lively: false)
        return blinky
    }()

    var body: some View {
        BlinkyView(performer: blinky, size: 32, isPaused: true)
            .background(OnboardingColor.ink)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .circular))
    }
}

/// The pointer that he would like to move, beside him.
struct OnboardingPointer: View {
    var body: some View {
        Self.arrow(fill: OnboardingColor.ink, line: 1.8)
            .frame(width: 54, height: 66)
            .rotationEffect(.degrees(8), anchor: .topLeading)
            .offset(x: 82 + 27, y: 62 + 33)
            .accessibilityHidden(true)
    }

    static func arrow(fill: Color, line: CGFloat) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 26, y: size.height / 32)
            let path = Path(SVGPath.path("M3 2.5V24l5.2-4.8 3.6 8.4 4.5-1.9-3.6-8.3h7.1L3 2.5Z"))
            context.fill(path, with: .color(fill))
            context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: line, lineJoin: .round))
        }
    }
}

/// The user's shortcut, as keys: the small ones on top, Space below.
struct OnboardingKeys: View {
    let keys: [(sign: String, name: String)]

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) { ForEach(keys.dropLast(), id: \.sign) { key($0.sign, $0.name, width: 90) } }
            if let last = keys.last { key(last.sign, last.name, width: 192) }
        }
        .accessibilityElement()
        .accessibilityLabel(keys.map { $0.name.isEmpty ? $0.sign : $0.name }.joined(separator: ", "))
    }

    private func key(_ sign: String, _ name: String, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .circular)
        return VStack(spacing: 3) {
            Text(sign).font(.system(size: name.isEmpty ? 20 : 27, weight: .medium)).frame(height: name.isEmpty ? 26 : 30)
            if !name.isEmpty { Text(name).font(.system(size: 13)).foregroundStyle(OnboardingColor.keyName).frame(height: 16) }
        }
        .frame(width: width, height: 78)
        .background(OnboardingColor.key, in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [OnboardingColor.keyShine, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.2))))
        .background(shape.fill(OnboardingColor.keyFoot).offset(y: 4))
        .background(shape.inset(by: -1).fill(OnboardingColor.keyRing))
    }
}

/// Thirteen bars that move with the user's voice.
struct OnboardingVoiceBars: View {
    @ObservedObject var voice: OnboardingVoice
    let problem: String?

    /// How high each bar is for a clear voice, so that they don't all move alike.
    private static let shape: [CGFloat] = [10, 18, 30, 22, 38, 26, 14, 24, 36, 20, 32, 16, 10]
    /// The level of a clear voice: shouting goes a little higher.
    static let clear = 0.7

    /// The height of bar `index`: the middle bar follows the loudest level, the outer ones the quieter.
    /// Worked out here, with explicit types, because Swift 6.1 can't type-check it inline in reasonable time.
    private func barHeight(_ index: Int) -> CGFloat {
        let level: Double = voice.levels[abs(index - Self.shape.count / 2)]
        let rise = CGFloat(level / Self.clear)
        return 6 + (Self.shape[index] - 6) * rise
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ForEach(Self.shape.indices, id: \.self) { index in
                    Capsule(style: .circular).fill(BlinkyTheme.strong).frame(width: 6, height: barHeight(index))
                }
            }
            .animation(.linear(duration: 0.07), value: voice.levels)
            .frame(maxWidth: .infinity)
            .frame(height: 72)
            .background(BlinkyTheme.card, in: Capsule(style: .circular))
            .accessibilityElement()
            .accessibilityLabel("Microphone is on")
            if let problem { Text(problem).font(.system(size: 13)).foregroundStyle(BlinkyTheme.red).lineLimit(3).padding(.horizontal, 2) }
        }
    }
}

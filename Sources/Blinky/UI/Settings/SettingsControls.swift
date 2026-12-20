import SwiftUI

// The pieces Settings is built from, drawn in Blinky's colors instead of the system's form.

enum SettingsStyle {
    /// The sidebar is a rounded panel inside the window, with a little of the page around it.
    static let sidebarWidth: CGFloat = 206
    static let sidebarInset: CGFloat = 8
    static let contentWidth: CGFloat = 540
    /// A card's inside, and everything above and below cards that lines up with it.
    static let inset: CGFloat = 18
    static let cornerRadius: CGFloat = 20
    /// Fields in rows, together with the button beside them, so that they start at the same place.
    static let fieldWidth: CGFloat = 341
    /// Blinky in the sidebar.
    static let blinkySize: CGFloat = 124
    static let blinkyTop: CGFloat = 38
    /// The middle of his face, from the window's top left corner.
    static let blinkyCenter = CGPoint(x: (sidebarInset + sidebarWidth) / 2, y: blinkyTop + blinkySize / 2)
    /// For pictures of the window (`--settings-snapshot`): nothing is folded away.
    @MainActor static var unfoldsAll = false

    static let sidebar = BlinkyTheme.card
    static let page = BlinkyTheme.page
    static let card = BlinkyTheme.card
    static let control = BlinkyTheme.control
    static let selected = BlinkyTheme.selected
    static let switchedOff = BlinkyTheme.dynamic(0xD2D2D2, 0x4A4A4A)
    static let selectedPage = BlinkyTheme.dynamic(0xE2E2E2, 0x3F3F3F)
    /// The mark beside a page with something missing.
    static let attention = BlinkyTheme.dynamic(0xE5402E, 0xE5402E)
}

/// The round shape of buttons, menus and links, a little darker under the pointer and darker still when pressed.
struct PillBackground: ViewModifier {
    var fill = SettingsStyle.control
    /// What darkens it.
    var veil = BlinkyTheme.text
    var isPressed = false
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .background(Capsule(style: .circular).fill(veil.opacity(!isEnabled ? 0 : isPressed ? 0.16 : isHovered ? 0.07 : 0)))
            .background(Capsule(style: .circular).fill(fill))
            .contentShape(Capsule(style: .circular))
            .contentShape(.focusEffect, Capsule(style: .circular))
            .onHover { isHovered = $0 }
    }
}

/// A titled group of settings that belong together, with an optional line of small print.
struct SettingCard<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title { SettingHeading(title) }
            VStack(alignment: .leading, spacing: 18) { content }
                .padding(SettingsStyle.inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: SettingsStyle.cornerRadius, style: .continuous).fill(SettingsStyle.card))
            if let note { SettingNote(note).padding(.horizontal, SettingsStyle.inset) }
        }
    }
}

struct SettingHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).padding(.horizontal, SettingsStyle.inset).accessibilityAddTraits(.isHeader)
    }
}

/// Small print.
struct SettingNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(BlinkyTheme.secondary).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
    }
}

/// What went wrong.
struct SettingProblem: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(BlinkyTheme.red).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

/// What it is, what it does, and the control.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 32) {
            SettingLabel(title: title, detail: detail).frame(maxWidth: .infinity, alignment: .leading)
            control
        }
    }
}

struct SettingLabel: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13.5, weight: .medium))
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(BlinkyTheme.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// `LabeledContent` (the shared provider and key rows use it) in the same shape as `SettingRow`.
struct SettingLabeledStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 16) {
            configuration.label.font(.system(size: 13.5, weight: .medium)).fixedSize()
            configuration.content.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// The whole row switches.
struct SettingToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { SettingLabel(title: title, detail: detail) }.toggleStyle(BlinkyToggleStyle())
    }
}

private struct BlinkyToggleStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.75)) { configuration.isOn.toggle() }
        } label: {
            HStack(alignment: .center, spacing: 32) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule(style: .circular).fill(configuration.isOn ? BlinkyTheme.strong : SettingsStyle.switchedOff)
                    Circle().fill(configuration.isOn ? BlinkyTheme.onStrong : .white).shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5).padding(3)
                }
                .frame(width: 44, height: 26)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// A few choices side by side.
struct SettingChoices<Value: Hashable>: View {
    let title: String
    let choices: [(value: Value, name: String)]
    @Binding var selection: Value
    var fills = false
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let isSelected = choice.value == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) { selection = choice.value }
                } label: {
                    Text(choice.name)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? BlinkyTheme.text : BlinkyTheme.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: !fills, vertical: false)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                Capsule(style: .circular).fill(SettingsStyle.selected)
                                    .shadow(color: .black.opacity(0.1), radius: 1.5, y: 0.5)
                                    .matchedGeometryEffect(id: "highlight", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                        .contentShape(.focusEffect, Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule(style: .circular).fill(SettingsStyle.control))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A longer list of choices behind one button.
struct SettingMenu<Items: View>: View {
    let title: String
    let current: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            HStack(spacing: 8) {
                Text(shortName).font(.system(size: 13, weight: .medium)).lineLimit(1)
                BlinkyIcon(.updown, size: 9).foregroundStyle(BlinkyTheme.secondary)
            }
            .padding(.leading, 15)
            .padding(.trailing, 13)
            .frame(height: 32)
            .contentShape(Capsule(style: .circular))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .modifier(PillBackground())
        .help(shortName == current ? "" : current)
        .accessibilityLabel("\(title), \(current)")
    }

    /// Model names can be longer than the row.
    private var shortName: String { current.count > 32 ? current.prefix(15) + "…" + current.suffix(16) : current }
}

/// A slider with its value, and what its two ends mean.
struct SettingSlider: View {
    let title: String
    var detail: String?
    let range: ClosedRange<Double>
    let step: Double
    let ends: (String, String)
    let text: (Double) -> String
    @Binding var value: Double

    private var fraction: Double { min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound))) }
    private func move(to raw: Double) {
        let stepped = range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step
        let next = min(range.upperBound, max(range.lowerBound, (stepped * 1000).rounded() / 1000))
        if next != value { value = next }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                SettingLabel(title: title, detail: detail).frame(maxWidth: .infinity, alignment: .leading)
                Text(text(value)).font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
            }
            GeometryReader { area in
                let knob = 22.0, room = area.size.width - knob
                ZStack(alignment: .leading) {
                    Capsule(style: .circular).fill(SettingsStyle.control).frame(height: 8)
                    Capsule(style: .circular).fill(BlinkyTheme.strong).frame(width: knob / 2 + room * fraction, height: 8)
                    Circle().fill(.white).overlay(Circle().strokeBorder(.black.opacity(0.08)))
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                        .frame(width: knob, height: knob).offset(x: room * fraction)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    move(to: range.lowerBound + min(1, max(0, (drag.location.x - knob / 2) / room)) * (range.upperBound - range.lowerBound))
                })
            }
            .frame(height: 22)
            HStack {
                Text(ends.0)
                Spacer()
                Text(ends.1)
            }
            .font(.system(size: 12)).foregroundStyle(BlinkyTheme.secondary)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { move(to: value + ($0 == .increment ? step : -step)) }
    }
}

/// Options few people need, folded away.
struct SettingMore<Content: View>: View {
    var title = "More options"
    @ViewBuilder let content: Content
    @State private var isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor init(title: String = "More options", isOpen: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        _isOpen = State(initialValue: isOpen || SettingsStyle.unfoldsAll)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { isOpen.toggle() } } label: {
                HStack(spacing: 7) {
                    BlinkyIcon(.chevronRight, size: 10).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 9, height: 9)
                    Text(title).font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(BlinkyTheme.secondary)
                .padding(.leading, SettingsStyle.inset)
                .padding(.trailing, 12)
                .frame(height: 24)
                .contentShape(Rectangle())
                .contentShape(.focusEffect, Capsule(style: .circular))
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { content }
        }
    }
}

struct BlinkyButtonStyle: ButtonStyle {
    var isProminent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: isProminent ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(isProminent ? BlinkyTheme.onStrong : BlinkyTheme.text)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .modifier(PillBackground(fill: isProminent ? BlinkyTheme.strong : SettingsStyle.control, veil: isProminent ? BlinkyTheme.onStrong : BlinkyTheme.text,
                                     isPressed: configuration.isPressed))
            .opacity(isEnabled ? 1 : 0.45)
            .fixedSize()
    }
}

/// Text fields in the same shape as the buttons.
struct BlinkyFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { BlinkyField(field: configuration.textFieldStyle(.plain)) }
}

private struct BlinkyField<Field: View>: View {
    let field: Field
    @FocusState private var isFocused: Bool

    var body: some View {
        field
            .font(.system(size: 13))
            .focused($isFocused)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background {
                // The whole shape starts the typing, not only the line of text in it.
                Capsule(style: .circular).fill(SettingsStyle.page).onTapGesture { isFocused = true }
            }
            .overlay(Capsule(style: .circular).strokeBorder(isFocused ? BlinkyTheme.strong : BlinkyTheme.text.opacity(0.13), lineWidth: isFocused ? 1.5 : 1).allowsHitTesting(false))
    }
}

extension View {
    /// What an empty field shows. Drawn here because the system ignores the color of its own prompt and uses
    /// a gray too faint to read, fainter still while the field has the keyboard.
    /// The field itself needs an empty prompt, or its title shows through.
    func prompt(_ words: String, for text: String) -> some View {
        overlay(alignment: .leading) {
            if text.isEmpty {
                Text(words).font(.system(size: 13)).foregroundStyle(BlinkyTheme.secondary).lineLimit(1)
                    .padding(.horizontal, 14)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityHint(text.isEmpty ? words : "")
    }
}

/// One permission: given, or a button to give it.
struct SettingPermission: View {
    let kind: PermissionKind
    @ObservedObject var monitor: UIPermissionMonitor

    var body: some View {
        let state = monitor.state(kind)
        HStack(spacing: 12) {
            BlinkyIcon(icon, size: 14)
                .frame(width: 34, height: 34)
                .background(Circle().fill(SettingsStyle.control))
            SettingLabel(title: kind.displayName, detail: kind.purpose).frame(maxWidth: .infinity, alignment: .leading)
            if state == .granted {
                HStack(spacing: 7) {
                    BlinkyIcon(.checkCircle, size: 12.5)
                    Text("Allowed")
                }
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(BlinkyTheme.secondary)
            } else {
                Button(monitor.requesting.contains(kind) ? "Asking…" : "Allow") { monitor.request(kind) }
                    .buttonStyle(BlinkyButtonStyle(isProminent: true))
                    .disabled(monitor.requesting.contains(kind))
                    .help("If macOS doesn't ask again, its Privacy settings open instead")
            }
        }
    }

    private var icon: BlinkyIcon.Name {
        switch kind {
        case .screenRecording: return .screen
        case .accessibility: return .click
        case .microphone: return .mic
        case .speechRecognition: return .waveform
        case .calendar: return .calendar
        case .reminders: return .checklist
        case .location: return .location
        }
    }
}

/// A small button for what is needed less often, and for links.
struct QuietLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(BlinkyTheme.text)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .modifier(PillBackground(isPressed: configuration.isPressed))
            .fixedSize()
    }
}

/// Where a key is, and what can be done with it.
struct SettingKeyLine<Links: View>: View {
    let hasKey: Bool
    /// Said while there is no key.
    var hint: String?
    @ViewBuilder let links: Links

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 8) {
                if hasKey {
                    // A little wider than its place, as in the design, to keep the words close.
                    BlinkyIcon(.key, size: 12).frame(width: 10)
                    Text("Saved in your Keychain")
                } else if let hint {
                    Text(hint).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 12)).foregroundStyle(BlinkyTheme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            links
        }
        .frame(minHeight: 24)
    }
}

/// A picker in the shared provider rows.
struct SharedPicker<Value: Hashable, Items: View>: View {
    let title: String
    let current: String
    @Binding var selection: Value
    @ViewBuilder let items: Items

    var body: some View {
        SettingMenu(title: title, current: current) {
            Picker(title, selection: $selection) { items }.pickerStyle(.inline).labelsHidden()
        }
    }
}

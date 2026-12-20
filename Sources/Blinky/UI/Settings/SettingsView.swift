import BlinkyCore
import SwiftUI

/// The seven things there are to set, in plain words.
enum SettingsPage: String, CaseIterable, Identifiable {
    case talking, voice, memory, widgets, model, working, permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .talking: return "Talking"
        case .voice: return "Voice"
        case .memory: return "Memory"
        case .widgets: return "Widgets"
        case .model: return "Intelligence"
        case .working: return "How it works"
        case .permissions: return "Permissions"
        }
    }

    var summary: String {
        switch self {
        case .talking: return "How you call and talk to Blinky."
        case .voice: return "How Blinky sounds."
        case .memory: return "What Blinky knows about you. Click to edit."
        case .widgets: return "Quick answers, no app needed."
        case .model: return "What Blinky thinks with."
        case .working: return "How Blinky uses your Mac."
        case .permissions: return "What macOS lets Blinky do."
        }
    }

    var icon: BlinkyIcon.Name {
        switch self {
        case .talking: return .mic
        case .voice: return .speaker
        case .memory: return .bookmark
        case .widgets: return .grid
        case .model: return .sparkles
        case .working: return .cursor
        case .permissions: return .lock
        }
    }

    /// Blinky's face in the corner.
    var emotion: BlinkyEmotion {
        switch self {
        case .talking: return .attentive
        case .voice: return .talking
        case .memory: return .curious
        case .widgets: return .delighted
        case .model: return .thoughtful
        case .working: return .idle
        case .permissions: return .skeptical
        }
    }
}

/// What the window tells its content.
@MainActor
final class SettingsWindowModel: ObservableObject {
    @Published var page = SettingsPage.talking { didSet { if page != oldValue { blinky.change(to: page.emotion) } } }
    /// Blinky stands still while nobody can see him.
    @Published var isVisible = false
    let blinky = BlinkyPerformer()

    init() { blinky.change(to: page.emotion) }
}

struct SettingsView: View {
    @ObservedObject var window: SettingsWindowModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: UIPermissionMonitor
    @ObservedObject var claude: UIClaudeStatusModel
    let keeper: MemoryKeeper
    let sayHello: () async -> String?
    var onForgetEverything: () -> Void = {}
    /// Esc.
    var onClose: () -> Void = {}

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(window: window, needsPermission: needsPermission)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(window.page.title).font(.system(size: 26, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                        Text(window.page.summary).font(.system(size: 13.5)).foregroundStyle(BlinkyTheme.secondary)
                    }
                    .padding(.horizontal, SettingsStyle.inset)
                    page
                }
                .frame(maxWidth: SettingsStyle.contentWidth, alignment: .leading)
                .padding(.horizontal, 30)
                .padding(.top, 34)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity)
            }
            .id(window.page) // Every page starts at its top.
        }
        .background(SettingsStyle.page)
        .ignoresSafeArea()
        .blinkyTheme()
        .buttonStyle(BlinkyButtonStyle())
        .textFieldStyle(BlinkyFieldStyle())
        .labeledContentStyle(SettingLabeledStyle())
        .tint(BlinkyTheme.strong)
        .background { Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        .frame(minWidth: 700, minHeight: 480)
    }

    private var needsPermission: Bool { PermissionKind.allCases.contains { $0.isRequired && permissions.state($0) != .granted } }

    @ViewBuilder private var page: some View {
        switch window.page {
        case .talking: TalkingPage(settings: settings)
        case .voice: VoicePage(settings: settings, sayHello: sayHello)
        case .memory: MemoryPage(settings: settings, keeper: keeper, onForgetEverything: onForgetEverything)
        case .widgets: WidgetsPage(settings: settings, permissions: permissions)
        case .model: ModelPage(settings: settings, claude: claude)
        case .working: WorkingPage(settings: settings)
        case .permissions: PermissionsPage(permissions: permissions)
        }
    }
}

private struct SettingsSidebar: View {
    @ObservedObject var window: SettingsWindowModel
    /// Something Blinky can't work without is missing.
    let needsPermission: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            BlinkyView(performer: window.blinky, size: SettingsStyle.blinkySize, isPaused: !window.isVisible, isQuick: true)
                .frame(maxWidth: .infinity)
                .padding(.top, SettingsStyle.blinkyTop - SettingsStyle.sidebarInset)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
            ForEach(SettingsPage.allCases) { page in
                SidebarItem(page: page, isSelected: window.page == page, needsAttention: page == .permissions && needsPermission) { window.page = page }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: SettingsStyle.cornerRadius, style: .continuous).fill(SettingsStyle.sidebar))
        .padding([.leading, .vertical], SettingsStyle.sidebarInset)
        .frame(width: SettingsStyle.sidebarWidth)
    }
}

private struct SidebarItem: View {
    let page: SettingsPage
    let isSelected: Bool
    let needsAttention: Bool
    let choose: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 9) {
                BlinkyIcon(page.icon, size: 13).frame(width: 20)
                Text(page.title).font(.system(size: 13.5, weight: isSelected ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if needsAttention {
                    Circle().fill(SettingsStyle.attention).frame(width: 8, height: 8).accessibilityLabel("Needs attention")
                }
            }
            .padding(.leading, 11)
            .padding(.trailing, 14)
            .frame(height: 36)
            .background(Capsule(style: .circular).fill(isSelected ? SettingsStyle.selectedPage : BlinkyTheme.text.opacity(isHovered ? 0.05 : 0)))
            .contentShape(Capsule(style: .circular))
            .contentShape(.focusEffect, Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

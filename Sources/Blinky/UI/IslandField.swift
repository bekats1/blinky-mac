import BlinkyCore
import SwiftUI

/// Where the user types to Blinky. It stays the same view while his words come and go above it, so nothing typed is lost.
struct IslandField: View {
    @ObservedObject var model: PetModel
    let size: CGSize

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            IslandTextField(text: model.draft, placeholder: model.placeholder, onEdit: model.onDraft, onReturn: model.onReturn, onEscape: model.onEscape,
                            onCreate: model.onFieldCreated)
                .padding(.leading, IslandFieldMetrics.leading)
                .padding(.trailing, IslandFieldMetrics.trailing)
                .padding(.vertical, IslandFieldMetrics.vertical)
            if model.canSend {
                IslandHoverReader { hovered in
                    Button(action: model.onReturn) {
                        BlinkyIcon(.arrowUp, size: 11.5)
                            .foregroundStyle(.black)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(.white.opacity(hovered ? 0.8 : 0.95)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Send")
                    .accessibilityLabel("Send")
                }
                .padding(5)
                .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .frame(width: size.width, height: size.height)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            shape.fill(.black.opacity(0.62))
                .overlay { shape.strokeBorder(.white.opacity(model.hasKeyboard ? 0.42 : 0.24), lineWidth: 1) }
                .contentShape(shape)
                .onTapGesture(perform: model.onType)
        }
        .animation(.easeOut(duration: 0.14), value: model.canSend)
    }
}

enum IslandFieldMetrics {
    static let font = NSFont.systemFont(ofSize: 14.5)
    static let leading: CGFloat = 13
    /// Room for the send button, whether it is there or not: the words must not jump.
    static let trailing: CGFloat = 36
    static let vertical: CGFloat = 9
    static let maxLines: CGFloat = 5
    private static let cell: NSTextFieldCell = {
        let cell = NSTextFieldCell(textCell: "")
        cell.font = font
        cell.wraps = true
        cell.isEditable = true
        return cell
    }()

    /// How high the field is with `text` in it: it grows with the words, up to `maxLines`.
    static func height(of text: String, width: CGFloat) -> CGFloat {
        func height(_ text: String) -> CGFloat {
            cell.stringValue = text
            return cell.cellSize(forBounds: CGRect(x: 0, y: 0, width: width - leading - trailing, height: 10_000)).height
        }
        let line = height("A")
        // A new line that is still empty counts too.
        return ceil(min(max(line, height(text.hasSuffix("\n") ? text + "A" : text)), line * maxLines)) + 2 * vertical
    }
}

/// A borderless NSTextField. Return and Escape go through the field editor's commands, so input methods keep working.
private struct IslandTextField: NSViewRepresentable {
    let text: String
    let placeholder: String
    let onEdit: (String) -> Void
    let onReturn: () -> Void
    let onEscape: () -> Void
    let onCreate: (NSTextField) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = IslandFieldMetrics.font
        field.textColor = .white
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.setAccessibilityLabel("Message to Blinky")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] { field.setContentCompressionResistancePriority(.defaultLow, for: axis) }
        field.delegate = context.coordinator
        onCreate(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        guard field.placeholderAttributedString?.string != placeholder else { return }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: IslandFieldMetrics.font, .foregroundColor: NSColor.white.withAlphaComponent(0.78),
        ])
    }

    /// Exactly as big as the island has made room for.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: IslandTextField
        init(_ parent: IslandTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.onEdit(field.stringValue) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.onReturn()
            case #selector(NSResponder.cancelOperation(_:)): parent.onEscape()
            default: return false
            }
            return true
        }
    }
}

// MARK: - Pointer

/// Where the pointer is over the island. Blinky is rarely the active app, so SwiftUI's own hover misses it. Separate from
/// the model: moving the pointer only redraws the controls that read it.
@MainActor
final class IslandPointer: ObservableObject {
    nonisolated static let space = "island"
    @Published var location: CGPoint?
}

/// Tells its content whether the pointer is over it.
struct IslandHoverReader<Content: View>: View {
    @EnvironmentObject private var pointer: IslandPointer
    @State private var frame: CGRect = .zero
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(pointer.location.map { frame.contains($0) } ?? false)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(IslandPointer.space)) }) { frame = $0 }
    }
}

import BlinkyCore
import SwiftUI

/// What the island shows. Never holds the words being dictated: only what is typed.
@MainActor
final class PetModel: ObservableObject {
    @Published var isPresent = false
    @Published var notch = IslandNotch.pretend
    @Published var layout = IslandLayout(.hidden, notch: .pretend)
    /// He isn't out, but looks out from behind the notch because the pointer is there.
    @Published var isPeeking = false
    @Published var bubble: PetBubble?
    /// Changes when he says something else, not when his words join the cards that are already there.
    @Published var bubbleID = 0
    @Published var bubbleScrolls = false
    @Published var spokenState = "Blinky"
    /// The clock runs a little longer than `isPresent`, until he has shrunk away.
    @Published var isOnScreen = false
    /// He is changing expression or following a voice: draw at full rate.
    @Published var isQuick = false
    @Published var showsControls = false
    @Published var isListening = false
    @Published var isBusy = false
    /// "KA" / "EN" while ElevenLabs writes the voice input; nil hides the button.
    @Published var languageLabel: String?
    @Published var languageName = ""
    /// What the user is typing. It stays when the field is put away, until it is sent or cleared.
    @Published var draft = ""
    @Published var placeholder = ""
    /// Keys go to the field.
    @Published var hasKeyboard = false

    var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var onDraft: (String) -> Void = { _ in }
    var onReturn: () -> Void = {}
    var onEscape: () -> Void = {}
    var onFieldCreated: (NSTextField) -> Void = { _ in }
    var onRetry: () -> Void = {}
    var onToggleVoice: () -> Void = {}
    var onToggleLanguage: () -> Void = {}
    var onType: () -> Void = {}
    var onStop: () -> Void = {}
    var onSettings: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onClose: () -> Void = {}
    var onAnswer: (Bool) -> Void = { _ in }
    var onWidget: (WidgetAction, Int) -> Void = { _, _ in }
}

/// What Blinky has to say.
struct PetBubble: Equatable {
    enum Kind: Equatable { case reply, problem, hint, question }

    var kind: Kind
    var text: String
    /// Offers the field, for when voice can't work.
    var offersTyping = false
    /// Offers to do the task that just failed again.
    var offersRetry = false
    /// Small print under the text.
    var note: String?
    /// Cards under the text (see `BlinkyWidget`). The text can be empty then.
    var widgets: [BlinkyWidget] = []
    var language = ReplyLanguage.users

    /// A result stands large on its card: no need to write it twice.
    var hasWords: Bool {
        if case let .answer(_, value)? = widgets.last, value == text { return false }
        return !text.isEmpty
    }
}

struct PetMetrics {
    /// The window is always this big and the island moves inside it: nothing jumps while it grows.
    static let windowWidth: CGFloat = 560
    static let bubbleTextHeight: CGFloat = 240
}

/// The black shape that grows out of the notch: square at the top with small outward curves, round below.
struct IslandShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { (flare, radius) = (newValue.first, newValue.second) }
    }

    /// `rect` is the body; the flares stick out of it.
    func path(in rect: CGRect) -> Path {
        guard rect.height > 0.5 else { return Path() }
        let flare = max(0, min(flare, rect.height / 2)), radius = max(0, min(radius, rect.height - flare, rect.width / 2))
        // A squarer start to the curve than a circle's, like Apple's corners.
        let pull = radius * 0.36
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - flare, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + flare, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + flare), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX, y: rect.maxY - pull), control2: CGPoint(x: rect.maxX - pull, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius),
                      control1: CGPoint(x: rect.minX + pull, y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - pull))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.minX - flare, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Gives what is in the island its size, its outline and the glass behind it, all from the same numbers in every frame.
/// Animated on their own, the outline came a frame after the glass and the cards stuck out of it.
private struct IslandBody: ViewModifier, Animatable {
    var size: CGSize
    var flare: CGFloat
    var radius: CGFloat
    let notchHeight: CGFloat

    init(layout: IslandLayout, notchHeight: CGFloat) {
        size = layout.size
        flare = layout.flare
        radius = layout.bottomRadius
        self.notchHeight = notchHeight
    }

    nonisolated var animatableData: AnimatablePair<CGSize.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(size.animatableData, AnimatablePair(flare, radius)) }
        set {
            size.animatableData = newValue.first
            (flare, radius) = (newValue.second.first, newValue.second.second)
        }
    }

    func body(content: Content) -> some View {
        let size = CGSize(width: max(0, size.width), height: max(0, size.height))
        // These sizes are already the ones for this frame: animating towards them again would lag.
        content.transaction { $0.animation = nil } body: {
            $0.frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(IslandShape(flare: flare, radius: radius))
                .background(alignment: .top) {
                    IslandGlass(size: size, flare: flare, radius: radius, notchHeight: notchHeight)
                }
        }
    }
}

/// What the island is made of: black at the notch, melting into clear glass at the bottom, like the iPhone's.
/// What reaches below the notch is glass, so nothing has to fade in or out while it opens and closes.
private struct IslandGlass: View {
    let size: CGSize
    let flare: CGFloat
    let radius: CGFloat
    let notchHeight: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let height = size.height, width = size.width
        let shape = IslandShape(flare: flare, radius: radius)
        let corner = max(0, min(radius, height - flare, width / 2)) // As `IslandShape` draws it.
        let isClear = !reduceTransparency && contrast != .increased
        let below = max(0, height - notchHeight)
        let melts = below > 0 ? notchHeight / height : 1
        let depth = min(1, below / 30)
        ZStack {
            // Only around the island: under the glass it would darken it.
            shape.fill(.black)
                .shadow(color: .black.opacity(0.3 * depth), radius: 16, y: 6)
                .mask {
                    Rectangle().padding(-60)
                        .overlay { shape.blendMode(.destinationOut) }
                        .compositingGroup()
                }
            if isClear {
                // Glass bends light only in a plain rounded rectangle. Its top corners are above the screen.
                IslandLens(radius: corner)
                    .padding(.top, -2 * corner)
                    .opacity(below > 0 ? 1 : 0)
            }
            shape.fill(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: melts),
                                              .init(color: .black.opacity(isClear && below > 0 ? IslandLayout.glassShade : 1), location: 1)],
                                      startPoint: .top, endPoint: .bottom))
            // The light caught by the lower edge.
            if isClear {
                shape.stroke(LinearGradient(stops: [.init(color: .white.opacity(0), location: melts), .init(color: .white.opacity(0.5 * depth), location: 1)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            }
        }
        .frame(width: width, height: height)
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
    }
}

/// Liquid Glass that only lightly softens what is behind it, bends it at the edges and has a bright rim.
private struct IslandLens: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> LensView { LensView() }
    func updateNSView(_ view: LensView, context: Context) { view.radius = radius }

    /// Keeps its layers exactly on its own frame: left alone they would follow with an animation of their own.
    final class LensView: NSView {
        private let frost = LensView.makeFrost()
        private let lens = LensView.makeLens()
        var radius: CGFloat = 0 { didSet { if radius != oldValue { fit() } } }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            if let frost { layer?.addSublayer(frost) }
            addSubview(lens)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            fit()
        }

        private func fit() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.allowsImplicitAnimation = false
            frost?.frame = bounds
            frost?.cornerRadius = radius
            lens.frame = bounds
            setLensRadius()
            NSAnimationContext.endGrouping()
            CATransaction.commit()
        }

        private func setLensRadius() {
            #if compiler(>=6.2)
            if #available(macOS 26, *), let glass = lens as? NSGlassEffectView {
                glass.cornerRadius = radius
                return
            }
            #endif
            lens.layer?.cornerRadius = radius
        }

        /// Apple's own materials blur about ten times as much and can't be turned down, so this uses the layer they are
        /// made of. Without it the glass is simply clear.
        private static func makeFrost() -> CALayer? {
            guard let backdrop = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init(),
                  let filterType = NSClassFromString("CAFilter") as? NSObject.Type,
                  filterType.responds(to: NSSelectorFromString("filterWithType:")),
                  let filter = filterType.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?.takeUnretainedValue() as? NSObject
            else { return nil }
            filter.setValue(3.0, forKey: "inputRadius")
            filter.setValue(true, forKey: "inputNormalizeEdges")
            backdrop.filters = [filter]
            if backdrop.responds(to: NSSelectorFromString("setWindowServerAware:")) { backdrop.setValue(true, forKey: "windowServerAware") }
            backdrop.masksToBounds = true
            return backdrop
        }

        /// Apple's public styles, the clear one too, blur everything behind something this large (macOS 27). This one,
        /// which has no public name, doesn't. Where a system doesn't know it, a drawn rim stands in: never a blur.
        private static func makeLens() -> NSView {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let glass = NSGlassEffectView()
                if glass.responds(to: NSSelectorFromString("set_variant:")) {
                    glass.contentView = NSView()
                    glass.setValue(19, forKey: "_variant")
                    return glass
                }
            }
            #endif
            let rim = NSView()
            rim.wantsLayer = true
            rim.layer?.borderWidth = 1
            rim.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
            return rim
        }
    }
}

/// Blinky, his buttons and his words in the island. Always dark: it is an extension of the notch.
struct IslandView: View {
    @ObservedObject var model: PetModel
    let performer: BlinkyPerformer

    var body: some View {
        let layout = model.layout
        ZStack(alignment: .top) {
            // Takes the clicks that nothing else does.
            Color.clear.contentShape(Rectangle())
                .onTapGesture { if layout.field == nil { model.onToggleVoice() } else { model.onType() } }
                .accessibilityHidden(true)
            if let bubble = model.bubble {
                PetBubbleView(bubble: bubble, scrolls: model.bubbleScrolls, hasField: layout.field != nil, hasKeyboard: model.hasKeyboard,
                              isListening: model.isListening,
                              onAnswer: model.onAnswer, onType: model.onType, onRetry: model.onRetry, onWidget: model.onWidget)
                    .padding(.top, layout.contentTop)
                    .id(model.bubbleID)
                    .transition(.islandContent)
            }
            if let field = layout.field {
                IslandField(model: model, size: field.size)
                    .position(x: layout.size.width / 2 + field.midX, y: field.midY)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.24).delay(0.1)),
                                            removal: .opacity.animation(.easeIn(duration: 0.12))))
            }
            wings
            blinky
        }
        .modifier(IslandBody(layout: layout, notchHeight: model.notch.size.height))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .coordinateSpace(name: IslandPointer.space)
        .environment(\.colorScheme, .dark)
    }

    private var blinky: some View {
        let layout = model.layout
        return BlinkyView(performer: performer, size: IslandLayout.fullBlinky, isPaused: !model.isOnScreen, isQuick: model.isQuick)
            .scaleEffect(layout.blinkySize / IslandLayout.fullBlinky)
            // Goes back into the notch with the island before he is gone.
            .animation(.easeIn(duration: 0.28)) { $0.opacity(model.isPresent || model.isPeeking ? 1 : 0) }
            .position(x: layout.size.width / 2 + layout.blinkyCenter.x, y: layout.blinkyCenter.y)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(model.spokenState)
            .accessibilityAction { model.onToggleVoice() }
    }

    /// The strip beside the notch: buttons while the pointer is here.
    private var wings: some View {
        let layout = model.layout
        return HStack(spacing: 0) {
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                if model.showsControls {
                    // Beside cards Blinky himself sits here, and there is no room for three.
                    if !(layout.blinkyIsBesideNotch && model.languageLabel != nil) {
                        button(.gear, "Settings", action: model.onSettings)
                    }
                    // While the user types, the microphone is where the keyboard was.
                    if layout.field == nil {
                        button(model.isListening ? .mic : .micSlash, model.isListening ? "Stop listening" : "Listen",
                               action: model.onToggleVoice)
                    }
                    if let label = model.languageLabel {
                        PetControlButton(help: "Speaking \(model.languageName). Click to switch.", action: model.onToggleLanguage) {
                            Text(label).font(.system(size: 11, weight: .bold))
                        }
                    }
                }
            }
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity)
            Color.clear.frame(width: model.notch.size.width)
            HStack(spacing: 2) {
                if model.showsControls {
                    if layout.field == nil {
                        button(.keyboard, "Type instead", action: model.onType)
                    } else {
                        button(.mic, "Talk instead", action: model.onToggleVoice)
                    }
                }
                Spacer(minLength: 0)
                if model.isBusy, model.showsControls {
                    button(.stop, "Stop the task", action: model.onStop)
                } else if let bubble = model.bubble {
                    if bubble.kind != .question { button(.close, "Close", action: model.onClose) }
                } else if model.showsControls {
                    button(.close, "Hide Blinky", action: model.onDismiss)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, model.bubble == nil && layout.field == nil ? 4 : 10)
            .frame(maxWidth: .infinity)
        }
        .frame(width: layout.size.width, height: model.notch.size.height)
    }

    private func button(_ icon: BlinkyIcon.Name, _ help: String, action: @escaping () -> Void) -> some View {
        PetControlButton(help: help, action: action) {
            BlinkyIcon(icon, size: 12.5)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.7)))
    }
}

private struct PetControlButton<Label: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        IslandHoverReader { hovered in
            Button(action: action) {
                label
                    .foregroundStyle(.white.opacity(hovered ? 1 : 0.88))
                    .frame(width: 30, height: 24)
                    .background(Capsule().fill(.white.opacity(hovered ? 0.22 : 0)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
        }
    }
}

/// Words come into focus as the island opens, and melt away as it closes.
private struct IslandFocus: ViewModifier {
    let amount: Double

    func body(content: Content) -> some View {
        content
            .blur(radius: 10 * amount)
            .opacity(1 - amount)
            .scaleEffect(1 - 0.08 * amount, anchor: .top)
    }
}

private extension AnyTransition {
    static var islandContent: AnyTransition {
        let focus = AnyTransition.modifier(active: IslandFocus(amount: 1), identity: IslandFocus(amount: 0))
        return .asymmetric(insertion: focus.animation(.easeOut(duration: 0.32).delay(0.07)), removal: focus.animation(.easeIn(duration: 0.14)))
    }
}

struct PetBubbleView: View {
    let bubble: PetBubble
    /// Long text scrolls; it is measured with this off first.
    let scrolls: Bool
    /// The field is under these words, so there is no need to offer it.
    var hasField = false
    /// Return and Escape answer a question.
    var hasKeyboard = false
    /// A question is answered out loud, without buttons.
    var isListening = false
    var onAnswer: (Bool) -> Void = { _ in }
    var onType: () -> Void = {}
    var onRetry: () -> Void = {}
    /// A press on the card at this place in `widgets`.
    var onWidget: (WidgetAction, Int) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if bubble.hasWords {
                VStack(alignment: .leading, spacing: 7) {
                    if scrolls {
                        ScrollView(.vertical) { text }.scrollIndicators(.never).frame(height: PetMetrics.bubbleTextHeight)
                    } else {
                        text
                    }
                    if let note = bubble.note {
                        Text(note)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.95))
                            .shadow(color: .black.opacity(0.75), radius: 3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if bubble.kind == .question, isListening {
                        Text(BlinkyVoice.isGeorgian(bubble.text) ? "თქვი „კი“ ან „არა“" : "Say “yes” or “no”")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                            .shadow(color: .black.opacity(0.75), radius: 3)
                    } else if bubble.kind == .question {
                        HStack(spacing: 8) {
                            PetBubbleButton(title: "Cancel", key: hasKeyboard ? "esc" : nil, isProminent: false) { onAnswer(false) }
                            PetBubbleButton(title: "Continue", key: hasKeyboard ? "↩" : nil, isProminent: true) { onAnswer(true) }
                        }
                        .padding(.top, 5)
                    } else if bubble.offersRetry {
                        PetBubbleButton(title: "Try Again", isProminent: false, action: onRetry).padding(.top, 3)
                    } else if bubble.offersTyping, !hasField {
                        PetBubbleButton(title: "Type Instead", isProminent: false, action: onType).padding(.top, 3)
                    }
                }
                // Short words sit level with his face.
                .frame(minHeight: 62)
                .padding(.leading, IslandLayout.wordsInset - IslandLayout.edge)
                .padding(.trailing, 6)
            }
            if !bubble.widgets.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(bubble.widgets.enumerated()), id: \.offset) { index, widget in
                        WidgetView(widget: widget, language: bubble.language) { onWidget($0, index) }
                    }
                }
            }
            if !bubble.hasWords, let note = bubble.note {
                Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.95)).shadow(color: .black.opacity(0.75), radius: 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, IslandLayout.edge)
        .frame(width: IslandLayout.openWidth)
    }

    private var text: some View {
        Text(bubble.text)
            .font(.system(size: 14.5, weight: .medium))
            .lineSpacing(2.5)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 4) // For light pages behind the glass.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Drawn by hand: system buttons look disabled in a window that rarely has the keyboard.
private struct PetBubbleButton: View {
    let title: String
    /// The key that does the same.
    var key: String?
    let isProminent: Bool
    let action: () -> Void

    var body: some View {
        IslandHoverReader { hovered in
            Button(action: action) {
                HStack(spacing: 5) {
                    Text(title)
                    if let key { Text(key).font(.system(size: 11, weight: .medium)).opacity(isProminent ? 0.65 : 0.8) }
                }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isProminent ? Color.black : .white)
                    .padding(.horizontal, 13)
                    .frame(height: 28)
                    .background {
                        // Dark enough for white words, whatever is behind the glass.
                        Capsule().fill(isProminent ? .white.opacity(hovered ? 0.8 : 0.95) : Color(white: hovered ? 0.28 : 0.173, opacity: 0.82))
                            .overlay { Capsule().strokeBorder(.white.opacity(isProminent ? 0 : 0.2), lineWidth: 1) }
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

import AppKit
import BlinkyCore
import SwiftUI

/// The first-run window: Blinky on the left, his words on the right. One thing at a time.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    /// The window has closed, after the last step or before it was over.
    var onClose: () -> Void = {}
    let model: OnboardingModel
    private let window: UIEditableWindow

    static let size = NSSize(width: 800, height: 480)

    init(model: OnboardingModel) {
        self.model = model
        window = UIEditableWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()

        window.title = "Welcome to Blinky"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        // Rounder than the system's windows: the page draws its own corners, and its own buttons sit inside Blinky's panel.
        window.isOpaque = false
        window.backgroundColor = .clear
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        let host = NSHostingView(rootView: OnboardingView(model: model, settings: model.settings, keys: model.keys, onClose: { [weak self] in self?.window.close() }))
        host.sizingOptions = []
        window.contentView = host
        window.delegate = self

        model.onFinish = { [weak self] in self?.window.close() }
        model.onNeedsAttention = { [weak self] in self?.comeForward(withKeyboard: $0) }
        model.blinky.pointerOffset = { [weak self] in
            guard let self, self.window.isVisible else { return nil }
            let mouse = NSEvent.mouseLocation, frame = self.window.frame
            let face = CGPoint(x: frame.minX + OnboardingStyle.padding + OnboardingStyle.panel / 2, y: frame.midY)
            return self.model.watch(SIMD2(mouse.x - face.x, face.y - mouse.y))
        }
    }

    func show() {
        if !window.isVisible { window.center() }
        comeForward(withKeyboard: true)
        model.windowOpened()
    }

    func close() { window.close() }

    private func comeForward(withKeyboard: Bool) {
        if withKeyboard {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        window.orderFrontRegardless()
    }

    /// Debug (`--onboarding-snapshot`): renders the window's content to a PNG.
    func debugSnapshot(to url: URL) -> String { window.uiDebugSnapshot(to: url) }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        // At the last step everything is set up, whichever button closes it.
        if model.isAtLastStep { model.settings.hasCompletedOnboarding = true }
        model.windowClosed()
        // Typing would go nowhere instead of to the app they were using.
        if !NSApp.windows.contains(where: { $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) }) {
            UIActivation.yieldToPreviousApp()
        }
        onClose()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        model.windowIsSeen(window.isVisible && window.occlusionState.contains(.visible))
    }

    func windowDidBecomeKey(_ notification: Notification) { model.windowCameBack() }
}

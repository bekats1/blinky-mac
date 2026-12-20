import AppKit
import ApplicationServices

/// Whether typing would land in a text right now.
@MainActor
enum TextFocus {
    /// The bundle id of the app in front, when it is `name` and a text of several lines that can be edited has the
    /// keyboard there (a note, a document; not a search or address field, nor a password). nil otherwise, and
    /// while the app is too busy to say.
    static func app(named name: String) -> String? {
        guard let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let names = [front.localizedName, front.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0?.lowercased() }
        guard names.contains(name.lowercased()) else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        // This runs while the user talks: an app that is still starting must not hold it up.
        AXUIElementSetMessagingTimeout(app, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = value as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, 0.15)
        func string(_ attribute: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(focused, attribute as CFString, &value) == .success else { return nil }
            return value as? String
        }
        guard string(kAXRoleAttribute) == kAXTextAreaRole, string(kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return nil }
        var isSettable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(focused, kAXValueAttribute as CFString, &isSettable) == .success, isSettable.boolValue else { return nil }
        return id
    }
}

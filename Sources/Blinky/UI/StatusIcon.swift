import AppKit

/// Blinky's face in the menu bar: his round body with the eyes cut out. A template, so macOS gives it the menu bar's color.
enum StatusIcon {
    static let size = NSSize(width: 18, height: 18)

    /// - Parameter isBusy: He looks up at his thoughts.
    static func image(isBusy: Bool) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            let path = NSBezierPath()
            path.windingRule = .evenOdd
            func circle(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) { path.appendOval(in: NSRect(x: x, y: y, width: width, height: width)) }
            func eye(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat) {
                path.appendRoundedRect(NSRect(x: x, y: y, width: 2, height: height), xRadius: 1, yRadius: 1)
            }
            if isBusy {
                circle(0.5, 4, 13.5)
                eye(6.5, 7.5, 4)
                eye(10, 7.5, 4)
                circle(12.5, 2.5, 2.5)
                circle(15.5, 0.5, 2)
            } else {
                circle(1, 1, 16)
                eye(5.5, 6.5, 4.5)
                eye(10.5, 6.5, 4.5)
            }
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

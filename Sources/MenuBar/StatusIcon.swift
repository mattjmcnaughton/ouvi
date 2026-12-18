import AppKit

/// The menu-bar ring: the "o" of ouvi around the app icon's five voice bars.
/// Idle it is a template image in the menu bar's ink; recording fills it in
/// the system red with the bars cut out, like a record button.
enum StatusIcon {
    static func ring(recording: Bool, accessibilityDescription: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            // Bar heights as fractions of the tallest, as in Resources/AppIcon.svg.
            let heights: [CGFloat] = [0.30, 0.68, 1.0, 0.54, 0.35]
            let width: CGFloat = 1.55, gap: CGFloat = 1.05, tallest: CGFloat = 8.5
            let bars = NSBezierPath()
            var x = rect.midX - (CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap) / 2
            for fraction in heights {
                let height = fraction * tallest
                bars.append(NSBezierPath(roundedRect: NSRect(x: x, y: rect.midY - height / 2, width: width, height: height),
                                         xRadius: width / 2, yRadius: width / 2))
                x += width + gap
            }
            if recording {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                bars.fill()
            } else {
                NSColor.black.set()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.75, dy: 1.75))
                ring.lineWidth = 1.5
                ring.stroke()
                bars.fill()
            }
            return true
        }
        image.isTemplate = !recording
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}

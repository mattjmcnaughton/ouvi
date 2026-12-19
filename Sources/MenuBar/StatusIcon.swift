import AppKit

/// The menu-bar ring: the "o" of ouvi around the app icon's five voice bars.
/// Idle it is a template image in the menu bar's ink; recording fills it in
/// the theme's recording color (`fill`, nil for the menu bar's ink) with the
/// bars cut out, like a record button, and with `levels` the bars follow the
/// voice (`RingBars.heights`). `badge` adds a dot at the top right: an update
/// is ready to install.
enum StatusIcon {
    static func ring(recording: Bool, levels: [Float]? = nil, fill: NSColor? = .systemRed, badge: Bool = false,
                     accessibilityDescription: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let heights = levels.map(RingBars.heights) ?? RingBars.profile
            let width: CGFloat = 1.55, gap: CGFloat = 1.05, tallest: CGFloat = 8.5
            let bars = NSBezierPath()
            var x = rect.midX - (CGFloat(heights.count) * width + CGFloat(heights.count - 1) * gap) / 2
            for fraction in heights {
                let height = max(width, fraction * tallest)
                bars.append(NSBezierPath(roundedRect: NSRect(x: x, y: rect.midY - height / 2, width: width, height: height),
                                         xRadius: width / 2, yRadius: width / 2))
                x += width + gap
            }
            if recording {
                (fill ?? .black).setFill()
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
            if badge {
                let dot = NSRect(x: rect.maxX - 6.5, y: rect.maxY - 6.5, width: 6.5, height: 6.5)
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = !recording || fill == nil
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}

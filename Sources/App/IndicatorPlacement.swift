import CoreGraphics

/// The indicator's sizes, and where its clear window goes. Rectangles are in
/// AppKit screen coordinates (y grows upward).
enum IndicatorPlacement {
    /// The pill's and the orb's height, which is also the orb's width.
    static let height: CGFloat = 36
    /// The widest the pill gets; a long app name is cut short to fit.
    static let pillWidth: CGFloat = 316
    /// The window: the widest pill, and Ovo's taller square, plus `margin` on every side.
    static let canvas = CGSize(width: pillWidth + 2 * margin, height: max(height, OvoGlyph.size) + 2 * margin)
    static let margin: CGFloat = 12
    /// Between the indicator and the menu bar.
    static let gap: CGFloat = 8

    /// The window's frame, centred under the menu bar, which `visible` leaves
    /// out. The indicator sits at the top of it.
    static func top(visible: CGRect) -> CGRect {
        CGRect(x: visible.midX - canvas.width / 2, y: visible.maxY - gap + margin - canvas.height,
               width: canvas.width, height: canvas.height)
    }
}

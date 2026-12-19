import SwiftUI

/// Where the indicator's clear window goes, and where the indicator sits
/// inside it. Rectangles are in AppKit screen coordinates (y grows upward).
struct IndicatorPlacement: Equatable {
    /// The pill's and the orb's height, which is also the orb's width.
    static let height: CGFloat = 36
    /// The widest the pill gets; a long app name is cut short to fit.
    static let pillWidth: CGFloat = 316
    /// The window: the widest pill plus `margin` on every side.
    static let canvas = CGSize(width: pillWidth + 2 * margin, height: height + 2 * margin)
    static let margin: CGFloat = 12
    /// Between the indicator and the menu bar or the text cursor.
    static let gap: CGFloat = 8

    let frame: CGRect
    let alignment: Alignment

    /// Centred under the menu bar, which `visible` leaves out.
    static func top(visible: CGRect) -> IndicatorPlacement {
        IndicatorPlacement(frame: CGRect(x: visible.midX - canvas.width / 2,
                                         y: visible.maxY - gap - height - margin,
                                         width: canvas.width, height: canvas.height),
                           alignment: .top)
    }

    /// Beside the text cursor without covering it, its line or the text
    /// above: below and to the right, where macOS puts its own dictation
    /// marker, or to the left near the screen's right edge, or above near its
    /// bottom. `width` is the most room the indicator needs.
    static func caret(_ caret: CGRect, width: CGFloat, visible: CGRect) -> IndicatorPlacement {
        let right = caret.maxX + gap + width <= visible.maxX
        let below = caret.minY - gap - height >= visible.minY
        // The indicator's own edges, kept on screen even for a cursor that is not.
        var x = right ? caret.maxX + gap : caret.minX - gap - width
        var y = below ? caret.minY - gap - height : caret.maxY + gap
        x = min(max(x, visible.minX), max(visible.minX, visible.maxX - width))
        y = min(max(y, visible.minY), max(visible.minY, visible.maxY - height))
        // The window is wider than the indicator; pin the indicator to the corner nearest the cursor.
        let originX = right ? x - margin : x + width + margin - canvas.width
        let horizontal: HorizontalAlignment = right ? .leading : .trailing
        return IndicatorPlacement(frame: CGRect(x: originX, y: y - margin, width: canvas.width, height: canvas.height),
                                  alignment: Alignment(horizontal: horizontal, vertical: .center))
    }

    /// Accessibility reports rectangles from the top left of the primary
    /// display; AppKit places windows from its bottom left.
    static func flipped(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

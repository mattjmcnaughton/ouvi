import SwiftUI

/// Where the indicator's clear window goes, and where the indicator sits
/// inside it. Rectangles are in AppKit screen coordinates (y grows upward).
struct IndicatorPlacement: Equatable {
    /// The pill's and the orb's height, which is also the orb's width.
    static let height: CGFloat = 36
    /// The widest the pill gets; a long app name is cut short to fit.
    static let pillWidth: CGFloat = 316
    /// The pill's and the orb's window: the widest pill plus `margin` on every side.
    static let canvas = CGSize(width: pillWidth + 2 * margin, height: height + 2 * margin)
    /// Ovo's window: only its square plus `margin`, since Ovo takes clicks.
    static func ovoCanvas(_ size: OvoSize) -> CGSize {
        CGSize(width: size.points + 2 * margin, height: size.points + 2 * margin)
    }
    static let margin: CGFloat = 12
    /// Between the indicator and the menu bar or the screen's edge.
    static let gap: CGFloat = 8

    let frame: CGRect
    let alignment: Alignment

    static func canvas(for style: IndicatorStyle, size: OvoSize = .medium) -> CGSize {
        style == .ovo ? ovoCanvas(size) : canvas
    }

    /// At `position` within `visible`, the screen without its menu bar and
    /// Dock: the indicator `gap` from the edges it is against, centred on the
    /// others, and pinned to the same edges inside its window so a pill that
    /// grows keeps its place.
    /// `custom` goes to `offset`, or under the menu bar without one.
    static func at(_ position: IndicatorPosition, canvas: CGSize, visible: CGRect,
                   offset: IndicatorOffset? = nil) -> IndicatorPlacement {
        if position == .custom, let offset { return custom(offset, canvas: canvas, visible: visible) }
        let (horizontal, vertical): (HorizontalAlignment, VerticalAlignment) = switch position {
        case .top, .custom: (.center, .top)
        case .topLeft: (.leading, .top)
        case .topRight: (.trailing, .top)
        case .left: (.leading, .center)
        case .right: (.trailing, .center)
        case .bottomLeft: (.leading, .bottom)
        case .bottom: (.center, .bottom)
        case .bottomRight: (.trailing, .bottom)
        }
        // The window reaches `margin` past the indicator, so its edge is that much closer.
        let inset = gap - margin
        let x = switch horizontal {
        case .leading: visible.minX + inset
        case .trailing: visible.maxX - inset - canvas.width
        default: visible.midX - canvas.width / 2
        }
        let y = switch vertical {
        case .top: visible.maxY - inset - canvas.height
        case .bottom: visible.minY + inset
        default: visible.midY - canvas.height / 2
        }
        return IndicatorPlacement(frame: CGRect(origin: CGPoint(x: x, y: y), size: canvas),
                                  alignment: Alignment(horizontal: horizontal, vertical: vertical))
    }

    /// Beside the text cursor without covering it, its line or the text
    /// above: below and to the right, where macOS puts its own dictation
    /// marker, or to the left near the screen's right edge, or above near its
    /// bottom. `size` is the most room the indicator needs inside `canvas`.
    static func caret(_ caret: CGRect, size: CGSize, canvas: CGSize, visible: CGRect) -> IndicatorPlacement {
        let right = caret.maxX + gap + size.width <= visible.maxX
        let below = caret.minY - gap - size.height >= visible.minY
        // The indicator's own edges, kept on screen even for a cursor that is not.
        var x = right ? caret.maxX + gap : caret.minX - gap - size.width
        var y = below ? caret.minY - gap - size.height : caret.maxY + gap
        x = min(max(x, visible.minX), max(visible.minX, visible.maxX - size.width))
        y = min(max(y, visible.minY), max(visible.minY, visible.maxY - size.height))
        // The pill's window is wider than a short pill or the orb; pin the indicator to the corner nearest the cursor.
        let originX = right ? x - margin : x + size.width + margin - canvas.width
        return IndicatorPlacement(frame: CGRect(x: originX, y: y - margin, width: canvas.width, height: canvas.height),
                                  alignment: Alignment(horizontal: right ? .leading : .trailing, vertical: .center))
    }

    /// The text cursor at the end of the text, where there is no character
    /// after it to measure, from what the app reports in Accessibility's
    /// coordinates (y grows downward): `previous` is the last character's
    /// rectangle, `empty` the empty range's at the cursor, and `fieldTop` the
    /// field's top edge. AppKit text views report the empty range at the right
    /// x but a line too high, and web views often report nothing for a line
    /// break, so neither rectangle is enough alone.
    static func caret(afterLast previous: CGRect?, empty: CGRect?, fieldTop: CGFloat?) -> CGRect? {
        guard let previous else {
            // An empty field, or a line the app says nothing more about.
            guard var caret = empty else { return nil }
            if let fieldTop, caret.minY < fieldTop { caret.origin.y = fieldTop }
            return CGRect(x: caret.minX, y: caret.minY, width: 0, height: caret.height)
        }
        let after = CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
        guard let empty else { return after }
        // Already below the last character's line: this app places empty ranges itself.
        if empty.minY >= previous.maxY - 1 { return CGRect(x: empty.minX, y: empty.minY, width: 0, height: empty.height) }
        // Not at the last character's trailing edge: that character ended its
        // line, and the cursor starts the next one.
        if previous.maxX < empty.minX - 1.5 || previous.maxX > empty.maxX + 1.5 {
            return CGRect(x: empty.minX, y: previous.maxY, width: 0, height: previous.height)
        }
        return after
    }

    /// The text cursor on an empty line of a web view, which reports nothing
    /// for a line break or the empty line after it: `breaks` lines below
    /// `last`, the nearest character it does place, at the field's left edge.
    static func caret(below last: CGRect, breaks: Int, fieldLeft: CGFloat) -> CGRect {
        CGRect(x: fieldLeft, y: last.minY + CGFloat(breaks) * last.height, width: 0, height: last.height)
    }

    /// Accessibility reports rectangles from the top left of the primary
    /// display; AppKit places windows from its bottom left.
    static func flipped(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Where the window's corner may go: anywhere that keeps the indicator,
    /// though not its clear margin, on the visible screen.
    private static func room(canvas: CGSize, visible: CGRect) -> (x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>) {
        func range(_ low: CGFloat, _ length: CGFloat, _ size: CGFloat) -> ClosedRange<CGFloat> {
            let start = low - margin, end = low + length + margin - size
            return end > start ? start...end : (start + end) / 2...(start + end) / 2
        }
        return (range(visible.minX, visible.width, canvas.width), range(visible.minY, visible.height, canvas.height))
    }

    /// At `offset`'s fractions of the room on `visible`.
    static func custom(_ offset: IndicatorOffset, canvas: CGSize, visible: CGRect) -> IndicatorPlacement {
        let room = room(canvas: canvas, visible: visible)
        func point(_ range: ClosedRange<CGFloat>, _ fraction: Double) -> CGFloat {
            range.lowerBound + CGFloat(min(max(fraction, 0), 1)) * (range.upperBound - range.lowerBound)
        }
        return IndicatorPlacement(frame: CGRect(origin: CGPoint(x: point(room.x, offset.x), y: point(room.y, offset.y)),
                                                size: canvas),
                                  alignment: .center)
    }

    /// The offset for a window dropped at `origin`, pulled back onto `visible`
    /// when it hangs off.
    static func offset(dropped origin: CGPoint, canvas: CGSize, visible: CGRect) -> IndicatorOffset {
        let room = room(canvas: canvas, visible: visible)
        func fraction(_ range: ClosedRange<CGFloat>, _ value: CGFloat) -> Double {
            let length = range.upperBound - range.lowerBound
            return length > 0 ? Double(min(max((value - range.lowerBound) / length, 0), 1)) : 0.5
        }
        return IndicatorOffset(x: fraction(room.x, origin.x), y: fraction(room.y, origin.y))
    }
}

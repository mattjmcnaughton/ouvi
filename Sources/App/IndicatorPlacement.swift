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

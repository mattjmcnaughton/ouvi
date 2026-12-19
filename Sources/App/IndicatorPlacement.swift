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
    static let ovoCanvas = CGSize(width: OvoGlyph.size + 2 * margin, height: OvoGlyph.size + 2 * margin)
    static let margin: CGFloat = 12
    /// Between the indicator and the menu bar or the screen's edge.
    static let gap: CGFloat = 8

    let frame: CGRect
    let alignment: Alignment

    static func canvas(for style: IndicatorStyle) -> CGSize { style == .ovo ? ovoCanvas : canvas }

    /// At `position` within `visible`, the screen without its menu bar and
    /// Dock: the indicator `gap` from the edges it is against, centred on the
    /// others, and pinned to the same edges inside its window so a pill that
    /// grows keeps its place.
    static func at(_ position: IndicatorPosition, canvas: CGSize, visible: CGRect) -> IndicatorPlacement {
        let (horizontal, vertical): (HorizontalAlignment, VerticalAlignment) = switch position {
        case .top: (.center, .top)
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
}

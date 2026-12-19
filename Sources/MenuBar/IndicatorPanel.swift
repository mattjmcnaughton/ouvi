import AppKit
import SwiftUI

/// The compact indicator's window: clear, borderless and fixed in size. It
/// never becomes key and shows over full-screen apps and on every Space. The
/// pill and the orb let every click through to the app underneath; Ovo takes
/// a click to open the full panel, still without taking the keyboard, and a
/// drag to move it.
@MainActor
final class IndicatorPanel {
    /// Answers the first click, though the window is never key or active.
    private final class Host: NSHostingView<IndicatorHost> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let model = IndicatorModel()
    private let panel = NSPanel(contentRect: NSRect(origin: .zero, size: IndicatorPlacement.canvas),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Invalidates a pending order-out when the indicator shows again.
    private var generation = 0
    private let expand: () -> Void
    /// Reports where Ovo was dropped.
    private let moved: (IndicatorOffset) -> Void
    /// The press on Ovo under way: where the pointer and the window started,
    /// and whether it has gone far enough to be a drag.
    private var press: (mouse: NSPoint, origin: NSPoint, dragging: Bool)?
    /// A press that moves less than this, in points, is a click.
    static let dragDistance: CGFloat = 3

    init(presentation: Presentation, expand: @escaping () -> Void, moved: @escaping (IndicatorOffset) -> Void) {
        self.expand = expand
        self.moved = moved
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The glass or the material's hairline separates it; a window shadow would be the clear window's.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        let host = Host(rootView: IndicatorHost(presentation: presentation, model: model, expand: expand,
                                                press: { [weak self] ended in self?.pressed(ended: ended) }))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show(_ style: IndicatorStyle, ovo: OvoStyle, size: OvoSize, theme: AppTheme, at placement: IndicatorPlacement) {
        generation += 1
        press = nil
        model.style = style
        model.ovo = ovo
        model.size = size
        model.theme = theme
        model.alignment = placement.alignment
        panel.ignoresMouseEvents = style != .ovo
        panel.setFrame(placement.frame, display: false)
        panel.orderFrontRegardless()
        model.shown = true
    }

    /// Fades out, then leaves the screen.
    func hide() {
        guard model.shown else { return }
        model.shown = false
        // Nothing to click while it fades.
        panel.ignoresMouseEvents = true
        generation += 1
        let generation = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.generation == generation else { return }
            panel.orderOut(nil)
        }
    }

    /// The visible part of `screen`: without its menu bar and Dock and, in
    /// full screen, still below a notch.
    static func visibleFrame(of screen: NSScreen) -> CGRect {
        var visible = screen.visibleFrame
        visible.size.height = min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - visible.minY
        return visible
    }

    /// Follows the pointer once a press has moved `dragDistance`; a press
    /// that never did is a click.
    private func pressed(ended: Bool) {
        let mouse = NSEvent.mouseLocation
        var current = press ?? (mouse, panel.frame.origin, false)
        if !current.dragging, hypot(mouse.x - current.mouse.x, mouse.y - current.mouse.y) >= Self.dragDistance {
            current.dragging = true
        }
        if current.dragging {
            panel.setFrameOrigin(NSPoint(x: current.origin.x + mouse.x - current.mouse.x,
                                         y: current.origin.y + mouse.y - current.mouse.y))
        }
        press = ended ? nil : current
        guard ended else { return }
        if current.dragging { drop(at: mouse) } else { expand() }
    }

    /// Pulls a window that hangs off the screen under the pointer back onto
    /// it, then reports where it is as fractions of that screen.
    private func drop(at mouse: NSPoint) {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? panel.screen ?? NSScreen.main
        else { return }
        let visible = Self.visibleFrame(of: screen)
        let frame = panel.frame
        let offset = IndicatorPlacement.offset(dropped: frame.origin, canvas: frame.size, visible: visible)
        let settled = IndicatorPlacement.custom(offset, canvas: frame.size, visible: visible).frame
        if settled != frame {
            panel.setFrame(settled, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        moved(offset)
    }
}

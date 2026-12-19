import AppKit
import SwiftUI

/// The compact indicator's window: clear, borderless and fixed in size. It
/// never becomes key and shows over full-screen apps and on every Space. The
/// pill and the orb let every click through to the app underneath; Ovo takes
/// a click to open the full panel, still without taking the keyboard.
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

    init(presentation: Presentation, expand: @escaping () -> Void) {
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
        let host = Host(rootView: IndicatorHost(presentation: presentation, model: model, expand: expand))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show(_ style: IndicatorStyle, ovo: OvoStyle, theme: AppTheme, at placement: IndicatorPlacement) {
        generation += 1
        model.style = style
        model.ovo = ovo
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
}

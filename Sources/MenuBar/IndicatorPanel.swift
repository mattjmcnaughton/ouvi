import AppKit
import SwiftUI

/// The compact indicator's window: clear, borderless and fixed in size. It
/// never becomes key, lets every click through to the app underneath, and
/// shows over full-screen apps and on every Space.
@MainActor
final class IndicatorPanel {
    private let model = IndicatorModel()
    private let panel = NSPanel(contentRect: NSRect(origin: .zero, size: IndicatorPlacement.canvas),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    /// Invalidates a pending order-out when the indicator shows again.
    private var generation = 0

    init(presentation: Presentation) {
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
        let host = NSHostingView(rootView: IndicatorHost(presentation: presentation, model: model))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show(_ style: IndicatorStyle, at placement: IndicatorPlacement) {
        generation += 1
        model.style = style
        model.alignment = placement.alignment
        panel.setFrame(placement.frame, display: false)
        panel.orderFrontRegardless()
        model.shown = true
    }

    /// Fades out, then leaves the screen.
    func hide() {
        guard model.shown else { return }
        model.shown = false
        generation += 1
        let generation = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.generation == generation else { return }
            panel.orderOut(nil)
        }
    }
}

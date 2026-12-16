import AppKit
import SwiftUI

/// A short on-screen hint at the bottom of the screen: which rule fired.
enum HUD {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?
    /// Counts shows, so the end of an old fade-out never hides a newer text.
    private static var generation = 0

    static func show(_ text: String) {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        let host = NSHostingView(rootView: HUDView(text: text))
        // Measure before clearing sizingOptions below; whole points, so the text is never cut off.
        let fitting = host.fittingSize
        let size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        // Never make the hosting view the panel's contentView: SwiftUI then manages the window's size
        // during layout, and AppKit throws ("needs another Update Constraints in Window pass", #17).
        // The panel is sized here by hand, so the hosting view must not add size constraints either.
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        let container = NSView(frame: host.frame)
        container.addSubview(host)
        panel.contentView = container
        panel.setContentSize(size)

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 120))
        }
        generation += 1
        let shown = generation
        // Through the animator, to replace a fade-out that may still be running.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.orderFrontRegardless()

        hideWork?.cancel()
        let work = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }, completionHandler: {
                if shown == generation { panel.orderOut(nil) }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

private struct HUDView: View {
    let text: String

    var body: some View {
        Text(text)
            .lineLimit(1)
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

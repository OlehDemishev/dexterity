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
        container.addSubview(makeCapsule(around: host))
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

    /// A translucent capsule: Liquid Glass on macOS 26 and later, a blur of what is behind the window before.
    /// A SwiftUI material blends the whole background into one flat colour here and looks opaque.
    private static func makeCapsule(around content: NSView) -> NSView {
        let frame = content.frame
        let radius = frame.height / 2
        // CI may still build with an SDK that has no NSGlassEffectView.
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = radius
            glass.contentView = content
            return glass
        }
        #endif
        let blur = NSVisualEffectView(frame: frame)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        // The panel is never the active window; without this the blur would be drawn as inactive.
        blur.state = .active
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: frame.height), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: 0, left: radius, bottom: 0, right: radius)
        mask.resizingMode = .stretch
        blur.maskImage = mask
        blur.addSubview(content)
        return blur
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
    }
}

import AppKit
import DexterityCore
import SwiftUI

/// The hint of the protection from ⌘Q and ⌘W (#112, ADR-0060): what to do for the shortcut that was just kept back. It takes no
/// click and no focus, shows on the screen of the app in front, and only draws what the engine publishes (`Engine.onQuitHint`,
/// newest only, every state numbered); it goes away with the state. Nothing is kept or logged.
@MainActor
enum QuitHintPanel {
    private static var panel: NSPanel?
    private static var lastGeneration: UInt64 = 0

    static func show(generation: UInt64, hint: QuitHint?) {
        guard generation > lastGeneration else { return }
        lastGeneration = generation
        guard let hint, let screen = SequenceHintPanel.activeScreen() else { return close() }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let area = screen.visibleFrame
        arrange(fit(hint.text, area: area), on: panel, area: area)
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: hint.text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The hosting view and size (`PanelSizing`), also used by the check tool (`PanelCheck`).
    static func fit(_ text: String, area: CGRect) -> PanelSizing.Fit<QuitHintView> {
        let maxWidth = min(floor(area.width * 0.6), 460)
        return PanelSizing.fit(QuitHintView(text: text, maxWidth: maxWidth), limit: NSSize(width: maxWidth, height: floor(area.height * 0.8)))
    }

    /// Puts the measured view into the panel without showing it: also what the check tool runs.
    static func arrange(_ fitted: PanelSizing.Fit<QuitHintView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel, wrap: { makeBackground(around: $0, size: fitted.size) },
                          origin: { SequenceHintPanel.origin(for: $0, area: area) })
    }

    private static func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }

    /// As the HUD: Liquid Glass on macOS 26 and later, a blur of what is behind before.
    private static func makeBackground(around content: NSView, size: NSSize) -> NSView {
        let frame = NSRect(origin: .zero, size: size)
        let radius: CGFloat = 16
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
        blur.state = .active
        blur.maskImage = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        blur.addSubview(content)
        return blur
    }
}

/// One line, wrapped if a language makes it long.
struct QuitHintView: View {
    let text: String
    let maxWidth: CGFloat

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 15, weight: .semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: maxWidth)
    }
}

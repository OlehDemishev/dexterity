import AppKit
import DexterityCore
import SwiftUI

/// The label with the layout's short name after a change (#110, ADR-0055 point 6): at the text cursor, at the pointer or in the
/// middle of the screen (`LayoutLabelPlacement` says where). It takes no click and no focus, shows on every Space and over
/// full-screen apps, and only draws what the engine publishes (`Engine.onLayoutLabel`). Nothing is kept or logged.
@MainActor
enum LayoutLabelPanel {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ state: LayoutLabelState) {
        hideWork?.cancel()
        hideWork = nil
        guard case .show(let label) = state else { return close() }
        let fitted = fit(label.text)
        let screens = NSScreen.screens.map { LayoutLabelPlacement.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        guard let origin = LayoutLabelPlacement.origin(of: label, size: fitted.size, screens: screens, pointer: NSEvent.mouseLocation)
        else { return close() }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        arrange(fitted, on: panel, at: origin)
        panel.orderFrontRegardless()
        let work = DispatchWorkItem { MainActor.assumeIsolated { close() } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + label.seconds, execute: work)
    }

    /// The hosting view and size (`PanelSizing`), also used by the check tool (`PanelCheck`).
    static func fit(_ text: String) -> PanelSizing.Fit<LayoutLabelView> { PanelSizing.fit(LayoutLabelView(text: text)) }

    /// Puts the measured view into the panel without showing it: also what the check tool runs.
    static func arrange(_ fitted: PanelSizing.Fit<LayoutLabelView>, on panel: NSPanel, at origin: CGPoint) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel, wrap: { makeBackground(around: $0, size: fitted.size) },
                          origin: { _ in origin })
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
        let radius: CGFloat = 9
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

struct LayoutLabelView: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .lineLimit(1)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .frame(minWidth: 26)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
    }
}

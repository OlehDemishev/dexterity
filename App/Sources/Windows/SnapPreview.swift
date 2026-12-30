import AppKit

/// The area a window dragged to an edge will take (ADR-0066 point 3): draws only, takes no click and no focus.
@MainActor enum SnapPreview {
    private static var panel: NSPanel?

    static func show(_ frame: CGRect?) {
        guard let frame else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let panel = Self.panel ?? make()
        Self.panel = panel
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private static func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        view.layer?.borderWidth = 2
        view.layer?.cornerRadius = 10
        panel.contentView = view
        return panel
    }
}

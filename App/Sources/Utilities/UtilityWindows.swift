import AppKit
import SwiftUI
import DexterityCore

/// The panels of the utilities (ADR-0075): one of each, made when first asked for and gone when closed. A panel that does not
/// activate Dexterity, so that the app in front stays in front.
@MainActor
final class UtilityWindows: NSObject, NSWindowDelegate {
    private var panels: [Utility: NSPanel] = [:]

    func show<Content: View>(_ utility: Utility, title: String, size: NSSize, content: () -> Content) {
        if let panel = panels[utility] { return panel.makeKeyAndOrderFront(nil) }
        let panel = EscapePanel(contentRect: NSRect(origin: .zero, size: size),
                                styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = title
        let host = NSHostingView(rootView: content().interfaceScaled().environment(\.locale, Loc.locale))
        host.sizingOptions = []
        panel.contentView = host
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panels[utility] = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func close(_ utility: Utility) { panels[utility]?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSPanel else { return }
        closing.contentView = nil
        panels = panels.filter { $0.value !== closing }
    }
}

private final class EscapePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
}

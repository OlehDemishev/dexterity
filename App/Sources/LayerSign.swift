import AppKit
import DexterityCore
import SwiftUI

/// The small sign of a layer that a tap switched on (#114, ADR-0061 part 1): which layer and how to leave. It never takes focus and
/// never takes a click (the hint's panel), and only draws what the engine publishes (`Engine.onLayerSign`, newest only, numbered).
@MainActor
enum LayerSignPanel {
    private static var panel: HintPanel?
    private static var host: NSHostingView<LayerSignView>?
    private static var lastGeneration: UInt64 = 0

    static func show(_ state: LayerSignState) {
        guard state.generation > lastGeneration else { return }
        lastGeneration = state.generation
        guard let key = state.key else { return close() }
        guard let screen = SequenceHintPanel.activeScreen() else { return close() }
        let panel = self.panel ?? HintPanel()
        self.panel = panel
        let area = screen.visibleFrame
        let fitted = fit(key, area: area)
        arrange(fitted, on: panel, area: area)
        host = fitted.host
        panel.orderFrontRegardless()
        announce(LayerSignState.title(key) + ". " + LayerSignState.leave(key), from: panel)
    }

    /// The one place the sign is measured (`PanelSizing`), also used by the check tool (`PanelCheck`).
    static func fit(_ key: String, area: CGRect) -> PanelSizing.Fit<LayerSignView> {
        let maxWidth = min(floor(area.width * 0.6), 460)
        return PanelSizing.fit(LayerSignView(key: key, maxWidth: maxWidth),
                               limit: NSSize(width: maxWidth, height: floor(area.height * 0.5)))
    }

    /// Puts the measured view into the panel without showing it: also what the check tool runs.
    static func arrange(_ fitted: PanelSizing.Fit<LayerSignView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel,
                          wrap: { SequenceHintPanel.makeBackground(around: $0, size: fitted.size) },
                          origin: { SequenceHintPanel.origin(for: $0, area: area) })
    }

    private static func close() {
        guard host != nil, let panel else { return }
        announce(LayerSignState.offAnnouncement, from: panel)
        panel.orderOut(nil)
        panel.contentView = nil
        host = nil
    }

    private static func announce(_ text: String, from panel: NSPanel) {
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// Appears and goes without animation, so Reduce Motion has nothing to turn off.
struct LayerSignView: View {
    let key: String
    let maxWidth: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "computermouse")
                .font(.system(size: 20, weight: .semibold))
                .accessibilityHidden(true)
            // The icon, the spacing and the padding take the rest of the width.
            WrapLayout(maxWidth: maxWidth - 80) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: LayerSignState.title(key))
                        .font(.system(size: 14, weight: .semibold))
                    Text(verbatim: LayerSignState.leave(key))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

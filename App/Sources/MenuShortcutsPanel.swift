import AppKit
import DexterityCore
import SwiftUI

/// The panel with the keyboard shortcuts of the front app's menus (#113, ADR-0057). Like the other hint panels it never takes focus
/// or a click, shows on the screen of the app in front, also over a full-screen app, and appears without animation. It draws what the
/// engine publishes (`Engine.onMenuShortcuts`) and keeps nothing once it is closed.
@MainActor
enum MenuShortcutsPanel {
    private static var panel: HintPanel?

    static func show(_ state: MenuPanelState) {
        guard case .open(let content) = state, let screen = SequenceHintPanel.activeScreen() else {
            panel?.orderOut(nil)
            panel?.contentView = nil
            panel = nil
            return
        }
        let panel = self.panel ?? HintPanel()
        self.panel = panel
        let area = screen.visibleFrame
        arrange(fit(content, area: area), on: panel, area: area)
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: String(localized: "Keyboard shortcuts of \(MenuShortcutsView.clean(content.appName))",
                                  comment: "Said by VoiceOver when the panel of an app's menu shortcuts appears. %@ is the name of the app."),
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    /// The hosting view and size of the panel for `content` on a screen of this visible area: the one place it is measured, also used
    /// by the check tool (`PanelCheck`).
    static func fit(_ content: MenuPanelContent, area: CGRect) -> PanelSizing.Fit<MenuShortcutsView> {
        let view = MenuShortcutsView(content: content, columns: MenuShortcutsView.columns(for: content.list, area: area))
        return PanelSizing.fit(view, limit: NSSize(width: floor(area.width), height: floor(area.height)))
    }

    static func arrange(_ fitted: PanelSizing.Fit<MenuShortcutsView>, on panel: NSPanel, area: CGRect) {
        PanelSizing.apply(host: fitted.host, size: fitted.size, to: panel,
                          wrap: { SequenceHintPanel.makeBackground(around: $0, size: fitted.size) },
                          origin: { NSPoint(x: area.midX - $0.width / 2, y: max(area.minY, area.midY - $0.height / 2)) })
    }
}

/// The app's name, then the menus in columns: per menu its title and a line for each item with its keys. Every line has one height,
/// so what fits on the screen is counted, not guessed; whole menus that do not fit are said at the foot.
struct MenuShortcutsView: View {
    static let columnWidth: CGFloat = 290
    static let columnSpacing: CGFloat = 22
    static let lineHeight: CGFloat = 20
    static let padding: CGFloat = 20
    /// The head and the foot, with their spacing.
    static let around: CGFloat = 104

    let content: MenuPanelContent
    let columns: MenuColumns
    @Environment(\.colorSchemeContrast) private var contrast

    static func columns(for list: MenuShortcutList, area: CGRect) -> MenuColumns {
        let width = area.width * 0.92 - 2 * padding + columnSpacing
        let height = area.height * 0.9 - 2 * padding - around
        return MenuColumns.pack(rowCounts: list.menus.map(\.rows.count), lines: max(2, Int(height / lineHeight)),
                                maxColumns: max(1, Int(width / (columnWidth + columnSpacing))))
    }

    /// Titles come from another app: nothing may hide in them.
    static func clean(_ text: String) -> String { VisibleText.make(text).text }

    private var width: CGFloat {
        let count = CGFloat(max(1, columns.columns.count))
        return count * Self.columnWidth + (count - 1) * Self.columnSpacing
    }

    private var strong: Bool { contrast == .increased }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: Self.clean(content.appName))
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
            if !columns.columns.isEmpty {
                HStack(alignment: .top, spacing: Self.columnSpacing) {
                    ForEach(columns.columns.indices, id: \.self) { index in
                        column(columns.columns[index])
                    }
                }
            }
            foot
        }
        .padding(Self.padding)
        .background(strong ? Color(nsColor: .windowBackgroundColor) : Color.clear)
        .overlay {
            if strong { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary, lineWidth: 2) }
        }
    }

    private func column(_ lines: [MenuColumns.Line]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                line(lines[index])
                    .frame(width: Self.columnWidth, height: Self.lineHeight, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func line(_ line: MenuColumns.Line) -> some View {
        switch line {
        case .gap:
            Color.clear
        case .title(let menu):
            Text(verbatim: Self.clean(content.list.menus[menu].title))
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        case .row(let menu, let index):
            row(content.list.menus[menu].rows[index])
        }
    }

    private func row(_ row: MenuShortcutRow) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: Self.clean(row.text))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(verbatim: row.keys)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .fixedSize()
        }
        .font(.system(size: 13))
        .foregroundStyle(row.enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(strong ? Color.secondary : Color.primary.opacity(0.7)))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var foot: some View {
        if columns.missing > 0 {
            note(Text("\(columns.missing) menus do not fit on this screen", bundle: PanelSizing.resources,
                      comment: "Panel of menu shortcuts: at its foot. The number is how many whole menus are not shown. Plural."))
        }
        if !content.list.complete {
            note(Text("Not complete: the app did not give all its menus in time", bundle: PanelSizing.resources,
                      comment: "Panel of menu shortcuts: at its foot, when reading the menus of the app was stopped."))
        }
    }

    private func note(_ text: Text) -> some View {
        WrapLayout(maxWidth: width) {
            text
                .font(.system(size: 12))
                .foregroundStyle(strong ? Color.primary : Color.secondary)
        }
    }
}

import SwiftUI
import DexterityCore

/// The Shortcuts window (#113): one list of Dexterity's keyboard rules and macOS's shortcuts, with a search, a filter and
/// what uses the same keys marked. A SwiftUI `Window` scene. It reads only.
struct ShortcutsWindow: View {
    static let id = "shortcuts"

    @EnvironmentObject var shortcuts: ShortcutsModel
    @EnvironmentObject var apps: InstalledApps
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var tracker = SceneWindowTracker()

    var body: some View {
        VStack(spacing: 0) {
            ShortcutControls()
            Divider()
            ShortcutList(rows: shortcuts.shown(appName: appName))
            Divider()
            Text("macOS’s shortcuts are read from its settings. Dexterity never changes them.",
                 comment: "Under the list of the Shortcuts window.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .frame(minWidth: 620, minHeight: 420)
        .background(WindowFinder { window in
            window.isRestorable = false
            tracker.onOpen = {
                shortcuts.open()
                apps.scan(extraBundleIDs: shortcuts.rows.flatMap { $0.onlyInApps + $0.exceptApps })
            }
            tracker.onClose = { shortcuts.close() }
            tracker.attach(window)
        })
        // Back from System Settings, or from another window: the settings may have changed.
        .onChange(of: controlActiveState) {
            if controlActiveState != .inactive { shortcuts.refresh() }
        }
    }

    private func appName(_ bundleID: String) -> String {
        apps.catalog.displayName(for: bundleID)
    }
}

/// The search field and the filter.
struct ShortcutControls: View {
    @EnvironmentObject var shortcuts: ShortcutsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(text: $shortcuts.query) {
                Text("Search by name, key or app", comment: "Placeholder of the search field of the Shortcuts window.")
            }
            .textFieldStyle(.roundedBorder)
            Picker(selection: $shortcuts.filter) {
                Text("All", comment: "Filter of the Shortcuts window: every shortcut.").tag(ShortcutFilter.all)
                Text("Dexterity’s", comment: "Filter of the Shortcuts window: only the user's rules in Dexterity.").tag(ShortcutFilter.dexterity)
                Text("macOS’s", comment: "Filter of the Shortcuts window: only the shortcuts of macOS.").tag(ShortcutFilter.macOS)
                Text("Conflicts only", comment: "Filter of the Shortcuts window: only the shortcuts that use the same keys as another.").tag(ShortcutFilter.conflicts)
            } label: {
                Text("Show", comment: "Accessibility label of the filter of the Shortcuts window.")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(12)
    }
}

struct ShortcutList: View {
    let rows: [ShortcutRow]

    var body: some View {
        if rows.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "No Shortcuts", comment: "Shown in the Shortcuts window when the search and filter leave nothing."), systemImage: "command")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(rows) { row in
                ShortcutRowView(row: row)
            }
        }
    }
}

struct ShortcutRowView: View {
    @EnvironmentObject var shortcuts: ShortcutsModel
    @EnvironmentObject var apps: InstalledApps
    @Environment(\.openWindow) private var openWindow
    let row: ShortcutRow

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: row.keys)
                .font(.body.weight(.medium))
                .frame(width: 180, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: row.name)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(row.conflicts, id: \.self) { conflict in
                    // Only the sign is orange: orange text on white has a contrast of 2.3 to 1.
                    Label { Text(verbatim: conflict) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            button
        }
        .padding(.vertical, 3)
        .opacity(row.isOn ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture {
            if case .rule(let id) = row.id { openRule(id) }
        }
    }

    @ViewBuilder private var button: some View {
        switch row.id {
        case .rule(let id):
            Button { openRule(id) } label: { Image(systemName: "chevron.forward") }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Show in the Rules window", comment: "Button on one of the user's rules in the Shortcuts window."))
                .help(Text("Show in the Rules window", comment: "Button on one of the user's rules in the Shortcuts window."))
        case .system:
            Button { shortcuts.openKeyboardSettings() } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .accessibilityLabel(SystemSettingsPane.keyboard.buttonTitle)
                .help(SystemSettingsPane.keyboard.help)
        }
    }

    private func openRule(_ id: UUID) {
        shortcuts.select(rule: id)
        openWindow(id: RulesWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Whose it is, whether it is on, and the apps it is limited to.
    private var details: String {
        var parts: [String] = [row.isDexterity ? "Dexterity" : "macOS"]
        parts.append(row.isOn ? String(localized: "On", comment: "In a row of the Shortcuts window: the shortcut is switched on.")
                              : String(localized: "Off", comment: "In a row of the Shortcuts window: the shortcut is switched off."))
        if row.isWaiting {
            parts.append(String(localized: "Waits for your approval", comment: "In a row of the Shortcuts window: the rule does not run until the user approves it."))
        }
        if !row.onlyInApps.isEmpty {
            parts.append(String(localized: "Only in \(names(row.onlyInApps))", comment: "In a row of the Shortcuts window: the rule works only in these apps. The value is a list of app names."))
        }
        if !row.exceptApps.isEmpty {
            parts.append(String(localized: "Not in \(names(row.exceptApps))", comment: "In a row of the Shortcuts window: the rule does not work in these apps. The value is a list of app names."))
        }
        return parts.joined(separator: " · ")
    }

    private func names(_ bundleIDs: [String]) -> String {
        Loc.list(bundleIDs.map { VisibleText.make(apps.catalog.displayName(for: $0)).text })
    }
}

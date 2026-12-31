import SwiftUI
import DexterityCore

/// The section Keyboard Shortcuts of the main window (#113, #180, ADR-0064): one list of Dexterity's keyboard rules and macOS's
/// shortcuts, with a search, a filter and what uses the same keys marked. Its model is open exactly while it is chosen and the
/// window is open (`MainWindowModel`). It reads only.
struct ShortcutsSectionView: View {
    @ObservedObject var shortcuts: ShortcutsModel
    /// Observed so the rows and the search show app names once the scan is done.
    @EnvironmentObject var apps: InstalledApps
    /// Counts the ways from the search to the list.
    @State private var fromSearch = 0

    var body: some View {
        let rows = shortcuts.visible
        VStack(spacing: 0) {
            ShortcutHead(shortcuts: shortcuts, toList: {
                guard !rows.isEmpty else { return false }
                fromSearch += 1
                return true
            })
            Rectangle().fill(Look.line).frame(height: 1)
            content(rows)
                .frame(maxWidth: Look.contentWidth, maxHeight: .infinity)
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Look.line).frame(height: 1)
            Text("macOS’s shortcuts are read from its settings. Dexterity never changes them.",
                 comment: "Under the list of the section Keyboard Shortcuts.")
                .lookNote()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Look.pageMargin)
                .padding(.vertical, 10)
        }
        .background(Look.pageGround)
    }

    @ViewBuilder private func content(_ rows: [ShortcutRow]) -> some View {
        if !rows.isEmpty {
            // A new filter begins at the top.
            ShortcutList(shortcuts: shortcuts, rows: rows, fromSearch: fromSearch)
                .id(shortcuts.filter)
        } else if shortcuts.filter == .conflicts && shortcuts.conflictCount == 0 {
            ContentUnavailableView {
                Label(String(localized: "No Conflicts", comment: "Section Keyboard Shortcuts, filter Conflicts only: nothing uses the same keys."),
                      systemImage: "checkmark.circle")
            } description: {
                Text("No shortcut uses the same keys as another.", comment: "Section Keyboard Shortcuts, under “No Conflicts”.")
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Shortcuts", comment: "Shown in the section Keyboard Shortcuts when the search and filter leave nothing."),
                      systemImage: "command")
            } actions: {
                Button(String(localized: "Show All Shortcuts", comment: "Button under “No Shortcuts”: empties the search field and chooses the filter All.")) {
                    shortcuts.showAll()
                }
                .buttonStyle(LookButtonStyle())
            }
        }
    }
}

/// The title, the search field and the filter.
private struct ShortcutHead: View {
    @ObservedObject var shortcuts: ShortcutsModel
    let toList: () -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: MainSection.shortcuts.title)
                .font(Look.titleFont)
                .foregroundStyle(Look.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 18)
                .frame(minHeight: 28)
            LookSearchField(text: $shortcuts.query, prompt: Text(verbatim: searchPrompt), label: Text(verbatim: searchPrompt),
                            toList: toList)
            ChipsLayout(spacing: 6) {
                ForEach(ShortcutFilter.allCases, id: \.self) { filter in
                    LookChip(title: Self.title(of: filter), selected: shortcuts.filter == filter, count: count(of: filter)) {
                        shortcuts.filter = filter
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Show", comment: "Accessibility label of the filter of the section Keyboard Shortcuts."))
            .padding(.horizontal, 18)
        }
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: Look.contentWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WindowDragArea())
    }

    private var searchPrompt: String {
        String(localized: "Search by name, key or app", comment: "Placeholder of the search field of the section Keyboard Shortcuts.")
    }

    private func count(of filter: ShortcutFilter) -> Int? {
        filter == .conflicts && shortcuts.conflictCount > 0 ? shortcuts.conflictCount : nil
    }

    static func title(of filter: ShortcutFilter) -> String {
        switch filter {
        case .all: return String(localized: "All", comment: "Filter chip of the section Keyboard Shortcuts: every shortcut.")
        case .dexterity: return String(localized: "Dexterity’s", comment: "Filter of the section Keyboard Shortcuts: only the user's rules in Dexterity.")
        case .macOS: return String(localized: "macOS’s", comment: "Filter of the section Keyboard Shortcuts: only the shortcuts of macOS.")
        case .conflicts: return String(localized: "Conflicts only", comment: "Filter of the section Keyboard Shortcuts: only the shortcuts that use the same keys as another.")
        }
    }
}

/// The rows. One focus for the whole list, like the list of rules: the arrow keys, Home and End move a frame through the rows,
/// Return or Space does what the row's button does. A row's button is also there for the pointer and VoiceOver.
private struct ShortcutList: View {
    let shortcuts: ShortcutsModel
    let rows: [ShortcutRow]
    /// Changes when the keyboard comes here from the search.
    let fromSearch: Int
    @State private var marked: ShortcutRow.ID?
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        ShortcutRowView(row: row, isKey: shortcuts.isKeys(row), marked: focused && marked == row.id,
                                        open: { open(row) }, choose: { choose(row) })
                        Rectangle().fill(Look.line).frame(height: 1).padding(.horizontal, 11)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { go(proxy) { $0.step(from: marked, down: false) } }
            .onKeyPress(.downArrow) { go(proxy) { $0.step(from: marked, down: true) } }
            .onKeyPress(.home) { go(proxy) { $0.first } }
            .onKeyPress(.end) { go(proxy) { $0.last } }
            .onKeyPress(.return) { act() }
            .onKeyPress(.space) { act() }
            .onChange(of: fromSearch) { focused = true }
            // The keyboard came to the list: something shows where it is, in sight.
            .onChange(of: focused) {
                guard focused else { return }
                if !rows.contains(where: { $0.id == marked }) { marked = rows.first?.id }
                if let marked { proxy.scrollTo(marked) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: MainSection.shortcuts.title))
        }
    }

    private func go(_ proxy: ScrollViewProxy, to next: ([ShortcutRow.ID]) -> ShortcutRow.ID?) -> KeyPress.Result {
        guard let item = next(rows.map(\.id)) else { return .ignored }
        // From a row's button, too: the frame is drawn only while the list has the keyboard.
        focused = true
        marked = item
        proxy.scrollTo(item)
        return .handled
    }

    /// Only what the list shows and marks: not a row that the search hides, nor one marked before the keyboard went to a button.
    private func act() -> KeyPress.Result {
        guard focused, let row = rows.first(where: { $0.id == marked }) else { return .ignored }
        open(row)
        return .handled
    }

    private func open(_ row: ShortcutRow) {
        switch row.id {
        case .rule(let id): shortcuts.select(rule: id)
        case .system: shortcuts.openKeyboardSettings()
        }
    }

    /// A click on the row itself: one of the user's rules leads to it, one of macOS is only marked.
    private func choose(_ row: ShortcutRow) {
        focused = true
        marked = row.id
        if case .rule = row.id { open(row) }
    }
}

private struct ShortcutRowView: View {
    static let keysWidth: CGFloat = 190

    @EnvironmentObject var apps: InstalledApps
    let row: ShortcutRow
    /// The keys are one combination, drawn as a key cap; else they are words.
    let isKey: Bool
    let marked: Bool
    let open: () -> Void
    let choose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            keys
                .frame(width: Self.keysWidth, alignment: .leading)
            words
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            button
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .overlay {
            if marked { RoundedRectangle(cornerRadius: 9).strokeBorder(Look.accentText, lineWidth: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
    }

    // What is off is quieter, but never too faint to read: no opacity.
    private var color: Color { row.isOn ? Look.text : Look.quiet }

    @ViewBuilder private var keys: some View {
        if isKey {
            LookKeyCap(text: row.keys, color: color)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(verbatim: row.keys)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: row.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: details)
                .font(.system(size: 12))
                .foregroundStyle(Look.quiet)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(row.conflicts, id: \.self) { conflict in
                // Only the sign is orange: orange text on white has a contrast of 2.3 to 1.
                WarningLabel(conflict)
                    .font(.system(size: 12))
                    .foregroundStyle(Look.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var button: some View {
        switch row.id {
        case .rule:
            Button(action: open) { Image(systemName: "chevron.forward") }
                .buttonStyle(LookButtonStyle(square: true))
                .accessibilityLabel(Text("Show in Rules", comment: "Button on one of the user's rules in the section Keyboard Shortcuts."))
                .accessibilityValue(Text(verbatim: row.name))
                .help(Text("Show in Rules", comment: "Button on one of the user's rules in the section Keyboard Shortcuts."))
        case .system:
            Button(action: open) { Image(systemName: "gearshape") }
                .buttonStyle(LookButtonStyle(square: true))
                .accessibilityLabel(SystemSettingsPane.keyboard.buttonTitle)
                .accessibilityValue(Text(verbatim: row.name))
                .help(SystemSettingsPane.keyboard.help)
        }
    }

    /// Whose it is, whether it is on, and the apps it is limited to.
    private var details: String {
        var parts: [String] = [row.isDexterity ? "Dexterity" : "macOS"]
        parts.append(row.isOn ? String(localized: "On", comment: "In a row of the section Keyboard Shortcuts: the shortcut is switched on.")
                              : String(localized: "Off", comment: "A rule in the list is switched off, or no rule for an edge of the trackpad is on."))
        if row.isWaiting {
            parts.append(String(localized: "Waits for your approval", comment: "In a row of the section Keyboard Shortcuts: the rule does not run until the user approves it."))
        }
        if !row.onlyInApps.isEmpty {
            parts.append(String(localized: "Only in \(names(row.onlyInApps))", comment: "In a row of the section Keyboard Shortcuts: the rule works only in these apps. The value is a list of app names."))
        }
        if !row.exceptApps.isEmpty {
            parts.append(String(localized: "Not in \(names(row.exceptApps))", comment: "In a row of the section Keyboard Shortcuts: the rule does not work in these apps. The value is a list of app names."))
        }
        return parts.joined(separator: " · ")
    }

    private func names(_ bundleIDs: [String]) -> String {
        Loc.list(bundleIDs.map { VisibleText.make(apps.catalog.displayName(for: $0)).text })
    }
}

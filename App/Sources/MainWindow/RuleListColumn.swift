import SwiftUI
import DexterityCore

/// One row of the list: a rule, a rule that could not be read (#26), or the list of rules that wait for
/// approval (ADR-0034).
enum RuleListItem: Hashable {
    case rule(UUID)
    case unreadable(UnreadableRuleID)
    case waitingList

    /// The item an arrow key goes to; with none of them chosen, the first or the last.
    static func next(from selected: RuleListItem?, down: Bool, in items: [RuleListItem]) -> RuleListItem? {
        guard let index = selected.flatMap(items.firstIndex) else { return down ? items.first : items.last }
        return items[min(max(index + (down ? 1 : -1), 0), items.count - 1)]
    }
}

/// The list of rules (#180): title, ready-made and new, search, the chips, then the rows. Each row reads "When … in … do …".
/// Rules that could not be read come last, greyed out. The waiting list and unreadable rules are never filtered away.
///
/// Its own selection, keys and VoiceOver: a `List` cannot take this look.
struct RuleListColumn: View {
    @EnvironmentObject var editor: RuleEditorModel
    /// Observed so the sentences show app names once the scan is done.
    @EnvironmentObject var apps: InstalledApps
    @State private var confirmDelete: UUID?
    @State private var confirmDeleteUnreadable: UnreadableRuleID?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool

    var body: some View {
        let all = editor.session.rows
        let rows = editor.visibleRows(all)
        VStack(alignment: .leading, spacing: 0) {
            header
            searchField
            chips
            list(rows, hidesAll: rows.isEmpty && !all.isEmpty)
        }
        .background(Look.page)
        .confirmDeleteRule(id: $confirmDelete)
        .confirmDeleteUnreadableRule(id: $confirmDeleteUnreadable)
    }

    private var header: some View {
        let readyMade = editor.readyMadeRules
        return HStack(spacing: 8) {
            Text("Rules")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Look.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            // Ready-made rules missing from the file, e.g. the middle click rules for an older file (#56).
            Menu {
                ForEach(readyMade) { rule in
                    Button(rule.name) { editor.addReadyMade(rule) }
                }
            } label: {
                Text("Ready-made", comment: "Button above the list of rules: a menu of Dexterity's ready-made rules that are not in the list.")
            }
            .menuStyle(.button)
            .buttonStyle(LookButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(readyMade.isEmpty)
            .accessibilityLabel(Text("Add Ready-Made Rule", comment: "Toolbar menu of the Rules window: adds one of Dexterity's ready-made rules (e.g. a middle click) that is not in the rule list."))
            .help(Text("Add one of Dexterity's ready-made rules that is not in your list. It is added switched off.", comment: "Tooltip of the Add Ready-Made Rule menu in the Rules window."))
            Button {
                editor.newRule()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(LookButtonStyle(kind: .prominent, square: true))
            .accessibilityLabel(Text("Add Rule"))
            .help("Add a rule")
            .keyboardShortcut("n", modifiers: .command)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .background(WindowDragArea())
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            TextField("Search", text: $editor.search, prompt: Text("Search", comment: "Prompt of the search field above the list of rules."))
                .textFieldStyle(.plain)
                .labelsHidden()
                .focused($searchFocused)
                .accessibilityLabel(Text("Search rules", comment: "Read by VoiceOver for the search field above the list of rules."))
            if !editor.search.isEmpty {
                Button {
                    editor.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Look.quiet)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear Search", comment: "Read by VoiceOver for the button that empties the search field."))
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 11)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(Look.field))
        .lookOutline(radius: 8, line: Look.strongLine)
        .padding(.horizontal, 18)
        // ⌘F goes to the field.
        .background {
            Button {
                searchFocused = true
            } label: {
                EmptyView()
            }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .focusable(false)
                .accessibilityHidden(true)
        }
    }

    private var chips: some View {
        ChipsLayout(spacing: 6) {
            ForEach(RuleFilter.allCases, id: \.self) { filter in
                LookChip(title: Self.title(of: filter), selected: editor.filter == filter) { editor.filter = filter }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    static func title(of filter: RuleFilter) -> String {
        switch filter {
        case .all: return String(localized: "All", comment: "Filter chip above the list of rules: every rule.")
        case .trackpad: return String(localized: "Trackpad")
        case .keyboard: return String(localized: "Keyboard")
        case .others: return String(localized: "Others", comment: "Filter chip above the list of rules: rules that are neither trackpad nor keyboard rules (typed abbreviations).")
        }
    }

    // MARK: Rows

    private func items(_ rows: [RuleEditorSession.Row]) -> [RuleListItem] {
        var items: [RuleListItem] = editor.waitingRules.isEmpty ? [] : [.waitingList]
        items += rows.map { .rule($0.id) }
        items += editor.unreadableRules.map { .unreadable($0.id) }
        return items
    }

    private var selected: RuleListItem? {
        if editor.waitingListSelected { return .waitingList }
        if let id = editor.unreadableSelection { return .unreadable(id) }
        return editor.selection.map(RuleListItem.rule)
    }

    private func select(_ item: RuleListItem) {
        listFocused = true
        switch item {
        case .rule(let id): editor.selection = id
        case .unreadable(let id): editor.unreadableSelection = id
        case .waitingList: editor.selectWaitingList()
        }
    }

    private func go(to item: RuleListItem?) -> KeyPress.Result {
        guard let item else { return .ignored }
        select(item)
        return .handled
    }

    /// Only what the list shows: the Delete key must not ask about a rule that the search or a chip hides.
    private func deleteSelected(in items: [RuleListItem]) {
        guard let selected, items.contains(selected) else { return }
        switch selected {
        case .rule(let id): confirmDelete = id
        case .unreadable(let id): confirmDeleteUnreadable = id
        case .waitingList: break
        }
    }

    private func list(_ rows: [RuleEditorSession.Row], hidesAll: Bool) -> some View {
        let items = items(rows)
        let selected = selected
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !editor.waitingRules.isEmpty {
                        waitingRow(selected: selected == .waitingList)
                            .id(RuleListItem.waitingList)
                    }
                    ForEach(rows) { row in
                        ruleRow(row, selected: selected == .rule(row.id))
                            .id(RuleListItem.rule(row.id))
                    }
                    if hidesAll { nothingFound }
                    if !editor.unreadableRules.isEmpty {
                        UnreadableSectionHeader(count: editor.unreadableRules.count)
                            .padding(.horizontal, 11)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                        ForEach(editor.unreadableRules, id: \.id) { rule in
                            unreadableRow(rule, selected: selected == .unreadable(rule.id))
                                .id(RuleListItem.unreadable(rule.id))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { go(to: .next(from: selected, down: false, in: items)) }
            .onKeyPress(.downArrow) { go(to: .next(from: selected, down: true, in: items)) }
            .onKeyPress(.home) { go(to: items.first) }
            .onKeyPress(.end) { go(to: items.last) }
            .onDeleteCommand { deleteSelected(in: items) }
            .onChange(of: selected) {
                if let item = self.selected { proxy.scrollTo(item) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Rules"))
        }
    }

    private var nothingFound: some View {
        VStack(spacing: 10) {
            Text("No rules found", comment: "In the list of rules when the search or the filter leaves none.")
                .font(.system(size: 13))
                .foregroundStyle(Look.quiet)
            Button(String(localized: "Show All Rules", comment: "Button under “No rules found”: empties the search field and chooses the filter All.")) {
                editor.clearFilter()
            }
            .buttonStyle(LookButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private func waitingRow(selected: Bool) -> some View {
        WaitingListRow(count: editor.waitingRules.count)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .lookWarningBox()
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 9).strokeBorder(Look.accentText, lineWidth: 2) }
            }
            .contentShape(Rectangle())
            .onTapGesture { select(.waitingList) }
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(.waitingList) }
    }

    private func ruleRow(_ row: RuleEditorSession.Row, selected: Bool) -> some View {
        RuleRow(row: row, selected: selected, focused: listFocused, choose: { select(.rule(row.id)) },
                duplicate: editor.isWaiting(row.id) ? nil : { editor.duplicate(row.id) }, delete: { confirmDelete = row.id })
            .contextMenu {
                Button("Duplicate") { editor.duplicate(row.id) }
                    .disabled(editor.isWaiting(row.id))
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = row.id }
            }
    }

    private func unreadableRow(_ rule: UnreadableRule, selected: Bool) -> some View {
        UnreadableRuleRow(rule: rule, selected: selected)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Look.selection : Color.clear))
            .contentShape(Rectangle())
            .onTapGesture { select(.unreadable(rule.id)) }
            .contextMenu {
                Button("Delete…", role: .destructive) { confirmDeleteUnreadable = rule.id }
            }
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(.unreadable(rule.id)) }
            .accessibilityAction(named: Text("Delete…")) { confirmDeleteUnreadable = rule.id }
    }
}

/// One rule: the symbol of its trigger, its name, the sentence, its signs and its switch.
private struct RuleRow: View {
    @EnvironmentObject var editor: RuleEditorModel
    let row: RuleEditorSession.Row
    let selected: Bool
    let focused: Bool
    let choose: () -> Void
    /// nil: a waiting rule cannot be copied.
    let duplicate: (() -> Void)?
    let delete: () -> Void

    var body: some View {
        let sentence = editor.sentence(row.draft)
        // Invisible and direction characters in a name from the file are shown, not obeyed (ADR-0034).
        let name = VisibleText.make(row.draft.displayName(isNew: row.state == .new)).text
        // A rule that is off is quieter, but never too faint to read: no opacity.
        let primary = selected ? Look.selectionText : row.draft.enabled ? Look.text : Look.quiet
        let secondary = selected ? Look.selectionText : Look.quiet
        return HStack(alignment: .top, spacing: 11) {
            Image(systemName: row.draft.trigger.map(TriggerCatalog.symbol(for:)) ?? "questionmark.circle")
                .font(.system(size: 15))
                .frame(width: 18)
                .foregroundStyle(selected ? Look.selectionText : row.draft.enabled ? Look.accentText : Look.quiet)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1)
                    signs
                }
                // One localized sentence from DexterityCore; its three values in medium weight (#41).
                Text(Self.styled(sentence))
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: choose)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: ([name] + signTexts).joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: sentence.text))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, choose)
            // On the rule itself, not on its switch.
            .accessibilityActions {
                if let duplicate { Button("Duplicate", action: duplicate) }
                Button("Delete…", action: delete)
            }
            Toggle(isOn: Binding(get: { row.draft.enabled }, set: { editor.setEnabled(row.id, $0) })) {
                Text(verbatim: name)
            }
            .labelsHidden()
            .toggleStyle(LookSwitchStyle(onSelection: selected))
            .help(row.draft.enabled ? Text("Turn this rule off") : Text("Turn this rule on"))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Look.selection : Color.clear))
        .lookOutline(radius: 9, line: .clear)
        // Inside the outline, so that Increase Contrast does not cover it.
        .overlay {
            if selected && focused { RoundedRectangle(cornerRadius: 7).strokeBorder(Look.selectionText, lineWidth: 1).padding(2) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
    }

    @ViewBuilder private var signs: some View {
        if let conflict = conflictText {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(selected ? Look.selectionText : Look.warningText)
                .help(conflict)
        }
        if editor.isWaiting(row.id) {
            WaitingBadge(onSelection: selected)
        }
        if row.state.hasUnsavedChanges {
            Image(systemName: "circle.fill")
                .font(.system(size: 6))
                .foregroundStyle(selected ? Look.selectionText : Look.dot)
                .help("Unsaved changes")
        }
    }

    private var signTexts: [String] {
        var texts: [String] = []
        if let conflict = conflictText { texts.append(conflict) }
        if editor.isWaiting(row.id) { texts.append(String(localized: "Waits for your approval")) }
        if row.state.hasUnsavedChanges { texts.append(String(localized: "Unsaved changes")) }
        if !row.draft.enabled { texts.append(String(localized: "Off", comment: "A rule in the list is switched off, or no rule for an edge of the trackpad is on.")) }
        return texts
    }

    /// "macOS also uses this gesture: Mission Control", or nil.
    private var conflictText: String? {
        let gestures = editor.systemGestureConflicts(row.draft)
        guard !gestures.isEmpty else { return nil }
        let names = Loc.list(gestures.map(\.title))
        return String(localized: "macOS also uses this gesture: \(names)", comment: "Tooltip of a warning sign in the rule list. The value lists macOS gesture names, e.g. “Mission Control”.")
    }

    /// The rule sentence with the trigger, the apps and the actions in medium weight.
    static func styled(_ sentence: RuleSentence) -> AttributedString {
        var result = AttributedString()
        for segment in sentence.segments {
            var part = AttributedString(segment.text)
            if segment.argument != nil { part.font = .system(size: 12, weight: .medium) }
            result += part
        }
        return result
    }
}

extension View {
    /// "Delete rule?" confirmation used by the list and the editor.
    func confirmDeleteRule(id: Binding<UUID?>) -> some View {
        modifier(ConfirmDeleteRule(id: id))
    }
}

private struct ConfirmDeleteRule: ViewModifier {
    @EnvironmentObject var editor: RuleEditorModel
    @Binding var id: UUID?

    func body(content: Content) -> some View {
        let name = id.map { editor.displayName($0) } ?? ""
        content.confirmationDialog(
            "Delete “\(name)”?",
            isPresented: Binding(get: { id != nil }, set: { if !$0 { id = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let id { editor.delete(id) }
                id = nil
            }
        } message: {
            if let id, editor.state(id) == .new {
                Text("This rule was never saved.")
            } else if let id, editor.state(id) == .deletedElsewhere {
                Text("It was already deleted from the rules file. This drops your unsaved changes.")
            } else {
                Text("A backup of the rules file is kept in the config folder.")
            }
        }
    }
}

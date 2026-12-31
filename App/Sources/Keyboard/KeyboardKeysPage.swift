import SwiftUI
import DexterityCore
import DexterityEngine

/// The page Keys of the section Keyboard (#149, ADR-0058, ADR-0064): a drawn keyboard; click a key, choose what it does.
/// The footer with Save stays in sight; above it everything scrolls, and in a low window the drawing gets smaller.
struct KeyboardKeysPage: View {
    /// What the chosen key's name and first choices need under the drawing.
    private static let roomForTheKey: CGFloat = 215
    /// Points per unit of the board: the drawing is no smaller than this for want of height, so that the legends stay readable,
    /// and no larger.
    private static let units: ClosedRange<CGFloat> = 30...46
    /// In a page lower than this the changed keys are one row that scrolls sideways: however many, they push nothing down.
    private static let lowPage: CGFloat = 500

    @EnvironmentObject var model: KeyboardWindowModel
    @EnvironmentObject var app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            banners
                            drawing(height: geometry.size.height)
                            changedKeys(oneRow: geometry.size.height < Self.lowPage)
                            selected {
                                // Once the choice has its editor. No anchor: what is in sight already does not move.
                                DispatchQueue.main.async { scroller.scrollTo(KeyPanel.editorPlace) }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 14)
                    }
                }
            }
            footer
        }
        .foregroundStyle(Look.text)
        .scaledSheet(isPresented: $model.showingRemaps) {
            KeyRemapSheet(model: app.keyRemaps)
        }
        .confirmationDialog(
            confirmationTitle,
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 && model.confirmation != nil { model.cancelConfirmation() } }),
            titleVisibility: .visible,
            presenting: model.confirmation
        ) { asked in
            if case .discardDraft(_, _, nil, _) = asked {
                Button(String(localized: "Discard", comment: "Keyboard section: button that drops actions that were not saved."), role: .destructive) {
                    model.confirm(asked)
                }
            } else {
                Button(String(localized: "Remove Action", comment: "Keyboard section: button that confirms removing what a key runs."), role: .destructive) {
                    model.confirm(asked)
                }
            }
        } message: { _ in
            if let rule = ruleToBeRemoved {
                Text(verbatim: VisibleText.make(rule.name).text + "\n" + keyRoleText(.role(.action(rule))))
            }
        }
    }

    private var ruleToBeRemoved: Rule? {
        switch model.confirmation {
        case .removeRule(_, _, let rule, _)?: return rule
        case .discardDraft(_, _, let rule, _)?: return rule
        case nil: return nil
        }
    }

    private var confirmationTitle: Text {
        if case .discardDraft(_, _, .some, _)? = model.confirmation {
            return Text("Remove what this key runs now, and the action you have not saved?",
                        comment: "Keyboard section: title of the one question before a key's saved action and its unsaved changes are removed.")
        }
        if case .discardDraft? = model.confirmation {
            return Text("Discard the action you have not saved?", comment: "Keyboard section: title of the question before unsaved actions are dropped.")
        }
        return Text("Remove what this key runs now?", comment: "Keyboard section: title of the question before a key's action is removed.")
    }

    /// The first problem with the coloured sign, the others quiet.
    @ViewBuilder private var banners: some View {
        let problems = model.problems
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(problems.enumerated()), id: \.offset) { index, text in
                    if index == 0 {
                        KeyboardNoteRow(text: text)
                    } else {
                        QuietLine(text: text)
                    }
                }
                if !model.moduleRunning && !app.status.accessibilityGranted {
                    Button(String(localized: "Allow Access…", comment: "Button: asks macOS for the permission Dexterity needs, and shows how to give it.")) {
                        app.access.allow { openWindow(id: AccessWindow.id) }
                    }
                    .buttonStyle(LookButtonStyle())
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lookWarningBox()
        }
    }

    private func drawing(height: CGFloat) -> some View {
        let rows = model.board.height
        let room = min(max(height - Self.roomForTheKey, rows * Self.units.lowerBound), rows * Self.units.upperBound)
        return KeyboardBoardView(model: model, maxHeight: room)
            .padding(12)
            .frame(maxWidth: .infinity)
            .lookCard()
    }

    /// `reveal`: brings what a choice opened under it into sight.
    @ViewBuilder private func selected(reveal: @escaping () -> Void) -> some View {
        if let usage = model.selection {
            KeyPanel(model: model, usage: usage, reveal: reveal)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lookCard()
        } else {
            Text("Click a key to choose what it does.", comment: "Keyboard section: shown while no key is selected.")
                .foregroundStyle(Look.quiet)
                .frame(maxWidth: .infinity, minHeight: 80)
                .lookCard()
        }
    }

    @ViewBuilder private func changedKeys(oneRow: Bool) -> some View {
        let listed = model.listedKeys
        if !listed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Changed keys", comment: "Keyboard section: heading of the list of keys that are not as usual.")
                    .font(.system(size: 13, weight: .semibold))
                if oneRow {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) { chips(listed) }
                            .padding(.vertical, 1)
                    }
                } else {
                    ChipsLayout(spacing: 6) { chips(listed) }
                }
            }
        }
    }

    private func chips(_ listed: [UInt32]) -> some View {
        ForEach(listed, id: \.self) { usage in
            let chosen = model.selection == usage
            Button {
                model.selection = usage
            } label: {
                Text(verbatim: chipText(usage))
                    .font(.system(size: 12))
                    .foregroundStyle(chosen ? Look.selectionText : Look.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .lookCard(fill: chosen ? Look.selection : Look.card, line: chosen ? Look.selection : Look.strongLine,
                              radius: 10)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    private func chipText(_ usage: UInt32) -> String {
        var parts = [KeyNames.name(of: usage)]
        if !model.reading(usage).isAsUsual { parts.append(model.roleText(usage)) }
        if model.isUnsaved(usage) {
            parts.append(String(localized: "Not saved", comment: "Keyboard section: a key has actions that were not saved."))
        }
        return parts.joined(separator: " · ")
    }

    /// Save for the actions of the selected key. In the footer, not under the actions: there it was below the edge of the window,
    /// and nothing showed that the actions were not saved yet.
    @ViewBuilder private var saving: some View {
        if let text = model.savingNote {
            Text(verbatim: text)
                .foregroundStyle(Look.quiet)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .help(Text(verbatim: text))
        }
        if model.offersDiscard {
            Button(String(localized: "Discard", comment: "Keyboard section: button that drops actions that were not saved.")) {
                model.discardDraft()
            }
            .buttonStyle(LookButtonStyle())
        }
        Button("Save") { model.saveAction() }
            .buttonStyle(LookButtonStyle(kind: .prominent))
            .disabled(!model.canSaveAction)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Look.line).frame(height: 1)
            HStack {
                Button(String(localized: "One Keyboard Only…", comment: "Keyboard section: opens the key remaps, where a key can be changed on one keyboard only.")) {
                    model.showingRemaps = true
                }
                .buttonStyle(LookButtonStyle())
                .help(Text("Make one key act as another on one keyboard only.", comment: "Tooltip of the One Keyboard Only button."))
                Spacer()
                if model.actionDraft != nil {
                    saving
                } else {
                    Text("Changes are saved at once; an action is saved with Save.", comment: "Keyboard section: note at the bottom. “Save” is the name of the button.")
                        .foregroundStyle(Look.quiet)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(12)
        }
        .background(Look.card)
    }
}

/// A warning in the window (`WarningLabel`), wrapped and as wide as its place.
private struct KeyboardNoteRow: View {
    let text: String

    var body: some View {
        WarningLabel(text)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A line that is not a warning.
private struct QuietLine: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.callout)
            .foregroundStyle(Look.quiet)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

private extension KeyNote {
    var text: String {
        switch self {
        case .capsDoesNothing:
            return String(localized: "Dexterity runs nothing on Caps Lock now.", comment: "Keyboard section: warning when Caps Lock is changed but nothing runs on it.")
        case .typingKey:
            return String(localized: "You type with this key: it no longer does what it did before.", comment: "Keyboard section: warning for a letter, a digit, Space, Return, Delete or Escape that is given something else to do.")
        case .typingKeyChosen:
            return String(localized: "You type with this key: with this choice it stops doing what it does now.", comment: "Keyboard section: note while something else is being chosen for a letter, a digit, Space, Return, Delete or Escape.")
        case .oneLayout:
            return String(localized: "Only one language is switched on. Add another in System Settings → Keyboard → Text Input.", comment: "Keyboard section: note for a key that switches the language when there is nothing to switch to. Use the macOS names of System Settings.")
        case .losesOwnFunction:
            return String(localized: "Pressed on its own, the key no longer does what it did before.", comment: "Keyboard section: note for a key that switches the language or runs an action.")
        case .functionKeys:
            return String(localized: "macOS uses this key for brightness, volume and so on: what you choose here works while Fn is held.", comment: "Keyboard section: note for F1 to F12.")
        case .passwordFields:
            return String(localized: "Does not switch or run anything in password fields.", comment: "Keyboard section: note for a key that switches the language or runs an action.")
        case .capsIdle:
            return String(localized: "Does nothing in password fields and while Dexterity is paused.", comment: "Keyboard section: note for Caps Lock that switches the language or runs an action.")
        case .linksMayRun:
            return String(localized: "Links from other apps may run this rule.", comment: "Said of a rule that dexterity:// links may run: in the list of waiting rules, in the rule's editor (there also the name of a switch) and for a key in the section Keyboard.")
        case .unreachableRules(let count):
            return String(localized: "\(count) rules use this key with others. They cannot be reached while it works as another key.",
                          comment: "Keyboard section: note when a key works as another key and rules with shortcuts or sequences use it. The value is a number. Plural.")
        }
    }
}

/// The shape and the size of the drawing, beside the title of the section.
struct KeyboardShapeControls: View {
    @ObservedObject var model: KeyboardWindowModel

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                chip(.ansi, String(localized: "American", comment: "Keyboard section: the shape of a keyboard made for the US (ANSI), with a wide Return key."))
                chip(.iso, String(localized: "European", comment: "Keyboard section: the shape of a European (ISO) keyboard, with a tall Return key."))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Shape of the keyboard", comment: "Keyboard section: picker of the shape of the drawn keyboard."))
            Toggle(isOn: $model.fullSize) {
                Text("Full-size keyboard", comment: "Keyboard section: a checkbox; on, the drawing has the number pad and the navigation keys.")
            }
            .toggleStyle(.checkbox)
            .padding(.leading, 6)
        }
        .font(.system(size: 13))
        .foregroundStyle(Look.text)
    }

    private func chip(_ form: KeyboardForm, _ title: String) -> some View {
        LookChip(title: title, selected: model.form == form) { model.form = form }
    }
}

/// What the selected key does, and the four choices.
private struct KeyPanel: View {
    /// Where the key picker or the actions of a choice are: at most one of them is there.
    static let editorPlace = "editor of the choice"

    @ObservedObject var model: KeyboardWindowModel
    let usage: UInt32
    /// Called after a click on a choice: in a low window its editor opens below the edge.
    let reveal: () -> Void
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var editor: RuleEditorModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: KeyNames.name(of: usage))
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            // The one warning first; a Caps Lock that does nothing is said before anything else.
            if let warned = model.warnedNote {
                KeyboardNoteRow(text: warned.text)
                    .font(.callout)
            }
            let reading = model.reading(usage)
            switch reading {
            case .elsewhere(let why, _, _):
                Text(verbatim: why.message)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(buttonTitle(why.place)) { open(reading, why) }
                        .buttonStyle(LookButtonStyle())
                    if model.doesNothing(usage) {
                        Button(String(localized: "Put Caps Lock Back to Usual", comment: "Keyboard section: button for a Caps Lock that does nothing; its rule stays.")) {
                            model.releaseCapsLock()
                        }
                        .buttonStyle(LookButtonStyle())
                    }
                }
                // A draft made before the key was set up elsewhere stays in sight.
                if model.actionDraft != nil { actionEditor }
            case .role:
                choices
            }
            ForEach(model.notes.filter { $0 != model.warnedNote }, id: \.self) { note in
                QuietLine(text: note.text)
            }
        }
    }

    @ViewBuilder private var choices: some View {
        row(.asUsual, String(localized: "As usual", comment: "Keyboard section: a key that does what it always does."), nil)
        row(.language, String(localized: "Switches the language", comment: "Keyboard section: the key selects the next keyboard layout."),
            KeyNames.modifier(of: usage) == nil
                ? String(localized: "In turn, as the globe key does", comment: "Keyboard section: what “Switches the language” means: the next language each time, like the Globe key of a Mac keyboard.")
                : String(localized: "In turn, when pressed on its own. Shortcuts with it keep working", comment: "Keyboard section: what “Switches the language” means for Command, Option, Control or Shift."))
        row(.otherKey, String(localized: "Works as another key", comment: "Keyboard section: a choice for a key."), nil)
        if model.choice == .otherKey {
            RemapKeyPicker(label: String(localized: "Works as another key", comment: "Keyboard section: a choice for a key."),
                           selection: model.target, excluding: usage) { model.choose(target: $0) }
                .fixedSize()
                .padding(.leading, 26)
                .id(Self.editorPlace)
        }
        row(.action, String(localized: "Runs an action", comment: "Keyboard section: a choice for a key."), nil)
        if model.choice == .action { actionEditor }
    }

    @ViewBuilder private var actionEditor: some View {
        if let id = model.actionDraft, editor.draft(id) != nil {
            VStack(alignment: .leading, spacing: 8) {
                if model.draftIsStale {
                    QuietLine(text: String(localized: "This key was changed elsewhere. Your action is kept here and is not saved over that change.",
                                           comment: "Keyboard section: shown above unsaved actions of a key that was changed in another place."))
                    Button(String(localized: "Start Again from What Is There Now", comment: "Keyboard section: button that drops unsaved actions of a key changed elsewhere.")) {
                        model.discardDraft()
                    }
                    .buttonStyle(LookButtonStyle())
                }
                // Save and Discard are in the footer, where they are always in sight.
                ActionListEditor(ruleID: id, draft: editor.binding(id))
            }
            .padding(.leading, 26)
            .id(Self.editorPlace)
        }
    }

    private func row(_ choice: KeyboardWindowModel.Choice, _ title: String, _ detail: String?) -> some View {
        let on = model.choice == choice
        // A role the plan would refuse is not offered, and the reason stands under it.
        let refused = on ? nil : model.refusal(choice)
        return Button {
            model.choose(choice)
            reveal()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(on ? Look.accentText : Look.quiet)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                    if let detail = refused ?? detail {
                        Text(verbatim: detail)
                            .font(.callout)
                            .foregroundStyle(Look.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(refused != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func buttonTitle(_ place: KeyElsewhere.Place) -> String {
        switch place {
        case .rules, .unreadable: return String(localized: "Show in Rules", comment: "Keyboard section: button that goes to the section Rules, at the rule of a key.")
        case .waiting: return String(localized: "Review in Rules", comment: "Keyboard section: button that opens the list of rules that wait for approval.")
        case .keyRemaps: return String(localized: "Open Key Remaps", comment: "Keyboard section: button that opens the list of key remaps.")
        case .settings: return String(localized: "Show Setting", comment: "Keyboard section: button that goes to the page with the setting that uses the key.")
        }
    }

    private func open(_ reading: KeyReading, _ why: KeyElsewhere) {
        switch why.place {
        case .rules, .waiting, .unreadable:
            model.showInRules(reading)
            openWindow(id: MainWindow.id)
        case .keyRemaps:
            model.showingRemaps = true
        case .settings:
            model.showSetting(why)
        }
    }
}

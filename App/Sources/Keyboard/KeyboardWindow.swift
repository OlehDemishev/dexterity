import SwiftUI
import DexterityCore
import DexterityEngine

/// "Keyboard" (#149, ADR-0058): a drawn keyboard; click a key, choose what it does. Everything is written at once.
struct KeyboardWindow: View {
    static let id = "keyboard"

    @EnvironmentObject var model: KeyboardWindowModel
    @EnvironmentObject var app: AppModel
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject var editor: RuleEditorModel
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                banners
                header
                KeyboardBoardView(model: model)
                changedKeys
                Divider()
                if let usage = model.selection {
                    KeyPanel(model: model, usage: usage)
                } else {
                    Text("Click a key to choose what it does.", comment: "Keyboard window: shown while no key is selected.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .frame(minWidth: 640, minHeight: 560)
        // Opening and closing are read from the NSWindow (#31).
        .background(WindowFinder { model.attachWindow($0) })
        // A forgotten recording must not take another app's key.
        .onChange(of: controlActiveState) {
            editor.windowActivityChanged(active: controlActiveState != .inactive)
            if controlActiveState != .inactive { model.refresh() }
        }
        .sheet(isPresented: $model.showingRemaps) {
            KeyRemapSheet(model: app.keyRemaps)
        }
        .confirmationDialog(
            confirmationTitle,
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 && model.confirmation != nil { model.cancelConfirmation() } }),
            titleVisibility: .visible,
            presenting: model.confirmation
        ) { asked in
            if case .discardDraft(_, _, nil, _) = asked {
                Button(String(localized: "Discard", comment: "Keyboard window: button that drops actions that were not saved."), role: .destructive) {
                    model.confirm(asked)
                }
            } else {
                Button(String(localized: "Remove Action", comment: "Keyboard window: button that confirms removing what a key runs."), role: .destructive) {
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
                        comment: "Keyboard window: title of the one question before a key's saved action and its unsaved changes are removed.")
        }
        if case .discardDraft? = model.confirmation {
            return Text("Discard the action you have not saved?", comment: "Keyboard window: title of the question before unsaved actions are dropped.")
        }
        return Text("Remove what this key runs now?", comment: "Keyboard window: title of the question before a key's action is removed.")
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
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Spacer()
            Picker(selection: $model.form) {
                Text("American", comment: "Keyboard window: the shape of a keyboard made for the US (ANSI), with a wide Return key.").tag(KeyboardForm.ansi)
                Text("European", comment: "Keyboard window: the shape of a European (ISO) keyboard, with a tall Return key.").tag(KeyboardForm.iso)
            } label: {
                Text("Shape of the keyboard", comment: "Keyboard window: picker of the shape of the drawn keyboard.")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Toggle(isOn: $model.fullSize) {
                Text("Full-size keyboard", comment: "Keyboard window: a checkbox; on, the drawing has the number pad and the navigation keys.")
            }
            .toggleStyle(.checkbox)
        }
    }

    @ViewBuilder private var changedKeys: some View {
        let listed = model.listedKeys
        if !listed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Changed keys", comment: "Keyboard window: heading of the list of keys that are not as usual.")
                    .font(.headline)
                ChipsLayout(spacing: 6) {
                    ForEach(listed, id: \.self) { usage in
                        Button {
                            model.selection = usage
                        } label: {
                            Text(verbatim: chipText(usage))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(model.selection == usage ? Color.accentColor : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.selection == usage ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func chipText(_ usage: UInt32) -> String {
        var parts = [KeyNames.name(of: usage)]
        if !model.reading(usage).isAsUsual { parts.append(model.roleText(usage)) }
        if model.isUnsaved(usage) {
            parts.append(String(localized: "Not saved", comment: "Keyboard window: a key has actions that were not saved."))
        }
        return parts.joined(separator: " · ")
    }

    /// Save for the actions of the selected key. In the footer, not under the actions: there it was below the edge of the window,
    /// and nothing showed that the actions were not saved yet.
    @ViewBuilder private var saving: some View {
        if let text = model.savingNote {
            Text(verbatim: text)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .help(Text(verbatim: text))
        }
        if model.offersDiscard {
            Button(String(localized: "Discard", comment: "Keyboard window: button that drops actions that were not saved.")) {
                model.discardDraft()
            }
        }
        Button("Save") { model.saveAction() }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canSaveAction)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Button(String(localized: "One Keyboard Only…", comment: "Keyboard window: opens the key remaps, where a key can be changed on one keyboard only.")) {
                    model.showingRemaps = true
                }
                .help(Text("Make one key act as another on one keyboard only.", comment: "Tooltip of the One Keyboard Only button."))
                Spacer()
                if model.actionDraft != nil {
                    saving
                } else {
                    Text("Changes are saved at once; an action is saved with Save.", comment: "Keyboard window: note at the bottom. “Save” is the name of the button.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .background(.bar)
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
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

private extension KeyNote {
    var text: String {
        switch self {
        case .capsDoesNothing:
            return String(localized: "Dexterity runs nothing on Caps Lock now.", comment: "Keyboard window: warning when Caps Lock is changed but nothing runs on it.")
        case .typingKey:
            return String(localized: "You type with this key: it no longer does what it did before.", comment: "Keyboard window: warning for a letter, a digit, Space, Return, Delete or Escape that is given something else to do.")
        case .typingKeyChosen:
            return String(localized: "You type with this key: with this choice it stops doing what it does now.", comment: "Keyboard window: note while something else is being chosen for a letter, a digit, Space, Return, Delete or Escape.")
        case .oneLayout:
            return String(localized: "Only one language is switched on. Add another in System Settings → Keyboard → Text Input.", comment: "Keyboard window: note for a key that switches the language when there is nothing to switch to. Use the macOS names of System Settings.")
        case .losesOwnFunction:
            return String(localized: "Pressed on its own, the key no longer does what it did before.", comment: "Keyboard window: note for a key that switches the language or runs an action.")
        case .functionKeys:
            return String(localized: "macOS uses this key for brightness, volume and so on: what you choose here works while Fn is held.", comment: "Keyboard window: note for F1 to F12.")
        case .passwordFields:
            return String(localized: "Does not switch or run anything in password fields.", comment: "Keyboard window: note for a key that switches the language or runs an action.")
        case .capsIdle:
            return String(localized: "Does nothing in password fields and while Dexterity is paused.", comment: "Keyboard window: note for Caps Lock that switches the language or runs an action.")
        case .unreachableRules(let count):
            return String(localized: "\(count) rules use this key with others. They cannot be reached while it works as another key.",
                          comment: "Keyboard window: note when a key works as another key and rules with shortcuts or sequences use it. The value is a number. Plural.")
        }
    }
}

/// What the selected key does, and the four choices.
private struct KeyPanel: View {
    @ObservedObject var model: KeyboardWindowModel
    let usage: UInt32
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var editor: RuleEditorModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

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
                    Button(buttonTitle(why.place)) { open(reading, why.place) }
                    if model.doesNothing(usage) {
                        Button(String(localized: "Put Caps Lock Back to Usual", comment: "Keyboard window: button for a Caps Lock that does nothing; its rule stays.")) {
                            model.releaseCapsLock()
                        }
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
        row(.asUsual, String(localized: "As usual", comment: "Keyboard window: a key that does what it always does."), nil)
        row(.language, String(localized: "Switches the language", comment: "Keyboard window: the key selects the next keyboard layout."),
            KeyNames.modifier(of: usage) == nil
                ? String(localized: "In turn, as the globe key does", comment: "Keyboard window: what “Switches the language” means: the next language each time, like the Globe key of a Mac keyboard.")
                : String(localized: "In turn, when pressed on its own. Shortcuts with it keep working", comment: "Keyboard window: what “Switches the language” means for Command, Option, Control or Shift."))
        row(.otherKey, String(localized: "Works as another key", comment: "Keyboard window: a choice for a key."), nil)
        if model.choice == .otherKey {
            RemapKeyPicker(label: String(localized: "Works as another key", comment: "Keyboard window: a choice for a key."),
                           selection: model.target, excluding: usage) { model.choose(target: $0) }
                .fixedSize()
                .padding(.leading, 26)
        }
        row(.action, String(localized: "Runs an action", comment: "Keyboard window: a choice for a key."), nil)
        if model.choice == .action { actionEditor }
    }

    @ViewBuilder private var actionEditor: some View {
        if let id = model.actionDraft, editor.draft(id) != nil {
            VStack(alignment: .leading, spacing: 8) {
                if model.draftIsStale {
                    QuietLine(text: String(localized: "This key was changed elsewhere. Your action is kept here and is not saved over that change.",
                                           comment: "Keyboard window: shown above unsaved actions of a key that was changed in another place."))
                    Button(String(localized: "Start Again from What Is There Now", comment: "Keyboard window: button that drops unsaved actions of a key changed elsewhere.")) {
                        model.discardDraft()
                    }
                }
                // Save and Discard are in the footer, where they are always in sight.
                ActionListEditor(ruleID: id, draft: editor.binding(id))
            }
            .padding(.leading, 26)
        }
    }

    private func row(_ choice: KeyboardWindowModel.Choice, _ title: String, _ detail: String?) -> some View {
        let on = model.choice == choice
        // A role the plan would refuse is not offered, and the reason stands under it.
        let refused = on ? nil : model.refusal(choice)
        return Button {
            model.choose(choice)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                    if let detail = refused ?? detail {
                        Text(verbatim: detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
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
        case .rules, .unreadable: return String(localized: "Show in Rules", comment: "Keyboard window: button that opens the Rules window at the rule of a key.")
        case .waiting: return String(localized: "Review in Rules", comment: "Keyboard window: button that opens the list of rules that wait for approval.")
        case .keyRemaps: return String(localized: "Open Key Remaps", comment: "Keyboard window: button that opens the list of key remaps.")
        case .settings: return String(localized: "Open Settings", comment: "Keyboard window: button that opens the keyboard settings of the app.")
        }
    }

    private func open(_ reading: KeyReading, _ place: KeyElsewhere.Place) {
        switch place {
        case .rules, .waiting, .unreadable:
            model.showInRules(reading)
            openWindow(id: MainWindow.id)
        case .keyRemaps:
            model.showingRemaps = true
        case .settings:
            model.showKeyboardSettings()
            openSettings()
        }
    }
}

/// Chips one after another, wrapped to the width.
struct ChipsLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arranged = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in arranged.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            // Wider than a line: it gets the line, and the height it needs there.
            if size.width > width {
                size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = min(size.width, width)
            }
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (CGSize(width: widest, height: y + line), frames)
    }
}

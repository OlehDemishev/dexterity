import SwiftUI
import DexterityCore
import DexterityEngine

/// "Keyboard" (#149, ADR-0058): a drawn keyboard; click a key, choose what it does. Everything is written at once.
struct KeyboardWindow: View {
    static let id = "keyboard"

    @EnvironmentObject var model: KeyboardWindowModel
    @EnvironmentObject var app: AppModel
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
            Text("Remove what this key runs now?", comment: "Keyboard window: title of the question before a key's action is removed."),
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 && model.confirmation != nil { model.cancelConfirmation() } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Remove Action", comment: "Keyboard window: button that confirms removing what a key runs."), role: .destructive) {
                model.confirm()
            }
        } message: {
            Text(verbatim: model.confirmation.map { keyRoleText(.role(.action($0.rule))) } ?? "")
        }
    }

    @ViewBuilder private var banners: some View {
        if !model.moduleRunning {
            VStack(alignment: .leading, spacing: 6) {
                KeyboardNoteRow(text: String(localized: "Changes are saved but do not work yet: the keyboard module is switched off, or Accessibility is not allowed.",
                                             comment: "Keyboard window: warning while the keyboard module does not run."))
                if !app.status.accessibilityGranted {
                    Button("Grant Accessibility…") { Permissions.requestAccessibility() }
                }
            }
        }
        if let problem = app.status.keyRemapProblem {
            KeyboardNoteRow(text: problem)
        }
        if let reason = app.status.approvalStoreProblem {
            KeyboardNoteRow(text: reason)
        }
        if let error = model.error {
            KeyboardNoteRow(text: error)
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
        let changed = model.changedKeys
        if !changed.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Changed keys", comment: "Keyboard window: heading of the list of keys that are not as usual.")
                    .font(.headline)
                ChipsLayout(spacing: 6) {
                    ForEach(changed, id: \.usage) { item in
                        Button {
                            model.selection = item.usage
                        } label: {
                            Text(verbatim: KeyNames.name(of: item.usage) + " · " + keyRoleText(item.reading))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(model.selection == item.usage ? Color.accentColor : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(model.selection == item.usage ? .isSelected : [])
                    }
                }
            }
        }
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
                Text("Changes are saved at once.", comment: "Keyboard window: note at the bottom.")
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .background(.bar)
    }
}

/// A warning: the sign in colour, the words in the text colour. To be replaced by `WarningSign` (PR 148).
struct KeyboardNoteRow: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

private extension KeyNote {
    var text: String {
        switch self {
        case .losesOwnFunction:
            return String(localized: "Pressed on its own, the key no longer does what it did before.", comment: "Keyboard window: note for a key that switches the language or runs an action.")
        case .functionKeys:
            return String(localized: "macOS uses this key for brightness, volume and so on: what you choose here works while Fn is held.", comment: "Keyboard window: note for F1 to F12.")
        case .oneLayout:
            return String(localized: "Only one language is switched on. Add another in System Settings → Keyboard → Text Input.", comment: "Keyboard window: note for a key that switches the language when there is nothing to switch to. Use the macOS names of System Settings.")
        case .passwordFields:
            return String(localized: "In password fields the key types as usual.", comment: "Keyboard window: note for a key that switches the language or runs an action.")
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
            let reading = model.reading(usage)
            switch reading {
            case .elsewhere(let why, _, _):
                Text(verbatim: why.message)
                    .fixedSize(horizontal: false, vertical: true)
                Button(buttonTitle(why.place)) { open(reading, why.place) }
            case .role:
                choices
            }
            ForEach(model.notes, id: \.self) { note in
                KeyboardNoteRow(text: note.text)
                    .font(.callout)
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
        if model.choice == .action, let id = model.actionDraft, editor.draft(id) != nil {
            VStack(alignment: .leading, spacing: 8) {
                ActionListEditor(ruleID: id, draft: editor.binding(id))
                if let problem = model.actionProblem {
                    Text(verbatim: problem).font(.callout).foregroundStyle(.secondary)
                }
                if model.needsSaveButton && model.hasUnsavedAction {
                    Button("Save") { model.saveAction() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canSaveAction)
                }
            }
            .padding(.leading, 26)
        }
    }

    private func row(_ choice: KeyboardWindowModel.Choice, _ title: String, _ detail: String?) -> some View {
        let on = model.choice == choice
        return Button {
            model.choose(choice)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                    if let detail {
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
            openWindow(id: RulesWindow.id)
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
            size.width = min(size.width, width)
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

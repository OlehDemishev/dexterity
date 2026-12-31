import SwiftUI
import DexterityCore

/// The Key Remaps sheet of the Rules window (#103): one key becomes another, on every keyboard, the built-in one or one
/// external keyboard. Every change is saved and applied at once.
struct KeyRemapSheet: View {
    @ObservedObject var model: KeyRemapModel
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Key Remaps", comment: "Title of the sheet in the Rules window where the user makes one key act as another.")
                .font(.title2.weight(.semibold))
            Text("A remap makes one key act as another, in every app and also in password fields. Caps Lock can become Escape, or ⌘ and ⌥ can trade places on a PC keyboard.",
                 comment: "Key Remaps sheet: what a remap is. ⌘ and ⌥ are the Command and Option keys.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline) {
                Text("A key that switches the language or runs an action is set up on the Keys page.",
                     comment: "Key Remaps sheet: a line that leads back to the page Keys of the Keyboard section. “Keys” is the name of that page.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(String(localized: "Open Keyboard", comment: "Button in the Key Remaps sheet: goes back to the page Keys of the Keyboard section.")) {
                    // The sheet is opened from the page Keys: closing it goes back there.
                    dismiss()
                }
            }

            if !model.moduleRunning {
                Notice(text: String(localized: "The keyboard module is not running (it is switched off, or “\(AccessibilityPane.current.name)” is not allowed yet), so remaps are not applied.",
                                    comment: "Key Remaps sheet: shown while the keyboard module does not run, so the remaps in the list are saved but not on. The value is the name of the pane in System Settings → Privacy & Security."),
                       systemImage: "exclamationmark.triangle.fill", tint: .orange)
            }
            if let problem = app.status.keyRemapProblem {
                Notice(text: problem, systemImage: "exclamationmark.triangle.fill", tint: .orange)
            }
            if let problem = model.listProblem {
                Notice(text: problem.message, systemImage: "exclamationmark.octagon.fill", tint: .red)
            }
            if let text = model.notice {
                Notice(text: text, systemImage: "exclamationmark.octagon.fill", tint: .red)
            }

            if model.remaps.isEmpty {
                Text("No remaps yet.", comment: "Key Remaps sheet: shown when there is no remap.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.remaps) { remap in
                            RemapRow(model: model, remap: remap, problem: model.problems[remap.id])
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(minHeight: 120, maxHeight: 320)
            }

            if model.unreadable > 0 {
                Text("Some remaps in the keyboard settings cannot be read. They are kept as they are and not used.",
                     comment: "Key Remaps sheet: shown when the settings hold entries this version cannot read.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button { model.add() } label: {
                    Label(String(localized: "Add Remap", comment: "Button in the Key Remaps sheet: adds a remap to the list."), systemImage: "plus")
                }
                .disabled(model.limitReached)
                Menu {
                    ForEach(KeyRemapCatalog.ReadyMade.allCases, id: \.self) { choice in
                        Button(choice.title) { model.add(choice) }
                    }
                } label: {
                    Text("Add Ready-Made Remap", comment: "Menu in the Key Remaps sheet: ready-made remaps such as Caps Lock becoming Escape, each made for every keyboard.")
                }
                .fixedSize()
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            Text("Keyboards are told apart by their kind and their vendor and product numbers. Two keyboards with the same numbers cannot be told apart.",
                 comment: "Key Remaps sheet: footnote under the list. Nothing else of a keyboard (name, serial number) is read or kept.")
                .font(Look.noteFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 660)
        .onAppear { model.open() }
    }
}

private struct Notice: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            WarningSign(symbol: systemImage, tint: tint)
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct RemapRow: View {
    @ObservedObject var model: KeyRemapModel
    let remap: KeyRemap
    let problem: KeyRemapProblem?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Toggle("Enabled", isOn: Binding(get: { remap.enabled }, set: { value in
                    var changed = remap
                    changed.enabled = value
                    model.update(changed)
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

                RemapKeyPicker(label: String(localized: "Pressed key", comment: "Key Remaps sheet: the picker of the key that is pressed (the one that is changed)."),
                               selection: remap.fromUsage) { usage in
                    var changed = remap
                    changed.fromUsage = usage
                    model.update(changed)
                }
                .frame(minWidth: 110)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                RemapKeyPicker(label: String(localized: "Becomes", comment: "Key Remaps sheet: the picker of the key the pressed key becomes."),
                               selection: remap.toUsage) { usage in
                    var changed = remap
                    changed.toUsage = usage
                    model.update(changed)
                }
                .frame(minWidth: 110)

                Picker(String(localized: "Keyboard", comment: "Key Remaps sheet: the picker of which keyboards a remap is for."),
                       selection: Binding(get: { remap.keyboards }, set: { target in
                           var changed = remap
                           changed.keyboards = target
                           model.update(changed)
                       })) {
                    ForEach(model.choices(including: remap.keyboards), id: \.target) { choice in
                        Text(verbatim: choice.title).tag(choice.target)
                    }
                }
                .labelsHidden()
                .frame(minWidth: 170)

                Button(role: .destructive) { model.delete(remap.id) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete")
                .accessibilityLabel("Delete")
            }
            if let problem {
                WarningLabel.failure(problem.message)
                    .font(Look.noteFont)
            }
        }
        .opacity(remap.enabled ? 1 : 0.6)
    }
}

/// The picker of a key, shared by the Key Remaps sheet and the Keyboard section: every key by name, in groups.
struct RemapKeyPicker: View {
    let label: String
    /// nil: nothing chosen yet.
    let selection: UInt32?
    /// A key that is not offered: a key cannot become itself.
    var excluding: UInt32?
    let set: (UInt32) -> Void

    var body: some View {
        Picker(label, selection: Binding(get: { selection }, set: { if let usage = $0 { set(usage) } })) {
            if selection == nil {
                Text("Choose a key", comment: "A picker of keys before one is chosen.").tag(UInt32?.none)
            }
            ForEach(Array(KeyRemapCatalog.groups(including: selection, excluding: excluding).enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                ForEach(group, id: \.self) { usage in
                    Text(verbatim: KeyRemapCatalog.name(of: usage)).tag(UInt32?.some(usage))
                }
            }
        }
        .labelsHidden()
        .accessibilityLabel(label)
    }
}

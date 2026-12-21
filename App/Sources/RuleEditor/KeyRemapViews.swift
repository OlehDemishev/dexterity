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

            if !model.moduleRunning {
                Notice(text: String(localized: "The keyboard module is not running (it is switched off, or Accessibility is not allowed yet), so remaps are not applied.",
                                    comment: "Key Remaps sheet: shown while the keyboard module does not run, so the remaps in the list are saved but not on."),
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
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 600)
        .onAppear { model.open() }
    }
}

private struct Notice: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage).foregroundStyle(tint).accessibilityHidden(true)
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

                keyPicker(String(localized: "Pressed key", comment: "Key Remaps sheet: the picker of the key that is pressed (the one that is changed)."),
                          selection: remap.fromUsage) { usage in
                    var changed = remap
                    changed.fromUsage = usage
                    model.update(changed)
                }
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                keyPicker(String(localized: "Becomes", comment: "Key Remaps sheet: the picker of the key the pressed key becomes."),
                          selection: remap.toUsage) { usage in
                    var changed = remap
                    changed.toUsage = usage
                    model.update(changed)
                }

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
                Text(verbatim: problem.message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .opacity(remap.enabled ? 1 : 0.6)
    }

    private func keyPicker(_ label: String, selection: UInt32, set: @escaping (UInt32) -> Void) -> some View {
        Picker(label, selection: Binding(get: { selection }, set: set)) {
            ForEach(model.keys(including: selection), id: \.self) { usage in
                Text(verbatim: KeyRemapCatalog.name(of: usage)).tag(usage)
            }
        }
        .labelsHidden()
        .frame(minWidth: 110)
        .accessibilityLabel(label)
    }
}

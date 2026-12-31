import SwiftUI
import DexterityCore

struct ClipboardHistoryView: View {
    @ObservedObject var model: ClipboardHistoryModel
    var close: () -> Void
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { model.isOn }, set: model.set(on:))) {
                Text("Keep a clipboard history", comment: "Clipboard History window: the switch.")
            }
            if model.isOn {
                TextField(text: $query) { Text("Search", comment: "Placeholder of a search field.") }
                    .textFieldStyle(.roundedBorder)
                List(model.history.found(query)) { entry in
                    HStack {
                        Button {
                            model.copy(entry)
                            close()
                        } label: {
                            Text(verbatim: VisibleText.make(String(entry.text.prefix(300))).text)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button { model.remove(entry) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Remove", comment: "Button: take one entry out of a list."))
                    }
                }
                HStack {
                    Picker(selection: Binding(get: { model.history.limit }, set: model.set(limit:))) {
                        ForEach(ClipboardHistory.limits, id: \.self) { Text(verbatim: String($0)).tag($0) }
                    } label: {
                        Text("Keep at most", comment: "Clipboard History window: picker of how many entries are kept.")
                    }
                    .fixedSize()
                    Spacer()
                    Button(action: model.clear) { Text("Clear", comment: "Button: forget the whole list.") }
                        .disabled(model.history.entries.isEmpty)
                }
            }
            Text("Click an entry to copy it again. The history stays in memory on this Mac and is gone after Quit. What password managers mark as secret is left out.",
                 comment: "Clipboard History window: note at the bottom.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

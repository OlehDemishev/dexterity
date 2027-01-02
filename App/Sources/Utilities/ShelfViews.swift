import AppKit
import SwiftUI
import DexterityCore

@MainActor
final class ShelfModel: ObservableObject {
    @Published var shelf = Shelf()
}

struct ShelfView: View {
    @ObservedObject var model: ShelfModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            List(model.shelf.files, id: \.self) { file in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                        .resizable()
                        .frame(width: 24, height: 24)
                    Text(verbatim: VisibleText.make(file.lastPathComponent).text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(verbatim: VisibleText.make(file.lastPathComponent).text))
                    Spacer()
                    Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Show in Finder", comment: "Button: reveal a file in Finder. Use Finder's words."))
                    Button { model.shelf.remove(file) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove", comment: "Button: take one entry out of a list."))
                }
                .contentShape(Rectangle())
                .draggable(file)
            }
            .overlay {
                if model.shelf.files.isEmpty {
                    Text("Drop files here", comment: "Shelf window while it holds nothing.").foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Files stay where they are; the Shelf only points to them.", comment: "Shelf window: note at the bottom.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { model.shelf.clear() } label: { Text("Clear", comment: "Button: forget the whole list.") }
                    .disabled(model.shelf.files.isEmpty)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            model.shelf.add(urls)
            return true
        }
    }
}

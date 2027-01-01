import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Removing an app with what it left in the Library, to the Trash (ADR-0075).
@MainActor
final class UninstallerModel: ObservableObject {
    @Published private(set) var apps: [RemovableApp] = []
    @Published private(set) var app: RemovableApp?
    @Published private(set) var items: [RemovableItem] = []
    @Published var chosen: Set<String> = []
    @Published private(set) var busy = false
    @Published private(set) var running = false
    @Published private(set) var failed: [URL] = []
    @Published var query = ""
    private let access: UninstallAccess
    private let queue = DispatchQueue(label: "app.dexterity.uninstall", qos: .userInitiated)
    /// An answer for an app that is not chosen any more is dropped.
    private var generation = 0

    init(access: UninstallAccess = UninstallAccess()) { self.access = access }

    /// Waits until the queue is empty (checks).
    func flush() { queue.sync {} }

    var found: [RemovableApp] {
        query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var chosenBytes: Int64 { items.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

    private func read<T: Sendable>(_ work: @escaping @Sendable () -> T, then: @escaping @MainActor (UninstallerModel, T) -> Void) {
        queue.async { [weak self] in
            let value = work()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if let self { then(self, value) } }
            }
        }
    }

    func load() {
        let access = self.access
        read({ access.apps() }) { $0.apps = $1 }
    }

    func choose(_ next: RemovableApp?) {
        generation += 1
        app = next
        items = []
        chosen = []
        failed = []
        running = false
        busy = next != nil
        guard let next else { return }
        let mine = generation, access = self.access
        read({ access.items(next) }) { model, items in
            guard mine == model.generation else { return }
            model.items = items
            model.chosen = Set(items.filter(\.chosen).map(\.id))
            model.busy = false
        }
    }

    func remove() {
        guard let app, !busy, !chosen.isEmpty else { return }
        // A running app writes its files again.
        running = access.isRunning(app)
        guard !running else { return }
        busy = true
        let urls = items.filter { chosen.contains($0.id) }.map(\.url), access = self.access, mine = generation
        read({ access.trash(urls) }) { model, failed in
            model.load()
            guard mine == model.generation else { return }
            model.busy = false
            model.failed = failed
            let left = Set(failed.map(\.path))
            model.items = model.items.filter { !model.chosen.contains($0.id) || left.contains($0.id) }
            model.chosen = []
        }
    }
}

struct UninstallerView: View {
    @ObservedObject var model: UninstallerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let app = model.app {
                chosen(app)
            } else {
                TextField(text: $model.query) { Text("Search", comment: "Placeholder of a search field.") }
                    .textFieldStyle(.roundedBorder)
                List(model.found) { app in
                    Button { model.choose(app) } label: {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 24, height: 24)
                            Text(verbatim: VisibleText.make(app.name).text)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.load() }
    }

    @ViewBuilder private func chosen(_ app: RemovableApp) -> some View {
        HStack {
            Button { model.choose(nil) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(Text("Back", comment: "Button: return to the list."))
            Text(verbatim: VisibleText.make(app.name).text).font(.headline).lineLimit(1)
            Spacer()
            if model.busy { ProgressView().controlSize(.small) }
        }
        List(model.items) { item in
            Toggle(isOn: Binding(get: { model.chosen.contains(item.id) },
                                 set: { if $0 { model.chosen.insert(item.id) } else { model.chosen.remove(item.id) } })) {
                HStack {
                    Text(verbatim: VisibleText.make((item.url.path as NSString).abbreviatingWithTildeInPath).text)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer()
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        if model.running {
            WarningLabel(String(localized: "Quit the app first, then remove it.", comment: "Uninstaller window: warning."))
        } else if !model.failed.isEmpty {
            WarningLabel(String(localized: "Some items could not be moved to the Trash.", comment: "Warning after removing files."))
        }
        HStack {
            Text("Everything goes to the Trash, so you can put it back.", comment: "Note under a list of files to remove.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(verbatim: ByteCountFormatter.string(fromByteCount: model.chosenBytes, countStyle: .file)).monospacedDigit()
            Button(role: .destructive) { model.remove() } label: { Text("Move to Trash", comment: "Button: use Finder's words.") }
                .disabled(model.busy || model.chosen.isEmpty)
        }
    }
}

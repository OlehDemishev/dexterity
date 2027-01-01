import SwiftUI
import DexterityCore
import DexterityEngine

/// Caches, logs and build products, to the Trash (ADR-0075).
@MainActor
final class CleanerModel: ObservableObject {
    struct Row: Identifiable {
        var place: CleanerPlace
        var item: RemovableItem
        var id: String { item.id }
    }

    @Published private(set) var rows: [Row] = []
    @Published var chosen: Set<String> = []
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    private let access: CleanerAccess
    private let queue = DispatchQueue(label: "app.dexterity.cleaner", qos: .userInitiated)

    init(access: CleanerAccess = CleanerAccess()) { self.access = access }

    /// Waits until the queue is empty (checks).
    func flush() { queue.sync {} }

    var chosenBytes: Int64 { rows.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.item.bytes } }

    func scan() {
        guard !busy else { return }
        run(moving: [])
    }

    func clean() {
        guard !busy, !chosen.isEmpty else { return }
        run(moving: rows.filter { chosen.contains($0.id) }.map(\.item.url))
    }

    private func run(moving: [URL]) {
        busy = true
        let access = self.access
        queue.async { [weak self] in
            let left = moving.isEmpty ? [] : access.trash(moving)
            let found = access.items().map { Row(place: $0.place, item: $0.item) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.rows = found
                    self.chosen = []
                    self.failed = !left.isEmpty
                    self.busy = false
                }
            }
        }
    }
}

extension CleanerPlace {
    var name: String {
        switch self {
        case .caches: return String(localized: "Caches", comment: "Cleaner: heading of a kind of files.")
        case .logs: return String(localized: "Logs", comment: "Cleaner: heading of a kind of files.")
        case .developerBuilds: return String(localized: "Xcode build files", comment: "Cleaner: heading of a kind of files.")
        }
    }
}

struct CleanerView: View {
    @ObservedObject var model: CleanerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            List {
                ForEach(CleanerPlace.allCases, id: \.self) { place in
                    let rows = model.rows.filter { $0.place == place }
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { row in line(row) }
                        } header: {
                            Text(verbatim: place.name)
                        }
                    }
                }
            }
            .overlay {
                if model.busy {
                    ProgressView()
                } else if model.rows.isEmpty {
                    Text("Nothing to clean", comment: "Cleaner window while its list is empty.").foregroundStyle(.secondary)
                }
            }
            if model.failed {
                WarningLabel(String(localized: "Some items could not be moved to the Trash.", comment: "Warning after removing files."))
            }
            Text("Apps make these files again. Quit an app before you move its files. Space is freed when you empty the Trash.",
                 comment: "Cleaner window: note at the bottom.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { model.scan() } label: { Text("Refresh", comment: "Button: read the list again.") }
                    .disabled(model.busy)
                Spacer()
                Text(verbatim: ByteCountFormatter.string(fromByteCount: model.chosenBytes, countStyle: .file)).monospacedDigit()
                Button(role: .destructive) { model.clean() } label: { Text("Move to Trash", comment: "Button: use Finder's words.") }
                    .disabled(model.busy || model.chosen.isEmpty)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.scan() }
    }

    private func line(_ row: CleanerModel.Row) -> some View {
        Toggle(isOn: Binding(get: { model.chosen.contains(row.id) },
                             set: { if $0 { model.chosen.insert(row.id) } else { model.chosen.remove(row.id) } })) {
            HStack {
                Text(verbatim: VisibleText.make(row.item.url.lastPathComponent).text).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(verbatim: ByteCountFormatter.string(fromByteCount: row.item.bytes, countStyle: .file))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

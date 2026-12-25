import AppKit
import UniformTypeIdentifiers
import DexterityCore

/// One snippet of the file as the preview shows it, with what could surprise in it (ADR-0054 points 8 and 10).
struct SnippetImportRow: Identifiable {
    let id: String
    let snippet: Snippet
    let isDuplicate: Bool
    let flags: SnippetImportFlags
}

/// What a file would do, worked out before anything is saved.
struct SnippetImportPreview {
    var rows: [SnippetImportRow]
    var plan: SnippetTransfer.Plan
    var rejected: Int

    static func make(_ parsed: SnippetTransfer.Parsed, existing: [Snippet]) -> SnippetImportPreview {
        let plan = SnippetTransfer.plan(parsed.snippets, into: existing)
        let duplicates = Set(plan.duplicates.map(\.imported.id))
        let rows = parsed.snippets.map {
            SnippetImportRow(id: $0.id, snippet: $0, isDuplicate: duplicates.contains($0.id), flags: SnippetImportFlags($0))
        }
        return SnippetImportPreview(rows: rows, plan: plan, rejected: parsed.rejected)
    }

    func count(_ flag: SnippetImportFlags) -> Int { rows.filter { $0.flags.contains(flag) }.count }
}

/// Import and export of snippets (ADR-0054 point 10). Files only through the system's panels; the size is checked before a
/// file is read; reading and parsing run off the main thread; nothing is saved before the preview was confirmed.
final class SnippetImportModel: ObservableObject {
    static let previewRows = 5
    static let columns: [SnippetTransfer.Column] = [.name, .abbreviation, .text, .ignored]

    @Published private(set) var isPresented = false
    @Published private(set) var isWorking = false
    /// The rows of a CSV file; empty for JSON.
    @Published private(set) var csv: [[String]] = []
    @Published private(set) var columns: [SnippetTransfer.Column] = []
    @Published private(set) var skipFirstRow = false
    @Published private(set) var preview: SnippetImportPreview?
    @Published var duplicates: SnippetTransfer.DuplicateChoice = .skip
    @Published private(set) var failure: String?
    /// Shown under the list after the sheet closed.
    @Published private(set) var message: String?

    private unowned let app: AppModel
    private let work = DispatchQueue(label: "app.dexterity.snippet-import", qos: .userInitiated)
    /// Raised by a cancel and by every new request, so a late result of the work queue is dropped.
    private var request = 0
    private var parsed: SnippetTransfer.Parsed?

    init(app: AppModel) {
        self.app = app
    }

    // MARK: - Choosing files

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose a CSV or JSON file with snippets.", comment: "Message of the open panel for importing snippets.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "snippets.json"
        panel.message = String(localized: "The file holds the texts of your snippets as plain text.", comment: "Message of the save panel for exporting snippets.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        export(to: url)
    }

    func export(to url: URL) {
        message = nil
        guard case .snippets(let list) = app.engine.execute(.listSnippets, from: .ui) else { return }
        do {
            try SnippetTransfer.export(list.snippets).write(to: url, options: .atomic)
        } catch {
            message = String(localized: "The snippets were not exported: \(error.localizedDescription)", comment: "Shown under the list of snippets. The value is macOS's own reason.")
        }
    }

    // MARK: - Reading

    func load(_ url: URL) {
        start()
        let request = self.request
        let isJSON = url.pathExtension.lowercased() == "json"
        let existing = current()
        work.async { [weak self] in
            var rows: [[String]] = []
            var parsed: SnippetTransfer.Parsed?
            var columns: [SnippetTransfer.Column] = []
            var header = false
            var failure: String?
            do {
                let data = try SnippetTransfer.read(url)
                if isJSON {
                    parsed = try SnippetTransfer.snippets(json: data)
                } else {
                    rows = try SnippetTransfer.csvRows(data)
                    columns = SnippetTransfer.guessColumns(rows)
                    header = SnippetTransfer.looksLikeHeader(rows)
                }
            } catch {
                failure = Self.reason(error)
            }
            // The columns stay on screen if this fails: the user may choose others.
            if failure == nil, !isJSON {
                do {
                    parsed = try SnippetTransfer.snippets(rows: rows, columns: columns, skipFirstRow: header)
                } catch {
                    failure = Self.reason(error)
                }
            }
            let preview = parsed.map { SnippetImportPreview.make($0, existing: existing) }
            DispatchQueue.main.async {
                guard let self, request == self.request else { return }
                self.isWorking = false
                self.failure = failure
                self.csv = rows
                self.columns = columns
                self.skipFirstRow = header
                self.parsed = parsed
                self.preview = preview
            }
        }
    }

    /// The user's choice of what a column is; a part is taken from one column only.
    func setColumn(_ index: Int, to column: SnippetTransfer.Column) {
        guard columns.indices.contains(index) else { return }
        var changed = columns
        if column != .ignored {
            changed = changed.map { $0 == column ? .ignored : $0 }
        }
        changed[index] = column
        reparse(columns: changed, skipFirstRow: skipFirstRow)
    }

    func setSkipFirstRow(_ skip: Bool) {
        reparse(columns: columns, skipFirstRow: skip)
    }

    private func reparse(columns: [SnippetTransfer.Column], skipFirstRow: Bool) {
        self.columns = columns
        self.skipFirstRow = skipFirstRow
        guard !csv.isEmpty else { return }
        request += 1
        let request = self.request
        let rows = csv
        let existing = current()
        isWorking = true
        work.async { [weak self] in
            var parsed: SnippetTransfer.Parsed?
            var failure: String?
            do {
                parsed = try SnippetTransfer.snippets(rows: rows, columns: columns, skipFirstRow: skipFirstRow)
            } catch {
                failure = Self.reason(error)
            }
            let preview = parsed.map { SnippetImportPreview.make($0, existing: existing) }
            DispatchQueue.main.async {
                guard let self, request == self.request else { return }
                self.isWorking = false
                self.failure = failure
                self.parsed = parsed
                self.preview = preview
            }
        }
    }

    private static func reason(_ error: Error) -> String {
        (error as? SnippetTransfer.ImportError)?.message ?? error.localizedDescription
    }

    // MARK: - Importing

    /// How many the button would save.
    var count: Int {
        guard let preview else { return 0 }
        return preview.plan.new.count + (duplicates == .skip ? 0 : preview.plan.duplicates.count)
    }

    var canImport: Bool { !isWorking && count > 0 }

    func commit() {
        guard canImport, let parsed, let shown = preview else { return }
        isWorking = true
        failure = nil
        let request = self.request
        // A moment for the sheet to say that it is busy: approving each snippet takes a while for a large file.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, request == self.request else { return }
            // The file may have changed since the preview: what is replaced must be what was shown. Asked just before the import.
            let fresh = SnippetImportPreview.make(parsed, existing: self.current())
            guard fresh.plan == shown.plan else {
                self.isWorking = false
                self.preview = fresh
                self.failure = String(localized: "Your snippets changed meanwhile. Check the preview again.", comment: "Import of snippets.")
                return
            }
            let resolved = SnippetTransfer.resolve(fresh.plan, duplicates: self.duplicates)
            let result = self.app.run(.importSnippets(snippets: resolved), quiet: true)
            self.isWorking = false
            if case .failed(let text) = result {
                self.app.message = nil
                self.failure = text
                return
            }
            self.cancel()
            self.message = String(localized: "\(resolved.count) snippets imported.", comment: "Shown under the list of snippets. Plural.")
        }
    }

    func cancel() {
        request += 1
        isPresented = false
        isWorking = false
        csv = []
        columns = []
        parsed = nil
        preview = nil
        failure = nil
        duplicates = .skip
    }

    private func start() {
        cancel()
        message = nil
        isPresented = true
        isWorking = true
    }

    private func current() -> [Snippet] {
        guard case .snippets(let list) = app.engine.execute(.listSnippets, from: .ui) else { return [] }
        return list.snippets
    }
}

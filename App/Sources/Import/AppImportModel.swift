import AppKit
import UniformTypeIdentifiers
import DexterityCore

/// What a file of another app would add, worked out before anything is saved.
struct AppImportPreview {
    var source: AppImport.Source
    var rules: [Rule]
    var remaps: [KeyRemap]
    var skipped: [AppImport.Skipped]
    /// Rules and remaps already here, so not added again.
    var present: Int

    var count: Int { rules.count + remaps.count }
    var waiting: Int { rules.filter(\.needsApproval).count }

    static func make(_ found: AppImport, rules existing: [Rule], remaps: [KeyRemap]) -> AppImportPreview {
        var seen = Set(existing.map { $0.fingerprint.value })
        let rules = found.rules.filter { seen.insert($0.fingerprint.value).inserted }
        let added = found.remaps.filter { new in
            !remaps.contains { $0.fromUsage == new.fromUsage && $0.keyboards.overlaps(new.keyboards) }
        }
        let present = found.rules.count - rules.count + found.remaps.count - added.count
        return AppImportPreview(source: found.source, rules: rules, remaps: added, skipped: found.skipped, present: present)
    }
}

/// Import from BetterTouchTool, Karabiner-Elements or Rectangle (ADR-0072). Nothing is saved before the preview is confirmed,
/// and what runs code or presses keys waits for approval afterwards like any rule from a file.
final class AppImportModel: ObservableObject {
    @Published var isPresented = false
    @Published private(set) var preview: AppImportPreview?
    @Published private(set) var failure: String?
    /// After an import: what was added.
    @Published private(set) var result: String?

    func chooseFile(app: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "bttpreset") ?? .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.message = String(localized: "Choose a BetterTouchTool preset, karabiner.json or a Rectangle settings file.",
                               comment: "Message of the open panel for importing from another app. karabiner.json is a file name.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, app: app)
    }

    func load(_ url: URL, app: AppModel) {
        preview = nil
        result = nil
        failure = nil
        isPresented = true
        // A file whose size cannot be told is not read at all.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
        let data = size <= AppImport.maxBytes ? try? Data(contentsOf: url) : nil
        let found = data.flatMap { AppImport.read($0, bundleID: { Bundle(path: $0)?.bundleIdentifier }) }
        guard let found, case .rules(let rules) = app.engine.execute(.listRules, from: .ui) else {
            failure = String(localized: "This is not a settings file of BetterTouchTool, Karabiner-Elements or Rectangle, or it cannot be read.",
                             comment: "Shown in the import sheet.")
            return
        }
        preview = .make(found, rules: rules, remaps: remaps(app))
    }

    private func remaps(_ app: AppModel) -> [KeyRemap] {
        guard case .keyRemaps(let state) = app.engine.execute(.listKeyRemaps, from: .ui) else { return [] }
        return state.remaps
    }

    func commit(app: AppModel) {
        guard let preview, preview.count > 0 else { return }
        self.preview = nil
        if !preview.rules.isEmpty, case .failed(let message) = app.run(.importRules(rules: preview.rules)) {
            failure = message
            return
        }
        if !preview.remaps.isEmpty,
           case .failed(let message) = app.run(.saveKeyRemaps(remaps: remaps(app) + preview.remaps)) {
            failure = message
            return
        }
        result = preview.waiting > 0
            ? String(localized: "Imported. Rules that run commands or press keys wait for your approval in Rules.",
                     comment: "Shown in the import sheet after importing. “Rules” is the name of a section.")
            : String(localized: "Imported.", comment: "Shown in the import sheet after importing.")
    }
}

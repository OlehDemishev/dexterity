import Foundation
import DexterityCore

/// Reads and writes the config folder (ADR-0004). All methods are called on the main thread.
public final class ConfigFolderStore {
    public let root: URL
    public var configURL: URL { root.appendingPathComponent("config.json") }
    public var modulesDirectory: URL { root.appendingPathComponent("modules", isDirectory: true) }
    public var rulesDirectory: URL { root.appendingPathComponent("rules", isDirectory: true) }
    /// The user's own drawn shapes (ADR-0046). Never created before the first save.
    public var shapesURL: URL { root.appendingPathComponent("shapes.json") }
    /// The snippets (ADR-0054). Never created before the first save.
    public var snippetsURL: URL { root.appendingPathComponent("snippets.json") }
    public var backupsDirectory: URL { root.appendingPathComponent("backups", isDirectory: true) }
    public var recordingsDirectory: URL { root.appendingPathComponent("recordings", isDirectory: true) }
    /// Dexterity's own state, not configuration: never read as config and not watched, so writing here
    /// never reloads anything.
    public var stateDirectory: URL { root.appendingPathComponent("state", isDirectory: true) }
    /// The hold by hand of "Keep Awake" (#172): there while one stands, so that it survives a restart.
    var keepAwakeHoldURL: URL { stateDirectory.appendingPathComponent("keep-awake-hold.json") }
    /// Exists while Dexterity holds the Command key for the app switcher: written before it goes down, removed after
    /// it is up (#90, `AppSwitcherKeys`).
    var appSwitcherMarkerURL: URL { stateDirectory.appendingPathComponent("command-key-held.json") }
    /// Exists while hidutil remaps Dexterity applied may be on (security audit D5, `HIDRemapController`).
    var hidRemapMarkerURL: URL { stateDirectory.appendingPathComponent("hidutil-remaps-applied.json") }
    var pointerMarkerURL: URL { stateDirectory.appendingPathComponent("pointer-speed-applied.json") }

    /// The largest config or rules file that is read (security audit D6). A bigger one is treated like a
    /// broken one: moved to backups/, never read into memory, never overwritten.
    public static let maxFileSize = 10 * 1024 * 1024

    /// Errors from the last load, shown in the UI. A broken file is moved to backups/, never overwritten.
    public private(set) var errors: [String] = []

    private var watchers: [DispatchSourceFileSystemObject] = []
    /// Each file's bytes as this store last read or wrote them, so `hasChangedOnDisk` can tell an outside
    /// edit that was not reloaded yet (the watcher waits, and ignores events just after our own write).
    private var knownContents: [URL: Data] = [:]
    private var lastOwnWrite = Date.distantPast
    /// Files that could not be read and could not be moved to backups/ either: never written over, so the
    /// user's file is not lost. Cleared when the file is read again.
    private var keptAsIs: Set<URL> = []
    private let maxBackupsPerFile = 20
    /// Backups closer together than this belong to one change (a slider being dragged saves at every step).
    static let backupBurst: TimeInterval = 10
    /// File events this soon after our own write are ours, not someone else's.
    private let quietPeriod: TimeInterval
    /// Several events in a row (an editor's save, a git checkout) become one callback.
    private let debounce: TimeInterval
    private let now: () -> Date

    public convenience init(root: URL? = nil) {
        self.init(root: root, quietPeriod: 1.0, debounce: 0.3, now: Date.init)
    }

    /// Tests inject the timing and the clock.
    init(root: URL?, quietPeriod: TimeInterval, debounce: TimeInterval, now: @escaping () -> Date) {
        self.quietPeriod = quietPeriod
        self.debounce = debounce
        self.now = now
        if let root {
            self.root = root
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.root = base.appendingPathComponent("Dexterity", isDirectory: true)
        }
        // state/ exists before anything is watched: creating it later would look like an outside edit.
        for dir in [self.root, modulesDirectory, rulesDirectory, backupsDirectory, recordingsDirectory, stateDirectory] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: - Load

    public func beginLoad() {
        errors = []
    }

    /// `activeProfile` is returned as written, even when it is not a valid name: `loadRules` then reads the
    /// default profile, and saving the settings keeps the user's value instead of replacing it.
    public func loadSettings() -> AppSettings {
        let settings = read(configURL, default: AppSettings())
        // The profile name becomes a path: one like "../x" or "/x" would read and write files outside
        // rules/. The name itself is not repeated, it is text from the file (ADR-0015).
        if !RuleFile.isValidProfileName(settings.activeProfile) {
            errors.append(Loc.format("config.json: activeProfile is not a valid profile name, so the rules of “%1$@” are used. A name is not empty, has no spaces at either end, no /, \\ or :, does not start with a dot and is at most %2$lld bytes long.", RuleFile.defaultProfile, RuleFile.maxProfileNameBytes, comment: "Error in the menu. Keep config.json and activeProfile as they are: they are a file name and a key in it. %1$@ is a profile name (“default”), %2$lld a number."))
        }
        return settings
    }

    public func loadRules(profile requested: String) -> RuleFile {
        let profile = RuleFile.isValidProfileName(requested) ? requested : RuleFile.defaultProfile
        let fallback = profile == "default" ? RuleFile.defaultRules : RuleFile(profile: profile, rules: [])
        var file = read(ruleFileURL(profile), default: fallback)
        // The file's name says which profile it is. A copied file may still carry another profile's name
        // inside, and saving it would then overwrite that profile's file.
        file.profile = profile
        return file
    }

    /// `shapes.json`. A missing file means no own shapes and is not created: only a save makes it. One that is
    /// broken or too large is moved to backups/ like the others, and the shapes are then none (the file is not recreated
    /// either). A shape in it that cannot be read is in `unreadable`, kept.
    public func loadShapes() -> ShapeFile {
        read(shapesURL, default: ShapeFile(), createsMissing: false)
    }

    /// `snippets.json`, like `loadShapes`: missing means none and is not created.
    public func loadSnippets() -> SnippetFile {
        read(snippetsURL, default: SnippetFile(), createsMissing: false)
    }

    /// `enabledByDefault`: what a module without a file of its own is.
    public func loadModuleSettings(id: String, enabledByDefault: Bool = true) -> ModuleSettings {
        let url = modulesDirectory.appendingPathComponent("\(id).json")
        let settings = read(url, default: ModuleSettings(enabled: enabledByDefault))
        keepUnreadableOptions(of: settings, at: url)
        return settings
    }

    /// An option whose text cannot be read (a typo made by hand) counts as its defaults, and the next change made in the app writes over it.
    /// So the file is copied to backups/broken-… first, once per content, and the menu says so (#160).
    private func keepUnreadableOptions(of settings: ModuleSettings, at url: URL) {
        let names = ModuleOptions.unreadable(in: settings).joined(separator: ", ")
        guard !names.isEmpty, let data = knownContents[url] else { return }
        if let copy = brokenCopy(of: data, name: url.lastPathComponent)
            ?? putAside(url.lastPathComponent, by: { try data.write(to: $0, options: .withoutOverwriting) }) {
            errors.append(Loc.format("%1$@, unreadable: %2$@. The defaults are used instead. A copy of the file is in backups/%3$@.", url.lastPathComponent, names, copy.lastPathComponent, comment: "Error in the menu: some settings in a config file could not be read; the rest of the file is used. %1$@ is its file name, %2$@ the names of the settings as they are in the file (one or more, with commas), %3$@ the copy's file name. Keep “backups/” as it is: it is a folder name."))
        } else {
            keptAsIs.insert(url)
            errors.append(Loc.format("%1$@, unreadable: %2$@. The defaults are used instead. The file could not be copied to backups/, so it is not saved over.", url.lastPathComponent, names, comment: "Error in the menu: some settings in a config file could not be read, and the file could not be copied either. %1$@ is its file name, %2$@ the names of the settings as they are in the file (one or more, with commas). Keep “backups/” as it is: it is a folder name."))
        }
    }

    private func brokenCopy(of data: Data, name: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.first { file in
            file.lastPathComponent.hasPrefix("broken-") && file.lastPathComponent.hasSuffix("-\(name)")
                && Self.fileSize(file) == UInt64(data.count) && (try? Self.readCapped(file)) == data
        }
    }

    /// Always inside rules/: a name that is not valid (`RuleFile.isValidProfileName`) gives the default file,
    /// the one `loadRules` reads for it. `save(_: RuleFile)` refuses such a name instead.
    public func ruleFileURL(_ profile: String) -> URL {
        let name = RuleFile.isValidProfileName(profile) ? profile : RuleFile.defaultProfile
        return rulesDirectory.appendingPathComponent("\(name).json")
    }

    // MARK: - Save

    @discardableResult
    public func save(_ settings: AppSettings) -> Bool {
        write(settings, to: configURL)
    }

    /// False if the file could not be written; it is then as it was, and `errors` says why. A profile name
    /// that is not valid is refused: the rules are never written to another profile's file.
    @discardableResult
    public func save(_ rules: RuleFile) -> Bool {
        guard RuleFile.isValidProfileName(rules.profile) else {
            errors.append(Loc.string("Could not save the rules: the profile name is not valid.", comment: "Error in the menu."))
            return false
        }
        return write(rules, to: ruleFileURL(rules.profile))
    }

    /// False if the file could not be written; it is then as it was, and `errors` says why. A backup is taken first.
    @discardableResult
    public func save(_ shapes: ShapeFile) -> Bool {
        write(shapes, to: shapesURL)
    }

    /// False if the file could not be written, or would be larger than the most that is read back.
    @discardableResult
    public func save(_ snippets: SnippetFile) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(snippets), data.count <= Self.maxFileSize else { return false }
        return write(snippets, to: snippetsURL)
    }

    /// False if the file could not be written; it is then as it was, and `errors` says why.
    @discardableResult
    public func save(_ module: ModuleSettings, id: String) -> Bool {
        write(module, to: modulesDirectory.appendingPathComponent("\(id).json"))
    }

    /// Named by the time, then the recording's label made safe for a file name (#54):
    /// `2026-12-17T10-00-00-edge-left-up.dexterity-touches.jsonl`.
    public func saveRecording(_ recording: TouchRecording) throws -> URL {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        let stamp = formatter.string(from: now()).replacingOccurrences(of: ":", with: "-")
        let name = TouchRecordingLabel.slug(recording.header.note).map { "\(stamp)-\($0)" } ?? stamp
        let url = recordingsDirectory.appendingPathComponent("\(name).dexterity-touches.jsonl")
        try recording.encoded().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - Gesture check (#79, ADR-0045)

    /// One folder per run of the gesture check, beside the touch recordings: `recordings/checks/<run>/`. Not
    /// configuration, not watched; "Report a Problem…" never looks in here (`latestRecording` lists only the
    /// recordings folder itself).
    public var checksDirectory: URL { recordingsDirectory.appendingPathComponent("checks", isDirectory: true) }

    public enum GestureCheckError: LocalizedError, Equatable {
        /// Not a name `GestureCheckRunName` makes: no folder is made for it.
        case invalidRun
        /// The results would be larger than `GestureCheckResults.maxBytes`.
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .invalidRun: return "Not a gesture check run"
            case .tooLarge: return "The results are too large to save"
            }
        }
    }

    /// The folder of `run`, made if needed. Only names `GestureCheckRunName` makes, so the folder is always
    /// directly inside `checksDirectory`.
    public func gestureCheckFolder(_ run: String) throws -> URL {
        guard GestureCheckRunName.isValid(run) else { throw GestureCheckError.invalidRun }
        let url = checksDirectory.appendingPathComponent(run, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A step's touch recording, in the run's folder, named after its label alone (`hold3.dexterity-touches.jsonl`;
    /// a step made again in the same run gets `hold3-2…`), so the file name is the fixture name to split it into.
    public func saveGestureCheckRecording(_ recording: TouchRecording, run: String) throws -> URL {
        let folder = try gestureCheckFolder(run)
        let label = TouchRecordingLabel.slug(recording.header.note) ?? "touches"
        var url = folder.appendingPathComponent("\(label).dexterity-touches.jsonl")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(label)-\(number).dexterity-touches.jsonl")
            number += 1
        }
        try recording.encoded().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The run's results, `results.json` and `results.txt`, each written atomically and replaced as the run goes
    /// on. Refused, writing nothing, above `GestureCheckResults.maxBytes`. Returns the run's folder.
    public func saveGestureCheck(_ results: GestureCheckResults, run: String) throws -> URL {
        let json = try results.encoded()
        let text = Data(results.text.utf8)
        guard json.count <= GestureCheckResults.maxBytes, text.count <= GestureCheckResults.maxBytes else {
            throw GestureCheckError.tooLarge
        }
        let folder = try gestureCheckFolder(run)
        try json.write(to: folder.appendingPathComponent("results.json"), options: .atomic)
        try text.write(to: folder.appendingPathComponent("results.txt"), options: .atomic)
        return folder
    }

    /// The newest touch recording, if any: for "Report a Problem…" (#10). Lists one small folder.
    public func latestRecording() -> URL? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { return nil }
        return files
            .filter { $0.lastPathComponent.hasSuffix(".dexterity-touches.jsonl") }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
                return (da, a.lastPathComponent) < (db, b.lastPathComponent)
            }
    }

    /// True if `url` is not exactly what this store last read or wrote there: someone else changed,
    /// removed or created it since. Reads the file, at most `maxFileSize` of it: a bigger one has changed,
    /// since this store never keeps one.
    public func hasChangedOnDisk(_ url: URL) -> Bool {
        do {
            return knownContents[url] != (try Self.readCapped(url))
        } catch {
            // Gone, too large or unreadable: changed, unless it was never known and is not there.
            return knownContents[url] != nil || FileManager.default.fileExists(atPath: url.path)
        }
    }

    // MARK: - Watching

    /// Calls `onChange` (main thread, debounced) when someone else edits the files: a text editor,
    /// git checkout, or an AI agent. Our own writes are ignored.
    public func watch(onChange: @escaping () -> Void) {
        stopWatching()
        var pending: DispatchWorkItem?
        for dir in [root, modulesDirectory, rulesDirectory] {
            let fd = open(dir.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in
                guard let self, self.now().timeIntervalSince(self.lastOwnWrite) > self.quietPeriod else { return }
                pending?.cancel()
                let work = DispatchWorkItem(block: onChange)
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + self.debounce, execute: work)
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            watchers.append(source)
        }
    }

    public func stopWatching() {
        watchers.forEach { $0.cancel() }
        watchers.removeAll()
    }

    // MARK: - Internals

    /// `createsMissing` false: a file that is not there, or that had to be moved aside, is not written with the defaults
    /// (shapes.json exists only once the user has a shape).
    private func read<T: Codable>(_ url: URL, default fallback: T, createsMissing: Bool = true) -> T {
        guard FileManager.default.fileExists(atPath: url.path) else {
            // Gone (the user removed it, or a link that leads nowhere): nothing is left to protect.
            keptAsIs.remove(url)
            knownContents[url] = nil
            if createsMissing { write(fallback, to: url) }
            return fallback
        }
        do {
            var data = try Self.readCapped(url)
            knownContents[url] = data
            keptAsIs.remove(url)
            // The version is read with JSONDecoder, which only checks the parts it reads: JSONSerialization
            // rejects a whole file for one number it cannot hold (1e400), and that must only make the
            // rule holding it unreadable (#21). JSONSerialization runs only when a migration is due.
            let version = (try? JSONDecoder().decode(SchemaVersionOnly.self, from: data))?.schemaVersion ?? 1
            if version < ConfigSchema.currentVersion,
               var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                json = ConfigMigrations.migrate(json)
                data = try JSONSerialization.data(withJSONObject: json)
            }
            let decoder = JSONDecoder()
            // A rules file keeps the text of a rule no value can hold (#137).
            decoder.userInfo[.ruleFileSource] = data
            return try decoder.decode(T.self, from: data)
        } catch {
            guard let broken = moveAside(url) else {
                // Not moved, so writing the defaults would destroy the user's file: leave it, and refuse to
                // save over it until it can be read.
                knownContents[url] = nil
                keptAsIs.insert(url)
                errors.append(Loc.format("%1$@: %2$@. It could not be moved to backups/, so it was left as it is and is not saved over.", url.lastPathComponent, error.localizedDescription, comment: "Error in the menu: a config file could not be read, and could not be moved aside either. %1$@ is its file name, %2$@ the system's error text. Keep “backups/” as it is: it is a folder name."))
                return fallback
            }
            keptAsIs.remove(url)
            knownContents[url] = nil
            errors.append(Loc.format("%1$@: %2$@. Moved to backups/%3$@.", url.lastPathComponent, error.localizedDescription, broken.lastPathComponent, comment: "Error in the menu: a config file could not be read and was moved aside. %1$@ is its file name, %2$@ the system's error text, %3$@ the new file name in the backups folder. Keep “backups/” as it is: it is a folder name."))
            if createsMissing { write(fallback, to: url) }
            return fallback
        }
    }

    /// Moves a file that cannot be read to backups/broken-…, where pruning never removes it. nil if it
    /// could not be moved. Never onto another file: config.json and rules/config.json, or two moves within
    /// the same millisecond, get "-2", "-3", … instead.
    private func moveAside(_ url: URL) -> URL? {
        putAside(url.lastPathComponent) { try FileManager.default.moveItem(at: url, to: $0) }
    }

    private func putAside(_ name: String, by put: (URL) throws -> Void) -> URL? {
        let fm = FileManager.default
        let stamp = timestamp()
        for attempt in 1...100 {
            let suffix = attempt == 1 ? "" : "-\(attempt)"
            let broken = backupsDirectory.appendingPathComponent("broken-\(stamp)\(suffix)-\(name)")
            // Checked without following links, so a dangling link in the way counts too.
            if (try? fm.attributesOfItem(atPath: broken.path)) != nil { continue }
            do {
                try put(broken)
                return broken
            } catch CocoaError.fileWriteFileExists {
                continue // taken in between
            } catch {
                return nil
            }
        }
        return nil
    }

    struct FileTooLarge: LocalizedError {
        var errorDescription: String? {
            Loc.format("The file is larger than %lld MB, the most Dexterity reads", ConfigFolderStore.maxFileSize / (1024 * 1024), comment: "Why a config file could not be read; it is followed by “. Moved to backups/…”. %lld is a number of megabytes (10).")
        }
    }

    /// The file's bytes, or `FileTooLarge` without reading more than `maxFileSize + 1` bytes into memory.
    /// Follows links, as reading always did. The size is checked before reading and again by what was read,
    /// so a file that grows in between is caught too.
    static func readCapped(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if let size = try? handle.seekToEnd() {
            guard size <= UInt64(maxFileSize) else { throw FileTooLarge() }
            try handle.seek(toOffset: 0)
        }
        let data = try handle.read(upToCount: maxFileSize + 1) ?? Data()
        guard data.count <= maxFileSize else { throw FileTooLarge() }
        return data
    }

    /// The size of the file at `url` (following links), or nil if there is none.
    private static func fileSize(_ url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.size] as? UInt64
    }

    private struct SchemaVersionOnly: Decodable {
        let schemaVersion: Int?
    }

    @discardableResult
    private func write<T: Encodable>(_ value: T, to url: URL) -> Bool {
        // The load already said why (“… is not saved over”).
        guard !keptAsIs.contains(url) else {
            dexLog("Dexterity: not saving \(url.lastPathComponent): it could not be read or moved to backups/")
            return false
        }
        // The copy made for this write: removed again if the write fails, so a failing write never costs an older backup.
        var made: URL?
        do {
            if let size = Self.fileSize(url), size > UInt64(Self.maxFileSize) {
                // Too big to read (D6), so it was never ours: keep it where pruning cannot remove it.
                guard let broken = moveAside(url) else {
                    keptAsIs.insert(url)
                    errors.append(Loc.format("%1$@: %2$@. It could not be moved to backups/, so it was left as it is and is not saved over.", url.lastPathComponent, FileTooLarge().localizedDescription, comment: "Error in the menu: a config file could not be read, and could not be moved aside either. %1$@ is its file name, %2$@ the system's error text. Keep “backups/” as it is: it is a folder name."))
                    return false
                }
                errors.append(Loc.format("%1$@: %2$@. Moved to backups/%3$@.", url.lastPathComponent, FileTooLarge().localizedDescription, broken.lastPathComponent, comment: "Error in the menu: a config file could not be read and was moved aside. %1$@ is its file name, %2$@ the system's error text, %3$@ the new file name in the backups folder. Keep “backups/” as it is: it is a folder name."))
            } else if FileManager.default.fileExists(atPath: url.path) {
                let backup = backupsDirectory.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-\(timestamp()).json")
                if (try? FileManager.default.copyItem(at: url, to: backup)) != nil { made = backup }
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            lastOwnWrite = now()
            let data = try (value as? RuleFile)?.fileData(using: encoder) ?? encoder.encode(value)
            try data.write(to: url, options: .atomic)
            knownContents[url] = data
            pruneBackups(prefix: url.deletingPathExtension().lastPathComponent, keeping: made)
            return true
        } catch {
            if let made { try? FileManager.default.removeItem(at: made) }
            errors.append(Loc.format("Could not save %1$@: %2$@", url.lastPathComponent, error.localizedDescription, comment: "Error in the menu. %1$@ is a file name, %2$@ the system's error text."))
            return false
        }
    }

    /// Over the limit the middle of a burst goes first, then the oldest: dragging a slider must not cost the older backups (#159).
    /// What a burst began with stays, and so does `newest`, the backup just made: the names are local time, so after the clock went
    /// back it is not the last one.
    private func pruneBackups(prefix: String, keeping newest: URL?) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: [.creationDateKey]) else { return }
        // "<prefix>-yyyyMMdd-HHmmss-SSS.json" exactly, so pruning "work" never touches "work-old" backups.
        var mine = files
            .filter { url in
                let name = url.lastPathComponent
                guard name.hasPrefix(prefix + "-"), name.hasSuffix(".json") else { return false }
                let stamp = name.dropFirst(prefix.count + 1).dropLast(".json".count)
                return stamp.count == 19 && stamp.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "-") }
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard mine.count > maxBackupsPerFile else { return }
        let formatter = Self.stampFormatter()
        var dates = mine.map { formatter.date(from: String($0.lastPathComponent.dropFirst(prefix.count + 1).dropLast(".json".count))) }
        let kept = newest?.lastPathComponent
        while mine.count > maxBackupsPerFile {
            let middle = mine.indices.dropFirst().first { index in
                guard mine[index].lastPathComponent != kept, let date = dates[index], let before = dates[index - 1] else { return false }
                return date.timeIntervalSince(before) < Self.backupBurst
            }
            let index = middle ?? (mine[0].lastPathComponent == kept ? 1 : 0)
            try? fm.removeItem(at: mine.remove(at: index))
            dates.remove(at: index)
        }
    }

    private static func stampFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }

    private func timestamp() -> String { Self.stampFormatter().string(from: now()) }
}

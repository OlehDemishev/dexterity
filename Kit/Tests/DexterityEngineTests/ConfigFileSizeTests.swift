import XCTest
import DexterityCore
@testable import DexterityEngine

/// Security audit D6: config and rules files bigger than `ConfigFolderStore.maxFileSize` are treated like
/// broken ones (ADR-0004, 0030): moved to backups/ unread, defaults loaded, the user's file never lost.
final class ConfigFileSizeTests: XCTestCase {
    private var root: URL!
    private var clock: TestClock!
    private var store: ConfigFolderStore!
    private let fm = FileManager.default
    private let cap = ConfigFolderStore.maxFileSize

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        clock = TestClock()
        store = makeStore(root: root, clock: clock)
    }

    override func tearDown() {
        store.stopWatching()
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.backupsDirectory.path)
        try? fm.removeItem(at: root)
        super.tearDown()
    }

    /// Valid JSON at the start, then a sparse tail up to `size` bytes: cheap on disk, and only the size can
    /// make it unreadable.
    private func writeBigFile(_ url: URL, size: Int, start: String = #"{"showHUD": false}"#) throws {
        try writeText(start, to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
    }

    private func size(_ url: URL) -> Int? {
        (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    private func brokenBackups() throws -> [URL] {
        try fm.contentsOfDirectory(at: store.backupsDirectory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("broken-") }
    }

    private func startOf(_ url: URL, count: Int) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return String(decoding: try handle.read(upToCount: count) ?? Data(), as: UTF8.self)
    }

    // MARK: - The cap

    func testTheCapIsTenMegabytes() {
        XCTAssertEqual(ConfigFolderStore.maxFileSize, 10 * 1024 * 1024)
    }

    func testAFileOfExactlyTheCapIsRead() throws {
        // Valid JSON padded with spaces to the byte.
        let start = #"{"showHUD": false}"#
        try writeText(start + String(repeating: " ", count: cap - start.utf8.count), to: store.configURL)
        XCTAssertEqual(size(store.configURL), cap)
        store.beginLoad()
        XCTAssertFalse(store.loadSettings().showHUD)
        XCTAssertEqual(store.errors, [])
    }

    func testOneByteMoreIsTooLarge() throws {
        try writeBigFile(store.configURL, size: cap + 1)
        XCTAssertThrowsError(try ConfigFolderStore.readCapped(store.configURL)) { error in
            XCTAssertTrue(error is ConfigFolderStore.FileTooLarge, "\(error)")
        }
    }

    func testAHugeFileIsNotReadIntoMemory() throws {
        // 64 GB, sparse. Reading it whole would take minutes and the memory to match.
        let huge = store.rulesDirectory.appendingPathComponent("default.json")
        try writeBigFile(huge, size: 64 << 30, start: #"{"rules": []}"#)
        let started = Date()
        XCTAssertThrowsError(try ConfigFolderStore.readCapped(huge))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testAFileWithoutASizeIsCutAtTheCap() throws {
        // A link to /dev/zero has no end; reading stops one byte past the cap.
        let url = store.rulesDirectory.appendingPathComponent("default.json")
        try fm.createSymbolicLink(at: url, withDestinationURL: URL(fileURLWithPath: "/dev/zero"))
        XCTAssertThrowsError(try ConfigFolderStore.readCapped(url)) { error in
            XCTAssertTrue(error is ConfigFolderStore.FileTooLarge, "\(error)")
        }
        store.beginLoad()
        XCTAssertEqual(store.loadRules(profile: "default").rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(try brokenBackups().count, 1, "the link is moved aside, /dev/zero is untouched")
    }

    // MARK: - Treated like a broken file

    func testATooLargeConfigIsMovedAsideAndTheDefaultsLoad() throws {
        try writeBigFile(store.configURL, size: cap + 1)
        store.beginLoad()
        XCTAssertEqual(store.loadSettings(), AppSettings(), "not read: showHUD false at its start is not used")

        XCTAssertEqual(store.errors.count, 1)
        XCTAssertTrue(store.errors[0].hasPrefix("config.json: The file is larger than 10 MB"), store.errors[0])
        XCTAssertTrue(store.errors[0].contains("Moved to backups/broken-"), store.errors[0])

        let moved = try brokenBackups()
        XCTAssertEqual(moved.count, 1)
        XCTAssertTrue(moved[0].lastPathComponent.hasSuffix("-config.json"))
        XCTAssertEqual(size(moved[0]), cap + 1, "the user's file is kept whole")
        XCTAssertEqual(try startOf(moved[0], count: 18), #"{"showHUD": false}"#)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: store.configURL)), AppSettings())

        // Kept for good: pruning backups never removes broken- files.
        for _ in 0..<25 {
            clock.advance(1)
            store.save(AppSettings())
        }
        XCTAssertEqual(try brokenBackups().count, 1)
    }

    func testATooLargeRulesFileLoadsTheDefaultRules() throws {
        try writeBigFile(store.ruleFileURL("default"), size: cap + 1, start: #"{"rules": []}"#)
        try writeBigFile(store.ruleFileURL("work"), size: cap + 1, start: #"{"rules": []}"#)
        store.beginLoad()
        XCTAssertEqual(store.loadRules(profile: "default").rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(store.loadRules(profile: "work"), RuleFile(profile: "work", rules: []))
        XCTAssertEqual(store.errors.count, 2)
        XCTAssertTrue(store.errors[0].hasPrefix("default.json: The file is larger than 10 MB"), store.errors[0])
        XCTAssertTrue(store.errors[1].hasPrefix("work.json: The file is larger than 10 MB"), store.errors[1])
        XCTAssertEqual(try brokenBackups().compactMap(size), [cap + 1, cap + 1])
    }

    func testATooLargeModuleFileLoadsTheDefaults() throws {
        let url = store.modulesDirectory.appendingPathComponent("keyboard.json")
        try writeBigFile(url, size: cap + 1, start: #"{"enabled": false}"#)
        store.beginLoad()
        XCTAssertEqual(store.loadModuleSettings(id: "keyboard"), ModuleSettings())
        XCTAssertEqual(store.errors.count, 1)
        XCTAssertEqual(try brokenBackups().count, 1)
    }

    func testTheErrorIsTranslated() throws {
        try writeBigFile(store.configURL, size: cap + 1)
        Loc.$override.withValue("de") {
            store.beginLoad()
            _ = store.loadSettings()
            XCTAssertTrue(store.errors.first?.contains("größer als 10 MB") ?? false, "\(store.errors)")
        }
    }

    // MARK: - Never lost, never overwritten

    func testAFileThatCannotBeMovedAsideIsNeverSavedOver() throws {
        let original = store.ruleFileURL("default")
        try writeBigFile(original, size: cap + 1, start: #"{"rules": []}"#)
        // backups/ is read-only, so the file cannot be moved there.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.backupsDirectory.path)

        store.beginLoad()
        let rules = store.loadRules(profile: "default")
        XCTAssertEqual(rules.rules.map(\.name), RuleFile.defaultRules.rules.map(\.name), "the defaults run for now")
        XCTAssertEqual(store.errors.count, 1)
        XCTAssertTrue(store.errors[0].contains("could not be moved to backups/, so it was left as it is"), store.errors[0])

        XCTAssertFalse(store.save(rules), "saving would replace the user's file")
        XCTAssertEqual(size(original), cap + 1)
        XCTAssertEqual(try startOf(original, count: 13), #"{"rules": []}"#)
        XCTAssertTrue(store.hasChangedOnDisk(original), "too large to compare, so it counts as changed")

        // Once it can be moved, the next load does, and saving works again.
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.backupsDirectory.path)
        store.beginLoad()
        _ = store.loadRules(profile: "default")
        XCTAssertEqual(try brokenBackups().compactMap(size), [cap + 1])
        XCTAssertTrue(store.save(rules))
    }

    func testAKeptFileTheUserRemovedIsSavedAgain() throws {
        let original = store.ruleFileURL("default")
        try writeBigFile(original, size: cap + 1, start: #"{"rules": []}"#)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.backupsDirectory.path)
        store.beginLoad()
        let rules = store.loadRules(profile: "default")
        XCTAssertFalse(store.save(rules))

        // The user deals with it: the file is gone, backups/ is still read-only.
        try fm.removeItem(at: original)
        store.beginLoad()
        _ = store.loadRules(profile: "default")
        XCTAssertTrue(fm.fileExists(atPath: original.path), "the defaults are written again")
        XCTAssertTrue(store.save(rules), "nothing left to protect")
    }

    func testMovedAsideFilesNeverOverwriteEachOther() throws {
        // config.json and rules/config.json share a name, and the clock stands still: same timestamp.
        try writeBigFile(store.configURL, size: cap + 1)
        try writeBigFile(store.ruleFileURL("config"), size: cap + 2, start: #"{"rules": []}"#)
        try writeText("{ broken", to: store.modulesDirectory.appendingPathComponent("config.json"))
        store.beginLoad()
        _ = store.loadSettings()
        _ = store.loadRules(profile: "config")
        _ = store.loadModuleSettings(id: "config")
        XCTAssertEqual(store.errors.count, 3)
        XCTAssertTrue(store.errors.allSatisfy { $0.contains("Moved to backups/broken-") }, "\(store.errors)")
        let moved = try brokenBackups()
        XCTAssertEqual(Set(moved.map(\.lastPathComponent)).count, 3)
        XCTAssertEqual(Set(moved.compactMap(size)), [cap + 1, cap + 2, 8])
    }

    func testABrokenFileThatCannotBeMovedAsideIsNotSavedOverEither() throws {
        // The same rule for every unreadable file, not only too large ones.
        let broken = "{ this is not json"
        try writeText(broken, to: store.configURL)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.backupsDirectory.path)
        store.beginLoad()
        XCTAssertEqual(store.loadSettings(), AppSettings())
        store.save(AppSettings(showHUD: false))
        XCTAssertEqual(try String(contentsOf: store.configURL, encoding: .utf8), broken)
    }

    func testAFileThatGrewTooLargeAfterItWasReadIsMovedAsideBeforeSaving() throws {
        store.beginLoad()
        _ = store.loadSettings()
        // Someone else replaces it; the watcher has not reloaded yet. Backups are copies that pruning may
        // remove, so a file this size goes to broken- instead, unread.
        clock.advance(10)
        try writeBigFile(store.configURL, size: cap + 1)
        store.save(AppSettings(showHUD: false))

        XCTAssertEqual(try brokenBackups().compactMap(size), [cap + 1])
        XCTAssertTrue(store.errors.last?.contains("larger than 10 MB") ?? false, "\(store.errors)")
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: store.configURL)).showHUD)
    }

    func testHasChangedOnDiskWithATooLargeFile() throws {
        let url = store.ruleFileURL("default")
        _ = store.loadRules(profile: "default")
        XCTAssertFalse(store.hasChangedOnDisk(url))
        try writeBigFile(url, size: cap + 1)
        XCTAssertTrue(store.hasChangedOnDisk(url))
    }

    // MARK: - The engine

    func testTheEngineShowsTheErrorAndRunsTheDefaults() throws {
        let h = EngineHarness(root: root)
        defer { h.tearDown() }
        try writeBigFile(h.store.ruleFileURL("default"), size: cap + 1, start: #"{"rules": []}"#)
        h.engine.start()
        XCTAssertTrue(h.engine.status.configError?.contains("default.json: The file is larger than 10 MB") ?? false,
                      "\(String(describing: h.engine.status.configError))")
        guard case .rules(let rules) = h.engine.execute(.listRules, from: .ui) else {
            return XCTFail("no rules")
        }
        XCTAssertEqual(rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
    }
}

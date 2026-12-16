import XCTest
import DexterityCore
@testable import DexterityEngine

final class ConfigFolderStoreTests: XCTestCase {
    private var root: URL!
    private var clock: TestClock!
    private var store: ConfigFolderStore!
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        clock = TestClock()
        store = makeStore(root: root, clock: clock)
    }

    override func tearDown() {
        store.stopWatching()
        try? fm.removeItem(at: root)
        super.tearDown()
    }

    private func backups(prefix: String) throws -> [String] {
        try fm.contentsOfDirectory(atPath: store.backupsDirectory.path)
            .filter { $0.hasPrefix(prefix) }
            .sorted()
    }

    // MARK: - First run

    func testCreatesFolderLayout() {
        for dir in [store.modulesDirectory, store.rulesDirectory, store.backupsDirectory, store.recordingsDirectory] {
            var isDirectory: ObjCBool = false
            XCTAssertTrue(fm.fileExists(atPath: dir.path, isDirectory: &isDirectory), dir.lastPathComponent)
            XCTAssertTrue(isDirectory.boolValue)
        }
    }

    func testFirstRunWritesDefaults() throws {
        store.beginLoad()
        XCTAssertEqual(store.loadSettings(), AppSettings())
        XCTAssertEqual(store.loadRules(profile: "default"), RuleFile.defaultRules.withIDs(of: store.loadRules(profile: "default")))
        XCTAssertEqual(store.loadRules(profile: "default").rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(store.loadRules(profile: "work"), RuleFile(profile: "work", rules: []))
        XCTAssertEqual(store.loadModuleSettings(id: "trackpad"), ModuleSettings())
        XCTAssertEqual(store.errors, [])

        XCTAssertTrue(fm.fileExists(atPath: store.configURL.path))
        XCTAssertTrue(fm.fileExists(atPath: store.ruleFileURL("default").path))
        XCTAssertTrue(fm.fileExists(atPath: store.ruleFileURL("work").path))
        XCTAssertTrue(fm.fileExists(atPath: store.modulesDirectory.appendingPathComponent("trackpad.json").path))

        // What was written decodes back to the same values.
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: store.configURL))
        XCTAssertEqual(settings, AppSettings())
        // Nothing existed before, so nothing was backed up.
        XCTAssertEqual(try backups(prefix: ""), [])
    }

    func testDefaultRulesAreStableAcrossLoads() {
        let first = store.loadRules(profile: "default")
        let second = makeStore(root: root, clock: clock).loadRules(profile: "default")
        XCTAssertEqual(first, second, "defaults are written once, so rule ids do not change on the next launch")
    }

    // MARK: - Broken files

    func testBrokenFileIsMovedToBackupsAndReplacedByDefaults() throws {
        let broken = "{ this is not json"
        try writeText(broken, to: store.configURL)

        store.beginLoad()
        XCTAssertEqual(store.loadSettings(), AppSettings())

        XCTAssertEqual(store.errors.count, 1)
        XCTAssertTrue(store.errors[0].hasPrefix("config.json:"), store.errors[0])
        XCTAssertTrue(store.errors[0].contains("backups/broken-"), store.errors[0])

        let moved = try backups(prefix: "broken-")
        XCTAssertEqual(moved.count, 1)
        XCTAssertTrue(moved[0].hasSuffix("-config.json"), moved[0])
        let kept = try String(contentsOf: store.backupsDirectory.appendingPathComponent(moved[0]), encoding: .utf8)
        XCTAssertEqual(kept, broken, "the user's broken file is kept as it was")

        let replaced = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: store.configURL))
        XCTAssertEqual(replaced, AppSettings())

        // The next load is clean.
        store.beginLoad()
        _ = store.loadSettings()
        XCTAssertEqual(store.errors, [])
    }

    func testBrokenRuleFileFallsBackToDefaultRules() throws {
        // Valid JSON, but a rule without its required trigger.
        try writeText(#"{"rules": [{"name": "No trigger", "actions": []}]}"#, to: store.ruleFileURL("default"))
        store.beginLoad()
        let rules = store.loadRules(profile: "default")
        XCTAssertEqual(rules.rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(store.errors.count, 1)
        XCTAssertTrue(store.errors[0].hasPrefix("default.json:"), store.errors[0])
        XCTAssertEqual(try backups(prefix: "broken-").count, 1)
    }

    // MARK: - Backups

    func testEveryWriteBacksUpThePreviousFile() throws {
        var settings = AppSettings()
        store.save(settings) // nothing to back up yet
        settings.showHUD = false
        store.save(settings)

        let made = try backups(prefix: "config-")
        XCTAssertEqual(made.count, 1)
        let backedUp = try JSONDecoder().decode(
            AppSettings.self, from: Data(contentsOf: store.backupsDirectory.appendingPathComponent(made[0]))
        )
        XCTAssertTrue(backedUp.showHUD, "the backup holds the version before the write")
    }

    func testBackupsArePrunedToTheLimit() throws {
        var settings = AppSettings()
        for i in 0..<30 {
            settings.excludedApps = ["app.\(i)"]
            store.save(settings)
            // Backup names have millisecond timestamps; keep them distinct.
            clock.advance(0.01)
        }
        let kept = try backups(prefix: "config-")
        XCTAssertEqual(kept.count, 20)

        // The newest backups survive: the last one holds the 29th write (index 28).
        let newest = try JSONDecoder().decode(
            AppSettings.self, from: Data(contentsOf: store.backupsDirectory.appendingPathComponent(kept.last!))
        )
        XCTAssertEqual(newest.excludedApps, ["app.28"])
    }

    func testPruningOneFileNeverTouchesAnotherFilesBackups() throws {
        // Profiles "work" and "work-old": backups "work-<stamp>.json" and "work-old-<stamp>.json".
        store.save(RuleFile(profile: "work-old", rules: []))
        clock.advance(0.01)
        store.save(RuleFile(profile: "work-old", rules: []))
        XCTAssertEqual(try backups(prefix: "work-old-").count, 1)

        for _ in 0..<25 {
            store.save(RuleFile(profile: "work", rules: []))
            clock.advance(0.01)
        }
        XCTAssertEqual(try backups(prefix: "work-old-").count, 1, "work-old's backup must survive pruning of work")
        let workOnly = try backups(prefix: "work-").filter { !$0.hasPrefix("work-old-") }
        XCTAssertEqual(workOnly.count, 20)
    }

    // MARK: - Lenient decoding (ADR-0004)

    func testMissingKeysDecodeToDefaults() throws {
        try writeText(#"{"showHUD": false}"#, to: store.configURL)
        try writeText("{}", to: store.modulesDirectory.appendingPathComponent("keyboard.json"))
        try writeText(
            #"{"rules": [{"trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]}]}"#,
            to: store.ruleFileURL("default")
        )

        store.beginLoad()
        let settings = store.loadSettings()
        XCTAssertFalse(settings.showHUD)
        XCTAssertEqual(settings.activeProfile, "default")
        XCTAssertEqual(settings.gestures, GestureSettings())
        XCTAssertEqual(settings.schemaVersion, ConfigSchema.currentVersion)

        XCTAssertEqual(store.loadModuleSettings(id: "keyboard"), ModuleSettings())

        let rules = store.loadRules(profile: "default")
        XCTAssertEqual(rules.profile, "default")
        XCTAssertEqual(rules.rules.count, 1)
        XCTAssertEqual(rules.rules[0].name, "Untitled")
        XCTAssertTrue(rules.rules[0].enabled)
        XCTAssertFalse(rules.rules[0].allowExternalRun)
        XCTAssertEqual(rules.rules[0].trigger, .trackpadTap(fingers: 3))
        XCTAssertEqual(rules.rules[0].actions, [.hideFrontApp])

        XCTAssertEqual(store.errors, [])
        XCTAssertEqual(try backups(prefix: "broken-"), [], "lenient files are not treated as broken")
    }

    // MARK: - Watching

    /// Fulfilled by the first callback; later ones (a second burst of file events) are harmless.
    private func callback(_ description: String) -> XCTestExpectation {
        let changed = expectation(description: description)
        changed.assertForOverFulfill = false
        return changed
    }

    func testOutsideEditTriggersWatch() throws {
        _ = store.loadSettings() // our own write
        let changed = callback("watch callback")
        store.watch { changed.fulfill() }

        clock.advance(10) // past the quiet period after our own write
        try writeText(#"{"showHUD": false}"#, to: store.configURL)
        wait(for: [changed], timeout: 10)
    }

    func testOutsideEditInSubfolderTriggersWatch() throws {
        let changed = callback("watch callback")
        store.watch { changed.fulfill() }
        try writeText(#"{"rules": []}"#, to: store.ruleFileURL("default"))
        wait(for: [changed], timeout: 10)
    }

    func testOwnWriteDoesNotTriggerWatch() {
        let changed = expectation(description: "no callback")
        changed.isInverted = true
        store.watch { changed.fulfill() }

        // The clock stands still, so however late these events arrive they are inside the quiet period.
        store.save(AppSettings(showHUD: false))
        store.save(ModuleSettings(enabled: false), id: "trackpad")
        store.save(RuleFile(profile: "default", rules: []))
        wait(for: [changed], timeout: 1.0) // 20 times the debounce
    }

    func testOutsideEditAfterOwnWriteIsSeen() throws {
        let changed = callback("watch callback")
        store.watch { changed.fulfill() }
        store.save(AppSettings(showHUD: false))
        clock.advance(10)
        try writeText(#"{"showHUD": true}"#, to: store.configURL)
        wait(for: [changed], timeout: 10)
    }

    func testStopWatchingStopsCallbacks() throws {
        let changed = expectation(description: "no callback")
        changed.isInverted = true
        store.watch { changed.fulfill() }
        store.stopWatching()
        try writeText(#"{"showHUD": false}"#, to: store.configURL)
        wait(for: [changed], timeout: 1.0)
    }

    // MARK: - Recordings

    func testSaveRecordingWritesIntoRecordingsFolder() throws {
        let recording = TouchRecording(expected: .trackpadTap(fingers: 2), frames: [
            TouchFrame(timestamp: 0, touches: [TouchPoint(id: 0, x: 0.5, y: 0.5)]),
            TouchFrame(timestamp: 0.1, touches: [])
        ])
        let url = try store.saveRecording(recording)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, store.recordingsDirectory.standardizedFileURL)
        XCTAssertTrue(url.lastPathComponent.hasSuffix(".dexterity-touches.jsonl"))
        XCTAssertEqual(try TouchRecording.decode(String(contentsOf: url, encoding: .utf8)), recording)
    }
}

private extension RuleFile {
    /// Default rules get fresh UUIDs each time they are built; copy ids to compare the rest.
    func withIDs(of other: RuleFile) -> RuleFile {
        var copy = self
        for i in copy.rules.indices where i < other.rules.count {
            copy.rules[i].id = other.rules[i].id
        }
        return copy
    }
}

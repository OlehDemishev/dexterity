import XCTest
import DexterityCore
@testable import DexterityEngine

final class ConfigFolderStoreTests: XCTestCase {
    private var root: URL!
    private var store: ConfigFolderStore!
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        root = makeTempRoot()
        store = ConfigFolderStore(root: root)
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
        let second = ConfigFolderStore(root: root).loadRules(profile: "default")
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
            Thread.sleep(forTimeInterval: 0.005)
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
        Thread.sleep(forTimeInterval: 0.005)
        store.save(RuleFile(profile: "work-old", rules: []))
        XCTAssertEqual(try backups(prefix: "work-old-").count, 1)

        for _ in 0..<25 {
            store.save(RuleFile(profile: "work", rules: []))
            Thread.sleep(forTimeInterval: 0.005)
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

    func testOutsideEditTriggersWatch() throws {
        _ = store.loadSettings() // our own write, more than a second before the edit below
        let changed = expectation(description: "watch callback")
        store.watch { changed.fulfill() }

        // The store ignores events for 1 s after its own write.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            try? writeText(#"{"showHUD": false}"#, to: self.store.configURL)
        }
        wait(for: [changed], timeout: 10)
    }

    func testOutsideEditInSubfolderTriggersWatch() throws {
        let changed = expectation(description: "watch callback")
        store.watch { changed.fulfill() }
        try writeText(#"{"rules": []}"#, to: store.ruleFileURL("default"))
        wait(for: [changed], timeout: 10)
    }

    func testOwnWriteDoesNotTriggerWatchButALaterOutsideEditDoes() throws {
        var calls = 0
        var outsideEditDone = false
        let changed = expectation(description: "watch callback after the outside edit")
        store.watch {
            calls += 1
            XCTAssertTrue(outsideEditDone, "our own write must not trigger the callback")
            changed.fulfill()
        }

        store.save(AppSettings(showHUD: false))
        store.save(ModuleSettings(enabled: false), id: "trackpad")
        store.save(RuleFile(profile: "default", rules: []))

        // Long enough for a wrongly reported own write to arrive (debounce is 0.3 s),
        // and past the 1 s quiet period, so the outside edit below must be seen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            outsideEditDone = true
            try? writeText(#"{"showHUD": true}"#, to: self.store.configURL)
        }
        wait(for: [changed], timeout: 10)
        XCTAssertEqual(calls, 1)
    }

    func testStopWatchingStopsCallbacks() throws {
        let changed = expectation(description: "no callback")
        changed.isInverted = true
        store.watch { changed.fulfill() }
        store.stopWatching()
        try writeText(#"{"showHUD": false}"#, to: store.configURL)
        wait(for: [changed], timeout: 1.5)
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

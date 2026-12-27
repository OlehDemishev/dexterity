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

    // MARK: - Unreadable options of a module (#160)

    private var keyboardURL: URL { store.modulesDirectory.appendingPathComponent("keyboard.json") }

    private func writeKeyboard(_ options: [String: String]) throws -> String {
        let text = String(decoding: try JSONEncoder().encode(ModuleSettings(options: options)), as: UTF8.self)
        try writeText(text, to: keyboardURL)
        return text
    }

    func testAnUnreadableOptionIsNamedAndTheFileIsCopiedOnce() throws {
        let keys = ["cleaningLock", "hidRemaps", "hyper", "keyPresses", "keyRemaps", "layers", "layouts", "quitProtection", "super"]
        for (n, key) in keys.enumerated() {
            // The word in it must not reach the menu.
            let text = try writeKeyboard([key: #"{"secret": [1,}"#, "note": "not JSON, and nobody's business"])
            for _ in 0..<2 {
                store.beginLoad()
                XCTAssertEqual(store.loadModuleSettings(id: "keyboard").options[key], #"{"secret": [1,}"#, "the text stays in the file")
                XCTAssertEqual(store.errors.count, 1, key)
                XCTAssertTrue(store.errors[0].hasPrefix("keyboard.json, unreadable: \(key)."), store.errors[0])
                XCTAssertFalse(store.errors[0].contains("secret"), store.errors[0])
                clock.advance(1)
            }
            let copies = try backups(prefix: "broken-")
            XCTAssertEqual(copies.count, n + 1, "\(key): one copy per content, however often it is read")
            XCTAssertTrue(store.errors[0].contains("backups/\(copies.last!)"), store.errors[0])
            XCTAssertEqual(try String(contentsOf: store.backupsDirectory.appendingPathComponent(copies.last!), encoding: .utf8), text)
        }
    }

    func testSettingsAreSavedOverAnUnreadableOptionOnlyAfterTheCopy() throws {
        let text = try writeKeyboard(["layers": "[", "hyper": "7"])
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.backupsDirectory.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.backupsDirectory.path) }
        store.beginLoad()
        var settings = store.loadModuleSettings(id: "keyboard")
        XCTAssertEqual(store.errors.count, 1)
        XCTAssertTrue(store.errors[0].hasPrefix("keyboard.json, unreadable: hyper, layers."), store.errors[0])
        XCTAssertTrue(store.errors[0].contains("not saved over"), store.errors[0])
        LayerSettings().write(into: &settings)
        XCTAssertFalse(store.save(settings, id: "keyboard"))
        XCTAssertEqual(try String(contentsOf: keyboardURL, encoding: .utf8), text)

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.backupsDirectory.path)
        store.beginLoad()
        _ = store.loadModuleSettings(id: "keyboard")
        for _ in 0..<30 {
            XCTAssertTrue(store.save(settings, id: "keyboard"))
            clock.advance(60)
        }
        let copies = try backups(prefix: "broken-")
        XCTAssertEqual(copies.count, 1, "pruning never removes it")
        XCTAssertEqual(try String(contentsOf: store.backupsDirectory.appendingPathComponent(copies[0]), encoding: .utf8), text)
    }

    func testReadableAndUnknownOptionsAreNoProblem() throws {
        var settings = ModuleSettings(options: ["note": "["])
        LayerSettings(holdTime: 0.3).write(into: &settings)
        KeyPressSettings(holdTime: 0.3).write(into: &settings)
        QuitProtectionSettings(quit: .hold).write(into: &settings)
        CleaningLockSettings(minutes: 5).write(into: &settings)
        settings.options["keyRemaps"] = #"[{"no": "remap"}]"#
        _ = try writeKeyboard(settings.options)
        store.beginLoad()
        XCTAssertEqual(store.loadModuleSettings(id: "keyboard").options.count, 6)
        XCTAssertEqual(store.errors, [])
        XCTAssertEqual(try backups(prefix: "broken-"), [])
    }

    func testBrokenRuleFileFallsBackToDefaultRules() throws {
        // Valid JSON, but no usable structure: `rules` is not a list. (A single unreadable rule no longer
        // breaks the file, #21: see testUnreadableRuleIsSkippedNotTheWholeFile.)
        try writeText(#"{"rules": {"name": "No trigger", "actions": []}}"#, to: store.ruleFileURL("default"))
        store.beginLoad()
        let rules = store.loadRules(profile: "default")
        XCTAssertEqual(rules.rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(store.errors.count, 1)
        XCTAssertTrue(store.errors[0].hasPrefix("default.json:"), store.errors[0])
        XCTAssertEqual(try backups(prefix: "broken-").count, 1)
    }

    // MARK: - Unreadable rules (#21)

    private let mixedRules = #"""
    {"schemaVersion": 1, "profile": "default", "rules": [
      {"name": "Mine", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]},
      {"name": "No trigger", "actions": []},
      {"name": "Future", "trigger": {"trackpadTap": {"fingers": 4, "zone": "middle"}}, "actions": [{"quitFrontApp": {}}]}
    ]}
    """#

    private func savedRuleNames(_ profile: String = "default") throws -> [String?] {
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: store.ruleFileURL(profile))) as? [String: Any]
        return (saved?["rules"] as? [[String: Any]] ?? []).map { $0["name"] as? String }
    }

    func testUnreadableRuleIsSkippedNotTheWholeFile() throws {
        // The input that used to reset the whole file to the defaults.
        try writeText(mixedRules, to: store.ruleFileURL("default"))
        store.beginLoad()
        let loaded = store.loadRules(profile: "default")
        XCTAssertEqual(loaded.rules.map(\.name), ["Mine"], "the user's rule works, no defaults come back")
        XCTAssertEqual(loaded.unreadableRules.map(\.summary), [
            "Rule 2 “No trigger”: trigger: missing",
            "Rule 3 “Future”: trigger.trackpadTap.zone: unknown or invalid value"
        ])
        XCTAssertEqual(store.errors, [], "not a broken file")
        XCTAssertEqual(try backups(prefix: ""), [], "nothing moved, nothing written on load")
        XCTAssertEqual(try String(contentsOf: store.ruleFileURL("default"), encoding: .utf8), mixedRules)
    }

    func testSavingKeepsUnreadableRulesInPlace() throws {
        try writeText(mixedRules, to: store.ruleFileURL("default"))
        var loaded = store.loadRules(profile: "default")
        loaded.rules.append(Rule(name: "Added", trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp]))
        store.save(loaded)
        XCTAssertEqual(try savedRuleNames(), ["Mine", "No trigger", "Future", "Added"])

        // The next load sees the same thing, and saving again changes nothing.
        let reloaded = store.loadRules(profile: "default")
        XCTAssertEqual(reloaded.rules.map(\.name), ["Mine", "Added"])
        XCTAssertEqual(reloaded.unreadableRules.map(\.name), ["No trigger", "Future"])
        let before = try Data(contentsOf: store.ruleFileURL("default"))
        store.save(reloaded)
        XCTAssertEqual(try Data(contentsOf: store.ruleFileURL("default")), before)
    }

    func testANumberNoTypeCanHoldBreaksOnlyItsRule() throws {
        // JSONSerialization rejects 1e400 for the whole file; the store must not use it to read the version.
        let text = mixedRules.replacingOccurrences(of: #"{"name": "No trigger", "actions": []}"#,
                                                   with: #"{"name": "Huge", "actions": [{"delay": {"seconds": 1e400}}]}"#)
        try writeText(text, to: store.ruleFileURL("default"))
        store.beginLoad()
        let loaded = store.loadRules(profile: "default")
        XCTAssertEqual(loaded.rules.map(\.name), ["Mine"])
        XCTAssertEqual(loaded.unreadableRules.map(\.name), ["Huge", "Future"])
        XCTAssertEqual(store.errors, [])
        XCTAssertEqual(try backups(prefix: "broken-"), [])

        // Saving writes the rule it cannot hold as a value back as its text (#137).
        store.save(loaded)
        let saved = try String(contentsOf: store.ruleFileURL("default"), encoding: .utf8)
        XCTAssertTrue(saved.contains(#"{"name": "Huge", "actions": [{"delay": {"seconds": 1e400}}]}"#), saved)
        let again = store.loadRules(profile: "default")
        XCTAssertEqual(again.unreadableRules.map(\.name), ["Huge", "Future"])
        XCTAssertEqual(again.rules.map(\.name), ["Mine"])
        let backup = try backups(prefix: "default-")
        XCTAssertEqual(backup.count, 1)
        XCTAssertEqual(try String(contentsOf: store.backupsDirectory.appendingPathComponent(backup[0]), encoding: .utf8), text)
    }

    /// A number too large in a key this version does not know (#137): the rule is unreadable, and it is kept byte for byte
    /// through saves, among rules that work, until the user deletes it.
    func testARuleWithAHugeNumberInAnUnknownKeyIsKeptAsWritten() throws {
        let huge = """
        {"name":   "Far [a] \\" }, {",
           "trigger": {"trackpadTap": {"fingers": 4}},
           "x": {"deep": [1, -1e999, "]}"]}, "actions": [{"hideFrontApp": {}}]}
        """
        let good = #"{"name": "Good", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": [{"hideFrontApp": {}}]}"#
        try writeText(#"{"schemaVersion": 1, "profile": "default", "r\u0075les": [\#(huge), \#(good)], "note": 1e999}"#,
                      to: store.ruleFileURL("default"))
        store.beginLoad()
        var loaded = store.loadRules(profile: "default")
        XCTAssertEqual(loaded.rules.map(\.name), ["Good"])
        XCTAssertEqual(loaded.unreadableRules.count, 1)
        XCTAssertEqual(store.errors, [])

        for added in ["One", "Two"] {
            loaded.rules.append(Rule(name: added, trigger: .trackpadTap(fingers: 2), actions: [.hideFrontApp]))
            XCTAssertTrue(store.save(loaded))
            let text = try String(contentsOf: store.ruleFileURL("default"), encoding: .utf8)
            XCTAssertTrue(text.contains(huge), text)
            loaded = store.loadRules(profile: "default")
            XCTAssertEqual(loaded.unreadableRules.count, 1)
        }
        XCTAssertEqual(loaded.rules.map(\.name), ["Good", "One", "Two"])
        XCTAssertEqual(store.errors, [])
        XCTAssertEqual(try backups(prefix: "broken-"), [])

        let kept = try XCTUnwrap(loaded.unreadableRules.first)
        XCTAssertEqual(UnreadableRuleDisplay.json(kept)?.text, huge)
        XCTAssertFalse(kept.reason.contains("left out"), kept.reason)
        XCTAssertTrue(loaded.removeUnreadableRule(kept.id))
        XCTAssertTrue(store.save(loaded))
        XCTAssertEqual(store.loadRules(profile: "default").unreadableRules, [])
    }

    func testNewerSchemaVersionIsReadAsIsAndKept() throws {
        // A file from a newer version is not migrated (there is no way down): it is read with today's
        // types, rule by rule, and its schemaVersion is written back unchanged.
        try writeText(mixedRules.replacingOccurrences(of: #""schemaVersion": 1"#, with: #""schemaVersion": 2"#),
                      to: store.ruleFileURL("default"))
        store.beginLoad()
        let loaded = store.loadRules(profile: "default")
        XCTAssertEqual(loaded.schemaVersion, 2)
        XCTAssertEqual(loaded.rules.map(\.name), ["Mine"])
        XCTAssertEqual(loaded.unreadableRules.count, 2)
        XCTAssertEqual(store.errors, [])
        store.save(loaded)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: store.ruleFileURL("default"))) as? [String: Any]
        XCTAssertEqual(saved?["schemaVersion"] as? Int, 2)
        XCTAssertEqual(try savedRuleNames(), ["Mine", "No trigger", "Future"])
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

    /// The app each backup of config.json holds, oldest first.
    private func backedUpApps() throws -> [String] {
        try backups(prefix: "config-").map { name in
            let data = try Data(contentsOf: store.backupsDirectory.appendingPathComponent(name))
            return try JSONDecoder().decode(AppSettings.self, from: data).excludedApps.first ?? ""
        }
    }

    private func save(_ app: String, then seconds: TimeInterval) {
        var settings = AppSettings()
        settings.excludedApps = [app]
        store.save(settings)
        clock.advance(seconds)
    }

    /// #159: dragging a slider saves at every step.
    func testABurstOfSavesKeepsTheOlderBackupsAndWhatItBeganWith() throws {
        for day in 0..<21 { save("day.\(day)", then: 86_400) }
        XCTAssertEqual(try backedUpApps(), (0..<20).map { "day.\($0)" })
        for step in 0..<200 { save("step.\(step)", then: 0.05) }
        // Two make room: for the state before the drag and for the newest one.
        XCTAssertEqual(try backedUpApps(), (2..<21).map { "day.\($0)" } + ["step.198"])
        for step in 0..<200 { save("next.\(step)", then: 0.05) }
        XCTAssertTrue(try backedUpApps().contains("day.20"), "a second drag right after belongs to the same burst")
        XCTAssertEqual(try backups(prefix: "config-").count, 20)
    }

    func testSavesFurtherApartArePrunedOldestFirst() throws {
        for i in 0..<30 { save("app.\(i)", then: ConfigFolderStore.backupBurst) }
        XCTAssertEqual(try backedUpApps(), (9..<29).map { "app.\($0)" })
    }

    /// The names are local time: in autumn, or after a flight, new backups sort before older ones.
    func testTheBackupJustMadeStaysAlsoAfterTheClockWentBack() throws {
        for (name, back) in [("an hour", 3_600.0), ("before every backup", 40 * 86_400)] {
            for day in 0..<25 { save("day.\(day)", then: 86_400) }
            clock.advance(-back)
            for step in 0..<40 {
                save("step.\(step)", then: 0.05)
                if step > 0 { XCTAssertTrue(try backedUpApps().contains("step.\(step - 1)"), "\(name), step \(step)") }
            }
            XCTAssertEqual(try backups(prefix: "config-").count, 20)
        }
    }

    func testALongBurstKeepsAStateFromTimeToTime() throws {
        for step in 0..<1200 { save("step.\(step)", then: 0.05) }
        let kept = try backedUpApps()
        XCTAssertEqual(kept.first, "step.0")
        XCTAssertEqual(kept.last, "step.1198")
        XCTAssertEqual(kept.count, 20)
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

// MARK: - Outside edits not reloaded yet (#26)

extension ConfigFolderStoreTests {
    func testHasChangedOnDiskSeesOnlyOtherWriters() throws {
        let url = store.ruleFileURL("default")
        XCTAssertFalse(store.hasChangedOnDisk(url), "nothing known, nothing there")
        try writeText(#"{"rules": []}"#, to: url)
        XCTAssertTrue(store.hasChangedOnDisk(url), "created by someone else")
        try fm.removeItem(at: url)
        _ = store.loadRules(profile: "default")
        XCTAssertFalse(store.hasChangedOnDisk(url), "as written on first run")

        store.save(RuleFile(profile: "default", rules: []))
        XCTAssertFalse(store.hasChangedOnDisk(url), "our own write")

        try writeText(#"{"rules": []}"#, to: url)
        XCTAssertTrue(store.hasChangedOnDisk(url), "someone else's write, same meaning, other bytes")
        _ = store.loadRules(profile: "default")
        XCTAssertFalse(store.hasChangedOnDisk(url), "read again")

        try fm.removeItem(at: url)
        XCTAssertTrue(store.hasChangedOnDisk(url), "removed")
    }

    /// work.json made by copying default.json still says "default" inside. Saving it must not overwrite
    /// the default profile.
    func testAProfileIsNamedByItsFile() throws {
        try writeText(#"{"profile": "default", "rules": []}"#, to: store.ruleFileURL("default"))
        try writeText(#"{"profile": "default", "rules": [{"name": "Work", "trigger": {"trackpadTap": {"fingers": 3}}, "actions": []}]}"#,
                      to: store.ruleFileURL("work"))
        let before = try Data(contentsOf: store.ruleFileURL("default"))
        let work = store.loadRules(profile: "work")
        XCTAssertEqual(work.profile, "work")
        XCTAssertTrue(store.save(work))
        XCTAssertEqual(try Data(contentsOf: store.ruleFileURL("default")), before)
        XCTAssertEqual(store.loadRules(profile: "work").rules.map(\.name), ["Work"])
    }
}

import XCTest
import DexterityCore
@testable import DexterityEngine

/// The self-audit attack on the engine (#11, docs/SECURITY-AUDIT.md): hostile config files, transports
/// that try to run code, key presses that must never show, and log lines built from file text.
/// Config lives in a temp folder only.
final class SecurityAttackEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let fm = FileManager.default

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(configJSON: String? = nil, rulesJSON: String? = nil) throws {
        h = EngineHarness()
        if let configJSON { try writeText(configJSON, to: h.store.configURL) }
        if let rulesJSON { try writeText(rulesJSON, to: h.store.ruleFileURL("default")) }
        engine.start()
    }

    /// Every file under `url`, relative to it.
    private func files(under url: URL) -> Set<String> {
        let found = fm.enumerator(atPath: url.path)?.compactMap { $0 as? String } ?? []
        return Set(found)
    }

    // MARK: - Hostile config files

    func testAProfileNameCannotReadOrWriteOutsideTheRulesFolder() throws {
        let outside = makeTempRoot()
        defer { try? fm.removeItem(at: outside) }
        // Canary rules files where the hostile names point: they must never be read.
        let canary = #"{"rules": [{"name": "canary", "trigger": {"trackpadTap": {"fingers": 5}}, "actions": [{"hideFrontApp": {}}]}]}"#
        try writeText(canary, to: outside.appendingPathComponent("escape.json"))
        try writeText(canary, to: outside.appendingPathComponent("abs.json"))
        let planted = files(under: outside)

        for name in ["../../\(outside.lastPathComponent)/escape", outside.appendingPathComponent("abs").path, "..", " work"] {
            h?.tearDown()
            let profile = try XCTUnwrap(String(data: JSONEncoder().encode(name), encoding: .utf8))
            try start(configJSON: #"{"schemaVersion": 1, "activeProfile": \#(profile)}"#)

            // The default profile's rules are used; the name is kept as the user wrote it.
            XCTAssertEqual(engine.ruleFile.profile, "default", name)
            XCTAssertFalse(engine.ruleFile.rules.contains { $0.name == "canary" }, "a rules file outside rules/ was read for \(name)")
            XCTAssertEqual(engine.settings.activeProfile, name)
            XCTAssertEqual(engine.store.ruleFileURL(name), engine.store.ruleFileURL("default"))
            XCTAssertTrue(engine.status.configError?.contains("activeProfile is not a valid profile name") == true, name)
            XCTAssertFalse(engine.status.configError?.contains(name) == true, "the value from the file is not repeated")

            // An unrelated settings save keeps the user's value instead of writing "default".
            engine.execute(.updateGestureSettings(settings: GestureSettings()), from: .ui)
            let saved = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: h.store.configURL))
            XCTAssertEqual(saved.activeProfile, name)

            // Saving rules under the bad name is refused, never redirected to another profile's file.
            let before = try Data(contentsOf: h.store.ruleFileURL("default"))
            XCTAssertFalse(h.store.save(RuleFile(profile: name, rules: [])), name)
            XCTAssertEqual(try Data(contentsOf: h.store.ruleFileURL("default")), before, name)

            // The editor's save goes to the profile in use, the default one.
            engine.execute(.upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp])), from: .ui)
            XCTAssertEqual(files(under: outside), planted, "a file was written outside the config folder for \(name)")
            XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: h.store.rulesDirectory.path)), ["default.json"], name)
        }
    }

    func testDeeplyNestedJSONNeverCrashesAndIsKeptInBackups() throws {
        let deep = String(repeating: "[", count: 200_000) + String(repeating: "]", count: 200_000)
        try start(configJSON: #"{"activeProfile": "default", "excludedApps": \#(deep)}"#,
                  rulesJSON: #"{"rules": [{"trigger": \#(deep), "actions": []}]}"#)
        XCTAssertEqual(engine.settings, AppSettings(crashReportsShownUntil: engine.settings.crashReportsShownUntil))
        // Too deep to parse at all: both files are broken in the ADR-0004 sense, kept in backups/, and the
        // defaults are used. Nothing from the files runs.
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(engine.ruleFile.unreadableRules, [])
        let backups = try fm.contentsOfDirectory(atPath: h.store.backupsDirectory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("broken-") && $0.hasSuffix("-config.json") }, "\(backups)")
        XCTAssertTrue(backups.contains { $0.hasPrefix("broken-") && $0.hasSuffix("-default.json") }, "\(backups)")
    }

    func testRulesFromAFileNeverRunCodeOverHTTPOrLinks() throws {
        // Two of them are open to links (`allowExternalRun`): HTTP must still refuse them because they run
        // code, which for "program" only holds since a `file:` link counts as code (F4).
        let rules = """
        {"schemaVersion": 1, "rules": [
          {"name": "shell", "trigger": {"trackpadTap": {"fingers": 4}}, "allowExternalRun": false,
           "actions": [{"runShell": {"command": "touch /tmp/dexterity-must-not-exist"}}]},
          {"name": "program", "trigger": {"trackpadTap": {"fingers": 5}}, "allowExternalRun": false,
           "actions": [{"openURL": {"url": "file:///System/Applications/Calculator.app"}}]},
          {"name": "open shell", "trigger": {"trackpadTap": {"fingers": 3}}, "allowExternalRun": true,
           "actions": [{"runShell": {"command": "touch /tmp/dexterity-must-not-exist"}}]},
          {"name": "open program", "trigger": {"trackpadSwipe": {"fingers": 3, "direction": "up"}}, "allowExternalRun": true,
           "actions": [{"openURL": {"url": "file:///System/Applications/Calculator.app"}}]}
        ]}
        """
        try start(rulesJSON: rules)
        XCTAssertEqual(engine.ruleFile.rules.map(\.name), ["shell", "program", "open shell", "open program"])
        for name in ["shell", "program", "open shell", "open program"] {
            guard case .denied = engine.execute(.runRule(name: name), from: .http) else {
                return XCTFail("http ran “\(name)”")
            }
        }
        for name in ["shell", "program"] {
            guard case .denied = engine.execute(.runRule(name: name), from: .url) else {
                return XCTFail("a link ran “\(name)”, which is not open to links")
            }
        }
        for action in [Action.runShell(command: "true"), .openURL(url: "file:///tmp/x.command"), .runAppleScript(source: "beep")] {
            guard case .denied = engine.execute(.runActions(actions: [action]), from: .http) else {
                return XCTFail("http ran \(action.title)")
            }
        }
        // Wait for the actions queue: nothing may have been handed to a handler.
        let done = h.handler.expectation(for: .openApp(bundleID: "test.sentinel"), in: self)
        engine.execute(.runActions(actions: [.openApp(bundleID: "test.sentinel")]), from: .ui)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(h.handler.take(), [.openApp(bundleID: "test.sentinel")])
    }

    // MARK: - Keyboard privacy (ADR-0015)

    func testAnUnmatchedKeyPressIsNeverShownEvenIfAModuleAsksForIt() throws {
        try start()
        let before = engine.status.lastEvent
        var published: [String] = []
        engine.onStatusChange = { published.append($0.lastEvent) }
        let secret = Trigger.keyboardShortcut(combo: KeyCombo(key: "q", modifiers: []))
        XCTAssertEqual(h.keyboard.context?.fire(secret, reportUnmatched: true), false)
        XCTAssertEqual(h.keyboard.context?.fire(secret), false)
        // Let queued main-thread work run.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(engine.status.lastEvent, before)
        XCTAssertFalse(published.contains { $0.contains(secret.title) }, "\(published)")

        // A trackpad gesture is not a key press: it is still shown (#4).
        let gesture = Trigger.trackpadSwipe(fingers: 4, direction: .left)
        XCTAssertEqual(h.trackpad.context?.fire(gesture), false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(engine.status.lastEvent, gesture.title)
    }

    // MARK: - Logs

    func testLoggingTextWithFormatSpecifiersIsSafe() {
        // With NSLog(text) these would read random memory; through dexLog they are plain text.
        dexLog("Dexterity: security audit test %@ %s %d %n %x %p %%")
    }

    /// NSLog reads its first argument as a format, so text from rules, files or errors could become it.
    /// Strict on purpose: no `NSLog` or `NSLogv` anywhere in Kit or the app, comments included, except in
    /// `Core/Log.swift`, which logs with a fixed "%@" (`dexLog`).
    func testNSLogIsOnlyUsedByDexLog() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let roots = [kit.appendingPathComponent("Sources"), kit.deletingLastPathComponent().appendingPathComponent("App/Sources")]
        let allowed = kit.appendingPathComponent("Sources/DexterityEngine/Core/Log.swift").standardizedFileURL.path
        var checked = 0
        for root in roots {
            for case let path as String in fm.enumerator(atPath: root.path) ?? NSEnumerator() where path.hasSuffix(".swift") {
                let file = root.appendingPathComponent(path).standardizedFileURL
                checked += 1
                guard file.path != allowed else { continue }
                let source = try String(contentsOf: file, encoding: .utf8)
                XCTAssertNil(source.range(of: "NSLog"), "\(file.path): use dexLog, never NSLog")
            }
        }
        XCTAssertGreaterThan(checked, 40, "the sources were not found from \(#filePath)")
    }
}

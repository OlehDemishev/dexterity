import XCTest
import DexterityCore
@testable import DexterityEngine

/// Engine.execute end to end, with fake modules and handlers and the config in a temp folder.
/// XCTest runs these on the main thread, as the engine requires.
final class EngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }

    private let shell: Action = .runShell(command: "echo never-run-for-real")
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        engine.start()
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func rule(
        _ name: String,
        trigger: Trigger = .trackpadSwipe(fingers: 3, direction: .up),
        actions: [Action] = [.hideFrontApp],
        allowExternalRun: Bool = false
    ) -> Rule {
        Rule(name: name, trigger: trigger, actions: actions, allowExternalRun: allowExternalRun)
    }

    private func rules() -> [Rule] {
        guard case .rules(let rules) = engine.execute(.listRules, from: .ui) else {
            XCTFail("listRules did not return rules")
            return []
        }
        return rules
    }

    private func status() -> EngineStatus {
        guard case .status(let status) = engine.execute(.getStatus, from: .ui) else {
            XCTFail("getStatus did not return status")
            return EngineStatus()
        }
        return status
    }

    private func modules() -> [ModuleInfo] {
        guard case .modules(let modules) = engine.execute(.listModules, from: .ui) else {
            XCTFail("listModules did not return modules")
            return []
        }
        return modules
    }

    private func rulesOnDisk() throws -> RuleFile {
        try JSONDecoder().decode(RuleFile.self, from: Data(contentsOf: h.store.ruleFileURL("default")))
    }

    /// Waits until everything queued before it has run: actions run in order on one serial queue.
    /// Returns what the handler performed since the last drain, without the sentinel.
    private func drainActions() -> [Action] {
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        return h.handler.take().filter { $0 != sentinel }
    }

    // MARK: - Start

    func testStartLoadsDefaultsAndStartsEnabledModules() {
        XCTAssertEqual(rules().map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertTrue(h.trackpad.isRunning)
        XCTAssertTrue(h.keyboard.isRunning)
        XCTAssertTrue(h.windows.isRunning)
        XCTAssertEqual(h.trackpad.lastIndex?.rules.map(\.name), RuleFile.defaultRules.rules.map(\.name))
        XCTAssertEqual(h.permissions.requests, 0, "trusted: no Accessibility prompt")
        XCTAssertNil(status().configError)
    }

    func testStartWithoutAccessibilityAsksThroughTheSeam() {
        let untrusted = EngineHarness(accessibilityTrusted: false)
        defer { untrusted.tearDown() }
        untrusted.engine.start()
        XCTAssertEqual(untrusted.permissions.requests, 1)
        guard case .status(let status) = untrusted.engine.execute(.getStatus, from: .ui) else {
            return XCTFail("no status")
        }
        XCTAssertFalse(status.accessibilityGranted)
    }

    func testStartReportsConfigErrors() throws {
        let broken = EngineHarness()
        defer { broken.tearDown() }
        try writeText("not json", to: broken.store.configURL)
        broken.engine.start()
        guard case .status(let status) = broken.engine.execute(.getStatus, from: .ui) else {
            return XCTFail("no status")
        }
        XCTAssertNotNil(status.configError)
        XCTAssertTrue(status.configError?.contains("config.json") ?? false)
    }

    func testDisabledModuleIsNotStarted() throws {
        let harness = EngineHarness()
        defer { harness.tearDown() }
        harness.store.save(ModuleSettings(enabled: false), id: "keyboard")
        harness.engine.start()
        XCTAssertFalse(harness.keyboard.isRunning)
        XCTAssertTrue(harness.trackpad.isRunning)
    }

    // MARK: - Read commands

    func testGetStatus() {
        let s = status()
        XCTAssertTrue(s.accessibilityGranted)
        XCTAssertEqual(s.trackpadDevices, 2)
        XCTAssertTrue(s.keyboardTapActive)
        XCTAssertFalse(s.paused)
        XCTAssertFalse(s.recordingTouches)
    }

    func testListRules() {
        XCTAssertEqual(rules(), h.engine.ruleFile.rules)
        XCTAssertEqual(rules().count, RuleFile.defaultRules.rules.count)
    }

    func testListModules() {
        XCTAssertEqual(modules(), [
            ModuleInfo(id: "trackpad", title: "Trackpad", enabled: true, running: true, missingPermissions: []),
            ModuleInfo(id: "keyboard", title: "Keyboard", enabled: true, running: true, missingPermissions: []),
            ModuleInfo(id: "windows", title: "Windows", enabled: true, running: true, missingPermissions: [])
        ])
    }

    // MARK: - Run commands

    func testRunRuleRunsItsActions() {
        let r = rule("Hide", actions: [.hideFrontApp, .closeFrontWindow])
        XCTAssertEqual(engine.execute(.upsertRule(rule: r), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.runRule(name: "Hide"), from: .ui), .ok)
        XCTAssertEqual(drainActions(), [.hideFrontApp, .closeFrontWindow])
    }

    func testRunMissingRuleFails() {
        XCTAssertEqual(engine.execute(.runRule(name: "Nope"), from: .ui), .failed(message: "No rule named “Nope”"))
        XCTAssertEqual(drainActions(), [])
    }

    func testRunActions() {
        XCTAssertEqual(engine.execute(.runActions(actions: [.hideFrontApp, .delay(seconds: 0.01), .closeFrontWindow]), from: .ui), .ok)
        XCTAssertEqual(drainActions(), [.hideFrontApp, .closeFrontWindow], "delay is handled by the executor itself")
    }

    func testShowHUDActionReachesTheApp() {
        let shown = expectation(description: "HUD")
        engine.onShowHUD = { text in
            XCTAssertEqual(text, "Hello")
            XCTAssertTrue(Thread.isMainThread)
            shown.fulfill()
        }
        XCTAssertEqual(engine.execute(.runActions(actions: [.showHUD(text: "Hello")]), from: .ui), .ok)
        wait(for: [shown], timeout: 10)
    }

    // MARK: - Modify commands

    func testUpsertRuleAppendsSavesAndRebuildsIndex() throws {
        let trigger = Trigger.trackpadSwipe(fingers: 3, direction: .left)
        let r = rule("Swipe left", trigger: trigger, actions: [.hideFrontApp])
        XCTAssertEqual(engine.execute(.upsertRule(rule: r), from: .ui), .ok)

        XCTAssertEqual(rules().last, r)
        XCTAssertEqual(try rulesOnDisk().rules.last, r, "saved to rules/default.json")
        XCTAssertEqual(h.trackpad.lastIndex?.match(trigger, frontBundleID: nil)?.id, r.id, "index rebuilt and pushed to modules")
        XCTAssertTrue(h.trackpad.lastIndex?.activeTriggers(forModule: "trackpad").contains(trigger) ?? false)

        // The trigger fires through the new index.
        XCTAssertEqual(h.trackpad.context?.fire(trigger), true)
        XCTAssertEqual(drainActions(), [.hideFrontApp])
    }

    func testUpsertRuleReplacesById() throws {
        var r = rule("First")
        engine.execute(.upsertRule(rule: r), from: .ui)
        let count = rules().count
        r.name = "Renamed"
        r.actions = [.closeFrontWindow]
        XCTAssertEqual(engine.execute(.upsertRule(rule: r), from: .ui), .ok)

        XCTAssertEqual(rules().count, count)
        XCTAssertEqual(rules().first(where: { $0.id == r.id }), r)
        XCTAssertEqual(try rulesOnDisk().rules.first(where: { $0.id == r.id }), r)
        XCTAssertEqual(h.trackpad.lastIndex?.match(r.trigger, frontBundleID: nil)?.name, "Renamed")
    }

    func testDeleteRule() throws {
        let r = rule("Doomed")
        engine.execute(.upsertRule(rule: r), from: .ui)
        XCTAssertEqual(engine.execute(.deleteRule(id: r.id), from: .ui), .ok)

        XCTAssertFalse(rules().contains(where: { $0.id == r.id }))
        XCTAssertFalse(try rulesOnDisk().rules.contains(where: { $0.id == r.id }))
        XCTAssertNil(h.trackpad.lastIndex?.match(r.trigger, frontBundleID: nil))
        XCTAssertEqual(h.trackpad.context?.fire(r.trigger), false)
    }

    func testDeleteUnknownRuleChangesNothing() throws {
        let before = rules()
        XCTAssertEqual(engine.execute(.deleteRule(id: UUID()), from: .ui), .ok)
        XCTAssertEqual(rules(), before)
        XCTAssertEqual(try rulesOnDisk().rules, before)
    }

    func testSetRuleEnabled() throws {
        let r = rule("Toggle")
        engine.execute(.upsertRule(rule: r), from: .ui)
        XCTAssertEqual(engine.execute(.setRuleEnabled(id: r.id, enabled: false), from: .ui), .ok)

        XCTAssertEqual(rules().first(where: { $0.id == r.id })?.enabled, false)
        XCTAssertEqual(try rulesOnDisk().rules.first(where: { $0.id == r.id })?.enabled, false)
        XCTAssertNil(h.trackpad.lastIndex?.match(r.trigger, frontBundleID: nil))

        XCTAssertEqual(engine.execute(.setRuleEnabled(id: r.id, enabled: true), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.lastIndex?.match(r.trigger, frontBundleID: nil)?.id, r.id)
    }

    func testSetRuleEnabledUnknownFails() {
        XCTAssertEqual(engine.execute(.setRuleEnabled(id: UUID(), enabled: false), from: .ui), .failed(message: "No such rule"))
    }

    func testSetModuleEnabled() throws {
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertFalse(h.keyboard.isRunning)
        XCTAssertEqual(modules().first(where: { $0.id == "keyboard" })?.enabled, false)
        XCTAssertEqual(h.store.loadModuleSettings(id: "keyboard").enabled, false, "saved to modules/keyboard.json")

        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true), from: .ui), .ok)
        XCTAssertTrue(h.keyboard.isRunning)
        XCTAssertEqual(h.keyboard.startCount, 2)
        XCTAssertNotNil(h.keyboard.lastIndex, "a restarted module gets the current index")
        XCTAssertEqual(h.store.loadModuleSettings(id: "keyboard").enabled, true)
    }

    func testSetModuleEnabledUnknownFails() {
        XCTAssertEqual(
            engine.execute(.setModuleEnabled(moduleID: "nope", enabled: true), from: .ui),
            .failed(message: "No module “nope”")
        )
    }

    func testUpdateGestureSettings() throws {
        let gestures = GestureSettings(tapMaxDuration: 0.5, invertY: true)
        XCTAssertEqual(engine.execute(.updateGestureSettings(settings: gestures), from: .ui), .ok)
        XCTAssertEqual(engine.settings.gestures, gestures)
        XCTAssertEqual(h.trackpad.lastSettings?.gestures, gestures, "modules get the new thresholds")
        let onDisk = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: h.store.configURL))
        XCTAssertEqual(onDisk.gestures, gestures)
    }

    func testSetPausedStopsFiring() {
        let r = rule("Paused rule")
        engine.execute(.upsertRule(rule: r), from: .ui)

        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertTrue(status().paused)
        XCTAssertEqual(h.trackpad.context?.fire(r.trigger), false)

        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertFalse(status().paused)
        XCTAssertEqual(h.trackpad.context?.fire(r.trigger), true)
        XCTAssertEqual(drainActions(), [.hideFrontApp])
    }

    func testReloadConfigPicksUpEditedFiles() throws {
        let r = rule("From a text editor")
        try writeText(
            String(decoding: JSONEncoder().encode(RuleFile(profile: "default", rules: [r])), as: UTF8.self),
            to: h.store.ruleFileURL("default")
        )
        h.store.save(ModuleSettings(enabled: false), id: "windows")

        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(rules(), [r])
        XCTAssertEqual(h.trackpad.lastIndex?.match(r.trigger, frontBundleID: nil)?.id, r.id)
        XCTAssertFalse(h.windows.isRunning, "modules follow the enabled flag in the files")
    }

    func testOutsideEditReloadsThroughTheWatcher() throws {
        let r = rule("Written by an agent")
        let data = try JSONEncoder().encode(RuleFile(profile: "default", rules: [r]))
        let reloaded = expectation(description: "rules reloaded")
        reloaded.assertForOverFulfill = false
        // Weak engine: a late callback after tearDown must not touch the harness.
        engine.onStatusChange = { [weak engine] _ in
            if engine?.ruleFile.rules == [r] { reloaded.fulfill() }
        }
        h.clock.advance(10) // past the quiet period after the engine's own writes at start
        try data.write(to: h.store.ruleFileURL("default"), options: .atomic)
        wait(for: [reloaded], timeout: 10)
    }

    func testTouchRecording() throws {
        XCTAssertEqual(engine.execute(.startTouchRecording(label: "tap"), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.recordingLabel, .some("tap"))
        XCTAssertTrue(status().recordingTouches)

        let recording = TouchRecording(expected: nil, note: "tap", frames: [
            TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.2, y: 0.3)])
        ])
        h.trackpad.recordingToReturn = recording
        guard case .recordingSaved(let path) = engine.execute(.stopTouchRecording, from: .ui) else {
            return XCTFail("recording not saved")
        }
        XCTAssertFalse(status().recordingTouches)
        XCTAssertTrue(path.hasPrefix(h.store.recordingsDirectory.path), path)
        XCTAssertEqual(try TouchRecording.decode(String(contentsOfFile: path, encoding: .utf8)), recording)
    }

    func testStopTouchRecordingWithNothingRecordedFails() {
        engine.execute(.startTouchRecording(label: nil), from: .ui)
        h.trackpad.recordingToReturn = nil
        XCTAssertEqual(engine.execute(.stopTouchRecording, from: .ui), .failed(message: "Nothing was recorded"))
        XCTAssertFalse(status().recordingTouches)
    }

    func testTouchRecordingWithoutATouchModuleFails() {
        let harness = EngineHarness(withTouchModule: false)
        defer { harness.tearDown() }
        harness.engine.start()

        XCTAssertEqual(harness.engine.execute(.startTouchRecording(label: "x"), from: .ui), .failed(message: "No touch module"))
        XCTAssertFalse(harness.engine.status.recordingTouches)
        XCTAssertEqual(harness.engine.execute(.stopTouchRecording, from: .ui), .failed(message: "Nothing was recorded"))
        XCTAssertEqual(harness.engine.status.trackpadDevices, 0)
    }

    // MARK: - Stop

    func testStopStopsEveryModule() {
        XCTAssertTrue([h.trackpad, h.keyboard, h.windows].allSatisfy(\.isRunning))
        engine.stop()
        XCTAssertFalse(h.trackpad.isRunning)
        XCTAssertFalse(h.keyboard.isRunning)
        XCTAssertFalse(h.windows.isRunning)
    }

    // MARK: - Firing

    func testUnmatchedTriggerIsReportedOnlyWhenAllowed() {
        let unmatched = Trigger.trackpadPinch(fingers: 5, direction: .inward)
        XCTAssertEqual(h.trackpad.context?.fire(unmatched), false)
        XCTAssertEqual(h.keyboard.context?.fire(.keyboardShortcut(combo: KeyCombo(key: "k", modifiers: [.cmd])), reportUnmatched: false), false)
        let published = expectation(description: "status published")
        DispatchQueue.main.async { published.fulfill() }
        wait(for: [published], timeout: 10)
        // Key presses that match no rule are never shown (ADR-0015); the pinch is.
        XCTAssertEqual(status().lastEvent, unmatched.title)
    }

    // MARK: - Transport policy (ADR-0016)

    func testURLMayRunOnlyRulesThatAllowIt() {
        engine.execute(.upsertRule(rule: rule("Closed", actions: [.hideFrontApp])), from: .ui)
        engine.execute(.upsertRule(rule: rule("Open", actions: [.closeFrontWindow], allowExternalRun: true)), from: .ui)

        XCTAssertEqual(
            engine.execute(.runRule(name: "Closed"), from: .url),
            .denied(reason: "Rule “Closed” is not allowed to run from links")
        )
        XCTAssertEqual(engine.execute(.runRule(name: "Open"), from: .url), .ok)
        XCTAssertEqual(drainActions(), [.closeFrontWindow])
    }

    func testURLMayDoNothingElse() {
        let before = rules()
        for command: Command in [
            .listRules,
            .runActions(actions: [.hideFrontApp]),
            .upsertRule(rule: rule("Sneaky", allowExternalRun: true)),
            .setPaused(paused: true)
        ] {
            guard case .denied = engine.execute(command, from: .url) else {
                return XCTFail("url must deny \(command.summary)")
            }
        }
        XCTAssertEqual(rules(), before)
        XCTAssertFalse(status().paused)
        XCTAssertEqual(drainActions(), [])
    }

    func testHTTPDeniesCode() throws {
        XCTAssertEqual(
            engine.execute(.runActions(actions: [.hideFrontApp, shell]), from: .http),
            .denied(reason: "http may not: Run: Hide app, Run shell command")
        )
        guard case .denied = engine.execute(.upsertRule(rule: rule("Shell", actions: [shell])), from: .http) else {
            return XCTFail("http must not save a rule that runs code")
        }
        XCTAssertFalse(rules().contains(where: { $0.name == "Shell" }))
        XCTAssertFalse(try rulesOnDisk().rules.contains(where: { $0.name == "Shell" }))
        XCTAssertEqual(drainActions(), [], "nothing ran")
    }

    func testHTTPAllowsWhatIsNotCode() {
        XCTAssertEqual(engine.execute(.runActions(actions: [.hideFrontApp]), from: .http), .ok)
        XCTAssertEqual(engine.execute(.upsertRule(rule: rule("Plain")), from: .http), .ok)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .http), .ok)
        XCTAssertTrue(status().paused)
        XCTAssertEqual(drainActions(), [.hideFrontApp])
    }

    func testHTTPMayNotRunASavedRuleThatRunsCode() throws {
        engine.execute(.upsertRule(rule: rule("Shell rule", actions: [.hideFrontApp, shell], allowExternalRun: true)), from: .ui)
        engine.execute(.upsertRule(rule: rule("Plain rule", actions: [.closeFrontWindow])), from: .ui)

        XCTAssertEqual(
            engine.execute(.runRule(name: "Shell rule"), from: .http),
            .denied(reason: "http may not run rule “Shell rule”: it runs code")
        )
        XCTAssertEqual(engine.execute(.runRule(name: "Plain rule"), from: .http), .ok)
        XCTAssertEqual(drainActions(), [.closeFrontWindow], "the shell rule did not run")
    }

    func testURLMayRunACodeRuleTheUserOpenedToLinks() {
        engine.execute(.upsertRule(rule: rule("Linked shell", actions: [shell], allowExternalRun: true)), from: .ui)
        engine.execute(.upsertRule(rule: rule("Closed shell", actions: [shell])), from: .ui)

        guard case .denied = engine.execute(.runRule(name: "Closed shell"), from: .url) else {
            return XCTFail("url must not run a rule that is not opened to links")
        }
        XCTAssertEqual(engine.execute(.runRule(name: "Linked shell"), from: .url), .ok)
        XCTAssertEqual(drainActions(), [shell])
    }

    func testMCPConfirmsNonCodeCommandsToo() {
        engine.execute(.upsertRule(rule: rule("Plain", actions: [.closeFrontWindow])), from: .ui)

        let pause = Command.setPaused(paused: true)
        XCTAssertEqual(engine.execute(pause, from: .mcp), .needsConfirmation(summary: "Pause Dexterity"))
        XCTAssertFalse(status().paused)
        XCTAssertEqual(engine.execute(pause, from: .mcp, confirmed: true), .ok)
        XCTAssertTrue(status().paused)

        let run = Command.runRule(name: "Plain")
        XCTAssertEqual(engine.execute(run, from: .mcp), .needsConfirmation(summary: "Run rule “Plain”"))
        XCTAssertEqual(drainActions(), [])
        XCTAssertEqual(engine.execute(run, from: .mcp, confirmed: true), .ok)
        XCTAssertEqual(drainActions(), [.closeFrontWindow])
    }

    func testMCPReadsFreely() {
        guard case .rules = engine.execute(.listRules, from: .mcp) else { return XCTFail("mcp may read") }
        guard case .status = engine.execute(.getStatus, from: .mcp) else { return XCTFail("mcp may read") }
    }

    func testMCPAsksForConfirmationThenProceeds() throws {
        let r = rule("From Claude", actions: [shell])
        let command = Command.upsertRule(rule: r)

        XCTAssertEqual(engine.execute(command, from: .mcp), .needsConfirmation(summary: command.summary))
        XCTAssertFalse(rules().contains(r), "nothing changes before the user says yes")
        XCTAssertFalse(try rulesOnDisk().rules.contains(r))

        XCTAssertEqual(engine.execute(command, from: .mcp, confirmed: true), .ok)
        XCTAssertTrue(rules().contains(r))
        XCTAssertTrue(try rulesOnDisk().rules.contains(r))

        let run = Command.runActions(actions: [shell])
        XCTAssertEqual(engine.execute(run, from: .mcp), .needsConfirmation(summary: run.summary))
        XCTAssertEqual(drainActions(), [], "not run before confirmation")
        XCTAssertEqual(engine.execute(run, from: .mcp, confirmed: true), .ok)
        XCTAssertEqual(drainActions(), [shell], "the fake handler received it; nothing ran for real")
    }

    func testUIAndCLIMayDoEverything() {
        XCTAssertEqual(engine.execute(.runActions(actions: [shell]), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.runActions(actions: [shell]), from: .cli), .ok)
        XCTAssertEqual(engine.execute(.upsertRule(rule: rule("CLI", actions: [shell])), from: .cli), .ok)
        XCTAssertEqual(drainActions(), [shell, shell])
    }
}

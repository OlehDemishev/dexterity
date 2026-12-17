import XCTest
@testable import DexterityCore

final class GestureArbiterTests: XCTestCase {
    private let settings = GestureSettings()

    private func fingers(_ count: Int, x: Double, y: Double, gap: Double = 0.05) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0, x: x + Double($0) * gap, y: y) }
    }

    private func arbiter(_ triggers: Set<Trigger>, settings: GestureSettings? = nil) -> GestureArbiter {
        let s = settings ?? self.settings
        let arbiter = GestureArbiter(settings: s)
        arbiter.configure(activeTriggers: triggers, settings: s)
        return arbiter
    }

    private func run(_ arbiter: GestureArbiter, _ frames: [(Double, [TouchPoint])]) -> [Trigger] {
        frames.flatMap { arbiter.process(TouchFrame(timestamp: $0.0, touches: $0.1)) }
    }

    func testFourFingerTapFiresOnLift() {
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(a, [(0, fingers(4, x: 0.3, y: 0.5)), (0.05, fingers(4, x: 0.3, y: 0.5))]), [])
        XCTAssertEqual(run(a, [(0.1, [])]), [.trackpadTap(fingers: 4)])
    }

    func testFingersLandingOneByOneCountAsOneTap() {
        let a = arbiter([.trackpadTap(fingers: 3)])
        let fired = run(a, [
            (0, fingers(1, x: 0.4, y: 0.5)),
            (0.03, fingers(2, x: 0.4, y: 0.5)),
            (0.06, fingers(3, x: 0.4, y: 0.5)),
            (0.1, fingers(3, x: 0.4, y: 0.5)),
            (0.15, [])
        ])
        XCTAssertEqual(fired, [.trackpadTap(fingers: 3)])
    }

    func testTapWithoutRuleDoesNothing() {
        // Only a 4-finger tap is armed: a 3-finger tap must not fire anything (ADR-0005).
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(a, [(0, fingers(3, x: 0.4, y: 0.5)), (0.1, [])]), [])
    }

    func testLongHoldIsNotATap() {
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(a, [(0, fingers(4, x: 0.3, y: 0.5)), (1.0, fingers(4, x: 0.3, y: 0.5)), (1.01, [])]), [])
    }

    func testSwipeFiresDuringTheGestureNotOnLift() {
        let a = arbiter([.trackpadSwipe(fingers: 3, direction: .down)])
        var frames: [(Double, [TouchPoint])] = []
        var y = 0.7
        var t = 0.0
        while y > 0.3 {
            frames.append((t, fingers(3, x: 0.4, y: y)))
            y -= 0.05
            t += 0.02
        }
        let firedWhileMoving = run(a, frames)
        XCTAssertEqual(firedWhileMoving, [.trackpadSwipe(fingers: 3, direction: .down)])
        XCTAssertEqual(run(a, [(t, [])]), [], "nothing more on lift")
    }

    func testSwipeInUnarmedDirectionDoesNotFire() {
        let a = arbiter([.trackpadSwipe(fingers: 4, direction: .down)])
        let fired = run(a, [(0, fingers(4, x: 0.2, y: 0.5)), (0.1, fingers(4, x: 0.5, y: 0.5)), (0.2, [])])
        XCTAssertEqual(fired, [])
    }

    func testSwipeBeatsTapWhenFingersMove() {
        let a = arbiter([.trackpadTap(fingers: 4), .trackpadSwipe(fingers: 4, direction: .right)])
        let fired = run(a, [(0, fingers(4, x: 0.2, y: 0.5)), (0.1, fingers(4, x: 0.4, y: 0.5)), (0.15, [])])
        XCTAssertEqual(fired, [.trackpadSwipe(fingers: 4, direction: .right)])
    }

    func testInvertY() {
        let inverted = GestureSettings(invertY: true)
        let a = arbiter([.trackpadSwipe(fingers: 3, direction: .up)], settings: inverted)
        let fired = run(a, [(0, fingers(3, x: 0.4, y: 0.7)), (0.2, fingers(3, x: 0.4, y: 0.3)), (0.25, [])])
        XCTAssertEqual(fired, [.trackpadSwipe(fingers: 3, direction: .up)])
    }

    func testTwoFingerPinchIn() {
        let a = arbiter([.trackpadPinch(fingers: 2, direction: .inward)])
        let wide = [TouchPoint(id: 0, x: 0.35, y: 0.5), TouchPoint(id: 1, x: 0.65, y: 0.5)]
        let narrow = [TouchPoint(id: 0, x: 0.45, y: 0.5), TouchPoint(id: 1, x: 0.55, y: 0.5)]
        XCTAssertEqual(run(a, [(0, wide), (0.3, narrow), (0.35, [])]), [.trackpadPinch(fingers: 2, direction: .inward)])
    }

    func testEmptyFrameWithoutSession() {
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 2)]), [(0, [])]), [])
    }
}

final class RuleIndexTests: XCTestCase {
    private let tap4 = Trigger.trackpadTap(fingers: 4)

    func testAppSpecificRuleWinsOverGlobal() {
        let global = Rule(name: "global", trigger: tap4, actions: [.quitFrontApp])
        let safari = Rule(name: "safari", trigger: tap4, onlyInApps: ["com.apple.Safari"], actions: [.closeFrontWindow])
        let index = RuleIndex(rules: [global, safari], excludedApps: [])
        XCTAssertEqual(index.match(tap4, frontBundleID: "com.apple.Safari")?.name, "safari")
        XCTAssertEqual(index.match(tap4, frontBundleID: "com.apple.Notes")?.name, "global")
    }

    func testDisabledRulesAreNotArmed() {
        let off = Rule(name: "off", enabled: false, trigger: tap4, actions: [.quitFrontApp])
        let index = RuleIndex(rules: [off], excludedApps: [])
        XCTAssertNil(index.match(tap4, frontBundleID: nil))
        XCTAssertTrue(index.activeTriggers.isEmpty)
    }

    func testExclusions() {
        let rule = Rule(name: "r", trigger: tap4, exceptApps: ["com.apple.finder"], actions: [.quitFrontApp])
        let index = RuleIndex(rules: [rule], excludedApps: ["com.game"])
        XCTAssertNil(index.match(tap4, frontBundleID: "com.apple.finder"))
        XCTAssertNil(index.match(tap4, frontBundleID: "com.game"))
        XCTAssertNotNil(index.match(tap4, frontBundleID: "com.apple.Notes"))
    }

    func testActiveTriggersPerModule() {
        let key = Trigger.keyboardShortcut(combo: KeyCombo(key: "c", modifiers: [.ctrl, .opt]))
        let index = RuleIndex(rules: [
            Rule(name: "a", trigger: tap4, actions: [.quitFrontApp]),
            Rule(name: "b", trigger: key, actions: [.snapWindow(position: .center)])
        ], excludedApps: [])
        XCTAssertEqual(index.activeTriggers(forModule: "trackpad"), [tap4])
        XCTAssertEqual(index.activeTriggers(forModule: "keyboard"), [key])
    }
}

final class CommandPolicyTests: XCTestCase {
    func testTransportCeilings() {
        let shell = Command.runActions(actions: [.runShell(command: "echo hi")])
        let modify = Command.setPaused(paused: true)

        XCTAssertEqual(Transport.ui.decision(for: shell), .allow)
        XCTAssertEqual(Transport.cli.decision(for: shell), .allow)
        XCTAssertEqual(Transport.url.decision(for: .runRule(name: "x")), .allow)
        XCTAssertEqual(Transport.url.decision(for: modify), .deny)
        XCTAssertEqual(Transport.url.decision(for: shell), .deny)
        XCTAssertEqual(Transport.http.decision(for: modify), .allow)
        XCTAssertEqual(Transport.http.decision(for: shell), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: .listRules), .allow)
        XCTAssertEqual(Transport.mcp.decision(for: modify), .confirm)
        XCTAssertEqual(Transport.mcp.decision(for: shell), .confirm)
    }

    func testWhichTransportsMayRunASavedRule() {
        let plain = Rule(name: "p", trigger: .trackpadTap(fingers: 4), actions: [.hideFrontApp])
        let code = Rule(name: "c", trigger: .trackpadTap(fingers: 5), actions: [.runShell(command: "echo hi")])
        var plainLink = plain
        plainLink.allowExternalRun = true
        var codeLink = code
        codeLink.allowExternalRun = true

        for transport in [Transport.ui, .cli, .mcp] {
            for rule in [plain, code, plainLink, codeLink] {
                XCTAssertTrue(transport.mayRun(rule), "\(transport) \(rule.name)")
            }
        }
        // url: only rules the user opened to links, code included (the user opted in).
        XCTAssertFalse(Transport.url.mayRun(plain))
        XCTAssertFalse(Transport.url.mayRun(code))
        XCTAssertTrue(Transport.url.mayRun(plainLink))
        XCTAssertTrue(Transport.url.mayRun(codeLink))
        // http: never code, even with allowExternalRun.
        XCTAssertTrue(Transport.http.mayRun(plain))
        XCTAssertTrue(Transport.http.mayRun(plainLink))
        XCTAssertFalse(Transport.http.mayRun(code))
        XCTAssertFalse(Transport.http.mayRun(codeLink))
        XCTAssertFalse(Transport.http.mayRun(
            Rule(name: "a", trigger: .trackpadTap(fingers: 3), actions: [.hideFrontApp, .runAppleScript(source: "beep")])
        ))
    }

    func testSavingARuleThatRunsCodeIsExecuteRisk() {
        let rule = Rule(name: "s", trigger: .trackpadTap(fingers: 5), actions: [.runAppleScript(source: "beep")])
        XCTAssertEqual(Command.upsertRule(rule: rule).risk, .execute)
        let safe = Rule(name: "q", trigger: .trackpadTap(fingers: 4), actions: [.quitFrontApp])
        XCTAssertEqual(Command.upsertRule(rule: safe).risk, .modify)
    }

    func testLaunchAtLoginIsModifyRisk() {
        for enabled in [true, false] {
            let command = Command.setLaunchAtLogin(enabled: enabled)
            XCTAssertEqual(command.risk, .modify)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            XCTAssertEqual(Transport.cli.decision(for: command), .allow)
            XCTAssertEqual(Transport.url.decision(for: command), .deny)
            XCTAssertEqual(Transport.http.decision(for: command), .allow)
            XCTAssertEqual(Transport.mcp.decision(for: command), .confirm)
        }
        XCTAssertEqual(Command.setLaunchAtLogin(enabled: true).summary, "Open Dexterity at login")
        XCTAssertEqual(Command.setLaunchAtLogin(enabled: false).summary, "Do not open Dexterity at login")
    }

    // Trigger recording (#5): it hands over the next key press (ADR-0015).
    func testRecordingCommandsAreModifyRisk() {
        XCTAssertEqual(Command.startTriggerRecording.risk, .modify)
        XCTAssertEqual(Command.cancelTriggerRecording.risk, .modify)
    }

    func testStartRecordingPolicyOnEveryTransport() {
        let start = Command.startTriggerRecording
        XCTAssertEqual(Transport.ui.decision(for: start), .allow)
        XCTAssertEqual(Transport.cli.decision(for: start), .allow)
        XCTAssertEqual(Transport.url.decision(for: start), .deny)
        XCTAssertEqual(Transport.http.decision(for: start), .deny, "would let a local process read keys")
        XCTAssertEqual(Transport.mcp.decision(for: start), .confirm)
    }

    func testCancelRecordingPolicyOnEveryTransport() {
        let cancel = Command.cancelTriggerRecording
        XCTAssertEqual(Transport.ui.decision(for: cancel), .allow)
        XCTAssertEqual(Transport.cli.decision(for: cancel), .allow)
        XCTAssertEqual(Transport.url.decision(for: cancel), .deny)
        XCTAssertEqual(Transport.http.decision(for: cancel), .allow, "cancelling reveals nothing")
        XCTAssertEqual(Transport.mcp.decision(for: cancel), .confirm)
    }

    // System gesture conflicts (#7): reading the trackpad settings changes nothing.
    func testListSystemGesturesIsReadOnEveryTransport() {
        let list = Command.listSystemGestures
        XCTAssertEqual(list.risk, .read)
        XCTAssertEqual(Transport.ui.decision(for: list), .allow)
        XCTAssertEqual(Transport.cli.decision(for: list), .allow)
        XCTAssertEqual(Transport.url.decision(for: list), .deny)
        XCTAssertEqual(Transport.http.decision(for: list), .allow)
        XCTAssertEqual(Transport.mcp.decision(for: list), .allow)
        XCTAssertEqual(list.summary, "List macOS trackpad gestures")
    }

    func testCommandsRoundTripAsJSON() throws {
        let commands: [Command] = [
            .getStatus,
            .runRule(name: "Quit app"),
            .upsertRule(rule: Rule(name: "x", trigger: .trackpadTap(fingers: 4), actions: [.quitFrontApp])),
            .startTouchRecording(label: "4-finger taps"),
            .setLaunchAtLogin(enabled: true),
            .setLaunchAtLogin(enabled: false),
            .listSystemGestures
        ]
        for command in commands {
            let data = try JSONEncoder().encode(command)
            XCTAssertEqual(try JSONDecoder().decode(Command.self, from: data), command)
        }
    }
}

final class FormatTests: XCTestCase {
    func testHandWrittenRuleFileDecodes() throws {
        let json = """
        {
          "profile": "default",
          "rules": [
            {
              "name": "Close window",
              "trigger": { "trackpadSwipe": { "fingers": 4, "direction": "down" } },
              "actions": [ { "closeFrontWindow": {} } ]
            },
            {
              "trigger": { "keyboardShortcut": { "combo": { "key": "left", "modifiers": ["ctrl", "opt"] } } },
              "actions": [ { "snapWindow": { "position": "leftHalf" } }, { "delay": { "seconds": 0.2 } } ]
            }
          ]
        }
        """
        let file = try JSONDecoder().decode(RuleFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.schemaVersion, ConfigSchema.currentVersion)
        XCTAssertEqual(file.rules.count, 2)
        XCTAssertTrue(file.rules[0].enabled)
        XCTAssertFalse(file.rules[0].allowExternalRun)
        XCTAssertEqual(file.rules[1].name, "Untitled")
    }

    func testDefaultRulesRoundTrip() throws {
        let original = RuleFile.defaultRules
        let decoded = try JSONDecoder().decode(RuleFile.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
    }

    func testEmptySettingsDecodeToDefaults() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings, AppSettings())
    }

    func testSettingsWithoutLaunchAtLoginKeyDecode() throws {
        // A config.json written before issue #8: the key is missing, so the default is not yet applied.
        let json = """
        { "schemaVersion": 1, "activeProfile": "work", "showHUD": false, "excludedApps": ["com.example.game"] }
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertFalse(settings.launchAtLoginDefaultApplied)
        XCTAssertEqual(settings.schemaVersion, 1)
        XCTAssertEqual(settings.activeProfile, "work")
        XCTAssertFalse(settings.showHUD)
        XCTAssertEqual(settings.excludedApps, ["com.example.game"])
    }

    func testLaunchAtLoginFlagRoundTrips() throws {
        let original = AppSettings(launchAtLoginDefaultApplied: true)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.launchAtLoginDefaultApplied)
    }

    func testKeyCodesRoundTrip() {
        for (name, code) in KeyCodes.byName {
            XCTAssertEqual(KeyCodes.name(for: code), name)
            XCTAssertEqual(KeyCodes.code(for: name), code)
        }
        XCTAssertEqual(KeyCodes.code(for: "keycode:105"), 105)
    }

    func testHidutilJSON() {
        let json = HIDKeyRemap.hidutilJSON([HIDKeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)])
        XCTAssertEqual(json, "{\"UserKeyMapping\":[{\"HIDKeyboardModifierMappingSrc\":30064771129,\"HIDKeyboardModifierMappingDst\":30064771113}]}")
    }
}

final class TouchRecordingTests: XCTestCase {
    func testRecordingRoundTripAndReplay() throws {
        let frames = [
            TouchFrame(timestamp: 0, touches: (0..<4).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) }),
            TouchFrame(timestamp: 0.05, touches: (0..<4).map { TouchPoint(id: $0, x: 0.3 + Double($0) * 0.05, y: 0.5) }),
            TouchFrame(timestamp: 0.1, touches: [])
        ]
        let recording = TouchRecording(expected: .trackpadTap(fingers: 4), note: "unit test", frames: frames)
        let decoded = try TouchRecording.decode(recording.encoded())
        XCTAssertEqual(decoded, recording)
        XCTAssertEqual(decoded.replay(activeTriggers: [.trackpadTap(fingers: 4)], settings: GestureSettings()), [.trackpadTap(fingers: 4)])
    }

    /// Every recording in Fixtures/touches must be recognized as its header says (ADR-0007).
    /// Add real recordings made with "Record touches" in the menu; set "expected" in the first line.
    func testFixtureRecordings() throws {
        guard let dir = Bundle.module.url(forResource: "Fixtures", withExtension: nil)?.appendingPathComponent("touches"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return }
        for file in files where file.lastPathComponent.hasSuffix(".jsonl") {
            let recording = try TouchRecording.decode(String(contentsOf: file, encoding: .utf8))
            let armed: Set<Trigger> = recording.header.expected.map { [$0] } ?? []
            let fired = recording.replay(activeTriggers: armed, settings: GestureSettings())
            let expected: [Trigger] = recording.header.expected.map { [$0] } ?? []
            XCTAssertEqual(fired, expected, file.lastPathComponent)
        }
    }
}

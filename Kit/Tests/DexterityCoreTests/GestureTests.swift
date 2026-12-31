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

    // MARK: - Stale first frame (rule 5, #4)

    /// A 4-finger tap whose first frame is `firstAt`; the rest come every 15 ms from `restAt`.
    private func tap(firstAt: Double, restAt: Double, frames: Int = 9) -> [(Double, [TouchPoint])] {
        let hand = fingers(4, x: 0.3, y: 0.8)
        var out: [(Double, [TouchPoint])] = [(firstAt, hand)]
        for i in 0..<frames { out.append((restAt + Double(i) * 0.015, hand)) }
        out.append((restAt + Double(frames) * 0.015, []))
        return out
    }

    func testNoDefaultRuleClosesAnythingOrRunsCodeUntilSwitchedOn() {
        // A new user has not read anything yet: only moving windows is on from the start (#11).
        for rule in RuleFile.defaultRules.rules where rule.enabled {
            for action in rule.actions {
                guard case .snapWindow = action else { return XCTFail("\(rule.name) is on by default") }
            }
        }
        XCTAssertTrue(RuleFile.defaultRules.rules.contains { $0.enabled })
    }

    func testStaleFirstFrameStartsTheSessionOver() {
        // The owner's first tap after an idle trackpad: the next frame came 940.669 s later.
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(a, tap(firstAt: 0, restAt: 940.669)), [.trackpadTap(fingers: 4)])
    }

    func testStaleFirstFrameKeepsTheZone() {
        // The stale frame is just below the split line, the real touch just above: the zone is the latter's.
        let a = arbiter([.trackpadTap(fingers: 4, zone: .upper), .trackpadTap(fingers: 4, zone: .lower)])
        let below = fingers(4, x: 0.3, y: TapZone.splitY - 0.01), above = fingers(4, x: 0.3, y: TapZone.splitY + 0.01)
        XCTAssertEqual(run(a, [(0, below), (30, above), (30.015, above), (30.1, [])]),
                       [.trackpadTap(fingers: 4, zone: .upper)])
    }

    func testSessionStartsOverAtMostOnce() {
        // A stale first frame, then a dropout while the fingers rest: only the first gap is forgiven.
        let hand = fingers(4, x: 0.3, y: 0.8)
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]), [(0, hand), (940, hand), (942, hand), (942.05, [])]), [])
        // A frame now and then while the fingers rest.
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]), [(0, hand), (1.5, hand), (3, hand), (3.05, [])]), [])
    }

    func testGapWithLiftedOrMovedFingersIsNotStale() {
        let lifted = fingers(5, x: 0.3, y: 0.8)
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]),
                           [(0, lifted), (1.2, Array(lifted.prefix(4))), (1.25, [])]), [], "a finger lifted meanwhile")
        let moved = fingers(4, x: 0.8, y: 0.8)
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]),
                           [(0, fingers(4, x: 0.1, y: 0.8)), (1.2, moved), (1.25, [])]), [], "the hand moved meanwhile")
    }

    func testFingersMayLandAfterAStaleFirstFrame() {
        let hand = fingers(4, x: 0.3, y: 0.8)
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]),
                           [(0, Array(hand.prefix(2))), (60, hand), (60.015, hand), (60.1, [])]), [.trackpadTap(fingers: 4)])
    }

    func testTimeGoingBackwardsFiresNothingUntilTheLift() {
        let hand = fingers(4, x: 0.3, y: 0.8)
        let touches: [(String, [(Double, [TouchPoint])])] = [
            ("on the second frame", tap(firstAt: 500, restAt: 10)),
            ("by a little", tap(firstAt: 0.5, restAt: 0)),
            ("on the third frame, then a 5 s hold", [(10, hand), (10.015, hand), (5, hand), (10.1, hand), (10.115, [])]),
            ("on the lift", [(10, hand), (10.015, hand), (4, [])]),
        ]
        for (name, frames) in touches {
            let a = arbiter([.trackpadTap(fingers: 4)])
            XCTAssertEqual(run(a, frames), [], name)
            XCTAssertEqual(run(a, [(20, hand), (20.015, hand), (20.1, [])]), [.trackpadTap(fingers: 4)], "the next tap, \(name)")
        }
        let swipe = arbiter([.trackpadSwipe(fingers: 4, direction: .down)])
        XCTAssertEqual(run(swipe, [(10, hand), (5, hand), (5.1, fingers(4, x: 0.3, y: 0.3)), (5.2, [])]), [])
    }

    func testGapUpToTheLimitIsNotStale() {
        // A gap of exactly `staleFirstFrameGap` or less keeps the session: the touch was that long.
        for gap in [0.3, GestureArbiter.staleFirstFrameGap] {
            let a = arbiter([.trackpadTap(fingers: 4)])
            XCTAssertEqual(run(a, tap(firstAt: 0, restAt: gap)), [], "gap \(gap)")
        }
    }

    func testDropoutWithRestingFingersNeverBecomesATap() {
        // Fingers rest; Bluetooth drops out for 2 s; they rest a little more and lift. Not a tap: with
        // two frames before the gap the session must not start over (a 4-finger tap may quit an app).
        let hand = fingers(4, x: 0.3, y: 0.8)
        let frames: [(Double, [TouchPoint])] = [
            (0, hand), (0.015, hand), (2.0, hand), (2.015, hand), (2.03, hand), (2.045, []),
        ]
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]), frames), [])
        XCTAssertEqual(run(arbiter(TriggerRecording.recordableTrackpadTriggers), frames), [])
        // The same after many frames of resting.
        var long: [(Double, [TouchPoint])] = (0..<40).map { (Double($0) * 0.015, hand) }
        long += [(5.0, hand), (5.015, hand), (5.03, [])]
        XCTAssertEqual(run(arbiter([.trackpadTap(fingers: 4)]), long), [])
    }

    func testStaleFirstFrameThenALongHoldIsNotATap() {
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(a, tap(firstAt: 0, restAt: 100, frames: 70)), [])
    }

    func testDecidedSessionIsNeverStartedOver() {
        // A recognizer that decides on its first frame: nothing real does today, but if one did, a
        // restart would make it fire a second time in one touch.
        let a = GestureArbiter(settings: settings)
        let eager = EagerRecognizer()
        a.install([eager])
        XCTAssertEqual(run(a, [(0, fingers(4, x: 0.3, y: 0.5))]), [eager.trigger])
        XCTAssertEqual(run(a, [(50, fingers(4, x: 0.3, y: 0.5)), (50.015, fingers(4, x: 0.3, y: 0.5)), (50.03, [])]), [])
        XCTAssertEqual(eager.begins, 1)
    }

    func testWaitingForLiftIgnoresAStaleGap() {
        // Reconfigured after the first frame (rule 4): silent until the lift, whatever the gap.
        let a = arbiter([.trackpadTap(fingers: 4)])
        let steps = tap(firstAt: 0, restAt: 60)
        XCTAssertEqual(run(a, Array(steps.prefix(1))), [])
        a.configure(activeTriggers: [.trackpadTap(fingers: 4)], settings: settings)
        XCTAssertEqual(run(a, Array(steps.dropFirst())), [], "the touch that was down while reconfiguring")
        XCTAssertEqual(run(a, tap(firstAt: 61, restAt: 90)), [.trackpadTap(fingers: 4)], "the next one")
    }

    func testResetForgetsTheSession() {
        let hand = fingers(4, x: 0.3, y: 0.8)
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(a, [(0, hand), (0.015, hand)]), [])
        a.reset()
        XCTAssertEqual(run(a, tap(firstAt: 0.03, restAt: 60)), [.trackpadTap(fingers: 4)], "a stale frame after a reset")
        let b = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertEqual(run(b, [(0, hand)]), [])
        b.reset()
        XCTAssertEqual(run(b, tap(firstAt: 0.5, restAt: 0.515)), [.trackpadTap(fingers: 4)], "counted from the new touch")
    }

    func testTriggerRecordingCatchesTheFirstTapAfterIdle() {
        // Recording a trigger arms everything recordable; the first tap after a pause must be recorded.
        let a = arbiter(TriggerRecording.recordableTrackpadTriggers)
        XCTAssertEqual(run(a, tap(firstAt: 0, restAt: 940.669)), [.trackpadTap(fingers: 4)])
    }

    func testTapsInARowThroughOneArbiter() {
        let a = arbiter([.trackpadTap(fingers: 4)])
        let fired = run(a, tap(firstAt: 0, restAt: 300) + tap(firstAt: 301, restAt: 301.015) + tap(firstAt: 302, restAt: 900))
        XCTAssertEqual(fired, Array(repeating: .trackpadTap(fingers: 4), count: 3))
    }
}

/// Recognizes on its first frame, for testing what the arbiter does after a decision.
private final class EagerRecognizer: GestureRecognizer {
    let trigger = Trigger.trackpadTap(fingers: 4)
    private(set) var state: RecognizerState = .possible
    private(set) var begins = 0
    var id: String { "eager" }
    var priority: Int { 0 }
    func abandon() { state = .failed }
    func begin(at frame: TouchFrame) {
        begins += 1
        state = .possible
    }
    func update(with frame: TouchFrame) { state = .recognized(trigger) }
    func end(at timestamp: Double) {}
}

final class RuleIndexTests: XCTestCase {
    private let tap4 = Trigger.trackpadTap(fingers: 4)

    func testAppSpecificRuleWinsOverGlobal() {
        let global = Rule(name: "global", trigger: tap4, actions: [.quitFrontApp])
        let safari = Rule(name: "safari", trigger: tap4, onlyInApps: ["com.apple.Safari"], actions: [.closeFrontWindow])
        let index = RuleIndex(rules: [global, safari], excludedApps: [])
        XCTAssertEqual(index.match(tap4, in: .front("com.apple.Safari"))?.name, "safari")
        XCTAssertEqual(index.match(tap4, in: .front("com.apple.Notes"))?.name, "global")
    }

    func testDisabledRulesAreNotArmed() {
        let off = Rule(name: "off", enabled: false, trigger: tap4, actions: [.quitFrontApp])
        let index = RuleIndex(rules: [off], excludedApps: [])
        XCTAssertNil(index.match(tap4, in: .front(nil)))
        XCTAssertTrue(index.activeTriggers.isEmpty)
    }

    func testExclusions() {
        let rule = Rule(name: "r", trigger: tap4, exceptApps: ["com.apple.finder"], actions: [.quitFrontApp])
        let index = RuleIndex(rules: [rule], excludedApps: ["com.game"])
        XCTAssertNil(index.match(tap4, in: .front("com.apple.finder")))
        XCTAssertNil(index.match(tap4, in: .front("com.game")))
        XCTAssertNotNil(index.match(tap4, in: .front("com.apple.Notes")))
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
    /// Recording writes down what the user types (#114): the app's windows only, never with a confirmation either.
    func testOnlyTheAppMayRecordAMacro() {
        let commands: [Command] = [.startMacroRecording(origin: .window, room: 200), .stopMacroRecording(number: 1),
                                   .cancelMacroRecording(number: 1), .getMacroRecording]
        for command in commands {
            XCTAssertTrue(command.isUIOnly, command.summary)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow, command.summary)
            for transport: Transport in [.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport) \(command.summary)")
            }
        }
    }

    /// #113: the settings name apps of the user's: the app's windows only. The action runs no code and presses no key.
    func testMenuShortcutsSettingsAreTheAppsOwn() {
        let commands: [Command] = [.getMenuShortcutsSettings,
                                   .saveMenuShortcutsSettings(settings: MenuShortcutsSettings(exceptions: ["com.example.app"]))]
        XCTAssertEqual(commands[0].risk, .read)
        XCTAssertEqual(commands[1].risk, .modify)
        for command in commands {
            XCTAssertEqual(Transport.ui.decision(for: command), .allow, command.summary)
            for transport: Transport in [.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport) \(command.summary)")
            }
        }
        XCTAssertEqual(Command.runActions(actions: [.showMenuShortcuts]).risk, .run)
    }

    func testTransportCeilings() {
        let shell = Command.runActions(actions: [.runShell(command: "echo hi")])
        let modify = Command.setPaused(paused: true)

        XCTAssertEqual(Transport.ui.decision(for: shell), .allow)
        XCTAssertEqual(Transport.cli.decision(for: shell), .allow)
        XCTAssertEqual(Transport.url.decision(for: .runRule(name: "x")), .allow)
        XCTAssertEqual(Transport.url.decision(for: modify), .deny)
        XCTAssertEqual(Transport.url.decision(for: shell), .deny)
        XCTAssertEqual(Transport.http.decision(for: modify), .deny)
        XCTAssertEqual(Transport.http.decision(for: shell), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: .listRules), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: modify), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: shell), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: .runRule(name: "x")), .confirm)
    }

    /// #113: the list holds rule names and macOS's settings: the app's windows only.
    func testOnlyTheAppReadsTheShortcutList() {
        XCTAssertEqual(Command.listShortcuts.risk, .read)
        XCTAssertEqual(Transport.ui.decision(for: .listShortcuts), .allow)
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertEqual(transport.decision(for: .listShortcuts), .deny)
        }
    }

    /// #112: what ⌘Q and ⌘W need is changed in the app's windows only.
    func testOnlyTheAppChangesTheQuitAndCloseProtection() {
        XCTAssertEqual(Command.getQuitProtection.risk, .read)
        XCTAssertEqual(Command.saveQuitProtection(settings: QuitProtectionSettings()).risk, .modify)
        for command in [Command.getQuitProtection, .saveQuitProtection(settings: QuitProtectionSettings())] {
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            for transport in [Transport.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport)")
            }
        }
    }

    /// ADR-0034: only the user in the Rules window approves rules. Denied on every other transport,
    /// with no confirmation a program could click itself, whatever the fingerprints.
    func testOnlyTheRulesWindowMayApproveRules() {
        let fingerprint = Rule(name: "c", trigger: .trackpadTap(fingers: 5), actions: [.runShell(command: "echo hi")]).fingerprint.value
        for command in [Command.approveRules(fingerprints: [fingerprint]), .approveRules(fingerprints: [])] {
            XCTAssertEqual(command.risk, .execute)
            XCTAssertTrue(command.isApproval)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            for transport in [Transport.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport)")
            }
        }
        // Listing what waits approves nothing; its text stays on this side of HTTP and MCP (ADR-0073).
        XCTAssertEqual(Command.listWaitingRules.risk, .read)
        XCTAssertFalse(Command.listWaitingRules.isApproval)
        XCTAssertEqual(Transport.url.decision(for: .listWaitingRules), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: .listWaitingRules), .deny)
    }

    /// ADR-0037: live finger positions are for the Touch Visualizer window only. Denied on every other
    /// transport, even a confirmed one; a read that changes nothing.
    func testOnlyTheTouchVisualizerWindowMayWatchTouches() {
        for command in [Command.setTouchVisualizer(active: true), .setTouchVisualizer(active: false)] {
            XCTAssertEqual(command.risk, .read)
            XCTAssertTrue(command.isTouchVisualizer)
            XCTAssertTrue(command.isUIOnly)
            XCTAssertFalse(command.isApproval)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            for transport in [Transport.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport)")
            }
        }
    }

    /// ADR-0045: the gesture check holds rules back and writes beside the touch recordings, from the Touch
    /// Visualizer window only. Denied on every other transport, even a confirmed one.
    func testOnlyTheTouchVisualizerWindowMayRunTheGestureCheck() {
        let results = GestureCheckResults(run: "2026-12-18-143205", started: Date(), saved: Date(), ending: .finished, app: nil, steps: [])
        for command in [Command.setGestureCheck(arm: [.trackpadHold(fingers: 3)], holdRules: true),
                        .setGestureCheck(arm: [], holdRules: false),
                        .saveGestureCheck(run: "2026-12-18-143205", results: results)] {
            XCTAssertEqual(command.risk, .modify)
            XCTAssertTrue(command.isGestureCheck)
            XCTAssertTrue(command.isUIOnly)
            XCTAssertFalse(command.isApproval)
            XCTAssertFalse(command.isTouchVisualizer)
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            for transport in [Transport.cli, .url, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, "\(transport)")
            }
        }
        // A touch recording into a run's folder is the check's own; an ordinary one stays as it was.
        XCTAssertTrue(Command.startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205").isGestureCheck)
        XCTAssertTrue(Command.startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205").isUIOnly)
        XCTAssertFalse(Command.startTouchRecording(label: "hold3").isUIOnly)
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertEqual(transport.decision(for: .startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205")), .deny, "\(transport)")
        }
        XCTAssertEqual(Command.setGestureCheck(arm: [], holdRules: false).summary, "End the gesture check")
    }

    /// A touch recording into a run of the gesture check has an ordinary recording's risk (ADR-0007), but only
    /// the window may name a run (`testOnlyTheTouchVisualizerWindowMayRunTheGestureCheck`); without one it is
    /// allowed as before, and a sender that does not know `checkRun` still decodes.
    func testATouchRecordingMayNameAGestureCheckRun() throws {
        XCTAssertEqual(Command.startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205").risk, .modify)
        XCTAssertEqual(Transport.ui.decision(for: .startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205")), .allow)
        XCTAssertEqual(Transport.cli.decision(for: .startTouchRecording(label: "hold3", checkRun: "2026-12-18-143205")), .deny)
        XCTAssertEqual(Transport.cli.decision(for: .startTouchRecording(label: "hold3")), .allow, "an ordinary recording, as before")
        let old = try JSONDecoder().decode(Command.self, from: Data(#"{"startTouchRecording":{"label":"tap"}}"#.utf8))
        XCTAssertEqual(old, .startTouchRecording(label: "tap", checkRun: nil))
        let none = try JSONDecoder().decode(Command.self, from: Data(#"{"startTouchRecording":{}}"#.utf8))
        XCTAssertEqual(none, .startTouchRecording(label: nil))
    }

    func testWhichTransportsMayRunASavedRule() {
        let plain = Rule(name: "p", trigger: .trackpadTap(fingers: 4), actions: [.hideFrontApp])
        let code = Rule(name: "c", trigger: .trackpadTap(fingers: 5), actions: [.runShell(command: "echo hi")])
        var plainLink = plain
        plainLink.allowExternalRun = true
        var codeLink = code
        codeLink.allowExternalRun = true

        for transport in [Transport.ui, .cli] {
            for rule in [plain, code, plainLink, codeLink] {
                XCTAssertTrue(transport.mayRun(rule), "\(transport) \(rule.name)")
            }
        }
        // mcp (after the user's yes, ADR-0073): only rules opened to the outside.
        XCTAssertFalse(Transport.mcp.mayRun(plain))
        XCTAssertFalse(Transport.mcp.mayRun(code))
        XCTAssertTrue(Transport.mcp.mayRun(plainLink))
        XCTAssertTrue(Transport.mcp.mayRun(codeLink))
        // url: only rules the user opened to links, code included (the user opted in).
        XCTAssertFalse(Transport.url.mayRun(plain))
        XCTAssertFalse(Transport.url.mayRun(code))
        XCTAssertTrue(Transport.url.mayRun(plainLink))
        XCTAssertTrue(Transport.url.mayRun(codeLink))
        // http: only opened rules, and never code.
        XCTAssertFalse(Transport.http.mayRun(plain))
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
            XCTAssertEqual(Transport.http.decision(for: command), .deny)
            XCTAssertEqual(Transport.mcp.decision(for: command), .deny)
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
        XCTAssertEqual(Transport.mcp.decision(for: start), .deny)
    }

    func testCancelRecordingPolicyOnEveryTransport() {
        let cancel = Command.cancelTriggerRecording
        XCTAssertEqual(Transport.ui.decision(for: cancel), .allow)
        XCTAssertEqual(Transport.cli.decision(for: cancel), .allow)
        XCTAssertEqual(Transport.url.decision(for: cancel), .deny)
        XCTAssertEqual(Transport.http.decision(for: cancel), .deny, "not one of dex's verbs (ADR-0073)")
        XCTAssertEqual(Transport.mcp.decision(for: cancel), .deny)
    }

    // System gesture conflicts (#7): reading the trackpad settings changes nothing.
    func testListSystemGesturesIsReadOnEveryTransport() {
        let list = Command.listSystemGestures
        XCTAssertEqual(list.risk, .read)
        XCTAssertEqual(Transport.ui.decision(for: list), .allow)
        XCTAssertEqual(Transport.cli.decision(for: list), .allow)
        XCTAssertEqual(Transport.url.decision(for: list), .deny)
        XCTAssertEqual(Transport.http.decision(for: list), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: list), .deny)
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

    // MARK: - Fixtures from real fingers (ADR-0007, #4)

    private struct Fixture {
        let name: String
        let recording: TouchRecording
        var expected: [Trigger] { recording.header.expected.map { [$0] } ?? [] }
    }

    /// Every `*.jsonl` in Fixtures/touches (not in subfolders). Fails if there are none: a missing
    /// folder must not pass as "nothing to check".
    private func fixtures() throws -> [Fixture] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil), "no Fixtures folder")
            .appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty, "no touch recordings in \(dir.path)")
        return try files.map { file in
            Fixture(name: file.lastPathComponent,
                    recording: try TouchRecording.decode(String(contentsOf: file, encoding: .utf8)))
        }
    }

    /// Every tap, swipe and pinch for 3 to 5 fingers. Taps are armed in every zone of `precision`, so
    /// the recognizer reports the zone exactly as precisely as the expectation needs.
    ///
    /// `own` is what a recording is expected to fire. A few kinds are recognized only while a rule of their own
    /// kind is armed (diagonals, edge swipes, rotations, holds, 1-2 finger taps, 2-finger pinches): for such an
    /// expectation the whole family of that kind is armed on top, so the recording still has to be told apart
    /// from every sibling, and an old recording has to stay what it was with all of them armed.
    static func broadTriggers(zonePrecision precision: TapZone.Precision, own: Trigger? = nil) -> Set<Trigger> {
        var triggers = ownFamily(of: own, zonePrecision: precision)
        for fingers in 3...5 {
            if precision == .none {
                triggers.insert(.trackpadTap(fingers: fingers))
            } else {
                for zone in TapZone.allCases where zone.precision == precision {
                    triggers.insert(.trackpadTap(fingers: fingers, zone: zone))
                }
            }
            for direction in SwipeDirection.allCases {
                triggers.insert(.trackpadSwipe(fingers: fingers, direction: direction))
            }
            for direction in PinchDirection.allCases {
                triggers.insert(.trackpadPinch(fingers: fingers, direction: direction))
            }
        }
        return triggers
    }

    /// A fixture near a threshold measured in millimetres, so the same normalized frames, read as another device's
    /// size, are another gesture: swipe3-down-right-03 is 21° off straight on the Magic Trackpad and 18.8°, in the
    /// dead band, as the built-in one (ADR-0041). The tests that re-tag every recording as each device size skip
    /// it: a real touch on a trackpad of another shape would not have the same frames.
    static let onlyOnItsOwnDevice: Set<String> = ["swipe3-down-right-03.dexterity-touches.jsonl"]

    /// The family of `expected` when its kind needs a rule of its own to be recognized at all (see `broadTriggers`).
    static func ownFamily(of expected: Trigger?, zonePrecision precision: TapZone.Precision) -> Set<Trigger> {
        var family = Set<Trigger>()
        switch expected {
        case .trackpadSwipe(_, let direction)? where direction.isDiagonal:
            for n in 3...5 { for d in SwipeDirection.diagonals { family.insert(.trackpadSwipe(fingers: n, direction: d)) } }
        case .trackpadEdgeSwipe?:
            for edge in SwipeEdge.allCases { family.insert(.trackpadEdgeSwipe(edge: edge)) }
        case .trackpadRotate?:
            for n in 2...5 { for d in RotateDirection.allCases { family.insert(.trackpadRotate(fingers: n, direction: d)) } }
        case .trackpadHold?:
            for n in 2...5 { family.insert(.trackpadHold(fingers: n)) }
        case .trackpadPinch(2, _)?:
            for d in PinchDirection.allCases { family.insert(.trackpadPinch(fingers: 2, direction: d)) }
        case .trackpadTap(let n, _)? where n <= 2:
            let zones: [TapZone?] = precision == .none ? [nil] : TapZone.allCases.filter { $0.precision == precision }
            for zone in zones { for fingers in 1...2 { family.insert(.trackpadTap(fingers: fingers, zone: zone)) } }
        default: break
        }
        return family
    }

    private static func zonePrecision(of trigger: Trigger?) -> TapZone.Precision {
        guard case .trackpadTap(_, let zone?) = trigger else { return .none }
        return zone.precision
    }

    /// Every recording in Fixtures/touches must be recognized as its header says (ADR-0007): armed with
    /// exactly the expected trigger, and armed with everything a 3-5 finger rule could use. Noise
    /// (`expected: null`) must fire nothing even then.
    func testFixtureRecordings() throws {
        let settings = GestureSettings()
        for fixture in try fixtures() {
            let expected = fixture.recording.header.expected
            let exact = fixture.recording.replay(activeTriggers: expected.map { [$0] } ?? [], settings: settings)
            XCTAssertEqual(exact, fixture.expected, "\(fixture.name), only the expected trigger armed")
            let broad = Self.broadTriggers(zonePrecision: Self.zonePrecision(of: expected), own: expected)
            XCTAssertEqual(fixture.recording.replay(activeTriggers: broad, settings: settings), fixture.expected,
                           "\(fixture.name), every 3-5 finger trigger armed")
        }
    }

    /// Edge slides (#65) armed on top: every recording fires exactly what it fires today, alone and with
    /// every 3-5 finger trigger, on its own devices and as an unknown device of each kind. None is an
    /// edge slide, so with only the edges armed nothing fires.
    func testFixtureRecordingsWithEdgeSlidesArmed() throws {
        let settings = GestureSettings()
        let edges = Set(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) })
        for fixture in try fixtures() {
            let expected = fixture.recording.header.expected
            XCTAssertEqual(fixture.recording.replay(activeTriggers: edges.union(expected.map { [$0] } ?? []), settings: settings),
                           fixture.expected, "\(fixture.name), expected trigger and the edges armed")
            let broad = Self.broadTriggers(zonePrecision: Self.zonePrecision(of: expected), own: expected).union(edges)
            XCTAssertEqual(fixture.recording.replay(activeTriggers: broad, settings: settings), fixture.expected,
                           "\(fixture.name), every 3-5 finger trigger and the edges armed")
            XCTAssertEqual(fixture.recording.replay(activeTriggers: edges, settings: settings), [],
                           "\(fixture.name), only the edges armed")
            // With a device's size (millimetres) instead of the normalized fallbacks.
            for device in [TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115),
                           TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)]
            where !Self.onlyOnItsOwnDevice.contains(fixture.name) {
                var tagged = fixture.recording
                tagged.header.devices = [device]
                tagged.frames = tagged.frames.map { var f = $0; f.device = 1; return f }
                XCTAssertEqual(tagged.replay(activeTriggers: broad, settings: settings), fixture.expected,
                               "\(fixture.name) as a \(device.kind), everything and the edges armed")
            }
        }
    }

    /// 1- and 2-finger taps and double taps (#55) armed on top of everything else: every recording fires
    /// exactly what it fires today. With double taps armed, an expected tap waits and fires when the wait
    /// runs out (the replay ends every wait). On its own devices and as a device of each size.
    func testFixtureRecordingsWithSmallTapsAndDoubleTapsArmed() throws {
        let settings = GestureSettings()
        let edges = Set(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) })
        for fixture in try fixtures() {
            let expected = fixture.recording.header.expected
            let precision = Self.zonePrecision(of: expected)
            let small = Self.smallAndDoubleTaps(zonePrecision: precision)
            XCTAssertEqual(fixture.recording.replay(activeTriggers: small.union(expected.map { [$0] } ?? []), settings: settings),
                           fixture.expected, "\(fixture.name), expected trigger and the 1-2 finger and double taps armed")
            let all = Self.broadTriggers(zonePrecision: precision, own: expected).union(small).union(edges)
            XCTAssertEqual(fixture.recording.replay(activeTriggers: all, settings: settings), fixture.expected,
                           "\(fixture.name), everything armed")
            for device in [TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115),
                           TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)]
            where !Self.onlyOnItsOwnDevice.contains(fixture.name) {
                var tagged = fixture.recording
                tagged.header.devices = [device]
                tagged.frames = tagged.frames.map { var f = $0; f.device = 1; return f }
                XCTAssertEqual(tagged.replay(activeTriggers: all, settings: settings), fixture.expected,
                               "\(fixture.name) as a \(device.kind), everything armed")
            }
        }
    }

    /// The same recordings as if they had been made live since #55: every finger touching, no button down.
    /// This is a stricter test than the recordings can honestly pass: a still finger of 45 ms
    /// (`noise-touch-01`, "a click or a touch") IS a one-finger tap by shape, and only the button state it
    /// lacks could tell. Every other recording must still fire exactly what it fires today.
    func testFixtureRecordingsAsIfLiveWithSmallTapsArmed() throws {
        let settings = GestureSettings()
        let mayBeATap: [String: Trigger] = ["noise-touch-01.dexterity-touches.jsonl": .trackpadTap(fingers: 1)]
        for fixture in try fixtures() {
            let expected = fixture.recording.header.expected
            let precision = Self.zonePrecision(of: expected)
            let all = Self.broadTriggers(zonePrecision: precision, own: expected).union(Self.smallAndDoubleTaps(zonePrecision: precision))
            var live = fixture.recording
            live.frames = live.frames.map { frame in
                var f = frame
                f.touches = f.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t }
                if !f.touches.isEmpty { f.pressed = f.pressed ?? false }
                return f
            }
            let fired = live.replay(activeTriggers: all, settings: settings)
            if let tap = mayBeATap[fixture.name] {
                XCTAssertEqual(fired.map { $0.withTapZone(nil) }, [tap], "\(fixture.name): by shape, a tap")
            } else {
                XCTAssertEqual(fired, fixture.expected, "\(fixture.name) as if live, everything armed")
            }
        }
    }

    /// One arbiter for hours, with 1-2 finger taps and double taps armed (#55): the fixtures of each kind one
    /// after another, 0.5 s apart, as if live. A waiting tap ends as the trackpad module's timer would end it,
    /// before the next fixture lands; so a tap never pairs with the next fixture into a double tap.
    func testFixturesOfOneKindInARowWithDoubleTapsArmed() throws {
        let settings = GestureSettings()
        let groups = Dictionary(grouping: try fixtures()) { $0.recording.header.expected }
        for (expected, group) in groups {
            let precision = Self.zonePrecision(of: expected)
            let arbiter = GestureArbiter(settings: settings)
            arbiter.configure(activeTriggers: Self.broadTriggers(zonePrecision: precision, own: expected)
                                .union(Self.smallAndDoubleTaps(zonePrecision: precision)), settings: settings)
            var clock = 0.0
            for fixture in group where fixture.name != "noise-touch-01.dexterity-touches.jsonl" {
                var events: [GestureEvent] = []
                var last = clock
                for frame in fixture.recording.frames {
                    last = clock + frame.timestamp
                    let touches = frame.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t }
                    events += arbiter.processEvents(TouchFrame(timestamp: last, touches: touches,
                                                               pressed: touches.isEmpty ? nil : false))
                }
                if fixture.recording.frames.last?.touches.isEmpty == false {
                    last += 0.01
                    events += arbiter.processEvents(TouchFrame(timestamp: last, touches: []))
                }
                if let token = arbiter.waitingToken { events += arbiter.expireWaitingTap(token: token) }
                XCTAssertEqual(events.compactMap(\.firedTrigger), fixture.expected, "\(fixture.name) in a row, double taps armed")
                clock = last + 0.5
            }
        }
    }

    /// Taps with 1 and 2 fingers in every zone of `precision`, and double taps with 1 to 5 fingers there.
    static func smallAndDoubleTaps(zonePrecision precision: TapZone.Precision) -> Set<Trigger> {
        let zones: [TapZone?] = precision == .none ? [nil] : TapZone.allCases.filter { $0.precision == precision }
        var triggers = Set<Trigger>()
        for zone in zones {
            for fingers in 1...2 { triggers.insert(.trackpadTap(fingers: fingers, zone: zone)) }
            for fingers in 1...5 { triggers.insert(.trackpadDoubleTap(fingers: fingers, zone: zone)) }
        }
        return triggers
    }

    /// Live input goes through one arbiter for hours: replay the fixtures of each kind one after
    /// another through ONE arbiter, each starting 0.5 s after the previous one lifted.
    func testFixturesOfOneKindInARow() throws {
        let settings = GestureSettings()
        let groups = Dictionary(grouping: try fixtures()) { $0.recording.header.expected }
        for (expected, group) in groups {
            let arbiter = GestureArbiter(settings: settings)
            arbiter.configure(activeTriggers: Self.broadTriggers(zonePrecision: Self.zonePrecision(of: expected), own: expected),
                              settings: settings)
            // A 1-2 finger tap needs each finger's phase and the button state (ADR-0039): as live input has them.
            var smallTap = false
            if case .trackpadTap(let n, _)? = expected, n <= 2 { smallTap = true }
            var clock = 0.0
            for fixture in group {
                var fired: [Trigger] = []
                var last = clock
                for frame in fixture.recording.frames {
                    last = clock + frame.timestamp
                    let touches = smallTap ? frame.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t } : frame.touches
                    fired += arbiter.process(TouchFrame(timestamp: last, touches: touches, pressed: smallTap && !touches.isEmpty ? false : nil))
                }
                if fixture.recording.frames.last?.touches.isEmpty == false {
                    last += 0.01
                    fired += arbiter.process(TouchFrame(timestamp: last, touches: []))
                }
                XCTAssertEqual(fired, fixture.expected, "\(fixture.name) in a row with the others like it")
                clock = last + 0.5
            }
        }
    }

    /// Issue #4 asks for at least 20 real sessions of each default gesture and of noise.
    func testEnoughFixturesOfEachKind() throws {
        let counts = Dictionary(grouping: try fixtures()) { $0.recording.header.expected }.mapValues(\.count)
        let kinds: [Trigger?] = [
            .trackpadTap(fingers: 4, zone: .upper), .trackpadTap(fingers: 4, zone: .lower),
            .trackpadTap(fingers: 5), .trackpadSwipe(fingers: 4, direction: .down), nil,
        ]
        for kind in kinds {
            XCTAssertGreaterThanOrEqual(counts[kind] ?? 0, 20, kind?.title ?? "noise")
        }
    }

    /// The owner's first tap after an idle trackpad: its first frame is 940.669 s older than the second
    /// (GestureArbiter rule 5). It must stay in the fixtures and be recognized.
    func testFirstTapAfterIdleFixture() throws {
        let fixture = try XCTUnwrap(try fixtures().first { $0.name == "tap4-upper-01.dexterity-touches.jsonl" })
        let frames = fixture.recording.frames
        XCTAssertGreaterThan(frames[1].timestamp - frames[0].timestamp, GestureArbiter.staleFirstFrameGap)
        XCTAssertEqual(fixture.recording.header.expected, .trackpadTap(fingers: 4, zone: .upper))
        XCTAssertEqual(fixture.recording.replay(activeTriggers: [.trackpadTap(fingers: 4, zone: .upper)], settings: GestureSettings()),
                       [.trackpadTap(fingers: 4, zone: .upper)])
    }
}

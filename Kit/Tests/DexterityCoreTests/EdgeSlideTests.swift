import XCTest
@testable import DexterityCore

/// Edge slides (#65, ADR-0036): the recognizer, the arbiter's began/changed/ended, touch sessions.
/// Synthetic frames, 10 ms apart, like the trackpad's ~100 Hz.
final class EdgeSlideTests: XCTestCase {
    private let left = Trigger.trackpadEdgeSlide(edge: .left)
    private let right = Trigger.trackpadEdgeSlide(edge: .right)
    private let edges: Set<Trigger> = [.trackpadEdgeSlide(edge: .left), .trackpadEdgeSlide(edge: .right)]
    private let settings = GestureSettings()
    /// A Magic Trackpad's surface, as #53 reports it.
    private let magicTrackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115)

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil, settings: GestureSettings? = nil) -> GestureArbiter {
        let a = GestureArbiter(settings: settings ?? self.settings, device: device)
        a.configure(activeTriggers: triggers, settings: settings ?? self.settings)
        return a
    }

    private func frame(_ t: Double, _ points: [(Double, Double)], ids: [Int]? = nil) -> TouchFrame {
        TouchFrame(timestamp: t, touches: points.enumerated().map { i, p in
            TouchPoint(id: ids?[i] ?? i + 1, x: p.0, y: p.1)
        })
    }

    /// One finger along a path: (x, y) per frame, 10 ms apart from `t`, then a lift.
    private func path(_ points: [(Double, Double)], from t: Double = 0, lift: Bool = true) -> [TouchFrame] {
        var frames = points.enumerated().map { i, p in frame(t + Double(i) * 0.01, [p]) }
        if lift { frames.append(TouchFrame(timestamp: t + Double(points.count) * 0.01, touches: [])) }
        return frames
    }

    /// Frames as the trackpad module hands them over (#55): every finger touching, no button down.
    private func live(_ frames: [TouchFrame]) -> [TouchFrame] {
        frames.map { frame in
            var f = frame
            f.touches = f.touches.map { var t = $0; t.phase = .touching; return t }
            f.pressed = f.touches.isEmpty ? nil : false
            return f
        }
    }

    /// A straight line of `count` frames from `a` to `b`.
    private func line(_ a: (Double, Double), _ b: (Double, Double), count: Int) -> [(Double, Double)] {
        (0..<count).map { i in
            let f = Double(i) / Double(count - 1)
            return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
        }
    }

    private func events(_ a: GestureArbiter, _ frames: [TouchFrame], shouldBegin: (Trigger) -> Bool = { _ in true }) -> [GestureEvent] {
        frames.flatMap { a.processEvents($0, shouldBegin: shouldBegin) }
    }

    private func kinds(_ list: [GestureEvent]) -> [String] {
        list.map { event in
            switch event {
            case .fired(let t): return "fired \(t)"
            case .began(let t): return "began \(t)"
            case .changed: return "changed"
            case .ended(let t, _): return "ended \(t)"
            case .waiting(let t, _, _): return "waiting \(t)"
            case .resolved(let t): return "resolved \(t)"
            case .expired(let t): return "expired \(t)"
            case .holding(let t, _, _): return "holding \(t)"
            }
        }
    }

    private func progresses(_ list: [GestureEvent]) -> [Double] {
        list.compactMap { if case .changed(_, let p) = $0 { return p } else { return nil } }
    }

    // MARK: - Starting

    func testFreshTouchOnTheLeftEdgeSlidingUpBeginsFollowsAndEndsOnLift() {
        let a = arbiter(edges)
        let list = events(a, path(line((0.02, 0.2), (0.02, 0.8), count: 31)))
        XCTAssertEqual(list.first, .began(left))
        XCTAssertEqual(list.last, .ended(left, reason: .lifted))
        XCTAssertEqual(list.filter { $0 == .began(left) }.count, 1)
        let p = progresses(list)
        XCTAssertFalse(p.isEmpty)
        XCTAssertEqual(p, p.sorted(), "up is more, all the way")
        XCTAssertGreaterThan(p.last!, 0.8, "0.6 of the height with the normalized full range (0.6) is about 100 %")
    }

    func testRightEdgeSlidingDownGoesNegative() {
        let a = arbiter(edges)
        let list = events(a, path(line((0.985, 0.8), (0.985, 0.3), count: 26)))
        XCTAssertEqual(list.first, .began(right))
        XCTAssertLessThan(progresses(list).last!, -0.5)
        XCTAssertEqual(list.last, .ended(right, reason: .lifted))
    }

    func testTurningRoundFollowsBothDirections() {
        let a = arbiter(edges)
        let up = line((0.02, 0.3), (0.02, 0.6), count: 16)
        let down = line((0.02, 0.6), (0.02, 0.4), count: 11).dropFirst()
        let p = progresses(events(a, path(up + down)))
        let top = p.max()!
        XCTAssertGreaterThan(top, 0.3)
        XCTAssertLessThan(p.last!, top - 0.25, "it follows back down at once")
    }

    func testOnlyArmedEdgesBegin() {
        let a = arbiter([left])
        XCTAssertEqual(events(a, path(line((0.985, 0.2), (0.985, 0.8), count: 31))), [], "the right edge has no rule")
        XCTAssertEqual(events(a, path(line((0.02, 0.2), (0.02, 0.8), count: 31), from: 1)).first, .began(left))
    }

    func testNothingWaitsForEdgesWithoutARule() {
        let a = arbiter([.trackpadTap(fingers: 4)])
        XCTAssertFalse(a.recognizers.contains { $0 is EdgeSlideRecognizer })
        XCTAssertEqual(events(a, path(line((0.02, 0.2), (0.02, 0.8), count: 31))), [])
    }

    // MARK: - The owner's rule: only a fresh touch

    func testFingerThatSlidesToTheEdgeFromElsewhereNeverStarts() {
        let a = arbiter(edges)
        // Pointing from the middle to the left edge, then along it for three seconds.
        let toEdge = line((0.5, 0.5), (0.02, 0.5), count: 30)
        let along = line((0.02, 0.5), (0.02, 0.95), count: 300).dropFirst()
        let downAgain = line((0.02, 0.95), (0.02, 0.05), count: 300).dropFirst()
        XCTAssertEqual(events(a, path(toEdge + along + downAgain)), [])
    }

    func testTwoFingersLandingNeverStart() {
        let a = arbiter(edges)
        let frames = (0..<30).map { i in frame(Double(i) * 0.01, [(0.02, 0.2 + Double(i) * 0.02), (0.3, 0.2 + Double(i) * 0.02)]) }
        XCTAssertEqual(events(a, frames + [TouchFrame(timestamp: 0.3, touches: [])]), [])
    }

    func testSecondFingerBeforeTheStartFailsIt() {
        let a = arbiter(edges)
        var frames = [frame(0, [(0.02, 0.3)]), frame(0.01, [(0.02, 0.3)]), frame(0.02, [(0.02, 0.3), (0.4, 0.4)])]
        frames += (0..<30).map { i in frame(0.03 + Double(i) * 0.01, [(0.02, 0.3 + Double(i) * 0.02)]) }
        frames.append(TouchFrame(timestamp: 0.4, touches: []))
        XCTAssertEqual(events(a, frames), [])
    }

    func testSecondFingerAfterTheStartEndsIt() {
        let a = arbiter(edges)
        var frames = path(line((0.02, 0.2), (0.02, 0.5), count: 16), lift: false)
        frames.append(frame(0.2, [(0.02, 0.5), (0.5, 0.5)]))
        frames += (0..<10).map { i in frame(0.21 + Double(i) * 0.01, [(0.02, 0.5 + Double(i) * 0.02), (0.5, 0.5)]) }
        frames.append(TouchFrame(timestamp: 0.4, touches: []))
        let list = events(a, frames)
        XCTAssertEqual(list.first, .began(left))
        XCTAssertEqual(list.last, .ended(left, reason: .interrupted))
        XCTAssertEqual(list.filter { if case .ended = $0 { return true } else { return false } }.count, 1)
        let afterEnd = list.drop { $0 != .ended(left, reason: .interrupted) }.dropFirst()
        XCTAssertTrue(afterEnd.isEmpty, "nothing after the second finger, not even at the lift")
    }

    func testMovingInwardsAtTheStartIsPointing() {
        let a = arbiter(edges)
        // Lands on the edge, then goes into the middle.
        XCTAssertEqual(events(a, path(line((0.03, 0.3), (0.3, 0.45), count: 30))), [])
        // More along the edge than away from it, but at 37°.
        XCTAssertEqual(events(a, path(line((0.02, 0.3), (0.17, 0.5), count: 30), from: 2)), [])
        // At 20° it does start: only the angle made the difference.
        XCTAssertEqual(events(a, path(line((0.02, 0.3), (0.075, 0.45), count: 30), from: 4)).first, .began(left))
    }

    func testMovingAcrossTheEdgeAtTheStartIsPointing() {
        let a = arbiter(edges, device: magicTrackpad)
        // 4.5 mm across, 2 mm along: inside the strip, but at 66° from the edge.
        let start = (0.005, 0.5), end = (0.005 + 4.5 / 160, 0.5 + 2.0 / 115)
        XCTAssertEqual(events(a, path(line(start, end, count: 10) + line(end, (end.0, 0.9), count: 20).dropFirst())), [])
    }

    func testATouchATapOrAClickAtTheEdgeStaysWhatItWas() {
        let tap1 = Trigger.trackpadTap(fingers: 1)
        let a = arbiter(edges.union([tap1]))
        // A short still touch: the 1-finger tap rule fires as without edge rules. Since #55 a 1-finger tap
        // needs what a live frame carries (the finger's phase, the button state), so these frames have it.
        XCTAssertEqual(events(a, live(path(Array(repeating: (0.02, 0.5), count: 10)))), [.fired(tap1)])
        // A long still press (a click) and a rest: nothing.
        XCTAssertEqual(events(a, path(Array(repeating: (0.985, 0.5), count: 120), from: 1)), [])
    }

    func testRestingBeforeMovingIsNotASlide() {
        let a = arbiter(edges)
        let rest = Array(repeating: (0.02, 0.3), count: 100)  // 1 s: a thumb or a palm at the edge
        XCTAssertEqual(events(a, path(rest + line((0.02, 0.3), (0.02, 0.8), count: 30))), [])
    }

    func testRefusedStartIsAsIfItWereNotArmed() {
        let tap4 = Trigger.trackpadTap(fingers: 4)
        let a = arbiter(edges.union([tap4]))
        var asked: [Trigger] = []
        let list = events(a, path(line((0.02, 0.2), (0.02, 0.8), count: 31))) { asked.append($0); return false }
        XCTAssertEqual(list, [])
        XCTAssertEqual(asked, [left], "asked once, at the start")
        // The next session is a fresh one and may begin.
        XCTAssertEqual(events(a, path(line((0.02, 0.2), (0.02, 0.8), count: 31), from: 1)).first, .began(left))
    }

    func testMagicMouseNeverArmsEdges() {
        let mouse = TouchDevice(id: 3, kind: .magicMouse, width: 50, height: 90)
        let a = arbiter(edges, device: mouse)
        XCTAssertFalse(a.recognizers.contains { $0 is EdgeSlideRecognizer })
        XCTAssertEqual(events(a, path(line((0.02, 0.2), (0.02, 0.8), count: 31))), [])
    }

    // MARK: - Millimetres

    func testMillimetresMakeTrackpadsFeelAlike() {
        let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
        // 30 mm up on each: half of the 60 mm full range.
        for device in [builtIn, magicTrackpad] {
            let a = arbiter(edges, device: device)
            let x = 3 / device.width!
            let travel = 30 / device.height!
            let start = 0.2, startDistance = 4 / device.height!
            let list = events(a, path(line((x, start), (x, start + startDistance + travel), count: 60)))
            XCTAssertEqual(list.first, .began(left), "\(device.kind)")
            XCTAssertEqual(progresses(list).last!, 0.5, accuracy: 0.03, "\(device.kind)")
        }
        // The strip is 12 mm wide on both: a finger that lands 11 mm from the edge slides, 14 mm does not.
        for device in [builtIn, magicTrackpad] {
            let a = arbiter(edges, device: device)
            let inside = 11 / device.width!, outside = 14 / device.width!
            XCTAssertEqual(events(a, path(line((inside, 0.2), (inside, 0.8), count: 31))).first, .began(left), "\(device.kind)")
            XCTAssertEqual(events(a, path(line((outside, 0.2), (outside, 0.8), count: 31), from: 1)), [], "\(device.kind)")
        }
    }

    /// A finger that lands at the strip's inner border may drift a little inwards before the start, not more
    /// (the owner found the first strip, 8 mm with no drift, too narrow).
    func testAFingerMayDriftALittleOutOfTheStripBeforeTheStart() {
        let a = arbiter(edges, device: magicTrackpad)
        // From 11.5 mm to 13.5 mm from the edge within the first 4.5 mm along it (24°), then straight on.
        let landing = (1 - 11.5 / 160, 0.3), drifted = (1 - 13.5 / 160, 0.3 + 4.5 / 115)
        let slide = line(landing, drifted, count: 10) + line(drifted, (drifted.0, 0.8), count: 20).dropFirst()
        XCTAssertEqual(events(a, path(slide)).first, .began(right))
        // Landing where the first one drifted to is not enough.
        XCTAssertEqual(events(a, path(line(drifted, (drifted.0, 0.8), count: 20), from: 1)), [])
    }

    func testInvertY() {
        var flipped = settings
        flipped.invertY = true
        let a = arbiter(edges, settings: flipped)
        // The device's y grows downwards here: moving to a smaller y is up.
        let p = progresses(events(a, path(line((0.02, 0.8), (0.02, 0.3), count: 26))))
        XCTAssertGreaterThan(p.last!, 0.5)
    }

    // MARK: - Every way out ends it once

    func testResetAndReconfigureEndIt() {
        let a = arbiter(edges)
        _ = events(a, path(line((0.02, 0.2), (0.02, 0.5), count: 16), lift: false))
        XCTAssertTrue(a.isContinuing)
        XCTAssertEqual(a.reset(), [.ended(left, reason: .interrupted)])
        XCTAssertEqual(a.reset(), [])

        let b = arbiter(edges)
        _ = events(b, path(line((0.02, 0.2), (0.02, 0.5), count: 16), lift: false))
        XCTAssertEqual(b.configure(activeTriggers: edges, settings: settings), [.ended(left, reason: .interrupted)])
        // Silent until the lift (rule 4), and the lift reports nothing more.
        XCTAssertEqual(events(b, [frame(0.3, [(0.02, 0.6)]), TouchFrame(timestamp: 0.31, touches: [])]), [])
    }

    func testTimeGoingBackwardsEndsIt() {
        let a = arbiter(edges)
        var frames = path(line((0.02, 0.2), (0.02, 0.5), count: 16), from: 10, lift: false)
        frames.append(frame(5, [(0.02, 0.6)]))
        frames.append(frame(5.01, [(0.02, 0.7)]))
        frames.append(TouchFrame(timestamp: 5.02, touches: []))
        let list = events(a, frames)
        XCTAssertEqual(list.filter { $0 == .ended(left, reason: .interrupted) }.count, 1)
        XCTAssertEqual(list.last, .ended(left, reason: .interrupted))
    }

    func testAGoneDeviceEndsItsSlideOnly() {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: edges, settings: settings)
        let other = TouchDevice(id: 8, kind: .builtInTrackpad, width: 120, height: 75)
        sessions.setDevices([magicTrackpad, other])
        var list: [GestureEvent] = []
        for f in path(line((0.02, 0.2), (0.02, 0.5), count: 16), lift: false) {
            var tagged = f
            tagged.device = magicTrackpad.id
            list += sessions.processEvents(tagged) { _ in true }
        }
        XCTAssertEqual(list.first, .began(left))
        let ended = sessions.setDevices([other])
        XCTAssertEqual(ended.map(\.device), [magicTrackpad.id])
        XCTAssertEqual(ended.map(\.event), [.ended(left, reason: .interrupted)])
        XCTAssertTrue(sessions.setDevices([]).isEmpty, "the other device had nothing under way")
    }

    func testRecordingsSeeAStartAsTheTrigger() {
        let recording = TouchRecording(expected: left, frames: path(line((0.02, 0.2), (0.02, 0.8), count: 31)))
        XCTAssertEqual(recording.replay(activeTriggers: edges, settings: settings), [left])
        XCTAssertEqual(recording.replay(activeTriggers: [right], settings: settings), [])
    }
}

/// Clamped level steps compose exactly (#65, ADR-0036).
final class LevelStepTests: XCTestCase {
    private func sequential(_ start: Double, _ deltas: [Double]) -> Double {
        deltas.reduce(start) { min(1, max(0, $0 + $1)) }
    }

    func testComposedStepEqualsEveryFrameInTurn() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            let start = Double.random(in: 0...1, using: &generator)
            let deltas = (0..<Int.random(in: 1...40, using: &generator)).map { _ in Double.random(in: -0.3...0.3, using: &generator) }
            var step = LevelStep()
            deltas.forEach { step.add($0) }
            XCTAssertEqual(step.apply(to: start), sequential(start, deltas), accuracy: 1e-9)
        }
    }

    func testTurningRoundAtTheTopRespondsAtOnce() {
        var step = LevelStep()
        step.add(0.5)    // far past the top from 0.9
        step.add(-0.1)   // and back a little
        XCTAssertEqual(step.apply(to: 0.9), 0.9, accuracy: 1e-9, "down from 100 %, not from 140 %")
        var bottom = LevelStep()
        bottom.add(-0.8)
        bottom.add(0.05)
        XCTAssertEqual(bottom.apply(to: 0.2), 0.05, accuracy: 1e-9)
    }

    func testIdentity() {
        var step = LevelStep()
        XCTAssertTrue(step.isIdentity)
        step.add(0)
        step.add(.nan)
        XCTAssertTrue(step.isIdentity)
        XCTAssertEqual(step.apply(to: 0.37), 0.37)
    }
}

/// Edge rules as data: formats, index, approvals, policy, editor (#65).
final class EdgeRuleTests: XCTestCase {
    private let volumeRule = Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume)])

    func testJSONFormat() throws {
        let json = """
        {"rules": [
          {"name": "Brightness", "trigger": {"trackpadEdgeSlide": {"edge": "left"}}, "actions": [{"adjustLevel": {"level": "brightness"}}]},
          {"name": "Later", "trigger": {"trackpadEdgeSlide": {"edge": "top"}}, "actions": [{"adjustLevel": {"level": "volume"}}]},
          {"name": "Contrast", "trigger": {"trackpadEdgeSlide": {"edge": "right"}}, "actions": [{"adjustLevel": {"level": "contrast"}}]}
        ]}
        """
        let file = try JSONDecoder().decode(RuleFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.rules.map(\.trigger), [.trackpadEdgeSlide(edge: .left)])
        XCTAssertEqual(file.rules.first?.actions, [.adjustLevel(level: .brightness)])
        // An edge or a level this version does not know: unreadable, skipped and kept (ADR-0030).
        XCTAssertEqual(file.unreadableRules.map(\.name), ["Later", "Contrast"])
        let encoded = String(decoding: try JSONEncoder().encode(volumeRule), as: UTF8.self)
        XCTAssertTrue(encoded.contains(#""trackpadEdgeSlide":{"edge":"right"}"#), encoded)
        XCTAssertTrue(encoded.contains(#""adjustLevel":{"level":"volume"}"#), encoded)
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: Data(encoded.utf8)), volumeRule)
    }

    func testWellFormedness() {
        XCTAssertTrue(volumeRule.isWellFormed)
        XCTAssertEqual(volumeRule.followedLevel, .volume)
        let extra = Rule(name: "x", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .volume), .hideFrontApp])
        let discrete = Rule(name: "y", trigger: .trackpadEdgeSlide(edge: .left), actions: [.hideFrontApp])
        let levelOnTap = Rule(name: "z", trigger: .trackpadTap(fingers: 4), actions: [.adjustLevel(level: .volume)])
        for rule in [extra, discrete, levelOnTap] {
            XCTAssertFalse(rule.isWellFormed, rule.name)
            XCTAssertNil(rule.followedLevel, rule.name)
        }
        // The index leaves such rules out: nothing is armed for them, and no key or tap is taken.
        let index = RuleIndex(rules: [extra, discrete, levelOnTap], excludedApps: [])
        XCTAssertTrue(index.activeTriggers.isEmpty)
        XCTAssertEqual(RuleIndex(rules: [volumeRule], excludedApps: []).activeTriggers, [.trackpadEdgeSlide(edge: .right)])
    }

    func testNoApprovalAndModifyRisk() {
        XCTAssertFalse(volumeRule.needsApproval)
        XCTAssertFalse(volumeRule.executesCode)
        XCTAssertEqual(Command.upsertRule(rule: volumeRule).risk, .modify)
        XCTAssertEqual(Command.runActions(actions: [.adjustLevel(level: .brightness)]).risk, .run)
        // The fingerprint tells edges and levels apart.
        let left = Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .volume)])
        let brightness = Rule(name: "Volume", trigger: .trackpadEdgeSlide(edge: .right), actions: [.adjustLevel(level: .brightness)])
        XCTAssertEqual(Set([volumeRule.fingerprint, left.fingerprint, brightness.fingerprint]).count, 3)
        XCTAssertTrue(ApprovalDisplay.items(volumeRule).isEmpty)
    }

    func testListSystemLevelsIsAReadOnEveryTransport() {
        let list = Command.listSystemLevels
        XCTAssertEqual(list.risk, .read)
        XCTAssertEqual(Transport.ui.decision(for: list), .allow)
        XCTAssertEqual(Transport.cli.decision(for: list), .allow)
        XCTAssertEqual(Transport.url.decision(for: list), .deny)
        // ADR-0073: other programs and agents get only what `dex` offers.
        XCTAssertEqual(Transport.http.decision(for: list), .deny)
        XCTAssertEqual(Transport.mcp.decision(for: list), .deny)
        XCTAssertEqual(list.summary, "Read which levels (brightness, volume) edge slides can change")
        let result = CommandResult.systemLevels([SystemLevelInfo(level: .brightness, unavailable: .noAdjustableDisplay),
                                                 SystemLevelInfo(level: .volume, unavailable: nil)])
        XCTAssertEqual(try JSONDecoder().decode(CommandResult.self, from: JSONEncoder().encode(result)), result)
    }

    func testDefaultRulesAreOffAndArmNothing() {
        let defaults = RuleFile.defaultRules.rules.filter { $0.trigger.isContinuous }
        // The two edge sliders, the volume on a 3-finger turn (#86) and the windows on a 5-finger slide (#88, ADR-0044).
        XCTAssertEqual(defaults.map(\.trigger), [.trackpadEdgeSlide(edge: .left), .trackpadEdgeSlide(edge: .right),
                                                  .trackpadTurn(fingers: 3), .trackpadSlide(fingers: 5, axis: .horizontal)])
        XCTAssertEqual(defaults.map(\.actions), [[.adjustLevel(level: .brightness)], [.adjustLevel(level: .volume)],
                                                  [.adjustLevel(level: .volume)],
                                                  [.switchWindows(style: .windows, pick: .lift)]])
        XCTAssertTrue(defaults.allSatisfy { !$0.enabled })
        let armed = RuleIndex(rules: RuleFile.defaultRules.rules, excludedApps: []).activeTriggers
        XCTAssertFalse(armed.contains { $0.isContinuous })
    }

    func testEditorPicksTheLevelOfTheEdge() {
        var draft = RuleDraft()
        draft.setTrigger(.trackpadEdgeSlide(edge: .left))
        XCTAssertEqual(draft.actions.map(\.action), [.adjustLevel(level: .brightness)])
        XCTAssertTrue(draft.canSave)
        var volume = RuleDraft()
        volume.setTrigger(.trackpadEdgeSlide(edge: .right))
        XCTAssertEqual(volume.actions.map(\.action), [.adjustLevel(level: .volume)])
        // Actions already there are kept; the draft says what is wrong.
        var mixed = RuleDraft(actions: [DraftAction(action: .hideFrontApp)])
        mixed.setTrigger(.trackpadEdgeSlide(edge: .right))
        XCTAssertEqual(mixed.actions.map(\.action), [.hideFrontApp])
        XCTAssertEqual(mixed.problems, [.continuousNeedsOneLevel])
        mixed.addAction(.adjustLevel)
        XCTAssertEqual(mixed.problems, [.continuousNeedsOneLevel])
        var tap = RuleDraft()
        tap.setTrigger(.trackpadTap(fingers: 4))
        tap.addAction(.adjustLevel)
        XCTAssertEqual(tap.problems, [.levelNeedsContinuousTrigger])
        XCTAssertNil(tap.rule)
    }

    func testCatalogsOfferEdgesAndLevels() {
        let entries = TriggerCatalog.entries.filter { $0.group == .edge }
        XCTAssertEqual(entries.map(\.trigger), [.trackpadEdgeSlide(edge: .left), .trackpadEdgeSlide(edge: .right)])
        // The slides with 3-5 fingers (#84) change the same levels: a search for them finds those too.
        let everyLevelTrigger = Set(entries.map(\.trigger)).union(TriggerCatalog.slideTriggers)
            .union(TriggerCatalog.turnTriggers).union(TriggerCatalog.spreadTriggers)
        XCTAssertEqual(Set(TriggerCatalog.search("volume").map(\.trigger)), everyLevelTrigger)
        XCTAssertEqual(Set(Loc.$override.withValue("de") { TriggerCatalog.search("Lautstärke") }.map(\.trigger)),
                       everyLevelTrigger)
        XCTAssertTrue(ActionCatalog.search("brightness").contains(.adjustLevel))
        XCTAssertEqual(ActionKind.adjustLevel.parameter, .level)
        XCTAssertFalse(ActionKind.adjustLevel.executesCode)
        let action = Action.adjustLevel(level: .brightness)
        XCTAssertEqual(action.withSystemLevel(.volume), .adjustLevel(level: .volume))
        XCTAssertEqual(action.systemLevel, .brightness)
        XCTAssertNil(ActionCatalog.problem(in: action))
        XCTAssertEqual(volumeRule.sentence, "When Slide along the right edge in any app, do Adjust volume")
    }

    func testIndicator() {
        let muted = LevelIndicator(level: .volume, value: 0.4, muted: true)
        XCTAssertEqual(muted.symbol, "speaker.slash.fill")
        XCTAssertEqual(muted.accessibilityValue, "Muted")
        let loud = LevelIndicator(level: .volume, value: 0.8)
        XCTAssertEqual(loud.symbol, "speaker.wave.3.fill")
        XCTAssertEqual(loud.percent, 80)
        XCTAssertEqual(loud.accessibilityValue, "80%")
        XCTAssertEqual(Loc.$override.withValue("de") { loud.accessibilityValue }, "80\u{00A0}%")
        let none = LevelIndicator(level: .brightness, reading: .unavailable(.noAdjustableDisplay))
        XCTAssertNil(none.value)
        XCTAssertEqual(none.accessibilityValue, "This Mac has no display whose brightness macOS can change.")
    }
}

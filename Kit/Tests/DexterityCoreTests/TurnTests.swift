import XCTest
@testable import DexterityCore

/// Turns with 2-5 fingers (#86, ADR-0044): the recognizer on `RotateMeasure`, its place in the arbiter, the format,
/// the Rules window and the real rotations replayed with turns armed.
final class TurnTests: XCTestCase {
    private let settings = GestureSettings()
    private static let magicTrackpad = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private static let builtIn = TouchDevice(id: 1, kind: .builtInTrackpad, width: 120, height: 75)
    private static let mouse = TouchDevice(id: 1, kind: .magicMouse, width: 50, height: 70)
    private static let devices: [TouchDevice?] = [nil, magicTrackpad, builtIn]

    private func turn(_ fingers: Int) -> Trigger { .trackpadTurn(fingers: fingers) }
    private func rotate(_ fingers: Int, _ direction: RotateDirection) -> Trigger { .trackpadRotate(fingers: fingers, direction: direction) }
    private func rotations(_ fingers: Int) -> Set<Trigger> { Set(RotateDirection.allCases.map { rotate(fingers, $0) }) }
    private var everyRotation: Set<Trigger> { Set((2...5).flatMap { rotations($0) }) }
    private var everyTurn: Set<Trigger> { Set((2...5).map { turn($0) }) }

    private func arbiter(_ triggers: Set<Trigger>, device: TouchDevice? = nil, settings: GestureSettings? = nil) -> GestureArbiter {
        let s = settings ?? self.settings
        let arbiter = GestureArbiter(settings: s, device: device)
        arbiter.configure(activeTriggers: triggers, settings: s)
        return arbiter
    }

    private func events(_ arbiter: GestureArbiter, _ frames: [TouchFrame], accept: Bool = true) -> [(index: Int, event: GestureEvent)] {
        var list: [(Int, GestureEvent)] = []
        for (index, frame) in frames.enumerated() {
            for event in arbiter.processEvents(frame, shouldBegin: { _ in accept }) { list.append((index, event)) }
        }
        return list
    }

    private func firstFired(_ list: [(index: Int, event: GestureEvent)]) -> (index: Int, trigger: Trigger)? {
        for (index, event) in list { if case .fired(let t) = event { return (index, t) } }
        return nil
    }

    private func firstBegan(_ list: [(index: Int, event: GestureEvent)]) -> (index: Int, trigger: Trigger)? {
        for (index, event) in list { if case .began(let t) = event { return (index, t) } }
        return nil
    }

    private func progresses(_ list: [(index: Int, event: GestureEvent)]) -> [Double] {
        list.compactMap { if case .changed(_, let p) = $0.event { return p } else { return nil } }
    }

    private func ended(_ list: [(index: Int, event: GestureEvent)]) -> [GestureEndReason] {
        list.compactMap { if case .ended(_, let reason) = $0.event { return reason } else { return nil } }
    }

    /// Counterclockwise by `degrees` evenly over 20 frames (a clockwise turn is negative), then the lift.
    private func turning(_ fingers: Int, _ degrees: Double, device: TouchDevice?) -> [TouchFrame] {
        RotateTests.turning(fingers, degrees, device: device)
    }

    // MARK: - Begins where the rotation is recognized

    /// The turn begins on the very frame its rotation fires, for every count, both ways round, on every device; a
    /// turn that begins takes the rotation (it never fires); refused, the rotation fires on that same frame.
    func testBeginsOnTheFrameItsRotationIsRecognized() {
        for device in Self.devices {
            for n in 2...5 {
                for sign in [1.0, -1.0] {
                    let frames = turning(n, 40 * sign, device: device)
                    let label = "\(n) fingers, \(sign > 0 ? "ccw" : "cw"), \(String(describing: device?.kind))"
                    let fired = firstFired(events(arbiter(rotations(n), device: device), frames))
                    XCTAssertNotNil(fired, label)
                    for armed in [[turn(n)], [turn(n)] + Array(rotations(n)), Array(everyTurn) + Array(everyRotation)] as [[Trigger]] {
                        let accepted = events(arbiter(Set(armed), device: device), frames)
                        XCTAssertEqual(firstBegan(accepted)?.trigger, turn(n), label)
                        XCTAssertEqual(firstBegan(accepted)?.index, fired?.index, "\(label): on the frame its rotation fires")
                        XCTAssertNil(firstFired(accepted), "\(label): a turn that began takes its rotation")
                        XCTAssertEqual(ended(accepted), [.lifted], label)
                        if armed.contains(rotate(n, .clockwise)) {
                            let refused = events(arbiter(Set(armed), device: device), frames, accept: false)
                            XCTAssertNil(firstBegan(refused), label)
                            XCTAssertEqual(firstFired(refused)?.index, fired?.index, "\(label): refused, the rotation fires on the same frame")
                            XCTAssertEqual(firstFired(refused)?.trigger, fired?.trigger, label)
                        }
                    }
                    // Clockwise is more.
                    let last = progresses(events(arbiter([turn(n)], device: device), frames)).last ?? 0
                    XCTAssertEqual(last > 0, sign < 0, "\(label): clockwise is positive")
                }
            }
        }
    }

    /// A turn too small, one that drifts as a scroll does, fingers that change the spread: no turn, as no rotation.
    func testWhatIsNoRotationIsNoTurn() {
        for device in Self.devices {
            XCTAssertNil(firstBegan(events(arbiter([turn(3)], device: device), turning(3, 15, device: device))), "too small")
            let drifting = RotateTests.hand(3, device: device) { f in
                RotateTests.Pose(degrees: 40 * f, drift: (x: 60 * f, y: 0))
            }
            XCTAssertNil(firstBegan(events(arbiter([turn(3)], device: device), drifting)), "the centre moved")
            let pinching = RotateTests.hand(3, device: device) { RotateTests.Pose(degrees: 40 * $0, spread: 1 - 0.6 * $0) }
            XCTAssertNil(firstBegan(events(arbiter([turn(3)], device: device), pinching)), "the spread changed")
            // Another count of fingers: nothing.
            XCTAssertNil(firstBegan(events(arbiter([turn(4)], device: device), turning(3, 60, device: device))))
        }
    }

    func testTwoFingersNeedTheArcOfARotationAndOneFingerHasNoTurn() {
        // One finger at rest and the other circling it: the pointing hand the two-finger ratio exists for.
        for device in Self.devices {
            let width = device?.width ?? 100, height = device?.height ?? 100
            var frames: [TouchFrame] = []
            for step in 0...20 {
                let angle = Double(step) * 2.5 * .pi / 180
                let moving = TouchPoint(id: 2, x: (0.5 * width + 15 * cos(angle)) / width, y: (0.5 * height + 15 * sin(angle)) / height)
                frames.append(TouchFrame(timestamp: Double(step) * 0.015, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5), moving]))
            }
            frames.append(TouchFrame(timestamp: 0.4, touches: []))
            XCTAssertNil(firstBegan(events(arbiter([turn(2)], device: device), frames)), String(describing: device?.kind))
        }
        let one = arbiter(Set([turn(1), turn(6), turn(0)]))
        XCTAssertTrue(one.recognizers.isEmpty, "armed for 2-5 fingers only, whatever a file says")
    }

    func testNeverOnAMagicMouse() {
        let a = arbiter(everyTurn, device: Self.mouse)
        XCTAssertTrue(a.recognizers.isEmpty)
        XCTAssertNil(firstBegan(events(a, turning(2, 60, device: Self.mouse))))
    }

    func testPriorityIsBetweenThePinchAndTheRotation() {
        let a = arbiter(rotations(3).union([turn(3), .trackpadPinch(fingers: 3, direction: .inward)]))
        XCTAssertEqual(a.recognizers.map(\.id), ["pinch.3", "turn.3", "rotate.3"])
        XCTAssertEqual(TurnRecognizer(fingers: 3, settings: settings).priority, 11)
    }

    // MARK: - After the start

    /// The turn counts from the start in units of 120 degrees, unwrapped past 180: 500 degrees is more than four
    /// ranges, and the angle never jumps back.
    func testProgressIs120DegreesFromTheStartAndUnwraps() {
        for device in Self.devices {
            for n in 2...5 {
                for sign in [1.0, -1.0] {
                    let frames = turning(n, 500 * sign, device: device)
                    let list = events(arbiter([turn(n)], device: device), frames)
                    guard let start = firstBegan(list)?.index else { XCTFail("no begin"); continue }
                    let startedAt = Double(start) * 25 // 25 degrees a frame
                    let values = progresses(list)
                    let expected = -sign * (500 - startedAt) / 120
                    XCTAssertEqual(values.last ?? .nan, expected, accuracy: 1e-6, "\(n) fingers, \(String(describing: device?.kind))")
                    XCTAssertGreaterThan(abs(values.last ?? 0), 3, "past 180 degrees and on")
                    // Monotonic: never a jump back at ±180.
                    for pair in zip(values, values.dropFirst()) { XCTAssertGreaterThan(sign < 0 ? pair.1 - pair.0 : pair.0 - pair.1, 0) }
                }
            }
        }
        XCTAssertEqual(settings.continuous.turnFullRangeDegrees, 120)
    }

    /// After the start the centre may travel and the spread may change: only the angle counts.
    func testTheCentresTravelAndTheSpreadAreIgnoredAfterTheStart() {
        for device in Self.devices {
            let frames = RotateTests.hand(3, device: device) { f in
                RotateTests.Pose(degrees: 400 * f, spread: f > 0.25 ? 1 - 0.5 * (f - 0.25) / 0.75 : 1,
                                 drift: (x: f > 0.25 ? 40 * (f - 0.25) : 0, y: f > 0.25 ? -25 * (f - 0.25) : 0))
            }
            let list = events(arbiter([turn(3)], device: device), frames)
            guard let start = firstBegan(list)?.index else { return XCTFail("no begin") }
            XCTAssertEqual(ended(list), [.lifted], "never ended on the way")
            XCTAssertEqual(progresses(list).last ?? .nan, -(400 - 20 * Double(start)) / 120, accuracy: 1e-6)
        }
    }

    /// A frame whose fingers are closer to the centre than the minimum radius adds nothing, and the next frame is
    /// measured from the last frame that was far enough, not from it.
    func testAFrameTooCloseToTheCentreAddsNothingAndIsNoReference() {
        for device in Self.devices {
            let frames = RotateTests.hand(3, device: device) { f in
                let step = Int((f * 20).rounded())
                // The fingers gather at the centre for one frame, where the angle they had is mostly jitter.
                return RotateTests.Pose(degrees: step == 12 ? 20 * 12 + 100 : 20 * Double(step), spread: step == 12 ? 0.1 : 1)
            }
            let list = events(arbiter([turn(3)], device: device), frames)
            guard let start = firstBegan(list)?.index else { return XCTFail("no begin") }
            XCTAssertLessThan(start, 11)
            let values = progresses(list)
            // `values[k]` is the frame start + 1 + k.
            func value(at step: Int) -> Double { values[step - start - 1] }
            XCTAssertEqual(value(at: 12), value(at: 11), accuracy: 1e-9, "the gathered frame adds nothing")
            XCTAssertEqual(value(at: 13), -(20 * 13 - 20 * Double(start)) / 120, accuracy: 1e-6, "measured from the frame before it")
            XCTAssertEqual(ended(list), [.lifted])
        }
    }

    // MARK: - Every way it ends, and why

    private func under(_ fingers: Int = 3, device: TouchDevice? = TurnTests.magicTrackpad) -> (GestureArbiter, [TouchFrame]) {
        let a = arbiter([turn(fingers)], device: device)
        var frames = turning(fingers, -120, device: device)
        frames.removeLast()
        _ = events(a, frames)
        XCTAssertTrue(a.isContinuing)
        return (a, frames)
    }

    func testTheLastFingersLeavingEndsItLifted() {
        let (a, _) = under()
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: [])), [.ended(turn(3), reason: .lifted)])
        XCTAssertFalse(a.isContinuing)
    }

    func testTheFirstFingerLeavingEndsItLiftedOnce() {
        let (a, frames) = under()
        let two = Array(frames.last!.touches.prefix(2))
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: two)), [.ended(turn(3), reason: .lifted)])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: Array(two.prefix(1)))), [])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.02, touches: [])), [])
    }

    func testAFingerLandingInterruptsIt() {
        let (a, frames) = under()
        let more = frames.last!.touches + [TouchPoint(id: 99, x: 0.9, y: 0.9)]
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: more)), [.ended(turn(3), reason: .interrupted)])
    }

    /// One finger lifts and another lands between two frames: the same count, but the angle would jump.
    func testAFingerReplacedBetweenTwoFramesInterruptsIt() {
        let (a, frames) = under()
        var other = frames.last!.touches
        other[0] = TouchPoint(id: 99, x: 0.9, y: 0.9)
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1, touches: other)), [.ended(turn(3), reason: .interrupted)])
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 1.01, touches: other)), [])
    }

    func testResetReconfigureAndCloseInterruptIt() {
        var (a, _) = under()
        XCTAssertEqual(a.reset(), [.ended(turn(3), reason: .interrupted)])
        XCTAssertEqual(a.reset(), [])
        (a, _) = under()
        XCTAssertEqual(a.configure(activeTriggers: [turn(3)], settings: settings), [.ended(turn(3), reason: .interrupted)])
        (a, _) = under()
        XCTAssertEqual(a.close(), [.ended(turn(3), reason: .interrupted)])
    }

    func testTimeGoingBackwardsInterruptsIt() {
        let (a, frames) = under()
        XCTAssertEqual(a.processEvents(TouchFrame(timestamp: 0.0001, touches: frames.last!.touches)),
                       [.ended(turn(3), reason: .interrupted)])
    }

    func testAGoneDeviceInterruptsItsTurnOnly() {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: [turn(3)], settings: settings)
        let other = TouchDevice(id: 8, kind: .builtInTrackpad, width: 120, height: 75)
        sessions.setDevices([Self.magicTrackpad, other])
        var list: [GestureEvent] = []
        var frames = turning(3, 120, device: Self.magicTrackpad)
        frames.removeLast()
        for var frame in frames {
            frame.device = Self.magicTrackpad.id
            list += sessions.processEvents(frame) { _ in true }
        }
        XCTAssertTrue(list.contains { if case .began = $0 { return true } else { return false } })
        let ended = sessions.setDevices([other])
        XCTAssertEqual(ended.map(\.device), [Self.magicTrackpad.id])
        XCTAssertEqual(ended.map(\.event), [.ended(turn(3), reason: .interrupted)])
    }

    /// A click of the trackpad before the turn begins makes it no turn (as no rotation); once it began, a click
    /// does not end it.
    func testAClickBeforeTheStartFailsItAndAfterItEndsNothing() {
        let frames = turning(2, 60, device: Self.magicTrackpad)
        let early = arbiter([turn(2)], device: Self.magicTrackpad)
        var began = false
        for (index, frame) in frames.enumerated() {
            if index == 3 { early.noteClick() }
            began = began || early.processEvents(frame).contains { if case .began = $0 { return true } else { return false } }
        }
        XCTAssertFalse(began)
        let (late, rest) = under()
        late.noteClick()
        XCTAssertTrue(late.isContinuing)
        XCTAssertEqual(late.processEvents(TouchFrame(timestamp: 1, touches: rest.last!.touches)).count, 1)
        XCTAssertTrue(late.isContinuing)
        let r = TurnRecognizer(fingers: 2, settings: settings)
        r.begin(at: frames[0])
        r.clicked()
        XCTAssertEqual(r.miss, .rotateClicked)
    }

    // MARK: - Why it did not begin

    func testTheMissesAreTheRotations() {
        func miss(_ frames: [TouchFrame], _ fingers: Int = 3) -> GestureMiss? {
            let r = TurnRecognizer(fingers: fingers, device: Self.magicTrackpad, settings: settings)
            r.begin(at: frames[0])
            for frame in frames.dropFirst() {
                if frame.touches.isEmpty { r.end(at: frame.timestamp) } else { r.update(with: frame) }
            }
            return r.miss
        }
        guard case .rotateTooSmall(let turned, let needed)? = miss(turning(3, 15, device: Self.magicTrackpad)) else { return XCTFail() }
        XCTAssertEqual(turned, 15, accuracy: 1e-6)
        XCTAssertEqual(needed, 25)
        XCTAssertEqual(GestureKind.turn(fingers: 3).title, "3-finger turn")
        XCTAssertEqual(GestureKind(turn(4)), .turn(fingers: 4))
        XCTAssertEqual(TurnRecognizer(fingers: 3, settings: settings).kind, .turn(fingers: 3))
    }

    // MARK: - Format

    func testJSONRoundTripsAndIsLenient() throws {
        let json = #"{"trackpadTurn":{"fingers":3}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), turn(3))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(turn(5)), as: UTF8.self), #"{"trackpadTurn":{"fingers":5}}"#)
        let rule = Rule(name: "Volume", trigger: turn(3), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule)), rule)
        XCTAssertEqual(ConfigSchema.currentVersion, 1, "new cases only: no schema bump")
        // Without its count a turn cannot be read: the rule is kept unread, never run (ADR-0030).
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadTurn":{}}"#.utf8)))
    }

    func testIsContinuousDoesNotHoldThePointerAndIsIndexed() {
        XCTAssertTrue(turn(3).isContinuous)
        XCTAssertFalse(turn(3).holdsPointer)
        XCTAssertEqual(turn(3).sourceModuleID, "trackpad")
        let good = Rule(name: "v", trigger: turn(2), actions: [.adjustLevel(level: .brightness)])
        XCTAssertTrue(good.isWellFormed)
        XCTAssertEqual(good.followedLevel, .brightness)
        XCTAssertFalse(Rule(name: "x", trigger: turn(2), actions: [.hideFrontApp]).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: turn(2), actions: []).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: rotate(2, .clockwise), actions: [.adjustLevel(level: .volume)]).isWellFormed)
        let index = RuleIndex(rules: [good, Rule(name: "x", trigger: turn(5), actions: [.hideFrontApp])], excludedApps: [])
        XCTAssertEqual(index.activeTriggers, [turn(2)], "a rule that is not well formed arms nothing")
        XCTAssertEqual(index.match(turn(2), frontBundleID: nil)?.name, "v")
    }

    /// A turn encodes to atoms no older rule had; the older encodings are the ones pinned in `SlideTests` (edge slides,
    /// slides) and the approval tests.
    func testFingerprintOfATurnIsPinned() {
        func encoding(_ rule: Rule) -> String { String(decoding: RuleFingerprint.canonicalEncoding(of: rule), as: UTF8.self) }
        let two = Rule(name: "n", trigger: turn(2), actions: [.adjustLevel(level: .volume)])
        let three = Rule(name: "n", trigger: turn(3), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(encoding(three),
                       "14:dexterity-rule1:17:trigger12:trackpadTurn1:310:onlyInApps1:010:exceptApps1:07:actions1:111:adjustLevel6:volume16:allowExternalRun5:false")
        XCTAssertEqual(three.fingerprint.value, "v1:e486f65b42ff8d0e7d5504ca8e7ff95fa870f75733738adc4e04863b23a24ca7")
        XCTAssertEqual(two.fingerprint.value, "v1:2087bdcb2c08bf8a3d4975dac7321c246fa6fc0f4b4477e77057ebbbe8c0e380")
        var rotation = three
        rotation.trigger = rotate(3, .clockwise)
        XCTAssertNotEqual(rotation.fingerprint, three.fingerprint)
        XCTAssertFalse(three.needsApproval, "a level runs no code")
        // The encodings of the rules before it are unchanged.
        let left = Rule(name: "n", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .brightness)])
        XCTAssertEqual(left.fingerprint.value, "v1:f99a0cad44d2ba8ee377ce45b659987abf94461aa94807568a59ce81c1bb078f")
    }

    // MARK: - The ready-made rule

    func testTheReadyMadeRuleIsOffAndAFileWithoutItIsOfferedIt() {
        let ready = RuleFile.defaultRules.rules.filter { $0.trigger == turn(3) }
        XCTAssertEqual(ready.count, 1)
        XCTAssertEqual(ready[0].name, "Adjust volume with a 3-finger turn")
        XCTAssertEqual(ready[0].actions, [.adjustLevel(level: .volume)])
        XCTAssertFalse(ready[0].enabled, "never switched on by itself")
        XCTAssertTrue(ready[0].onlyInApps == nil || ready[0].onlyInApps!.isEmpty)
        XCTAssertTrue(ApprovalGate().allows(ready[0]))
        // A user whose file has no such rule is offered it under Add Ready-Made Rule; the file itself is not changed.
        let theirs = Rule(name: "Mine", trigger: rotate(3, .clockwise), actions: [.hideFrontApp])
        let oldFile = RuleFile.defaultRules.rules.filter { $0.trigger != turn(3) } + [theirs]
        let missing = RuleFile.readyMadeRules(missingFrom: oldFile)
        XCTAssertEqual(missing.map(\.trigger), [turn(3)])
        XCTAssertEqual(missing.map(\.enabled), [false])
        XCTAssertEqual(oldFile.last, theirs)
        // With it present (even renamed or switched on) it is not offered again.
        XCTAssertTrue(RuleFile.readyMadeRules(missingFrom: RuleFile.defaultRules.rules).isEmpty)
        let armed = RuleIndex(rules: RuleFile.defaultRules.rules, excludedApps: []).activeTriggers
        XCTAssertFalse(armed.contains(turn(3)), "off: arms nothing")
    }

    // MARK: - The Rules window

    func testAChosenTurnGetsAdjustVolume() {
        var draft = RuleDraft()
        draft.setTrigger(turn(3))
        XCTAssertEqual(draft.actions.map(\.action), [.adjustLevel(level: .volume)])
        XCTAssertTrue(draft.problems.isEmpty)
        XCTAssertEqual(draft.rule?.trigger, turn(3))
        var mixed = RuleDraft(actions: [DraftAction(action: .hideFrontApp)])
        mixed.setTrigger(turn(2))
        XCTAssertEqual(mixed.actions.map(\.action), [.hideFrontApp])
        XCTAssertEqual(mixed.problems, [.continuousNeedsOneLevel])
    }

    func testTheTurnEntriesSitUnderRotateMarkedAndNeverRecorded() {
        for n in 2...5 {
            let entry = TriggerCatalog.entry(for: turn(n))
            XCTAssertEqual(entry.group, .rotate)
            XCTAssertTrue(entry.followsFingers)
            XCTAssertFalse(entry.symbol.isEmpty)
            XCTAssertTrue(TriggerCatalog.entries.contains { $0.trigger == turn(n) })
            XCTAssertFalse(TriggerRecording.recordableTrackpadTriggers.contains(turn(n)))
        }
        XCTAssertFalse(TriggerCatalog.entry(for: rotate(3, .clockwise)).followsFingers)
        XCTAssertEqual(turn(3).title, "3-finger turn")
        XCTAssertEqual(Loc.$override.withValue("de") { self.turn(3).title }, "Regler drehen mit 3 Fingern")
        XCTAssertEqual(Loc.$override.withValue("ru") { self.turn(4).title }, "Кручение 4 пальцами")
        XCTAssertEqual(TriggerCatalog.search("3 turn").map(\.trigger).filter { $0.isTurn }, [turn(3)])
        XCTAssertTrue(TriggerCatalog.search("knob").map(\.trigger).contains(turn(5)))
        // The entries come in the order of the section: the rotations, then the turns do not mix up other groups.
        let groups = TriggerCatalog.entries.map(\.group)
        XCTAssertEqual(groups, groups.sorted { TriggerCatalog.Group.allCases.firstIndex(of: $0)! < TriggerCatalog.Group.allCases.firstIndex(of: $1)! })
    }

    /// Two fingers: macOS Rotate turns the picture meanwhile; 3-5 fingers: macOS has no rotation.
    func testMacOSRotateIsWarnedAboutForTwoFingersOnly() {
        let uses = [SystemGestureUse(.rotate, rotate(2, .clockwise)), SystemGestureUse(.rotate, rotate(2, .counterclockwise))]
        XCTAssertEqual(SystemGestureMap.gestures(using: turn(2), in: uses), [.rotate])
        XCTAssertEqual(SystemGestureMap.gestures(using: turn(3), in: uses), [])
        var draft = RuleDraft()
        draft.setTrigger(turn(2))
        XCTAssertEqual(RuleWarnings.check(draft, against: [], systemGestures: uses), [.systemGesture(.rotate)])
        draft.setTrigger(turn(3))
        XCTAssertEqual(RuleWarnings.check(draft, against: [], systemGestures: uses), [])
    }

    /// A turn and a rotation of the same fingers, in apps that overlap: both rules say so, naming the other.
    func testATurnAndItsRotationsWarnEachOther() {
        let turnRule = Rule(name: "Volume", trigger: turn(3), actions: [.adjustLevel(level: .volume)])
        let cw = Rule(name: "Clockwise", trigger: rotate(3, .clockwise), actions: [.hideFrontApp])
        let ccw = Rule(name: "Counter", trigger: rotate(3, .counterclockwise), actions: [.hideFrontApp])
        let four = Rule(name: "Four", trigger: rotate(4, .clockwise), actions: [.hideFrontApp])
        var drafting = RuleDraft(rule: turnRule)
        XCTAssertEqual(RuleWarnings.check(drafting, against: [turnRule, cw, ccw, four]).compactMap { w -> String? in
            if case .rotationFollowedInstead(_, let name, true) = w { return name } else { return nil }
        }.sorted(), ["Clockwise", "Counter"])
        XCTAssertEqual(RuleWarnings.check(RuleDraft(rule: cw), against: [turnRule, cw, ccw]),
                       [.rotationFollowedInstead(ruleID: turnRule.id, ruleName: "Volume", draftIsTheTurn: false)])
        var off = cw
        off.enabled = false
        XCTAssertTrue(RuleWarnings.check(drafting, against: [off]).isEmpty, "a rule that is off takes nothing")
        var elsewhere = cw
        elsewhere.onlyInApps = ["com.apple.Safari"]
        drafting.scope = .onlyIn
        drafting.apps = ["com.apple.Notes"]
        XCTAssertTrue(RuleWarnings.check(drafting, against: [elsewhere]).isEmpty, "other apps")
        drafting.apps = ["com.apple.Safari"]
        XCTAssertEqual(RuleWarnings.check(drafting, against: [elsewhere]).count, 1)
        XCTAssertEqual(RuleWarning.rotationFollowedInstead(ruleID: UUID(), ruleName: "Clockwise", draftIsTheTurn: true).message,
                       "Where this rule works, the rotation rule “Clockwise” never runs: the turn takes the same fingers.")
        XCTAssertEqual(RuleWarning.rotationFollowedInstead(ruleID: UUID(), ruleName: "Volume", draftIsTheTurn: false).message,
                       "Where the turn rule “Volume” works, this rotation never runs: the turn takes the same fingers.")
        // The slide's warning is untouched by it.
        XCTAssertTrue(RuleWarnings.takenOver(trigger: turn(3), scope: AppScope(only: nil, except: nil), excluding: nil, in: [cw]).isEmpty)
    }

    // MARK: - The Touch Visualizer

    func testTheCheckArmsATurnOnlyWhereARuleHasIt() {
        XCTAssertFalse(TouchDiagnostics.checkedTriggers(for: []).contains { $0.isTurn })
        let armed = TouchDiagnostics.checkedTriggers(for: [turn(2)])
        XCTAssertEqual(armed.filter { $0.isTurn }, [turn(2)])
    }

    func testTheReadoutNamesTheTurnAndItsEnd() {
        XCTAssertEqual(SlideReadout(trigger: turn(3), progress: 0.5).sentence, "3-finger turn: 50 % of the full range so far.")
        XCTAssertEqual(SlideReadout(trigger: turn(3), progress: -1.25, ended: .lifted).sentence,
                       "3-finger turn: ended when the fingers lifted, at -125 % of the full range.")
    }

    // MARK: - Real recordings

    private func fixtures() throws -> [(name: String, recording: TouchRecording)] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(files.count, 100)
        return try files.map { ($0.lastPathComponent, try TouchRecording.decode(String(contentsOf: $0, encoding: .utf8))) }
    }

    private func replayEvents(_ recording: TouchRecording, _ triggers: Set<Trigger>, accept: Bool = true,
                              device: TouchDevice? = nil) -> [(index: Int, event: GestureEvent)] {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: triggers, settings: settings)
        var frames = recording.frames
        if let device {
            sessions.setDevices([device])
            frames = frames.map { var f = $0; f.device = device.id; return f }
        } else {
            let described = Dictionary((recording.header.devices ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            sessions.setDevices(Set(frames.compactMap(\.device)).sorted().map { described[$0] ?? TouchDevice(id: $0, kind: .unknown) })
        }
        var list: [(Int, GestureEvent)] = []
        for (index, frame) in frames.enumerated() {
            for event in sessions.processEvents(frame, shouldBegin: { _ in accept }) { list.append((index, event)) }
        }
        if let last = frames.last, !last.touches.isEmpty {
            for event in sessions.processEvents(TouchFrame(timestamp: last.timestamp + 0.01, touches: [], device: last.device),
                                                shouldBegin: { _ in accept }) { list.append((frames.count, event)) }
        }
        return list
    }

    /// Every real rotation (2, 3 and 5 fingers, both ways): with the turn of its count armed and accepted, it begins
    /// that turn on the frame its rotation fires and fires nothing; refused, its own rotation fires on that frame;
    /// armed alone, with every turn, or with every rotation too; on the recording's own device and as each kind of
    /// trackpad. Clockwise is more on the real hands as well.
    func testEveryRealRotationBeginsItsTurnAndFiresItsRotationWhenRefused() throws {
        var checked = 0
        for (name, recording) in try fixtures() {
            guard case .trackpadRotate(let fingers, let direction)? = recording.header.expected else { continue }
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let label = "\(name) \(device.map { "\($0.kind)" } ?? "as recorded")"
                let rotated = firstFired(replayEvents(recording, rotations(fingers), device: device))
                XCTAssertEqual(rotated?.trigger, recording.header.expected, label)
                for armed in [[turn(fingers)], [turn(fingers)] + Array(rotations(fingers)), Array(everyTurn) + Array(everyRotation)] as [[Trigger]] {
                    let accepted = replayEvents(recording, Set(armed), device: device)
                    XCTAssertEqual(firstBegan(accepted)?.trigger, turn(fingers), "\(label), \(armed.count) armed")
                    XCTAssertEqual(firstBegan(accepted)?.index, rotated?.index, "\(label): on the frame its rotation fires")
                    XCTAssertEqual(accepted.filter { if case .began = $0.event { return true } else { return false } }.count, 1, label)
                    XCTAssertNil(firstFired(accepted), "\(label): a turn that began takes its rotation")
                    XCTAssertEqual(ended(accepted), [.lifted], "\(label): ended once, by the lift")
                    if armed.contains(rotate(fingers, .clockwise)) {
                        let refused = replayEvents(recording, Set(armed), accept: false, device: device)
                        XCTAssertNil(firstBegan(refused), label)
                        XCTAssertEqual(firstFired(refused)?.trigger, recording.header.expected, "\(label): refused, its rotation fires")
                        XCTAssertEqual(firstFired(refused)?.index, rotated?.index, "\(label): on the same frame")
                    }
                    if armed.count == 1 {
                        let last = progresses(accepted).last ?? 0
                        XCTAssertEqual(last > 0, direction == .clockwise, "\(label): clockwise is more (\(last))")
                    }
                }
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 3 * 14, "the rotations of 2, 3 and 5 fingers are among the fixtures")
    }

    /// With every turn armed and nothing else, no scroll, tap, rest, hold, pinch (the turning ones too), swipe,
    /// pointing beside a resting thumb (`rest2-point`) or small twist begins one: only the real rotations do.
    func testNothingButARotationBeginsATurn() throws {
        var rotationsSeen = 0, others = 0
        for (name, recording) in try fixtures() {
            let isRotation: Bool
            if case .trackpadRotate? = recording.header.expected { isRotation = true } else { isRotation = false }
            for device in [nil, Self.magicTrackpad, Self.builtIn] as [TouchDevice?]
            where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(name) {
                let began = firstBegan(replayEvents(recording, everyTurn, device: device))
                if isRotation {
                    XCTAssertNotNil(began, "\(name) \(String(describing: device?.kind))")
                    rotationsSeen += 1
                } else {
                    XCTAssertNil(began, "\(name) \(String(describing: device?.kind)): \(String(describing: recording.header.expected)) must not begin a turn")
                    others += 1
                }
            }
        }
        XCTAssertGreaterThan(rotationsSeen, 40)
        XCTAssertGreaterThan(others, 300)
    }

    /// How far the real rotations turn after the turn begins, in percent of the 120 degrees: the numbers to judge the
    /// full range by. Printed; the bounds only say the fixtures were measured.
    func testHowFarTheRealRotationsTurnAfterTheStart() throws {
        var rows: [String] = []
        var finals: [Double] = []
        for (name, recording) in try fixtures() {
            guard case .trackpadRotate? = recording.header.expected else { continue }
            let list = replayEvents(recording, everyTurn)
            let values = progresses(list)
            let last = values.last ?? 0
            rows.append("\(name): after the start \(Int((abs(last) * 100).rounded())) % of the range (\(Int((abs(last) * 120).rounded()))°), \(values.count) frames")
            finals.append(abs(last))
        }
        XCTAssertGreaterThan(finals.count, 12)
        let sorted = finals.sorted()
        print("TURN after the start, real rotations (percent of 120°): min \(Int(sorted.first! * 100)), median \(Int(sorted[sorted.count / 2] * 100)), max \(Int(sorted.last! * 100))\n" + rows.joined(separator: "\n"))
    }
}

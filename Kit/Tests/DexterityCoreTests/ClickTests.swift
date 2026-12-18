import XCTest
@testable import DexterityCore

/// Clicks and Force Clicks of the trackpad (#56, ADR-0040): the pure part. Which fingers pressed, which clicks
/// may keep the normal click back, how a press's down and up are paired, and how a click rule is stored.
/// No event is tapped or posted here.
final class ClickTests: XCTestCase {
    private let trackpad = TouchDevice(id: 7, kind: .magicTrackpad, width: 160, height: 115, forceTouch: true)

    private func frame(_ points: [(Double, Double, TouchPhase?)], device: Int? = 7, pressed: Bool? = nil) -> TouchFrame {
        TouchFrame(timestamp: 0,
                   touches: points.enumerated().map { TouchPoint(id: $0.offset + 1, x: $0.element.0, y: $0.element.1, phase: $0.element.2) },
                   device: device, pressed: pressed)
    }

    // MARK: - The one-finger limit

    func testOnlyCornersMayKeepBackAOneFingerClick() {
        for zone in TapZone.allCases {
            XCTAssertEqual(ClickSuppression.allows(fingers: 1, zone: zone), zone.named.isCorner, "\(zone)")
            for fingers in 2...5 { XCTAssertTrue(ClickSuppression.allows(fingers: fingers, zone: zone)) }
        }
        XCTAssertFalse(ClickSuppression.allows(fingers: 1, zone: nil), "never on the whole trackpad")
        XCTAssertTrue(ClickSuppression.allows(fingers: 3, zone: nil))
        XCTAssertFalse(ClickSuppression.allows(fingers: 0, zone: nil))
        XCTAssertFalse(ClickSuppression.allows(fingers: 6, zone: nil))
    }

    func testARuleFromAFileThatBreaksTheLimitKeepsTheNormalClick() {
        let whole = Rule(name: "r", trigger: .trackpadClick(fingers: 1), actions: [.middleClick], suppressClick: true)
        XCTAssertFalse(whole.suppressesNormalClick)
        XCTAssertFalse(Rule(name: "r", trigger: .trackpadClick(fingers: 1, zone: .bottomEdge), actions: [.middleClick],
                            suppressClick: true).suppressesNormalClick)
        XCTAssertTrue(Rule(name: "r", trigger: .trackpadClick(fingers: 1, zone: .bottomRightCorner), actions: [.middleClick],
                           suppressClick: true).suppressesNormalClick)
        XCTAssertTrue(Rule(name: "r", trigger: .trackpadClick(fingers: 3), actions: [.middleClick], suppressClick: true)
            .suppressesNormalClick)
        // Only a click can keep a click back.
        XCTAssertFalse(Rule(name: "r", trigger: .trackpadTap(fingers: 3), actions: [.middleClick], suppressClick: true)
            .suppressesNormalClick)
        XCTAssertFalse(Rule(name: "r", trigger: .trackpadForceClick(fingers: 3), actions: [.middleClick], suppressClick: true)
            .suppressesNormalClick)
    }

    func testTheEditorRefusesAOneFingerClickThatKeepsTheClickOutsideACorner() {
        var draft = RuleDraft(name: "r", trigger: .trackpadClick(fingers: 1), actions: [DraftAction(action: .middleClick)],
                              suppressClick: true)
        XCTAssertEqual(draft.problems, [.oneFingerClickKept])
        XCTAssertNil(draft.rule)
        XCTAssertFalse(DraftProblem.oneFingerClickKept.message.isEmpty)
        draft.trigger = .trackpadClick(fingers: 1, zone: .topLeftCorner)
        XCTAssertEqual(draft.problems, [])
        XCTAssertEqual(draft.rule?.suppressClick, true)
        draft.trigger = .trackpadClick(fingers: 1, zone: .leftEdge)
        XCTAssertEqual(draft.problems, [.oneFingerClickKept])
        draft.suppressClick = false
        XCTAssertEqual(draft.problems, [], "a click that keeps the normal click is fine anywhere")
        // Another trigger: the flag is not saved, and nothing is refused for it.
        draft.suppressClick = true
        draft.trigger = .trackpadTap(fingers: 1)
        XCTAssertEqual(draft.problems, [])
        XCTAssertEqual(draft.rule?.suppressClick, false)
    }

    func testTheSentenceSaysTheClickIsReplaced() {
        let draft = RuleDraft(name: "r", trigger: .trackpadClick(fingers: 3), actions: [DraftAction(action: .middleClick)],
                              suppressClick: true)
        Loc.$override.withValue("en") {
            XCTAssertEqual(RuleSentence(draft).trigger, "3-finger click instead of the normal click")
            var plain = draft
            plain.suppressClick = false
            XCTAssertEqual(RuleSentence(plain).trigger, "3-finger click")
        }
    }

    // MARK: - Stored in the rules file

    func testSuppressClickIsLenientAndWrittenOnlyWhenSet() throws {
        let old = #"{"name":"r","trigger":{"trackpadClick":{"fingers":3}},"actions":[{"middleClick":{}}]}"#
        let rule = try JSONDecoder().decode(Rule.self, from: Data(old.utf8))
        XCTAssertFalse(rule.suppressClick, "missing: the normal click happens")
        XCTAssertEqual(rule.trigger, .trackpadClick(fingers: 3))
        let plain = String(decoding: try JSONEncoder().encode(rule), as: UTF8.self)
        XCTAssertFalse(plain.contains("suppressClick"), "a file without clicks that keep the click back stays as it was")
        var kept = rule
        kept.suppressClick = true
        let data = try JSONEncoder().encode(kept)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""suppressClick":true"#))
        XCTAssertEqual(try JSONDecoder().decode(Rule.self, from: data), kept)
    }

    func testClickTriggersRoundTripWithZones() throws {
        for trigger: Trigger in [.trackpadClick(fingers: 2, zone: .upper), .trackpadForceClick(fingers: 1),
                                 .trackpadForceClick(fingers: 4, zone: .bottomRightCorner)] {
            let data = try JSONEncoder().encode(trigger)
            XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: data), trigger)
        }
    }

    func testTheSchemaVersionDidNotChange() {
        // New keys only, read leniently: no migration (ADR-0004).
        XCTAssertEqual(ConfigSchema.currentVersion, 1)
    }

    // MARK: - Approval (ADR-0034)

    func testKeepingTheClickBackOrAMiddleClickNeedsApproval() {
        XCTAssertTrue(Rule(name: "r", trigger: .trackpadClick(fingers: 3), actions: [.middleClick]).needsApproval)
        XCTAssertTrue(Rule(name: "r", trigger: .trackpadClick(fingers: 3), actions: [.system(command: .missionControl)], suppressClick: true).needsApproval)
        XCTAssertFalse(Rule(name: "r", trigger: .trackpadClick(fingers: 3), actions: [.system(command: .missionControl)]).needsApproval)
        // A one-finger click outside a corner cannot keep the click back: nothing to approve for it.
        XCTAssertFalse(Rule(name: "r", trigger: .trackpadClick(fingers: 1), actions: [.system(command: .missionControl)], suppressClick: true).needsApproval)
    }

    func testTheFingerprintTellsAKeptClickFromANormalOne() {
        let id = UUID()
        let normal = Rule(id: id, name: "r", trigger: .trackpadClick(fingers: 3), actions: [.middleClick])
        let kept = Rule(id: id, name: "r", trigger: .trackpadClick(fingers: 3), actions: [.middleClick], suppressClick: true)
        XCTAssertNotEqual(normal.fingerprint, kept.fingerprint, "approving a rule that lets the click through approves nothing more")
        XCTAssertNotEqual(normal.fingerprint,
                          Rule(id: id, name: "r", trigger: .trackpadForceClick(fingers: 3), actions: [.middleClick]).fingerprint)
        XCTAssertNotEqual(normal.fingerprint,
                          Rule(id: id, name: "r", trigger: .trackpadTap(fingers: 3), actions: [.middleClick]).fingerprint)
        XCTAssertNotEqual(normal.fingerprint,
                          Rule(id: id, name: "r", trigger: .trackpadClick(fingers: 3, zone: .upper), actions: [.middleClick]).fingerprint)
        // The flag is not part of other rules' encoding: their fingerprints stay what they were.
        let tap = Rule(id: id, name: "r", trigger: .trackpadTap(fingers: 3), actions: [.middleClick])
        var tapFlagged = tap
        tapFlagged.suppressClick = true
        XCTAssertEqual(tap.fingerprint, tapFlagged.fingerprint)
        XCTAssertFalse(String(decoding: RuleFingerprint.canonicalEncoding(of: tap), as: UTF8.self).contains("suppressClick"))
    }

    // MARK: - Ready-made rules

    func testTheReadyMadeMiddleClickRulesAreOffAndApprovedAsDexteritysOwn() throws {
        let rules = RuleFile.defaultRules.rules
        let tap = try XCTUnwrap(rules.first { $0.trigger == .trackpadTap(fingers: 3) && $0.actions == [.middleClick] })
        let click = try XCTUnwrap(rules.first { $0.trigger == .trackpadClick(fingers: 3) && $0.actions == [.middleClick] })
        XCTAssertFalse(tap.enabled)
        XCTAssertFalse(click.enabled)
        XCTAssertFalse(tap.suppressClick)
        XCTAssertTrue(click.suppressesNormalClick)
        // Dexterity's own default rules run without an approval (ApprovalGate.builtIn).
        XCTAssertTrue(ApprovalGate().allows(click))
        XCTAssertTrue(ApprovalGate().allows(tap))
    }

    func testReadyMadeRulesMissingFromAFile() {
        let all = RuleFile.defaultRules.rules
        XCTAssertEqual(RuleFile.readyMadeRules(missingFrom: all), [])
        let old = all.filter { !$0.actions.contains(.middleClick) }
        let missing = RuleFile.readyMadeRules(missingFrom: old)
        XCTAssertEqual(missing.map(\.trigger), [.trackpadTap(fingers: 3), .trackpadClick(fingers: 3)])
        // Renamed or switched on, it is still the ready-made rule (names are not in a fingerprint); changed in
        // what it does, it is the user's own, and the ready-made one is offered again.
        var renamed = all
        renamed[0].name = "Mine"
        XCTAssertEqual(RuleFile.readyMadeRules(missingFrom: renamed), [])
        var changed = all
        changed[0].trigger = .trackpadTap(fingers: 5)
        XCTAssertEqual(RuleFile.readyMadeRules(missingFrom: changed).count, 1)
    }

    // MARK: - Which fingers pressed

    func testFingersPressingInAFreshFrame() {
        let tracker = ClickTouchTracker()
        tracker.observe(frame([(0.2, 0.8, .touching), (0.3, 0.8, .touching), (0.6, 0.2, .hovering)]), device: trackpad, at: 10)
        guard case .pressed(let touch) = tracker.reading(at: 10.05, maxAge: 0.1) else { return XCTFail("pressed") }
        XCTAssertEqual(touch.fingers, 2, "a hovering finger does not press")
        XCTAssertEqual(touch.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(touch.y, 0.8, accuracy: 1e-9)
        XCTAssertEqual(touch.device, trackpad)
    }

    func testStaleOrUnknownFramesLeaveTheClickAlone() {
        let tracker = ClickTouchTracker()
        tracker.observe(frame([(0.5, 0.5, .touching)]), device: trackpad, at: 10)
        XCTAssertEqual(tracker.reading(at: 10.2, maxAge: 0.1), .unknown, "frames stopped")
        XCTAssertEqual(tracker.reading(at: 9, maxAge: 0.1), .unknown, "a clock that went back")
        tracker.observe(frame([(0.5, 0.5, nil)]), device: trackpad, at: 10)
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .unknown, "no phases: who presses is not known")
        tracker.observe(frame([(0.5, 0.5, .touching), (0.6, 0.5, nil)]), device: trackpad, at: 10)
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .unknown)
    }

    func testTwoTrackpadsPressedAtOnceAreUnknown() {
        let tracker = ClickTouchTracker()
        let other = TouchDevice(id: 8, kind: .builtInTrackpad)
        tracker.observe(frame([(0.5, 0.5, .touching)]), device: trackpad, at: 10)
        tracker.observe(frame([(0.5, 0.5, .touching)], device: 8), device: other, at: 10)
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .unknown)
        tracker.keepDevices([7])
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1).touch?.fingers, 1, "a gone trackpad takes its fingers")
    }

    func testNoFingerPressingIsNoClickOfTheTrackpad() {
        let tracker = ClickTouchTracker()
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .noFingerPressing, "another mouse")
        tracker.observe(frame([(0.5, 0.5, .breaking)]), device: trackpad, at: 10)
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .noFingerPressing, "tap to click: the click comes as the finger lifts")
        tracker.observe(frame([]), device: trackpad, at: 10)
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .noFingerPressing)
        // A stale frame without fingers says nothing.
        XCTAssertEqual(tracker.reading(at: 20, maxAge: 0.1), .noFingerPressing)
    }

    func testAMagicMouseNeverClicksTheTrackpad() {
        let tracker = ClickTouchTracker()
        let mouse = TouchDevice(id: 9, kind: .magicMouse)
        tracker.observe(frame([(0.5, 0.5, .touching)], device: 9), device: mouse, at: 10)
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .noFingerPressing)
    }

    func testResetForgetsEverything() {
        let tracker = ClickTouchTracker()
        tracker.observe(frame([(0.5, 0.5, .touching)]), device: trackpad, at: 10)
        tracker.reset()
        XCTAssertEqual(tracker.reading(at: 10, maxAge: 0.1), .noFingerPressing)
    }

    func testTheZoneIsWhereTheFingersPressAsPreciseAsARuleNeeds() {
        let settings = GestureSettings()
        let corner = ClickTouch(device: trackpad, fingers: 1, x: 0.98, y: 0.02)
        XCTAssertEqual(corner.trigger(precision: .none, settings: settings), .trackpadClick(fingers: 1))
        XCTAssertEqual(corner.trigger(precision: .border, settings: settings), .trackpadClick(fingers: 1, zone: .bottomRightCorner))
        XCTAssertEqual(corner.trigger(precision: .quarter, settings: settings), .trackpadClick(fingers: 1, zone: .bottomRight))
        var inverted = settings
        inverted.invertY = true
        XCTAssertEqual(corner.trigger(precision: .border, settings: inverted), .trackpadClick(fingers: 1, zone: .topRightCorner))
    }

    // MARK: - Is it the trackpad's click?

    private func touch(_ kind: TouchDevice.Kind = .magicTrackpad) -> ClickTouch {
        ClickTouch(device: TouchDevice(id: 7, kind: kind), fingers: 3, x: 0.5, y: 0.5)
    }

    func testOnlyATouchSubtypeDownIsTheTrackpads() {
        XCTAssertTrue(ClickOrigin.isTrackpadClick(touch(), signals: .trackpad))
        XCTAssertFalse(ClickOrigin.isTrackpadClick(touch(), signals: MouseDownSignals(subtype: 0)),
                       "a mouse's click while fingers rest on the trackpad")
        XCTAssertFalse(ClickOrigin.isTrackpadClick(touch(), signals: nil))
    }

    func testOnlyATrackpadsClick() {
        XCTAssertTrue(ClickOrigin.isTrackpadClick(touch(.builtInTrackpad), signals: .trackpad))
        XCTAssertFalse(ClickOrigin.isTrackpadClick(touch(.magicMouse), signals: .trackpad))
        XCTAssertFalse(ClickOrigin.isTrackpadClick(touch(.unknown), signals: .trackpad))
        XCTAssertFalse(ClickOrigin.isTrackpadClick(ClickTouch(device: nil, fingers: 3, x: 0.5, y: 0.5), signals: .trackpad))
    }

    // MARK: - Down and up go together

    func testASwallowedDownHasItsDragsAndUpSwallowed() {
        let presses = ClickPresses()
        XCTAssertTrue(presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0))
        XCTAssertTrue(presses.holdsSwallowedPress)
        XCTAssertTrue(presses.dragged(.left, x: 50, y: 50))
        let up = presses.up(.left, x: 100, y: 100)
        XCTAssertTrue(up.swallow)
        XCTAssertNil(up.fire, "the rule ran at the down")
        XCTAssertTrue(presses.isIdle)
    }

    func testAPassedDownHasItsUpPassedAndFiresThere() {
        let presses = ClickPresses()
        XCTAssertFalse(presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 10, y: 10))
        XCTAssertFalse(presses.dragged(.left, x: 11, y: 10))
        let up = presses.up(.left, x: 12, y: 13)
        XCTAssertFalse(up.swallow)
        XCTAssertEqual(up.fire, .trackpadClick(fingers: 3))
    }

    func testADragStaysADrag() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 10, y: 10)
        XCTAssertTrue(presses.movedLikeADrag(.left, x: 30, y: 10))
        XCTAssertEqual(presses.up(.left, x: 30, y: 10).fire, nil)
    }

    func testAPassWithoutARuleFiresNothing() {
        let presses = ClickPresses()
        presses.down(.right, trigger: nil, plan: .pass, x: 0, y: 0)
        XCTAssertEqual(presses.up(.right, x: 0, y: 0).swallow, false)
        XCTAssertEqual(presses.up(.right, x: 0, y: 0).fire, nil, "an up without a press goes on")
    }

    func testEveryDownStartsItsButtonOver() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        // Its up was lost; the next down decides its own press.
        presses.down(.left, trigger: nil, plan: .pass, x: 0, y: 0)
        XCTAssertFalse(presses.holdsSwallowedPress)
        XCTAssertFalse(presses.up(.left, x: 0, y: 0).swallow)
    }

    func testButtonsArePairedEachOnItsOwn() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        presses.down(.right, trigger: nil, plan: .pass, x: 0, y: 0)
        XCTAssertFalse(presses.up(.right, x: 0, y: 0).swallow)
        XCTAssertTrue(presses.up(.left, x: 0, y: 0).swallow)
    }

    func testTheWatchdogClosesPressesWhoseButtonIsUp() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        presses.down(.right, trigger: nil, plan: .pass, x: 0, y: 0)
        XCTAssertEqual(presses.expire { _ in true }, [], "both still held")
        XCTAssertEqual(presses.expire { $0 == .right }, [], "one look is not enough: the up may be on its way")
        XCTAssertEqual(presses.expire { $0 == .right }, [.left], "two looks in a row")
        XCTAssertFalse(presses.holdsSwallowedPress)
        XCTAssertEqual(presses.expire { _ in false }, [])
        XCTAssertEqual(presses.expire { _ in false }, [.right])
        XCTAssertTrue(presses.isIdle)
    }

    func testAButtonFoundDownAgainStartsTheWatchdogCountOver() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        XCTAssertEqual(presses.expire { _ in false }, [])
        XCTAssertEqual(presses.expire { _ in true }, [])
        XCTAssertEqual(presses.expire { _ in false }, [], "up, down, up: never two ups in a row")
        XCTAssertTrue(presses.holdsSwallowedPress)
    }

    func testAReleaseJustBeforeALookKeepsItsUp() {
        // The HID state says up a moment before the up event arrives: the up still finds its press.
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        presses.expire { _ in false }
        XCTAssertTrue(presses.up(.left, x: 0, y: 0).swallow)
        let passed = ClickPresses()
        passed.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 0, y: 0)
        passed.expire { _ in false }
        XCTAssertEqual(passed.up(.left, x: 0, y: 0).fire, .trackpadClick(fingers: 3))
    }

    func testAGapForgetsEveryPressAndNothingLaterMatchesThem() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        presses.down(.right, trigger: .trackpadClick(fingers: 2), plan: .passAndFireAtUp, x: 0, y: 0)
        presses.forgetAll()
        XCTAssertTrue(presses.isIdle)
        XCTAssertFalse(presses.dragged(.left, x: 1, y: 1), "a drag without a known press goes on")
        XCTAssertEqual(presses.up(.left, x: 0, y: 0).swallow, false, "an up without a known press goes on")
        XCTAssertNil(presses.up(.right, x: 0, y: 0).fire, "and fires nothing")
    }

    func testADragAwayAndBackIsStillADrag() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 10, y: 10)
        XCTAssertFalse(presses.dragged(.left, x: 110, y: 10))
        XCTAssertFalse(presses.dragged(.left, x: 11, y: 10))
        XCTAssertTrue(presses.movedLikeADrag(.left, x: 11, y: 10))
        XCTAssertNil(presses.up(.left, x: 11, y: 10).fire, "released near the start after a drag: no rule")
    }

    // MARK: - Force Click

    func testAForceClickFiresOncePerPressWithTheClicksFingersAndZone() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 1, zone: .topLeftCorner), plan: .pass, x: 0, y: 0)
        XCTAssertNil(presses.pressure(stage: 1))
        XCTAssertEqual(presses.pressure(stage: 2)?.trigger, .trackpadForceClick(fingers: 1, zone: .topLeftCorner))
        XCTAssertNil(presses.pressure(stage: 2), "once")
        XCTAssertNil(presses.pressure(stage: 1))
    }

    func testAForceClickThatRanIsNotAlsoTheClick() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 0, y: 0)
        XCTAssertNotNil(presses.pressure(stage: 2))
        presses.forceClickRan(.left)
        XCTAssertNil(presses.up(.left, x: 0, y: 0).fire)
    }

    func testNoForceClickForASwallowedPressAnotherButtonOrNoTrackpad() {
        let presses = ClickPresses()
        XCTAssertNil(presses.pressure(stage: 2), "no press")
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0)
        XCTAssertNil(presses.pressure(stage: 2))
        presses.up(.left, x: 0, y: 0)
        presses.down(.left, trigger: nil, plan: .pass, x: 0, y: 0)
        XCTAssertNil(presses.pressure(stage: 2), "not a click of the trackpad")
    }

    func testAStageOlderThanThePressBelongsToAnEarlierPress() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .pass, x: 0, y: 0, at: 10)
        XCTAssertNil(presses.pressure(stage: 2, at: 9.9), "stamped before this press went down")
        XCTAssertEqual(presses.pressure(stage: 2, at: 10.2)?.trigger, .trackpadForceClick(fingers: 3))
    }

    func testNoForceClickOnceThePressDraggedAway() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 10, y: 10)
        presses.dragged(.left, x: 110, y: 10)
        presses.dragged(.left, x: 11, y: 10)
        XCTAssertNil(presses.pressure(stage: 2), "pressing harder while dragging, even back near the start")
    }

    // MARK: - Two downs on one button

    func testASecondDownOnAHeldButtonPassesAndKeepsTheFirstPress() {
        let presses = ClickPresses()
        presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .passAndFireAtUp, x: 0, y: 0, device: 7)
        XCTAssertFalse(presses.down(.left, trigger: .trackpadClick(fingers: 2), plan: .swallowed, x: 50, y: 50),
                       "never swallowed")
        XCTAssertEqual(presses.presses[.left]?.trigger, .trackpadClick(fingers: 3), "never replaces the press")
        XCTAssertEqual(presses.presses[.left]?.device, 7)
        XCTAssertEqual(presses.presses[.left]?.plan, .passAndFireAtUp)
    }

    func testASecondDownOnASwallowedButtonLetsTheRestThrough() {
        // Two devices hold one button and their ups look alike: whichever comes first must not be swallowed,
        // or the second down's app is left with the button down. One up too many is harmless.
        let presses = ClickPresses()
        XCTAssertTrue(presses.down(.left, trigger: .trackpadClick(fingers: 3), plan: .swallowed, x: 0, y: 0))
        XCTAssertFalse(presses.down(.left, trigger: nil, plan: .pass, x: 0, y: 0))
        XCTAssertFalse(presses.holdsSwallowedPress)
        XCTAssertFalse(presses.dragged(.left, x: 1, y: 1))
        XCTAssertNil(presses.pressure(stage: 2), "still its click rule's press: no Force Click")
        let first = presses.up(.left, x: 1, y: 1)
        XCTAssertFalse(first.swallow)
        XCTAssertNil(first.fire)
        XCTAssertFalse(presses.up(.left, x: 1, y: 1).swallow, "the other up: no press, goes on")
    }

    func testATwoFingerForceClickOnTheRightButton() {
        // macOS makes a two-finger click (and a corner click) a secondary click: the right button.
        let presses = ClickPresses()
        presses.down(.right, trigger: .trackpadClick(fingers: 2), plan: .passAndFireAtUp, x: 0, y: 0)
        let force = presses.pressure(stage: 2)
        XCTAssertEqual(force?.button, .right)
        XCTAssertEqual(force?.trigger, .trackpadForceClick(fingers: 2))
        presses.forceClickRan(.right)
        XCTAssertNil(presses.up(.right, x: 0, y: 0).fire, "the Force Click ran: not also the click")
    }

    func testWhetherAForceClickCanHappen() {
        let old = TouchDevice(id: 1, kind: .builtInTrackpad, forceTouch: false)
        let unknown = TouchDevice(id: 2, kind: .magicTrackpad)
        let mouse = TouchDevice(id: 3, kind: .magicMouse, forceTouch: false)
        XCTAssertEqual(ForceClickAvailability.decide(devices: [trackpad], forceSuppressed: false), .available)
        XCTAssertEqual(ForceClickAvailability.decide(devices: [trackpad], forceSuppressed: true), .turnedOff)
        XCTAssertEqual(ForceClickAvailability.decide(devices: [old, mouse], forceSuppressed: false), .noForceTouchTrackpad)
        XCTAssertEqual(ForceClickAvailability.decide(devices: [old, trackpad], forceSuppressed: nil), .available)
        XCTAssertEqual(ForceClickAvailability.decide(devices: [unknown], forceSuppressed: nil), .available, "warn only when sure")
        XCTAssertEqual(ForceClickAvailability.decide(devices: [], forceSuppressed: nil), .available, "nothing connected: no warning")
        XCTAssertNil(ForceClickAvailability.available.problem)
        XCTAssertNotNil(ForceClickAvailability.turnedOff.problem)
        XCTAssertNotNil(ForceClickAvailability.noForceTouchTrackpad.problem)
    }

    func testTheEditorWarnsAboutAForceClickThatCannotHappen() {
        let draft = RuleDraft(name: "r", trigger: .trackpadForceClick(fingers: 1), actions: [DraftAction(action: .system(command: .missionControl))])
        XCTAssertEqual(RuleWarnings.check(draft, against: [], forceClick: .turnedOff), [.forceClickUnavailable(.turnedOff)])
        XCTAssertEqual(RuleWarnings.check(draft, against: [], forceClick: .available), [])
        XCTAssertEqual(RuleWarnings.check(draft, against: [], forceClick: nil), [])
        let click = RuleDraft(name: "r", trigger: .trackpadClick(fingers: 3), actions: [DraftAction(action: .system(command: .missionControl))])
        XCTAssertEqual(RuleWarnings.check(click, against: [], forceClick: .turnedOff), [], "only a Force Click rule")
        XCTAssertEqual(RuleWarning.forceClickUnavailable(.turnedOff).settingsPane, .trackpad)
    }

    func testTheEditorWarnsThatAClickIsNotKeptBackWhileMacOSClicksWithoutTheButton() {
        let actions = [DraftAction(action: .system(command: .missionControl))]
        let kept = RuleDraft(name: "r", trigger: .trackpadClick(fingers: 3), actions: actions, suppressClick: true)
        XCTAssertEqual(RuleWarnings.check(kept, against: [], clicksWithoutTheButton: [.tapToClick, .dragging]),
                       [.clickNotKeptBack(.tapToClick), .clickNotKeptBack(.dragging)])
        XCTAssertEqual(RuleWarnings.check(kept, against: [], clicksWithoutTheButton: []), [])
        let plain = RuleDraft(name: "r", trigger: .trackpadClick(fingers: 3), actions: actions)
        XCTAssertEqual(RuleWarnings.check(plain, against: [], clicksWithoutTheButton: [.tapToClick]), [],
                       "a rule that lets the click through loses nothing")
        var off = kept
        off.enabled = false
        XCTAssertEqual(RuleWarnings.check(off, against: [], clicksWithoutTheButton: [.tapToClick]), [])
        XCTAssertEqual(RuleWarning.clickNotKeptBack(.tapToClick).settingsPane, .trackpad)
        XCTAssertEqual(RuleWarning.clickNotKeptBack(.threeFingerDrag).settingsPane, .accessibility)
        Loc.$override.withValue("en") {
            XCTAssertEqual(RuleWarning.clickNotKeptBack(.threeFingerDrag).message,
                           "While “Three-finger drag” is on in macOS, Dexterity does not keep the normal click back: the click happens, and this rule runs when you let go.")
        }
    }

    // MARK: - Catalogue

    func testClicksAreListedWithZonesAndForceClickAsAnOption() {
        let entries = TriggerCatalog.entries.filter { $0.trigger.isClick }
        XCTAssertEqual(entries.map(\.trigger), (1...5).map { .trackpadClick(fingers: $0) })
        XCTAssertTrue(entries.allSatisfy { $0.group == .click })
        let click = Trigger.trackpadClick(fingers: 2)
        XCTAssertTrue(click.acceptsTapZone)
        XCTAssertEqual(click.withTapZone(.topEdge), .trackpadClick(fingers: 2, zone: .topEdge))
        XCTAssertEqual(click.withTapZone(.topEdge).withForceClick(true), .trackpadForceClick(fingers: 2, zone: .topEdge))
        XCTAssertEqual(Trigger.trackpadForceClick(fingers: 2).withForceClick(false), click)
        XCTAssertTrue(Trigger.trackpadForceClick(fingers: 2).isForceClick)
        XCTAssertEqual(Trigger.trackpadForceClick(fingers: 2).sourceModuleID, "trackpad")
        XCTAssertEqual(ActionKind.middleClick.makeDefault(), .middleClick)
    }

    func testOwnWindowsAndMenus() {
        let ui = OwnUISnapshot(windows: [12, 40])
        XCTAssertTrue(ui.covers(windowNumber: 12))
        XCTAssertFalse(ui.covers(windowNumber: 13))
        XCTAssertFalse(ui.covers(windowNumber: 0), "unknown window: not ours")
        XCTAssertTrue(OwnUISnapshot(menusOpen: 1).covers(windowNumber: 0), "a menu of ours is open: every click")
        XCTAssertEqual(OwnUISnapshot(menusOpen: -1).menusOpen, 0)
    }

    func testTitles() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(Trigger.trackpadClick(fingers: 3).title, "3-finger click")
            XCTAssertEqual(Trigger.trackpadClick(fingers: 1, zone: .bottomLeftCorner).title, "1-finger click in the bottom left corner")
            XCTAssertEqual(Trigger.trackpadForceClick(fingers: 1).title, "1-finger Force Click")
            XCTAssertEqual(Action.middleClick.title, "Middle click")
        }
    }

    // MARK: - A click is not a tap

    private func threeFingers(_ phase: TouchPhase = .touching) -> [TouchPoint] {
        [(0.4, 0.5), (0.5, 0.5), (0.6, 0.5)].enumerated().map { TouchPoint(id: $0.offset + 1, x: $0.element.0, y: $0.element.1, size: 0.8, phase: phase) }
    }

    /// A short still touch of three fingers, the button down on frames `pressedFrames`.
    private func touch(pressedFrames: Set<Int> = []) -> [TouchFrame] {
        (0..<8).map { TouchFrame(timestamp: Double($0) * 0.01, touches: threeFingers(), device: 7, pressed: pressedFrames.contains($0)) }
            + [TouchFrame(timestamp: 0.08, touches: [], device: 7, pressed: false)]
    }

    private func sessions(_ triggers: Set<Trigger>) -> TouchSessions {
        let sessions = TouchSessions(settings: GestureSettings())
        _ = sessions.setDevices([trackpad])
        _ = sessions.configure(activeTriggers: triggers, settings: GestureSettings())
        return sessions
    }

    func testAThreeFingerTapStillFiresWithAClickRuleArmed() {
        let s = sessions([.trackpadTap(fingers: 3), .trackpadClick(fingers: 3)])
        XCTAssertEqual(touch().flatMap { s.process($0) }, [.trackpadTap(fingers: 3)])
    }

    func testAClickTheFramesShowFirstIsNoTap() {
        // The frames show the button down before the mouse tap's down arrives, or with no mouse tap at all
        // (no click rule): the frames alone are enough.
        let s = sessions([.trackpadTap(fingers: 3), .trackpadClick(fingers: 3)])
        XCTAssertEqual(touch(pressedFrames: [3, 4]).flatMap { s.process($0) }, [], "only the click rule fires, from the mouse tap")
    }

    func testAClickTheMouseTapSeesFirstIsNoTap() {
        // A brisk click between two frames: no frame shows the button, the mouse tap's down says it.
        let s = sessions([.trackpadTap(fingers: 3), .trackpadClick(fingers: 3)])
        var fired: [Trigger] = []
        for (i, frame) in touch().enumerated() {
            if i == 3 { s.noteClick(device: 7) }
            fired += s.process(frame)
        }
        XCTAssertEqual(fired, [])
    }

    func testAButtonHeldFromBeforeTheTouchIsNotItsClick() {
        let s = sessions([.trackpadTap(fingers: 3)])
        XCTAssertEqual(touch(pressedFrames: Set(0..<8)).flatMap { s.process($0) }, [.trackpadTap(fingers: 3)])
    }

    func testAClickOnAnotherDeviceLeavesTheTapAlone() {
        let s = sessions([.trackpadTap(fingers: 3)])
        var fired: [Trigger] = []
        for (i, frame) in touch().enumerated() {
            if i == 3 { s.noteClick(device: 8) }
            fired += s.process(frame)
        }
        XCTAssertEqual(fired, [.trackpadTap(fingers: 3)])
    }
}

/// Clicks in the touch visualizer (#56): a click no rule uses is named from the frames; the trackpad module's
/// verdict for a click it judged stands; every verdict reads as plain words.
final class ClickVisualizerTests: XCTestCase {
    private let settings = GestureSettings()

    private func frames(_ count: Int, pressedAt: Set<Int>, phase: TouchPhase = .touching) -> [TouchFrame] {
        (0..<6).map { i in
            TouchFrame(timestamp: Double(i) * 0.02,
                       touches: (0..<count).map { TouchPoint(id: $0 + 1, x: 0.3 + Double($0) * 0.05, y: 0.8, phase: phase) },
                       pressed: pressedAt.contains(i))
        } + [TouchFrame(timestamp: 0.2, touches: [], pressed: false)]
    }

    private func run(_ diagnostics: TouchDiagnostics, _ frames: [TouchFrame]) -> TouchVisualizerUpdate? {
        var last: TouchVisualizerUpdate?
        for frame in frames { last = diagnostics.observe(frame, real: .none) }
        return last
    }

    func testAThreeFingerClickWithoutARuleIsNamed() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadTap(fingers: 4)], settings: settings)
        let update = run(diagnostics, frames(3, pressedAt: [2, 3]))
        XCTAssertEqual(update?.latest?.verdict, .unarmed(.trackpadClick(fingers: 3, zone: .topLeft), nil))
    }

    func testAnOrdinaryClickGetsNoVerdictOfItsOwn() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadTap(fingers: 4)], settings: settings)
        let update = run(diagnostics, frames(1, pressedAt: [2, 3]))
        if case .unarmed(let trigger, _)? = update?.latest?.verdict { XCTAssertFalse(trigger.isClick) }
    }

    func testAButtonHeldFromBeforeIsNoClickOfTheTouch() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [], settings: settings)
        let update = run(diagnostics, frames(3, pressedAt: Set(0..<6)))
        if case .unarmed(let trigger, _)? = update?.latest?.verdict { XCTAssertFalse(trigger.isClick) }
    }

    func testTheModulesVerdictStands() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadClick(fingers: 3)], settings: settings)
        let all = frames(3, pressedAt: [2, 3])
        for frame in all.prefix(3) { _ = diagnostics.observe(frame, real: .none) }
        let judged = diagnostics.click(.handled(.trackpadClick(fingers: 3), .ranInsteadOfClick(rule: "Middle")), device: nil)
        XCTAssertEqual(judged.latest?.verdict, .handled(.trackpadClick(fingers: 3), .ranInsteadOfClick(rule: "Middle")))
        let end = run(diagnostics, Array(all.dropFirst(3)))
        XCTAssertEqual(end?.latest?.verdict, .handled(.trackpadClick(fingers: 3), .ranInsteadOfClick(rule: "Middle")),
                       "the lift adds nothing")
    }

    func testAClickWhoseFingersAreUnknownIsShownForTheTouchUnderWay() {
        let diagnostics = TouchDiagnostics(settings: settings)
        diagnostics.configure(realTriggers: [.trackpadClick(fingers: 3)], settings: settings)
        let touching = TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5, phase: .touching)], device: 4)
        _ = diagnostics.observe(touching, real: .none)
        let update = diagnostics.click(.clickFingersUnknown, device: nil)
        XCTAssertEqual(update.latest?.verdict, .clickFingersUnknown)
        XCTAssertEqual(update.latest?.session, 1)
        let lift = diagnostics.observe(TouchFrame(timestamp: 0.1, touches: [], device: 4), real: .none)
        XCTAssertEqual(lift.latest?.verdict, .clickFingersUnknown, "the lift adds nothing")
        // No touch at all: the verdict is still shown.
        XCTAssertEqual(diagnostics.click(.clickFingersUnknown, device: nil).latest?.verdict, .clickFingersUnknown)
    }

    func testVerdictsInPlainWords() {
        Loc.$override.withValue("en") {
            XCTAssertEqual(TouchVerdict.handled(.trackpadClick(fingers: 3), .ranInsteadOfClick(rule: "Middle")).headline,
                           "3-finger click: the rule “Middle” ran instead of the normal click.")
            XCTAssertEqual(TouchVerdict.clickDragged(.trackpadClick(fingers: 3)).headline,
                           "3-finger click: the fingers moved while the trackpad was pressed, so it was a drag and no rule ran.")
            XCTAssertTrue(TouchVerdict.clickFingersUnknown.headline.hasPrefix("The trackpad was clicked"))
            XCTAssertNil(TouchVerdict.clickFingersUnknown.trigger)
            XCTAssertTrue(FireOutcome.ranInsteadOfClick(rule: "x").ran)
        }
    }
}

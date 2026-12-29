import XCTest
@testable import DexterityCore

/// Switching windows, the pure part (#88, ADR-0044): the action's format, unreadable values, fingerprints, the
/// selection's stepping, the editor and the ready-made rule.
final class SwitchWindowsTests: XCTestCase {
    private func slide(_ fingers: Int, _ axis: SlideAxis) -> Trigger { .trackpadSlide(fingers: fingers, axis: axis) }
    private let switching = Action.switchWindows(style: .windows, pick: .lift)

    // MARK: - Format

    func testTheActionReadsAndWritesAsTheADRSays() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try encoder.encode(switching), as: UTF8.self),
                       #"{"switchWindows":{"pick":"lift","style":"windows"}}"#)
        XCTAssertEqual(String(decoding: try encoder.encode(Action.switchWindows(style: .windows, pick: .rest)), as: UTF8.self),
                       #"{"switchWindows":{"pick":"rest","style":"windows"}}"#)
        let rest = try JSONDecoder().decode(Action.self, from: Data(#"{"switchWindows":{"style":"windows","pick":"rest"}}"#.utf8))
        XCTAssertEqual(rest, .switchWindows(style: .windows, pick: .rest))
        XCTAssertEqual(ConfigSchema.currentVersion, 1, "new cases only: no schema bump")
    }

    func testMissingKeysGiveTheDefaults() throws {
        for text in [#"{"switchWindows":{}}"#, #"{"switchWindows":{"style":"windows"}}"#,
                     #"{"switchWindows":{"pick":"lift"}}"#] {
            XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(text.utf8)), switching, text)
        }
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(#"{"switchWindows":{"pick":"rest"}}"#.utf8)),
                       .switchWindows(style: .windows, pick: .rest))
    }

    func testAnUnknownStyleOrPickDoesNotRead() {
        // A style this build does not know ("apps" is known since #90): the rule is unreadable, whatever it says.
        for text in [#"{"switchWindows":{"style":"tabs"}}"#, #"{"switchWindows":{"style":"tabs","pick":"lift"}}"#,
                     #"{"switchWindows":{"pick":"hold"}}"#, #"{"switchWindows":{"pick":3}}"#, #"{"switchWindows":{"style":""}}"#,
                     #"{"switchWindows":5}"#,
                     // An explicit null is not a missing key.
                     #"{"switchWindows":{"style":null}}"#, #"{"switchWindows":{"pick":null}}"#,
                     #"{"switchWindows":{"style":"windows","pick":null}}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(Action.self, from: Data(text.utf8)), text)
        }
    }

    /// An unreadable rule is kept byte for byte and never run (ADR-0030).
    func testARuleWithAnUnknownValueIsKeptUnreadableAndNeverRuns() throws {
        let apps = #"{"id": "00000000-0000-0000-0000-0000000000A1", "name": "Apps", "trigger": {"trackpadSlide": {"fingers": 5, "axis": "horizontal"}}, "actions": [{"switchWindows": {"style": "tabs", "pick": "lift"}}]}"#
        let good = #"{"id": "00000000-0000-0000-0000-0000000000A2", "name": "Good", "trigger": {"trackpadSlide": {"fingers": 5, "axis": "horizontal"}}, "actions": [{"switchWindows": {}}]}"#
        let text = #"{"schemaVersion": 1, "profile": "default", "rules": [\#(apps), \#(good)]}"#
        let file = try JSONDecoder().decode(RuleFile.self, from: Data(text.utf8))
        XCTAssertEqual(file.rules.map(\.name), ["Good"])
        XCTAssertEqual(file.unreadableRules.map(\.name), ["Apps"])
        XCTAssertEqual(file.unreadableRules.map(\.reason), ["actions[0].switchWindows.style: unknown or invalid value"])
        XCTAssertEqual(file.rules[0].actions, [switching], "a missing key is the default")
        XCTAssertFalse(RuleIndex(rules: file.rules, excludedApps: []).activeTriggers.isEmpty)
    }

    // MARK: - Rules

    func testAWindowSwitchIsContinuousAndFollowsOnAnyContinuousTrigger() {
        XCTAssertTrue(switching.isContinuous)
        XCTAssertFalse(switching.executesCode)
        XCTAssertEqual(switching.kind, .switchWindows)
        XCTAssertEqual(switching.title, "Switch windows")
        XCTAssertEqual(ActionKind.switchWindows.parameter, .windowPick)
        XCTAssertEqual(ActionKind.switchWindows.makeDefault(), switching)
        XCTAssertTrue(ActionKind.allCases.contains(.switchWindows))
        for trigger in [Trigger.trackpadEdgeSlide(edge: .left), slide(3, .vertical), .trackpadTurn(fingers: 3),
                        .trackpadSpread(fingers: 4)] {
            let rule = Rule(name: "w", trigger: trigger, actions: [switching])
            XCTAssertTrue(rule.isWellFormed, "\(trigger)")
            XCTAssertEqual(rule.followedTarget, .windows(style: .windows, pick: .lift))
            XCTAssertNil(rule.followedLevel)
            XCTAssertEqual(RuleIndex(rules: [rule], excludedApps: []).activeTriggers, [trigger])
        }
        let level = Rule(name: "l", trigger: slide(3, .vertical), actions: [.adjustLevel(level: .brightness)])
        XCTAssertEqual(level.followedTarget, .level(.brightness))
        XCTAssertEqual(level.followedLevel, .brightness)
        // Not well formed: never armed, never run.
        XCTAssertFalse(Rule(name: "x", trigger: .trackpadSwipe(fingers: 3, direction: .up), actions: [switching]).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: slide(3, .vertical), actions: [switching, switching]).isWellFormed)
        XCTAssertFalse(Rule(name: "x", trigger: slide(3, .vertical), actions: [switching, .hideFrontApp]).isWellFormed)
        let broken = Rule(name: "x", trigger: .trackpadSwipe(fingers: 3, direction: .up), actions: [switching])
        XCTAssertNil(broken.followedTarget)
        XCTAssertTrue(RuleIndex(rules: [broken], excludedApps: []).activeTriggers.isEmpty)
    }

    func testThePanelLiesAlongTheGesturesAxis() {
        XCTAssertEqual(slide(5, .horizontal).followAxis, .horizontal)
        XCTAssertEqual(slide(3, .vertical).followAxis, .vertical)
        XCTAssertEqual(Trigger.trackpadEdgeSlide(edge: .right).followAxis, .vertical)
        XCTAssertEqual(Trigger.trackpadTurn(fingers: 3).followAxis, .horizontal, "a turn: horizontally")
        XCTAssertEqual(Trigger.trackpadSpread(fingers: 3).followAxis, .horizontal, "a spread: horizontally")
    }

    // MARK: - Approvals and fingerprints

    func testAWindowSwitchNeedsNoApprovalAndHasItsOwnPinnedFingerprint() {
        func encoding(_ rule: Rule) -> String { String(decoding: RuleFingerprint.canonicalEncoding(of: rule), as: UTF8.self) }
        let lift = Rule(name: "n", trigger: slide(5, .horizontal), actions: [switching])
        let rest = Rule(name: "n", trigger: slide(5, .horizontal), actions: [.switchWindows(style: .windows, pick: .rest)])
        XCTAssertEqual(encoding(lift),
                       "14:dexterity-rule1:17:trigger13:trackpadSlide1:510:horizontal10:onlyInApps1:010:exceptApps1:07:actions1:113:switchWindows7:windows4:lift16:allowExternalRun5:false")
        XCTAssertEqual(lift.fingerprint.value, "v1:0e49dc6abc14b73aac28796f130948a26b597fe7e63901c1cb89a85f974a4d38")
        XCTAssertEqual(rest.fingerprint.value, "v1:2090ce1edbfab115acd271d873252b0104acd0dd44f59517c0f360c0baab66f9")
        XCTAssertNotEqual(lift.fingerprint, rest.fingerprint)
        XCTAssertFalse(lift.needsApproval)
        XCTAssertTrue(ApprovalGate().allows(lift))
        XCTAssertTrue(ApprovalDisplay.items(lift).isEmpty)
        // What the rules before it encode to is unchanged (the pins of #84 and #86).
        let volume = Rule(name: "n", trigger: slide(3, .vertical), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(volume.fingerprint.value, "v1:2c71170bfb935f4e84d0ab496ad0e4cf29c4da1b6534fa23b47a231e31fd9df5")
        let left = Rule(name: "n", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .brightness)])
        XCTAssertEqual(left.fingerprint.value, "v1:f99a0cad44d2ba8ee377ce45b659987abf94461aa94807568a59ce81c1bb078f")
        let turn = Rule(name: "n", trigger: .trackpadTurn(fingers: 3), actions: [.adjustLevel(level: .volume)])
        XCTAssertEqual(turn.fingerprint.value, "v1:e486f65b42ff8d0e7d5504ca8e7ff95fa870f75733738adc4e04863b23a24ca7")
    }

    // MARK: - The selection

    private func selection(_ pick: WindowSwitchPick = .lift) -> WindowSwitchSelection {
        WindowSwitchSelection(pick: pick, began: 0)
    }

    func testOneStepPerEighthOfTheRangeForwardIsMore() {
        var s = selection()
        s.listReady(count: 10)
        XCTAssertEqual(s.selected, 0, "the front window is selected at the start")
        XCTAssertFalse(s.move(to: 0.12, at: 1), "not an eighth yet")
        XCTAssertTrue(s.move(to: 0.125, at: 1))
        XCTAssertEqual(s.selected, 1)
        XCTAssertTrue(s.move(to: 0.5, at: 2))
        XCTAssertEqual(s.selected, 4)
        XCTAssertTrue(s.move(to: 1, at: 3))
        XCTAssertEqual(s.selected, 8, "the full range is eight steps")
        // Backwards: the same.
        XCTAssertTrue(s.move(to: 0.5, at: 4))
        XCTAssertEqual(s.selected, 4)
    }

    func testTurningBackStepsBackAtOnceAndATremblingFingerStepsOnce() {
        var s = selection()
        s.listReady(count: 10)
        s.move(to: 0.13, at: 1)
        XCTAssertEqual(s.selected, 1)
        // A tremble across the step's edge: one step in all, not one per crossing.
        for i in 0..<20 {
            s.move(to: i % 2 == 0 ? 0.12 : 0.13, at: 1.1)
        }
        XCTAssertEqual(s.selected, 1, "0.13 counted one step; wobbling around it adds none")
        s.move(to: 0.2, at: 2)
        XCTAssertEqual(s.selected, 1)
        s.move(to: 0.24, at: 2.1)
        XCTAssertEqual(s.selected, 1)
        XCTAssertTrue(s.move(to: 0.25, at: 2.2))
        XCTAssertEqual(s.selected, 2)
        XCTAssertTrue(s.move(to: 0.1, at: 3), "back across a step: back at once")
        XCTAssertEqual(s.selected, 1)
    }

    func testStepsStopAtBothEndsAndComeBackFromTheEnd() {
        var s = selection()
        s.listReady(count: 3)
        s.move(to: 0.5, at: 1)
        XCTAssertEqual(s.selected, 2, "clamped at the last window, no wrap")
        XCTAssertFalse(s.move(to: 0.9, at: 2), "already at the end")
        XCTAssertEqual(s.selected, 2)
        // The finger overshot by five steps; one step back moves the selection at once.
        XCTAssertTrue(s.move(to: 0.75, at: 3))
        XCTAssertEqual(s.selected, 1)
        s.move(to: -1, at: 4)
        XCTAssertEqual(s.selected, 0, "clamped at the front window")
        XCTAssertFalse(s.move(to: -2, at: 5))
        XCTAssertTrue(s.move(to: -1.875, at: 6))
        XCTAssertEqual(s.selected, 1)
    }

    func testStepsCountedBeforeTheListIsReadyAreNotLost() {
        var s = selection()
        XCTAssertFalse(s.isReady)
        XCTAssertFalse(s.move(to: 0.25, at: 1), "no list: nothing to show yet")
        s.move(to: 0.5, at: 2)
        s.move(to: 0.375, at: 3)
        XCTAssertTrue(s.listReady(count: 10))
        XCTAssertEqual(s.selected, 3)
        XCTAssertEqual(s.changedAt, 3)
        // The same walk, clamped as it would have been with the list there from the start.
        var late = selection()
        late.move(to: 1, at: 1)
        late.move(to: 0.5, at: 2)
        late.listReady(count: 3)
        var early = selection()
        early.listReady(count: 3)
        early.move(to: 1, at: 1)
        early.move(to: 0.5, at: 2)
        XCTAssertEqual(late.selected, early.selected)
        XCTAssertEqual(late.changedAt, early.changedAt)
        XCTAssertEqual(late.selected, 0)
    }

    func testEmptyAndSingleWindowListsStayPut() {
        var none = selection()
        none.listReady(count: 0)
        none.move(to: 1, at: 1)
        XCTAssertEqual(none.outcome(liftedAt: 5), .stay)
        var one = selection()
        one.listReady(count: 1)
        XCTAssertFalse(one.move(to: 1, at: 1))
        XCTAssertEqual(one.outcome(liftedAt: 5), .stay)
        XCTAssertEqual(selection().outcome(liftedAt: 5), .stay, "no list yet")
    }

    func testLiftPicksTheSelectionAndOnTheFrontWindowChangesNothing() {
        var s = selection(.lift)
        s.listReady(count: 5)
        XCTAssertEqual(s.outcome(liftedAt: 0), .stay)
        s.move(to: 0.25, at: 1)
        XCTAssertEqual(s.outcome(liftedAt: 1.0001), .pick(2), "even the moment after the last step")
        s.move(to: 0, at: 1.5)
        XCTAssertEqual(s.outcome(liftedAt: 1.5), .stay, "back on the front window")
    }

    func testRestPicksOnlyAfterTheSelectionStoodStillForAThirdOfASecond() {
        var s = selection(.rest)
        s.listReady(count: 5)
        s.move(to: 0.25, at: 10)
        XCTAssertEqual(s.outcome(liftedAt: 10.1), .cancel)
        XCTAssertEqual(s.outcome(liftedAt: 10.299), .cancel)
        XCTAssertEqual(s.outcome(liftedAt: 10.3), .pick(2))
        XCTAssertEqual(s.outcome(liftedAt: 12), .pick(2))
        // A change restarts the rest.
        s.move(to: 0.375, at: 12.5)
        XCTAssertEqual(s.outcome(liftedAt: 12.6), .cancel)
        XCTAssertEqual(s.outcome(liftedAt: 12.9), .pick(3))
        // A step that changes nothing (the end of the list) is no change.
        s.move(to: 2, at: 13)
        XCTAssertEqual(s.selected, 4)
        let at = s.changedAt
        s.move(to: 3, at: 14)
        XCTAssertEqual(s.changedAt, at)
        // On the front window nothing is picked either way.
        var front = selection(.rest)
        front.listReady(count: 5)
        XCTAssertEqual(front.outcome(liftedAt: 0.1), .stay)
    }

    func testTheRestIsMeasuredFromTheStepsOfAListThatCameLate() {
        var s = selection(.rest)
        s.move(to: 0.25, at: 1)
        s.listReady(count: 5)
        XCTAssertEqual(s.selected, 2)
        XCTAssertEqual(s.outcome(liftedAt: 1.1), .cancel, "the step was at 1, not when the list came")
        XCTAssertEqual(s.outcome(liftedAt: 1.4), .pick(2))
    }

    // MARK: - Privacy

    func testAWindowsTitleIsNotInItsDescription() {
        let entry = WindowSwitchEntry(windowNumber: 42, pid: 1, appName: "Mail", title: "Secret plans", frame: .zero)
        XCTAssertFalse("\(entry)".contains("Secret"))
        XCTAssertFalse(String(reflecting: entry).contains("Secret"))
        XCTAssertFalse("\(WindowSwitchPanelState.closed)".contains("Secret"))
        XCTAssertEqual(entry.displayTitle, "Secret plans")
        XCTAssertEqual(WindowSwitchEntry(windowNumber: 1, pid: 1, appName: "Mail").displayTitle, "Mail", "no title: the app's name")
    }

    func testThePanelStateSaysWhatItShows() {
        let a = WindowSwitchEntry(windowNumber: 1, pid: 1, appName: "Mail", title: "Inbox")
        let b = WindowSwitchEntry(windowNumber: 2, pid: 2, appName: "Safari")
        XCTAssertEqual(WindowSwitchPanelState.open(windows: [a, b], selected: 1, axis: .horizontal).accessibilityLabel,
                       "Window 2 of 2: Safari")
        AccessibilityPane.$override.withValue(.accessibility) {
            XCTAssertEqual(WindowSwitchPanelState.needsAccessibility(axis: .vertical).accessibilityLabel,
                           "Dexterity needs the “Accessibility” permission to switch windows.")
        }
        XCTAssertFalse(WindowSwitchPanelState.closed.isOpen)
        XCTAssertTrue(WindowSwitchPanelState.needsAccessibility(axis: .vertical).isOpen)
    }

    // MARK: - The Rules window

    func testTheEditorOffersItOnlyUnderAContinuousTriggerAndNamesBothActionsInTheProblems() {
        var draft = RuleDraft()
        draft.setTrigger(slide(5, .horizontal))
        draft.removeAction(id: draft.actions[0].id)
        draft.addAction(.switchWindows)
        XCTAssertEqual(draft.actions.map(\.action), [switching])
        XCTAssertTrue(draft.problems.isEmpty)
        XCTAssertEqual(draft.rule?.actions, [switching])
        draft.updateAction(id: draft.actions[0].id) { $0.withWindowPick(.rest) }
        XCTAssertEqual(draft.rule?.actions, [.switchWindows(style: .windows, pick: .rest)])
        XCTAssertEqual(draft.actions[0].action.windowPick, .rest)
        // Another action next to it, or under a trigger that fires once: a problem, as for a level.
        var mixed = draft
        mixed.addAction(.hideFrontApp)
        XCTAssertEqual(mixed.problems, [.continuousNeedsOneLevel])
        var once = RuleDraft()
        once.setTrigger(.trackpadSwipe(fingers: 3, direction: .up))
        once.addAction(.switchWindows)
        XCTAssertEqual(once.problems, [.levelNeedsContinuousTrigger])
        XCTAssertEqual(DraftProblem.continuousNeedsOneLevel.message, "A gesture that follows the fingers needs exactly one action: Adjust level or Switch windows.")
        XCTAssertEqual(DraftProblem.levelNeedsContinuousTrigger.message, "Adjust level and Switch windows work only with a gesture that follows the fingers.")
        XCTAssertEqual(RuleSentence(draft).text, "When 5-finger slide left and right in any app, do Switch windows")
    }

    func testTheActionIsFoundByItsWordsAndTheChoiceHasPlainWords() {
        XCTAssertTrue(ActionCatalog.search("switch").contains(.switchWindows))
        XCTAssertTrue(ActionCatalog.search("alt tab").contains(.switchWindows))
        XCTAssertTrue(ActionCatalog.search("window").contains(.switchWindows))
        XCTAssertFalse(ActionCatalog.search("brightness").contains(.switchWindows))
        XCTAssertEqual(ActionKind.switchWindows.category, .windows)
        XCTAssertEqual(WindowSwitchPick.lift.title, "Lifting the fingers picks the window")
        XCTAssertEqual(WindowSwitchPick.rest.title, "Resting on a window picks it")
        XCTAssertNotEqual(Loc.$override.withValue("de") { WindowSwitchPick.rest.title }, WindowSwitchPick.rest.title)
    }

    // MARK: - The ready-made rule

    func testTheReadyMadeRuleIsOffAndAFileWithoutItIsOfferedIt() {
        let trigger = slide(5, .horizontal)
        let ready = RuleFile.defaultRules.rules.filter { $0.trigger == trigger }
        XCTAssertEqual(ready.count, 1)
        XCTAssertEqual(ready[0].name, "Switch windows with a 5-finger slide left and right")
        XCTAssertEqual(ready[0].actions, [switching])
        XCTAssertFalse(ready[0].enabled, "never switched on by itself")
        XCTAssertTrue(ready[0].onlyInApps == nil || ready[0].onlyInApps!.isEmpty)
        XCTAssertTrue(ApprovalGate().allows(ready[0]))
        XCTAssertTrue(ApprovalGate.builtIn.contains(ready[0].fingerprint))
        // A user whose file has no such rule is offered it under Add Ready-Made Rule; the file itself is not changed.
        let theirs = Rule(name: "Mine", trigger: .trackpadSwipe(fingers: 5, direction: .left), actions: [.hideFrontApp])
        let oldFile = RuleFile.defaultRules.rules.filter { $0.trigger != trigger } + [theirs]
        let missing = RuleFile.readyMadeRules(missingFrom: oldFile)
        XCTAssertEqual(missing.map(\.trigger), [trigger])
        XCTAssertEqual(missing.map(\.enabled), [false])
        XCTAssertEqual(oldFile.last, theirs)
        // With it present (even renamed or switched on) it is not offered again.
        XCTAssertTrue(RuleFile.readyMadeRules(missingFrom: RuleFile.defaultRules.rules).isEmpty)
        XCTAssertFalse(RuleIndex(rules: RuleFile.defaultRules.rules, excludedApps: []).activeTriggers.contains(trigger), "off: arms nothing")
    }
}

extension SwitchWindowsTests {
    /// Both actions that follow the fingers are offered under a trigger that does, and only there (ADR-0044).
    func testTheListOffersThemOnlyUnderAContinuousTrigger() {
        let under = ActionCatalog.search("", trigger: slide(5, .horizontal))
        XCTAssertTrue(under.contains(.switchWindows))
        XCTAssertTrue(under.contains(.adjustLevel))
        XCTAssertTrue(under.contains(.hideFrontApp), "other actions stay: a rule with them is told why it cannot be saved")
        for trigger in [Trigger.trackpadSwipe(fingers: 3, direction: .up), nil] {
            let other = ActionCatalog.search("", trigger: trigger)
            XCTAssertFalse(other.contains(.switchWindows))
            XCTAssertFalse(other.contains(.adjustLevel))
            XCTAssertTrue(other.contains(.hideFrontApp))
        }
        XCTAssertEqual(ActionCatalog.search("switch windows", trigger: .trackpadTurn(fingers: 3)).first, .switchWindows)
        XCTAssertTrue(ActionKind.allCases.filter(\.isContinuous) == [.adjustLevel, .switchWindows])
    }
}

extension SwitchWindowsTests {
    /// The visualizer says what became of a switch without naming a window (#88).
    func testTheVisualizerWordsEndsOfAWindowSwitchWithoutNamingAWindow() {
        let trigger = slide(5, .horizontal)
        let going = SlideReadout(trigger: trigger, progress: 0.25, switchesWindows: true).sentence
        let lifted = SlideReadout(trigger: trigger, progress: 0.25, ended: .lifted, switchesWindows: true).sentence
        let cancelled = SlideReadout(trigger: trigger, progress: 0.25, ended: .interrupted, switchesWindows: true).sentence
        XCTAssertTrue(going.contains("5-finger slide left and right"))
        XCTAssertTrue(lifted.hasPrefix("5-finger slide left and right: lifted"))
        XCTAssertTrue(cancelled.contains("cancelled"))
        XCTAssertEqual(Set([going, lifted, cancelled]).count, 3)
        // A level slide is worded as before.
        XCTAssertEqual(SlideReadout(trigger: trigger, progress: 0.25).sentence, "5-finger slide left and right: 25 % of the full range so far.")
        XCTAssertEqual(SlideReadout(trigger: trigger, progress: 0.25, ended: .lifted).sentence,
                       "5-finger slide left and right: ended when the fingers lifted, at 25 % of the full range.")
        // It is carried from the start to the end, as the readout of each frame only says the rest.
        let diagnostics = TouchDiagnostics(settings: GestureSettings())
        var real = TouchDiagnostics.Real()
        real.slide = SlideReadout(trigger: trigger, progress: 0, switchesWindows: true)
        let frame = TouchFrame(timestamp: 0, touches: [TouchPoint(id: 1, x: 0.5, y: 0.5)], device: 1)
        _ = diagnostics.observe(frame, real: real)
        real.slide = SlideReadout(trigger: trigger, progress: 0.4)
        let update = diagnostics.observe(frame, real: real)
        XCTAssertEqual(update.slide?.switchesWindows, true)
        for language in ["de", "fr", "uk", "pl", "es", "ru"] {
            Loc.$override.withValue(language) {
                XCTAssertNotEqual(SlideReadout(trigger: trigger, progress: 0.25, ended: .lifted, switchesWindows: true).sentence, lifted, language)
                XCTAssertNotEqual(SlideReadout(trigger: trigger, progress: 0.25, ended: .interrupted, switchesWindows: true).sentence, cancelled, language)
            }
        }
    }
}

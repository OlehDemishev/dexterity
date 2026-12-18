import XCTest
import DexterityCore
@testable import DexterityEngine

/// What the engine decides for a click of the trackpad when its button goes down (#56, ADR-0040): kept back
/// only when every check says yes, let through everywhere else. The click comes from the fake trackpad
/// module's context, as the real module's mouse tap would hand it over. No event is tapped or posted.
final class ClickEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")
    private let click3 = Trigger.trackpadClick(fingers: 3)

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(with rules: [Rule], approved: Set<RuleFingerprint> = []) throws {
        h = EngineHarness(ruleApprovals: MainThreadOnlyApprovalStore(approved: approved, unreadableReason: nil))
        let data = try JSONEncoder().encode(RuleFile(profile: "default", rules: rules))
        try data.write(to: h.store.ruleFileURL("default"), options: .atomic)
        engine.start()
        engine.frontApp.bundleID.set("test.front")
    }

    /// Rules saved in the Rules window: the user wrote them, so they are approved.
    private func startSaved(_ rules: [Rule]) throws {
        try start(with: rules, approved: Set(rules.map(\.fingerprint)))
    }

    /// The down of a click on window `window` (0: unknown).
    private func down(_ trigger: Trigger, window: Int = 0, handling: Int = 0, explain: Bool = true) -> ClickDecision? {
        h.trackpad.context?.clickDown(trigger, windows: ClickWindows(underPointer: window, handling: handling), explain: explain)
    }

    private func drainActions() -> [Action] {
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        return h.handler.take().filter { $0 != sentinel }
    }

    private func kept(_ trigger: Trigger = .trackpadClick(fingers: 3), name: String = "Middle") -> Rule {
        Rule(name: name, trigger: trigger, actions: [.middleClick], suppressClick: true)
    }

    // MARK: - Kept back

    func testAnApprovedRuleThatKeepsTheClickRunsAtTheDown() throws {
        try startSaved([kept()])
        XCTAssertEqual(down(click3), ClickDecision(plan: .swallowed, outcome: .ranInsteadOfClick(rule: "Middle")))
        XCTAssertEqual(drainActions(), [.middleClick])
    }

    func testAZoneMatchesThroughTheChain() throws {
        try startSaved([kept(.trackpadClick(fingers: 3, zone: .upper))])
        XCTAssertEqual(down(.trackpadClick(fingers: 3, zone: .topLeftCorner))?.plan, .swallowed)
        XCTAssertEqual(down(.trackpadClick(fingers: 3, zone: .bottomLeftCorner))?.plan, .pass)
    }

    // MARK: - Clicks macOS makes without the button

    private func setTrackpad(_ values: [String: Int], bluetooth: Bool = false) {
        let domain = bluetooth ? SystemGestureMap.bluetoothDomain : SystemGestureMap.builtInDomain
        h.systemPreferences.domains[domain] = values.mapValues { .number($0) }
    }

    func testWithASettingThatClicksWithoutTheButtonNoClickIsKeptBack() throws {
        for (key, bluetooth) in [("Clicking", false), ("TrackpadThreeFingerDrag", true), ("Dragging", false)] {
            try startSaved([kept()])
            setTrackpad([key: 1], bluetooth: bluetooth)
            XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
            XCTAssertEqual(down(click3)?.plan, .passAndFireAtUp, key)
            XCTAssertEqual(drainActions(), [], "nothing at the down: \(key)")
            XCTAssertEqual(h.trackpad.context?.fire(click3), true, "the up fires it: \(key)")
            XCTAssertEqual(drainActions(), [.middleClick], key)
            h.tearDown()
            h = nil
        }
    }

    func testWithThoseSettingsOffAClickIsKeptBackAsBefore() throws {
        try startSaved([kept()])
        setTrackpad(["Clicking": 0, "TrackpadThreeFingerDrag": 0, "Dragging": 0])
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(down(click3)?.plan, .swallowed)
        XCTAssertEqual(engine.status.clicksWithoutTheButton, [])
    }

    func testTheSettingIsReadAgainAtReloadAndWhenSystemSettingsGoesBack() throws {
        try startSaved([kept()])
        XCTAssertEqual(down(click3)?.plan, .swallowed)
        setTrackpad(["Clicking": 1])
        XCTAssertEqual(down(click3)?.plan, .swallowed, "never read per event")
        XCTAssertEqual(engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(down(click3)?.plan, .passAndFireAtUp)
        XCTAssertEqual(engine.status.clicksWithoutTheButton, [.tapToClick])
        setTrackpad(["Clicking": 0])
        engine.frontApp.activated(Engine.systemSettingsBundleID)
        XCTAssertEqual(down(click3)?.plan, .passAndFireAtUp, "still in System Settings")
        engine.frontApp.activated("test.front")
        XCTAssertEqual(down(click3)?.plan, .swallowed, "read again when System Settings is left")
    }

    // MARK: - Let through: every way

    func testNoRuleLetsTheClickThrough() throws {
        try startSaved([kept()])
        XCTAssertEqual(down(.trackpadClick(fingers: 4)), ClickDecision(plan: .pass, outcome: .noRule))
        XCTAssertEqual(down(.trackpadClick(fingers: 4), explain: false)?.plan, .pass)
        XCTAssertEqual(drainActions(), [])
    }

    func testARuleThatKeepsTheNormalClickFiresAtTheUp() throws {
        try startSaved([Rule(name: "Plain", trigger: click3, actions: [.middleClick])])
        XCTAssertEqual(down(click3)?.plan, .passAndFireAtUp)
        XCTAssertEqual(drainActions(), [], "nothing runs at the down")
        XCTAssertEqual(h.trackpad.context?.fire(click3), true, "the up fires it as any trigger")
        XCTAssertEqual(drainActions(), [.middleClick])
    }

    func testPausedLetsTheClickThrough() throws {
        try startSaved([kept()])
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(down(click3), ClickDecision(plan: .pass, outcome: .paused))
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertEqual(down(click3)?.plan, .swallowed)
        XCTAssertEqual(drainActions(), [.middleClick])
    }

    func testRecordingATriggerLetsEveryClickThroughAndRecordsNone() throws {
        try startSaved([kept()])
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        XCTAssertEqual(down(click3)?.plan, .pass)
        XCTAssertEqual(h.trackpad.context?.fire(click3), false, "a click is never recorded, never fires")
        XCTAssertEqual(engine.execute(.cancelTriggerRecording, from: .ui), .ok)
        XCTAssertEqual(drainActions(), [])
    }

    func testAnExcludedFrontAppLetsTheClickThrough() throws {
        var rule = kept()
        rule.exceptApps = ["test.front"]
        try startSaved([rule])
        XCTAssertEqual(down(click3)?.plan, .pass)
        engine.frontApp.bundleID.set("test.other")
        XCTAssertEqual(down(click3)?.plan, .swallowed)
    }

    func testARuleWaitingForApprovalLetsTheClickThrough() throws {
        // Written into the file by another program: keeping the click back needs an approval (ADR-0034).
        let rule = Rule(name: "Outside", trigger: click3, actions: [.hideFrontApp], suppressClick: true)
        XCTAssertTrue(rule.needsApproval)
        try start(with: [rule])
        XCTAssertEqual(down(click3)?.plan, .pass)
        XCTAssertEqual(h.trackpad.context?.fire(click3), false)
        XCTAssertEqual(drainActions(), [])
    }

    func testTheReadyMadeRulesNeedNoApproval() throws {
        var rules = RuleFile.defaultRules.rules
        for i in rules.indices where rules[i].actions == [.middleClick] { rules[i].enabled = true }
        try start(with: rules)
        XCTAssertEqual(down(click3)?.plan, .swallowed)
        XCTAssertEqual(h.trackpad.context?.fire(.trackpadTap(fingers: 3)), true)
        XCTAssertEqual(drainActions(), [.middleClick, .middleClick])
    }

    func testOverDexteritysOwnWindowTheClickGoesOnAndTheRuleFiresAtTheUp() throws {
        try startSaved([kept()])
        // Main's snapshot of Dexterity's windows (a fake: the engine only reads it).
        engine.ownUI.set(OwnUISnapshot(windows: [77]))
        XCTAssertEqual(down(click3, window: 77)?.plan, .passAndFireAtUp)
        XCTAssertEqual(drainActions(), [], "nothing ran instead of the click")
        XCTAssertEqual(down(click3, window: 78)?.plan, .swallowed, "another app's window")
        XCTAssertEqual(drainActions(), [.middleClick])
    }

    func testOurWindowUnderAnotherAppsClickThroughOverlayIsStillOurs() throws {
        try startSaved([kept()])
        engine.ownUI.set(OwnUISnapshot(windows: [77]))
        XCTAssertEqual(down(click3, window: 99, handling: 77)?.plan, .passAndFireAtUp,
                       "the overlay is topmost, our window gets the click")
        XCTAssertEqual(down(click3, window: 77, handling: 99)?.plan, .passAndFireAtUp, "either number: fails open")
        XCTAssertEqual(drainActions(), [])
        XCTAssertEqual(down(click3, window: 99, handling: 98)?.plan, .swallowed)
    }

    func testWhileAMenuOfOursIsOpenNoClickIsKeptBack() throws {
        try startSaved([kept()])
        engine.ownUI.set(OwnUISnapshot(menusOpen: 1))
        XCTAssertEqual(down(click3, window: 78)?.plan, .passAndFireAtUp)
        XCTAssertEqual(down(click3, window: 0)?.plan, .passAndFireAtUp)
        engine.ownUI.set(OwnUISnapshot())
        XCTAssertEqual(down(click3, window: 78)?.plan, .swallowed)
    }

    func testWithDexterityInFrontTheClickGoesOn() throws {
        try startSaved([kept()])
        engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertEqual(down(click3)?.plan, .passAndFireAtUp)
    }

    /// The settings that make macOS click without the button are changed in System Settings, and are read again
    /// only when it stops being in front: until then no click is kept back, the one that leaves it included
    /// (its down arrives while System Settings is still the app in front).
    func testWithSystemSettingsInFrontTheClickGoesOn() throws {
        try startSaved([kept()])
        engine.frontApp.bundleID.set(Engine.systemSettingsBundleID)
        XCTAssertEqual(down(click3)?.plan, .passAndFireAtUp)
        XCTAssertEqual(drainActions(), [], "nothing runs at the down")
        engine.frontApp.bundleID.set("com.example.other")
        XCTAssertEqual(down(click3)?.plan, .swallowed)
    }

    func testAOneFingerClickOnTheWholeTrackpadIsNeverKeptBack() throws {
        // Written by hand into the file, approved even: the engine still lets the click through.
        let rule = kept(.trackpadClick(fingers: 1))
        try startSaved([rule])
        XCTAssertEqual(down(.trackpadClick(fingers: 1))?.plan, .passAndFireAtUp)
        XCTAssertEqual(down(.trackpadClick(fingers: 1, zone: .bottomEdge))?.plan, .passAndFireAtUp)
        XCTAssertEqual(drainActions(), [])
    }

    func testAOneFingerClickInACornerMayBeKeptBack() throws {
        try startSaved([kept(.trackpadClick(fingers: 1, zone: .bottomRightCorner))])
        XCTAssertEqual(down(.trackpadClick(fingers: 1, zone: .bottomRightCorner))?.plan, .swallowed)
        XCTAssertEqual(down(.trackpadClick(fingers: 1, zone: .bottomLeftCorner))?.plan, .pass)
    }

    // MARK: - Quit, status

    func testQuitTakesTheClickTapAwayAfterTheModulesStop() throws {
        try startSaved([kept()])
        engine.stop()
        XCTAssertEqual(h.trackpad.releaseMouseTapCalls, [false])
    }

    func testTheStatusSaysWhetherAForceClickCanHappen() throws {
        try startSaved([])
        h.trackpad.devices = [TouchDevice(id: 1, kind: .builtInTrackpad, forceTouch: false)]
        h.systemPreferences.domains = [SystemGestureMap.builtInDomain: ["ForceSuppressed": .number(0)]]
        XCTAssertEqual(status().forceClick, .noForceTouchTrackpad)
        h.trackpad.devices = [TouchDevice(id: 1, kind: .magicTrackpad, forceTouch: true)]
        XCTAssertEqual(status().forceClick, .available)
        h.systemPreferences.domains = [SystemGestureMap.builtInDomain: ["ForceSuppressed": .number(1)]]
        XCTAssertEqual(status().forceClick, .turnedOff)
    }

    private func status() -> EngineStatus {
        // A status refresh reads the devices and the setting again.
        _ = engine.execute(.reloadConfig, from: .ui)
        guard case .status(let status) = engine.execute(.getStatus, from: .ui) else {
            XCTFail("no status")
            return EngineStatus()
        }
        return status
    }
}

/// The Middle click action (#56): posted through a sender, on the actions queue. A fake sender: no event.
final class MiddleClickActionTests: XCTestCase {
    final class FakePoster: MiddleClickPosting {
        private(set) var posts = 0
        var works = true
        func postMiddleClick() -> Bool { posts += 1; return works }
    }

    func testPostsOneMiddleClick() {
        let poster = FakePoster()
        let handler = MouseActionHandler(poster: poster)
        XCTAssertTrue(handler.handles(.middleClick))
        XCTAssertFalse(handler.handles(.hideFrontApp))
        handler.perform(.middleClick)
        handler.perform(.hideFrontApp)
        XCTAssertEqual(poster.posts, 1)
        poster.works = false
        handler.perform(.middleClick)
        XCTAssertEqual(poster.posts, 2)
    }

    func testAMiddleClickIsNoCodeAndNeedsApproval() {
        XCTAssertFalse(Action.middleClick.executesCode)
        XCTAssertTrue(Action.middleClick.needsApproval)
        XCTAssertTrue(Command.runActions(actions: [.middleClick]).risk >= .run)
    }
}

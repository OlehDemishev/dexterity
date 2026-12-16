import XCTest
import DexterityCore
@testable import DexterityEngine

/// Tap zones through the engine (#19): a zoned tap fires the most specific rule that applies in the
/// front app, at most one rule, and an unmatched tap is reported once. Fake modules, temp config folder.
final class TapZoneEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let sentinel: Action = .openApp(bundleID: "test.sentinel")

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        engine.start()
        // Pretend a known app is in front; the real tracker may update it, so tests set it before firing.
        engine.frontApp.bundleID.set("test.front")
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private func tap4(_ zone: TapZone?) -> Trigger { .trackpadTap(fingers: 4, zone: zone) }

    private func setRules(_ rules: [Rule]) {
        for old in engine.ruleFile.rules {
            XCTAssertEqual(engine.execute(.deleteRule(id: old.id), from: .ui), .ok)
        }
        for rule in rules {
            XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        }
    }

    private func fire(_ trigger: Trigger, in app: String = "test.front") -> Bool? {
        engine.frontApp.bundleID.set(app)
        return h.trackpad.context?.fire(trigger)
    }

    private func drainActions() -> [Action] {
        let done = h.handler.expectation(for: sentinel, in: self)
        XCTAssertEqual(engine.execute(.runActions(actions: [sentinel]), from: .ui), .ok)
        wait(for: [done], timeout: 10)
        return h.handler.take().filter { $0 != sentinel }
    }

    private func drainMain() {
        let main = expectation(description: "main queue drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    // The owner's two rules (#19) plus a whole-trackpad rule and a quarter rule.
    private var rules: [Rule] {
        [
            Rule(name: "Quit app (upper part)", trigger: tap4(.upper), exceptApps: ["com.apple.finder"], actions: [.quitFrontApp]),
            Rule(name: "Minimize window (lower part)", trigger: tap4(.lower), actions: [.minimizeFrontWindow]),
            Rule(name: "Whole", trigger: tap4(nil), actions: [.hideFrontApp]),
            Rule(name: "Top left in Safari", trigger: tap4(.topLeft), onlyInApps: ["com.apple.Safari"], actions: [.closeFrontWindow])
        ]
    }

    func testZonedTapFiresOneRuleWithFallback() {
        setRules(rules)
        XCTAssertEqual(fire(tap4(.upper)), true)
        XCTAssertEqual(drainActions(), [.quitFrontApp])
        XCTAssertEqual(fire(tap4(.lower)), true)
        XCTAssertEqual(drainActions(), [.minimizeFrontWindow])

        // A quarter falls back to its part, unless a quarter rule applies in the front app.
        XCTAssertEqual(fire(tap4(.topLeft)), true)
        XCTAssertEqual(drainActions(), [.quitFrontApp], "no quarter rule here: the upper rule")
        XCTAssertEqual(fire(tap4(.topLeft), in: "com.apple.Safari"), true)
        XCTAssertEqual(drainActions(), [.closeFrontWindow], "the quarter rule in Safari, and only it")

        // The upper rule does not apply in Finder: the whole-trackpad rule fires instead.
        XCTAssertEqual(fire(tap4(.upper), in: "com.apple.finder"), true)
        XCTAssertEqual(drainActions(), [.hideFrontApp])
        XCTAssertEqual(fire(tap4(.topRight), in: "com.apple.finder"), true)
        XCTAssertEqual(drainActions(), [.hideFrontApp])
    }

    func testTheModuleIsArmedForTheZones() {
        setRules(rules)
        XCTAssertEqual(h.trackpad.lastIndex?.activeTriggers(forModule: "trackpad"),
                       [tap4(.upper), tap4(.lower), tap4(nil), tap4(.topLeft)])
    }

    func testUnmatchedZonedTapIsReportedOnceWithItsZone() {
        setRules([Rule(name: "Upper only", trigger: tap4(.upper), actions: [.quitFrontApp])])
        var published: [String?] = []
        engine.onStatusChange = { published.append($0.lastEvent) }
        XCTAssertEqual(fire(tap4(.bottomLeft)), false)
        drainMain()
        XCTAssertEqual(published.filter { $0 == tap4(.bottomLeft).title }.count, 1, "\(published)")
        XCTAssertEqual(published.compactMap { $0 }.filter { $0.contains("tap") }.count, 1, "reported once, not per level")
        XCTAssertEqual(drainActions(), [])
    }

    func testMatchedZonedTapIsShownWithTheRule() {
        setRules(rules)
        XCTAssertEqual(fire(tap4(.lower)), true)
        drainMain()
        XCTAssertEqual(engine.status.lastEvent, "4-finger tap on the lower part → Minimize window (lower part)")
        _ = drainActions()
    }

    func testRecordingDropsTheZone() {
        setRules(rules)
        var outcomes: [TriggerRecordingOutcome] = []
        engine.onTriggerRecordingFinished = { outcomes.append($0) }
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        // A zoned tap recognized before the trackpad switched to the recordable (zoneless) set.
        XCTAssertEqual(fire(tap4(.topLeft)), true)
        drainMain()
        engine.inputThread.performSync {}
        XCTAssertEqual(outcomes, [.recorded(tap4(nil))])
        XCTAssertEqual(drainActions(), [], "no rule fired")
    }

    func testRuleFileWithAnUnknownZoneIsNeverReadAsAWholeTrackpadTap() throws {
        // An unknown zone makes only that rule unreadable (#21): it is skipped and kept in the file, the
        // defaults do not come back. What matters here: the rule never becomes a tap anywhere.
        let harness = EngineHarness()
        defer { harness.tearDown() }
        try FileManager.default.createDirectory(at: harness.store.rulesDirectory, withIntermediateDirectories: true)
        try writeText(
            #"{"rules": [{"name": "Future", "trigger": {"trackpadTap": {"fingers": 4, "zone": "leftEdge"}}, "actions": [{"quitFrontApp": {}}]}]}"#,
            to: harness.store.ruleFileURL("default")
        )
        harness.engine.start()
        XCTAssertNil(harness.engine.status.configError, "not a broken file")
        XCTAssertEqual(harness.engine.status.unreadableRules, ["Rule 1 “Future”: trigger.trackpadTap.zone: unknown or invalid value"])
        XCTAssertFalse(harness.engine.ruleFile.rules.contains { $0.name == "Future" })
        XCTAssertEqual(harness.engine.ruleFile.rules, [], "defaults not loaded")
        XCTAssertNil(harness.trackpad.lastIndex?.match(tap4(nil), frontBundleID: "test.front"), "no whole-trackpad tap")
        XCTAssertEqual(harness.trackpad.context?.fire(tap4(nil)), false)
        let broken = try FileManager.default.contentsOfDirectory(atPath: harness.store.backupsDirectory.path)
            .filter { $0.hasPrefix("broken-") }
        XCTAssertEqual(broken, [], "the file is not moved: the rule stays in it")
    }
}

import XCTest
@testable import DexterityCore

/// Tap zones (#19): the zone in the trigger and its JSON, where the recognizer puts a tap, and the
/// fallback from the most specific rule to the least.
/// Split lines are referred to by name (`TapZone.splitX`, `splitY`), except where the owner's decision
/// itself is under test: the middle of the trackpad is lower, so it only minimizes.
final class TapZoneTests: XCTestCase {
    private let settings = GestureSettings()
    private let eps = 0.01

    /// `count` fingers whose average position is exactly (x, y), spread horizontally.
    private func fingers(_ count: Int, at x: Double, _ y: Double, gap: Double = 0.04) -> [TouchPoint] {
        let offset = gap * Double(count - 1) / 2
        return (0..<count).map { TouchPoint(id: $0, x: x - offset + Double($0) * gap, y: y) }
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

    /// A clean 4-finger tap at (x, y).
    private func tap(_ arbiter: GestureArbiter, at x: Double, _ y: Double, fingers count: Int = 4) -> [Trigger] {
        run(arbiter, [(0, fingers(count, at: x, y)), (0.05, fingers(count, at: x, y)), (0.1, [])])
    }

    private func tap4(_ zone: TapZone?) -> Trigger { .trackpadTap(fingers: 4, zone: zone) }

    // MARK: - Zone geometry

    func testTheMiddleOfTheTrackpadIsLower() {
        // Owner's decision: the upper part is the top 40 %, so a tap in the middle only minimizes.
        XCTAssertEqual(TapZone.splitY, 0.6)
        XCTAssertEqual(TapZone.splitX, 0.5)
        XCTAssertEqual(TapZone.zone(x: 0.5, y: 0.5, precision: .part), .lower)
        XCTAssertEqual(TapZone.zone(x: 0.5, y: 0.5, precision: .quarter), .bottomRight)
    }

    func testPointsNearTheLines() {
        let y = TapZone.splitY
        let x = TapZone.splitX
        XCTAssertEqual(TapZone.zone(x: 0.2, y: y + eps, precision: .part), .upper)
        XCTAssertEqual(TapZone.zone(x: 0.2, y: y - eps, precision: .part), .lower)
        XCTAssertEqual(TapZone.zone(x: 0.2, y: y, precision: .part), .lower, "on the line counts as lower, the harmless side")
        XCTAssertEqual(TapZone.zone(x: x - eps, y: y + eps, precision: .quarter), .topLeft)
        XCTAssertEqual(TapZone.zone(x: x + eps, y: y + eps, precision: .quarter), .topRight)
        XCTAssertEqual(TapZone.zone(x: x - eps, y: y - eps, precision: .quarter), .bottomLeft)
        XCTAssertEqual(TapZone.zone(x: x + eps, y: y - eps, precision: .quarter), .bottomRight)
        XCTAssertEqual(TapZone.zone(x: x, y: y, precision: .quarter), .bottomRight, "on both lines: lower and right")
        XCTAssertNil(TapZone.zone(x: 0.1, y: 0.9, precision: .none))
    }

    func testQuartersNestInTheirPart() {
        // A quarter's part is the part the same point falls into, everywhere on the trackpad.
        for x in stride(from: 0.0, through: 1.0, by: 0.05) {
            for y in stride(from: 0.0, through: 1.0, by: 0.05) {
                let quarter = TapZone.zone(x: x, y: y, precision: .quarter)
                let part = TapZone.zone(x: x, y: y, precision: .part)
                XCTAssertEqual(quarter?.enclosing, part, "(\(x), \(y))")
            }
        }
        XCTAssertNil(TapZone.upper.enclosing)
        XCTAssertNil(TapZone.lower.enclosing)
        XCTAssertEqual(TapZone.allCases.filter { $0.precision == .quarter }.count, 4)
        XCTAssertEqual(TapZone.allCases.filter { $0.precision == .part }.count, 2)
    }

    func testLessSpecificChain() {
        XCTAssertEqual(tap4(.topLeft).lessSpecific, tap4(.upper))
        XCTAssertEqual(tap4(.bottomRight).lessSpecific, tap4(.lower))
        XCTAssertEqual(tap4(.upper).lessSpecific, tap4(nil))
        XCTAssertNil(tap4(nil).lessSpecific)
        XCTAssertNil(Trigger.trackpadSwipe(fingers: 4, direction: .up).lessSpecific)
        XCTAssertEqual(tap4(.topRight).withoutZone, tap4(nil))
        XCTAssertEqual(Trigger.trackpadPinch(fingers: 2, direction: .inward).withoutZone, .trackpadPinch(fingers: 2, direction: .inward))
    }

    func testTitles() {
        XCTAssertEqual(tap4(nil).title, "4-finger tap")
        XCTAssertEqual(tap4(.upper).title, "4-finger tap on the upper part")
        XCTAssertEqual(tap4(.lower).title, "4-finger tap on the lower part")
        XCTAssertEqual(tap4(.topLeft).title, "4-finger tap on the top left quarter")
        let rule = Rule(name: "m", trigger: tap4(.lower), actions: [.minimizeFrontWindow])
        XCTAssertEqual(rule.sentence, "When 4-finger tap on the lower part in any app, do Minimize window")
    }

    // MARK: - JSON (ADR-0004)

    func testZonelessTapJSONIsUnchanged() throws {
        let old = try JSONDecoder().decode(Trigger.self, from: Data(#"{"trackpadTap": {"fingers": 4}}"#.utf8))
        XCTAssertEqual(old, tap4(nil))
        XCTAssertEqual(old, .trackpadTap(fingers: 4), "the default argument keeps old call sites")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(tap4(nil)), as: UTF8.self), #"{"trackpadTap":{"fingers":4}}"#,
                       "no zone key for the whole trackpad")
    }

    func testZonedTapJSON() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try encoder.encode(tap4(.upper)), as: UTF8.self),
                       #"{"trackpadTap":{"fingers":4,"zone":"upper"}}"#)
        for zone in TapZone.allCases {
            let data = try JSONEncoder().encode(tap4(zone))
            XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: data), tap4(zone))
        }
        let json = #"{"trackpadTap": {"fingers": 4, "zone": "bottomLeft"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)), tap4(.bottomLeft))
        let explicitNull = #"{"trackpadTap": {"fingers": 4, "zone": null}}"#
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: Data(explicitNull.utf8)), tap4(nil))
    }

    func testUnknownZoneIsAnErrorNotAWholeTrackpadTap() {
        // Reading an unknown zone as "whole trackpad" would turn a zoned quit rule into one for every tap.
        let json = #"{"trackpadTap": {"fingers": 4, "zone": "leftEdge"}}"#
        XCTAssertThrowsError(try JSONDecoder().decode(Trigger.self, from: Data(json.utf8)))
    }

    func testOwnersRulesRoundTrip() throws {
        let json = """
        {
          "rules": [
            { "name": "Quit app (upper part)", "trigger": { "trackpadTap": { "fingers": 4, "zone": "upper" } },
              "actions": [ { "quitFrontApp": {} } ] },
            { "name": "Minimize window (lower part)", "trigger": { "trackpadTap": { "fingers": 4, "zone": "lower" } },
              "actions": [ { "minimizeFrontWindow": {} } ] }
          ]
        }
        """
        let file = try JSONDecoder().decode(RuleFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.rules.map(\.trigger), [tap4(.upper), tap4(.lower)])
        XCTAssertEqual(file.rules.map(\.actions), [[.quitFrontApp], [.minimizeFrontWindow]])
        XCTAssertEqual(try JSONDecoder().decode(RuleFile.self, from: JSONEncoder().encode(file)), file)
    }

    // MARK: - Minimize window action

    func testMinimizeActionJSONAndRisk() throws {
        let encoder = JSONEncoder()
        XCTAssertEqual(String(decoding: try encoder.encode(Action.minimizeFrontWindow), as: UTF8.self), #"{"minimizeFrontWindow":{}}"#)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(#"{"minimizeFrontWindow": {}}"#.utf8)), .minimizeFrontWindow)
        XCTAssertEqual(Action.minimizeFrontWindow.title, "Minimize window")
        XCTAssertFalse(Action.minimizeFrontWindow.executesCode)
        XCTAssertEqual(Command.runActions(actions: [.minimizeFrontWindow]).risk, .run)
        let rule = Rule(name: "m", trigger: tap4(.lower), actions: [.minimizeFrontWindow])
        XCTAssertEqual(Command.upsertRule(rule: rule).risk, .modify)
        XCTAssertEqual(Transport.http.decision(for: .runActions(actions: [.minimizeFrontWindow])), .allow)
        var linked = rule
        linked.allowExternalRun = true
        XCTAssertTrue(Transport.http.mayRun(linked))
    }

    // MARK: - Recognizer

    func testWholeTrackpadRulesOnlyGiveAZonelessTap() {
        XCTAssertEqual(tap(arbiter([tap4(nil)]), at: 0.5, 0.9), [tap4(nil)])
    }

    func testPartRulesGiveTheUpperOrLowerPart() {
        let triggers: Set<Trigger> = [tap4(.upper), tap4(.lower)]
        XCTAssertEqual(tap(arbiter(triggers), at: 0.3, TapZone.splitY + 0.2), [tap4(.upper)])
        XCTAssertEqual(tap(arbiter(triggers), at: 0.3, TapZone.splitY - 0.2), [tap4(.lower)])
        XCTAssertEqual(tap(arbiter(triggers), at: 0.3, TapZone.splitY + eps), [tap4(.upper)])
        XCTAssertEqual(tap(arbiter(triggers), at: 0.3, TapZone.splitY - eps), [tap4(.lower)])
        XCTAssertEqual(tap(arbiter(triggers), at: 0.5, 0.5), [tap4(.lower)], "the middle is lower")
        XCTAssertEqual(tap(arbiter(triggers), at: 0.3, TapZone.splitY), [tap4(.lower)], "on the line is lower")
    }

    func testOneZonedRuleArmsTheFingerCountAndGivesTheZoneEverywhere() {
        // Only an upper rule: a lower tap is still recognized (the engine reports it unmatched once).
        let a = arbiter([tap4(.upper)])
        XCTAssertEqual(tap(a, at: 0.5, 0.2), [tap4(.lower)])
        XCTAssertEqual(tap(a, at: 0.5, 0.2, fingers: 3), [], "3 fingers: not armed")
    }

    func testQuarterRulesGiveTheQuarter() {
        let triggers: Set<Trigger> = [tap4(.topLeft), tap4(.upper), tap4(nil)]
        let x = TapZone.splitX
        let y = TapZone.splitY
        XCTAssertEqual(tap(arbiter(triggers), at: x - 0.2, y + 0.2), [tap4(.topLeft)])
        XCTAssertEqual(tap(arbiter(triggers), at: x + 0.2, y + 0.2), [tap4(.topRight)])
        XCTAssertEqual(tap(arbiter(triggers), at: x - 0.2, y - 0.2), [tap4(.bottomLeft)])
        XCTAssertEqual(tap(arbiter(triggers), at: x + 0.2, y - 0.2), [tap4(.bottomRight)])
        XCTAssertEqual(tap(arbiter(triggers), at: x - eps, y + eps), [tap4(.topLeft)])
        XCTAssertEqual(tap(arbiter(triggers), at: x + eps, y - eps), [tap4(.bottomRight)])
    }

    func testInvertYFlipsTheZone() {
        let inverted = GestureSettings(invertY: true)
        let triggers: Set<Trigger> = [tap4(.upper), tap4(.lower)]
        // With invertY the device's Y grows downwards: a small Y is near the top.
        XCTAssertEqual(tap(arbiter(triggers, settings: inverted), at: 0.3, 0.1), [tap4(.upper)])
        XCTAssertEqual(tap(arbiter(triggers, settings: inverted), at: 0.3, 0.9), [tap4(.lower)])
        XCTAssertEqual(tap(arbiter(triggers, settings: inverted), at: 0.5, 0.5), [tap4(.lower)], "the middle is still lower")
        XCTAssertEqual(tap(arbiter(triggers, settings: inverted), at: 0.3, 1 - TapZone.splitY - eps), [tap4(.upper)])
        XCTAssertEqual(tap(arbiter(triggers, settings: inverted), at: 0.3, 1 - TapZone.splitY + eps), [tap4(.lower)])
        // Consistent with swipes: with invertY a decreasing device Y is a swipe up, towards the upper part.
    }

    func testZoneIsWhereAllFingersLanded() {
        // Fingers land one by one; the first ones low, the fourth lands, then the fingers drift a little
        // (less than the tap's movement limit) before lifting one by one. The landing decides.
        let a = arbiter([tap4(.upper), tap4(.lower)])
        let y = TapZone.splitY
        let fired = run(a, [
            (0.00, fingers(1, at: 0.3, y - 0.3)),
            (0.03, fingers(2, at: 0.3, y - 0.3)),
            (0.06, fingers(3, at: 0.3, y - 0.3)),
            (0.09, fingers(4, at: 0.3, y + 0.02)),
            (0.12, fingers(4, at: 0.3, y - 0.01)),
            (0.15, Array(fingers(4, at: 0.3, y - 0.01).prefix(2))),
            (0.18, [])
        ])
        XCTAssertEqual(fired, [tap4(.upper)])
    }

    func testAFingerBouncingDoesNotMoveTheLanding() {
        // 4 fingers land in the upper part, one lifts, and it lands again lower down (4 → 3 → 4), all
        // within the tap's movement limit: the landing stays where the four first came down.
        let a = arbiter([tap4(.upper), tap4(.lower)])
        let y = TapZone.splitY
        let landed = fingers(4, at: 0.3, y + 0.01)
        var bounced = landed
        bounced[3].y = y - 0.08
        let fired = run(a, [
            (0.00, landed),
            (0.04, Array(landed.prefix(3))),
            (0.08, bounced),
            (0.12, [])
        ])
        XCTAssertEqual(fired, [tap4(.upper)])
        // Sanity: the bounced frame alone lies in the lower part.
        XCTAssertLessThan(TouchFrame(timestamp: 0, touches: bounced).centroid.y, y)
    }

    // MARK: - Matching: quarter > part > whole, app filters at each level

    func testMostSpecificRuleWins() {
        let index = RuleIndex(rules: [
            Rule(name: "whole", trigger: tap4(nil), actions: [.hideFrontApp]),
            Rule(name: "upper", trigger: tap4(.upper), actions: [.quitFrontApp]),
            Rule(name: "top left", trigger: tap4(.topLeft), actions: [.closeFrontWindow])
        ], excludedApps: [])
        XCTAssertEqual(index.match(tap4(.topLeft), frontBundleID: nil)?.name, "top left")
        XCTAssertEqual(index.match(tap4(.topRight), frontBundleID: nil)?.name, "upper", "no top-right rule")
        XCTAssertEqual(index.match(tap4(.upper), frontBundleID: nil)?.name, "upper")
        XCTAssertEqual(index.match(tap4(.bottomLeft), frontBundleID: nil)?.name, "whole", "no lower rules")
        XCTAssertEqual(index.match(tap4(.lower), frontBundleID: nil)?.name, "whole")
        XCTAssertEqual(index.match(tap4(nil), frontBundleID: nil)?.name, "whole")
        XCTAssertNil(index.match(.trackpadTap(fingers: 3, zone: .topLeft), frontBundleID: nil))
    }

    func testAppFiltersApplyAtEveryLevel() {
        let index = RuleIndex(rules: [
            Rule(name: "whole", trigger: tap4(nil), exceptApps: ["com.apple.finder"], actions: [.hideFrontApp]),
            Rule(name: "upper in Safari", trigger: tap4(.upper), onlyInApps: ["com.apple.Safari"], actions: [.quitFrontApp]),
            Rule(name: "top left not in Notes", trigger: tap4(.topLeft), exceptApps: ["com.apple.Notes"], actions: [.closeFrontWindow]),
            Rule(name: "top left off", enabled: false, trigger: tap4(.topRight), actions: [.closeFrontWindow])
        ], excludedApps: ["com.game"])
        XCTAssertEqual(index.match(tap4(.topLeft), frontBundleID: "com.apple.Safari")?.name, "top left not in Notes")
        XCTAssertEqual(index.match(tap4(.topLeft), frontBundleID: "com.apple.Notes")?.name, "whole", "quarter filtered, part not in Notes")
        XCTAssertEqual(index.match(tap4(.topRight), frontBundleID: "com.apple.Safari")?.name, "upper in Safari", "disabled quarter skipped")
        XCTAssertEqual(index.match(tap4(.topRight), frontBundleID: "com.apple.Mail")?.name, "whole")
        XCTAssertNil(index.match(tap4(.topRight), frontBundleID: "com.apple.finder"), "every level filtered out")
        XCTAssertNil(index.match(tap4(.topLeft), frontBundleID: "com.game"), "excluded app: nothing")
        XCTAssertEqual(index.match(tap4(.topLeft), frontBundleID: "com.apple.finder")?.name, "top left not in Notes")
    }

    func testAppSpecificRuleWinsWithinALevelButNotAcrossLevels() {
        let index = RuleIndex(rules: [
            Rule(name: "upper", trigger: tap4(.upper), actions: [.quitFrontApp]),
            Rule(name: "upper in Safari", trigger: tap4(.upper), onlyInApps: ["com.apple.Safari"], actions: [.hideFrontApp]),
            Rule(name: "whole in Safari", trigger: tap4(nil), onlyInApps: ["com.apple.Safari"], actions: [.closeFrontWindow])
        ], excludedApps: [])
        XCTAssertEqual(index.match(tap4(.upper), frontBundleID: "com.apple.Safari")?.name, "upper in Safari")
        XCTAssertEqual(index.match(tap4(.upper), frontBundleID: "com.apple.Mail")?.name, "upper")

        // Across levels the zone decides, not app-specificity: an any-app upper rule beats a Safari-only
        // whole-trackpad rule while Safari is in front.
        let acrossLevels = RuleIndex(rules: [
            Rule(name: "upper", trigger: tap4(.upper), actions: [.quitFrontApp]),
            Rule(name: "whole in Safari", trigger: tap4(nil), onlyInApps: ["com.apple.Safari"], actions: [.closeFrontWindow])
        ], excludedApps: [])
        XCTAssertEqual(acrossLevels.match(tap4(.upper), frontBundleID: "com.apple.Safari")?.name, "upper")
        XCTAssertEqual(acrossLevels.match(tap4(.topLeft), frontBundleID: "com.apple.Safari")?.name, "upper")
        XCTAssertEqual(acrossLevels.match(tap4(.lower), frontBundleID: "com.apple.Safari")?.name, "whole in Safari")
    }

    func testActiveTriggersKeepZones() {
        let index = RuleIndex(rules: [
            Rule(name: "u", trigger: tap4(.upper), actions: [.quitFrontApp]),
            Rule(name: "l", trigger: tap4(.lower), actions: [.minimizeFrontWindow])
        ], excludedApps: [])
        XCTAssertEqual(index.activeTriggers(forModule: "trackpad"), [tap4(.upper), tap4(.lower)])
    }

    // MARK: - Trigger recording (#5)

    func testRecordingArmsZonelessTapsOnly() {
        let recordable = TriggerRecording.recordableTrackpadTriggers
        for case .trackpadTap(_, let zone) in recordable {
            XCTAssertNil(zone)
        }
        let a = arbiter(recordable)
        XCTAssertEqual(tap(a, at: 0.2, 0.9), [tap4(nil)], "a tap in the upper part is recorded without a zone")
    }

    func testZonedFixtureReplays() {
        // A recording whose header expects a zoned tap replays as that zone (ADR-0007).
        let y = TapZone.splitY + 0.2
        let recording = TouchRecording(expected: tap4(.upper), frames: [
            TouchFrame(timestamp: 0, touches: fingers(4, at: 0.4, y)),
            TouchFrame(timestamp: 0.05, touches: fingers(4, at: 0.4, y)),
            TouchFrame(timestamp: 0.1, touches: [])
        ])
        XCTAssertEqual(recording.replay(activeTriggers: [tap4(.upper)], settings: settings), [tap4(.upper)])
    }
}

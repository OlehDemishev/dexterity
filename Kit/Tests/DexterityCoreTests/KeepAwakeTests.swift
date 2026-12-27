import XCTest
@testable import DexterityCore

/// The pure part of "Keep Awake" (#172, ADR-0062 point 4). No clock and no system.
final class KeepAwakeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let app = "com.example.render"

    private func reason(_ hold: KeepAwakeHold? = nil, _ settings: KeepAwakeSettings, _ situation: KeepAwakeSituation,
                        after seconds: TimeInterval = 0) -> KeepAwakeReason? {
        KeepAwakeRules.reason(hold: hold, settings: settings, situation: situation, now: now.addingTimeInterval(seconds))
    }

    func testNothingHoldsByDefault() {
        let around = KeepAwakeSituation(onPower: true, externalDisplay: true, runningApps: [app])
        XCTAssertNil(reason(nil, KeepAwakeSettings(), around))
    }

    func testTheHoldByHandComesFirstThenPowerDisplayAndTheAppsInOrder() {
        let other = "com.example.other"
        var settings = KeepAwakeSettings(whileOnPower: true, whileExternalDisplay: true, whileApps: [app, other])
        var around = KeepAwakeSituation(onPower: true, externalDisplay: true, runningApps: [other, app.uppercased()])
        let hold = KeepAwakeHold.starting(.quarterHour, at: now)
        XCTAssertEqual(reason(hold, settings, around), .manual(until: now.addingTimeInterval(900)))
        XCTAssertEqual(reason(nil, settings, around), .power)
        around.onPower = false
        XCTAssertEqual(reason(nil, settings, around), .display)
        around.externalDisplay = false
        XCTAssertEqual(reason(nil, settings, around), .app(app), "the first listed, whatever its spelling")
        around.runningApps = [other]
        XCTAssertEqual(reason(nil, settings, around), .app(other))
        around.runningApps = []
        XCTAssertNil(reason(nil, settings, around))
        settings.whileOnPower = false
        XCTAssertNil(reason(nil, settings, KeepAwakeSituation(onPower: true)), "a rule that is off")
    }

    func testATimedHoldEndsAndSaysWhenToLookAgain() {
        let hold = KeepAwakeHold.starting(.hour, at: now)
        XCTAssertEqual(KeepAwakeRules.nextLook(hold: hold, now: now), now.addingTimeInterval(3600))
        XCTAssertNotNil(reason(hold, KeepAwakeSettings(), KeepAwakeSituation(), after: 3599))
        XCTAssertNil(reason(hold, KeepAwakeSettings(), KeepAwakeSituation(), after: 3600))
        XCTAssertNil(KeepAwakeRules.nextLook(hold: hold, now: now.addingTimeInterval(3600)))
        let endless = KeepAwakeHold.starting(.untilOff, at: now)
        XCTAssertNil(endless.until)
        XCTAssertNil(KeepAwakeRules.nextLook(hold: endless, now: now))
        XCTAssertEqual(reason(endless, KeepAwakeSettings(), KeepAwakeSituation(), after: 1e8), .manual(until: nil))
    }

    func testAClockSetBackDropsAHoldThatLiesAbsurdlyFarAhead() {
        let hold = KeepAwakeHold.starting(.hour, at: now)
        XCTAssertNil(hold.standing(at: now.addingTimeInterval(-3600)), "an hour back")
        XCTAssertNil(hold.standing(at: now.addingTimeInterval(-KeepAwakeHold.clockSlack - 1)))
        let slightly = hold.standing(at: now.addingTimeInterval(-60))
        XCTAssertEqual(slightly?.until, now.addingTimeInterval(-60 + 3600), "a little back: never longer than chosen")
        XCTAssertNil(KeepAwakeHold(duration: .hour, until: nil).standing(at: now), "a timed hold without its end")
        XCTAssertNil(KeepAwakeHold(duration: .hour, until: .distantFuture).standing(at: now))
        XCTAssertNil(KeepAwakeHold(duration: .untilOff, until: now).standing(at: now)?.until)
    }

    func testSettingsAreLenientAndKeptAsAnOption() throws {
        let text = #"{"whileOnPower": true, "whileApps": ["a.b", 3, "", "A.B", "c.d"], "keepDisplayOn": "yes", "future": 1}"#
        let settings = try JSONDecoder().decode(KeepAwakeSettings.self, from: Data(text.utf8))
        XCTAssertEqual(settings, KeepAwakeSettings(whileOnPower: true, whileApps: ["a.b", "c.d"]))
        var module = ModuleSettings()
        settings.write(into: &module)
        XCTAssertEqual(KeepAwakeSettings(settings: module), settings)
        KeepAwakeSettings().write(into: &module)
        XCTAssertNil(module.options[KeepAwakeSettings.optionKey], "the defaults are not written")
        module.options[KeepAwakeSettings.optionKey] = "{ not json"
        XCTAssertEqual(KeepAwakeSettings(settings: module), KeepAwakeSettings())
        XCTAssertEqual(ModuleOptions.unreadable(in: module), [KeepAwakeSettings.optionKey], "and it is kept and said (#160)")
    }

    func testTheActionIsReadStrictly() throws {
        for request in KeepAwakeRequest.allCases {
            let data = try JSONEncoder().encode(Action.keepAwake(request: request))
            XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"keepAwake":{"mode":"\#(request.rawValue)"}}"#)
            XCTAssertEqual(try JSONDecoder().decode(Action.self, from: data), .keepAwake(request: request))
        }
        for bad in [#"{"keepAwake":{}}"#, #"{"keepAwake":{"mode":"forever"}}"#, #"{"keepAwake":{"mode":"off","also":1}}"#,
                    #"{"keepAwake":{"mode":1}}"#, #"{"keepAwake":"off"}"#] {
            XCTAssertThrowsError(try JSONDecoder().decode(Action.self, from: Data(bad.utf8)), bad)
        }
    }

    func testTheActionAsksForNoApprovalAndEveryRequestHasItsOwnFingerprint() {
        var prints = Set<RuleFingerprint>()
        for request in KeepAwakeRequest.allCases {
            let action = Action.keepAwake(request: request)
            XCTAssertFalse(action.needsApproval)
            XCTAssertFalse(action.executesCode)
            XCTAssertFalse(action.isContinuous)
            XCTAssertFalse(action.isKeySequence)
            XCTAssertTrue(action.canBeStored)
            XCTAssertEqual(action.kind, .keepAwake)
            XCTAssertEqual(action.withKeepAwakeRequest(.off), .keepAwake(request: .off))
            prints.insert(Rule(name: "r", trigger: .trackpadTap(fingers: 5), actions: [action]).fingerprint)
        }
        XCTAssertEqual(prints.count, KeepAwakeRequest.allCases.count)
        XCTAssertEqual(ActionKind.keepAwake.makeDefault(), .keepAwake(request: .untilOff))
        XCTAssertNil(ActionCatalog.problem(in: ActionKind.keepAwake.makeDefault()))
    }

    func testTransportsAndRisk() {
        XCTAssertEqual(Command.holdAwake(duration: .untilOff).risk, .modify)
        XCTAssertEqual(Command.releaseAwake.risk, .modify)
        XCTAssertEqual(Command.runActions(actions: [.keepAwake(request: .untilOff)]).risk, .modify)
        XCTAssertEqual(Transport.mcp.decision(for: .holdAwake(duration: .hour)), .confirm)
        XCTAssertEqual(Transport.url.decision(for: .holdAwake(duration: .hour)), .deny)
        for transport in [Transport.cli, .url, .http, .mcp] {
            XCTAssertEqual(transport.decision(for: .getKeepAwake), .deny, "it names the chosen apps")
            XCTAssertEqual(transport.decision(for: .saveKeepAwake(settings: KeepAwakeSettings())), .deny)
        }
        XCTAssertEqual(Command.saveKeepAwake(settings: KeepAwakeSettings(whileApps: ["secret.app"])).summary,
                       "Save the Keep Awake settings", "no app in a summary")
    }
}

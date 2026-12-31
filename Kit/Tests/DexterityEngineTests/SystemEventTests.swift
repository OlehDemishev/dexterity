import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// Rules that start from something that happens on the Mac (ADR-0071), with a fake source: this Mac is not listened to.
final class SystemEventTests: XCTestCase {
    private final class Source: SystemEventSource {
        var onEvent: ((SystemEventKind, String?) -> Void)?
        var watched: [SystemEventKind: Set<String>] = [:]
        var watching: Bool { !watched.isEmpty }
        func watch(_ wanted: [SystemEventKind: Set<String>]) { watched = wanted }
    }

    func testOnlyWhatTheRulesNeedIsWatchedAndTheNameMustMatch() {
        let source = Source()
        let h = EngineHarness(systemEvents: source)
        defer { h.tearDown() }
        h.engine.start()
        let rules = [Rule(name: "Home", trigger: .systemEvent(kind: .wifiJoined, app: "Home"), actions: [.system(command: .missionControl)]),
                     Rule(name: "Evening", trigger: .systemEvent(kind: .time, app: "19:30"), actions: [.system(command: .lockScreen)])]
        for rule in rules { XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok) }
        XCTAssertEqual(source.watched, [.wifiJoined: ["Home"], .time: ["19:30"]])

        source.onEvent?(.wifiJoined, "Cafe")
        source.onEvent?(.wifiLeft, "Home")
        source.onEvent?(.time, "19:31")
        h.drainActions()
        XCTAssertTrue(h.handler.performed.isEmpty)
        source.onEvent?(.wifiJoined, "Home")
        source.onEvent?(.time, "19:30")
        h.drainActions()
        XCTAssertEqual(h.handler.performed, [.system(command: .missionControl), .system(command: .lockScreen)])
    }

    func testTimesAreReadStrictlyAndComeAgain() {
        XCTAssertEqual(ScheduledTime("07:05")?.text, "07:05")
        for wrong in ["", "7:05", "24:00", "12:60", "12:00:00", "ab:cd", "١٢:٠٠"] { XCTAssertNil(ScheduledTime(wrong), wrong) }
        XCTAssertFalse(Trigger.systemEvent(kind: .time, app: "soon").hasUsableKeys)
        XCTAssertFalse(Trigger.systemEvent(kind: .usbConnected).hasUsableKeys)
        XCTAssertTrue(Trigger.systemEvent(kind: .clipboardChanged).hasUsableKeys)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 12 * 3600)
        XCTAssertEqual(ScheduledTime(hour: 13, minute: 0).next(after: noon, calendar: calendar), noon + 3600)
        XCTAssertEqual(ScheduledTime(hour: 12, minute: 0).next(after: noon, calendar: calendar), noon + 86_400)
    }

    func testTheTriggerIsWrittenReadAndNeedsItsApp() throws {
        let opened = Trigger.systemEvent(kind: .appOpened, app: "com.apple.Safari")
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: JSONEncoder().encode(opened)), opened)
        XCTAssertTrue(opened.hasUsableKeys)
        XCTAssertFalse(Trigger.systemEvent(kind: .appQuit).hasUsableKeys)
        XCTAssertTrue(Trigger.systemEvent(kind: .wake).hasUsableKeys)
        XCTAssertNotEqual(Rule(name: "a", trigger: opened, actions: [.showHUD(text: "x")]).fingerprint,
                          Rule(name: "a", trigger: .systemEvent(kind: .appQuit, app: "com.apple.Safari"), actions: [.showHUD(text: "x")]).fingerprint)
    }

    func testARuleForAnAppCannotBeSavedWithoutTheApp() {
        var draft = RuleDraft(trigger: .systemEvent(kind: .appOpened), actions: [DraftAction(action: .system(command: .missionControl))])
        XCTAssertEqual(draft.problems, [.noEventApp])
        draft.trigger = .systemEvent(kind: .appOpened, app: "com.apple.Safari")
        XCTAssertTrue(draft.canSave)
    }

    func testARuleRunsForItsEventOnlyAndTheMacIsListenedToOnlyWhileThereIsOne() {
        let source = Source()
        let h = EngineHarness(systemEvents: source)
        defer { h.tearDown() }
        h.engine.start()
        XCTAssertFalse(source.watching)
        let rule = Rule(name: "Plugged in", trigger: .systemEvent(kind: .powerConnected), actions: [.system(command: .missionControl)])
        let app = Rule(name: "Safari", trigger: .systemEvent(kind: .appOpened, app: "com.apple.Safari"), actions: [.system(command: .lockScreen)])
        for each in [rule, app] { XCTAssertEqual(h.engine.execute(.upsertRule(rule: each), from: .ui), .ok) }
        XCTAssertTrue(source.watching)

        source.onEvent?(.powerDisconnected, nil)
        source.onEvent?(.appOpened, "com.apple.Notes")
        h.drainActions()
        XCTAssertTrue(h.handler.performed.isEmpty)

        source.onEvent?(.powerConnected, nil)
        source.onEvent?(.powerConnected, nil)
        source.onEvent?(.appOpened, "com.apple.Safari")
        h.drainActions()
        XCTAssertEqual(h.handler.performed, [.system(command: .missionControl), .system(command: .lockScreen)],
                       "the second power event came within two seconds")
        for each in [rule, app] { XCTAssertEqual(h.engine.execute(.deleteRule(id: each.id), from: .ui), .ok) }
        XCTAssertFalse(source.watching)
    }
}

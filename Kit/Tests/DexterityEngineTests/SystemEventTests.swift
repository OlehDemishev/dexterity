import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// Rules that start from something that happens on the Mac (ADR-0071), with a fake source: this Mac is not listened to.
final class SystemEventTests: XCTestCase {
    private final class Source: SystemEventSource {
        var onEvent: ((SystemEventKind, String?) -> Void)?
        var watching = false
        func watch(_ on: Bool) { watching = on }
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

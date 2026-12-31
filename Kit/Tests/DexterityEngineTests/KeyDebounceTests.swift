import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// Doubled letters of a worn keyboard (#112): events are made and given to the tap's handler, none is posted.
final class KeyDebounceTests: XCTestCase {
    func testAPressRightAfterTheReleaseIsDroppedWithItsUp() {
        var d = KeyDebounce(window: 0.05)
        XCTAssertTrue(d.passes(0, down: true, isRepeat: false, at: 1.00))
        XCTAssertTrue(d.passes(0, down: false, isRepeat: false, at: 1.08))
        XCTAssertFalse(d.passes(0, down: true, isRepeat: false, at: 1.09))
        XCTAssertFalse(d.passes(0, down: false, isRepeat: false, at: 1.15))
        // The next real press, and another key at once, go on.
        XCTAssertTrue(d.passes(0, down: true, isRepeat: false, at: 1.25))
        XCTAssertTrue(d.passes(0, down: false, isRepeat: false, at: 1.30))
        XCTAssertTrue(d.passes(1, down: true, isRepeat: false, at: 1.31))
    }

    func testAKeyThatIsReallyHeldIsAPressAfterAll() {
        var d = KeyDebounce(window: 0.05)
        _ = d.passes(0, down: false, isRepeat: false, at: 1)
        XCTAssertFalse(d.passes(0, down: true, isRepeat: false, at: 1.01))
        XCTAssertTrue(d.passes(0, down: true, isRepeat: true, at: 1.5))
        XCTAssertTrue(d.passes(0, down: false, isRepeat: false, at: 2), "its up follows the repeats")
    }

    func testMissedEventsAreForgottenAndAnOlderTimeDropsNothing() {
        var d = KeyDebounce(window: 0.05)
        _ = d.passes(0, down: false, isRepeat: false, at: 5)
        XCTAssertTrue(d.passes(0, down: true, isRepeat: false, at: 4))
        _ = d.passes(0, down: false, isRepeat: false, at: 5)
        d.forget()
        XCTAssertTrue(d.passes(0, down: true, isRepeat: false, at: 5.01))
    }

    func testOnlyTheOfferedTimesAreKept() {
        XCTAssertEqual(QuitProtectionSettings(debounce: 0.05).normalized.debounce, 0.05)
        XCTAssertEqual(QuitProtectionSettings(debounce: 3).debounce, 0)
        var module = ModuleSettings(enabled: true)
        QuitProtectionSettings(debounce: 0.03).write(into: &module)
        XCTAssertEqual(QuitProtectionSettings(settings: module).debounce, 0.03)
    }

    func testTheTapDropsTheBounceAndListensForKeyUps() throws {
        let tap = KeyEventTap()
        var time = DispatchTime.now().uptimeNanoseconds - 10_000_000_000
        func send(_ down: Bool, after milliseconds: UInt64) throws -> Bool {
            time += milliseconds * 1_000_000
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down))
            event.timestamp = time
            return tap.handle(type: down ? .keyDown : .keyUp, event: event) != nil
        }
        tap.debounce = KeyDebounce(window: 0.05)
        XCTAssertNotEqual(tap.mask & CGEventMask(1 << CGEventType.keyUp.rawValue), 0)
        XCTAssertTrue(try send(true, after: 0))
        XCTAssertTrue(try send(false, after: 80))
        XCTAssertFalse(try send(true, after: 10))
        XCTAssertFalse(try send(false, after: 40))
        XCTAssertTrue(try send(true, after: 200))
        tap.debounce = nil
        XCTAssertEqual(tap.mask & CGEventMask(1 << CGEventType.keyUp.rawValue), 0)
    }
}

import XCTest
import DexterityCore
@testable import DexterityEngine

/// The path where the wait for the release runs out (#90, third review): the caller gave up on a worker that is slow
/// inside the backend, posted one Command up, and the worker comes back. Whatever it was doing, it ends with Command up.
final class AppSwitcherAbandonTests: XCTestCase {
    private static let fast = Slider.Timing(frameTimeout: 5, maxDuration: 60, watchdogInterval: 0.01, keyDelay: 0.001,
                                            keyStepSpacing: 0.0005)

    private func make(_ fake: FakeSwitcherKeys) -> AppSwitcherKeys {
        let root = makeTempRoot()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        fake.markerURL = root.appendingPathComponent("m.json")
        return AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m.json"), isAccessibilityTrusted: { true },
                               timing: Self.fast)
    }

    private func assertLetGo(_ owner: AppSwitcherKeys, _ fake: FakeSwitcherKeys, _ message: String, line: UInt = #line) {
        XCTAssertTrue(owner.waitUntilIdle(timeout: 5), message, line: line)
        XCTAssertEqual(fake.events.last, .commandUp, "\(message): the last event is Command up: \(fake.events)", line: line)
        XCTAssertFalse(fake.isDown, message, line: line)
        XCTAssertFalse(owner.markerExists, "\(message): the marker is gone", line: line)
        XCTAssertFalse(owner.isHolding, message, line: line)
    }

    /// The catch-up is under way once a Tab is out. A fixed sleep was not enough on a loaded machine (#203): with no Tab
    /// posted yet there is rightly no Escape.
    private func waitForATab(_ fake: FakeSwitcherKeys, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(10)
        while !fake.events.contains(.tab), Date() < deadline { Thread.sleep(forTimeInterval: 0.002) }
        XCTAssertTrue(fake.events.contains(.tab), "the catch-up began", line: line)
    }

    // MARK: - 1: an abandoned worker still posts Command up

    func testAWorkerThatIsSlowInCommandDownStillLetsGoOfIt() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        let stuck = fake.block(.commandDown)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        XCTAssertFalse(owner.cancelAndSettle(timeout: 0.1))
        XCTAssertEqual(fake.events, [.commandUp], "the caller's one Command up")
        stuck.release.signal()
        assertLetGo(owner, fake, "down")
        XCTAssertEqual(fake.events, [.commandUp, .commandDown, .commandUp], "nothing but Command up after the down that came late")
    }

    func testAWorkerThatIsSlowInATabStillLetsGoOfCommandAndPostsNoEscape() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        let stuck = fake.block(.tab)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        XCTAssertFalse(owner.cancelAndSettle(timeout: 0.1))
        stuck.release.signal()
        assertLetGo(owner, fake, "tab")
        XCTAssertEqual(fake.events, [.commandDown, .commandUp, .tab, .commandUp], "no Tab, no Escape of its own after the give-up")
    }

    func testAWorkerThatIsSlowInEscapeStillLetsGoOfCommand() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        let stuck = fake.block(.escape)
        owner.finish(token: 1, pick: false)
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        XCTAssertFalse(owner.cancelAndSettle(timeout: 0.1))
        stuck.release.signal()
        assertLetGo(owner, fake, "escape")
        XCTAssertEqual(fake.events, [.commandDown, .tab, .shiftTab, .commandUp, .escape, .commandUp])
    }

    func testAWorkerThatIsSlowInCommandUpStillEndsWithCommandUpAndTheMarkerGone() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        let stuck = fake.block(.commandUp)
        owner.finish(token: 1, pick: false)
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        XCTAssertFalse(owner.cancelAndSettle(timeout: 0.1))
        stuck.release.signal()
        assertLetGo(owner, fake, "up")
        XCTAssertEqual(fake.events, [.commandDown, .tab, .shiftTab, .escape, .commandUp, .commandUp])
    }

    func testNothingIsPostedIfNothingIsHeld() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        XCTAssertTrue(owner.cancelAndSettle(timeout: 0.1))
        XCTAssertEqual(fake.events, [])
    }

    // MARK: - 2: a pending pick behind a slow release

    func testAPendingPickBehindASlowReleaseIsDroppedByCancelAndSettle() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        let stuck = fake.block(.escape)
        owner.finish(token: 1, pick: false)
        XCTAssertEqual(stuck.entered.wait(timeout: .now() + 10), .success)
        XCTAssertTrue(owner.begin(token: 2))
        owner.finish(token: 2, pick: true)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { stuck.release.signal() }
        XCTAssertTrue(owner.cancelAndSettle(timeout: 3))
        XCTAssertEqual(fake.events.filter { $0 == .commandDown }.count, 1, "no Command down for the pending pick")
        assertLetGo(owner, fake, "pending")
    }

    // MARK: - 3: the times

    func testTheTimesAreInOrder() {
        XCTAssertLessThan(AppSwitcherKeys.releaseBound, AppSwitcherKeys.holdingBound, "retries stop before the keyboard is given back")
        XCTAssertLessThan(AppSwitcherKeys.holdingBound, Slider.Timing().keyQuitTimeout, "Quit waits longer than keys are swallowed")
        XCTAssertEqual(AppSwitcherKeys.releaseBound, 1.0)
        XCTAssertEqual(AppSwitcherKeys.holdingBound, 1.5)
        XCTAssertEqual(Slider.Timing().keyQuitTimeout, 1.75)
    }

    func testOneAttemptOfCommandUpIsAlwaysMadeHoweverLate() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        fake.behavior = { event in (event == .escape ? AppSwitcherKeys.releaseBound + 0.2 : 0, false) }
        owner.finish(token: 1, pick: false)   // the Escape takes longer than the bound counted from the end
        assertLetGo(owner, fake, "late")
    }

    // MARK: - 4: Secure Input and close during a catch-up

    func testSecureInputDuringACatchUpTurnsAPickIntoACancel() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        let stopped = Atomic<Bool>(false)
        owner.onStopped = { _ in stopped.set(true) }
        fake.behavior = { event in (event == .tab || event == .shiftTab ? 0.05 : 0, false) }
        XCTAssertTrue(owner.begin(token: 1))
        owner.frame(token: 1, position: 8)
        waitForATab(fake)
        owner.finish(token: 1, pick: true)
        fake.secureInput = true
        assertLetGo(owner, fake, "secure")
        XCTAssertEqual(fake.events.suffix(2), [.escape, .commandUp], "a cancel, not a pick")
        XCTAssertLessThan(fake.events.filter { $0 == .tab }.count, 9, "the catch-up stopped")
        XCTAssertFalse(stopped.value, "the slide had ended by itself: not stopped by us")
    }

    func testCloseDuringACatchUpTurnsAPickIntoACancel() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        let stopped = Atomic<Bool>(false)
        owner.onStopped = { _ in stopped.set(true) }
        fake.behavior = { event in (event == .tab || event == .shiftTab ? 0.05 : 0, false) }
        XCTAssertTrue(owner.begin(token: 1))
        owner.frame(token: 1, position: 8)
        waitForATab(fake)
        owner.finish(token: 1, pick: true)
        owner.close()
        assertLetGo(owner, fake, "closed")
        XCTAssertEqual(fake.events.suffix(2), [.escape, .commandUp])
        XCTAssertFalse(stopped.value)
    }

    // MARK: - 5: an Escape that fails

    func testAnEscapeThatCannotBePostedIsTriedThreeTimesThenCommandUp() {
        let fake = FakeSwitcherKeys()
        let owner = make(fake)
        let tries = Atomic<[Date]>([])
        fake.behavior = { event in
            if event == .escape { tries.set(tries.value + [Date()]) }
            return (0, event == .escape)
        }
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        owner.finish(token: 1, pick: false)
        assertLetGo(owner, fake, "escape fails")
        XCTAssertEqual(tries.value.count, 3)
        if tries.value.count == 3 { XCTAssertGreaterThanOrEqual(tries.value[2].timeIntervalSince(tries.value[0]), 0.039, "20 ms apart") }
        XCTAssertEqual(fake.events, [.commandDown, .tab, .shiftTab, .commandUp])
    }

    // MARK: - The clock of the release (fourth review)

    /// A lift while the worker is still slow in its checks must not use up the time keys are swallowed: the clock starts
    /// when Command may be down.
    func testALiftBeforeCommandGoesDownDoesNotStartTheClockOfTheSwallowedKeys() {
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let asked = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        let owner = AppSwitcherKeys(backend: fake, markerURL: root.appendingPathComponent("m.json"), isAccessibilityTrusted: {
            asked.signal()
            goOn.wait()
            return true
        }, timing: Self.fast)
        let tab = fake.block(.tab)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertEqual(asked.wait(timeout: .now() + 10), .success)
        owner.frame(token: 1, position: 1)
        owner.finish(token: 1, pick: true)
        XCTAssertFalse(owner.isHolding)
        Thread.sleep(forTimeInterval: AppSwitcherKeys.holdingBound + 0.1)
        goOn.signal()
        XCTAssertEqual(tab.entered.wait(timeout: .now() + 10), .success)
        XCTAssertTrue(fake.isDown)
        XCTAssertTrue(owner.isHolding, "Command is down, so a typed key is swallowed")
        tab.release.signal()
        assertLetGo(owner, fake, "a late pick")
        XCTAssertEqual(fake.events, [.commandDown, .tab, .commandUp])
    }

    func testAMarkerFolderThatWasDeletedIsMadeAgain() {
        let fake = FakeSwitcherKeys()
        let root = makeTempRoot()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("state", isDirectory: true).appendingPathComponent("m.json")
        fake.markerURL = marker
        let owner = AppSwitcherKeys(backend: fake, markerURL: marker, isAccessibilityTrusted: { true }, timing: Self.fast)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        XCTAssertEqual(fake.log.first?.markerExisted, true)
        owner.finish(token: 1, pick: false)
        assertLetGo(owner, fake, "deleted folder")
    }
}

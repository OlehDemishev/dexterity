import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// A trackpad that only counts the taps it was asked for. Never a real actuator.
final class FakeHaptics: HapticPlaying, @unchecked Sendable {
    private let lock = NSLock()
    private var taps = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return taps }
    func play() { lock.lock(); taps += 1; lock.unlock() }
}

/// Haptic feedback (#62, ADR-0047): a tap for a trackpad rule that really ran, never for a click, a key or a rule that did
/// not run; with "rules and steps" also for a step of window switching and a level at its end.
final class HapticEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let haptics = FakeHaptics()
    private let levels = FakeLevels()
    private let list = FakeWindowList()
    private let clock = SliderClock()

    private let tap = Trigger.trackpadTap(fingers: 3)
    private let click = Trigger.trackpadClick(fingers: 3)
    private let key = Trigger.keyboardShortcut(combo: KeyCombo(key: "f", modifiers: [.cmd]))
    private let volume = Trigger.trackpadSlide(fingers: 3, axis: .vertical)
    private let windows = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)

    override func setUp() {
        super.setUp()
        list.defaultEntries = FakeWindowList.windows(5)
        let clock = self.clock
        h = EngineHarness(levels: levels, pointer: FakePointer(), windowList: list,
                          sliderTiming: Slider.Timing(watchdogInterval: 3600), monotonicNow: { clock.now }, haptics: haptics)
        engine.start()
        engine.frontApp.bundleID.set("test.front")
        let rules = [
            Rule(name: "Tap", trigger: tap, actions: [.hideFrontApp]),
            Rule(name: "Click", trigger: click, actions: [.hideFrontApp]),
            Rule(name: "Key", trigger: key, actions: [.hideFrontApp]),
            Rule(name: "Volume", trigger: volume, actions: [.adjustLevel(level: .volume)]),
            Rule(name: "Windows", trigger: windows, actions: [.switchWindows(style: .windows, pick: .lift)])
        ]
        for rule in rules { XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok) }
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func mode(_ value: HapticFeedbackMode) {
        var gestures = engine.settings.gestures
        gestures.haptics = value
        XCTAssertEqual(engine.execute(.updateGestureSettings(settings: gestures), from: .ui), .ok)
    }

    private func settle() {
        engine.slider.listQueue.sync(flags: .barrier) {}
        engine.slider.waitForPointer()
        engine.slider.waitForLevels()
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    func testOffPlaysNothing() {
        XCTAssertEqual(engine.settings.gestures.haptics, .off)
        XCTAssertTrue(context.fire(tap))
        XCTAssertEqual(haptics.count, 0)
    }

    func testARuleThatRanPlaysOnce() {
        mode(.rules)
        XCTAssertTrue(context.fire(tap))
        XCTAssertEqual(haptics.count, 1)
    }

    func testNothingForARuleThatDidNotRun() {
        mode(.rules)
        XCTAssertFalse(context.fire(.trackpadTap(fingers: 4)), "no rule")
        XCTAssertEqual(haptics.count, 0)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertFalse(context.fire(tap), "paused")
        XCTAssertEqual(haptics.count, 0)
    }

    func testNothingForAClickOrAKey() {
        mode(.rulesAndSteps)
        XCTAssertTrue(context.fire(click))
        XCTAssertTrue(context.fire(key))
        XCTAssertEqual(haptics.count, 0, "the click has its own feel, the key is no touch")
    }

    func testTheModeFollowsTheSettingsAtOnce() {
        mode(.rules)
        _ = context.fire(tap)
        mode(.off)
        _ = context.fire(tap)
        XCTAssertEqual(haptics.count, 1)
    }

    func testASlideThatBeginsIsARuleThatRan() {
        mode(.rules)
        XCTAssertTrue(context.beginContinuous(volume, device: 1))
        settle()
        XCTAssertEqual(haptics.count, 1)
        context.continuousEnded(device: 1)
        settle()
        XCTAssertEqual(haptics.count, 1, "rules only: a level's end is a step")
    }

    func testAStepOfWindowSwitchingOnlyWithRulesAndSteps() {
        mode(.rules)
        XCTAssertTrue(context.beginContinuous(windows, device: 1))
        settle()
        context.continuousChanged(device: 1, progress: 0.125)
        settle()
        XCTAssertEqual(haptics.count, 1, "the start only")
        context.continuousEnded(device: 1)
        settle()

        mode(.rulesAndSteps)
        XCTAssertTrue(context.beginContinuous(windows, device: 1))
        settle()
        XCTAssertEqual(haptics.count, 2, "the start")
        context.continuousChanged(device: 1, progress: 0.125)
        settle()
        XCTAssertEqual(haptics.count, 3, "another window")
        context.continuousChanged(device: 1, progress: 0.126)
        settle()
        XCTAssertEqual(haptics.count, 3, "no step, no tap")
        context.continuousEnded(device: 1)
        settle()
    }

    func testALevelReachingItsEndTapsOnceNotWhileItStaysThere() {
        mode(.rulesAndSteps)
        levels.set(.volume, 0.8)
        XCTAssertTrue(context.beginContinuous(volume, device: 1))
        settle()
        XCTAssertEqual(haptics.count, 1)
        context.continuousChanged(device: 1, progress: 0.1)
        settle()
        XCTAssertEqual(haptics.count, 1, "0.9: not the end")
        context.continuousChanged(device: 1, progress: 0.3)
        settle()
        XCTAssertEqual(haptics.count, 2, "the top")
        context.continuousChanged(device: 1, progress: 0.4)
        settle()
        XCTAssertEqual(haptics.count, 2, "still there")
        context.continuousChanged(device: 1, progress: -0.4)
        settle()
        XCTAssertEqual(haptics.count, 2, "leaving the end is no tap")
        context.continuousChanged(device: 1, progress: -2)
        settle()
        XCTAssertEqual(haptics.count, 3, "the bottom")
        context.continuousEnded(device: 1)
        settle()
    }

    func testTheLiveHapticsTapsAtMostEveryFiftyMilliseconds() {
        let now = Atomic(10.0)
        let played = Atomic(0)
        let live = TrackpadHaptics(now: { now.value }, perform: { played.set(played.value + 1) })
        live.play()
        live.play()
        now.set(10.049)
        live.play()
        now.set(10.06)
        live.play()
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
        XCTAssertEqual(played.value, 2)
    }

    /// The time is read inside the lock: calls from several threads see it in the order they pass the limit, so the
    /// taps are exactly a limit apart however the threads interleave.
    func testTwoThreadsCannotBothPassTheLimit() {
        let ticks = Atomic(0)
        let tickLock = NSLock()
        let now: () -> Double = {
            tickLock.lock()
            defer { tickLock.unlock() }
            ticks.set(ticks.value + 1)
            return Double(ticks.value) * 0.01
        }
        let played = Atomic(0)
        let live = TrackpadHaptics(now: now, perform: { played.set(played.value + 1) })
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0..<50 { live.play() }
        }
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
        // The same 400 times in order, on one thread: what the limit lets through.
        let sequentialTicks = Atomic(0)
        let expected = Atomic(0)
        let reference = TrackpadHaptics(now: { sequentialTicks.set(sequentialTicks.value + 1); return Double(sequentialTicks.value) * 0.01 },
                                        perform: { expected.set(expected.value + 1) })
        for _ in 0..<400 { reference.play() }
        let again = expectation(description: "main drained again")
        DispatchQueue.main.async { again.fulfill() }
        wait(for: [again], timeout: 10)
        XCTAssertGreaterThan(expected.value, 60)
        XCTAssertEqual(played.value, expected.value)
    }
}

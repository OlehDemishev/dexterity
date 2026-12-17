import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// A Mac for `SystemBrightness`: displays, DisplayServices, a running app that answers the brightness keys,
/// Accessibility and key presses, all in memory. No real display, key or brightness is touched.
final class FakeBrightnessMac {
    private let lock = NSLock()
    private var _displays: [DisplayFacts] = [DisplayFacts(id: 3, isBuiltIn: false, isAsleep: false, canChangeBrightness: false)]
    private var _app: BrightnessKeyApp? = BrightnessKeyApp(name: "BetterDisplay", processID: 501)
    private var _trusted = true
    private var _pressed: [BrightnessKey] = []
    private var _brightness: [UInt32: Double] = [:]
    private var _sets: [(UInt32, Double)] = []
    /// Runs before each press, on the levels queue: lets a test end the slide between presses.
    var beforePress: (() -> Void)?
    var pressFails = false

    var displays: [DisplayFacts] {
        get { lock.lock(); defer { lock.unlock() }; return _displays }
        set { lock.lock(); _displays = newValue; lock.unlock() }
    }
    var app: BrightnessKeyApp? {
        get { lock.lock(); defer { lock.unlock() }; return _app }
        set { lock.lock(); _app = newValue; lock.unlock() }
    }
    var trusted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _trusted }
        set { lock.lock(); _trusted = newValue; lock.unlock() }
    }
    var pressed: [BrightnessKey] { lock.lock(); defer { lock.unlock() }; return _pressed }
    var sets: Int { lock.lock(); defer { lock.unlock() }; return _sets.count }
    func setBrightness(_ display: UInt32, _ value: Double) { lock.lock(); _brightness[display] = value; lock.unlock() }

    /// Net presses: up minus down.
    var net: Int { pressed.reduce(0) { $0 + ($1 == .up ? 1 : -1) } }

    var system: SystemBrightness.System {
        SystemBrightness.System(
            displays: { self.displays },
            getBrightness: { id in self.lock.lock(); defer { self.lock.unlock() }; return self._brightness[id] },
            setBrightness: { id, value in
                self.lock.lock(); defer { self.lock.unlock() }
                self._sets.append((id, value))
                self._brightness[id] = value
                return true
            },
            keyApp: { self.app },
            mayPressKeys: { self.trusted },
            pressKey: { key in
                self.beforePress?()
                if self.pressFails { return false }
                self.lock.lock(); self._pressed.append(key); self.lock.unlock()
                return true
            }
        )
    }
}

/// Brightness through `SystemBrightness` on a fake Mac; no volume.
final class FakeBrightnessLevels: SystemLevelAccess {
    let brightness: SystemBrightness
    init(_ mac: FakeBrightnessMac) { brightness = SystemBrightness(system: mac.system) }

    func read(_ level: SystemLevel) -> LevelReading {
        level == .brightness ? brightness.read() : .unavailable(.noOutput)
    }
    func target(of level: SystemLevel) -> UInt32? { level == .brightness ? brightness.target() : nil }
    func write(_ level: SystemLevel, value: Double, target: UInt32, unmute: Bool) -> Bool {
        level == .brightness && brightness.write(value, target: target)
    }
    func press(_ level: SystemLevel, presses: Int, target: UInt32, stillSliding: () -> Bool) -> Bool {
        level == .brightness && brightness.press(presses, target: target, stillSliding: stillSliding)
    }
}

/// The keys as a real keyboard sends them. Events are made, never posted.
final class KeyOwnFlagsTests: XCTestCase {
    func testFunctionKeysAndArrowsCarryTheirOwnFlags() {
        for key in [BrightnessKey.down, .up] {
            XCTAssertEqual(KeySender.ownFlags(of: key.keyCode), .maskSecondaryFn, "BetterDisplay's hot key needs Fn")
        }
        XCTAssertEqual(KeySender.ownFlags(of: 96), .maskSecondaryFn, "F5")
        XCTAssertEqual(KeySender.ownFlags(of: 123), [.maskSecondaryFn, .maskNumericPad], "left arrow")
        XCTAssertEqual(KeySender.ownFlags(of: 0), [], "A")
        XCTAssertEqual(KeySender.ownFlags(of: 36), [], "Return")
    }
}

/// `SystemBrightness` alone: the three ways and the keys.
final class SystemBrightnessTests: XCTestCase {
    private let mac = FakeBrightnessMac()
    private lazy var brightness = SystemBrightness(system: mac.system)

    func testTheBuiltInDisplayThroughMacOS() {
        mac.displays = [DisplayFacts(id: 1, isBuiltIn: true, isAsleep: false, canChangeBrightness: true),
                        DisplayFacts(id: 3, isBuiltIn: false, isAsleep: false, canChangeBrightness: false)]
        mac.setBrightness(1, 0.4)
        XCTAssertEqual(brightness.read(), .available(value: 0.4, muted: false, target: 1))
        XCTAssertTrue(brightness.write(0.6, target: 1))
        XCTAssertEqual(brightness.read(), .available(value: 0.6, muted: false, target: 1))
        XCTAssertFalse(brightness.press(3, target: 1, stillSliding: { true }), "no keys for a display macOS can change")
        XCTAssertTrue(mac.pressed.isEmpty)
    }

    func testAnExternalDisplayMacOSCanChange() {
        mac.displays = [DisplayFacts(id: 7, isBuiltIn: false, isAsleep: false, canChangeBrightness: true)]
        mac.setBrightness(7, 0.8)
        XCTAssertEqual(brightness.read(), .available(value: 0.8, muted: false, target: 7))
    }

    func testDisplayServicesFailingToReadIsUnavailable() {
        mac.displays = [DisplayFacts(id: 1, isBuiltIn: true, isAsleep: false, canChangeBrightness: true)]
        XCTAssertEqual(brightness.read(), .unavailable(.noAdjustableDisplay))
    }

    func testTheKeysWhereMacOSHasNoBrightness() {
        let target = BrightnessWay.keys(mac.app!).target!
        XCTAssertEqual(brightness.read(), .pressesKeys(app: "BetterDisplay", target: target))
        XCTAssertEqual(brightness.target(), target)
        XCTAssertFalse(brightness.write(0.5, target: target), "nothing to set: no value")
        XCTAssertTrue(brightness.press(3, target: target, stillSliding: { true }))
        XCTAssertTrue(brightness.press(-2, target: target, stillSliding: { true }))
        XCTAssertEqual(mac.pressed, [.up, .up, .up, .down, .down])
        XCTAssertEqual(mac.sets, 0)
    }

    func testNoAppIsLookedForWhileMacOSCanChangeTheDisplay() {
        var system = mac.system
        var lookups = 0
        system.keyApp = { lookups += 1; return nil }
        mac.displays = [DisplayFacts(id: 1, isBuiltIn: true, isAsleep: false, canChangeBrightness: true)]
        mac.setBrightness(1, 0.4)
        let brightness = SystemBrightness(system: system)
        _ = brightness.read()
        _ = brightness.target()
        XCTAssertTrue(brightness.write(0.6, target: 1))
        XCTAssertEqual(lookups, 0)
    }

    func testNoAppNoKeys() {
        mac.app = nil
        XCTAssertEqual(brightness.read(), .unavailable(.noAdjustableDisplay))
        XCTAssertNil(brightness.target())
    }

    func testWithoutAccessibilityTheKeysAreUnavailableAndNeverPressed() {
        mac.trusted = false
        XCTAssertEqual(brightness.read(), .unavailable(.needsAccessibilityForKeys))
        XCTAssertFalse(brightness.press(2, target: brightness.target()!, stillSliding: { true }))
        XCTAssertTrue(mac.pressed.isEmpty)
    }

    func testAStaleTargetPressesNothing() {
        let old = brightness.target()!
        mac.app = BrightnessKeyApp(name: "BetterDisplay", processID: 777)
        XCTAssertFalse(brightness.press(2, target: old, stillSliding: { true }))
        XCTAssertTrue(mac.pressed.isEmpty)
    }

    func testStopsWhenTheSlideEnds() {
        var left = 2
        XCTAssertTrue(brightness.press(5, target: brightness.target()!, stillSliding: { left -= 1; return left >= 0 }))
        XCTAssertEqual(mac.pressed.count, 2)
    }

    func testAFailingPressIsReported() {
        mac.pressFails = true
        XCTAssertFalse(brightness.press(1, target: brightness.target()!, stillSliding: { true }))
    }
}

/// Edge slides that press the brightness keys, through the engine (ADR-0038).
final class BrightnessKeysEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let mac = FakeBrightnessMac()
    private let pointer = FakePointer()
    private let leftEdge = Trigger.trackpadEdgeSlide(edge: .left)
    private var shown: [LevelIndicator] = []
    private let step = 1.0 / Double(KeyStepper.pressesPerRange)

    override func setUp() {
        super.setUp()
        h = EngineHarness(levels: FakeBrightnessLevels(mac), pointer: pointer)
        engine.start()
        engine.frontApp.bundleID.set("test.front")
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "Brightness", trigger: leftEdge,
                                                             actions: [.adjustLevel(level: .brightness)])), from: .ui), .ok)
        engine.onLevelIndicator = { [weak self] in self?.shown.append($0) }
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func settle() {
        engine.slider.waitForLevels()
        engine.slider.waitForPointer()
        engine.slider.waitForLevels()
    }

    private func drainMain() {
        let main = expectation(description: "main drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    private func slide(to progress: Double) {
        context.continuousChanged(device: 1, progress: progress)
        settle()
    }

    func testTheSlidePressesTheKeysAndShowsNothingOfItsOwn() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        XCTAssertTrue(pointer.isHeld, "the pointer is held as for any slide")
        slide(to: step * 0.5)
        XCTAssertTrue(mac.pressed.isEmpty, "half a step presses nothing")
        slide(to: step * 3.5)
        XCTAssertEqual(mac.pressed, [.up, .up, .up])
        slide(to: step * 2.9)
        XCTAssertEqual(mac.net, 3, "back less than a whole step from the last press")
        slide(to: -step * 1)
        XCTAssertEqual(mac.net, -1)
        context.continuousEnded(device: 1)
        settle()
        drainMain()
        XCTAssertFalse(pointer.isHeld)
        XCTAssertTrue(shown.isEmpty, "BetterDisplay shows the level; no made-up percentage of ours")
    }

    func testFramesThatPileUpBehindAPressLoseNoStepAndDoubleNone() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        let gate = DispatchSemaphore(value: 0)
        engine.slider.levelsQueue.async { gate.wait() }
        var position = 0.0
        for i in 0..<300 {
            position += (i % 7 == 0 ? -0.004 : 0.003)
            context.continuousChanged(device: 1, progress: position)
        }
        gate.signal()
        settle()
        var stepper = KeyStepper()
        var expected = 0
        position = 0
        for i in 0..<300 {
            position += (i % 7 == 0 ? -0.004 : 0.003)
            expected += stepper.move(to: position)
        }
        XCTAssertEqual(mac.net, expected)
        XCTAssertGreaterThan(expected, 5)
        context.continuousEnded(device: 1)
        settle()
    }

    /// Over the border of a step and back to the very same place before the levels queue got to it: no net
    /// travel, but a press the stepper has counted.
    func testAPressIsMadeWhenTheFingerIsBackWhereItWas() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        slide(to: step * 0.75)
        XCTAssertEqual(mac.net, 0)
        let gate = DispatchSemaphore(value: 0)
        engine.slider.levelsQueue.async { gate.wait() }
        context.continuousChanged(device: 1, progress: step * 1.25)
        context.continuousChanged(device: 1, progress: step * 0.75)
        gate.signal()
        settle()
        XCTAssertEqual(mac.net, 1)
        slide(to: step * 2)
        XCTAssertEqual(mac.net, 2, "and the steps after it are where they should be")
        context.continuousEnded(device: 1)
        settle()
    }

    func testNoKeyAfterTheSlideEnded() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        let gate = DispatchSemaphore(value: 0)
        engine.slider.levelsQueue.async { gate.wait() }
        context.continuousChanged(device: 1, progress: step * 4)
        context.continuousEnded(device: 1)
        gate.signal()
        settle()
        XCTAssertTrue(mac.pressed.isEmpty, "the frames came before the lift, but the keys would come after it")
        slide(to: step * 8)
        XCTAssertTrue(mac.pressed.isEmpty)
    }

    func testALiftBetweenPressesStopsThem() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        var count = 0
        mac.beforePress = { [weak self] in
            count += 1
            if count == 2 { self?.engine.slider.endAll() }
        }
        slide(to: step * 6)
        // The slide ends just before the second press is posted: that one was under way; no third.
        XCTAssertEqual(mac.pressed.count, 2, "the press under way when the slide ended is the last")
    }

    func testNoKeyAfterPause() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        slide(to: step * 5)
        XCTAssertTrue(mac.pressed.isEmpty)
        XCTAssertFalse(context.beginContinuous(leftEdge, device: 1))
        settle()
        XCTAssertTrue(mac.pressed.isEmpty)
    }

    func testNoKeyAfterQuit() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        let gate = DispatchSemaphore(value: 0)
        engine.slider.levelsQueue.async { gate.wait() }
        let context = self.context
        context.continuousChanged(device: 1, progress: step * 4)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { gate.signal() }
        engine.stop()
        let pressedWhenStopped = mac.pressed.count
        XCTAssertEqual(pressedWhenStopped, 0)
        context.continuousChanged(device: 1, progress: step * 8)
        XCTAssertFalse(context.beginContinuous(leftEdge, device: 1))
        engine.slider.waitForLevels()
        XCTAssertEqual(mac.pressed.count, pressedWhenStopped)
    }

    func testTheAppQuittingMidSlideStopsTheKeysAndSaysSo() {
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        slide(to: step * 2)
        XCTAssertEqual(mac.net, 2)
        mac.app = nil
        slide(to: step * 6)
        drainMain()
        XCTAssertEqual(mac.net, 2, "no keys once the app is gone")
        XCTAssertEqual(shown.last?.unavailable, .noAdjustableDisplay)
        context.continuousEnded(device: 1)
        settle()
    }

    func testTheAppStartingMidSlideIsFollowedFromThere() {
        mac.app = nil
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        slide(to: step * 3)
        XCTAssertTrue(mac.pressed.isEmpty)
        mac.app = BrightnessKeyApp(name: "BetterDisplay", processID: 900)
        slide(to: step * 4)
        XCTAssertTrue(mac.pressed.isEmpty, "steps counted before the app came are not pressed")
        slide(to: step * 6)
        XCTAssertEqual(mac.net, 2)
        context.continuousEnded(device: 1)
        settle()
    }

    func testWithoutAccessibilityNothingIsPressedAndTheIndicatorSaysWhy() {
        mac.trusted = false
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        slide(to: step * 5)
        drainMain()
        XCTAssertTrue(mac.pressed.isEmpty)
        XCTAssertEqual(shown.last?.unavailable, .needsAccessibilityForKeys)
        context.continuousEnded(device: 1)
        settle()
        if case .systemLevels(let list) = engine.execute(.listSystemLevels, from: .ui) {
            XCTAssertEqual(list.first { $0.level == .brightness }?.unavailable, .needsAccessibilityForKeys)
        } else {
            XCTFail("listSystemLevels")
        }
    }

    func testSettingsNamesTheAppAndFollowsIt() {
        func brightnessInfo() -> SystemLevelInfo? {
            if case .systemLevels(let list) = engine.execute(.listSystemLevels, from: .ui) {
                return list.first { $0.level == .brightness }
            }
            return nil
        }
        XCTAssertEqual(brightnessInfo(), SystemLevelInfo(level: .brightness, unavailable: nil, pressesKeysFor: "BetterDisplay"))
        mac.app = nil
        XCTAssertEqual(brightnessInfo(), SystemLevelInfo(level: .brightness, unavailable: .noAdjustableDisplay))
        XCTAssertTrue(mac.pressed.isEmpty, "reading presses nothing")
    }

    func testADisplayMacOSCanChangeIsNeverDoneWithKeys() {
        mac.displays = [DisplayFacts(id: 1, isBuiltIn: true, isAsleep: false, canChangeBrightness: true)]
        mac.setBrightness(1, 0.5)
        XCTAssertTrue(context.beginContinuous(leftEdge, device: 1))
        settle()
        slide(to: 0.25)
        drainMain()
        XCTAssertTrue(mac.pressed.isEmpty)
        XCTAssertEqual(shown.last?.value ?? 0, 0.75, accuracy: 1e-9)
        context.continuousEnded(device: 1)
        settle()
    }
}

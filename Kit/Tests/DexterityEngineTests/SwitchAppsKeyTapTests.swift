import XCTest
import AppKit
import DexterityCore
@testable import DexterityEngine

/// A key tap that installs nothing and writes down whether Command was down when it was stopped.
final class RecordingKeyTap: KeyTapping {
    var onKey: ((KeyCombo) -> Bool)?
    var swallowsKey: (() -> Bool)?
    var onKeyEvent: ((KeyEvent) -> KeyDecision)?
    var onDisabled: (() -> Void)?
    var onDelayedKey: (() -> Void)?
    private(set) var isRunning = false
    private(set) var stopCount = 0
    var commandDownAtStop: (() -> Bool)?
    private(set) var commandWasDownAtStop: Bool?
    func start(on runLoop: CFRunLoop) -> Bool {
        isRunning = true
        return true
    }
    func stop() {
        commandWasDownAtStop = commandDownAtStop?()
        stopCount += 1
        isRunning = false
    }
}

/// The key tap, the keyboard module and the keys of the app switcher together (#90): a typed key is stopped in the tap
/// itself, a module that stops lets go of Command first, and the failures of a release are tried again.
final class SwitchAppsKeyTapTests: XCTestCase {
    private static let fast = Slider.Timing(watchdogInterval: 3600, keyDelay: 0.001, keyStepSpacing: 0.0005, keyQuitTimeout: 0.3)

    private func keyEvent(_ code: CGKeyCode, autorepeat: Bool = false, synthetic: Bool = false) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        event.flags = .maskCommand
        if autorepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        if synthetic { event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker) }
        return event
    }

    // MARK: - In the tap

    func testTheTapStopsEveryTypedKeyWhileHeldAutoRepeatsAndOldHeldKeysIncluded() {
        let tap = KeyEventTap()
        var held = true
        var asked = 0
        tap.swallowsKey = { held }
        tap.onKey = { _ in asked += 1; return false }
        XCTAssertTrue(tap.handle(type: .keyDown, event: keyEvent(12)) == nil, "a key typed")
        XCTAssertTrue(tap.handle(type: .keyDown, event: keyEvent(12, autorepeat: true)) == nil, "its auto-repeat")
        XCTAssertTrue(tap.handle(type: .keyDown, event: keyEvent(4, autorepeat: true)) == nil, "an auto-repeat whose first press was before the gesture: no Command-H")
        XCTAssertTrue(tap.handle(type: .keyDown, event: keyEvent(12, synthetic: true)) != nil, "Dexterity's own keys go through")
        XCTAssertEqual(asked, 0, "no rule, recording or pause check ever saw them")
        held = false
        XCTAssertTrue(tap.handle(type: .keyDown, event: keyEvent(12)) != nil, "nothing is held: the key goes on")
        XCTAssertEqual(asked, 1)
    }

    // MARK: - With the engine

    private var h: EngineHarness!
    private var keys = FakeSwitcherKeys()
    private var tap = RecordingKeyTap()
    private let clock = SliderClock()
    private let keysClock = SliderClock()
    private let lifting = Trigger.trackpadSlide(fingers: 5, axis: .horizontal)

    private func start(haptics: HapticPlaying = NoHaptics()) {
        let clock = self.clock
        let module = KeyboardModule(tap: tap, permissionsGranted: { true })
        let list = FakeWindowList()
        list.defaultEntries = FakeWindowList.windows(5)
        h = EngineHarness(keyboardModule: module, windowList: list, sliderTiming: Self.fast,
                          monotonicNow: { clock.now }, haptics: haptics, switcherKeys: keys)
        keys.markerURL = h.store.appSwitcherMarkerURL
        tap.commandDownAtStop = { [keys] in keys.isDown }
        h.engine.start()
        h.engine.frontApp.bundleID.set("test.front")
        for old in h.engine.ruleFile.rules { _ = h.engine.execute(.deleteRule(id: old.id), from: .ui) }
        let rule = Rule(name: "Apps", trigger: lifting, actions: [.switchWindows(style: .apps, pick: .lift)])
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
    }

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private var context: ModuleContext { h.trackpad.context! }

    private func settle() {
        h.engine.slider.waitForPointer()
        h.engine.slider.waitForLevels()
        XCTAssertTrue(h.engine.slider.keys.waitUntilQuiet())
        let main = expectation(description: "main")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 10)
    }

    func testTheKeyboardModulesTapSwallowsWhileHeldAndCancelsTheSlide() {
        start()
        XCTAssertNotNil(tap.swallowsKey, "the module hands the tap its question")
        XCTAssertFalse(tap.swallowsKey?() ?? true, "nothing is held")
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        context.continuousChanged(device: 1, progress: 0.25)
        settle()
        XCTAssertTrue(tap.swallowsKey?() ?? false, "held: swallowed")
        settle()
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
        XCTAssertFalse(h.engine.slider.isSliding)
        XCTAssertFalse(tap.swallowsKey?() ?? true, "released: keys are the app's again")
    }

    func testSwitchingTheKeyboardModuleOffLetsGoOfCommandBeforeTheTapStops() {
        start()
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        context.continuousChanged(device: 1, progress: 0.25)
        settle()
        XCTAssertTrue(keys.isDown)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertEqual(tap.stopCount, 1)
        XCTAssertEqual(tap.commandWasDownAtStop, false, "Command was up when the tap went away")
        XCTAssertEqual(keys.events.suffix(2), [.escape, .commandUp])
        XCTAssertFalse(h.engine.slider.keys.isHolding)
        // And with the tap gone no new switch begins.
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        XCTAssertEqual(keys.events.filter { $0 == .commandDown }.count, 1, "refused: no Command down")
        context.continuousEnded(device: 1)
        settle()
    }

    func testAPendingPickBehindASlowReleaseNeverPressesAfterTheTapIsOff() {
        start()
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        keys.behavior = { event in (event == .escape ? 0.4 : 0, false) }   // a slow release
        context.continuousEnded(device: 1, reason: .lifted)               // slide 1 ends: a cancel, the Escape is slow
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))        // slide 2 waits behind it
        context.continuousChanged(device: 1, progress: 0.25)
        context.continuousEnded(device: 1, reason: .lifted)               // and it is a pick
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertEqual(tap.stopCount, 1)
        XCTAssertEqual(tap.commandWasDownAtStop, false)
        XCTAssertEqual(keys.events.filter { $0 == .commandDown }.count, 1, "no Command down for the pick that waited")
        XCTAssertFalse(keys.isDown)
        // Afterwards nothing begins: the tap is off.
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        context.continuousEnded(device: 1, reason: .lifted)
        settle()
        XCTAssertEqual(keys.events.filter { $0 == .commandDown }.count, 1)
        XCTAssertFalse(h.engine.slider.keys.isHolding)
    }

    func testNothingAboutASwallowedKeyIsShownOrLogged() throws {
        start()
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        context.continuousChanged(device: 1, progress: 0.25)
        settle()
        let before = h.engine.status.lastEvent
        XCTAssertTrue(context.fire(.keyboardShortcut(combo: KeyCombo(key: "q", modifiers: [.cmd])), reportUnmatched: true))
        settle()
        XCTAssertEqual(h.engine.status.lastEvent, before, "a swallowed key is not an event, even when unmatched keys are reported")
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DexterityEngine")
        for file in ["Core/Engine.swift", "Input/KeyEventTap.swift", "Actions/Slider.swift", "Input/AppSwitcherKeys.swift"] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("swallow") || line.contains("Swallow") {
                XCTAssertFalse(line.contains("dexLog(") || line.contains("NSLog("), "\(file): \(line)")
            }
        }
    }

    func testARefusedSlideMovesNoSelectionAndFeelsNoStep() {
        let haptics = FakeHaptics()
        keys.modifierHeld = true
        start(haptics: haptics)
        var gestures = h.engine.settings.gestures
        gestures.haptics = HapticFeedbackMode.rulesAndSteps
        XCTAssertEqual(h.engine.execute(.updateGestureSettings(settings: gestures), from: .ui), .ok)
        XCTAssertTrue(context.beginContinuous(lifting, device: 1))
        settle()
        let start = haptics.count
        context.continuousChanged(device: 1, progress: 0.125)
        context.continuousChanged(device: 1, progress: 0.25)
        settle()
        XCTAssertEqual(haptics.count, start, "refused: no step is felt")
        context.continuousEnded(device: 1, reason: .lifted)
        settle()
        XCTAssertTrue(keys.events.isEmpty)
    }

    // MARK: - Failures and Quit, on the keys alone

    private func makeKeys(_ fake: FakeSwitcherKeys, trusted: @escaping () -> Bool = { true }) -> (AppSwitcherKeys, URL) {
        let root = makeTempRoot()
        let url = root.appendingPathComponent("marker.json")
        let keysClock = self.keysClock
        fake.markerURL = url
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (AppSwitcherKeys(backend: fake, markerURL: url, isAccessibilityTrusted: trusted, timing: Self.fast,
                                now: { keysClock.now }), url)
    }

    func testAFailedCommandUpKeepsTheStateTheMarkerAndIsHoldingAndTheWatchdogTriesAgain() {
        let fake = FakeSwitcherKeys()
        let (owner, _) = makeKeys(fake)
        fake.failing = [.commandUp]
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        owner.finish(token: 1, pick: false)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(fake.isDown, "the up did not go out")
        XCTAssertTrue(owner.isHolding, "typed keys are still stopped")
        XCTAssertTrue(owner.markerExists, "and a crash now is still covered")
        fake.failing = []
        XCTAssertTrue(owner.waitUntilIdle(timeout: 3), "the next try works")
        XCTAssertFalse(fake.isDown)
        XCTAssertFalse(owner.isHolding)
        XCTAssertFalse(owner.markerExists, "removed only after a successful up")
        XCTAssertEqual(fake.events.filter { $0 == .escape }.count, 1, "one Escape for the cancel; the retry does not send another")
    }

    func testWithoutAccessibilityALeftoverIsLeftAloneAndItsMarkerStays() throws {
        let fake = FakeSwitcherKeys()
        fake.commandDownAtStart = true
        let (owner, url) = makeKeys(fake, trusted: { false })
        try Data("{}".utf8).write(to: url)
        owner.clearLeftovers()
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertTrue(fake.events.isEmpty)
        XCTAssertTrue(owner.markerExists, "nothing could be released, so the next start must try")
    }

    func testQuitWaitsForAReleaseThatIsInTheMiddleOfItsEscape() {
        let fake = FakeSwitcherKeys()
        let (owner, _) = makeKeys(fake)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        owner.frame(token: 1, position: 0)
        XCTAssertTrue(owner.waitUntilQuiet())
        let inEscape = fake.block(.escape)
        keysClock.advance(100)
        owner.checkWatchdog()
        XCTAssertEqual(inEscape.entered.wait(timeout: .now() + 10), .success)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { inEscape.release.signal() }
        owner.close()
        XCTAssertTrue(owner.cancelAndSettle(timeout: 2))
        XCTAssertFalse(fake.isDown, "Quit did not return while Command was still down")
        XCTAssertFalse(owner.isHolding)
        XCTAssertFalse(owner.markerExists)
    }

    func testSecureInputIsLookedAtOnEveryTickWhileASlideWaits() {
        let fake = FakeSwitcherKeys()
        let (owner, _) = makeKeys(fake)
        XCTAssertTrue(owner.begin(token: 1))
        XCTAssertTrue(owner.waitUntilQuiet())
        XCTAssertTrue(owner.begin(token: 2))   // waits its turn
        fake.secureInput = true
        owner.checkWatchdog()
        XCTAssertTrue(owner.waitUntilIdle())
        XCTAssertFalse(fake.isDown)
        XCTAssertFalse(owner.isHolding)
        XCTAssertFalse(owner.markerExists)
    }
}

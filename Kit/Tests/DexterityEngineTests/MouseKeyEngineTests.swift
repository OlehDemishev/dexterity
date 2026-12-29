import AppKit
import Carbon.HIToolbox
import XCTest
import DexterityCore
@testable import DexterityEngine

/// A mouse and two screens made of nothing: nothing of this Mac's pointer is read or moved.
final class FakeMouseKeys: MouseKeysBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    private var point = CGPoint(x: 50, y: 50)
    private var lastFlags: KeyFlags = []
    private var down: Set<MouseKeyButton> = []
    private(set) var starts = 0, stops = 0
    var screens: [CGRect] { [CGRect(x: 0, y: 0, width: 1000, height: 800)] }
    var doubleClickTime: TimeInterval { 0.5 }

    private func locked<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }
    var log: [String] { locked { storage } }
    var buttonsDown: Set<MouseKeyButton> { locked { down } }
    var flags: KeyFlags { locked { lastFlags } }
    var position: CGPoint { locked { point } }
    /// The trackpad moved the pointer.
    func put(_ place: CGPoint) { locked { point = place } }

    func start() { starts += 1 }
    func stop() { stops += 1 }
    func pointer() -> CGPoint? { locked { point } }
    func move(to target: CGPoint, dx: Int, dy: Int, dragging: MouseKeyButton?, clickCount: Int, flags: KeyFlags) {
        locked {
            point = target
            storage.append("\(dragging.map { "drag-\($0)" } ?? "move") \(dx),\(dy)")
        }
    }
    func button(_ button: MouseKeyButton, down isDown: Bool, at: CGPoint, clickCount: Int, flags: KeyFlags) {
        locked {
            if isDown { down.insert(button) } else { down.remove(button) }
            lastFlags = flags
            storage.append("\(button) \(isDown ? "down" : "up") \(clickCount)")
        }
    }
    func scroll(x: Int, y: Int, flags: KeyFlags) { locked { storage.append("scroll \(x),\(y)") } }
}

/// The driver alone, on the test's clock.
final class MouseKeyDriverTests: XCTestCase {
    private let backend = FakeMouseKeys()
    private let clock = Atomic<TimeInterval>(100)
    private let held = Atomic(false)

    private func driver(limit: TimeInterval = 30) -> MouseKeyDriver {
        let clock = self.clock, held = self.held
        return MouseKeyDriver(backend: backend, speed: MouseKeySpeed(top: 1000, ramp: 0.1),
                              timing: .init(tick: 3600, limit: limit), now: { clock.value }, pointerIsHeld: { held.value })
    }

    private func advance(_ seconds: TimeInterval) { clock.set(clock.value + seconds) }

    /// `apply` is asynchronous: wait, so that the test reads what was done.
    private func apply(_ driver: MouseKeyDriver, _ changes: [MouseKeyChange]) {
        driver.apply(changes)
        XCTAssertTrue(driver.waitUntilIdle(timeout: 2))
    }

    private func run(_ driver: MouseKeyDriver, _ seconds: TimeInterval) {
        for _ in 0..<Int((seconds / 0.01).rounded()) {
            advance(0.01)
            driver.tick()
        }
    }

    func testAShortPressMovesOnePointAndTheTimerExistsOnlyWhileMoving() {
        let d = driver()
        XCTAssertFalse(d.isTicking)
        apply(d, [.began(.moveRight, flags: [])])
        XCTAssertTrue(d.isTicking)
        apply(d, [.ended(.moveRight, flags: [])])
        XCTAssertFalse(d.isTicking)
        XCTAssertEqual(backend.log, ["move 1,0"])
        apply(d, [.began(.leftClick, flags: [])])
        XCTAssertFalse(d.isTicking, "a button needs no movement timer")
        d.endAll()
        XCTAssertTrue(d.holdsNothing)
    }

    func testMovementWhileAButtonIsHeldIsADrag() {
        let d = driver()
        apply(d, [.began(.leftClick, flags: [.command]), .began(.moveDown, flags: [.command])])
        run(d, 0.5)
        apply(d, [.ended(.moveDown, flags: []), .ended(.leftClick, flags: [])])
        XCTAssertTrue(backend.log.first == "left down 1" && backend.log.last == "left up 1")
        XCTAssertTrue(backend.log.dropFirst().dropLast().allSatisfy { $0.hasPrefix("drag-left 0,") }, "\(backend.log)")
        XCTAssertGreaterThan(backend.position.y, 200)
        XCTAssertEqual(backend.buttonsDown, [])
    }

    func testDoubleClick() {
        let d = driver()
        for _ in 0..<2 {
            apply(d, [.began(.leftClick, flags: []), .ended(.leftClick, flags: [])])
            advance(0.2)
        }
        d.waitUntilIdle(timeout: 1)
        XCTAssertEqual(backend.log, ["left down 1", "left up 1", "left down 2", "left up 2"])
    }

    func testEndAllLetsGoAndIsSafeTwice() {
        let d = driver()
        apply(d, [.began(.leftClick, flags: []), .began(.rightClick, flags: []), .began(.moveUp, flags: [])])
        d.endAll()
        d.endAll()
        apply(d, [.ended(.leftClick, flags: [])])
        XCTAssertTrue(d.holdsNothing)
        XCTAssertFalse(d.isTicking)
        XCTAssertEqual(backend.log.filter { $0.hasSuffix("up 1") }, ["right up 1", "left up 1"])
    }

    func testTheWatchdogLetsGoAfterItsLimitWithNoKeyEvent() {
        let d = driver()
        apply(d, [.began(.leftClick, flags: []), .began(.scrollUp, flags: [])])
        advance(29.9)
        d.checkWatchdog()
        XCTAssertEqual(backend.buttonsDown, [.left])
        advance(0.1)
        d.checkWatchdog()
        XCTAssertEqual(backend.buttonsDown, [])
        XCTAssertTrue(d.holdsNothing)
        XCTAssertFalse(d.isTicking)
    }

    /// The watchdog's own timer, on the real clock with a short limit.
    func testTheWatchdogHasATimerOfItsOwn() {
        let d = MouseKeyDriver(backend: backend, speed: MouseKeySpeed(), timing: .init(tick: 3600, limit: 0.05),
                               now: { ProcessInfo.processInfo.systemUptime })
        apply(d, [.began(.leftClick, flags: [])])
        let limit = Date().addingTimeInterval(3)
        while !(d.holdsNothing && backend.buttonsDown.isEmpty), Date() < limit { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(backend.log, ["left down 1", "left up 1"])
    }

    func testASlideThatHoldsThePointerWins() {
        let d = driver()
        held.set(true)
        apply(d, [.began(.moveRight, flags: []), .began(.leftClick, flags: [])])
        run(d, 0.5)
        apply(d, [.began(.scrollUp, flags: [])])
        XCTAssertEqual(backend.log, ["left down 1", "scroll 0,16"], "no movement; clicks and scrolling go on")
        held.set(false)
        run(d, 0.1)
        XCTAssertTrue(backend.log.contains { $0.hasPrefix("drag-left") })
        d.endAll()
    }

    /// A slide or the trackpad put the pointer a little aside: the next movement goes on from there, never back.
    func testThePointerIsNeverPulledBackToAnOldPlace() {
        let d = driver()
        apply(d, [.began(.moveRight, flags: [])])
        run(d, 0.3)
        held.set(true)
        run(d, 0.02)
        let before = backend.position
        backend.put(CGPoint(x: before.x + 5, y: before.y + 5))
        held.set(false)
        advance(0.01)
        d.tick()
        XCTAssertEqual(backend.position.y, before.y + 5, "after a slide")
        XCTAssertGreaterThan(backend.position.x, before.x + 5)
        // The movement ends while scrolling goes on, the trackpad moves the pointer, the movement begins again.
        apply(d, [.began(.scrollUp, flags: []), .ended(.moveRight, flags: [])])
        let place = backend.position
        backend.put(CGPoint(x: place.x, y: place.y + 5))
        apply(d, [.began(.moveRight, flags: [])])
        XCTAssertEqual(backend.position, CGPoint(x: place.x + 1, y: place.y + 5))
        d.endAll()
    }

    func testTheEventsAreMarkedAndCarryExactlyTheirFlags() throws {
        // Made, never posted.
        let point = CGPoint(x: 3, y: 4)
        let events = [
            SystemMouseKeys.buttonEvent(.middle, down: true, at: point, clickCount: 2, flags: [.command]),
            SystemMouseKeys.moveEvent(to: point, dx: 1, dy: 0, dragging: .right, clickCount: 1, flags: [.command]),
            SystemMouseKeys.scrollEvent(x: 0, y: 16, flags: [.command]),
        ]
        for event in events {
            let event = try XCTUnwrap(event)
            XCTAssertEqual(event.getIntegerValueField(.eventSourceUserData), syntheticEventMarker, "no click rule, no tap of ours takes it")
            XCTAssertEqual(event.flags.rawValue, KeyFlags.command.rawValue)
        }
        XCTAssertEqual(events[0]?.type, .otherMouseDown)
        XCTAssertEqual(events[0]?.getIntegerValueField(.mouseEventClickState), 2)
        XCTAssertEqual(events[1]?.type, .rightMouseDragged)
    }
}

/// Mouse keys through the keyboard module and the engine: every end lets the button go. A fake tap, poster and mouse; no real key,
/// click or movement.
final class MouseKeyEngineTests: XCTestCase {
    private var h: EngineHarness!
    private let tap = ArmedFakeKeyTap()
    private let poster = FakeKeyPoster()
    private let mouse = FakeMouseKeys()
    private let secure = Atomic(false)
    private var module: KeyboardModule!
    private var signs: [String?] = []
    private let space: UInt16 = 49, uKey: UInt16 = 32, iKey: UInt16 = 34

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(limit: TimeInterval = 30) {
        let secure = self.secure
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster, secureInputIsOn: { secure.value },
                                now: KeyTest.now, watchInterval: 0.02, modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags },
                                mouseKeys: mouse, mouseTiming: .init(tick: 0.01, limit: limit))
        poster.keyboard = tap.keyboard
        h = EngineHarness(keyboardModule: module)
        h.engine.onLayerSign = { [unowned self] in signs.append($0.key) }
        h.engine.onCleaningScreen = { _ in true }
        h.engine.start()
        h.engine.frontApp.bundleID.set("test.front")
    }

    private var remaps: [LayerRemap] { [LayerRemap(from: "u", to: "mouse.click"), LayerRemap(from: "i", to: "mouse.up")] }

    private func save(toggles: Bool = false, offAfter: Double = 30, file: StaticString = #filePath, line: UInt = #line) {
        let settings = LayerSettings(layers: [Layer(key: "space", tap: .escape, remaps: remaps, toggles: toggles, offAfter: offAfter)],
                                     holdTime: 0.1)
        XCTAssertEqual(h.engine.execute(.saveLayers(settings: settings), from: .ui), .ok, file: file, line: line)
        h.engine.frontApp.bundleID.set("test.front")
    }

    private func press(_ code: UInt16) -> KeyDecision? { tap.deliver(.down(code, at: KeyTest.now())) }
    private func release(_ code: UInt16) -> KeyDecision? { tap.deliver(.up(code, at: KeyTest.now())) }

    private func settle() {
        h.engine.inputThread.performSync {}
        module.mouseDriver?.waitUntilIdle(timeout: 2)
    }

    private func wait(_ what: String, _ condition: () -> Bool) {
        let limit = Date().addingTimeInterval(3)
        while !condition(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), what)
    }

    /// Space held past the hold time, then U: the left button is down.
    private func holdButton(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(press(space), .swallow, file: file, line: line)
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(press(uKey), .swallow, file: file, line: line)
        settle()
        XCTAssertEqual(mouse.buttonsDown, [.left], file: file, line: line)
    }

    private func assertLetGo(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        settle()
        XCTAssertEqual(mouse.buttonsDown, [], what, file: file, line: line)
        XCTAssertEqual(mouse.log, ["left down 1", "left up 1"], "\(what): let go once", file: file, line: line)
        XCTAssertEqual(poster.codes, [], "\(what): no key was typed", file: file, line: line)
    }

    func testWithoutAMouseKeyThereIsNoDriverAndTheMouseIsNeverTouched() {
        start()
        XCTAssertEqual(h.engine.execute(.saveLayers(settings: LayerSettings(layers: [
            Layer(key: "space", remaps: [LayerRemap(from: "h", to: "left")])])), from: .ui), .ok)
        XCTAssertNil(module.mouseDriver)
        XCTAssertEqual(mouse.starts, 0)
        XCTAssertTrue(tap.isArmed)
    }

    func testTheKeysUpLetsGo() {
        start()
        save()
        holdButton()
        XCTAssertEqual(release(uKey), .swallow)
        assertLetGo("key up")
    }

    func testTheEndOfTheLayerLetsGo() {
        start()
        save()
        holdButton()
        XCTAssertEqual(release(space), .swallow)
        assertLetGo("layer key up")
        XCTAssertEqual(release(uKey), .swallow)
    }

    func testPause() {
        start()
        save()
        holdButton()
        _ = h.engine.execute(.setPaused(paused: true), from: .ui)
        assertLetGo("Pause")
    }

    func testSleep() {
        start()
        save()
        holdButton()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        defer { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil) }
        assertLetGo("sleep")
    }

    func testSecureInput() {
        start()
        save()
        holdButton()
        secure.set(true)
        wait("Secure Input") { mouse.buttonsDown.isEmpty }
        assertLetGo("Secure Input")
    }

    func testADisabledTap() {
        start()
        save()
        holdButton()
        tap.disable()
        assertLetGo("disabled tap")
    }

    func testKeysThatMayNotWait() {
        start()
        save()
        holdButton()
        h.engine.frontApp.bundleID.set(nil)
        wait("unknown app") { mouse.buttonsDown.isEmpty }
        assertLetGo("keys may not wait")
    }

    func testTriggerRecording() {
        start()
        save()
        holdButton()
        XCTAssertEqual(h.engine.execute(.startTriggerRecording, from: .ui), .ok)
        assertLetGo("trigger recording")
    }

    /// The lock needs the real tap (installing nothing): events are made, handed to its callback and never posted.
    func testTheCleaningLock() {
        let real = KeyEventTap(installs: false)
        real.replacementPoster = { _, _ in }
        module = KeyboardModule(tap: real, permissionsGranted: { true }, keyPosting: poster, secureInputIsOn: { false },
                                now: KeyTest.now, mouseKeys: mouse)
        h = EngineHarness(keyboardModule: module)
        h.engine.onCleaningScreen = { _ in true }
        h.engine.start()
        h.engine.frontApp.bundleID.set("test.front")
        save()
        func down(_ code: UInt16) {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!
            event.flags = []
            h.engine.inputThread.performSync { _ = real.handle(type: .keyDown, event: event) }
        }
        down(space)
        Thread.sleep(forTimeInterval: 0.15)
        down(uKey)
        settle()
        XCTAssertEqual(mouse.buttonsDown, [.left])
        XCTAssertEqual(h.engine.execute(.startCleaningLock, from: .ui), .ok)
        assertLetGo("cleaning lock")
        _ = h.engine.execute(.endCleaningLock, from: .ui)
    }

    func testChangedSettings() {
        start()
        save()
        holdButton()
        XCTAssertEqual(h.engine.execute(.saveLayers(settings: LayerSettings()), from: .ui), .ok)
        assertLetGo("changed settings")
        XCTAssertNil(module.mouseDriver)
        XCTAssertEqual(mouse.stops, 1)
    }

    /// A macro is about to play (#114): the button is up before its first click.
    func testAMacroStarting() {
        start()
        save()
        holdButton()
        XCTAssertTrue(module.beginMacro())
        assertLetGo("a macro")
        module.endMacro()
    }

    func testTheModuleStopping() {
        start()
        save()
        holdButton()
        _ = h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui)
        assertLetGo("module stop")
    }

    func testQuit() {
        start()
        save()
        holdButton()
        h.engine.stop()
        assertLetGo("Quit")
    }

    func testTheWatchdog() {
        start(limit: 0.3)
        save()
        holdButton()
        wait("watchdog") { mouse.buttonsDown.isEmpty }
        assertLetGo("watchdog")
        XCTAssertEqual(release(uKey), .swallow)
        assertLetGo("the later up")
    }

    func testMovementEndsWithTheKey() {
        start()
        save()
        XCTAssertEqual(press(space), .swallow)
        Thread.sleep(forTimeInterval: 0.15)
        XCTAssertEqual(press(iKey), .swallow)
        wait("moving") { mouse.position.y < 40 }
        XCTAssertEqual(release(iKey), .swallow)
        settle()
        XCTAssertEqual(module.mouseDriver?.isTicking, false)
        let after = mouse.position
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(mouse.position, after)
    }

    // MARK: - Switched on by a tap

    func testTheSignFollowsASwitchedOnLayer() {
        start()
        save(toggles: true)
        _ = press(space)
        _ = release(space)
        wait("sign on") { signs == ["Space"] }
        XCTAssertEqual(press(uKey), .swallow)
        XCTAssertEqual(release(uKey), .swallow)
        XCTAssertEqual(press(53), .swallow, "Escape leaves")
        XCTAssertEqual(release(53), .swallow)
        wait("sign off") { signs == ["Space", nil] }
        assertLetGo("Escape")
    }

    func testASwitchedOnLayerGoesOffWithEveryEnd() {
        start()
        save(toggles: true)
        _ = press(space)
        _ = release(space)
        XCTAssertEqual(press(uKey), .swallow)
        _ = h.engine.execute(.setPaused(paused: true), from: .ui)
        assertLetGo("Pause")
        wait("sign off") { signs.last == .some(nil) }
        _ = h.engine.execute(.setPaused(paused: false), from: .ui)
        XCTAssertEqual(release(uKey), .pass, "the layer is off")
    }

    func testASwitchedOnLayerGoesOffByItsTimerAndBySecureInput() {
        start()
        save(toggles: true, offAfter: 5)
        _ = press(space)
        _ = release(space)
        wait("sign on") { signs == ["Space"] }
        secure.set(true)
        wait("sign off with no key event") { signs == ["Space", nil] }
    }

    // MARK: - Typing

    func testAClickByAKeyForgetsAnAbbreviationAsARealClickDoes() {
        let t = TypingHarness(mouseKeys: mouse)
        defer { t.tearDown() }
        t.save(Snippet(abbreviation: ";ab", text: "x"))
        XCTAssertEqual(t.h.engine.execute(.saveLayers(settings: LayerSettings(layers: [
            Layer(key: "f12", remaps: remaps, toggles: true)])), from: .ui), .ok)
        t.front("test.front")
        t.keys(";a")
        // The keys by the keyboard's codes, as the layer knows them (the made-up layout's codes are for the typed text).
        let f12 = UInt16(kVK_F12), u = UInt16(kVK_ANSI_U)
        var sign: String?
        t.h.engine.onLayerSign = { sign = $0.key }
        t.press(f12, "")
        let limit = Date().addingTimeInterval(2)
        while sign == nil, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(sign, "F12", "switched on: \(t.h.engine.execute(.getLayers, from: .ui))")
        t.press(u, "u")
        t.press(f12, "")
        t.keys("b")
        t.settle()
        XCTAssertEqual(t.world.text, ";ab")
    }
}

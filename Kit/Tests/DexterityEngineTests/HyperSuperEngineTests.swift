import XCTest
import DexterityCore
@testable import DexterityEngine

/// Hyper and Super on the key engine, with the keyboard module and the engine (#105, ADR-0048): what is armed, what hidutil
/// is asked, what reaches the tap, and every way out that must leave no modifier down. A fake tap, a fake poster, a fake hidutil:
/// no real key is ever posted and the Mac's keyboards are never remapped. Key codes are the engine's (80 is F19, 105 is F13).
final class HyperSuperEngineTests: XCTestCase {
    private let boot = "6478DCB3-0000-4000-8000-000000000001"
    private let keyboardService = FakeHIDUtil.Service(registryID: "300000a01", vendorID: 0x46d, productID: 0xc33c, locationID: 0x100_0000)
    private let capsToF19 = HIDMappingEntry(HIDKeyRemap(fromUsage: 0x39, toUsage: 0x6E))

    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private var poster = FakeKeyPoster()
    private var hidutil = FakeHIDUtil()
    private let secure = Atomic(false)
    private var module: KeyboardModule!
    private var front = "test.front"

    override func setUp() {
        super.setUp()
        hidutil.services = [keyboardService]
    }

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start() {
        let secure = self.secure
        let boot = self.boot
        module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: poster,
                                secureInputIsOn: { secure.value }, now: KeyTest.now, watchInterval: 0.02,
                                modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags })
        poster.keyboard = tap.keyboard
        h = EngineHarness(hidutil: hidutil, bootSession: { boot }, keyboardModule: module)
        hidutil.markerURL = h.store.hidRemapMarkerURL
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
    }

    private func save(_ settings: HyperSuperSettings, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.saveHyperSuper(settings: settings), from: .ui), .ok, file: file, line: line)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5), file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
    }

    private func state() throws -> HyperSuperState {
        guard case .hyperSuper(let state) = h.engine.execute(.getHyperSuper, from: .ui) else {
            XCTFail("no state")
            throw CocoaError(.coderInvalidValue)
        }
        return state
    }

    private var hyperOn: HyperSuperSettings { HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .capsLock)) }
    private func now() -> TimeInterval { KeyTest.now() }
    private let f19: UInt16 = 80

    /// Hyper held with a key typed: the modifiers are down.
    private func holdHyper(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(tap.deliver(.down(f19, at: now())), .swallow, file: file, line: line)
        guard case .passAfter(let events, let flags)? = tap.deliver(.down(4, at: now())) else { return XCTFail("Hyper did not take hold", file: file, line: line) }
        XCTAssertEqual(events.map(\.code), [59, 58, 56, 55], file: file, line: line)
        XCTAssertTrue(flags.contains([.control, .option, .shift, .command]), file: file, line: line)
    }

    private func assertLetGo(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(poster.codes, ["55u", "56u", "58u", "59u"], "\(what): every modifier let go, once, last put down first", file: file, line: line)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes.count, 4, "\(what): nothing later", file: file, line: line)
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"], "\(what): posted only on the input thread", file: file, line: line)
    }

    // MARK: - Switching on

    func testWithHyperOffNothingIsArmedAndNothingIsRemapped() throws {
        start()
        XCTAssertFalse(tap.isArmed, "the tap stays on the key-down-only path")
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertFalse(try state().settings.hyper.enabled)
        XCTAssertEqual(try state().problems, [])
    }

    func testSwitchingHyperOnRemapsCapsLockToF19AndArmsTheTap() throws {
        start()
        save(hyperOn)
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [capsToF19])
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.store.hidRemapMarkerURL.path), "a crash leaves a marker that the next start clears")
        let shown = try state()
        XCTAssertEqual(shown.settings, hyperOn)
        XCTAssertTrue(shown.moduleRunning)
        XCTAssertEqual(HyperSuperSettings(settings: h.store.loadModuleSettings(id: "keyboard")), hyperOn, "saved in the keyboard module's settings")
    }

    func testAnotherKeyNeedsNoRemap() {
        start()
        save(HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13)))
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(hidutil.jsons, [])
    }

    func testSwitchingHyperOffClearsTheRemapAndDisarms() {
        start()
        save(hyperOn)
        save(HyperSuperSettings())
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [], "Dexterity's entry is gone")
        XCTAssertFalse(tap.isArmed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.store.hidRemapMarkerURL.path))
    }

    func testQuitClearsTheRemapToo() {
        start()
        save(hyperOn)
        h.engine.stop()
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [])
        XCTAssertFalse(tap.isArmed)
    }

    func testTheModuleStoppingClearsTheRemap() {
        start()
        save(hyperOn)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [])
    }

    // MARK: - Beside other remaps (#67)

    func testAUserRemapOfCapsLockKeepsHyperOffAndIsNeverReplaced() throws {
        start()
        let theirs = KeyRemap(fromUsage: 0x39, toUsage: 0x29)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [theirs]), from: .ui), .ok)
        save(hyperOn)
        XCTAssertFalse(tap.isArmed, "Hyper stays off")
        XCTAssertEqual(try state().problems, [HyperSuperProblem(role: .hyper, reason: .keyRemapped)], "and the user is told why")
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [HIDMappingEntry(HIDKeyRemap(fromUsage: 0x39, toUsage: 0x29))],
                       "the user's remap is untouched")
        // Removing the remap lets Hyper come on at the next start of the module.
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: []), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(try state().problems, [])
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [capsToF19])
    }

    func testAKeyAnotherAppMapsIsNotTakenOver() {
        let theirs = HIDMappingEntry(src: capsToF19.src, dst: 0x7_0000_0004)
        hidutil.services[0].mapping = [theirs]
        start()
        save(hyperOn)
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [theirs], "the other app's mapping stays")
        let shown = expectation(description: "status names the key")
        DispatchQueue.main.async { shown.fulfill() }  // after the queue's hop to main
        wait(for: [shown], timeout: 5)
        XCTAssertTrue(h.engine.status.keyRemapProblem?.contains("⇪") == true, "and the menu says so")
    }

    /// #151: BetterDisplay turns the brightness and volume keys into F14 to F18 (0x69 to 0x6D), for every keyboard.
    func testCapsLockSharesNoKeyWithBetterDisplay() {
        let consumer: UInt64 = 0xC_0000_0000, keyboard: UInt64 = 0x7_0000_0000
        let theirs = zip([0x70, 0x6F, 0xE2, 0xEA, 0xE9] as [UInt64], [0x69, 0x6A, 0x6B, 0x6C, 0x6D] as [UInt64])
            .map { HIDMappingEntry(src: consumer | $0, dst: keyboard | $1) }
        hidutil.services[0].mapping = theirs
        start()
        save(hyperOn)
        XCTAssertEqual(Set(hidutil.mapping(of: keyboardService.registryID) ?? []), Set(theirs + [capsToF19]))
        XCTAssertFalse(theirs.map(\.dst).contains(capsToF19.dst), "no key of theirs becomes the key Caps Lock becomes")
        XCTAssertEqual(tap.deliver(.down(79, at: now())), .pass, "volume up (F18) is not Hyper")
        XCTAssertEqual(tap.deliver(.up(79, at: now())), .pass)
        save(HyperSuperSettings())
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), theirs, "and only Hyper's entry is cleared")
    }

    func testTheUsersRemapsAndHyperShareOneMapping() {
        start()
        let theirs = KeyRemap(fromUsage: 0xE3, toUsage: 0xE2)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [theirs]), from: .ui), .ok)
        save(hyperOn)
        XCTAssertEqual(Set(hidutil.mapping(of: keyboardService.registryID) ?? []),
                       [HIDMappingEntry(HIDKeyRemap(fromUsage: 0xE3, toUsage: 0xE2)), capsToF19])
        save(HyperSuperSettings())
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [HIDMappingEntry(HIDKeyRemap(fromUsage: 0xE3, toUsage: 0xE2))],
                       "only Hyper's entry is cleared")
    }

    // MARK: - Through the tap

    func testHyperHeldWithAKeyAndLetGo() {
        start()
        save(hyperOn)
        holdHyper()
        let carried = [59, 58, 56, 55].reduce(into: KeyFlags()) { $0.formUnion(KeyFlags.flags(forModifierCode: $1)!) }
        XCTAssertEqual(tap.deliver(.up(4, at: now())), .passAfter([], flags: carried), "the key's up carries them too")
        let up = tap.deliver(.up(f19, at: now()))
        guard case .replace(let events)? = up else { return XCTFail("\(String(describing: up))") }
        XCTAssertEqual(events.map(\.code), [55, 56, 58, 59])
        XCTAssertEqual(poster.codes, [], "inside the tap's callback nothing goes through the poster")
        XCTAssertEqual(h.engine.status.keyboardTapActive, true)
    }

    func testHyperTappedAloneGivesEscape() {
        start()
        save(hyperOn)
        XCTAssertEqual(tap.deliver(.down(f19, at: now())), .swallow)
        guard case .replace(let events)? = tap.deliver(.up(f19, at: now())) else { return XCTFail() }
        XCTAssertEqual(events.map(\.code), [53, 53])
        XCTAssertEqual(events.map(\.isDown), [true, false])
    }

    func testHyperHeldAloneForTheWholeTimeTakesHoldFromTheTimer() {
        start()
        var settings = hyperOn
        settings.hyper.holdTime = 0.1
        save(settings)
        XCTAssertEqual(tap.deliver(.down(f19, at: now())), .swallow)
        let done = expectation(description: "held")
        DispatchQueue.global().async {
            while self.poster.codes.count < 4 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(poster.codes, ["59d", "58d", "56d", "55d"], "posted by the timer, on the input thread")
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"])
        guard case .passAfter(let before, _)? = tap.deliver(.down(4, at: now())) else { return XCTFail() }
        XCTAssertEqual(before, [], "a key typed later only carries them")
        guard case .replace(let ups)? = tap.deliver(.up(f19, at: now())) else { return XCTFail() }
        XCTAssertEqual(ups.map(\.code), [55, 56, 58, 59], "and no Escape after a long hold")
    }

    // MARK: - Super

    func testSuperHoldsItsCombinationAndTapsItsKey() {
        start()
        var settings = HyperSuperSettings()
        settings.super = SuperSettings(enabled: true, key: .f13, modifiers: [.ctrl, .cmd], tap: KeyCombo(key: "space", modifiers: []))
        save(settings)
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(hidutil.jsons, [], "F13 is a key of its own: no remap")
        XCTAssertEqual(tap.deliver(.down(105, at: now())), .swallow)
        guard case .passAfter(let events, let flags)? = tap.deliver(.down(4, at: now())) else { return XCTFail() }
        XCTAssertEqual(events.map(\.code), [59, 55])
        XCTAssertTrue(flags.contains([.control, .command]) && !flags.contains(.option) && !flags.contains(.shift))
        _ = tap.deliver(.up(4, at: now()))
        guard case .replace(let ups)? = tap.deliver(.up(105, at: now())) else { return XCTFail() }
        XCTAssertEqual(ups.map(\.code), [55, 59])
        // Tapped alone: its own key.
        XCTAssertEqual(tap.deliver(.down(105, at: now())), .swallow)
        guard case .replace(let typed)? = tap.deliver(.up(105, at: now())) else { return XCTFail() }
        XCTAssertEqual(typed.map(\.code), [49, 49])
    }

    func testSuperStaysAnOrdinaryKeyInTheListedAppsOnly() {
        start()
        var settings = HyperSuperSettings()
        settings.super = SuperSettings(enabled: true, key: .f13, ordinaryApps: ["test.front"])
        save(settings)
        XCTAssertEqual(tap.deliver(.down(105, at: now())), .pass, "no waiting, no modifiers: the key as typed")
        XCTAssertEqual(tap.deliver(.down(4, at: now())), .pass)
        XCTAssertEqual(tap.deliver(.up(105, at: now())), .pass)
        XCTAssertEqual(tap.deliver(.up(4, at: now())), .pass)
        XCTAssertEqual(module.heldKeyCount, 0)
        // In another app it is Super again.
        h.engine.frontApp.bundleID.set("test.other")
        XCTAssertEqual(tap.deliver(.down(105, at: now())), .swallow)
        _ = tap.deliver(.up(105, at: now()))
    }

    func testAKeyThatIsListedDoesNotCutHyperShort() {
        start()
        var settings = hyperOn
        settings.super = SuperSettings(enabled: true, key: .f13, ordinaryApps: ["test.front"])
        save(settings)
        holdHyper()
        XCTAssertNotNil(tap.deliver(.down(105, at: now())))
        XCTAssertEqual(module.heldKeyCount, 4, "Hyper's modifiers are still down")
        _ = tap.deliver(.up(105, at: now()))
        _ = tap.deliver(.up(f19, at: now()))
        XCTAssertEqual(module.heldKeyCount, 0)
    }

    func testAListedKeyPressedWhileHyperWaitsIsHyperKey() {
        start()
        var settings = hyperOn
        settings.super = SuperSettings(enabled: true, key: .f13, ordinaryApps: ["test.front"])
        save(settings)
        XCTAssertEqual(tap.deliver(.down(f19, at: now())), .swallow, "Hyper waits for the next key")
        // F13 in an app where Super is not used: only F13 is left out of Super; Hyper is not cut short.
        guard case .passAfter(let events, let flags)? = tap.deliver(.down(105, at: now())) else { return XCTFail("Hyper did not take hold") }
        XCTAssertEqual(events.map(\.code), [59, 58, 56, 55], "Hyper's modifiers went down, no F19 reached the app")
        XCTAssertTrue(flags.contains([.control, .option, .shift, .command]), "F13 carries them")
        XCTAssertEqual(module.heldKeyCount, 4)
        _ = tap.deliver(.up(105, at: now()))
        _ = tap.deliver(.up(f19, at: now()))
        XCTAssertEqual(module.heldKeyCount, 0)
    }

    private func modifierChange(_ code: UInt16, down: Bool, others: KeyFlags = []) -> KeyEvent {
        KeyEvent(code: code, kind: .flagsChanged, flags: down ? (KeyFlags.flags(forModifierCode: code) ?? []).union(others) : others, time: now())
    }

    func testModifiersLetGoWhileTheTapWasBlindDoNotPoisonALaterHyper() {
        start()
        save(hyperOn)
        // Ctrl+Cmd+Q: the tap sees the downs; the lock screen hides the ups; no end runs (the engine is idle).
        _ = tap.deliver(modifierChange(59, down: true))
        _ = tap.deliver(modifierChange(55, down: true, others: [.control]))
        tap.keyboard.userEvent(modifierChange(55, down: false))    // the system's state after the blind ups
        tap.keyboard.userEvent(modifierChange(59, down: false))
        holdHyper()
        _ = tap.deliver(.up(4, at: now()))
        _ = tap.deliver(.up(f19, at: now()))
        XCTAssertEqual(tap.keyboard.flags, [], "everything Hyper put down is let go, including Control and Command")
        XCTAssertEqual(module.heldKeyCount, 0)
    }

    func testABlindEndLetsGoOfEverythingEvenAShiftTheUserSeemedToHold() {
        start()
        save(hyperOn)
        holdHyper()
        _ = tap.deliver(modifierChange(56, down: true))
        tap.disable()                                              // the tap was blind: the user's Shift up and Hyper's up are lost
        tap.keyboard.userEvent(modifierChange(56, down: false))
        XCTAssertTrue(poster.codes.contains("56u"), "Hyper's Shift is let go too")
        XCTAssertEqual(tap.keyboard.flags, [], "nothing is left down")
    }

    func testSuperWithTheSameKeyAsHyperIsOffAndSaidSo() throws {
        start()
        var settings = HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13), super: SuperSettings(enabled: true, key: .f13))
        save(settings)
        XCTAssertEqual(try state().problems, [HyperSuperProblem(role: .super, reason: .sameKey)])
        settings.super.key = .f16
        save(settings)
        XCTAssertEqual(try state().problems, [])
    }

    // MARK: - Every way out leaves no modifier down (ADR-0048, rule 6)

    func testTheModuleStoppingLetsGoOfEveryModifier() {
        start()
        save(hyperOn)
        holdHyper()
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        assertLetGo("module off")
        XCTAssertFalse(tap.isArmed)
    }

    func testSwitchingHyperOffLetsGoOfEveryModifier() {
        start()
        save(hyperOn)
        holdHyper()
        save(HyperSuperSettings())
        assertLetGo("Hyper switched off")
    }

    func testChangingHyperSettingsLetsGo() {
        start()
        save(hyperOn)
        holdHyper()
        var changed = hyperOn
        changed.hyper.tap = .nothing
        save(changed)
        assertLetGo("a different armed set")
    }

    func testPauseEnds() {
        start()
        save(hyperOn)
        holdHyper()
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        assertLetGo("pause")
    }

    func testSleepDisplaySleepAndSessionSwitchEnd() {
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            tearDown()
            tap = ArmedFakeKeyTap()
            poster = FakeKeyPoster()
            hidutil = FakeHIDUtil()
            hidutil.services = [keyboardService]
            start()
            save(hyperOn)
            holdHyper()
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            h.engine.inputThread.performSync {}
            assertLetGo(name.rawValue)
        }
    }

    func testSecureInputTurningOnEnds() {
        start()
        save(hyperOn)
        holdHyper()
        secure.set(true)
        let done = expectation(description: "ended")
        DispatchQueue.global().async {
            while self.poster.codes.count < 4 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        assertLetGo("Secure Input")
    }

    func testMacOSDisablingTheTapEnds() {
        start()
        save(hyperOn)
        holdHyper()
        tap.disable()
        assertLetGo("tap disabled")
    }

    /// #127: the up of Hyper's key is lost (a Bluetooth keyboard went away). The next press lets go of the old hold at once,
    /// with no Escape, and Pause or Quit after it leave nothing down.
    func testALostUpHealsAtTheNextPressAndEndsAfterwards() {
        start()
        save(hyperOn)
        holdHyper()
        // No up. The key is pressed again.
        guard case .replace(let events)? = tap.deliver(.down(f19, at: now())) else { return XCTFail("the old hold was not let go") }
        XCTAssertEqual(events.map(\.code), [55, 56, 58, 59], "up before the new press waits, and no Escape")
        XCTAssertTrue(events.allSatisfy { $0.isDown == false })
        // The new press is Hyper as ever, and Pause after it lets go of everything.
        guard case .passAfter(let again, _)? = tap.deliver(.down(4, at: now())) else { return XCTFail("Hyper did not take hold again") }
        XCTAssertEqual(again.map(\.code), [59, 58, 56, 55])
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        h.engine.inputThread.performSync {}
        assertLetGo("pause after a lost up")
    }

    func testQuitEnds() {
        start()
        save(hyperOn)
        holdHyper()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["55u", "56u", "58u", "59u"], "up before stop returns")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes.count, 4)
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [], "and Caps Lock is Caps Lock again")
    }

    func testKeysThatMayNotWaitEndItInOrderWithTheEvent() {
        start()
        save(hyperOn)
        holdHyper()
        // Dexterity's own window comes to the front: nothing may be held for the user there.
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        let decision = tap.deliver(.down(5, at: now()))
        guard case .replace(let events)? = decision else { return XCTFail("\(String(describing: decision))") }
        XCTAssertEqual(events.map(\.code), [55, 56, 58, 59, 5], "the ups come first, then the key as typed")
        XCTAssertEqual(events.last?.flags.intersection([.control, .option, .shift, .command]), [], "without the modifiers that were let go")
        XCTAssertEqual(poster.codes, [], "through the tap, in order with the event")
    }

    func testEndingTwiceLetsGoOnce() {
        start()
        save(hyperOn)
        holdHyper()
        tap.disable()
        tap.disable()
        h.engine.stop()
        XCTAssertEqual(poster.codes.count, 4)
    }

    func testNoKeyIsLeftDownAfterAnUpThatCameAfterAnEnd() {
        start()
        save(hyperOn)
        holdHyper()
        tap.disable()
        XCTAssertEqual(tap.deliver(.up(f19, at: now())), .pass, "the up of Hyper's key after an end: nothing is waiting for it")
    }

    // MARK: - The tap puts the flags on (the system does not know the modifiers)

    private func cgKey(_ code: CGKeyCode, down: Bool = true) -> CGEvent {
        CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
    }

    func testAKeyTypedWhileModifiersAreHeldReachesTheAppAndTheRulesWithThem() throws {
        let tap = KeyEventTap()
        var posted: [[KeyEvent]] = []
        tap.replacementPoster = { _, events in posted.append(events) }
        var seen: [KeyCombo] = []
        tap.onKey = { seen.append($0); return false }
        let carried = [59, 58, 56, 55].reduce(into: KeyFlags()) { $0.formUnion(KeyFlags.flags(forModifierCode: $1)!) }
        let modifierDowns = [KeyEvent(code: 59, kind: .flagsChanged, flags: .control, time: 0)]
        tap.onKeyEvent = { _ in .passAfter(modifierDowns, flags: carried) }
        let event = cgKey(13)
        XCTAssertEqual(event.flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]), [], "the system knows none of them")
        let result = tap.handle(type: .keyDown, event: event)
        let passed = try XCTUnwrap(result?.takeUnretainedValue(), "the key itself goes on, it is not swallowed")
        XCTAssertEqual(passed.flags.intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]),
                       [.maskControl, .maskAlternate, .maskShift, .maskCommand], "now it carries all four")
        XCTAssertEqual(posted.map { $0.map(\.code) }, [[59]], "what goes first is posted through the tap, before the key")
        XCTAssertEqual(seen, [KeyCombo(key: "w", modifiers: [.ctrl, .opt, .shift, .cmd])], "a shortcut rule sees ⌃⌥⇧⌘W")
        // An up goes on with them too, and asks no rule.
        let upEvent = cgKey(13, down: false)
        let up = tap.handle(type: .keyUp, event: upEvent)
        XCTAssertEqual(try XCTUnwrap(up?.takeUnretainedValue()).flags.contains(.maskCommand), true)
        XCTAssertEqual(seen.count, 1)
        // A rule that takes the key swallows it, and the modifiers it posted stay posted (they go up with Hyper's key).
        tap.onKey = { _ in true }
        let swallowedEvent = cgKey(13)
        XCTAssertTrue(tap.handle(type: .keyDown, event: swallowedEvent) == nil)
    }

    func testAPassAfterWithNothingToPostPostsNothing() {
        let tap = KeyEventTap()
        var posted = 0
        tap.replacementPoster = { _, _ in posted += 1 }
        tap.onKeyEvent = { _ in .passAfter([], flags: .command) }
        let event = cgKey(13, down: false)
        _ = tap.handle(type: .keyUp, event: event)
        XCTAssertEqual(posted, 0)
    }

    // MARK: - Privacy (ADR-0015)

    func testHyperAndSuperNeverLogOrPrintAnything() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: kit.appendingPathComponent("Sources/DexterityCore/Keyboard/HyperSuper.swift"), encoding: .utf8)
        for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
            XCTAssertNil(source.range(of: word), "HyperSuper.swift must not use \(word)")
        }
    }

    // MARK: - The door

    func testOnlyTheAppsWindowsMayReadOrChangeHyperAndSuper() {
        start()
        for command in [Command.getHyperSuper, .saveHyperSuper(settings: hyperOn)] {
            guard case .denied = h.engine.execute(command, from: .url) else { return XCTFail("\(command) from a link") }
            guard case .denied = h.engine.execute(command, from: .http) else { return XCTFail("\(command) over http") }
        }
        XCTAssertEqual(Command.getHyperSuper.risk, .read)
        XCTAssertEqual(Command.saveHyperSuper(settings: hyperOn).risk, .modify)
        XCTAssertFalse(tap.isArmed, "nothing changed")
    }

    func testASaveThatCannotBeReadBackIsRefusedNotHalfDone() throws {
        start()
        // Edited on disk meanwhile: nothing is saved, the file stays as it is.
        save(hyperOn)
        let url = h.store.modulesDirectory.appendingPathComponent("keyboard.json")
        var settings = h.store.loadModuleSettings(id: "keyboard")
        settings.options["note"] = "edited outside"
        try JSONEncoder().encode(settings).write(to: url)
        let before = try Data(contentsOf: url)
        guard case .failed = h.engine.execute(.saveHyperSuper(settings: HyperSuperSettings()), from: .ui) else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
}

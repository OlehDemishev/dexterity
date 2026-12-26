import XCTest
import DexterityCore
@testable import DexterityEngine

/// Layers with the keyboard module and the engine (#107): what is armed (only what a setting asks for), what hidutil is asked for
/// Caps Lock, what reaches the tap, and every way out that must leave no key down. A fake tap, a fake poster, a fake hidutil: no
/// real key is ever posted and the Mac's keyboards are never remapped. Key codes are the keyboard's (49 Space, 4 H, 38 J, 123 Left,
/// 125 Down, 80 F19).
final class LayerEngineTests: XCTestCase {
    private let boot = "6478DCB3-0000-4000-8000-000000000002"
    private let keyboardService = FakeHIDUtil.Service(registryID: "300000a01", vendorID: 0x46d, productID: 0xc33c, locationID: 0x100_0000)
    private let capsToF19 = HIDMappingEntry(HIDKeyRemap(fromUsage: 0x39, toUsage: 0x6E))

    private var h: EngineHarness!
    private var tap = ArmedFakeKeyTap()
    private var poster = FakeKeyPoster()
    private var hidutil = FakeHIDUtil()
    private let secure = Atomic(false)
    private let accessibility = Atomic(true)
    private var module: KeyboardModule!
    private let front = "test.front"
    private let space: UInt16 = 49, hKey: UInt16 = 4, jKey: UInt16 = 38, left: UInt16 = 123, down: UInt16 = 125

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
        let accessibility = self.accessibility
        module = KeyboardModule(tap: tap, permissionsGranted: { accessibility.value }, keyPosting: poster,
                                secureInputIsOn: { secure.value }, now: KeyTest.now, watchInterval: 0.02,
                                modifierFlags: { [keyboard = tap.keyboard] in keyboard.flags })
        poster.keyboard = tap.keyboard
        h = EngineHarness(hidutil: hidutil, bootSession: { boot }, keyboardModule: module)
        hidutil.markerURL = h.store.hidRemapMarkerURL
        h.engine.start()
        h.engine.frontApp.bundleID.set(front)
    }

    private func now() -> TimeInterval { KeyTest.now() }

    /// Code AND direction (d down, u up): a key that stays down or comes up the wrong way must fail, never pass on its code alone.
    private func t(_ events: [KeyEvent]) -> [String] { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" } }

    private var arrows: [LayerRemap] { [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "down")] }
    private var onSpace: LayerSettings { LayerSettings(layers: [Layer(key: "space", tap: .escape, remaps: arrows)], holdTime: 0.1) }

    private func save(_ settings: LayerSettings, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.saveLayers(settings: settings), from: .ui), .ok, file: file, line: line)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5), file: file, line: line)
        h.engine.frontApp.bundleID.set(front)
    }

    private func state() throws -> LayerState {
        guard case .layers(let state) = h.engine.execute(.getLayers, from: .ui) else {
            XCTFail("no state")
            throw CocoaError(.coderInvalidValue)
        }
        return state
    }

    /// Space held, H pressed and let go (so the layer is on), then J pressed and held: Down is down in the world.
    private func holdDown(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(tap.deliver(.down(space, at: now())), .swallow, file: file, line: line)
        XCTAssertEqual(tap.deliver(.down(hKey, at: now())), .swallow, "waits for H to come up", file: file, line: line)
        guard case .replace(let arrow)? = tap.deliver(.up(hKey, at: now())) else { return XCTFail("the layer did not turn on", file: file, line: line) }
        XCTAssertEqual(t(arrow), ["123d", "123u"], file: file, line: line)
        guard case .replace(let pressed)? = tap.deliver(.down(jKey, at: now())) else { return XCTFail("J was not mapped", file: file, line: line) }
        XCTAssertEqual(t(pressed), ["125d"], file: file, line: line)
    }

    private func assertLetGo(_ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(poster.codes, ["125u"], "\(what): the mapped key let go, once", file: file, line: line)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes, ["125u"], "\(what): nothing later", file: file, line: line)
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"], "\(what): posted only on the input thread", file: file, line: line)
    }

    // MARK: - What is armed

    func testWithNoLayerNothingIsArmedAndNothingIsRemapped() throws {
        start()
        XCTAssertFalse(tap.isArmed, "the tap stays on the key-down-only path")
        XCTAssertEqual(hidutil.jsons, [])
        XCTAssertEqual(try state().settings, LayerSettings())
        XCTAssertEqual(try state().problems, [])
    }

    func testALayerArmsTheTapAndSwitchingItOffDisarms() throws {
        start()
        save(onSpace)
        XCTAssertTrue(tap.isArmed)
        XCTAssertEqual(try state().settings, onSpace)
        XCTAssertEqual(LayerSettings(settings: h.store.loadModuleSettings(id: "keyboard")), onSpace, "saved in the keyboard module's settings")
        XCTAssertEqual(hidutil.jsons, [], "a layer on an ordinary key remaps nothing")
        save(LayerSettings())
        XCTAssertFalse(tap.isArmed)
        XCTAssertNil(h.store.loadModuleSettings(id: "keyboard").options[LayerSettings.optionKey], "the defaults leave no option")
    }

    func testACapsLockLayerRemapsItToF19AndSwitchingItOffClearsIt() {
        start()
        save(LayerSettings(layers: [Layer(key: "capslock", remaps: arrows)]))
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [capsToF19])
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.store.hidRemapMarkerURL.path), "a crash leaves a marker that the next start clears")
        // The layer key is F19 to the engine: tapped, it does Escape.
        XCTAssertEqual(tap.deliver(.down(80, at: now())), .swallow)
        guard case .replace(let tapped)? = tap.deliver(.up(80, at: now())) else { return XCTFail() }
        XCTAssertEqual(t(tapped), ["53d", "53u"])
        save(LayerSettings())
        XCTAssertEqual(hidutil.mapping(of: keyboardService.registryID), [], "Dexterity's entry is gone")
    }

    func testAMappedKeyIsTurnedAndAnUnmappedOneGoesOn() {
        start()
        save(onSpace)
        holdDown()
        guard case .replace(let ups)? = tap.deliver(.up(jKey, at: now())) else { return XCTFail() }
        XCTAssertEqual(t(ups), ["125u"])
        XCTAssertEqual(tap.deliver(.up(space, at: now())), .swallow)
        XCTAssertEqual(tap.deliver(.down(jKey, at: now())), .pass, "the layer is off again")
        XCTAssertEqual(poster.codes, [], "inside the tap's callback nothing goes through the poster")
    }

    func testAKeyRemapOfTheLayerKeyKeepsItOffAndSaysSo() throws {
        start()
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x2C, toUsage: 0x29)]), from: .ui), .ok)
        save(onSpace)
        XCTAssertFalse(tap.isArmed)
        XCTAssertEqual(try state().problems, [LayerProblem(layerKey: "space", reason: .keyRemapped)])
    }

    func testHyperTapHoldAndLayerKeysAreNotSharedAndTheLayerGivesWay() throws {
        start()
        XCTAssertEqual(h.engine.execute(.saveHyperSuper(settings: HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13))), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])])), from: .ui), .ok)
        save(LayerSettings(layers: [Layer(key: "f13", remaps: arrows), Layer(key: "a", remaps: arrows),
                                    Layer(key: "space", remaps: [LayerRemap(from: "a", to: "left"), LayerRemap(from: "h", to: "left")])]))
        let problems = try state().problems
        XCTAssertEqual(Set(problems.map(\.reason)), [.usedByHyperOrSuper, .usedByTapHold, .remapKeyInUse])
        // Only the layer on Space works, with the remap of H.
        guard case .keyPresses(let pressed) = h.engine.execute(.getKeyPresses, from: .ui) else { return XCTFail("no state") }
        XCTAssertEqual(pressed.settings, KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.cmd])]), "tap-hold is not touched by a layer")
        XCTAssertEqual(pressed.problems, [])
        XCTAssertTrue(pressed.moduleRunning)
    }

    func testOnlyTheAppsWindowsMayReadOrChangeThem() {
        start()
        for command in [Command.getLayers, .saveLayers(settings: onSpace)] {
            guard case .denied = h.engine.execute(command, from: .url) else { return XCTFail("\(command) from a link") }
            guard case .denied = h.engine.execute(command, from: .http) else { return XCTFail("\(command) over http") }
        }
        XCTAssertEqual(Command.getLayers.risk, .read)
        XCTAssertEqual(Command.saveLayers(settings: LayerSettings()).risk, .modify)
        XCTAssertFalse(tap.isArmed)
    }

    func testASaveOverAFileEditedMeanwhileIsRefused() throws {
        start()
        save(onSpace)
        let url = h.store.modulesDirectory.appendingPathComponent("keyboard.json")
        var settings = h.store.loadModuleSettings(id: "keyboard")
        settings.options["note"] = "edited outside"
        try JSONEncoder().encode(settings).write(to: url)
        let before = try Data(contentsOf: url)
        guard case .failed = h.engine.execute(.saveLayers(settings: LayerSettings()), from: .ui) else { return XCTFail() }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    // MARK: - Keys the engine holds, from the timer

    func testALayerKeyHeldAloneTurnsItOnFromTheTimerAndTheMappedKeyRepeats() {
        start()
        save(onSpace)
        XCTAssertEqual(tap.deliver(.down(space, at: now())), .swallow)
        XCTAssertEqual(tap.deliver(.down(jKey, at: now())), .swallow)
        let done = expectation(description: "turned on")
        DispatchQueue.global().async {
            while self.poster.codes.count < 1 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(poster.codes, ["125d"])
        XCTAssertEqual(poster.threadNames, ["app.dexterity.input"])
        guard case .replace(let repeated)? = tap.deliver(.down(jKey, at: now(), isRepeat: true)) else { return XCTFail() }
        XCTAssertEqual(t(repeated), ["125d"])
        XCTAssertTrue(repeated.allSatisfy(\.isRepeat))
        guard case .replace(let ups)? = tap.deliver(.up(jKey, at: now())) else { return XCTFail() }
        XCTAssertEqual(t(ups), ["125u"])
        XCTAssertEqual(tap.deliver(.up(space, at: now())), .swallow)
    }

    // MARK: - Every way out leaves nothing down

    func testTheModuleStoppingLetsGo() {
        start()
        save(onSpace)
        holdDown()
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        assertLetGo("module off")
        XCTAssertFalse(tap.isArmed)
    }

    func testChangingTheSettingsLetsGo() {
        start()
        save(onSpace)
        holdDown()
        save(LayerSettings(layers: [Layer(key: "space", remaps: arrows + [LayerRemap(from: "k", to: "up")])]))
        assertLetGo("a different armed set")
    }

    func testSwitchingTheLayerOffLetsGo() {
        start()
        save(onSpace)
        holdDown()
        save(LayerSettings())
        assertLetGo("layers off")
        XCTAssertFalse(tap.isArmed, "nothing is armed any more: the key's up goes on as typed, nothing to swallow")
    }

    func testPauseEnds() {
        start()
        save(onSpace)
        holdDown()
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
            save(onSpace)
            holdDown()
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            h.engine.inputThread.performSync {}
            assertLetGo(name.rawValue)
        }
    }

    func testSecureInputTurningOnEnds() {
        start()
        save(onSpace)
        holdDown()
        secure.set(true)
        let done = expectation(description: "ended")
        DispatchQueue.global().async {
            while self.poster.codes.count < 1 { Thread.sleep(forTimeInterval: 0.005) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        assertLetGo("Secure Input")
    }

    func testSecureInputEndsAWaitingLayerKeyToo() {
        start()
        save(onSpace)
        XCTAssertEqual(tap.deliver(.down(space, at: now())), .swallow)
        secure.set(true)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(poster.codes, [], "a waiting key is forgotten, never typed later")
        XCTAssertEqual(tap.deliver(.up(space, at: now())), .pass, "its up goes on as typed")
    }

    func testMacOSDisablingTheTapEnds() {
        start()
        save(onSpace)
        holdDown()
        tap.disable()
        assertLetGo("tap disabled")
    }

    func testQuitEnds() {
        start()
        save(onSpace)
        holdDown()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["125u"], "up before stop returns")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(poster.codes, ["125u"])
    }

    func testKeysThatMayNotWaitEndItInOrderWithTheEvent() {
        start()
        save(onSpace)
        holdDown()
        // Dexterity's own window comes to the front: no layer there, and what was held is let go before the key.
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        let decision = tap.deliver(.down(hKey, at: now()))
        guard case .replace(let events)? = decision else { return XCTFail("\(String(describing: decision))") }
        XCTAssertEqual(t(events), ["125u", "4d"], "the mapped key's up first, then the key as typed")
        XCTAssertEqual(poster.codes, [], "through the tap, in order with the event")
    }

    func testAWaitingLayerKeyIsNotTypedWhenKeysMayNotWaitAnyMore() {
        start()
        save(onSpace)
        XCTAssertEqual(tap.deliver(.down(space, at: now())), .swallow)
        h.engine.frontApp.bundleID.set(Bundle.main.bundleIdentifier)
        XCTAssertEqual(tap.deliver(.down(hKey, at: now())), .pass, "H goes on as typed; Space, which waited, is forgotten")
        // Past the hold time nothing is typed later, and the layer key's up does not tap (no Escape): it goes on as typed.
        Thread.sleep(forTimeInterval: 0.35)
        XCTAssertEqual(poster.codes, [], "the waiting key is never typed later")
        XCTAssertEqual(tap.deliver(.up(space, at: now())), .pass)
        XCTAssertEqual(poster.codes, [])
    }

    // MARK: Conflicts and permissions while a mapped key is down

    func testASaveThatTurnsTheActiveLayerOffLetsGoOfTheMappedKey() throws {
        for conflict in 0..<3 {
            tearDown()
            tap = ArmedFakeKeyTap()
            poster = FakeKeyPoster()
            hidutil = FakeHIDUtil()
            hidutil.services = [keyboardService]
            start()
            save(onSpace)
            holdDown()
            switch conflict {
            case 0: XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: 0x2C, toUsage: 0x29)]), from: .ui), .ok)
            case 1: XCTAssertEqual(h.engine.execute(.saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "space", modifiers: [.cmd])])), from: .ui), .ok)
            default: XCTAssertEqual(h.engine.execute(.saveHyperSuper(settings: HyperSuperSettings(hyper: HyperSettings(enabled: true, key: .f13))), from: .ui), .ok)
            }
            XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
            if conflict < 2 { XCTAssertEqual(try state().problems.map(\.reason).count, 1, "the layer says why it is off (conflict \(conflict))") }
            assertLetGo("conflicting save \(conflict)")
        }
    }

    func testAccessibilityTakenAwayEndsAndTheModuleDoesNotComeBack() throws {
        start()
        save(onSpace)
        holdDown()
        // Nothing observes the permission itself while the module runs: macOS disables the tap when it is taken away (the end), and
        // the module is checked at every start. Both are what happens here.
        accessibility.set(false)
        tap.disable()
        assertLetGo("tap disabled by the permission going away")
        XCTAssertEqual(h.engine.execute(.saveLayers(settings: LayerSettings(layers: [Layer(key: "space", remaps: arrows + [LayerRemap(from: "k", to: "up")])])), from: .ui), .ok)
        XCTAssertFalse(tap.isArmed, "without the permission the keyboard module does not start again")
        XCTAssertEqual(poster.codes, ["125u"], "and nothing more is posted")
    }

    func testEndingTwiceLetsGoOnce() {
        start()
        save(onSpace)
        holdDown()
        tap.disable()
        tap.disable()
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["125u"])
    }

    func testAMappedKeyWithModifiersLeavesNoModifierDownAtAnEnd() {
        start()
        save(LayerSettings(layers: [Layer(key: "space", remaps: [LayerRemap(from: "h", to: "left", modifiers: [.shift]),
                                                                 LayerRemap(from: "j", to: "down", modifiers: [.cmd])])], holdTime: 0.1))
        XCTAssertEqual(tap.deliver(.down(space, at: now())), .swallow)
        XCTAssertEqual(tap.deliver(.down(hKey, at: now())), .swallow)
        guard case .replace(let first)? = tap.deliver(.up(hKey, at: now())) else { return XCTFail() }
        XCTAssertEqual(t(first), ["56d", "123d", "56u", "123u"], "Shift goes down and up around the key's down; its up is the key alone")
        XCTAssertTrue(first[1].flags.contains(.shift), "the key itself carries the modifier")
        XCTAssertFalse(first[3].flags.contains(.shift))
        guard case .replace(let second)? = tap.deliver(.down(jKey, at: now())) else { return XCTFail() }
        XCTAssertEqual(t(second), ["55d", "125d", "55u"])
        XCTAssertTrue(second[1].flags.contains(.command))
        XCTAssertEqual(tap.keyboard.flags.intersection([.shift, .command]), [], "no modifier is down in the system")
        h.engine.stop()
        XCTAssertEqual(poster.codes, ["125u"], "only the key is let go: nothing of the modifiers is held")
    }

    // MARK: - Privacy (ADR-0015)

    func testNothingOfItLogsOrPrintsAnything() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/DexterityCore/Keyboard/Layers.swift", "Sources/DexterityCore/Keyboard/KeyArbiter.swift"] {
            let source = try String(contentsOf: kit.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "NSLog", "print(", "os_log", "Logger(", "debugPrint", "dump("] {
                XCTAssertNil(source.range(of: word), "\(file) must not use \(word): keys are never logged")
            }
        }
    }
}

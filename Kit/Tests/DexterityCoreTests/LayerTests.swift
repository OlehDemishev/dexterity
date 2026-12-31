import XCTest
@testable import DexterityCore

/// Layers (#107): the layer key's recognizer and the arbiter's turning of keys, on hand-written timelines (made-up times, never
/// real typing). Space (49) holds a layer; H J K L (4, 38, 40, 37) are the arrows; 1 (18) is F1 and 2 (19) is Command-3.
final class LayerTests: XCTestCase {
    private let space: UInt16 = 49
    private let h: UInt16 = 4, j: UInt16 = 38, k: UInt16 = 40
    private let left: UInt16 = 123, down: UInt16 = 125
    private let x: UInt16 = 7  // a key the layer does not map

    private func layer(tap: LayerTap = .itself, decision: TapHoldDecision = .onRelease, holdTime: Double = 0.2,
                       remaps: [LayerRemap]? = nil) -> LayerRecognizer {
        let remaps = remaps ?? [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "down"), LayerRemap(from: "2", to: "3", modifiers: [.cmd])]
        let settings = LayerSettings(layers: [Layer(key: "space", tap: tap, remaps: remaps)], holdTime: holdTime, decision: decision)
        return settings.recognizers()[0] as! LayerRecognizer
    }

    private struct Run {
        var arbiter: KeyArbiter
        var world = KeyWorld()
        mutating func send(_ event: KeyEvent) -> KeyDecision {
            let decision = arbiter.handle(event)
            world.apply(decision, to: event)
            return decision
        }
        mutating func timeUp(_ now: TimeInterval) -> [KeyEvent] {
            let posts = arbiter.timeUp(now: now)
            world.receive(posts)
            return posts
        }
    }

    private func start(_ recognizer: LayerRecognizer? = nil) -> Run { Run(arbiter: KeyArbiter(recognizers: [recognizer ?? layer()])) }

    private func tokens(_ events: [KeyEvent]) -> String { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }.joined(separator: " ") }

    private func decided(_ decision: KeyDecision) -> String {
        switch decision {
        case .pass: return "pass"
        case .swallow: return "swallow"
        case .replace(let events): return "replace " + tokens(events)
        case .passAfter(let events, _): return "passAfter " + tokens(events)
        }
    }

    // MARK: Turning a layer on

    func testAnotherKeyPressedAndLetGoTurnsTheLayerOnAndIsMapped() {
        var r = start()
        XCTAssertEqual(decided(r.send(.down(space, at: 1.00))), "swallow")
        XCTAssertEqual(decided(r.send(.down(h, at: 1.04))), "swallow")
        XCTAssertEqual(decided(r.send(.up(h, at: 1.08))), "replace 123d 123u")
        // Another press while the layer is on goes at once, no waiting.
        XCTAssertEqual(decided(r.send(.down(j, at: 1.12))), "replace 125d")
        XCTAssertEqual(decided(r.send(.up(j, at: 1.16))), "replace 125u")
        XCTAssertEqual(decided(r.send(.up(space, at: 1.20))), "swallow")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
    }

    /// Found by the key model (seed 18135475757359632733): the tap says what the keyboard shows when it is decided, not what
    /// was down when the layer key was pressed. The Shift let go meanwhile is not on it; the key typed under it keeps it.
    func testATapDecidedAfterShiftWasLetGoDoesNotCarryIt() {
        var r = start(layer(tap: .escape))
        let shift: KeyFlags = [.shift, KeyFlags(rawValue: 0x4)]
        _ = r.send(KeyEvent(code: 60, kind: .flagsChanged, flags: shift, time: 0.9))
        XCTAssertEqual(decided(r.send(.down(space, at: 1.00, flags: shift))), "swallow")
        XCTAssertEqual(decided(r.send(.down(x, at: 1.01, flags: shift))), "swallow")
        XCTAssertEqual(decided(r.send(KeyEvent(code: 60, kind: .flagsChanged, flags: [], time: 1.02))), "swallow")
        guard case .replace(let events) = r.send(.up(space, at: 1.03)) else { return XCTFail() }
        XCTAssertEqual(events.map(\.code), [53, 53, x, 60])
        XCTAssertEqual(events.map { $0.flags.contains(.shift) }, [false, false, true, false])
    }

    func testAKeyTheLayerDoesNotMapGoesOnAsTyped() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.04))
        _ = r.send(.up(h, at: 1.08))
        XCTAssertEqual(decided(r.send(.down(x, at: 1.12))), "pass")
        XCTAssertEqual(decided(r.send(.up(x, at: 1.16))), "pass")
    }

    func testTheHoldTimeTurnsItOnAndAKeyThatWaitedIsMapped() {
        var r = start()
        XCTAssertEqual(decided(r.send(.down(space, at: 1.00))), "swallow")
        XCTAssertEqual(decided(r.send(.down(h, at: 1.05))), "swallow")
        XCTAssertEqual(tokens(r.timeUp(1.20)), "123d")
        // Held down: the repeats are the mapped key's, so an arrow keeps going.
        let repeated = r.send(.down(h, at: 1.30, isRepeat: true))
        XCTAssertEqual(decided(repeated), "replace 123d")
        if case .replace(let events) = repeated { XCTAssertTrue(events.allSatisfy { $0.isRepeat }) }
        XCTAssertEqual(decided(r.send(.up(h, at: 1.40))), "replace 123u")
        XCTAssertEqual(decided(r.send(.up(space, at: 1.50))), "swallow")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testTheLayerKeyLetGoFirstStillLetsTheMappedKeyUp() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.05))
        _ = r.timeUp(1.20)
        XCTAssertEqual(decided(r.send(.up(space, at: 1.30))), "swallow")
        // The layer is off now, but this key was turned into another: its repeats and its up still are.
        XCTAssertEqual(decided(r.send(.down(h, at: 1.35, isRepeat: true))), "replace 123d")
        XCTAssertEqual(decided(r.send(.up(h, at: 1.40))), "replace 123u")
        // A new press of the key is the key itself again.
        XCTAssertEqual(decided(r.send(.down(h, at: 1.50))), "pass")
        XCTAssertTrue(r.world.down.contains(h))
        XCTAssertEqual(decided(r.send(.up(h, at: 1.55))), "pass")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testAModifierOfTheUserGoingDownTurnsItOnAndGoesOnAsTyped() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        let shift = KeyEvent(code: 56, kind: .flagsChanged, flags: [.shift, KeyFlags(rawValue: 0x2)], time: 1.03)
        XCTAssertEqual(decided(r.send(shift)), "pass")
        let press = r.send(.down(h, at: 1.06, flags: [.shift, KeyFlags(rawValue: 0x2)]))
        guard case .replace(let events) = press else { return XCTFail("\(press)") }
        XCTAssertEqual(tokens(events), "123d")
        XCTAssertTrue(events[0].flags.contains(.shift), "Shift + H is Shift + Left: it selects")
    }

    func testOnPressTurnsItOnAtOnce() {
        var r = start(layer(decision: .onPress))
        _ = r.send(.down(space, at: 1.00))
        XCTAssertEqual(decided(r.send(.down(h, at: 1.04))), "replace 123d")
        XCTAssertEqual(decided(r.send(.up(h, at: 1.08))), "replace 123u", "its up follows its down")
        XCTAssertEqual(decided(r.send(.up(space, at: 1.12))), "swallow")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
    }

    // MARK: The layer key tapped

    func testTappedAloneItIsTypedItselfByDefault() {
        var r = start()
        XCTAssertEqual(decided(r.send(.down(space, at: 1.00))), "swallow")
        XCTAssertEqual(decided(r.send(.up(space, at: 1.05))), "replace 49d 49u")
    }

    func testTappedAloneItCanDoEscapeOrNothing() {
        var escape = start(layer(tap: .escape))
        _ = escape.send(.down(space, at: 1.00))
        XCTAssertEqual(decided(escape.send(.up(space, at: 1.05))), "replace 53d 53u")
        var nothing = start(layer(tap: .nothing))
        _ = nothing.send(.down(space, at: 1.00))
        XCTAssertEqual(decided(nothing.send(.up(space, at: 1.05))), "swallow")
        XCTAssertTrue(nothing.world.log.isEmpty)
    }

    func testARollTypesTheKeysInOrderAndNothingIsLost() {
        // Space down, X down, Space up (before X): a roll of typing, not a layer.
        var itself = start()
        _ = itself.send(.down(space, at: 1.00))
        _ = itself.send(.down(x, at: 1.03))
        XCTAssertEqual(decided(itself.send(.up(space, at: 1.06))), "replace 49d 7d 49u")
        XCTAssertEqual(decided(itself.send(.up(x, at: 1.10))), "pass")
        XCTAssertTrue(itself.world.down.isEmpty)
        // With another tap action: the action, then the rolled keys.
        var escape = start(layer(tap: .escape))
        _ = escape.send(.down(space, at: 1.00))
        _ = escape.send(.down(x, at: 1.03))
        XCTAssertEqual(decided(escape.send(.up(space, at: 1.06))), "replace 53d 53u 7d")
        XCTAssertEqual(decided(escape.send(.up(x, at: 1.10))), "pass")
        XCTAssertTrue(escape.world.down.isEmpty)
        // A mapped key rolled the same way is typed as itself, not mapped: the layer was never on.
        var mapped = start(layer(tap: .nothing))
        _ = mapped.send(.down(space, at: 1.00))
        _ = mapped.send(.down(h, at: 1.03))
        XCTAssertEqual(decided(mapped.send(.up(space, at: 1.06))), "replace 4d")
        XCTAssertEqual(decided(mapped.send(.up(h, at: 1.10))), "pass")
    }

    func testAShortcutWithTheLayerKeyNeverWaits() {
        var r = start()
        let command = KeyFlags.command
        XCTAssertEqual(decided(r.send(.down(space, at: 1.00, flags: command))), "pass")
    }

    // MARK: Modifiers on the output

    func testTheMappedKeyWithModifiersIsWrappedInThem() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(19, at: 1.03))
        let up = r.send(.up(19, at: 1.06))
        guard case .replace(let events) = up else { return XCTFail("\(up)") }
        // Command goes down, the key goes down with it, Command comes up: nothing stays down. The key's up is the key alone, so one
        // press shows one Command tap to other apps, never two (a "double Command" hot key must not be set off).
        XCTAssertEqual(tokens(events), "55d 20d 55u 20u")
        XCTAssertFalse(events[3].flags.contains(.command))
        XCTAssertTrue(events[1].flags.contains(.command))
        XCTAssertFalse(events[2].flags.contains(.command))
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertEqual(r.world.kindViolations, [])
    }

    func testTheModifiersTheUserHoldsAreKeptOnTheMappedKey() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.03))
        _ = r.send(.up(h, at: 1.06))
        let shifted: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]
        let press = r.send(.down(j, at: 1.10, flags: shifted))
        guard case .replace(let events) = press else { return XCTFail("\(press)") }
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events[0].flags.contains(.shift))
    }

    // MARK: Every end

    func testAnEndLetsGoOfTheMappedKeyAndForgetsTheLayer() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.05))
        _ = r.timeUp(1.20)
        XCTAssertEqual(r.arbiter.heldCodes, [left])
        let posts = r.arbiter.endAll()
        r.world.receive(posts)
        XCTAssertEqual(tokens(posts), "123u")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
        // The user's ups after the end go on as typed (the tap may have been blind), and no layer is on any more.
        XCTAssertEqual(decided(r.send(.up(h, at: 1.30))), "pass")
        XCTAssertEqual(decided(r.send(.up(space, at: 1.31))), "pass")
        XCTAssertEqual(decided(r.send(.down(h, at: 1.40))), "pass")
    }

    func testTwoMappedKeysOnTheSameOutputAreLetGoOnce() {
        var r = start(layer(remaps: [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "left")]))
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.02))
        _ = r.send(.down(j, at: 1.04))
        _ = r.timeUp(1.20)
        XCTAssertEqual(tokens(r.arbiter.endAll()), "123u")
    }

    func testSettingsChangeEndsTheLayer() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.05))
        _ = r.timeUp(1.20)
        let posts = r.arbiter.configure([])
        r.world.receive(posts)
        XCTAssertEqual(tokens(posts), "123u")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testAnotherKeyboardPressingTheLayerKeyClosesTheLayerAndStartsAFreshPress() {
        var r = start()
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.03))
        _ = r.send(.up(h, at: 1.06))
        // Keyboard 2 presses the layer key: the old press is closed (ADR-0052 point 3), this one waits like any press of it.
        XCTAssertEqual(decided(r.send(.down(space, at: 1.10))), "swallow")
        XCTAssertEqual(decided(r.send(.down(j, at: 1.12))), "swallow", "not decided yet")
        XCTAssertEqual(decided(r.send(.up(j, at: 1.15))), "replace 125d 125u", "the layer is on again")
        _ = r.send(.up(space, at: 1.25))
        _ = r.send(.up(space, at: 1.30))
        XCTAssertEqual(decided(r.send(.down(j, at: 1.40))), "pass", "off after the ups, whichever keyboard sent them")
    }

    func testFailOpenWhenKeysMayNotWait() {
        var arbiter = KeyArbiter(recognizers: [layer()])
        XCTAssertEqual(arbiter.handle(.down(space, at: 1.0), canWait: false), .pass)
        XCTAssertEqual(arbiter.handle(.down(h, at: 1.1), canWait: false), .pass)
    }

    // MARK: Hyper and the layer key together

    func testALayerBesideHyperAndTapHoldKeys() {
        let hyper = KeyTest.hyper(tap: .nothing)
        let tapHold = TapHoldRecognizer(code: 0, modifiers: [.shift], holdTime: 0.2, decision: .onRelease)
        var r = Run(arbiter: KeyArbiter(recognizers: [hyper, tapHold, layer()]))
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(h, at: 1.03))
        XCTAssertEqual(decided(r.send(.up(h, at: 1.06))), "replace 123d 123u")
        // A tap-hold key pressed while the layer is on is not mapped (the layer maps no such key): it waits as ever.
        XCTAssertEqual(decided(r.send(.down(0, at: 1.10))), "swallow")
        // It is a tap-hold key still: let go alone it types itself; the layer is not touched.
        let tapped = r.send(.up(0, at: 1.14))
        XCTAssertEqual(decided(tapped), "replace 0d 0u")
        XCTAssertEqual(decided(r.send(.down(j, at: 1.20))), "replace 125d", "the layer is on still")
        XCTAssertEqual(decided(r.send(.up(j, at: 1.24))), "replace 125u")
        XCTAssertEqual(decided(r.send(.up(space, at: 1.30))), "swallow")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    // MARK: Settings

    func testTheSettingsReadLeniently() throws {
        let json = #"{"layers":[{"key":"Space","tap":"nonsense","remaps":[{"from":"H","to":"left"},{"from":5},{"from":"h","to":"right"}]},{"nokey":1}],"holdTime":99,"decision":"x"}"#
        let settings = try JSONDecoder().decode(LayerSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.layers.count, 1)
        XCTAssertEqual(settings.layers[0].key, "space")
        XCTAssertEqual(settings.layers[0].tap, .itself)
        XCTAssertEqual(settings.layers[0].remaps, [LayerRemap(from: "h", to: "left")], "a bad entry costs nothing else; the first of a key wins")
        XCTAssertEqual(settings.holdTime, 1.0)
        XCTAssertEqual(settings.decision, .onRelease)
        XCTAssertEqual(try JSONDecoder().decode(LayerSettings.self, from: Data("{}".utf8)), LayerSettings())
    }

    func testTheOptionRoundTripsAndDefaultsLeaveNone() {
        var module = ModuleSettings()
        LayerSettings().write(into: &module)
        XCTAssertNil(module.options[LayerSettings.optionKey])
        let settings = LayerSettings(layers: [Layer(key: "capslock", tap: .itself, remaps: [LayerRemap(from: "h", to: "left", modifiers: [.shift])])])
        settings.write(into: &module)
        XCTAssertEqual(LayerSettings(settings: module), settings)
        XCTAssertEqual(settings.layers[0].tap, .escape, "Caps Lock cannot type itself")
        LayerSettings().write(into: &module)
        XCTAssertNil(module.options[LayerSettings.optionKey])
    }

    func testProblemsAreSaidAndTheLayerStaysOff() {
        let remaps = [LayerRemap(from: "h", to: "left")]
        let settings = LayerSettings(layers: [
            Layer(key: "space", remaps: remaps),
            Layer(key: "SPACE", remaps: remaps),
            Layer(key: "nosuchkey", remaps: remaps),
            Layer(key: "command", remaps: remaps),
            Layer(key: "f13", remaps: remaps),
            Layer(key: "a", remaps: remaps),
            Layer(key: "capslock", remaps: [])
        ])
        // The duplicate is removed when the settings are built; the rest are named one by one.
        XCTAssertEqual(settings.layers.count, 6)
        let problems = settings.problems(remaps: [], holders: [HyperKeyChoice.f13.eventCode], tapHold: [0])
        let reasons = Dictionary(uniqueKeysWithValues: problems.filter { $0.remapKey == nil }.map { ($0.layerKey, $0.reason) })
        XCTAssertEqual(reasons["nosuchkey"], .unknownKey)
        XCTAssertEqual(reasons["command"], .notOrdinaryKey)
        XCTAssertEqual(reasons["f13"], .usedByHyperOrSuper)
        XCTAssertEqual(reasons["a"], .usedByTapHold)
        XCTAssertEqual(reasons["capslock"], .noRemaps)
        XCTAssertNil(reasons["space"])
        XCTAssertEqual(settings.effective(remaps: [], holders: [HyperKeyChoice.f13.eventCode], tapHold: [0]).layers.map(\.key), ["space"])
        for problem in problems { XCTAssertFalse(problem.message.isEmpty) }
    }

    func testAKeyRemapOfTheUsersMakesTheLayerOrTheRemapOff() {
        let space = HIDKeyRemap.usage(forKeyName: "space")!
        let hKey = HIDKeyRemap.usage(forKeyName: "h")!
        let settings = LayerSettings(layers: [
            Layer(key: "space", remaps: [LayerRemap(from: "h", to: "left")]),
            Layer(key: "capslock", remaps: [LayerRemap(from: "h", to: "left")]),
            Layer(key: "f13", remaps: [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "down")])
        ])
        let caps = KeyRemap(fromUsage: HIDKeyRemap.capsLock, toUsage: HIDKeyRemap.escape)
        let onSpace = KeyRemap(fromUsage: space, toUsage: HIDKeyRemap.escape)
        let onH = KeyRemap(fromUsage: hKey, toUsage: HIDKeyRemap.escape)
        XCTAssertEqual(settings.problems(remaps: [onSpace, caps], holders: [], tapHold: []).filter { $0.remapKey == nil }.map(\.reason),
                       [.keyRemapped, .keyRemapped])
        let withH = settings.problems(remaps: [onH], holders: [], tapHold: [])
        XCTAssertEqual(withH.filter { $0.reason == .noRemaps }.count, 2, "H is remapped by the user: a layer with only that remap has nothing left")
        XCTAssertEqual(withH.filter { $0.reason == .remapKeyRemapped }.count, 3, "every layer with that remap says which one is off, also the two that have nothing left")
        XCTAssertEqual(settings.effective(remaps: [onH], holders: [], tapHold: []).layers.map(\.key), ["f13"], "the others have no remap that works")
    }

    func testRemapProblems() {
        let settings = LayerSettings(layers: [
            Layer(key: "space", remaps: [
                LayerRemap(from: "h", to: "left"), LayerRemap(from: "h", to: "right"), LayerRemap(from: "nope", to: "left"),
                LayerRemap(from: "j", to: "nope"), LayerRemap(from: "command", to: "left"), LayerRemap(from: "capslock", to: "left"),
                LayerRemap(from: "k", to: "up"), LayerRemap(from: "l", to: "right")
            ]),
            Layer(key: "tab", remaps: [LayerRemap(from: "space", to: "left"), LayerRemap(from: "1", to: "f1")])
        ])
        // The cleaned list keeps the first of a key, so the duplicate is gone before it is checked.
        let problems = settings.problems(remaps: [], holders: [], tapHold: [HIDKeyRemap.usage(forKeyName: "k").map { _ in KeyCodes.code(for: "k")! }!])
        let byKey = Dictionary(grouping: problems.filter { $0.remapKey != nil }, by: { $0.remapKey! }).mapValues { $0.map(\.reason) }
        XCTAssertEqual(byKey["nope"], [.remapUnknownKey])
        XCTAssertEqual(byKey["j"], [.remapUnknownKey])
        XCTAssertEqual(byKey["command"], [.remapUnknownKey])
        XCTAssertEqual(byKey["capslock"], [.remapUnknownKey])
        XCTAssertEqual(byKey["k"], [.remapKeyInUse], "a tap-hold key is on it")
        XCTAssertEqual(byKey["space"], [.remapKeyInUse], "the other layer's key")
        XCTAssertNil(byKey["h"])
        let effective = settings.effective(remaps: [], holders: [], tapHold: [KeyCodes.code(for: "k")!])
        XCTAssertEqual(effective.layers[0].remaps.map(\.from), ["h", "l"])
        XCTAssertEqual(effective.layers[1].remaps.map(\.from), ["1"])
    }

    func testTheIdsChangeWithEveryParameter() {
        var ids = Set<String>()
        for recognizer in [layer(), layer(tap: .escape), layer(decision: .onPress), layer(holdTime: 0.3),
                           layer(remaps: [LayerRemap(from: "h", to: "right")]),
                           layer(remaps: [LayerRemap(from: "h", to: "left", modifiers: [.shift])])] {
            XCTAssertTrue(ids.insert(recognizer.id).inserted, recognizer.id)
            XCTAssertFalse(recognizer.id.contains("space"), "numbers only")
        }
    }

    func testCapsLockNeedsTheF19RemapAndOtherKeysNeedNone() {
        XCTAssertEqual(LayerSettings(layers: [Layer(key: "capslock", remaps: [LayerRemap(from: "h", to: "left")])]).remaps.count, 1)
        XCTAssertEqual(LayerSettings(layers: [Layer(key: "space", remaps: [LayerRemap(from: "h", to: "left")])]).remaps.count, 0)
        XCTAssertEqual(LayerSettings.holderCode(for: "capslock"), HyperKeyChoice.f19Code)
    }

    func testNothingIsArmedWithNoLayer() {
        XCTAssertTrue(LayerSettings().recognizers().isEmpty)
        XCTAssertTrue(LayerSettings(layers: [Layer(key: "space", remaps: [])]).recognizers().isEmpty)
    }
}

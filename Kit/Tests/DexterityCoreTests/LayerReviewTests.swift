import XCTest
@testable import DexterityCore

/// Layers (#107), the cases of the review of PR #126: keys that share a target, a target typed itself, two layers at once, the user's
/// own modifiers, two keyboards, a layer key held alone, and the flags and ups of the output. Hand-written timelines. Space (49) and
/// Tab (48) hold layers; H (4) J (38) K (40) X (7); Left 123, Right 124, Down 125; 2 (19) is Command-3 (20).
/// Rules these tests fix:
/// - the TARGET of a mapped key is put down once (by the first key that turns into it) and let go once, by the LAST of the keys that
///   hold it (mapped keys, or the target typed itself); it never comes up while another of them still holds it;
/// - a code has one fate until its last up: another keyboard's press of a code that is mapped, replaced or swallowed is counted and
///   shows nothing, the last up lets go;
/// - the first layer that was turned on wins a key both map.
final class LayerReviewTests: XCTestCase {
    private let space: UInt16 = 49, tab: UInt16 = 48
    private let h: UInt16 = 4, j: UInt16 = 38, k: UInt16 = 40, x: UInt16 = 7
    private let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125

    private struct Run {
        var arbiter: KeyArbiter
        var world = KeyWorld()
        var posted: [String] = []
        mutating func send(_ event: KeyEvent, canWait: Bool = true) -> KeyDecision {
            let decision = arbiter.handle(event, canWait: canWait)
            world.apply(decision, to: event)
            return decision
        }
        mutating func timeUp(_ now: TimeInterval) -> [KeyEvent] {
            let posts = arbiter.timeUp(now: now)
            world.receive(posts)
            return posts
        }
        mutating func end() -> [KeyEvent] {
            let posts = arbiter.endAll()
            world.receive(posts)
            return posts
        }
    }

    private func recognizers(_ layers: [Layer], tap: LayerTap = .nothing) -> [any KeyRecognizer] {
        LayerSettings(layers: layers, holdTime: 0.2, decision: .onRelease).recognizers()
    }

    private func spaceLayer(_ remaps: [LayerRemap]) -> Layer { Layer(key: "space", tap: .nothing, remaps: remaps) }

    private func run(_ remaps: [LayerRemap]) -> Run { Run(arbiter: KeyArbiter(recognizers: recognizers([spaceLayer(remaps)]))) }

    /// Space held, X pressed and let go: the layer is on. The time is 1.0 to 1.10.
    private func layerOn(_ r: inout Run) {
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(x, at: 1.03))
        _ = r.send(.up(x, at: 1.06))
    }

    /// What a decision says, as codes with d (down) and u (up), the way the world sees it.
    private func said(_ decision: KeyDecision) -> String {
        func tokens(_ events: [KeyEvent]) -> String { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }.joined(separator: " ") }
        switch decision {
        case .pass: return "pass"
        case .swallow: return "swallow"
        case .replace(let events): return "replace " + tokens(events)
        case .passAfter(let events, _): return "passAfter " + tokens(events)
        }
    }

    private func tokens(_ events: [KeyEvent]) -> String { events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }.joined(separator: " ") }

    private let twoToLeft = [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "left")]

    // MARK: Two physical keys, one target

    func testTwoKeysOnOneTargetPutItDownOnceAndLetGoWhenTheLastComesUp_firstFirst() {
        var r = run(twoToLeft)
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        XCTAssertEqual(said(r.send(.down(j, at: 1.12))), "swallow", "the target is down: no second down")
        XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "swallow", "j still holds it: it stays down")
        XCTAssertEqual(r.world.down, [left])
        XCTAssertEqual(said(r.send(.up(j, at: 1.16))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testTwoKeysOnOneTargetPutItDownOnceAndLetGoWhenTheLastComesUp_lastFirst() {
        var r = run(twoToLeft)
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        XCTAssertEqual(said(r.send(.down(j, at: 1.12))), "swallow")
        XCTAssertEqual(said(r.send(.up(j, at: 1.14))), "swallow")
        XCTAssertEqual(r.world.down, [left], "h still holds it")
        XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
        // Both are free again: a new press puts the target down again.
        XCTAssertEqual(said(r.send(.down(j, at: 1.20))), "replace 123d")
        XCTAssertEqual(said(r.send(.up(j, at: 1.22))), "replace 123u")
    }

    func testTwoKeysOnOneTargetAnEndWhileBothAreDownLetsGoOnce() {
        var r = run(twoToLeft)
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(j, at: 1.12))
        XCTAssertEqual(tokens(r.end()), "123u")
        XCTAssertTrue(r.world.down.isEmpty)
        // After the end both ups go on as typed (an orphan up is harmless), and nothing is counted any more.
        XCTAssertEqual(said(r.send(.up(h, at: 1.20))), "pass")
        XCTAssertEqual(said(r.send(.up(j, at: 1.21))), "pass")
        XCTAssertEqual(said(r.send(.down(h, at: 1.30))), "pass", "no layer after an end")
    }

    // MARK: The target typed itself

    func testTheTargetTypedItselfWhileAMappedKeyHoldsIt_mappedLetGoFirst() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        XCTAssertEqual(said(r.send(.down(left, at: 1.12))), "pass", "the key's own press goes on")
        XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "swallow", "the key typed itself still holds it")
        XCTAssertEqual(r.world.down, [left])
        XCTAssertEqual(said(r.send(.up(left, at: 1.16))), "pass")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testTheTargetTypedItselfWhileAMappedKeyHoldsIt_typedLetGoFirst() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(left, at: 1.12))
        XCTAssertEqual(said(r.send(.up(left, at: 1.14))), "swallow", "the mapped key still holds it")
        XCTAssertEqual(r.world.down, [left])
        XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testTheTargetTypedItselfFirstThenAMappedKey_bothOrders() {
        for mappedFirst in [true, false] {
            var r = run([LayerRemap(from: "h", to: "left")])
            layerOn(&r)
            XCTAssertEqual(said(r.send(.down(left, at: 1.10))), "pass")
            XCTAssertEqual(said(r.send(.down(h, at: 1.12))), "swallow", "it is down already: nothing is put down again")
            if mappedFirst {
                XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "swallow", "the key typed itself holds it")
                XCTAssertEqual(r.world.down, [left])
                XCTAssertEqual(said(r.send(.up(left, at: 1.16))), "pass")
            } else {
                XCTAssertEqual(said(r.send(.up(left, at: 1.14))), "swallow", "the mapped key holds it")
                XCTAssertEqual(r.world.down, [left])
                XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "replace 123u")
            }
            XCTAssertTrue(r.world.down.isEmpty, "mappedFirst \(mappedFirst)")
        }
    }

    func testTheTargetTypedItselfAcrossAnEnd() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(left, at: 1.12))
        _ = r.send(.up(left, at: 1.14))  // swallowed: the mapped key holds it, so the engine does from now on
        XCTAssertEqual(r.arbiter.heldCodes, [left])
        XCTAssertEqual(tokens(r.end()), "123u", "the end lets the target go once, though its own up was swallowed")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertEqual(said(r.send(.up(h, at: 1.30))), "pass")
    }

    func testTheTargetTypedItselfDownAcrossAnEndThenItsUpGoesOn() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(left, at: 1.12))
        XCTAssertEqual(tokens(r.end()), "123u")
        XCTAssertEqual(said(r.send(.up(left, at: 1.30))), "pass", "an orphan up goes on as typed")
    }

    // MARK: Two layers at once

    private func twoLayers() -> Run {
        let a = Layer(key: "space", tap: .nothing, remaps: [LayerRemap(from: "h", to: "left"), LayerRemap(from: "j", to: "down")])
        let b = Layer(key: "tab", tap: .nothing, remaps: [LayerRemap(from: "h", to: "right"), LayerRemap(from: "k", to: "up")])
        return Run(arbiter: KeyArbiter(recognizers: recognizers([a, b])))
    }

    /// Space held and on; then Tab held and on (X pressed and let go each time).
    private func bothOn(_ r: inout Run) {
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.down(x, at: 1.02))
        _ = r.send(.up(x, at: 1.04))
        _ = r.send(.down(tab, at: 1.06))
        _ = r.send(.down(x, at: 1.08))
        _ = r.send(.up(x, at: 1.10))
    }

    func testTwoLayersOnAtOnceEachMapsItsKeysAndTheOlderWinsAKeyBothMap() {
        var r = twoLayers()
        bothOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.20))), "replace 123d", "both map h: the layer turned on first wins")
        XCTAssertEqual(said(r.send(.down(j, at: 1.21))), "replace 125d", "only the first layer maps j")
        XCTAssertEqual(said(r.send(.down(k, at: 1.22))), "replace 126d", "only the second layer maps k")
        XCTAssertEqual(r.world.down, [left, down, 126])
        XCTAssertEqual(said(r.send(.up(k, at: 1.30))), "replace 126u")
        XCTAssertEqual(said(r.send(.up(j, at: 1.31))), "replace 125u")
        XCTAssertEqual(said(r.send(.up(h, at: 1.32))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testTwoLayersEitherLetGoFirstTheMappedKeysStillComeUp() {
        for firstLetGo in [space, tab] {
            var r = twoLayers()
            bothOn(&r)
            _ = r.send(.down(h, at: 1.20))
            _ = r.send(.down(k, at: 1.21))
            _ = r.send(.up(firstLetGo, at: 1.25))
            _ = r.timeUp(1.30)
            XCTAssertEqual(r.world.down, [left, 126], "a mapped key stays down until its own up, the layer being gone")
            XCTAssertEqual(said(r.send(.up(h, at: 1.35))), "replace 123u")
            XCTAssertEqual(said(r.send(.up(k, at: 1.36))), "replace 126u")
            let other = firstLetGo == space ? tab : space
            _ = r.send(.up(other, at: 1.40))
            XCTAssertTrue(r.world.down.isEmpty, "first let go: \(firstLetGo)")
            XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
        }
    }

    func testTwoLayersAnEndWithKeysOfBothDownLetsGoOfAll() {
        var r = twoLayers()
        bothOn(&r)
        _ = r.send(.down(j, at: 1.20))
        _ = r.send(.down(k, at: 1.21))
        XCTAssertEqual(Set(r.arbiter.heldCodes), [down, 126])
        let posts = r.end()
        XCTAssertEqual(Set(posts.map(\.code)), [down, 126])
        XCTAssertEqual(posts.count, 2, "once each")
        XCTAssertTrue(posts.allSatisfy { $0.isDown == false })
        XCTAssertTrue(r.world.down.isEmpty)
    }

    // MARK: The user's own modifiers and the output's

    private let commandLeft: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]
    private let shiftLeft: KeyFlags = [.shift, KeyFlags(rawValue: 0x2)]

    private func commandRun() -> Run { run([LayerRemap(from: "2", to: "3", modifiers: [.cmd])]) }

    func testTheSameModifierHeldByTheUserStaysDown() {
        var r = commandRun()
        // The layer is on first (a layer key pressed with Command already down is a shortcut and never waits), then the user's Command.
        layerOn(&r)
        _ = r.send(KeyEvent(code: 55, kind: .flagsChanged, flags: commandLeft, time: 1.08))
        let press = r.send(.down(19, at: 1.10, flags: commandLeft))
        guard case .replace(let events) = press else { return XCTFail(said(press)) }
        XCTAssertEqual(tokens(events), "20d", "the user's Command is down: not put down, and above all not let go")
        XCTAssertTrue(events[0].flags.contains(.command))
        let release = r.send(.up(19, at: 1.14, flags: commandLeft))
        guard case .replace(let ups) = release else { return XCTFail(said(release)) }
        XCTAssertEqual(tokens(ups), "20u")
        XCTAssertTrue(ups[0].flags.contains(.command), "the user still holds Command")
        XCTAssertFalse(r.world.log.contains { $0.code == 55 && $0.isDown == false }, "no Command up was posted: the user's stays down")
    }

    func testADifferentModifierHeldByTheUserIsKeptAndTheOutputOneIsAddedAndLetGo() {
        var r = commandRun()
        _ = r.send(.down(space, at: 1.00, flags: shiftLeft))
        _ = r.send(.down(x, at: 1.03, flags: shiftLeft))
        _ = r.send(.up(x, at: 1.06, flags: shiftLeft))
        let press = r.send(.down(19, at: 1.10, flags: shiftLeft))
        guard case .replace(let events) = press else { return XCTFail(said(press)) }
        XCTAssertEqual(tokens(events), "55d 20d 55u")
        XCTAssertTrue(events[0].flags.contains(.shift) && events[0].flags.contains(.command))
        XCTAssertTrue(events[1].flags.contains(.shift) && events[1].flags.contains(.command), "the key has both")
        XCTAssertTrue(events[2].flags.contains(.shift), "Shift, the user's, is still there after Command goes")
        XCTAssertFalse(events[2].flags.contains(.command))
        let release = r.send(.up(19, at: 1.14, flags: shiftLeft))
        guard case .replace(let ups) = release else { return XCTFail(said(release)) }
        XCTAssertEqual(tokens(ups), "20u")
        XCTAssertTrue(ups[0].flags.contains(.shift))
        XCTAssertFalse(ups[0].flags.contains(.command))
    }

    // MARK: Ups and repeats of the output

    func testTheUpOfAKeyWithModifiersIsTheKeyAlone() {
        var r = commandRun()
        layerOn(&r)
        let press = r.send(.down(19, at: 1.10))
        guard case .replace(let events) = press else { return XCTFail(said(press)) }
        XCTAssertEqual(tokens(events), "55d 20d 55u")
        let rep = r.send(.down(19, at: 1.20, isRepeat: true))
        guard case .replace(let repeated) = rep else { return XCTFail(said(rep)) }
        XCTAssertEqual(tokens(repeated), "20d", "a repeat is the key alone, with the modifier in its flags")
        XCTAssertTrue(repeated[0].flags.contains(.command))
        XCTAssertTrue(repeated[0].isRepeat)
        let up = r.send(.up(19, at: 1.30))
        guard case .replace(let ups) = up else { return XCTFail(said(up)) }
        XCTAssertEqual(tokens(ups), "20u")
        XCTAssertEqual(r.world.log.filter { $0.code == 55 }.count, 2, "one Command tap for one press")
    }

    func testTheSourceKeysOwnFlagsAreNotPassedOn() {
        // An arrow key carries Fn and the keypad flag; the key it is turned into must not (Fn+letter is a shortcut).
        let up = KeyFlags.function.union(.numericPad)
        var r = run([LayerRemap(from: "left", to: "h"), LayerRemap(from: "f1", to: "a")])
        layerOn(&r)
        let press = r.send(.down(left, at: 1.10, flags: up))
        guard case .replace(let events) = press else { return XCTFail(said(press)) }
        XCTAssertEqual(events.map(\.code), [h])
        XCTAssertFalse(events[0].flags.contains(.function))
        XCTAssertFalse(events[0].flags.contains(.numericPad))
        let f1 = r.send(.down(122, at: 1.20, flags: .function))
        guard case .replace(let a) = f1 else { return XCTFail(said(f1)) }
        XCTAssertFalse(a[0].flags.contains(.function))
    }

    func testTheUsersOwnFnIsKept() {
        var r = run([LayerRemap(from: "f1", to: "a")])
        layerOn(&r)
        _ = r.send(KeyEvent(code: 63, kind: .flagsChanged, flags: .function, time: 1.08))
        let press = r.send(.down(122, at: 1.10, flags: .function))
        guard case .replace(let events) = press else { return XCTFail(said(press)) }
        XCTAssertTrue(events[0].flags.contains(.function), "the user holds Fn himself")
    }

    // MARK: A code has one fate until its last up (another keyboard)

    func testASecondKeyboardPressingAMappedKeyAfterTheLayerIsGoneDoesNotOrphanIt() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        _ = r.send(.up(space, at: 1.12))
        // Keyboard 2 presses H: counted, shows nothing, never a new fate.
        XCTAssertEqual(said(r.send(.down(h, at: 1.14))), "swallow")
        XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "swallow")
        XCTAssertEqual(r.world.down, [left], "the first keyboard still holds it")
        XCTAssertEqual(said(r.send(.up(h, at: 1.18))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
        XCTAssertEqual(said(r.send(.down(h, at: 1.30))), "pass", "a normal press afterwards is a normal press")
        XCTAssertEqual(said(r.send(.up(h, at: 1.32))), "pass")
    }

    func testASecondKeyboardPressingAMappedKeyWhileAnotherLayerMapsItElsewhere() {
        var r = twoLayers()
        bothOn(&r)
        _ = r.send(.down(h, at: 1.20))  // left, by the first layer
        _ = r.send(.up(space, at: 1.22))
        XCTAssertEqual(said(r.send(.down(h, at: 1.24))), "swallow", "not turned again, by the second layer, into Right")
        XCTAssertEqual(said(r.send(.up(h, at: 1.26))), "swallow")
        XCTAssertEqual(said(r.send(.up(h, at: 1.28))), "replace 123u")
        XCTAssertFalse(r.world.log.contains { $0.code == right })
        XCTAssertEqual(r.world.down.isEmpty, true)
    }

    func testTheCountIsForgottenByAnEndSoTheNextNormalPressDoesNotVanish() {
        // The up of a first press was lost (a blind gap); the engine ends everything when the tap goes blind: nothing counted survives.
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(h, at: 1.12))  // counted
        XCTAssertEqual(tokens(r.end()), "123u")
        XCTAssertEqual(said(r.send(.down(h, at: 2.00))), "pass", "the next press is typed, not swallowed as an extra")
        XCTAssertEqual(said(r.send(.up(h, at: 2.02))), "pass")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testAKeyboardsSecondPressOfAReplacedOrSwallowedCodeIsCountedToo() {
        // A recognizer's own consumed key (a tap-hold key held: its press is replaced) keeps its fate against another keyboard.
        let hyper = KeyTest.hyper(tap: .nothing)
        var r = Run(arbiter: KeyArbiter(recognizers: [hyper]))
        _ = r.send(.down(KeyTest.hyperKey, at: 1.00))
        _ = r.send(.down(x, at: 1.05))
        _ = r.send(.up(x, at: 1.08))
        _ = r.send(.down(KeyTest.hyperKey, at: 1.10))
        _ = r.send(.up(KeyTest.hyperKey, at: 1.12))
        XCTAssertFalse(r.world.down.isEmpty, "the first keyboard still holds the key: the hyper modifiers stay")
        _ = r.send(.up(KeyTest.hyperKey, at: 1.14))
        XCTAssertTrue(r.world.down.isEmpty)
    }

    // MARK: Layer key held alone

    func testALayerKeyHeldAlonePastTheHoldTimeThenAMappedKeyThenNothing() {
        var r = run([LayerRemap(from: "h", to: "left")])
        XCTAssertEqual(said(r.send(.down(space, at: 1.00))), "swallow")
        XCTAssertEqual(tokens(r.timeUp(1.25)), "", "the layer is on after the hold time; nothing is typed")
        XCTAssertEqual(said(r.send(.down(h, at: 1.30))), "replace 123d")
        XCTAssertEqual(said(r.send(.up(h, at: 1.35))), "replace 123u")
        XCTAssertEqual(said(r.send(.up(space, at: 1.40))), "swallow", "the layer key's own up types nothing: it was a hold, not a tap")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
    }

    func testALayerKeyHeldAlonePastTheHoldTimeThenLetGoDoesNotTap() {
        var r = Run(arbiter: KeyArbiter(recognizers: recognizers([Layer(key: "space", tap: .escape, remaps: [LayerRemap(from: "h", to: "left")])])))
        _ = r.send(.down(space, at: 1.00))
        _ = r.timeUp(1.25)
        XCTAssertEqual(said(r.send(.up(space, at: 1.40))), "swallow", "held past the hold time: no Escape")
        XCTAssertTrue(r.world.log.isEmpty)
    }

    // MARK: Two keyboards and the layer key while it waits

    func testASecondKeyboardPressingTheLayerKeyWhileItStillWaits() {
        var r = run([LayerRemap(from: "h", to: "left")])
        XCTAssertEqual(said(r.send(.down(space, at: 1.00))), "swallow")
        XCTAssertEqual(said(r.send(.down(space, at: 1.04))), "swallow", "keyboard 2: the layer key again, still waiting")
        XCTAssertEqual(said(r.send(.down(h, at: 1.06))), "swallow")
        let up = r.send(.up(h, at: 1.08))
        XCTAssertTrue(said(up).hasPrefix("replace 123d"), said(up))
        _ = r.send(.up(space, at: 1.12))
        _ = r.send(.up(space, at: 1.14))
        _ = r.timeUp(2.0)
        _ = r.send(.up(space, at: 1.16))
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
    }

    func testTwoKeyboardsOnOneMappedKeyTheTargetStaysUntilTheLastUp() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        XCTAssertEqual(said(r.send(.down(h, at: 1.12))), "swallow")
        XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "swallow")
        XCTAssertEqual(r.world.down, [left])
        XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    // MARK: The layer is switched off by a conflict while a mapped key is down

    func testConfigureToNothingWhileAMappedKeyIsDownLetsGoOnce() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        let posts = r.arbiter.configure([])
        r.world.receive(posts)
        XCTAssertEqual(tokens(posts), "123u")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertEqual(said(r.send(.up(h, at: 1.20))), "pass")
    }

    // MARK: Translations

    /// Every message of a layer problem, every reason, in every language: found, with its placeholders filled, and not English.
    func testEveryLayerProblemMessageIsTranslated() {
        let reasons: [LayerProblem.Reason] = [.unknownKey, .notOrdinaryKey, .keyRemapped, .usedByHyperOrSuper, .usedByTapHold, .duplicateKey,
                                              .noRemaps, .remapUnknownKey, .remapKeyInUse, .remapKeyRemapped, .remapDuplicate]
        for reason in reasons {
            let problem = LayerProblem(layerKey: "space", remapKey: "h", reason: reason)
            let english = Loc.$override.withValue("en") { problem.message }
            XCTAssertFalse(english.contains("%"), "\(reason): \(english)")
            for language in ["de", "fr", "uk", "pl", "es", "ru"] {
                let text = Loc.$override.withValue(language) { problem.message }
                XCTAssertNotEqual(text, english, "\(reason) is not translated to \(language)")
                XCTAssertFalse(text.contains("%"), "\(reason) \(language): \(text)")
            }
        }
    }

    /// The Ukrainian word for a remap is "перепризначення", never the Russian "переназначення" (a slip that happened twice).
    func testNoUkrainianStringOfEitherCatalogUsesTheRussianWordForARemap() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = kit.deletingLastPathComponent()
        for path in ["Kit/Sources/DexterityCore/Resources/Localizable.xcstrings", "App/Resources/Localizable.xcstrings"] {
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            let catalog = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
            var checked = 0
            for (key, entry) in strings {
                let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
                guard let unit = localizations["uk"]?["stringUnit"] as? [String: Any], let value = unit["value"] as? String else { continue }
                checked += 1
                XCTAssertFalse(value.lowercased().contains("переназнач"), "uk text of \(key): \(value)")
            }
            XCTAssertGreaterThan(checked, 10, path)
        }
    }
}

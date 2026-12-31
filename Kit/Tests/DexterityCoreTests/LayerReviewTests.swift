import XCTest
@testable import DexterityCore

/// Layers (#107), the cases of the review of PR #126: keys that share a target, a target typed itself, two layers at once, the user's
/// own modifiers, two keyboards, a layer key held alone, and the flags and ups of the output. Hand-written timelines. Space (49) and
/// Tab (48) hold layers; H (4) J (38) K (40) X (7); Left 123, Right 124, Down 125; 2 (19) is Command-3 (20).
/// Rules these tests fix (ADR-0052 point 3):
/// - every press of a mapped key posts its target's down and every up its up, whatever else holds the target: it may come up early,
///   it never stays down;
/// - a new press of a key whose old press is still open (another keyboard, an up that never came) closes the old one first and is
///   decided fresh; nothing is counted, for a layer key neither;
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

    // MARK: Two physical keys, one target (every press posts the target's down, every up its up)

    func testTwoKeysOnOneTargetEachPostsItsOwnDownAndUp_firstFirst() {
        var r = run(twoToLeft)
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        XCTAssertEqual(said(r.send(.down(j, at: 1.12))), "replace 123d")
        XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "replace 123u", "the target comes up early: harmless, and nothing is counted")
        XCTAssertEqual(said(r.send(.up(j, at: 1.16))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
    }

    func testTwoKeysOnOneTargetARepeatAfterAnEarlyUpPutsItDownAgainAndTheSourcesUpLetsGo() {
        var r = run(twoToLeft)
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(j, at: 1.12))
        _ = r.send(.up(h, at: 1.14))
        XCTAssertTrue(r.world.down.isEmpty)
        // j is still held and repeats: the target goes down again, and it is a key Dexterity holds.
        XCTAssertEqual(said(r.send(.down(j, at: 1.20, isRepeat: true))), "replace 123d")
        XCTAssertEqual(r.arbiter.heldCodes, [left])
        XCTAssertEqual(tokens(r.end()), "123u", "an end lets it go")
        XCTAssertTrue(r.world.down.isEmpty)
        // And without an end: the source's own up lets it go.
        var q = run(twoToLeft)
        layerOn(&q)
        _ = q.send(.down(h, at: 1.10)); _ = q.send(.down(j, at: 1.12)); _ = q.send(.up(h, at: 1.14))
        _ = q.send(.down(j, at: 1.20, isRepeat: true))
        XCTAssertEqual(said(q.send(.up(j, at: 1.30))), "replace 123u")
        XCTAssertTrue(q.world.down.isEmpty)
        XCTAssertTrue(q.arbiter.heldCodes.isEmpty)
    }

    func testTwoKeysOnOneTargetAnEndWhileBothAreDownLetsGoOnce() {
        var r = run(twoToLeft)
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(j, at: 1.12))
        XCTAssertEqual(tokens(r.end()), "123u")
        XCTAssertTrue(r.world.down.isEmpty)
        // After the end both ups go on as typed (an orphan up is harmless), and no layer is on.
        XCTAssertEqual(said(r.send(.up(h, at: 1.20))), "pass")
        XCTAssertEqual(said(r.send(.up(j, at: 1.21))), "pass")
        XCTAssertEqual(said(r.send(.down(h, at: 1.30))), "pass", "no layer after an end")
    }

    // MARK: The target typed itself (it owes nothing to the mapped key, and the mapped key owes nothing to it)

    func testTheTargetTypedItselfAndAMappedKeyBothOrders() {
        for typedFirst in [true, false] {
            var r = run([LayerRemap(from: "h", to: "left")])
            layerOn(&r)
            if typedFirst {
                XCTAssertEqual(said(r.send(.down(left, at: 1.10))), "pass")
                XCTAssertEqual(said(r.send(.down(h, at: 1.12))), "replace 123d", "the mapped press posts its own down")
            } else {
                XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
                XCTAssertEqual(said(r.send(.down(left, at: 1.12))), "pass")
            }
            XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "replace 123u", "the mapped key lets go of the target")
            XCTAssertEqual(said(r.send(.up(left, at: 1.16))), "pass", "the typed key's up goes as typed")
            XCTAssertTrue(r.world.down.isEmpty, "typedFirst \(typedFirst)")
            XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
        }
    }

    func testTheTargetTypedItselfAcrossAnEnd() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.down(left, at: 1.12))
        XCTAssertEqual(tokens(r.end()), "123u", "the end lets the target go once")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertEqual(said(r.send(.up(left, at: 1.30))), "pass", "an orphan up goes on as typed")
        XCTAssertEqual(said(r.send(.up(h, at: 1.31))), "pass")
    }

    func testAStaleTypedRecordOfTheTargetChangesNothing() {
        // The target was typed and its up never came (a blind interval with nothing for the engine to end): the layer still works.
        var r = run([LayerRemap(from: "h", to: "left")])
        XCTAssertEqual(said(r.send(.down(left, at: 0.50))), "pass")
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d", "the target's down is posted whatever else was typed")
        XCTAssertEqual(said(r.send(.down(h, at: 1.15, isRepeat: true))), "replace 123d")
        XCTAssertEqual(said(r.send(.up(h, at: 1.20))), "replace 123u", "and its up")
        XCTAssertEqual(r.arbiter.heldCodes, [])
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

    // MARK: A new press closes the old one first (another keyboard, or an up that never came)

    func testAPressOfAMappedKeyAgainClosesTheOldPressAndIsDecidedFresh() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.up(space, at: 1.12))
        // Keyboard 2 presses H. The layer is gone: the old press is let go (what its up would have posted), then H is a fresh press.
        let press = r.send(.down(h, at: 1.14))
        XCTAssertEqual(said(press), "replace 123u 4d")
        XCTAssertEqual(r.world.down, [h])
        // The other keyboard's up finds no fate and goes on as typed; the second is an orphan up, harmless.
        XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "pass")
        XCTAssertEqual(said(r.send(.up(h, at: 1.18))), "pass")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
    }

    func testAPressOfAMappedKeyWhileAnotherLayerMapsItElsewhere() {
        var r = twoLayers()
        bothOn(&r)
        _ = r.send(.down(h, at: 1.20))  // left, by the first layer
        _ = r.send(.up(space, at: 1.22))
        XCTAssertEqual(said(r.send(.down(h, at: 1.24))), "replace 123u 124d", "closed, then turned into Right by the second layer")
        XCTAssertEqual(said(r.send(.up(h, at: 1.26))), "replace 124u")
        XCTAssertEqual(said(r.send(.up(h, at: 1.28))), "pass", "an orphan up")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testALostUpOfAMappedKeyHealsAtTheNextPressOfIt() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))   // its up is never delivered
        _ = r.send(.up(space, at: 1.15))
        XCTAssertEqual(r.world.down, [left])
        XCTAssertEqual(said(r.send(.down(h, at: 2.00))), "replace 123u 4d", "the next press lets the old one go and types")
        XCTAssertEqual(said(r.send(.up(h, at: 2.05))), "pass")
        XCTAssertTrue(r.world.down.isEmpty)
        // Pressed and let go once more: nothing is left of it, and the key types as ever.
        XCTAssertEqual(said(r.send(.down(h, at: 3.00))), "pass")
        XCTAssertEqual(said(r.send(.up(h, at: 3.05))), "pass")
    }

    func testAStaleTypedRecordOfTheSourceKeyDoesNotSkipTheLayer() {
        // H was typed and its up never came: the record says "typed". With the layer on, the next press is still mapped (and the old
        // press is let go as typed first).
        var r = run([LayerRemap(from: "h", to: "left")])
        XCTAssertEqual(said(r.send(.down(h, at: 0.50))), "pass")
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 4u 123d")
        XCTAssertEqual(said(r.send(.up(h, at: 1.20))), "replace 123u")
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testALostUpOfTheLayerKeyHealsAtItsNextPress() {
        var r = run([LayerRemap(from: "h", to: "left")])
        _ = r.send(.down(space, at: 1.00))
        _ = r.timeUp(1.25)                       // the layer is on; Space's up never comes
        XCTAssertEqual(said(r.send(.down(h, at: 1.30))), "replace 123d")
        _ = r.send(.up(h, at: 1.35))
        _ = r.send(.down(space, at: 5.00))       // the next press closes the old one
        _ = r.send(.up(space, at: 5.05))
        XCTAssertEqual(said(r.send(.down(h, at: 5.20))), "pass", "the layer is off: H types again")
        XCTAssertEqual(said(r.send(.up(h, at: 5.25))), "pass")
        XCTAssertTrue(r.arbiter.isIdle)
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testALostUpOfASwallowedOrReplacedChordKeyHealsAtItsNextPress() {
        // Both keys of a chord are swallowed; the ups never come. Pressed again, each types.
        let chord = ChordRecognizer(first: 13, second: h, window: 0.1, trigger: .chord("w", "h"))
        var r = Run(arbiter: KeyArbiter(recognizers: [chord]))
        _ = r.send(.down(13, at: 1.00))
        _ = r.send(.down(h, at: 1.02))
        XCTAssertEqual(r.arbiter.takeTriggers(), [.chord("w", "h")])
        _ = r.send(.down(h, at: 3.00))
        _ = r.timeUp(3.5)
        XCTAssertEqual(r.world.down, [h])
        XCTAssertEqual(said(r.send(.up(h, at: 3.60))), "pass", "its own up follows its own down, not the old press")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
    }

    func testAPressAgainOfAKeyWithAReleaseOfItsOwnPostsThatReleaseFirst() {
        // The test recognizer's hold posts Command down with a release and carries nothing: a `.replaced` fate that is no hold.
        var r = Run(arbiter: KeyArbiter(recognizers: [KeyTest.TapOrHold()]))
        _ = r.send(.down(KeyTest.tapKey, at: 1.00))
        _ = r.send(.down(9, at: 1.05))
        _ = r.send(.up(9, at: 1.08))
        XCTAssertEqual(r.world.down, [KeyTest.command])
        _ = r.send(.down(KeyTest.tapKey, at: 3.00))   // its up never came
        XCTAssertFalse(r.world.down.contains(KeyTest.command), "the old press let Command go before the new one is decided")
        _ = r.send(.up(KeyTest.tapKey, at: 3.05))
        _ = r.timeUp(4.0)
        XCTAssertTrue(r.world.down.isEmpty, "\(r.world.down.sorted())")
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
    }

    func testAnAppliedMatchClosesTheOldPressOfAConsumedKeyBeforeItsOutput() {
        // Keyboard 1: H mapped to Left, layer gone, H still down. Keyboard 2: a chord rule on W + H consumes the new H press.
        let chord = ChordRecognizer(first: 13, second: h, window: 0.1, trigger: .chord("w", "h"))
        let recognizers = [chord] + self.recognizers([spaceLayer([LayerRemap(from: "h", to: "left")])])
        var r = Run(arbiter: KeyArbiter(recognizers: recognizers))
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        _ = r.send(.up(space, at: 1.12))
        XCTAssertEqual(r.world.down, [left])
        _ = r.send(.down(13, at: 1.20))
        _ = r.send(.down(h, at: 1.22))
        XCTAssertEqual(r.arbiter.takeTriggers(), [.chord("w", "h")], "the chord ran")
        XCTAssertTrue(r.world.down.isEmpty, "Left was let go with the old press, never left down")
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
        XCTAssertEqual(said(r.send(.up(h, at: 1.30))), "swallow", "the chord's own press")
    }

    func testAnAppliedMatchLetsGoOfATypedPressWhoseUpWasLostBeforeItConsumesTheKey() {
        // H was typed (no recognizer needed it) and its up never came; a chord rule on W + H then consumes a new press of H.
        let chord = ChordRecognizer(first: 13, second: h, window: 0.1, trigger: .chord("w", "h"))
        var r = Run(arbiter: KeyArbiter(recognizers: [chord]))
        XCTAssertEqual(said(r.send(.down(h, at: 0.50), canWait: false)), "pass", "typed while nothing may wait; its up is lost")
        XCTAssertEqual(r.world.down, [h])
        _ = r.send(.down(13, at: 1.20))
        _ = r.send(.down(h, at: 1.22))
        XCTAssertEqual(r.arbiter.takeTriggers(), [.chord("w", "h")], "the chord ran")
        XCTAssertTrue(r.world.down.isEmpty, "the old press of H was let go, not left down for good: \(r.world.down.sorted())")
    }

    func testTheRepeatsOfAMappedKeyStaySwallowedAfterAnEndInsteadOfTypingTheSourceKey() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        _ = r.send(.down(h, at: 1.10))
        XCTAssertEqual(r.world.down, [left])
        _ = r.end()
        XCTAssertTrue(r.world.down.isEmpty, "the end let Left go")
        XCTAssertEqual(said(r.send(.down(h, at: 1.4).repeating())), "swallow", "H held on: no stream of h after the end")
        XCTAssertEqual(said(r.send(.up(h, at: 1.5))), "pass", "its up goes on as typed, as ever")
        XCTAssertEqual(said(r.send(.down(h, at: 1.6).repeating())), "pass", "the guard ended with the up")
    }

    func testAnAppliedMatchReleasesAHoldItConsumesAPressOf() {
        // The layer is on (Space holds it). Keyboard 2 types a chord W + Space: the match consumes the Space press, which a hold has.
        // The hold is released properly, never overwritten and left behind: no layer is on afterwards, nothing is held.
        let chord = ChordRecognizer(first: 13, second: space, window: 0.2, trigger: .chord("w", "space"))
        var r = Run(arbiter: KeyArbiter(recognizers: [chord] + recognizers([spaceLayer([LayerRemap(from: "h", to: "left")])])))
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.08))), "replace 123d")
        _ = r.send(.up(h, at: 1.09))
        _ = r.send(.down(13, at: 1.10))
        _ = r.send(.down(space, at: 1.12))
        XCTAssertEqual(r.arbiter.takeTriggers(), [.chord("w", "space")])
        XCTAssertEqual(said(r.send(.down(h, at: 1.20))), "pass", "the hold was released with the match: H is no longer mapped")
        _ = r.send(.up(h, at: 1.22))
        _ = r.send(.up(space, at: 1.30))
        _ = r.send(.up(space, at: 1.32))
        _ = r.send(.up(13, at: 1.34))
        XCTAssertTrue(r.world.down.isEmpty, "nothing is left down: \(r.world.down.sorted())")
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
        XCTAssertTrue(r.arbiter.isIdle)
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

    // MARK: The user's modifier held before the layer key

    func testCommandHeldBeforeACapsLockLayerStillTurnsItOn() {
        // ⌘ down, Caps Lock (F19) down, H: ⌘←, never ⌘H.
        let caps = Layer(key: "capslock", tap: .nothing, remaps: [LayerRemap(from: "h", to: "left")])
        var r = Run(arbiter: KeyArbiter(recognizers: recognizers([caps])))
        let command: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]
        _ = r.send(KeyEvent(code: 55, kind: .flagsChanged, flags: command, time: 1.00))
        XCTAssertEqual(said(r.send(.down(80, at: 1.05, flags: command))), "swallow")
        _ = r.send(.down(h, at: 1.10, flags: command))
        let up = r.send(.up(h, at: 1.15, flags: command))
        XCTAssertEqual(said(up), "replace 123d 123u")
        if case .replace(let events) = up { XCTAssertTrue(events.allSatisfy { $0.flags.contains(.command) }) }
        _ = r.send(.up(80, at: 1.20, flags: command))
        _ = r.send(KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: 1.25))
        XCTAssertTrue(r.world.down.isEmpty)
    }

    func testCommandWithATypedLayerKeyStaysAShortcut() {
        var r = run([LayerRemap(from: "h", to: "left")])
        let command: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]
        XCTAssertEqual(said(r.send(.down(space, at: 1.05, flags: command))), "pass", "⌘Space is Spotlight, at once")
        XCTAssertEqual(said(r.send(.up(space, at: 1.10, flags: command))), "pass")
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

    func testTwoKeyboardsOnOneMappedKeyEachPressIsItsOwn() {
        var r = run([LayerRemap(from: "h", to: "left")])
        layerOn(&r)
        XCTAssertEqual(said(r.send(.down(h, at: 1.10))), "replace 123d")
        XCTAssertEqual(said(r.send(.down(h, at: 1.12))), "replace 123u 123d", "the second press closes the first, and is mapped again")
        XCTAssertEqual(said(r.send(.up(h, at: 1.14))), "replace 123u")
        XCTAssertEqual(said(r.send(.up(h, at: 1.16))), "pass", "the other keyboard's up: an orphan")
        XCTAssertTrue(r.world.down.isEmpty)
        XCTAssertTrue(r.arbiter.heldCodes.isEmpty)
    }

    // MARK: An end decides the ups that wait before it forgets any count

    func testAnEndWithTheUpsOfAKeyPressedOnTwoKeyboardsWaitingBehindAnotherKeyPostsNothingStray() {
        // Hyper is pressed on two keyboards (the second press closes the first, ADR-0050 point 7); Tab (a layer key) waits; both Hyper ups queue behind it; an end.
        let b = Layer(key: "tab", tap: .nothing, remaps: [LayerRemap(from: "j", to: "down")])
        var r = Run(arbiter: KeyArbiter(recognizers: [KeyTest.hyper(tap: .nothing)] + recognizers([b])))
        _ = r.send(.down(KeyTest.hyperKey, at: 1.00))
        _ = r.send(.down(9, at: 1.05))
        _ = r.send(.up(9, at: 1.08))
        _ = r.send(.down(KeyTest.hyperKey, at: 1.10))  // keyboard 2
        _ = r.send(.down(tab, at: 1.12))               // waits
        _ = r.send(.up(KeyTest.hyperKey, at: 1.14))
        _ = r.send(.up(KeyTest.hyperKey, at: 1.16))
        let posts = r.end()
        XCTAssertFalse(posts.contains { $0.code == KeyTest.hyperKey && $0.isDown == true }, "the second up is an orphan, nothing goes down: \(tokens(posts))")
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

    // MARK: Layers that work

    func testALayerWhoseRemapsAreAllRefusedIsDroppedAndInstallsNothing() {
        let settings = LayerSettings(layers: [Layer(key: "capslock", tap: .escape, remaps: [LayerRemap(from: "h", to: "left")]),
                                              Layer(key: "space", tap: .nothing, remaps: [LayerRemap(from: "j", to: "down")])])
        let tapHold = [KeyCodes.code(for: "h")!]
        let effective = settings.effective(remaps: [], holders: [], tapHold: tapHold)
        XCTAssertEqual(effective.layers.map(\.key), ["space"], "the Caps Lock layer has no remap that works: it is gone")
        XCTAssertEqual(effective.remaps, [], "so Caps Lock is not remapped to F19")
        XCTAssertEqual(effective.recognizers().count, 1)
        XCTAssertEqual(settings.problems(remaps: [], holders: [], tapHold: tapHold), [LayerProblem(layerKey: "capslock", reason: .noRemaps),
                        LayerProblem(layerKey: "capslock", remapKey: "h", reason: .remapKeyInUse)], "and the row of H says why")
    }

    func testADroppedLayerDoesNotReserveItsKeyForTheOthers() {
        // A layer on Tab whose only remap is refused (H is a tap-hold key) must not make Space's remap of Tab "in use".
        let settings = LayerSettings(layers: [Layer(key: "tab", tap: .nothing, remaps: [LayerRemap(from: "h", to: "left")]),
                                              Layer(key: "space", tap: .nothing, remaps: [LayerRemap(from: "tab", to: "left")])])
        let tapHold = [KeyCodes.code(for: "h")!]
        let effective = settings.effective(remaps: [], holders: [], tapHold: tapHold)
        XCTAssertEqual(effective.layers.map(\.key), ["space"])
        XCTAssertEqual(effective.layers[0].remaps, [LayerRemap(from: "tab", to: "left")])
        XCTAssertEqual(settings.problems(remaps: [], holders: [], tapHold: tapHold), [LayerProblem(layerKey: "tab", reason: .noRemaps),
                        LayerProblem(layerKey: "tab", remapKey: "h", reason: .remapKeyInUse)], "and the row of H says why")
    }

    // MARK: A roll that ends in a tap

    func testARollThatEndsInATapKeepsTheOrderOfWhatWasHeldBefore() {
        // Hyper held, the layer key pressed, Hyper let go, H pressed, the layer key let go: a roll, so a tap (Escape).
        let hyper = KeyTest.hyper(tap: .nothing)
        let tapLayer = Layer(key: "space", tap: .escape, remaps: [LayerRemap(from: "h", to: "left")])
        var r = Run(arbiter: KeyArbiter(recognizers: [hyper] + recognizers([tapLayer])))
        _ = r.send(.down(KeyTest.hyperKey, at: 0.50))
        _ = r.send(.down(x, at: 0.55))
        _ = r.send(.up(x, at: 0.58))
        XCTAssertFalse(r.arbiter.heldModifierFlags.isEmpty)
        _ = r.send(.down(space, at: 1.00))
        _ = r.send(.up(KeyTest.hyperKey, at: 1.02))
        _ = r.send(.down(h, at: 1.05))
        _ = r.send(.up(space, at: 1.08))
        _ = r.timeUp(2.0)
        let log = r.world.log
        let escapeDown = log.firstIndex { $0.code == 53 && $0.isDown == true }
        let lastModifierUp = log.lastIndex { $0.kind == .flagsChanged && $0.isDown == false }
        XCTAssertNotNil(escapeDown)
        if let escapeDown, let lastModifierUp { XCTAssertLessThan(lastModifierUp, escapeDown, "Hyper let go meanwhile has let go before Escape") }
        if let escapeDown { XCTAssertFalse(log[escapeDown].flags.contains(.command), "Escape does not carry Hyper") }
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

private extension KeyEvent {
    func repeating() -> KeyEvent { var copy = self; copy.isRepeat = true; return copy }
}

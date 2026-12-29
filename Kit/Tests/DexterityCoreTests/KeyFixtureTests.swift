import XCTest
@testable import DexterityCore

/// Hand-written key timelines (Fixtures/keys, ADR-0048): every one replays against the arbiter with the answer it says.
final class KeyFixtureTests: XCTestCase {
    private func recognizers(_ names: [String]) throws -> [any KeyRecognizer] {
        try names.map { name in
            switch name {
            case "tap-or-hold": return KeyTest.TapOrHold()
            case "double-press": return KeyTest.DoublePress()
            case "tap-hold": return TapHoldRecognizer(code: 4, modifiers: [.cmd], holdTime: 0.2, decision: .onRelease)
            case "tap-hold-press": return TapHoldRecognizer(code: 4, modifiers: [.cmd], holdTime: 0.2, decision: .onPress)
            case "chord": return ChordRecognizer(first: 6, second: 7, window: 0.05, trigger: .chord("j", "k"))
            case "double-press-key": return DoublePressRecognizer(code: 8, window: 0.3, trigger: .doublePress("escape"))
            case "layer": return KeyFixtureTests.layer(tap: .escape)
            case "layer-itself": return KeyFixtureTests.layer(tap: .itself)
            case "mouse": return KeyFixtureTests.mouseLayer(toggles: false)
            case "mouse-toggle": return KeyFixtureTests.mouseLayer(toggles: true)
            case "hyper": return KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: [])))
            case "hyper-nothing": return KeyTest.hyper(tap: .nothing)
            case "hyper-itself": return KeyTest.hyper(tap: .itself)
            case "super": return KeyTest.superKey(tap: .key(KeyCombo(key: "space", modifiers: [])))
            default: throw NSError(domain: "KeyFixtureTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown recognizer \(name)"])
            }
        }
    }

    /// A layer on the made-up key 12: key 13 becomes the left arrow (123), key 14 becomes Command-down-arrow (125 with Command).
    private static func layer(tap: LayerTap) -> LayerRecognizer {
        LayerRecognizer(code: 12, remaps: [13: LayerKey(code: 123), 14: LayerKey(code: 125, modifiers: [.cmd])], tap: tap,
                        holdTime: 0.2, decision: .onRelease)
    }

    /// Mouse keys (#114) on the same made-up key 12: 13 is the left button, 14 moves up. With `toggles` a tap switches it on, for 5 s.
    private static func mouseLayer(toggles: Bool) -> LayerRecognizer {
        LayerRecognizer(code: 12, remaps: [13: LayerKey(mouse: .leftClick), 14: LayerKey(mouse: .moveUp)], tap: toggles ? .nothing : .escape,
                        holdTime: 0.2, decision: .onRelease, toggles: toggles, offAfter: 5)
    }

    /// "+click -up": what began and ended of the mouse keys.
    private func worked(_ changes: [MouseKeyChange]) -> String {
        changes.compactMap {
            switch $0 {
            case .began(let target, _): return "+\(target.rawValue.dropFirst(6))"
            case .ended(let target, _): return "-\(target.rawValue.dropFirst(6))"
            case .modifiers: return nil
            }
        }.joined(separator: " ")
    }

    private func tokens(_ events: [KeyEvent]) -> String {
        events.map { "\($0.code)\($0.isDown == true ? "d" : "u")" }.joined(separator: " ")
    }

    /// "ctrl opt shift cmd": the general modifier flags, as the fixtures write them.
    private func words(_ flags: KeyFlags) -> String {
        [(KeyFlags.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd")]
            .filter { flags.contains($0.0) }.map(\.1).joined(separator: " ")
    }

    private func fixtureFiles() throws -> [URL] {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil), "no Fixtures folder")
        let folder = root.appendingPathComponent("keys")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".keys.jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty, "no key timelines: the test would pass without checking anything")
        return files
    }

    func testEveryTimelineIsAnsweredAsItSays() throws {
        for file in try fixtureFiles() {
            let name = file.lastPathComponent
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
            let header = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(lines.first).utf8)) as? [String: Any])
            let sequences = (header["sequences"] as? Bool) == true
                ? KeyPressSettings(sequenceTimeout: 1.0).sequenceSet(triggers: [SequenceTests.a, SequenceTests.b]) : SequenceSet.none
            // Modifiers pressed alone (#110): the header names the keys that have a rule; "fired" says which rule an event ran.
            let taps = try (header["modifierTaps"] as? [String] ?? []).map { name in
                let key = try XCTUnwrap(ModifierTapKey(rawValue: name))
                return ModifierTapWatcher(key: key, limit: 0.3, trigger: .modifierTap(key: key))
            }
            var arbiter = KeyArbiter(recognizers: try recognizers(try XCTUnwrap(header["recognizers"] as? [String])), sequences: sequences,
                                     modifierTaps: taps)
            arbiter.canFire = SequenceTests.noShortcuts
            var mouseQuiet = true
            arbiter.modifierTapMayFire = { _ in mouseQuiet }
            var world = KeyWorld()
            for (index, line) in lines.dropFirst().enumerated() {
                let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], "\(name) line \(index + 2)")
                let time = try XCTUnwrap(row["t"] as? Double)
                let expect = try XCTUnwrap(row["expect"] as? String)
                let kind = try XCTUnwrap(row["e"] as? String)
                let place = "\(name) line \(index + 2)"
                if kind == "timeUp" {
                    let posted = arbiter.timeUp(now: time)
                    world.receive(posted)
                    XCTAssertEqual(worked(arbiter.takeMouseChanges()), row["did"] as? String ?? "", "\(place): the mouse")
                    XCTAssertEqual("post \(tokens(posted))".trimmingCharacters(in: .whitespaces), expect, place)
                    continue
                }
                let code = UInt16(try XCTUnwrap(row["k"] as? Int))
                let event: KeyEvent
                switch kind {
                case "down": event = .down(code, at: time)
                case "repeat": event = .down(code, at: time, isRepeat: true)
                case "up": event = .up(code, at: time)
                // A change of a modifier key; "on" is what the keyboard shows after it (the key's own bits, or nothing).
                case "modifier":
                    let on = try XCTUnwrap(row["on"] as? Bool)
                    event = KeyEvent(code: code, kind: .flagsChanged, flags: on ? try XCTUnwrap(KeyFlags.flags(forModifierCode: code)) : [], time: time)
                default: return XCTFail("\(place): unknown event \(kind)")
                }
                mouseQuiet = row["mouse"] == nil
                let decision = arbiter.handle(event)
                if !taps.isEmpty {
                    let fired = arbiter.takeTriggers().compactMap { $0.modifierTapKey?.rawValue }.joined(separator: " ")
                    XCTAssertEqual(fired, row["fired"] as? String ?? "", "\(place): rules run")
                }
                world.apply(decision, to: event)
                XCTAssertEqual(worked(arbiter.takeMouseChanges()), row["did"] as? String ?? "", "\(place): the mouse")
                switch decision {
                case .pass: XCTAssertEqual(expect, "pass", place)
                case .swallow: XCTAssertEqual(expect, "swallow", place)
                case .replace(let events): XCTAssertEqual("replace \(tokens(events))", expect, place)
                case .passAfter(let events, let flags):
                    XCTAssertEqual("passAfter \(tokens(events))".trimmingCharacters(in: .whitespaces), expect, place)
                    XCTAssertEqual(words(flags), row["flags"] as? String, "\(place): the flags the event goes on with")
                }
            }
            XCTAssertTrue(arbiter.isIdle, "\(name): nothing waits or is held at the end")
            XCTAssertEqual(world.down, [], "\(name): no key is left down")
            XCTAssertEqual(world.kindViolations, [], "\(name): a modifier is never a plain key")
        }
    }

    func testNoTimelineNamesARealKeyOrText() throws {
        // Timelines are made of test codes only (ADR-0015): a number and a few words, never a character typed.
        for file in try fixtureFiles() {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
                XCTAssertTrue(Set(row.keys).isSubset(of: ["recognizers", "sequences", "modifierTaps", "t", "e", "k", "expect", "flags", "on", "fired", "mouse", "did"]), file.lastPathComponent)
            }
        }
    }
}

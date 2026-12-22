import XCTest
import DexterityCore
@testable import DexterityEngine

/// Random typing with Delete, the cursor, a layer, a tap-hold key, lost key-ups and keys typed while a text is inserted
/// (#109). The same keys go to an engine without snippets; a plain text oracle expands what reached its app and must end up
/// with the text of the engine that has them. The seed is logged and can be set with `MODEL_SEED`.
final class SnippetModelTests: XCTestCase {
    private let abbreviations: [(text: String, expansion: String, wordStart: Bool)] = [
        (";a", "[semi]", true), ("dd;", "[dd]", false), ("ah", "[ah]", true), ("f;", "[f]", true)
    ]

    /// Key code and what it types, as the made-up layout has it.
    private let keys: [(code: UInt16, characters: String)] = [
        (0, "a"), (2, "d"), (4, "h"), (3, "f"), (41, ";"), (49, " "), (51, ""), (123, "")
    ]

    private func harness(snippets: Bool) -> TypingHarness {
        let t = TypingHarness()
        for key in keys where !key.characters.isEmpty { TypingHarness.layout[key.code] = key.characters }
        t.execute(.saveLayers(settings: LayerSettings(layers: [Layer(key: "space", remaps: [LayerRemap(from: "h", to: "left")])], holdTime: 1)))
        t.execute(.saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "f", modifiers: .cmd, holdTime: 1)])))
        if snippets {
            for abbreviation in abbreviations {
                t.save(Snippet(abbreviation: abbreviation.text, text: abbreviation.expansion, wordStart: abbreviation.wordStart))
            }
        }
        t.front()
        return t
    }

    private enum Step { case down(Int), up(Int), lostUp(Int), wake }

    private func steps(_ random: inout some RandomNumberGenerator) -> [Step] {
        var steps: [Step] = []
        var down = Set<Int>()
        for _ in 0..<Int.random(in: 5...80, using: &random) {
            if Int.random(in: 0..<5, using: &random) == 0 { steps.append(.wake) }
            if let key = down.randomElement(using: &random), Int.random(in: 0..<10, using: &random) < 6 {
                down.remove(key)
                // A lost up, sometimes: never of the layer or the tap-hold key, whose lost up changes what both engines do at
                // their own times.
                steps.append(Int.random(in: 0..<12, using: &random) == 0 && key != 3 && key != 5 ? .lostUp(key) : .up(key))
            } else {
                let key = Int.random(in: 0..<keys.count, using: &random)
                if down.insert(key).inserted { steps.append(.down(key)) }
            }
        }
        for key in down.sorted() { steps.append(.up(key)) }
        return steps
    }

    private func play(_ steps: [Step], on t: TypingHarness) {
        for step in steps {
            switch step {
            case .down(let i): t.down(keys[i].code, i == 6 ? "\u{7f}" : keys[i].characters)
            case .up(let i): t.up(keys[i].code)
            case .lostUp: break
            case .wake: if t.system.takeWake() { t.wake() }
            }
        }
        t.settle()
    }

    private func expected(_ downs: [(code: Int64, characters: String, command: Bool)]) -> String {
        var before = "", after = ""
        var recent: [Character] = []
        var deletable = 0
        for (code, characters, command) in downs {
            if command {
                // A shortcut: the app inserts nothing, and nothing typed before it counts.
                recent = []
                deletable = 0
            } else if code == 51 {
                if !before.isEmpty { before.removeLast() }
                if deletable == 0 { recent = [] } else { recent.removeLast(); deletable -= 1 }
            } else if code == 123 {
                if !before.isEmpty { after = String(before.removeLast()) + after }
                recent = []
                deletable = 0
            } else {
                recent += characters
                deletable = min(deletable + 1, 32)
                let match = abbreviations.filter { abbreviation in
                    let n = abbreviation.text.count
                    guard recent.count >= n, String(recent.suffix(n)) == abbreviation.text else { return false }
                    guard abbreviation.wordStart, recent.count > n else { return true }
                    let previous = recent[recent.count - n - 1]
                    return !(previous.isLetter || previous.isNumber)
                }.max { $0.text.count < $1.text.count }
                if let match {
                    before.removeLast(min(before.count, match.text.count - 1))
                    before += match.expansion
                    recent = []
                    deletable = 0
                } else {
                    before += characters
                }
            }
        }
        return before + after
    }

    func testRandomTypingAgainstATextOracle() {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        let rounds = environment["MODEL_ROUNDS"].flatMap { Int($0) } ?? 150
        print("SnippetModelTests seed \(seed) rounds \(rounds)")
        var expansions = 0
        for round in 0..<rounds {
            var random = SeededRandom(seed: seed &+ UInt64(round))
            let steps = steps(&random)
            let plain = harness(snippets: false), t = harness(snippets: true)
            defer { plain.tearDown(); t.tearDown() }
            play(steps, on: plain)
            play(steps, on: t)
            let want = expected(plain.world.downs)
            expansions += want.filter { $0 == "[" }.count
            XCTAssertEqual(t.world.text, want, "MODEL_SEED=\(seed) round \(round): \(steps)")
            XCTAssertFalse(t.isInserting, "MODEL_SEED=\(seed) round \(round)")
            if t.world.text != want {
                let names = steps.map { step -> String in
                    switch step {
                    case .down(let i): return "d\(keys[i].code)"
                    case .up(let i): return "u\(keys[i].code)"
                    case .lostUp(let i): return "l\(keys[i].code)"
                    case .wake: return "W"
                    }
                }
                print(names.joined(separator: " "))
                print("plain", plain.world.downs.map { "\($0.code):\($0.characters)\($0.command ? "⌘" : "")" }.joined(separator: " "))
                print("typed", t.world.downs.map { "\($0.code):\($0.characters)" }.joined(separator: " "))
                return
            }
        }
        XCTAssertGreaterThan(expansions, rounds / 10, "the streams reach abbreviations")
    }
}

private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

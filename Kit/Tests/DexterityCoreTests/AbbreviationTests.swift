import XCTest
@testable import DexterityCore

/// The matcher of abbreviations (#109, ADR-0054): a position, never text. The oracles here keep text; the product may not.
final class AbbreviationTests: XCTestCase {
    private func run(_ patterns: [AbbreviationPattern], _ text: String, canRun: (Int) -> Bool = { _ in true }) -> [AbbreviationMatch] {
        var matcher = AbbreviationMatcher(patterns: patterns)
        var found: [AbbreviationMatch] = []
        for character in text {
            if let match = matcher.type(character, canRun: canRun) {
                found.append(match)
                matcher.forget()
            }
        }
        return found
    }

    func testTheLongestEndingAtOnePlaceWins() {
        let patterns = [AbbreviationPattern(text: "dr", wordStart: false), AbbreviationPattern(text: "addr", wordStart: false)]
        XCTAssertEqual(run(patterns, "addr"), [AbbreviationMatch(pattern: 1, delete: 3)])
        XCTAssertEqual(run(patterns, "addr", canRun: { $0 == 0 }), [AbbreviationMatch(pattern: 0, delete: 1)],
                       "the longer one cannot run, so it does not take part")
        XCTAssertEqual(run(patterns, "addr", canRun: { _ in false }), [])
    }

    func testTheStartOfAnotherFiresFirst() {
        let patterns = [AbbreviationPattern(text: ";a"), AbbreviationPattern(text: ";ab")]
        XCTAssertEqual(run(patterns, ";ab"), [AbbreviationMatch(pattern: 0, delete: 1)])
        XCTAssertEqual(run(patterns, ";ab", canRun: { $0 == 1 }), [AbbreviationMatch(pattern: 1, delete: 2)])
    }

    func testAWordStart() {
        let inside = [AbbreviationPattern(text: "brb", wordStart: false)]
        let start = [AbbreviationPattern(text: "brb")]
        XCTAssertEqual(run(start, "brb"), [AbbreviationMatch(pattern: 0, delete: 2)])
        XCTAssertEqual(run(start, "a brb"), [AbbreviationMatch(pattern: 0, delete: 2)])
        XCTAssertEqual(run(start, "(brb"), [AbbreviationMatch(pattern: 0, delete: 2)])
        XCTAssertEqual(run(start, "abrb"), [])
        XCTAssertEqual(run(start, "1brb"), [])
        XCTAssertEqual(run(start, "éabrb"), [])
        XCTAssertEqual(run(inside, "abrb"), [AbbreviationMatch(pattern: 0, delete: 2)])
        // The abbreviation's own characters decide inside it.
        XCTAssertEqual(run([AbbreviationPattern(text: "a;b")], "a;b"), [AbbreviationMatch(pattern: 0, delete: 2)])
        XCTAssertEqual(run([AbbreviationPattern(text: ";sig")], "x;sig"), [], "a word start means the character before the abbreviation")
    }

    func testCase() {
        XCTAssertEqual(run([AbbreviationPattern(text: ";Ab")], ";aB").count, 1)
        XCTAssertEqual(run([AbbreviationPattern(text: ";Ab", exactCase: true)], ";ab"), [])
        XCTAssertEqual(run([AbbreviationPattern(text: ";Ab", exactCase: true)], ";Ab").count, 1)
        let both = [AbbreviationPattern(text: "ab"), AbbreviationPattern(text: "AB", exactCase: true)]
        XCTAssertEqual(run(both, "AB").map(\.pattern), [1], "of two as long, the one that keeps case")
        XCTAssertEqual(run(both, "Ab").map(\.pattern), [0])
        XCTAssertEqual(run([AbbreviationPattern(text: "éЖ")], "Éж").count, 1)
    }

    func testCharactersAreGraphemeClusters() {
        for text in ["é;", "👨‍👩‍👧x", "🇺🇦!", "𝔞𝔟"] {
            let matches = run([AbbreviationPattern(text: text, wordStart: false)], text)
            XCTAssertEqual(matches, [AbbreviationMatch(pattern: 0, delete: text.count - 1)], text)
        }
        // Composed in the file or decomposed: the same abbreviation.
        XCTAssertEqual(run([AbbreviationPattern(text: "e\u{301}!")], "é!").count, 1)
    }

    func testWhatIsNoAbbreviation() {
        for text in ["a", "", String(repeating: "a", count: 33), "a b", "a\n", "a\u{202E}b", "a\u{200B}b"] {
            XCTAssertNotNil(Abbreviation.problem(text), text)
            XCTAssertTrue(AbbreviationMatcher(patterns: [AbbreviationPattern(text: text)]).isEmpty, text)
        }
        XCTAssertNil(Abbreviation.problem(String(repeating: "a", count: 32)))
    }

    func testDeleteGoesBackAtMost32Characters() {
        var matcher = AbbreviationMatcher(patterns: [AbbreviationPattern(text: "ab")])
        _ = matcher.type("a")
        for _ in 0..<AbbreviationMatcher.historyLimit - 1 { _ = matcher.type("x") }
        for _ in 0..<AbbreviationMatcher.historyLimit - 1 { matcher.deleteBackward() }
        XCTAssertNotNil(matcher.type("b"), "32 positions back")

        matcher.forget()
        _ = matcher.type("a")
        for _ in 0...AbbreviationMatcher.historyLimit { _ = matcher.type("x") }
        for _ in 0...AbbreviationMatcher.historyLimit { matcher.deleteBackward() }
        XCTAssertNil(matcher.type("b"), "the 33rd position back was forgotten")
    }

    /// Random typing with Delete against a plain text buffer.
    func testAgainstATextOracle() {
        let seed = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        print("AbbreviationTests seed \(seed)")
        var random = TestRandom(seed: seed)
        let alphabet = Array("aAbB; ")
        for round in 0..<2000 {
            let patterns = (0..<Int.random(in: 1...4, using: &random)).map { _ in
                AbbreviationPattern(text: String((0..<Int.random(in: 2...4, using: &random)).map { _ in
                    Array("aAbB;").randomElement(using: &random)!
                }), wordStart: Bool.random(using: &random), exactCase: Bool.random(using: &random))
            }
            let off = Int.random(in: 0..<6, using: &random)
            var matcher = AbbreviationMatcher(patterns: patterns)
            var text: [Character] = []
            var deletable = 0
            for step in 0..<Int.random(in: 1...120, using: &random) {
                if Int.random(in: 0..<6, using: &random) == 0 {
                    matcher.deleteBackward()
                    if deletable == 0 { text = [] } else { text.removeLast(); deletable -= 1 }
                    continue
                }
                let character = alphabet.randomElement(using: &random)!
                text.append(character)
                deletable = min(deletable + 1, AbbreviationMatcher.historyLimit)
                var best: (length: Int, exact: Bool, index: Int)?
                for (index, pattern) in patterns.enumerated() where index != off {
                    let length = pattern.text.count
                    guard text.count >= length else { continue }
                    let tail = String(text.suffix(length))
                    guard pattern.exactCase ? tail == pattern.text : tail.lowercased() == pattern.text.lowercased() else { continue }
                    if pattern.wordStart, text.count > length {
                        let before = text[text.count - length - 1]
                        if before.isLetter || before.isNumber { continue }
                    }
                    if best.map({ length > $0.length || (length == $0.length && pattern.exactCase && !$0.exact) }) ?? true {
                        best = (length, pattern.exactCase, index)
                    }
                }
                let match = matcher.type(character) { $0 != off }
                XCTAssertEqual(match, best.map { AbbreviationMatch(pattern: $0.index, delete: $0.length - 1) },
                               "MODEL_SEED=\(seed) round \(round) step \(step)")
                if match?.pattern != best?.index { return }
                if match != nil {
                    matcher.forget()
                    text = []
                    deletable = 0
                }
            }
        }
    }

    // MARK: - The reader

    private func key(_ characters: String, code: UInt16 = 200, flags: KeyFlags = [], isRepeat: Bool = false,
                     time: TimeInterval = 0) -> TypedKey {
        TypedKey(code: code, flags: flags, isRepeat: isRepeat, characters: characters, time: time)
    }

    private func reads(_ keys: [TypedKey]) -> Int {
        var reader = TypedTextReader(patterns: [AbbreviationPattern(text: "abc")])
        return keys.filter { reader.read($0) != nil }.count
    }

    func testEverythingThatForgets() {
        let ab = [key("a"), key("b")], c = key("c")
        XCTAssertEqual(reads(ab + [c]), 1)
        var forgetting: [TypedKey] = TypedTextReader.forgettingCodes.map { key("x", code: $0) }
        forgetting += [key("x", flags: .command), key("x", flags: .control), key("x", flags: .function),
                       key("", code: 201), key("\u{1b}"), key("\u{F700}"), key("\u{301}"), key("b", isRepeat: true),
                       key("", code: 51, flags: .option), key("", code: 51, isRepeat: true), key("", code: 51, flags: .command)]
        for event in forgetting {
            XCTAssertEqual(reads(ab + [event, c]), 0, "code \(event.code) flags \(event.flags.rawValue)")
        }
    }

    /// The completing character itself on such a key: only forgetting keeps it from matching.
    func testAKeyThatForgetsNeverCompletesAnAbbreviation() {
        let ab = [key("a"), key("b")]
        var forgetting = TypedTextReader.forgettingCodes.map { key("c", code: $0) }
        forgetting += [key("c", flags: .command), key("c", flags: .control), key("c", flags: .function)]
        for event in forgetting {
            XCTAssertEqual(reads(ab + [event]), 0, "code \(event.code) flags \(event.flags.rawValue)")
        }
    }

    func testDeleteTakesBackOneCharacter() {
        XCTAssertEqual(reads([key("a"), key("b"), key("x"), key("\u{7f}", code: 51), key("c")]), 1)
        XCTAssertEqual(reads([key("a"), key("b"), key("x"), key("\u{7f}", code: 51, flags: .shift), key("c")]), 1)
    }

    func testTheKeyAfterADeadKeyIsNotCounted() {
        var reader = TypedTextReader(patterns: [AbbreviationPattern(text: "ab")])
        XCTAssertNil(reader.read(key("")))
        XCTAssertNil(reader.read(key("a")), "it may have come out as á")
        XCTAssertNil(reader.read(key("b")))
        XCTAssertNil(reader.read(key(" ")))
        XCTAssertNil(reader.read(key("a")))
        XCTAssertNotNil(reader.read(key("b")))
    }

    func testTenSecondsWithoutAKeyForgets() {
        var reader = TypedTextReader(patterns: [AbbreviationPattern(text: "ab")])
        _ = reader.read(key("a", time: 1))
        XCTAssertNotNil(reader.read(key("b", time: 11)))
        reader.forget()
        _ = reader.read(key("a", time: 20))
        XCTAssertNil(reader.read(key("b", time: 30.1)))
    }

    func testAKeyThatTypesSeveralCharacters() {
        var reader = TypedTextReader(patterns: [AbbreviationPattern(text: "xab")])
        _ = reader.read(key("x"))
        XCTAssertEqual(reader.read(key("ab")), AbbreviationMatch(pattern: 0, delete: 1))
        reader.forget()
        XCTAssertNil(reader.read(key("xabc")), "only the end of a key can complete")
    }

    // MARK: - Privacy

    func testNoStoredStateHoldsWhatWasTyped() {
        var reader = TypedTextReader(patterns: [AbbreviationPattern(text: ";addr")])
        for (index, character) in "Zq9#XvKw7 ;ad".enumerated() {
            _ = reader.read(key(String(character), time: Double(index)))
        }
        var found = 0
        var numbers = 0
        func walk(_ value: Any, _ depth: Int) {
            guard depth < 10 else { return }
            if value is String || value is Character || value is Unicode.Scalar {
                // The automaton's own alphabet is the abbreviations'.
                if "Zq9#XvKw7".contains("\(value)") { found += 1 }
                return
            }
            if value is Int32 || value is Int { numbers += 1 }
            for child in Mirror(reflecting: value).children { walk(child.value, depth + 1) }
        }
        walk(reader, 0)
        XCTAssertEqual(found, 0)
        XCTAssertGreaterThan(numbers, 10, "the walk went into the automaton")
    }
}

struct TestRandom: RandomNumberGenerator {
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

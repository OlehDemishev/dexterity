import XCTest
@testable import DexterityCore

/// The marks of the section Keyboard Shortcuts (#113): the grouped comparison against a plain all-pairs one, its limits, and the
/// clashes the rule editor knows.
final class ShortcutConflictTests: XCTestCase {
    private func rows(_ rules: [Rule], _ system: [SystemShortcut] = [], _ snippets: [Snippet] = []) -> [ShortcutRow] {
        Loc.$override.withValue("en") { ShortcutSheet.rows(rules: rules, waiting: [], system: system, snippets: snippets) }
    }

    private func rule(_ name: String, _ trigger: Trigger, only: [String]? = nil) -> Rule {
        Rule(name: name, trigger: trigger, onlyInApps: only, actions: [.hideFrontApp])
    }

    private func conflicts(_ rows: [ShortcutRow], _ name: String) -> [String] {
        rows.first { $0.name == name }?.conflicts ?? ["no row \(name)"]
    }

    // MARK: - What the rule editor warns about

    func testEverySequenceClashMarksBothRows() {
        let f13 = KeyCombo(key: "f13", modifiers: []), j = KeyCombo(key: "j", modifiers: [])
        var found = rows([rule("Short", .keySequence(leader: f13, keys: ["w"])), rule("Long", .keySequence(leader: f13, keys: ["w", "l"]))])
        XCTAssertEqual(conflicts(found, "Long"), ["The shorter sequence of “Short” runs first, so this one never runs where both work."])
        XCTAssertEqual(conflicts(found, "Short"), ["This sequence runs first, so the longer one of “Long” never runs where both work."])
        found = rows([rule("Seq", .keySequence(leader: f13, keys: ["w"])), rule("Double", .doublePress("f13"))])
        XCTAssertEqual(conflicts(found, "Seq"), ["The leader is taken first, so the double press of “Double” never runs where this sequence works."])
        XCTAssertEqual(conflicts(found, "Double"), ["This key is the leader of “Seq”, so this double press never runs where that sequence works."])
        found = rows([rule("Seq", .keySequence(leader: j, keys: ["w"])), rule("Chord", .chord("j", "k"))])
        XCTAssertEqual(conflicts(found, "Seq"), ["Pressed first, the leader starts this sequence instead of the keys pressed together of “Chord”."])
        XCTAssertEqual(conflicts(found, "Chord"), ["One of these keys is the leader of “Seq”: pressed first, it starts that sequence instead."])
        // Apps that never meet: nothing.
        found = rows([rule("Seq", .keySequence(leader: f13, keys: ["w"]), only: ["a.b"]), rule("Double", .doublePress("f13"), only: ["c.d"])])
        XCTAssertTrue(found.allSatisfy(\.conflicts.isEmpty))
    }

    func testAbbreviationClashesAsTheSnippetEditorFindsThem() {
        func pair(_ a: Trigger, _ b: Trigger) -> ([String], [String]) {
            let found = rows([rule("A", a), rule("B", b)])
            return (conflicts(found, "A"), conflicts(found, "B"))
        }
        let same = (["The rule “B” has the same abbreviation."], ["The rule “A” has the same abbreviation."])
        XCTAssertTrue(pair(.typed(";x", exactCase: true), .typed(";x", exactCase: false)) == same)
        XCTAssertTrue(pair(.typed(";X", exactCase: true), .typed(";x", exactCase: false)) == same)
        XCTAssertTrue(pair(.typed(";x", wordStart: true), .typed(";x", wordStart: false)) == same)
        XCTAssertTrue(pair(.typed(";X", exactCase: true), .typed(";x", exactCase: true)) == ([], []))
        XCTAssertTrue(pair(.typed(";x"), .typed(";xy")) == (
            ["This abbreviation is the start of the abbreviation of “B”, which can then never be typed to the end."],
            ["The abbreviation of “A” is the start of this one and fires first."]))
        XCTAssertTrue(pair(.typed("x;"), .typed(";x;")) == (
            ["This abbreviation is the end of the abbreviation of “B”: typing that one runs only that rule."],
            ["This abbreviation ends with the abbreviation of “A”: typing this one runs only this rule."]))
    }

    // MARK: - The rule editor says it too (#144)

    /// For every pair, the editor warns about exactly what the list marks, with the list's sentence for the new warnings.
    func testTheRuleEditorWarnsWhereTheListMarks() {
        let triggers: [Trigger] = [
            .typed(";x"), .typed(";X", exactCase: true), .typed(";x", exactCase: true), .typed(";x", wordStart: false), .typed(";xy"),
            .typed("x;"), .typed(";x;"), .typed("a;xb"), .typed(";;x"), .typed("Ab", exactCase: true), .typed("ab", wordStart: false), .typed("cab"),
            .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: [])), .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: [.shift])),
            .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: [.cmd])),
            .keyboardShortcut(combo: KeyCombo(key: "j", modifiers: [])), .doublePress("f5"), .doublePress("j"), .chord("j", "k"), .chord("f5", "f6"),
            .keySequence(leader: KeyCombo(key: "f5", modifiers: []), keys: ["w"]),
        ]
        Loc.$override.withValue("en") {
            for (i, a) in triggers.enumerated() {
                for (j, b) in triggers.enumerated() where i != j {
                    let other = rule("B", b)
                    let draft = RuleDraft(name: "A", trigger: a, actions: [DraftAction(action: .hideFrontApp)])
                    let marks = conflicts(rows([rule("A", a), other]), "A")
                    let warnings = RuleWarnings.check(draft, against: [other]).filter { $0.message.contains("“B”") }
                    XCTAssertEqual(warnings.count, marks.count, "\(a) \(b): \(warnings.map(\.message)) \(marks)")
                    for warning in warnings {
                        switch warning {
                        case .abbreviationMeets, .keyHeldBack: XCTAssertTrue(marks.contains(warning.message), "\(a) \(b): \(warning.message) \(marks)")
                        default: break
                        }
                    }
                }
            }
            // A hand-written spelling the key tap never asks for: that shortcut runs for no key, so nothing holds it back.
            let odd = RuleDraft(name: "A", trigger: .keyboardShortcut(combo: KeyCombo(key: "keycode:96", modifiers: [])),
                                actions: [DraftAction(action: .hideFrontApp)])
            XCTAssertEqual(RuleWarnings.check(odd, against: [rule("B", .doublePress("f5"))]).filter { $0.message.contains("“B”") }, [])
            // Apps that never meet, and a rule that is off: nothing.
            let draft = RuleDraft(name: "A", trigger: triggers[12], scope: .onlyIn, apps: ["a.b"], actions: [DraftAction(action: .hideFrontApp)])
            var far = rule("B", .doublePress("f5"), only: ["c.d"])
            XCTAssertEqual(RuleWarnings.check(draft, against: [far]).filter { $0.message.contains("“B”") }, [])
            far = rule("B", .doublePress("f5"))
            far.enabled = false
            XCTAssertEqual(RuleWarnings.check(draft, against: [far]).filter { $0.message.contains("“B”") }, [])
        }
    }

    /// "Fires first" against the real matcher: random pairs, every way to type the longer one.
    func testWhatFiresInsideIsWhatTheMatcherDoes() {
        let seed = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        var random = TestRandom(seed: seed)
        let letters: [Character] = [";", "a", "b", "A", "B"]
        func pattern(_ lengths: ClosedRange<Int>) -> AbbreviationPattern {
            AbbreviationPattern(text: String((0..<Int.random(in: lengths, using: &random)).map { _ in letters.randomElement(using: &random)! }),
                                wordStart: Bool.random(using: &random), exactCase: Bool.random(using: &random))
        }
        func variants(_ text: String) -> [String] {
            text.reduce([""]) { all, c in
                let ways = Set([String(c), c.lowercased(), c.uppercased()])
                return all.flatMap { start in ways.map { start + $0 } }
            }
        }
        /// The pattern that fires at each character of `text`, typed after `before`.
        func fired(_ patterns: [AbbreviationPattern], _ before: String, _ text: String) -> [Int?] {
            var matcher = AbbreviationMatcher(patterns: patterns)
            before.forEach { _ = matcher.type($0) }
            return text.map { matcher.type($0)?.pattern }
        }
        var inside = 0
        for round in 0..<3000 {
            let short = pattern(2...3), long = pattern(3...5)
            guard Abbreviation.isValid(short.text), Abbreviation.isValid(long.text), short.text.count < long.text.count else { continue }
            let canBeTyped = ["", "z"].contains { before in
                variants(long.text).contains { typed in
                    fired([long], before, typed).last! == 0 && !fired([short, long], before, typed).dropLast().contains(0)
                }
            }
            let found = SnippetAbbreviationClash.firesInside(short, long)
            if found != nil { inside += 1 }
            XCTAssertEqual(found == nil, canBeTyped, "MODEL_SEED=\(seed) round \(round): \(short) in \(long)")
        }
        XCTAssertGreaterThan(inside, 50, "MODEL_SEED=\(seed): the pairs must hit both answers")
    }

    /// "Held back" against the real arbiter: a shortcut's key goes on at once, or waits, for every holder.
    func testWhatIsHeldBackIsWhatTheArbiterHoldsBack() throws {
        let holders: [Trigger] = [.doublePress("f5"), .doublePress("j"), .doublePress("escape"), .chord("j", "k"), .chord("f5", "f6")]
        let flags: [([KeyModifier], KeyFlags)] = [([], []), ([.shift], .shift), ([.cmd], .command), ([.shift, .cmd], [.shift, .command])]
        for holder in holders {
            for key in ["f5", "f6", "j", "k", "escape", "a"] {
                for (modifiers, held) in flags {
                    var arbiter = KeyArbiter(recognizers: KeyPressSettings().recognizers(triggers: [holder]))
                    let code = try XCTUnwrap(KeyCodes.code(for: key))
                    let goesOn = arbiter.handle(.down(code, at: 1, flags: held)) == .pass
                    let draft = RuleDraft(name: "A", trigger: .keyboardShortcut(combo: KeyCombo(key: key, modifiers: modifiers)),
                                          actions: [DraftAction(action: .hideFrontApp)])
                    let warned = RuleWarnings.check(draft, against: [rule("B", holder)]).contains {
                        if case .keyHeldBack = $0 { return true } else { return false }
                    }
                    XCTAssertEqual(warned, !goesOn, "\(holder) \(modifiers) \(key)")
                }
            }
        }
    }

    // MARK: - Snippets

    func testARuleAndASnippetWithAClashingAbbreviation() {
        let mine = rule("Mine", .typed(";sig"))
        func found(_ snippet: Snippet) -> [String] { conflicts(rows([mine], [], [snippet]), "Mine") }
        XCTAssertEqual(found(Snippet(name: "Signature", abbreviation: ";sig", text: "secret text")),
                       ["The snippet “Signature” has the same abbreviation. The rule wins."])
        XCTAssertEqual(found(Snippet(abbreviation: ";si", text: "secret text")),
                       ["The abbreviation of the snippet “;si” is the start of this one and fires first."])
        XCTAssertEqual(found(Snippet(name: "S", abbreviation: ";sign", text: "t")),
                       ["This abbreviation is the start of the one of the snippet “S”, which can then never be typed to the end."])
        XCTAssertEqual(found(Snippet(name: "S", abbreviation: "a;sig", text: "t")),
                       ["This abbreviation is the end of the one of the snippet “S”: typing that one inserts the snippet, not this rule."])
        XCTAssertEqual(found(Snippet(name: "S", abbreviation: "ig", text: "t")),
                       ["This abbreviation ends with the one of the snippet “S”: typing this one runs this rule, not the snippet."])
        XCTAssertEqual(found(Snippet(name: "Off", abbreviation: ";sig", text: "t", enabled: false)), [])
        XCTAssertEqual(found(Snippet(name: "Elsewhere", abbreviation: ";sig", text: "t", onlyInApps: ["a.b"], exceptApps: ["a.b"])), [])
        XCTAssertEqual(rows([mine], [], [Snippet(name: "Signature", abbreviation: ";sig", text: "secret text")]).count, 1, "snippets are no rows")
    }

    func testASnippetThatKeepsCapitalsWinsOverARuleThatDoesNot() {
        let capitals = Snippet(name: "S", abbreviation: ";sig", text: "t", exactCase: true)
        XCTAssertEqual(conflicts(rows([rule("Mine", .typed(";sig"))], [], [capitals]), "Mine"),
                       ["The snippet “S” has the same abbreviation. The snippet runs when the capitals match."])
        XCTAssertEqual(conflicts(rows([rule("Mine", .typed(";sig", exactCase: true))], [], [capitals]), "Mine"),
                       ["The snippet “S” has the same abbreviation. The rule wins."])
        // What the matcher does, rules armed first: the sentence says no more than this.
        var matcher = AbbreviationMatcher(patterns: [AbbreviationPattern(text: ";sig"), AbbreviationPattern(text: ";sig", exactCase: true)])
        func typed(_ text: String) -> Int? {
            matcher.forget()
            return text.map { matcher.type($0)?.pattern }.last ?? nil
        }
        XCTAssertEqual(typed(";sig"), 1)
        XCTAssertEqual(typed(";SIG"), 0)
        // The snippet editor says the same.
        func editor(exactCase: Bool, ruleExactCase: Bool) -> String? {
            Loc.$override.withValue("en") {
                SnippetAbbreviationClash.find(";sig", exactCase: exactCase, others: [
                    .init(name: "R", abbreviation: ";sig", exactCase: ruleExactCase, isRule: true)]).first?.clash.message(isRule: true)
            }
        }
        let wins = "The rule “R” has the same abbreviation, and the rule wins."
        XCTAssertEqual(editor(exactCase: true, ruleExactCase: false),
                       "The rule “R” has the same abbreviation. The snippet runs when the capitals match.")
        XCTAssertEqual(editor(exactCase: false, ruleExactCase: false), wins)
        XCTAssertEqual(editor(exactCase: true, ruleExactCase: true), wins)
        XCTAssertEqual(editor(exactCase: false, ruleExactCase: true), wins)
    }

    // MARK: - A key held back

    func testAShortcutOnAKeyThatADoublePressOrKeysTogetherHoldIsMarked() {
        func plain(_ modifiers: [KeyModifier] = []) -> Trigger { .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: modifiers)) }
        var found = rows([rule("Short", plain()), rule("Twice", .doublePress("f5"))])
        XCTAssertEqual(conflicts(found, "Short"), ["This key is held for the double press of “Twice”, so this shortcut does not run where that rule works."])
        XCTAssertEqual(conflicts(found, "Twice"), ["A single press is held for this double press, so the shortcut of “Short” does not run where both work."])
        found = rows([rule("Short", plain()), rule("Both", .chord("f5", "k"))])
        XCTAssertEqual(conflicts(found, "Short"), ["This key is held for the keys pressed together of “Both”, so this shortcut does not run where that rule works."])
        XCTAssertEqual(conflicts(found, "Both"), ["Each of these keys is held for the other, so the shortcut of “Short” does not run where both work."])
        // Shift: a double press takes no key with it, keys together do.
        found = rows([rule("Short", plain([.shift])), rule("Twice", .doublePress("f5"))])
        XCTAssertTrue(found.allSatisfy(\.conflicts.isEmpty), "\(found.map(\.conflicts))")
        found = rows([rule("Short", plain([.shift])), rule("Both", .chord("f5", "k"))])
        XCTAssertTrue(found.allSatisfy { !$0.conflicts.isEmpty })
        // ⌘ is never held, and rules that never meet hold nothing from each other.
        found = rows([rule("Short", plain([.cmd])), rule("Twice", .doublePress("f5")), rule("Both", .chord("f5", "k"))])
        XCTAssertEqual(conflicts(found, "Short"), [])
        found = rows([rule("Short", plain(), only: ["a.b"]), rule("Twice", .doublePress("f5"), only: ["c.d"])])
        XCTAssertTrue(found.allSatisfy(\.conflicts.isEmpty))
    }

    func testMacOSIsNeverAmongTheSentencesLeftOut() {
        let space = Trigger.keyboardShortcut(combo: KeyCombo(key: "space", modifiers: [.cmd]))
        let found = rows((0..<9).map { rule("R\($0)", space) }, [SystemShortcut(id: 64, code: 49, modifiers: .cmd)])
        XCTAssertEqual(conflicts(found, "R0").first, "macOS uses the same keys: \(Loc.$override.withValue("en") { ShortcutSheet.title(of: 64) }).")
        XCTAssertEqual(conflicts(found, "R0").last, "and 4 more")
    }

    // MARK: - Keys as the key tap asks for them

    func testAKeycodeSpellingOfANamedKeySharesNothingWithIt() {
        let found = rows([rule("File", .keyboardShortcut(combo: KeyCombo(key: "keycode:49", modifiers: [.cmd])))],
                         [SystemShortcut(id: 64, code: 49, modifiers: .cmd)])
        XCTAssertTrue(found.allSatisfy(\.conflicts.isEmpty), "\(found.map(\.conflicts))")
        // F13 has no saved name, so both spellings are the key the tap asks for.
        for spelling in ["f13", "keycode:105"] {
            let f13 = rows([rule("R", .keyboardShortcut(combo: KeyCombo(key: spelling, modifiers: [])))],
                           [SystemShortcut(id: 64, code: 105, modifiers: [])])
            XCTAssertEqual(conflicts(f13, "R").count, 1, spelling)
        }
    }

    // MARK: - Search

    func testSearchFindsModifiersByName() {
        func found(_ query: String, language: String = "en") -> [String] {
            Loc.$override.withValue(language) {
                let all = ShortcutSheet.rows(rules: [rule("Plain", .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.opt, .ctrl, .shift]))),
                                                     rule("Double", .doublePress("command"))], waiting: [],
                                             system: [SystemShortcut(id: 64, code: 49, modifiers: .cmd),
                                                      SystemShortcut(id: 237, code: 3, modifiers: .ctrl, globe: true)])
                return ShortcutSheet.filtered(all, by: .all, query: query, appName: { $0 }).map { row in
                    if case .system(let id) = row.id { return "\(id)" }
                    return row.name
                }.sorted()
            }
        }
        XCTAssertTrue(found("cmd space").contains("64"))
        XCTAssertTrue(found("command space").contains("64"))
        XCTAssertEqual(found("command"), ["64", "Double"])
        for query in ["opt a", "option a", "alt a", "ctrl shift a", "control a"] {
            XCTAssertTrue(found(query).contains("Plain"), query)
        }
        XCTAssertEqual(found("globe"), ["237"])
        XCTAssertEqual(found("fn"), ["237"])
        XCTAssertTrue(found("Befehlstaste", language: "de").contains("64"))
        XCTAssertTrue(found("Umschalttaste", language: "de").contains("Plain"))
    }

    func testAWordThatBeginsAModifierOrIsOneCharacter() {
        let letters = ["a", "c", "d", "m", "n", "o", "k", "x", "z"]
        let mine = letters.map { rule("My " + $0.uppercased(), .keyboardShortcut(combo: KeyCombo(key: $0, modifiers: [.cmd]))) }
        func found(_ query: String, _ rules: [Rule], language: String = "en", system: [SystemShortcut] = []) -> [String] {
            Loc.$override.withValue(language) {
                let all = ShortcutSheet.rows(rules: rules, waiting: [], system: system)
                return ShortcutSheet.filtered(all, by: .all, query: query, appName: { _ in "Safari" }).map(\.name)
            }
        }
        XCTAssertEqual(found("cmd c", mine), ["My C"])
        XCTAssertEqual(found("⌘C", mine), ["My C"])
        XCTAssertEqual(found("command n", mine), ["My N"])
        XCTAssertEqual(found("cmd x", mine), ["My X"])
        XCTAssertEqual(found("⌘", mine).count, mine.count)
        let others = mine + [rule("Space", .keyboardShortcut(combo: KeyCombo(key: "space", modifiers: [.cmd]))),
                             rule("Tabs", .keyboardShortcut(combo: KeyCombo(key: "t", modifiers: [.ctrl]))),
                             rule("Other", .keyboardShortcut(combo: KeyCombo(key: "p", modifiers: [.ctrl])))]
        XCTAssertEqual(found("cmd space", others), ["Space"])
        XCTAssertEqual(found("ctrl t", others), ["Tabs"])
        // A name is still found from the start of its words.
        XCTAssertEqual(found("con", [rule("Open Contacts", .keyboardShortcut(combo: KeyCombo(key: "u", modifiers: [.opt])))]), ["Open Contacts"])
        let german = [rule("Alles auswählen", .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd]))),
                      rule("Groß", .keyboardShortcut(combo: KeyCombo(key: "g", modifiers: [.shift]))),
                      rule("Fenster", .keyboardShortcut(combo: KeyCombo(key: "f", modifiers: [.opt])))]
        XCTAssertEqual(found("alt", german, language: "de"), ["Fenster"])
        XCTAssertEqual(found("wahl", german, language: "de"), ["Fenster"])
        XCTAssertEqual(found("umschalt", german, language: "de"), ["Groß"])
        XCTAssertEqual(found("wählen", german, language: "de"), ["Alles auswählen"], "no modifier begins so: anywhere")
        let russian = [rule("Открыть почту", .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: []))),
                       rule("Почта", .keyboardShortcut(combo: KeyCombo(key: "m", modifiers: [.cmd])))]
        XCTAssertEqual(found("команд", russian, language: "ru"), ["Почта"])
        XCTAssertEqual(found("о", russian, language: "ru"), ["Открыть почту"], "one letter: the start of a word only")
        XCTAssertEqual(found("очт", russian, language: "ru"), ["Открыть почту", "Почта"])
    }

    // MARK: - Limits

    func testARowShowsFiveSentencesAndThenHowManyAreLeft() {
        let keys = Trigger.keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd]))
        for (count, last) in [(6, "The rule “R5” uses the same keys."), (7, "and 1 more"), (100, "and 94 more")] {
            let found = conflicts(rows((0..<count).map { rule("R\($0)", keys) }), "R0")
            XCTAssertEqual(found.count, min(count - 1, 6), "\(count)")
            XCTAssertEqual(found.last, last)
        }
    }

    func testThousandsOfRulesStayFast() {
        let keys = KeyCodes.byName.keys.sorted()
        let modifiers: [[KeyModifier]] = (1..<16).map { bits in KeyModifier.allCases.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element) }
        let f13 = KeyCombo(key: "f13", modifiers: [])
        let count = 5_000
        let kinds: [(String, (Int) -> Trigger)] = [
            ("different shortcuts", { .keyboardShortcut(combo: KeyCombo(key: keys[$0 % keys.count], modifiers: modifiers[($0 / keys.count) % 15])) }),
            ("one shortcut", { _ in .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])) }),
            ("sequences of one leader", { .keySequence(leader: f13, keys: [keys[$0 % keys.count], keys[($0 / keys.count) % keys.count]]) }),
            ("different abbreviations", { .typed(";ab\($0)") }),
            ("one abbreviation", { _ in .typed(";ab") }),
            ("one double press", { _ in .doublePress("f13") }),
            ("one chord", { _ in .chord("j", "k") })
        ]
        let system = SystemShortcutMap.parse(nil, macOSMajor: 27)
        // Half the rules for one app, or every rule for its own.
        let apps: [(String, (Int) -> [String]?)] = [("half for one app", { $0 % 2 == 0 ? nil : ["a.b"] }),
                                                    ("each for its own app", { ["app.number\($0)"] })]
        for (name, trigger) in kinds {
            for (scoped, only) in apps {
            let rules = (0..<count).map { rule("Rule \($0)", trigger($0), only: only($0)) }
            let start = Date()
            _ = rows(rules, system)
            let seconds = Date().timeIntervalSince(start)
            print("shortcut list, \(count) rules, \(name), \(scoped): \(seconds) s")
            // About 0.3 s in a debug build on an M4; generous for a slow CI machine. Comparing all pairs takes many times this.
            XCTAssertLessThan(seconds, 5, "\(name), \(scoped)")
            }
        }
    }

    // MARK: - Against comparing all pairs

    private struct Random {
        var state: UInt64
        mutating func int(_ bound: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(bound))
        }
        mutating func pick<T>(_ list: [T]) -> T { list[int(list.count)] }
    }

    private func randomTrigger(_ random: inout Random) -> Trigger {
        let names = ["space", "f13", "keycode:105", "keycode:49", "j", "k", "f5"]
        let modifiers: [[KeyModifier]] = [[], [], [.cmd], [.shift, .cmd]]
        let combo = KeyCombo(key: random.pick(names), modifiers: random.pick(modifiers))
        switch random.int(5) {
        case 0: return .keyboardShortcut(combo: combo)
        case 1: return .keySequence(leader: combo, keys: (0...random.int(3)).map { _ in random.pick(["l", "j"]) })
        case 2: return .doublePress(random.pick(["f13", "j", "command"]))
        case 3: return .chord(random.pick(["j", "f5"]), random.pick(["k", "l"]))
        default:
            return .typed(random.pick(Self.abbreviations), wordStart: random.int(2) == 0, exactCase: random.int(2) == 0)
        }
    }

    private static let abbreviations = [";a", ";ab", ";AB", ";aB", ";abc", "ab;", "b;ab", ";a;a", "a;a", ";x"]

    private func list(_ random: inout Random) -> [String]? {
        random.int(3) != 0 ? nil : (0...random.int(2)).map { _ in random.pick(["a.a", "b.b", "c.c"]) }
    }

    /// The same marks, found the plain way: every rule against every other with the functions the rule editor uses.
    private func plain(_ rules: [Rule], _ system: [SystemShortcut], _ snippets: [Snippet]) -> [ShortcutRow.ID: Set<String>] {
        var result: [ShortcutRow.ID: Set<String>] = [:]
        func add(_ kind: ShortcutConflicts.Kind, _ name: String, to id: ShortcutRow.ID) {
            result[id, default: []].insert(ShortcutConflicts.sentence(kind, name))
        }
        func asked(_ rule: Rule) -> (UInt16, ModifierKeys)? {
            if case .keyboardShortcut(let combo) = rule.trigger.matchKey {
                guard let code = KeyCodes.code(for: combo.key), KeyCodes.name(for: code) == combo.key.lowercased() else { return nil }
                return (code, ModifierKeys(combo.modifiers))
            }
            return rule.trigger.sequenceParts.map { ($0.leader.code, $0.leader.modifiers) }
        }
        let kinds: (SnippetAbbreviationClash) -> (ShortcutConflicts.Kind, ShortcutConflicts.Kind) = {
            switch $0 {
            case .same, .sameCapitalsDecide: return (.sameAbbreviation, .snippetSame)
            case .startOf: return (.abbreviationStartOf, .snippetStartOf)
            case .startsWith: return (.abbreviationStartsWith, .snippetStartsWith)
            case .endOf: return (.abbreviationEndOf, .snippetEndOf)
            case .endsWith: return (.abbreviationEndsWith, .snippetEndsWith)
            case .partOf: return (.abbreviationPartOf, .snippetPartOf)
            case .contains: return (.abbreviationContains, .snippetContains)
            }
        }
        let live = rules.filter(ShortcutSheet.canRun)
        for rule in live {
            let scope = AppScope(rule: rule), id = ShortcutRow.ID.rule(rule.id)
            if let typed = rule.trigger.typedParts {
                for other in live where other.id != rule.id && AppScope(rule: other).overlaps(scope) {
                    guard let theirs = other.trigger.typedParts else { continue }
                    let found = SnippetAbbreviationClash.find(typed.text, exactCase: typed.exactCase, wordStart: typed.wordStart, others: [
                        .init(name: other.name, abbreviation: theirs.text, exactCase: theirs.exactCase, wordStart: theirs.wordStart)])
                    for clash in found { add(kinds(clash.clash).0, other.name, to: id) }
                }
                for snippet in snippets where snippet.enabled && AppScope(only: snippet.onlyInApps, except: snippet.exceptApps).overlaps(scope) {
                    let found = SnippetAbbreviationClash.find(typed.text, exactCase: typed.exactCase, wordStart: typed.wordStart, others: [
                        .init(name: snippet.name, abbreviation: snippet.abbreviation, exactCase: snippet.exactCase, wordStart: snippet.wordStart)])
                    for clash in found {
                        var kind = kinds(clash.clash).1
                        if kind == .snippetSame, snippet.exactCase, !typed.exactCase { kind = .snippetCapitalsDecide }
                        add(kind, snippet.name, to: id)
                    }
                }
                continue
            }
            for other in RuleWarnings.conflicting(trigger: rule.trigger, scope: scope, excluding: rule.id, in: live) {
                add(.sameKeys, other.name, to: id)
            }
            guard let (leader, keys) = rule.trigger.sequenceParts else { continue }
            for neighbour in RuleWarnings.sequenceNeighbours(leader: leader, keys: keys, scope: scope, excluding: rule.id, in: live) {
                let other = ShortcutRow.ID.rule(neighbour.rule.id), name = neighbour.rule.name
                switch neighbour.kind {
                case .shortcut where asked(neighbour.rule) != nil:
                    add(.sameKeys, name, to: id)
                    add(.sameKeys, rule.name, to: other)
                case .shortcut: break
                case .doublePress:
                    add(.leaderIsDoublePress, name, to: id)
                    add(.doublePressIsLeader, rule.name, to: other)
                case .chord:
                    add(.leaderIsInChord, name, to: id)
                    add(.chordHasLeader, rule.name, to: other)
                case .shadows(let draftIsTheLonger):
                    add(draftIsTheLonger ? .sequenceAfterShorter : .sequenceBeforeLonger, name, to: id)
                }
            }
        }
        // A double press holds a plain key, keys together also one with Shift: the shortcut on it does not run.
        for rule in live {
            guard case .keyboardShortcut = rule.trigger.matchKey, let (code, modifiers) = asked(rule) else { continue }
            for other in live where AppScope(rule: other).overlaps(AppScope(rule: rule)) {
                if modifiers.isEmpty, case .keyDoublePress(let key) = other.trigger.canonical, KeyCodes.code(for: key) == code {
                    add(.shortcutWaitsForDouble, other.name, to: .rule(rule.id))
                    add(.doubleHoldsShortcut, rule.name, to: .rule(other.id))
                }
                if modifiers.isSubset(of: .shift), case .keyChord(let keys) = other.trigger.canonical,
                   keys.contains(where: { KeyCodes.code(for: $0) == code }) {
                    add(.shortcutWaitsForChord, other.name, to: .rule(rule.id))
                    add(.chordHoldsShortcut, rule.name, to: .rule(other.id))
                }
            }
        }
        for shortcut in system where shortcut.enabled && shortcut.reachesRules {
            for rule in live {
                guard let (code, modifiers) = asked(rule), code == shortcut.code, modifiers == shortcut.modifiers else { continue }
                add(shortcut.globe ? .macOSWithFn : .macOS, ShortcutSheet.title(of: shortcut.id), to: .rule(rule.id))
                add(shortcut.globe ? .runsWithFn : .sameKeys, rule.name, to: .system(shortcut.id))
            }
        }
        return result
    }

    func testTheMarksEqualThoseOfComparingAllPairs() {
        var random = Random(state: 113)
        var marked = 0, capped = 0
        for round in 0..<600 {
            let count = 2 + random.int(round % 5 == 0 ? 120 : 14)
            let rules = (0..<count).map { _ -> Rule in
                let conditions = random.int(4) == 0 ? [RuleCondition(variable: "m", isNegated: random.int(2) == 0, value: random.pick(["x", "y"]))] : []
                return Rule(name: "R\(random.int(40))", enabled: random.int(7) != 0, trigger: randomTrigger(&random),
                            onlyInApps: list(&random), exceptApps: list(&random), actions: [.hideFrontApp], conditions: conditions)
            }
            let system = [SystemShortcut(id: 64, code: 49, modifiers: .cmd), SystemShortcut(id: 65, code: 105, modifiers: []),
                          SystemShortcut(id: 32, code: 105, modifiers: []), SystemShortcut(id: 237, code: 38, modifiers: [], globe: true)]
            let snippets = (0..<random.int(5)).map { _ in
                Snippet(name: "S\(random.int(4))", abbreviation: random.pick(Self.abbreviations), text: "t", enabled: random.int(5) != 0,
                        onlyInApps: list(&random), exactCase: random.int(2) == 0)
            }
            let found = rows(rules, system, snippets)
            let expected = Loc.$override.withValue("en") { plain(rules, system, snippets) }
            for row in found {
                let want = expected[row.id] ?? []
                if !want.isEmpty { marked += 1 }
                if want.count <= ShortcutSheet.maxSentences {
                    XCTAssertEqual(Set(row.conflicts), want, "round \(round) \(row.name) \(row.keys)")
                    XCTAssertEqual(row.conflicts.count, want.count)
                } else {
                    capped += 1
                    XCTAssertEqual(row.conflicts.count, ShortcutSheet.maxSentences + 1, "round \(round)")
                    XCTAssertTrue(Set(row.conflicts.dropLast()).isSubset(of: want), "round \(round) \(row.name)")
                    XCTAssertEqual(row.conflicts.last, "and \(want.count - ShortcutSheet.maxSentences) more")
                }
            }
            if testRun?.failureCount ?? 0 > 0 { return }
        }
        XCTAssertGreaterThan(marked, 1_000)
        XCTAssertGreaterThan(capped, 100)
    }
}

import XCTest
@testable import DexterityCore

/// What the Snippets window, the "Show snippets" panel and the import need from the core (#109, ADR-0054).
final class SnippetWindowTests: XCTestCase {
    // MARK: - The action

    func testShowSnippetsIsAPlainActionThatNeedsNoApproval() throws {
        let data = try JSONEncoder().encode(Action.showSnippets)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"showSnippets":{}}"#)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: data), .showSnippets)
        XCTAssertEqual(try JSONDecoder().decode(Action.self, from: Data(#"{"showSnippets":{"later":1}}"#.utf8)), .showSnippets)
        XCTAssertFalse(Action.showSnippets.needsApproval)
        XCTAssertFalse(Action.showSnippets.executesCode)
        XCTAssertFalse(Action.showSnippets.isContinuous)
        XCTAssertEqual(Action.showSnippets.kind, .showSnippets)
        XCTAssertTrue(ActionCatalog.kinds.contains(.showSnippets))
        XCTAssertEqual(ActionKind.showSnippets.makeDefault(), .showSnippets)
        XCTAssertEqual(ActionKind.showSnippets.parameter, .none)
        let trigger = Trigger.trackpadTap(fingers: 4)
        let show = Rule(name: "s", trigger: trigger, actions: [.showSnippets])
        let other = Rule(name: "s", trigger: trigger, actions: [.middleClick])
        XCTAssertNotEqual(show.fingerprint, other.fingerprint)
    }

    // MARK: - The panel

    private let entries = [
        SnippetMenuEntry(Snippet(name: "Office address", abbreviation: ";addr", text: "12 Main Street")),
        SnippetMenuEntry(Snippet(name: "Grüße", abbreviation: ";gr", text: "Best regards,\nOleh"))
    ]

    func testTheFilterLooksAtTheNameTheAbbreviationAndTheText() {
        func names(_ query: String) -> [String] { SnippetMenu.filter(entries, query: query).map(\.name) }
        XCTAssertEqual(names(""), ["Office address", "Grüße"])
        XCTAssertEqual(names("  "), ["Office address", "Grüße"])
        XCTAssertEqual(names("OFFICE"), ["Office address"])
        XCTAssertEqual(names(";gr"), ["Grüße"])
        XCTAssertEqual(names("main st"), ["Office address"])
        XCTAssertEqual(names("grus"), [], "ß is not s")
        XCTAssertEqual(names("gruße"), ["Grüße"])
        XCTAssertEqual(names("regards"), ["Grüße"])
        XCTAssertEqual(names("zzz"), [])
    }

    func testAPreviewIsOneLineWithNothingHidden() {
        let shown = SnippetMenu.preview("a\nb\u{202E}c\u{200B}" + String(repeating: "x", count: 500), length: 40)
        XCTAssertFalse(shown.contains("\n"))
        XCTAssertFalse(shown.unicodeScalars.contains("\u{202E}"))
        XCTAssertFalse(shown.unicodeScalars.contains("\u{200B}"))
        XCTAssertLessThan(shown.count, 100)
    }

    // MARK: - Warnings

    private func kinds(_ abbreviation: String, _ other: String, exactCase: Bool = false) -> [SnippetAbbreviationClash] {
        SnippetAbbreviationClash.find(abbreviation, exactCase: exactCase,
                                      others: [.init(name: "o", abbreviation: other, exactCase: exactCase)]).map(\.clash)
    }

    func testClashes() {
        XCTAssertEqual(kinds(";addr", ";addr"), [.same("o")])
        XCTAssertEqual(kinds(";ad", ";addr"), [.startOf("o")])
        XCTAssertEqual(kinds(";addr", ";ad"), [.startsWith("o")])
        XCTAssertEqual(kinds("dr", ";addr"), [.endOf("o")])
        XCTAssertEqual(kinds(";addr", "dr"), [.endsWith("o")])
        XCTAssertEqual(kinds(";addr", ";mail"), [])
        XCTAssertEqual(kinds(";Addr", ";addr"), [.same("o")])
        XCTAssertEqual(kinds(";Addr", ";addr", exactCase: true), [])
        XCTAssertEqual(kinds("a", ";a"), [], "not an abbreviation yet")
        XCTAssertEqual(kinds(";addr", ""), [])
        let rule = SnippetAbbreviationClash.find(";x", exactCase: false, others: [.init(name: "r", abbreviation: ";x", isRule: true)])
        XCTAssertEqual(rule.map(\.isRule), [true])
        XCTAssertNotEqual(rule[0].clash.message(isRule: true), rule[0].clash.message(isRule: false))
    }

    /// #129: the warnings say what the matcher does.
    func testClashesFollowTheMatcher() {
        func kinds(_ mine: String, _ theirs: String, exact: Bool = false, theirExact: Bool = false, word: Bool = true, theirWord: Bool = true) -> [SnippetAbbreviationClash] {
            SnippetAbbreviationClash.find(mine, exactCase: exact, wordStart: word,
                                          others: [.init(name: "o", abbreviation: theirs, exactCase: theirExact, wordStart: theirWord)]).map(\.clash)
        }
        XCTAssertEqual(kinds("em", ";email"), [.partOf("o")], "it fires inside, after the semicolon")
        XCTAssertEqual(kinds(";email", "em"), [.contains("o")])
        XCTAssertEqual(kinds("ma", ";email"), [], "inside a word, where a word-start abbreviation does not fire")
        XCTAssertEqual(kinds("ma", ";email", word: false), [.partOf("o")])
        XCTAssertEqual(kinds(";A", ";ab", exact: true), [], "the longer one is typed in small letters")
        XCTAssertEqual(kinds(";ab", ";A", theirExact: true), [])
        XCTAssertEqual(kinds(";A", ";Ab", exact: true, theirExact: true), [.startOf("o")])
        XCTAssertEqual(kinds(";1", ";12", exact: true), [.startOf("o")], "no capitals to differ in")
        XCTAssertEqual(kinds("ab", "abc", theirWord: false), [], "the longer one still fires inside a word")
        XCTAssertEqual(kinds("ab", "abc", word: false), [.startOf("o")])
        let rule = SnippetAbbreviationClash.find("dr", exactCase: false, others: [.init(name: "r", abbreviation: ";addr", isRule: true)])
        XCTAssertNotEqual(rule.first?.clash.message(isRule: true), rule.first?.clash.message(isRule: false), "a rule runs, it inserts nothing")
    }

    // MARK: - Import

    private func file(_ bytes: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snippet-import-\(UUID().uuidString).csv")
        try Data(repeating: 0x61, count: bytes).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAFileIsReadOnlyUpToTheLimit() throws {
        XCTAssertEqual(try SnippetTransfer.read(file(SnippetLimits.maxImportBytes)).count, SnippetLimits.maxImportBytes)
        XCTAssertThrowsError(try SnippetTransfer.read(file(SnippetLimits.maxImportBytes + 1))) {
            XCTAssertEqual($0 as? SnippetTransfer.ImportError, .tooLarge)
        }
        XCTAssertThrowsError(try SnippetTransfer.read(FileManager.default.temporaryDirectory)) {
            XCTAssertEqual($0 as? SnippetTransfer.ImportError, .notASnippetFile)
        }
        XCTAssertThrowsError(try SnippetTransfer.read(URL(fileURLWithPath: "/dev/zero")), "not a regular file")
    }

    func testColumnsAreGuessedAndAHeaderIsSeen() {
        XCTAssertEqual(SnippetTransfer.guessColumns([["a"]]), [.text])
        XCTAssertEqual(SnippetTransfer.guessColumns([["a", "b"]]), [.abbreviation, .text])
        XCTAssertEqual(SnippetTransfer.guessColumns([["a"], ["a", "b", "c", "d"]]), [.name, .abbreviation, .text, .ignored])
        XCTAssertEqual(SnippetTransfer.guessColumns([]), [])
        XCTAssertTrue(SnippetTransfer.looksLikeHeader([["Name", " Text "]]))
        XCTAssertFalse(SnippetTransfer.looksLikeHeader([[";a", "hello"]]))
    }

    func testEverythingThatCouldSurpriseIsMarked() {
        func flags(_ snippet: Snippet) -> SnippetImportFlags { SnippetImportFlags(snippet) }
        XCTAssertEqual(flags(Snippet(abbreviation: ";a", text: "plain")), [])
        XCTAssertEqual(flags(Snippet(text: "a\u{202E}b")), .hidden)
        XCTAssertEqual(flags(Snippet(text: "x", onlyInApps: ["com.a\u{200B}pp"])), .hidden)
        XCTAssertEqual(flags(Snippet(text: "x", exceptApps: ["com.a\u{200B}pp"])), .hidden)
        XCTAssertEqual(flags(Snippet(text: "{clipboard}")), [.readsClipboard, .mayRunLines])
        XCTAssertEqual(flags(Snippet(text: "rm -rf x\n")), .mayRunLines)
        XCTAssertTrue(flags(Snippet(abbreviation: ";\u{430}b", text: "x")).contains(.mixed))
    }
}

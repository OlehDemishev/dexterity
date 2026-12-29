import XCTest
@testable import DexterityCore

/// snippets.json, the variables, import and export, approvals and the text trigger (#109, ADR-0054).
final class SnippetTests: XCTestCase {
    private func file(_ json: String) throws -> SnippetFile {
        try JSONDecoder().decode(SnippetFile.self, from: Data(json.utf8))
    }

    func testOnlyTheTextIsNeededAndAMissingIDIsTheSameAtEveryRead() throws {
        let json = #"{"snippets":[{"text":"a"},{"text":"b"}]}"#
        let first = try file(json), second = try file(json)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first.snippets[0].id, first.snippets[1].id)
        let snippet = first.snippets[0]
        XCTAssertEqual([snippet.abbreviation, snippet.name], ["", ""])
        XCTAssertTrue(snippet.enabled && snippet.wordStart && !snippet.exactCase)
        XCTAssertEqual(snippet.insert, .automatic)
        XCTAssertNil(snippet.problem)
    }

    func testUnreadableEntriesAreKeptAndWrittenBackUnchanged() throws {
        let long = String(repeating: "x", count: SnippetLimits.maxTextLength + 1)
        let bad = [#"{"text":""}"#, #"{"text":"a","abbreviation":"a b"}"#, #"{"text":"a","id":"nope"}"#, #"{"text":"a","insert":"shout"}"#,
                   #"{"text":"\#(long)"}"#, #"5"#, #"{"abbreviation":";a"}"#]
        let id = UUID().uuidString
        let json = #"{"snippets":[{"id":"\#(id)","text":"good"},{"id":"\#(id)","text":"twin"},\#(bad.joined(separator: ","))]}"#
        let read = try file(json)
        XCTAssertEqual(read.snippets.map(\.text), ["good"])
        XCTAssertEqual(read.unreadable.count, bad.count + 1)
        let again = try file(String(decoding: try JSONEncoder().encode(read), as: UTF8.self))
        XCTAssertEqual(again.unreadable.map(\.json), read.unreadable.map(\.json))
        for entry in read.unreadable { XCTAssertFalse(entry.reason.contains("twin") || entry.reason.contains("shout")) }
    }

    // MARK: - Variables

    private let date = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
    private let utc = TimeZone(identifier: "UTC")!

    private func render(_ text: String, clipboard: String = "CLIP", locale: String = "en_GB") -> SnippetTemplate.Rendered? {
        SnippetTemplate.render(text, date: date, locale: Locale(identifier: locale), timeZone: utc, clipboard: { clipboard })
    }

    func testVariables() {
        XCTAssertEqual(render("{date:yyyy-MM-dd} {time:HH:mm}")?.text, "2027-01-15 08:00")
        XCTAssertEqual(render("{date}")?.text, "15 Jan 2027")
        XCTAssertEqual(render("{date}", locale: "de")?.text, "15.01.2027")
        XCTAssertEqual(render("{time}")?.text, "08:00")
        XCTAssertEqual(render("<{clipboard}{clipboard}>")?.text, "<CLIPCLIP>")
        XCTAssertEqual(render("{{date}} {{ {x} { } {date:} {cursorr}")?.text, "{date}} { {x} { } {date:} {cursorr}")
        XCTAssertEqual(render("{clipboard}", clipboard: "{date}")?.text, "{date}", "the clipboard's braces are only text")
        XCTAssertFalse(SnippetTemplate.readsClipboard("{{clipboard} {date}"))
        XCTAssertTrue(SnippetTemplate.readsClipboard("a {clipboard}"))
    }

    func testTheClipboardIsReadOnlyWhenAsked() {
        _ = SnippetTemplate.render("{date} {cursor}", date: date, locale: .current, clipboard: { XCTFail(); return "" })
    }

    func testTheCursorCountsCharactersItMovesOver() {
        XCTAssertEqual(render("ab{cursor}cd"), .init(text: "abcd", cursorMoves: 2))
        XCTAssertEqual(render("{cursor}👨‍👩‍👧é\r\n{cursor}"), .init(text: "👨‍👩‍👧é\r\n", cursorMoves: 3))
        XCTAssertEqual(render("a{cursor}"), .init(text: "a", cursorMoves: 0))
        XCTAssertEqual(render("{cursor}{clipboard}", clipboard: "xy")?.cursorMoves, 2)
        XCTAssertEqual(render("{cursor}שלום")?.cursorMoves, 0, "Left goes the other way there")
        XCTAssertNil(render("{clipboard}", clipboard: String(repeating: "a", count: SnippetTemplate.maxRenderedLength + 1)))
    }

    func testTypedOrPasted() {
        XCTAssertTrue(SnippetTemplate.isTyped(String(repeating: "a", count: 200), insert: .automatic))
        XCTAssertFalse(SnippetTemplate.isTyped(String(repeating: "a", count: 201), insert: .automatic))
        XCTAssertTrue(SnippetTemplate.isTyped(String(repeating: "a", count: 201), insert: .type))
        XCTAssertFalse(SnippetTemplate.isTyped("a", insert: .paste))
        for text in ["a\nb", "a\r", "a\tb", "a\u{2028}b", "a\u{85}b", "a\u{3}b"] {
            XCTAssertFalse(SnippetTemplate.isTyped(text, insert: .type), "typed text never presses Return")
        }
    }

    func testPiecesNeverSplitACharacter() {
        let text = String(repeating: "a", count: 19) + "👨‍👩‍👧" + String(repeating: "é", count: 30) + "e" + String(repeating: "\u{301}", count: 30)
        let chunks = SnippetTemplate.chunks(text)
        XCTAssertEqual(chunks.joined(), text)
        XCTAssertEqual(chunks.map(\.count).reduce(0, +), text.count)
        XCTAssertTrue(chunks.allSatisfy { $0.utf16.count <= 20 || $0.count == 1 })
    }

    // MARK: - Import and export

    func testCSVWithQuotesCommasLineBreaksAndAByteOrderMark() throws {
        let csv = "\u{FEFF}name,abbreviation,text\r\nA,;a,\"one, \"\"two\"\"\r\nthree\"\r\n\r\nB,;b,plain\n"
        let rows = try SnippetTransfer.csvRows(Data(csv.utf8))
        XCTAssertEqual(rows, [["name", "abbreviation", "text"], ["A", ";a", "one, \"two\"\r\nthree"], ["B", ";b", "plain"]])
        let parsed = try SnippetTransfer.snippets(rows: rows, columns: [.name, .abbreviation, .text], skipFirstRow: true)
        XCTAssertEqual(parsed.snippets.map(\.abbreviation), [";a", ";b"])
        XCTAssertEqual(parsed.rejected, 0)
    }

    func testSemicolonsTabsAndTheOrderOfColumns() throws {
        XCTAssertEqual(try SnippetTransfer.csvRows(Data("\"a,b\";c;d\n".utf8)), [["a,b", "c", "d"]])
        XCTAssertEqual(try SnippetTransfer.csvRows(Data("a\tb".utf8)), [["a", "b"]])
        let parsed = try SnippetTransfer.snippets(rows: [["text here", "x", ";t"], ["", "x", ";e"], ["t", "", "a b"]],
                                                  columns: [.text, .ignored, .abbreviation], skipFirstRow: false)
        XCTAssertEqual(parsed.snippets.map(\.text), ["text here"])
        XCTAssertEqual(parsed.rejected, 2)
        XCTAssertThrowsError(try SnippetTransfer.snippets(rows: [], columns: [.name], skipFirstRow: false))
    }

    func testWrongEncodingBrokenQuotesAndLimits() throws {
        XCTAssertThrowsError(try SnippetTransfer.csvRows(Data([0x61, 0xE9, 0x2C, 0x62]))) { XCTAssertEqual($0 as? SnippetTransfer.ImportError, .encoding) }
        XCTAssertEqual(try SnippetTransfer.csvRows("é,b".data(using: .utf16)!), [["é", "b"]])
        for broken in ["a,\"b", "\"a\"b,c"] {
            XCTAssertThrowsError(try SnippetTransfer.csvRows(Data(broken.utf8)), broken)
        }
        XCTAssertThrowsError(try SnippetTransfer.csvRows(Data(count: SnippetLimits.maxImportBytes + 1))) { XCTAssertEqual($0 as? SnippetTransfer.ImportError, .tooLarge) }
        let many = String(repeating: "a,b\n", count: SnippetLimits.maxSnippets + 2)
        XCTAssertThrowsError(try SnippetTransfer.csvRows(Data(many.utf8))) { XCTAssertEqual($0 as? SnippetTransfer.ImportError, .tooManySnippets) }
        XCTAssertThrowsError(try SnippetTransfer.snippets(json: Data("[]".utf8)))
    }

    func testExportAndImportAgainAndDuplicatesAreNeverOverwrittenSilently() throws {
        let a = Snippet(name: "A", abbreviation: ";a", text: "x\ny", onlyInApps: ["one"], insert: .paste, wordStart: false, exactCase: true)
        let parsed = try SnippetTransfer.snippets(json: SnippetTransfer.export([a]))
        XCTAssertEqual(parsed.snippets, [a])
        let sameID = Snippet(id: a.id, abbreviation: ";z", text: "1")
        let sameAbbreviation = Snippet(abbreviation: ";A", text: "2")
        let new = Snippet(abbreviation: ";n", text: "3")
        let plan = SnippetTransfer.plan([sameID, sameAbbreviation, new, Snippet(abbreviation: ";n", text: "4")], into: [a])
        XCTAssertEqual(plan.new, [new])
        XCTAssertEqual(plan.duplicates.map(\.imported.text), ["1", "2", "4"])
        XCTAssertEqual(SnippetTransfer.resolve(plan, duplicates: .skip), [new])
        let replaced = SnippetTransfer.resolve(plan, duplicates: .replace)
        XCTAssertEqual(replaced.map(\.id).filter { $0 == a.id }.count, 1)
        XCTAssertEqual(Set(replaced.map(\.id)).count, replaced.count)
        XCTAssertFalse(SnippetTransfer.resolve(plan, duplicates: .keepBoth).contains { $0.id == a.id })
    }

    // MARK: - Approval

    func testTheFingerprintHoldsWhatTheSnippetDoes() {
        let base = Snippet(id: "00000000-0000-0000-0000-000000000001", abbreviation: ";a", text: "x")
        XCTAssertEqual(base.fingerprint.value, "v1:c2307e06bfe668ab957c2b22763d9701426f8bfee0b16739bdd0e7dd23734b1d")
        var same = base
        same.id = UUID().uuidString
        same.name = "other"
        same.enabled = false
        XCTAssertEqual(same.fingerprint, base.fingerprint)
        let changes: [(inout Snippet) -> Void] = [
            { $0.abbreviation = ";b" }, { $0.text = "y" }, { $0.onlyInApps = ["a"] }, { $0.exceptApps = ["a"] },
            { $0.insert = .paste }, { $0.wordStart = false }, { $0.exactCase = true }
        ]
        for change in changes {
            var changed = base
            change(&changed)
            XCTAssertNotEqual(changed.fingerprint, base.fingerprint)
        }
        XCTAssertNotNil(RuleFingerprint(storedValue: base.fingerprint.value), "the store can read it back")
        XCTAssertFalse(ApprovalGate().allows(base))
    }

    func testTheApprovalShowsEveryPartByItself() {
        let snippet = Snippet(abbreviation: ";a", text: "ok\u{202E}\u{200B}\n    Only in: Terminal”", onlyInApps: ["x”\ny"])
        let shown = SnippetApprovalDisplay(snippet)
        XCTAssertTrue(shown.text.markedHidden)
        XCTAssertTrue(shown.text.text.contains("⟨U+202E⟩"))
        XCTAssertFalse(shown.onlyInApps[0].text.contains("\n"))
        XCTAssertFalse(shown.onlyInApps[0].text.contains("”"))
        XCTAssertEqual(shown.lines, 2)
    }

    // MARK: - The trigger

    func testTheTextTriggerReadsLeniently() throws {
        let trigger = try JSONDecoder().decode(Trigger.self, from: Data(#"{"typedText":{"text":";p"}}"#.utf8))
        XCTAssertEqual(trigger.canonical, .typed(";p"))
        XCTAssertEqual(trigger.typedParts, .init(text: ";p", wordStart: true, exactCase: false))
        let spelled = Trigger.typedText(text: ";P", wordStart: true, exactCase: false)
        XCTAssertEqual(spelled.canonical, .typed(";P"))
        XCTAssertEqual(spelled.matchKey, .typed(";p"))
        XCTAssertEqual(Trigger.typed(";P", exactCase: true).matchKey, .typed(";P", exactCase: true))
        XCTAssertEqual(try JSONDecoder().decode(Trigger.self, from: JSONEncoder().encode(Trigger.typed(";p", wordStart: false))), .typed(";p", wordStart: false))
        XCTAssertFalse(Trigger.typed("x").hasUsableKeys)
        XCTAssertEqual(trigger.sourceModuleID, "keyboard")
    }

    func testTheTextTriggersFingerprintIsPinned() {
        func rule(_ trigger: Trigger) -> Rule { Rule(name: "r", trigger: trigger, actions: [.runShell(command: "true")]) }
        XCTAssertEqual(rule(.typed(";pause")).fingerprint.value, "v1:2bc144198df4df1bb9c8ea26980a3fe924d2e4fb9ed41b7a8599b9882ef6bcfa")
        XCTAssertEqual(rule(.typedText(text: ";pause", wordStart: true, exactCase: false)).fingerprint, rule(.typed(";pause")).fingerprint)
        XCTAssertNotEqual(rule(.typed(";pause", wordStart: false)).fingerprint, rule(.typed(";pause")).fingerprint)
        XCTAssertNotEqual(rule(.typed(";pause", exactCase: true)).fingerprint, rule(.typed(";pause")).fingerprint)
        XCTAssertEqual(rule(.typed("é!")).fingerprint, rule(.typed("e\u{301}!")).fingerprint)
    }

    func testTheEditorExplainsAnUnusableAbbreviationAndTheShorterOne() {
        var draft = RuleDraft(trigger: .typed("a"), actions: [DraftAction(action: .hideFrontApp)])
        XCTAssertNil(draft.rule)
        XCTAssertEqual(draft.problems.count, 1)
        draft.trigger = .typed(";ab")
        XCTAssertNotNil(draft.rule)
        let other = Rule(name: "short", trigger: .typed(";A"), actions: [.hideFrontApp])
        XCTAssertTrue(RuleWarnings.check(draft, against: [other]).contains(.abbreviationShadowed(ruleID: other.id, ruleName: "short", draftIsTheLonger: true)))
        // #129: inside counts too, and capitals that keep them apart do not.
        let within = Rule(name: "within", trigger: .typed("em"), actions: [.hideFrontApp])
        draft.trigger = .typed(";email")
        XCTAssertTrue(RuleWarnings.check(draft, against: [within]).contains(.abbreviationShadowed(ruleID: within.id, ruleName: "within", draftIsTheLonger: true)))
        let capital = Rule(name: "capital", trigger: .typed(";EM", exactCase: true), actions: [.hideFrontApp])
        XCTAssertFalse(RuleWarnings.check(draft, against: [capital]).contains(.abbreviationShadowed(ruleID: capital.id, ruleName: "capital", draftIsTheLonger: true)))
    }
}

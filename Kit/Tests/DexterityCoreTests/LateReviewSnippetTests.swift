import XCTest
@testable import DexterityCore

/// #129: the late review's findings about snippets and their files.
final class LateReviewSnippetTests: XCTestCase {
    private func file(_ json: String) throws -> SnippetFile { try JSONDecoder().decode(SnippetFile.self, from: Data(json.utf8)) }

    /// An entry without an id takes one from its place; a save moves entries, so that place's id may be another's already.
    func testAnIdGivenByThePlaceNeverCollidesWithOneInTheFile() throws {
        let taken = "00000000-0000-4000-8000-000000000001"
        for json in [#"{"snippets":[{"id":"ID","text":"a"},{"text":"b"}]}"#, #"{"snippets":[{"text":"b"},{"text":"c"},{"id":"ID","text":"a"}]}"#] {
            let read = try file(json.replacingOccurrences(of: "ID", with: taken))
            XCTAssertEqual(read.unreadable, [], json)
            XCTAssertEqual(Set(read.snippets.map(\.id)).count, read.snippets.count, json)
            XCTAssertEqual(read.snippets.first { $0.text == "a" }?.id, taken, "a written id stays")
            XCTAssertEqual(try file(json.replacingOccurrences(of: "ID", with: taken)), read, "the same at every read")
        }
    }

    /// A character longer than one key event holds would be cut.
    func testACharacterTooLongForOneKeyEventIsPasted() {
        let long = "e" + String(repeating: "\u{0301}", count: 20)
        XCTAssertEqual(long.count, 1)
        XCTAssertFalse(SnippetTemplate.isTyped(long, insert: .type))
        XCTAssertFalse(SnippetTemplate.isTyped("ok " + long, insert: .automatic))
        XCTAssertTrue(SnippetTemplate.isTyped("e\u{0301}", insert: .type))
    }

    /// The rules' key and the matcher fold capitals the same way, the final sigma too.
    func testACapitalSigmaIsOneLetterForTheKeyAndTheMatcher() throws {
        for written in ["ΟΣ", "Οσ", ";ος"] {
            let key = try XCTUnwrap(Trigger.typed(written).matchKey.typedParts)
            var matcher = AbbreviationMatcher(patterns: [key.pattern])
            var match: AbbreviationMatch?
            for character in written { match = matcher.type(character) }
            XCTAssertNotNil(match, written)
        }
    }

    func testAUTF8MarkBeforeAUTF16OneIsNoText() {
        let data = Data([0xEF, 0xBB, 0xBF, 0xFF, 0xFE, 0x61, 0x00, 0x62])
        XCTAssertThrowsError(try SnippetTransfer.csvRows(data))
    }

    /// A doubled quotation mark is text: it neither ends the field nor lets what follows count (#129).
    func testDoubledQuotesInTheFirstLineDoNotDecideTheDelimiter() throws {
        for (text, rows) in [
            ("\"12\"\" screen; 4K; IPS\",price\n", [["12\" screen; 4K; IPS", "price"]]),
            ("\"a\"\"\nb\";c;d\n", [["a\"\nb", "c", "d"]]),
            ("\"a\"\";\";b;c\nd,e;f;g\n", [["a\";", "b", "c"], ["d,e", "f", "g"]]),
            ("\"\"\"a;b;c\"\"\",d\n", [["\"a;b;c\"", "d"]])
        ] {
            XCTAssertEqual(try SnippetTransfer.csvRows(Data(text.utf8)), rows, text)
        }
    }

    func testAUTF32FileIsNotReadAsUTF16() {
        let data = Data([0xFF, 0xFE, 0x00, 0x00, 0x61, 0x00, 0x00, 0x00])
        XCTAssertThrowsError(try SnippetTransfer.csvRows(data)) { XCTAssertEqual($0 as? SnippetTransfer.ImportError, .encoding) }
    }

    /// A lone quotation mark inside a field is text: it must not hide the first line's delimiters.
    func testAQuoteInsideAFieldDoesNotHideTheDelimiter() throws {
        XCTAssertEqual(try SnippetTransfer.csvRows(Data("5\" pipe;;pp;Pipe\n".utf8)), [["5\" pipe", "", "pp", "Pipe"]])
        XCTAssertEqual(try SnippetTransfer.csvRows(Data("a;\"x,y,z\";c\n".utf8)), [["a", "x,y,z", "c"]])
    }

    func testAColumnThatOnlyALaterRowHasIsOffered() {
        let rows = Array(repeating: ["a", "b"], count: 25) + [["a", "b", "c", "d"]]
        XCTAssertEqual(SnippetTransfer.guessColumns(rows).count, 4)
    }
}

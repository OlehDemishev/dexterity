import XCTest
@testable import DexterityCore

/// What the review of the snippets window asked of the core (#109).
final class SnippetLimitsAndSearchTests: XCTestCase {
    func testACSVWithTooManyColumnsIsRefusedWhileItIsRead() throws {
        let most = SnippetLimits.maxImportColumns
        let fits = Array(repeating: "a", count: most).joined(separator: ",")
        XCTAssertEqual(try SnippetTransfer.csvRows(Data(fits.utf8)).first?.count, most)
        for text in [fits + ",", fits + ",b", "a,b\n" + fits + ",b", String(repeating: ",", count: 1_000_000)] {
            XCTAssertThrowsError(try SnippetTransfer.csvRows(Data(text.utf8))) { error in
                XCTAssertEqual(error as? SnippetTransfer.ImportError, .tooManyColumns)
            }
        }
    }

    func testEntriesWithoutAnIDAreNotTakenForThoseOfAnotherFile() throws {
        let one = Data(#"{"snippets":[{"text":"mine A"},{"text":"mine B"}]}"#.utf8)
        let other = Data(#"{"snippets":[{"text":"other 1"},{"text":"other 2"}]}"#.utf8)
        let mine = try SnippetTransfer.snippets(json: one).snippets
        let plan = SnippetTransfer.plan(try SnippetTransfer.snippets(json: other).snippets, into: mine)
        XCTAssertEqual(plan.new.map(\.text), ["other 1", "other 2"])
        XCTAssertEqual(plan.duplicates, [])
        // Dexterity's own file keeps the same id at every read.
        let read = { try JSONDecoder().decode(SnippetFile.self, from: one).snippets.map(\.id) }
        XCTAssertEqual(try read(), try read())
    }

    func testAPreviewSaysThatItWasCut() {
        XCTAssertEqual(SnippetMenu.preview("abc", length: 3), "abc")
        XCTAssertEqual(SnippetMenu.preview("abcd", length: 3), "abc…")
        XCTAssertTrue(SnippetMenu.preview(String(repeating: "i", count: 119) + " ; rm -rf ~").hasSuffix("…"))
    }

    func testThePreparedSearchIgnoresCaseAccentsAndWidthAndStaysInOnePart() {
        let entries = [Snippet(name: "Café", abbreviation: ";ab", text: "ＨＥＬＬＯ world"),
                       Snippet(name: "Straße", abbreviation: ";cd", text: "Ёлка")].map(SnippetMenuEntry.init)
        let search = SnippetMenu.Search(entries)
        XCTAssertEqual(search.matches("cafe"), [0])
        XCTAssertEqual(search.matches("  hello "), [0])
        XCTAssertEqual(search.matches("ёлк"), [1])
        XCTAssertEqual(search.matches("cafe\u{301}"), [0])
        XCTAssertEqual(search.matches(""), [0, 1])
        XCTAssertEqual(search.matches("é;a"), [], "a match reached from the name into the abbreviation")
        XCTAssertEqual(search.matches("zzz"), [])
    }

    func testAClashCanBeNamedAfterItWasFound() {
        let others = [SnippetAbbreviationClash.Other(name: "key", abbreviation: ";addr")]
        let found = SnippetAbbreviationClash.find(";ad", exactCase: false, others: others)
        XCTAssertEqual(found.map { $0.clash.renamed { $0 == "key" ? "Name" : "?" } }, [.startOf("Name")])
    }
}

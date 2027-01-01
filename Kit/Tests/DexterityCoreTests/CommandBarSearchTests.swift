import XCTest
@testable import DexterityCore

final class CommandBarSearchTests: XCTestCase {
    func testTheBeginningComesFirstThenAWordThenThePartsThenTheLetters() {
        let names = ["Snap left", "Left half", "Bereft", "Lock and fade out", "Mail"]
        XCTAssertEqual(CommandBarSearch.found(names, query: "left", name: { $0 }), ["Left half", "Snap left"])
        XCTAssertEqual(CommandBarSearch.found(names, query: "eft", name: { $0 }), ["Snap left", "Left half", "Bereft"])
        XCTAssertEqual(CommandBarSearch.found(names, query: "lft", name: { $0 }), ["Snap left", "Left half", "Lock and fade out"])
        XCTAssertEqual(CommandBarSearch.found(names, query: "  ", limit: 2, name: { $0 }), ["Snap left", "Left half"])
        XCTAssertEqual(CommandBarSearch.found(["Éditeur"], query: "edit", name: { $0 }).count, 1)
        XCTAssertTrue(CommandBarSearch.found(names, query: "zzz", name: { $0 }).isEmpty)
    }
}

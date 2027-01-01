import XCTest
@testable import DexterityCore

final class ShelfTests: XCTestCase {
    func testOnlyFilesOnceEachUpToTheLimit() {
        var shelf = Shelf()
        let file = URL(fileURLWithPath: "/tmp/a.txt")
        shelf.add([file, URL(string: "https://example.com/a")!, URL(fileURLWithPath: "/tmp/./a.txt")])
        XCTAssertEqual(shelf.files, [file])
        shelf.add((0..<200).map { URL(fileURLWithPath: "/tmp/\($0)") })
        XCTAssertEqual(shelf.files.count, Shelf.limit)
        shelf.remove(file)
        XCTAssertFalse(shelf.files.contains(file))
        shelf.clear()
        XCTAssertTrue(shelf.files.isEmpty)
    }
}

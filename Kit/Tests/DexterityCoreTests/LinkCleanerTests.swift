import XCTest
import DexterityCore

final class LinkCleanerTests: XCTestCase {
    func testTrackingGoesAndTheRestStays() {
        XCTAssertEqual(LinkCleaner.clean(" https://example.com/a%20b?utm_source=x&id=7&fbclid=y#part\n"), "https://example.com/a%20b?id=7#part")
        XCTAssertEqual(LinkCleaner.clean("https://example.com/?utm_medium=mail"), "https://example.com/")
        XCTAssertEqual(LinkCleaner.clean("https://www.youtube.com/watch?v=abc&si=123"), "https://www.youtube.com/watch?v=abc")
        XCTAssertEqual(LinkCleaner.clean("https://youtu.be/abc?si=123&t=10"), "https://youtu.be/abc?t=10")
    }

    func testWhatIsNotALinkOrHasNothingToTakeOffIsLeftAlone() {
        for text in ["", "hello", "https://example.com/?si=1", "https://example.com/?id=1", "file:///a?utm_source=1",
                     "see https://example.com/?utm_source=1", "https://notyoutube.com/?si=1"] {
            XCTAssertNil(LinkCleaner.clean(text), text)
        }
    }
}

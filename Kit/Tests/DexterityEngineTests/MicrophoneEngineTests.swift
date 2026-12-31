import XCTest
import DexterityCore
@testable import DexterityEngine

/// The action that mutes the microphone (roadmap step 6). A fake only: no test touches this Mac's microphone.
final class MicrophoneEngineTests: XCTestCase {
    func testTheActionTogglesAndSaysWhichWayItWent() {
        var muted = false
        let h = EngineHarness(microphone: {
            muted.toggle()
            return muted
        })
        defer { h.tearDown() }
        var shown: [String] = []
        let twice = expectation(description: "shown")
        twice.expectedFulfillmentCount = 2
        h.engine.onShowHUD = { shown.append($0); twice.fulfill() }
        h.engine.start()
        let action = Action.system(command: .toggleMicrophone)
        XCTAssertEqual(h.engine.execute(.runActions(actions: [action, action]), from: .ui), .ok)
        wait(for: [twice], timeout: 10)
        XCTAssertEqual(shown, ["Microphone off", "Microphone on"])
    }
}

/// The action that cleans the copied link, with a fake clipboard.
final class CleanLinkEngineTests: XCTestCase {
    func testTheCopiedLinkLosesItsTrackingOnce() {
        let clipboard = FakeClipboard()
        _ = clipboard.put("https://example.com/?id=1&utm_source=x")
        let h = EngineHarness(clipboard: clipboard)
        defer { h.tearDown() }
        var shown: [String] = []
        let twice = expectation(description: "shown")
        twice.expectedFulfillmentCount = 2
        h.engine.onShowHUD = { shown.append($0); twice.fulfill() }
        h.engine.start()
        let action = Action.system(command: .cleanLink)
        XCTAssertEqual(h.engine.execute(.runActions(actions: [action, action]), from: .ui), .ok)
        wait(for: [twice], timeout: 10)
        XCTAssertEqual(clipboard.puts.last, "https://example.com/?id=1")
        XCTAssertEqual(clipboard.puts.count, 2)
        XCTAssertEqual(shown, ["Tracking removed from the link", "No tracking to remove"])
    }
}

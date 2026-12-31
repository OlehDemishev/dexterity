import XCTest
import DexterityCore
@testable import DexterityEngine

/// The capture actions with a fake: no test looks at this Mac's screen.
final class CaptureEngineTests: XCTestCase {
    func testEachCaptureActionReachesTheCaptureAndItsWordsTheHUD() {
        var asked: [SystemCommand] = []
        let h = EngineHarness(capture: { command, say in
            asked.append(command)
            say(command.rawValue)
        })
        defer { h.tearDown() }
        let commands: [SystemCommand] = [.screenshotToClipboard, .screenshotToFile, .recordScreen, .copyTextFromScreen, .pickColor]
        XCTAssertEqual(commands, SystemCommand.allCases.filter(\.isCapture))
        let all = expectation(description: "shown")
        all.expectedFulfillmentCount = commands.count
        var shown: [String] = []
        h.engine.onShowHUD = { shown.append($0); all.fulfill() }
        h.engine.start()
        XCTAssertEqual(h.engine.execute(.runActions(actions: commands.map { .system(command: $0) }), from: .ui), .ok)
        wait(for: [all], timeout: 10)
        XCTAssertEqual(asked, commands)
        XCTAssertEqual(shown, commands.map(\.rawValue))
    }
}

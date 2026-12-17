import ApplicationServices
import XCTest
import DexterityCore
@testable import DexterityEngine

/// "Minimize window" (#19) without Accessibility: which handler takes it and which window it picks.
/// Nothing here touches a real window.
final class WindowMinimizerTests: XCTestCase {
    private struct FakeWindow: Equatable {
        var id: Int
        var fullScreen = false
        var minimizable = true
    }

    private func pick(_ candidates: [FakeWindow]) -> FakeWindow? {
        WindowMinimizer.pickWindow(
            from: candidates,
            same: { $0.id == $1.id },
            isFullScreen: \.fullScreen,
            canMinimize: \.minimizable
        )
    }

    func testWindowActionHandlerHandlesMinimize() {
        let handler = WindowActionHandler()
        XCTAssertTrue(handler.handles(.minimizeFrontWindow))
        XCTAssertTrue(handler.handles(.snapWindow(position: .center)))
        XCTAssertFalse(handler.handles(.closeFrontWindow))
        XCTAssertFalse(AppActionHandler().handles(.minimizeFrontWindow), "only the windows module minimizes")
    }

    func testFocusedWindowFirst() {
        XCTAssertEqual(pick([FakeWindow(id: 1), FakeWindow(id: 2)])?.id, 1)
    }

    func testASheetOrPanelFallsBackToTheMainWindow() {
        XCTAssertEqual(pick([FakeWindow(id: 1, minimizable: false), FakeWindow(id: 2)])?.id, 2)
    }

    func testFullScreenWindowIsSkipped() {
        XCTAssertNil(pick([FakeWindow(id: 1, fullScreen: true)]))
        XCTAssertNil(pick([FakeWindow(id: 1, fullScreen: true), FakeWindow(id: 1, fullScreen: true)]))
        XCTAssertEqual(pick([FakeWindow(id: 1, fullScreen: true), FakeWindow(id: 2)])?.id, 2)
    }

    func testNothingToMinimize() {
        XCTAssertNil(pick([]))
        XCTAssertNil(pick([FakeWindow(id: 1, minimizable: false), FakeWindow(id: 1, minimizable: false)]))
    }

    func testTimeoutIsShort() {
        XCTAssertGreaterThan(WindowMinimizer.messagingTimeout, 0)
        XCTAssertLessThanOrEqual(WindowMinimizer.messagingTimeout, 2)
    }

    func testOnlyErrorsAboutTheWholeAppOrWindowAreFatal() {
        for error in [AXError.cannotComplete, .invalidUIElement, .apiDisabled] {
            XCTAssertTrue(AXHelpers.isFatal(error), "\(error.rawValue)")
        }
        for error in [AXError.success, .noValue, .attributeUnsupported, .failure, .illegalArgument] {
            XCTAssertFalse(AXHelpers.isFatal(error), "\(error.rawValue)")
        }
    }
}

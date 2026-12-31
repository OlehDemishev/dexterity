import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The pictures of an app's windows above its Dock icon (ADR-0066 point 7), with fakes: no permission is asked, no window of
/// this Mac is read or raised.
final class DockPreviewTests: XCTestCase {
    private final class System: DockPreviewSystem {
        var allowed = true
        var asked = 0
        var raised: [UInt32] = []
        var bundle = "test.app"
        let dockIcon = CGRect(x: 480, y: 730, width: 60, height: 60)
        func requestAccess() { asked += 1 }
        func screen(at point: CGPoint) -> CGRect? { CGRect(x: 0, y: 0, width: 1000, height: 800) }
        func icon(at point: CGPoint) -> DockIcon? {
            dockIcon.contains(point) ? DockIcon(pid: 7, bundleID: bundle, frame: dockIcon) : nil
        }
        func windows(of pid: pid_t) -> [DockPreviewWindow] {
            [DockPreviewWindow(id: 1, title: "a", frame: .zero, image: nil), DockPreviewWindow(id: 2, title: "b", frame: .zero, image: nil)]
        }
        func raise(_ window: DockPreviewWindow, pid: pid_t) { raised.append(window.id) }
    }

    private final class Pointer: PointerMovements {
        var onMove: ((CGPoint) -> Void)?
        var onPress: (() -> Void)?
        var watching = false
        func watch(_ on: Bool) { watching = on }
    }

    private let system = System()
    private let pointer = Pointer()
    private var shown: [DockPreviewPanelState?] = []
    private var allowedToShow = true
    private var excluded: Set<String> = []

    private func controller() -> DockPreviewController {
        let c = DockPreviewController(system: system, pointer: pointer, mayShow: { [unowned self] in allowedToShow },
                                      excluded: { [unowned self] in excluded }, show: { [unowned self] in shown.append($0) })
        c.configure(enabled: true)
        return c
    }

    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func rest(_ c: DockPreviewController, at point: CGPoint = CGPoint(x: 500, y: 760)) {
        pointer.onMove?(point)
        c.rested()
        c.flush()
        wait(0.05)
    }

    func testRestingOnAnIconShowsItsWindowsAndLeavingTakesThemAway() {
        let c = controller()
        rest(c)
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(shown[0]?.windows.map(\.id), [1, 2])
        XCTAssertLessThan(shown[0]!.frame.maxY, system.dockIcon.minY)
        // On the way to the panel and on it: it stays.
        pointer.onMove?(CGPoint(x: 500, y: 700))
        pointer.onMove?(CGPoint(x: shown[0]!.frame.midX, y: shown[0]!.frame.midY))
        wait(0.45)
        XCTAssertEqual(shown.count, 1)
        pointer.onMove?(CGPoint(x: 100, y: 100))
        wait(0.45)
        XCTAssertEqual(shown.count, 2)
        XCTAssertNil(shown[1])
    }

    func testAPickRaisesThatWindowOnce() {
        let c = controller()
        rest(c)
        c.pick(2)
        c.pick(2)
        c.flush()
        XCTAssertEqual(system.raised, [2])
        XCTAssertNil(shown.last!)
    }

    func testNothingIsShownWithoutThePermissionWhilePausedOrForAnExcludedApp() {
        let c = controller()
        system.allowed = false
        rest(c)
        system.allowed = true
        allowedToShow = false
        rest(c)
        allowedToShow = true
        excluded = ["test.app"]
        rest(c)
        XCTAssertTrue(shown.isEmpty)
        XCTAssertEqual(system.asked, 0)
    }

    func testAnAnswerThatComesAfterTheEndShowsNothing() {
        let c = controller()
        pointer.onMove?(CGPoint(x: 500, y: 760))
        c.rested()
        c.close()
        c.flush()
        wait(0.05)
        XCTAssertTrue(shown.isEmpty)
        // A press elsewhere and switching off close what is shown.
        rest(c)
        pointer.onPress?()
        XCTAssertNil(shown.last!)
        rest(c)
        c.configure(enabled: false)
        XCTAssertNil(shown.last!)
        XCTAssertFalse(pointer.watching)
    }

    func testThePanelStaysOnTheScreenBesideADockAtASide() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 400, height: 200)
        let left = DockHover.place(size, icon: CGRect(x: 4, y: 10, width: 60, height: 60), screen: screen)
        XCTAssertEqual(left.minX, 76)
        XCTAssertEqual(left.minY, 8)
        let right = DockHover.place(size, icon: CGRect(x: 936, y: 700, width: 60, height: 60), screen: screen)
        XCTAssertEqual(right.maxX, 924)
        XCTAssertLessThanOrEqual(right.maxY, 792)
    }

    func testMacOSIsAskedForScreenRecordingOnlyWhenThePicturesAreSwitchedOn() {
        system.allowed = false
        let h = EngineHarness(windowsModule: WindowsModule(), dockPreviews: system)
        defer { h.tearDown() }
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "windows", enabled: true), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.saveWindowSettings(WindowSettings(gap: 4)), from: .ui), .ok)
        XCTAssertEqual(system.asked, 0)
        XCTAssertEqual(h.engine.execute(.saveWindowSettings(WindowSettings(dockPreviews: true)), from: .ui), .ok)
        XCTAssertEqual(system.asked, 1)
        XCTAssertEqual(h.engine.execute(.saveWindowSettings(WindowSettings(gap: 4, dockPreviews: true)), from: .ui), .ok)
        XCTAssertEqual(system.asked, 1, "already on: not asked again")
    }

    func testTheSettingIsKeptAndOffByDefault() {
        var module = ModuleSettings(enabled: true)
        XCTAssertFalse(WindowSettings(settings: module).dockPreviews)
        WindowSettings(dockPreviews: true).write(into: &module)
        XCTAssertTrue(WindowSettings(settings: module).dockPreviews)
    }
}

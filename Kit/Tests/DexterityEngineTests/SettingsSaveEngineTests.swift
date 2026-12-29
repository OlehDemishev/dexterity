import XCTest
import DexterityCore
@testable import DexterityEngine

/// #129: a general setting that cannot be written is not kept either, and the command says so. A temp folder only.
final class SettingsSaveEngineTests: XCTestCase {
    private var h: EngineHarness!

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        h.engine.start()
    }

    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var folder: URL { h.store.shapesURL.deletingLastPathComponent() }

    func testGestureSettingsThatCannotBeSavedAreNotKept() throws {
        let before = h.engine.settings.gestures
        var asked = before
        asked.invertY.toggle()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        guard case .failed = h.engine.execute(.updateGestureSettings(settings: asked), from: .ui) else { return XCTFail("said ok") }
        XCTAssertEqual(h.engine.settings.gestures, before)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertEqual(h.engine.execute(.updateGestureSettings(settings: asked), from: .ui), .ok)
        XCTAssertEqual(h.engine.settings.gestures, asked)
    }

    func testACrashMarkThatCannotBeSavedIsSaidAndNotKept() throws {
        let before = h.engine.settings.crashReportsShownUntil
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        guard case .failed = h.engine.execute(.markCrashReportShown(crashDate: Date()), from: .ui) else { return XCTFail("said ok") }
        XCTAssertEqual(h.engine.settings.crashReportsShownUntil, before)
    }
}

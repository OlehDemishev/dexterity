import XCTest
import DexterityCore
@testable import DexterityEngine

/// Crash logs as the fake engine sees them. Never the real DiagnosticReports folder. Called on the
/// crash report queue.
final class FakeCrashLogs: CrashLogReading, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [CrashLogFile] = []
    private var calls: [Date] = []

    func add(_ file: CrashLogFile) {
        lock.lock()
        files.append(file)
        lock.unlock()
    }

    /// The `modifiedAfter` of every look so far.
    var looks: [Date] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func crashLogs(modifiedAfter after: Date) -> [CrashLogFile] {
        lock.lock()
        defer { lock.unlock() }
        calls.append(after)
        return files.filter { $0.modified > after }
    }
}

/// A made-up Dexterity crash log (see the core tests for the privacy checks on the full format).
func syntheticCrashLog(name: String = "Dexterity-2026-01-02-030405.ips", modified: Date, user: String = "zelda.quokka") -> CrashLogFile {
    let header = #"{"app_name":"Dexterity","app_version":"9.8.7","build_version":"42","bundleID":"app.dexterity","bug_type":"309","os_version":"macOS 15.1 (24B83)","incident_id":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"}"#
    let body = """
    {"modelCode":"Mac99,1","cpuType":"ARM-64","crashReporterKey":"11111111-2222-3333-4444-555555555555",
     "procPath":"/Users/\(user)/Applications/Dexterity.app/Contents/MacOS/Dexterity",
     "bundleInfo":{"CFBundleShortVersionString":"9.8.7","CFBundleVersion":"42","CFBundleIdentifier":"app.dexterity"},
     "osVersion":{"train":"macOS 15.1","build":"24B83"},
     "exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV","subtype":"KERN_INVALID_ADDRESS at 0x10"},
     "termination":{"namespace":"SIGNAL","code":11,"indicator":"Segmentation fault: 11"},
     "asi":{"libsystem_c.dylib":["\(user) typed a secret"]},
     "faultingThread":0,
     "threads":[{"queue":"com.apple.main-thread","frames":[{"imageIndex":0,"symbol":"Engine.fire()","symbolLocation":8,"imageOffset":100}]}],
     "usedImages":[{"name":"Dexterity","path":"/Users/\(user)/Applications/Dexterity.app/Contents/MacOS/Dexterity"}]}
    """
    return CrashLogFile(name: name, modified: modified, text: header + "\n" + body)
}

final class CrashReportEngineTests: XCTestCase {
    private var roots: [URL] = []
    private var engines: [Engine] = []
    private let clock = TestClock()
    private let crashLogs = FakeCrashLogs()
    private let system = SystemInfo(appVersion: "9.9.0", appBuild: "50", macOSVersion: "15.2 (24C101)",
                                    macModel: "Mac99,2", architecture: "arm64", privateWords: ["zelda.quokka"])

    override func tearDown() {
        engines.forEach { $0.stop() }
        roots.forEach { try? FileManager.default.removeItem(at: $0) }
        super.tearDown()
    }

    /// One launch of the app on the config folder `root`. A new root is the very first launch.
    private func launch(root: URL? = nil, delays: [TimeInterval] = [0], crashLogs: CrashLogReading? = nil) -> (Engine, URL) {
        let root = root ?? makeTempRoot()
        if !roots.contains(root) { roots.append(root) }
        let clock = self.clock
        let system = self.system
        let modules: [DexterityModule] = [FakeTrackpadModule(), FakeKeyboardModule(), FakeModule(id: "windows")]
        let engine = Engine(store: makeStore(root: root, clock: clock), dependencies: EngineDependencies(
            makeModules: { modules },
            makeActionHandlers: { _ in [] },
            isAccessibilityTrusted: { true },
            requestAccessibility: {},
            loginItem: FakeLoginItem(),
            systemPreferences: FakeSystemPreferences(),
            crashLogs: crashLogs ?? self.crashLogs,
            crashScanDelays: delays,
            systemInfo: { system },
            now: { clock.now }
        ))
        engines.append(engine)
        engine.start()
        return (engine, root)
    }

    private func waitForPending(_ engine: Engine, timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !engine.status.crashReportPending && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(engine.status.crashReportPending, "no crash report", file: file, line: line)
    }

    /// Lets queued scans finish.
    private func settle(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func report(_ engine: Engine) throws -> (ProblemReport, String?) {
        guard case .problemReport(let report, let recording) = engine.execute(.getProblemReport, from: .ui) else {
            XCTFail("no report")
            throw CancellationError()
        }
        return (report, recording)
    }

    func testFirstLaunchSetsTheMarkAndNeverBringsUpOlderCrashes() throws {
        crashLogs.add(syntheticCrashLog(modified: clock.now - 3600))
        let (engine, root) = launch()
        settle()
        XCTAssertFalse(engine.status.crashReportPending)
        XCTAssertNil(try report(engine).0.crash)
        XCTAssertEqual(crashLogs.looks, [], "the first launch does not even look")
        XCTAssertEqual(engine.settings.crashReportsShownUntil?.date, clock.now)
        engine.stop()

        // Next launch: the old crash is still before the mark.
        clock.advance(60)
        let (second, _) = launch(root: root)
        settle()
        XCTAssertFalse(second.status.crashReportPending)
        XCTAssertEqual(crashLogs.looks.count, 1)
    }

    func testACrashAfterTheMarkIsOfferedOnceWhetherSentOrNot() throws {
        let (first, root) = launch()
        first.stop()
        let crashDate = clock.now + 30
        crashLogs.add(syntheticCrashLog(modified: crashDate))
        clock.advance(60)

        let (second, _) = launch(root: root)
        waitForPending(second)
        let (report, _) = try report(second)
        XCTAssertEqual(report.crash?.date, crashDate)
        XCTAssertEqual(report.crash?.exceptionType, "EXC_BAD_ACCESS")
        XCTAssertEqual(report.appVersion, "9.8.7 (42)", "the version that crashed")
        XCTAssertEqual(report.modules, ["keyboard", "trackpad", "windows"])

        // Nothing about the user leaks, even through the engine.
        let text = report.issue(whatHappened: "").body
        for secret in ["zelda", "/Users/", "11111111-2222", "AAAAAAAA-BBBB", "typed a secret"] {
            XCTAssertFalse(text.contains(secret), secret)
        }

        XCTAssertEqual(second.execute(.markCrashReportShown(crashDate: crashDate), from: .ui), .ok)
        XCTAssertFalse(second.status.crashReportPending)
        XCTAssertNil(try self.report(second).0.crash)
        second.stop()

        // The mark is on disk: the next launch does not offer it again.
        clock.advance(60)
        let (third, _) = launch(root: root)
        settle()
        XCTAssertFalse(third.status.crashReportPending)
        XCTAssertEqual(third.settings.crashReportsShownUntil?.date.timeIntervalSinceReferenceDate ?? 0,
                       crashDate.timeIntervalSinceReferenceDate, accuracy: 0.001)
    }

    func testACrashLogWrittenAfterLaunchIsFoundByALaterLook() {
        let (first, root) = launch()
        first.stop()
        clock.advance(60)
        let (second, _) = launch(root: root, delays: [0, 0.3, 0.6])
        settle(0.15)
        XCTAssertFalse(second.status.crashReportPending)
        crashLogs.add(syntheticCrashLog(modified: clock.now - 1))
        waitForPending(second)
        XCTAssertEqual(crashLogs.looks.count, 2, "stops looking once found")
    }

    func testLooksAFewTimesThenStops() {
        let (first, root) = launch()
        first.stop()
        clock.advance(60)
        let (second, _) = launch(root: root, delays: [0, 0.05, 0.1])
        settle(0.5)
        XCTAssertEqual(crashLogs.looks.count, 3)
        settle(0.2)
        XCTAssertEqual(crashLogs.looks.count, 3, "no polling for ever")
        XCTAssertFalse(second.status.crashReportPending)
    }

    func testStoppingCancelsTheLooks() {
        let (first, root) = launch()
        first.stop()
        clock.advance(60)
        crashLogs.add(syntheticCrashLog(modified: clock.now - 1))
        let (second, _) = launch(root: root, delays: [0.2])
        second.stop()
        settle(0.4)
        XCTAssertEqual(crashLogs.looks.count, 0)
        XCTAssertFalse(second.status.crashReportPending)
    }

    func testOtherAppsAndOtherFilesAreIgnored() {
        let (first, root) = launch()
        first.stop()
        clock.advance(60)
        var other = syntheticCrashLog(name: "Dexterity-x.ips", modified: clock.now - 1)
        other.text = other.text.replacingOccurrences(of: "app.dexterity", with: "com.example.other")
        crashLogs.add(other)
        crashLogs.add(syntheticCrashLog(name: "Dexterity-x.diag", modified: clock.now - 1))
        let (second, _) = launch(root: root, delays: [0])
        settle()
        XCTAssertFalse(second.status.crashReportPending)
    }

    func testAReportWithoutACrashDescribesThisMac() throws {
        let (engine, root) = launch()
        let (report, recording) = try report(engine)
        XCTAssertNil(report.crash)
        XCTAssertEqual(report.appVersion, "9.9.0 (50)")
        XCTAssertEqual(report.macOSVersion, "15.2 (24C101)")
        XCTAssertEqual(report.macModel, "Mac99,2")
        XCTAssertNil(recording)

        // The newest touch recording is offered, as a local path outside the report.
        let recordings = root.appendingPathComponent("recordings")
        try writeText("{}\n", to: recordings.appendingPathComponent("a.dexterity-touches.jsonl"))
        try writeText("x", to: recordings.appendingPathComponent("notes.txt"))
        XCTAssertEqual(try self.report(engine).1.map { URL(fileURLWithPath: $0).lastPathComponent }, "a.dexterity-touches.jsonl")
    }

    func testDisabledModulesAreNotListed() throws {
        let (engine, _) = launch()
        engine.execute(.setModuleEnabled(moduleID: "windows", enabled: false), from: .ui)
        XCTAssertEqual(try report(engine).0.modules, ["keyboard", "trackpad"])
    }

    func testOnlyTheUserCanReadOrHideTheReport() {
        let (engine, _) = launch()
        XCTAssertEqual(engine.execute(.getProblemReport, from: .http), .denied(reason: "http may not: \(Command.getProblemReport.summary)"))
        if case .needsConfirmation = engine.execute(.getProblemReport, from: .mcp) {} else { XCTFail("mcp must ask") }
        let mark = Command.markCrashReportShown(crashDate: clock.now)
        if case .denied = engine.execute(mark, from: .http) {} else { XCTFail("http must not hide crashes") }
        if case .denied = engine.execute(mark, from: .url) {} else { XCTFail("url must not hide crashes") }
    }

    func testWithoutACrashSourceNothingIsWritten() {
        let root = makeTempRoot()
        roots.append(root)
        let engine = Engine(store: makeStore(root: root, clock: clock), dependencies: EngineDependencies(
            makeModules: { [] }, makeActionHandlers: { _ in [] }, isAccessibilityTrusted: { true },
            requestAccessibility: {}, loginItem: FakeLoginItem(), systemPreferences: FakeSystemPreferences()
        ))
        engines.append(engine)
        engine.start()
        XCTAssertNil(engine.settings.crashReportsShownUntil)
    }
}

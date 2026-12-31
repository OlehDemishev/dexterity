import XCTest
@testable import DexterityCore

/// A made-up crash log in the macOS `.ips` format (line 1: JSON header, rest: JSON body), shaped like
/// the real ones but with invented values. Every field that must never reach a report holds one of
/// `SyntheticCrash.secrets`.
enum SyntheticCrash {
    static let userName = "zelda.quokka"
    static let fullName = "Zelda Quokka"
    static let computerName = "Zeldas-Secret-MacBook"
    static let crashReporterKey = "11111111-2222-3333-4444-555555555555"
    static let incident = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
    static let bootSession = "99999999-8888-7777-6666-555555555555"
    static let deviceID = "12345678-ABCD-EF01-2345-6789ABCDEF01"
    static let ruleName = "Open my diary rule"
    static let appTheUserUses = "com.example.SecretBankingApp"
    static let windowTitle = "Bank statement December.pdf"
    static let asiMessage = "*** Terminating app: password=hunter2 in window"
    static let teamID = "ZZTEAM1234"
    static let email = "zelda@example.org"

    static var secrets: [String] {
        [userName, fullName, "Zelda", "Quokka", computerName, crashReporterKey, incident, bootSession, deviceID,
         ruleName, appTheUserUses, windowTitle, "hunter2", "password", teamID, email, "/Users/", "~/",
         "Library/Application Support", "0x000000019b8a1ae0", "procPath", "diary", "Banking", "statement"]
    }

    static let header: [String: Any] = [
        "app_name": "Dexterity", "timestamp": "2026-01-02 03:04:05.00 +0100", "app_version": "9.8.7",
        "slice_uuid": "01234567-89ab-cdef-0123-456789abcdef", "build_version": "42", "platform": 1,
        "bundleID": "app.dexterity", "share_with_app_devs": 0, "is_first_party": 0, "bug_type": "309",
        "os_version": "macOS 15.1 (24B83)", "roots_installed": 0, "name": "Dexterity", "incident_id": incident
    ]

    static func body(frames: Int = 6, extraBacktraceLines: Int = 0) -> [String: Any] {
        let home = "/Users/\(userName)"
        var threadFrames: [[String: Any]] = [
            ["imageOffset": 4021884, "symbol": "+[NSApplication _crashOnException:]", "symbolLocation": 268, "imageIndex": 1],
            ["imageOffset": 17079896, "imageIndex": 1],
            // A symbol that somehow carries a path and the user's name.
            ["imageOffset": 12, "symbol": "closure in \(home)/Projects/thing.swift", "symbolLocation": 4, "imageIndex": 0],
            ["imageOffset": 30156, "symbol": "static DexterityApp.$main()", "symbolLocation": 40, "imageIndex": 0],
            // An image index that does not exist.
            ["imageOffset": 1, "imageIndex": 99]
        ]
        while threadFrames.count < frames {
            threadFrames.append(["imageOffset": 1000 + threadFrames.count, "symbol": "Swift.deep(_:)", "symbolLocation": threadFrames.count, "imageIndex": 2])
        }
        return [
            "uptime": 12000, "procRole": "Default", "version": 2, "userID": 501, "modelCode": "Mac99,1",
            "osVersion": ["train": "macOS 15.1", "build": "24B83", "releaseType": "User"],
            "captureTime": "2026-01-02 03:04:01.0000 +0100", "incident": incident, "pid": 4321,
            "translated": false, "cpuType": "ARM-64", "procName": "Dexterity",
            "procPath": "\(home)/Applications/Dexterity.app/Contents/MacOS/Dexterity",
            "bundleInfo": ["CFBundleShortVersionString": "9.8.7", "CFBundleVersion": "42", "CFBundleIdentifier": "app.dexterity"],
            "storeInfo": ["deviceIdentifierForVendor": deviceID, "thirdParty": true],
            "parentProc": "launchd", "coalitionName": "app.dexterity", "crashReporterKey": crashReporterKey,
            "codeSigningID": "app.dexterity", "codeSigningTeamID": teamID, "bootSessionUUID": bootSession,
            "exception": ["codes": "0x0000000000000001, 0x000000019b8a1ae0", "type": "EXC_BREAKPOINT", "signal": "SIGTRAP"],
            "termination": ["flags": 0, "code": 5, "namespace": "SIGNAL", "indicator": "Trace/BPT trap: 5",
                            "byProc": "exc handler", "reasons": ["Library not loaded: \(home)/lib.dylib"],
                            "details": [windowTitle]],
            "asi": ["AppKit": [asiMessage, ruleName, windowTitle]],
            "asiBacktraces": ["""
            0   CoreFoundation                      0x00000001953f57b0 __exceptionPreprocess + 176
            1   libobjc.A.dylib                     0x000000019105065c objc_exception_throw + 88
            2   AppKit                              0x000000019b8a1ae0 -[NSWindow(NSDisplayCycle) _postWindowNeedsUpdateConstraints] + 1716
            3   Dexterity                           0x0000000100004000 Dexterity + 16384
            this line is not a frame and mentions \(ruleName)
            4   My Plugin Framework                 0x0000000100008000 0x100000000 + 32768
            """ + (0..<extraBacktraceLines).map {
                "\n\($0 + 5)   SwiftUICore                         0x00000001a1f4a1e4 $s7SwiftUI25ViewGraphRootValueUpdaterPAAE14graphDidChangeyyF + \($0)"
            }.joined()],
            "faultingThread": 0,
            "threads": [
                ["triggered": true, "id": 1234, "queue": "com.apple.main-thread", "frames": threadFrames,
                 "threadState": ["x": [["value": 1]]]],
                ["id": 1235, "name": windowTitle, "queue": appTheUserUses, "frames": []]
            ],
            "usedImages": [
                ["source": "P", "arch": "arm64", "base": 4367056896, "uuid": "34718ab1-e5b0-3897-a105-69153c6dafd1",
                 "path": "\(home)/Applications/Dexterity.app/Contents/MacOS/Dexterity", "name": "Dexterity"],
                ["source": "P", "arch": "arm64e", "base": 1, "path": "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit", "name": "AppKit"],
                ["source": "P", "path": "\(home)/Library/Application Support/x/libswiftCore.dylib", "name": "libswiftCore.dylib"]
            ],
            "vmSummary": "Writable regions \(home) \(windowTitle)",
            "legacyInfo": ["threadTriggered": ["queue": "com.apple.main-thread"]],
            "trialInfo": ["rollouts": [["rolloutId": "699d4a6bb3c59721f0815d4a"]]],
            "extra": email
        ]
    }

    static func text(header: [String: Any] = header, body: [String: Any] = body()) -> String {
        json(header) + "\n" + json(body, pretty: true)
    }

    static func json(_ object: [String: Any], pretty: Bool = false) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static let system = SystemInfo(
        appVersion: "9.9.0", appBuild: "50", macOSVersion: "15.2 (24C101)", macModel: "Mac99,2",
        architecture: "arm64", privateWords: [userName, fullName, computerName]
    )

    static let date = Date(timeIntervalSinceReferenceDate: 790_000_000)
}

final class CrashLogParsingTests: XCTestCase {
    private let scrubber = ReportScrubber(privateWords: SyntheticCrash.system.privateWords)

    func testReadsTheAllowedFields() throws {
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(), date: SyntheticCrash.date, scrubber: scrubber))
        XCTAssertEqual(log.appVersion, "9.8.7 (42)")
        XCTAssertEqual(log.macOSVersion, "15.1 (24B83)")
        XCTAssertEqual(log.macModel, "Mac99,1")
        XCTAssertEqual(log.architecture, "arm64")
        XCTAssertEqual(log.crash.date, SyntheticCrash.date)
        XCTAssertEqual(log.crash.exceptionType, "EXC_BREAKPOINT")
        XCTAssertEqual(log.crash.signal, "SIGTRAP")
        XCTAssertEqual(log.crash.termination, "SIGNAL, code 5, Trace/BPT trap: 5")
        XCTAssertEqual(log.crash.crashedThread, 0)
        XCTAssertTrue(log.crash.crashedThreadIsMain)
        XCTAssertEqual(log.crash.frames.map(\.text), [
            "AppKit  +[NSApplication _crashOnException:] + 268",
            "AppKit + 17079896",
            "Dexterity  closure in <path> + 4",
            "Dexterity  static DexterityApp.$main() + 40",
            "??? + 1",
            "libswiftCore.dylib  Swift.deep(_:) + 5"
        ])
        XCTAssertEqual(log.crash.exceptionBacktrace.map(\.text), [
            "CoreFoundation  __exceptionPreprocess + 176",
            "libobjc.A.dylib  objc_exception_throw + 88",
            "AppKit  -[NSWindow(NSDisplayCycle) _postWindowNeedsUpdateConstraints] + 1716",
            "Dexterity + 16384",
            "My Plugin Framework + 32768"
        ])
    }

    func testNoSecretEverReachesTheReport() throws {
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(), date: SyntheticCrash.date, scrubber: scrubber))
        let report = ProblemReport.make(system: SyntheticCrash.system, modules: ["keyboard", "trackpad"], crashLog: log)
        let draft = report.issue(whatHappened: "")
        let everything = [draft.title, draft.body, draft.url.absoluteString.removingPercentEncoding ?? ""]
            + [String(decoding: try JSONEncoder().encode(report), as: UTF8.self)]
        for text in everything {
            for secret in SyntheticCrash.secrets {
                XCTAssertFalse(text.localizedCaseInsensitiveContains(secret), "“\(secret)” leaked into:\n\(text)")
            }
        }
    }

    func testUserNameInAnAllowedFieldIsRedacted() throws {
        var body = SyntheticCrash.body()
        body["modelCode"] = "Mac1,1 zelda.quokka"
        body["exception"] = ["type": "EXC_BAD_ACCESS", "signal": "SIGSEGV",
                             "subtype": "KERN_INVALID_ADDRESS at 0x10 Zeldas-Secret-MacBook \(SyntheticCrash.email)"]
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date, scrubber: scrubber))
        XCTAssertEqual(log.macModel, "Mac1,1 <redacted>")
        XCTAssertEqual(log.crash.exceptionSubtype, "KERN_INVALID_ADDRESS at 0x10 <redacted> <email>")
    }

    func testOnlyDexterityCrashesAreRead() {
        var header = SyntheticCrash.header
        header["bundleID"] = "com.example.other"
        XCTAssertNil(CrashLog.parse(SyntheticCrash.text(header: header), date: SyntheticCrash.date))

        // A file without a header bundle id is judged by the body.
        header.removeValue(forKey: "bundleID")
        XCTAssertNotNil(CrashLog.parse(SyntheticCrash.text(header: header), date: SyntheticCrash.date))
        var body = SyntheticCrash.body()
        body["bundleInfo"] = ["CFBundleIdentifier": "com.example.other"]
        XCTAssertNil(CrashLog.parse(SyntheticCrash.text(header: header, body: body), date: SyntheticCrash.date))

        // Not a crash (a CPU or hang report).
        header = SyntheticCrash.header
        header["bug_type"] = "202"
        XCTAssertNil(CrashLog.parse(SyntheticCrash.text(header: header), date: SyntheticCrash.date))
    }

    func testBrokenFilesNeverCrashAndFallBackToNoStack() throws {
        let headerOnly = SyntheticCrash.json(SyntheticCrash.header)
        let full = SyntheticCrash.text()
        let cases: [String] = [
            headerOnly,
            headerOnly + "\n",
            headerOnly + "\n{ not json",
            String(full.prefix(full.count / 2)),
            headerOnly + "\n" + String(repeating: "[", count: 100_000),
            headerOnly + "\n[1, 2, 3]",
            headerOnly + "\n" + SyntheticCrash.json(["threads": "nope", "faultingThread": 7, "usedImages": 3,
                                                     "exception": "x", "termination": [1], "asiBacktraces": [5]])
        ]
        for text in cases {
            let log = try XCTUnwrap(CrashLog.parse(text, date: SyntheticCrash.date), String(text.prefix(80)))
            XCTAssertEqual(log.crash.frames, [])
            XCTAssertEqual(log.appVersion, "9.8.7 (42)")
            XCTAssertEqual(log.macOSVersion, "15.1 (24B83)")
            let body = ProblemReport.make(system: SystemInfo(), modules: [], crashLog: log).issue(whatHappened: "").body
            XCTAssertTrue(body.contains("_The crash log had no readable stack._") || !log.crash.exceptionBacktrace.isEmpty)
        }
        for junk in ["", "\n", "garbage", "{}", "{}\n{}", String(repeating: "{", count: 10_000), "\u{0}\u{1}"] {
            XCTAssertNil(CrashLog.parse(junk, date: SyntheticCrash.date))
        }
    }

    func testAHugeFileIsCutAndStillGivesAReport() throws {
        var body = SyntheticCrash.body()
        body["vmSummary"] = String(repeating: "x", count: CrashLog.maxFileSize + 10)
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date))
        XCTAssertEqual(log.crash.frames, [], "the cut body cannot be read")
        XCTAssertEqual(log.appVersion, "9.8.7 (42)")
    }

    func testStacksAreCappedAndAtMostMaxFrames() throws {
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: SyntheticCrash.body(frames: 500)), date: SyntheticCrash.date))
        XCTAssertEqual(log.crash.frames.count, CrashLog.maxFrames)
    }

    func testNewestPicksTheLatestDexterityCrashAfterTheMark() {
        let mark = SyntheticCrash.date
        let other = SyntheticCrash.text(header: SyntheticCrash.header.merging(["bundleID": "com.example.x"]) { $1 })
        let files = [
            CrashLogFile(name: "Dexterity-old.ips", modified: mark - 10, text: SyntheticCrash.text()),
            CrashLogFile(name: "Dexterity-same.ips", modified: mark + 0.001, text: SyntheticCrash.text()),
            CrashLogFile(name: "Dexterity-new.ips", modified: mark + 20, text: SyntheticCrash.text()),
            CrashLogFile(name: "Dexterity-newest-not-ours.ips", modified: mark + 30, text: other),
            CrashLogFile(name: "Other-newest.ips", modified: mark + 40, text: SyntheticCrash.text()),
            CrashLogFile(name: "Dexterity-newest.diag", modified: mark + 50, text: SyntheticCrash.text())
        ]
        XCTAssertEqual(CrashLog.newest(in: files, after: mark)?.crash.date, mark + 20)
        XCTAssertNil(CrashLog.newest(in: files, after: mark + 20))
        XCTAssertNil(CrashLog.newest(in: Array(files.prefix(2)), after: mark), "within the mark's precision")
    }
}

final class ReportScrubberTests: XCTestCase {
    func testCleans() {
        let s = ReportScrubber(privateWords: ["zelda", "ab"])
        XCTAssertEqual(s.clean("Trace/BPT trap: 5"), "Trace/BPT trap: 5")
        // The rest of the value after the first path is dropped: where a path ends is not known (#10 review).
        XCTAssertEqual(s.clean("at /Users/x/y and ~/z and @rpath/a/b"), "at <path>")
        XCTAssertEqual(s.clean("Zelda's key 11111111-2222-3333-4444-555555555555"), "<redacted>'s key <id>")
        XCTAssertEqual(s.clean("tab\there\nnew `code`"), "tab here new 'code'")
        XCTAssertEqual(s.clean("about"), "about", "words shorter than 3 are ignored")
        XCTAssertEqual(s.clean(String(repeating: "a", count: 500), maxLength: 10)?.count, 10)
        XCTAssertNil(s.clean("  \n "))
        XCTAssertNil(s.clean(nil))
    }
}

final class ProblemReportTextTests: XCTestCase {
    private func crashReport(frames: Int = 6) throws -> ProblemReport {
        let scrubber = ReportScrubber(privateWords: SyntheticCrash.system.privateWords)
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: SyntheticCrash.body(frames: frames)),
                                               date: SyntheticCrash.date, scrubber: scrubber))
        return ProblemReport.make(system: SyntheticCrash.system, modules: ["trackpad", "keyboard"], crashLog: log)
    }

    func testCrashReportPrefersTheCrashedVersion() throws {
        let report = try crashReport()
        XCTAssertEqual(report.appVersion, "9.8.7 (42)")
        XCTAssertEqual(report.macOSVersion, "15.1 (24B83)")
        XCTAssertEqual(report.macModel, "Mac99,1")
        XCTAssertEqual(report.modules, ["keyboard", "trackpad"])
        XCTAssertEqual(report.issueTitle, "Crash: EXC_BREAKPOINT (SIGTRAP) in Dexterity 9.8.7 (42)")
    }

    func testReportWithoutACrashUsesThisMac() {
        let report = ProblemReport.make(system: SyntheticCrash.system, modules: [], crashLog: nil)
        XCTAssertEqual(report.appVersion, "9.9.0 (50)")
        XCTAssertEqual(report.macOSVersion, "15.2 (24C101)")
        XCTAssertNil(report.crash)
        XCTAssertEqual(report.issueTitle, "Problem report in Dexterity 9.9.0 (50)")
        let body = report.issue(whatHappened: "  It froze.  ", touchRecordingAttached: true).body
        XCTAssertEqual(body, """
        ### What happened?

        It froze.

        A touch recording is attached below (touch positions only, no keys).

        ### Mac

        - Dexterity: 9.9.0 (50)
        - macOS: 15.2 (24C101)
        - Mac: Mac99,2, arm64
        - Modules on: none

        _Made with Report a Problem in Dexterity. Nothing else was collected._
        """)
    }

    func testCrashBodyLayout() throws {
        let body = try crashReport().issue(whatHappened: "").body
        XCTAssertTrue(body.hasPrefix("### What happened?\n\n_Not filled in._\n\n### Crash\n\n- Exception: EXC_BREAKPOINT (SIGTRAP)\n"))
        XCTAssertTrue(body.contains("- Termination: SIGNAL, code 5, Trace/BPT trap: 5\n- Crashed thread: 0 (main thread)\n"))
        XCTAssertTrue(body.contains("**Crashed thread**\n\n```text\n0   AppKit  +[NSApplication _crashOnException:] + 268\n"))
        XCTAssertTrue(body.contains("**Exception backtrace**"))
        XCTAssertFalse(body.contains("shortened"))
        XCTAssertTrue(body.contains("- Modules on: keyboard, trackpad"))
    }

    /// What the window shows is byte for byte what the link sends.
    func testShownTextEqualsTheLinksText() throws {
        let tricky = "A & B + C = #1 ?x=1&y=2 100% 🙂👩‍💻 \"quoted\" <tag>\nsecond line\r\nthird\ttab é ü"
        for report in [try crashReport(), ProblemReport.make(system: SyntheticCrash.system, modules: [], crashLog: nil)] {
            let draft = report.issue(whatHappened: tricky)
            XCTAssertTrue(draft.body.contains(tricky))
            let items = try XCTUnwrap(URLComponents(url: draft.url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(items.map(\.name), ["title", "body"])
            XCTAssertEqual(items.first { $0.name == "body" }?.value, draft.body)
            XCTAssertEqual(items.first { $0.name == "title" }?.value, draft.title)
            XCTAssertTrue(draft.url.absoluteString.hasPrefix("https://github.com/OlehDemishev/dexterity/issues/new?title="))
            // Nothing outside unreserved ASCII and percent escapes: no raw &, +, #, spaces or newlines.
            let query = try XCTUnwrap(draft.url.query)
            XCTAssertEqual(query.components(separatedBy: "&").count, 2)
            XCTAssertFalse(query.contains("+") || query.contains("#") || query.contains(" ") || query.contains("\n"))
        }
    }

    func testLongStacksAreShortenedFirstAndSaySo() throws {
        let report = try crashReport(frames: 60)
        let full = report.issue(whatHappened: "", maxURLLength: 1_000_000)
        XCTAssertFalse(full.body.contains("shortened"))
        XCTAssertGreaterThan(full.url.absoluteString.utf8.count, 3000)

        let short = report.issue(whatHappened: "Short words stay.", maxURLLength: 3000)
        XCTAssertLessThanOrEqual(short.url.absoluteString.utf8.count, 3000)
        XCTAssertTrue(short.body.contains("_The stack was shortened to fit in a link._"))
        XCTAssertTrue(short.body.contains("more frames not shown"))
        XCTAssertTrue(short.body.contains("Short words stay."), "the user's words are shortened only after the stack")
        XCTAssertFalse(short.body.contains("This text was shortened"))
        let sent = URLComponents(url: short.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value
        XCTAssertEqual(sent, short.body)
    }

    func testHugeUserTextIsShortenedToFitTheDefaultLimit() throws {
        let words = String(repeating: "Everything broke 🙂 & + # ", count: 2000)
        for report in [try crashReport(frames: 60), ProblemReport.make(system: SyntheticCrash.system, modules: [], crashLog: nil)] {
            let draft = report.issue(whatHappened: words)
            XCTAssertLessThanOrEqual(draft.url.absoluteString.utf8.count, IssueDraft.maxURLLength)
            XCTAssertGreaterThan(draft.url.absoluteString.utf8.count, IssueDraft.maxURLLength - 200, "uses the room it has")
            XCTAssertTrue(draft.body.contains("_This text was shortened to fit in a link._"))
            XCTAssertTrue(draft.body.contains("### Mac"))
            let sent = URLComponents(url: draft.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value
            XCTAssertEqual(sent, draft.body)
        }
    }

    func testDefaultReportFitsTheLimit() throws {
        let draft = try crashReport(frames: 60).issue(whatHappened: "")
        XCTAssertLessThanOrEqual(draft.url.absoluteString.utf8.count, IssueDraft.maxURLLength)
    }
}

final class CrashReportMarkTests: XCTestCase {
    func testOldConfigWithoutTheMarkStillDecodes() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"schemaVersion":1,"showHUD":false}"#.utf8))
        XCTAssertNil(settings.crashReportsShownUntil)
        XCTAssertFalse(settings.showHUD)
    }

    func testMarkIsWrittenAsReadableTextAndRoundTrips() throws {
        let date = Date(timeIntervalSince1970: 1_798_000_000.25)
        let settings = AppSettings(crashReportsShownUntil: Timestamp(date))
        let json = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        XCTAssertTrue(json.contains(#""crashReportsShownUntil":"2026-12-23T"#), json)
        let back = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(try XCTUnwrap(back.crashReportsShownUntil?.date.timeIntervalSince1970), date.timeIntervalSince1970, accuracy: 0.001)
    }

    func testUnreadableMarkCountsAsMissingAndKeepsTheRest() throws {
        for value in [#""yesterday""#, "12", "null", "{}"] {
            let json = #"{"showHUD":false,"crashReportsShownUntil":"# + value + "}"
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertNil(settings.crashReportsShownUntil, value)
            XCTAssertFalse(settings.showHUD)
        }
        let plain = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"crashReportsShownUntil":"2026-12-17T10:00:00Z"}"#.utf8))
        XCTAssertNotNil(plain.crashReportsShownUntil, "hand-written dates without fractions are read")
    }
}

extension CommandPolicyTests {
    // Problem reports (#10): the user reads them before anything leaves the Mac (ADR-0015).
    func testProblemReportPolicy() {
        let read = Command.getProblemReport
        let mark = Command.markCrashReportShown(crashDate: SyntheticCrash.date)
        XCTAssertEqual(read.risk, .read)
        XCTAssertEqual(mark.risk, .modify)
        for command in [read, mark] {
            XCTAssertEqual(Transport.ui.decision(for: command), .allow)
            XCTAssertEqual(Transport.cli.decision(for: command), .allow)
            XCTAssertEqual(Transport.url.decision(for: command), .deny)
            XCTAssertEqual(Transport.http.decision(for: command), .deny, "a local process must not read or hide it")
            XCTAssertEqual(Transport.mcp.decision(for: command), .deny, "over MCP it would leave the Mac")
        }
        XCTAssertEqual(Transport.mcp.decision(for: .listRules), .deny, "nor the rules' text (ADR-0073)")
    }

    func testProblemReportCommandsRoundTripAsJSON() throws {
        for command in [Command.getProblemReport, .markCrashReportShown(crashDate: SyntheticCrash.date)] {
            let data = try JSONEncoder().encode(command)
            XCTAssertEqual(try JSONDecoder().decode(Command.self, from: data), command)
        }
    }
}

// MARK: - Review of PR #29

final class ReportScrubberPathTests: XCTestCase {
    private let s = ReportScrubber()

    func testPathsNeverLeakTheirTail() {
        let leaks: [(String, String)] = [
            ("/Users/alice/My Project/File.swift", "<path>"),
            ("closure in /Users/alice/My Project/File.swift line 3", "closure in <path>"),
            ("(~/secret)", "(<path>"),
            ("path=~/foo bar", "path=<path>"),
            // A word with two slashes is dropped from its start, quote included.
            ("\"/Volumes/Work Drive/x\"", "<path>"),
            ("see file:///Users/alice/x.txt", "see <path>"),
            ("file:/private/var/x", "<path>"),
            ("C:\\Users\\alice\\x", "C:<path>"),
            ("Library not loaded: @rpath/My Thing.framework/My Thing", "Library not loaded: <path>"),
            ("loaded ~alice/Documents/x", "loaded <path>"),
            ("in Users/alice/Desktop", "in <path>"),
            ("relative ./My Stuff/x", "relative <path>"),
            ("tmp/alice/x y", "<path>"),
            ("x $HOME/Documents", "x <path>")
        ]
        for (input, expected) in leaks {
            let cleaned = s.clean(input, maxLength: 300)
            XCTAssertEqual(cleaned, expected, input)
            for word in ["alice", "secret", "foo", "Work Drive", "Project", "Documents", "Desktop", "Stuff", "My Thing"] {
                XCTAssertFalse(cleaned?.contains(word) ?? false, "\(word) in \(cleaned ?? "")")
            }
        }
    }

    func testSymbolsAndReasonsStayReadable() {
        let readable = [
            "Trace/BPT trap: 5",
            "Segmentation fault: 11",
            "KERN_INVALID_ADDRESS at 0x0000000000000010",
            "+[NSApplication _crashOnException:]",
            "-[NSView _updateConstraintsForSubtreeIfNeededCollectingViewsWithInvalidBaselines:]",
            "__45-[NSView updateConstraintsForSubtreeIfNeeded]_block_invoke_2",
            "-[NSWindow(NSDisplayCycle) _postWindowNeedsUpdateConstraints]",
            "CA::Transaction::run_commit_handlers(CATransactionPhase)",
            "std::__1::vector<int, std::__1::allocator<int>>::operator/=(int)",
            "$s7SwiftUI13NSHostingViewC14setNeedsUpdateyyF",
            "closure #1 in Engine.fire(_:reportUnmatched:)",
            "specialized runApp<A>(_:)",
            "static Int./ infix(_:_:)",
            "static DexterityApp.$main()",
            "objc_exception_throw"
        ]
        for symbol in readable {
            XCTAssertEqual(s.clean(symbol, maxLength: 300), symbol)
        }
    }

    func testPrivateWordsAreReplacedInOnePass() {
        let s = ReportScrubber(privateWords: ["Ted", "Red", "Ted Red"])
        XCTAssertEqual(s.clean("Ted Red and red ted"), "<redacted> and <redacted> <redacted>")
        XCTAssertEqual(ReportScrubber(privateWords: ["red"]).clean("Red red"), "<redacted> <redacted>")
    }

    func testTinyOrInvalidLengthsNeverTrap() {
        XCTAssertNil(s.clean("abc", maxLength: 0))
        XCTAssertNil(s.clean("abc", maxLength: -5))
        XCTAssertEqual(s.clean("abc", maxLength: 1), "…")
        XCTAssertEqual(s.clean("abc", maxLength: 3), "abc")
        XCTAssertEqual(s.clean("abcd", maxLength: 3), "ab…")
    }
}

final class CrashLogStrictnessTests: XCTestCase {
    func testAnEmptySymbolFallsBackToTheImageOffset() throws {
        var body = SyntheticCrash.body()
        body["threads"] = [["queue": "x", "frames": [
            ["imageIndex": 1, "symbol": "", "symbolLocation": 4, "imageOffset": 777],
            ["imageIndex": 1, "symbol": "\n\t", "symbolLocation": 5, "imageOffset": 888]
        ]]]
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date))
        XCTAssertEqual(log.crash.frames.map(\.text), ["AppKit + 777", "AppKit + 888"])
    }

    func testBooleansAreNotNumbersAndNumbersAreNotBooleans() throws {
        var body = SyntheticCrash.body()
        body["faultingThread"] = true
        body["translated"] = 1
        body["termination"] = ["namespace": "SIGNAL", "code": true]
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date))
        XCTAssertNil(log.crash.crashedThread)
        XCTAssertEqual(log.crash.frames, [])
        XCTAssertEqual(log.architecture, "arm64", "1 is not true")
        XCTAssertEqual(log.crash.termination, "SIGNAL")

        body = SyntheticCrash.body()
        body["threads"] = [["frames": [["imageIndex": true, "symbol": "f", "symbolLocation": false]]]]
        body["translated"] = true
        let other = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date))
        XCTAssertEqual(other.crash.frames.map(\.text), ["???  f"])
        XCTAssertEqual(other.architecture, "arm64 (Rosetta)")
    }

    func testNewerNonCrashLogsDoNotHideACrash() {
        let mark = SyntheticCrash.date
        var hang = SyntheticCrash.header
        hang["bug_type"] = "288"
        var files = (1...3).map {
            CrashLogFile(name: "Dexterity-\($0).ips", modified: mark + 100 + Double($0), text: SyntheticCrash.text(header: hang))
        }
        files.append(CrashLogFile(name: "Dexterity-crash.ips", modified: mark + 50, text: SyntheticCrash.text()))
        XCTAssertEqual(CrashLog.newest(in: files, after: mark)?.crash.date, mark + 50)
    }

    func testABacktraceIsSplitOnlyUpToMaxFrames() throws {
        let log = try XCTUnwrap(CrashLog.parse(
            SyntheticCrash.text(body: SyntheticCrash.body(extraBacktraceLines: 5000)), date: SyntheticCrash.date))
        XCTAssertLessThanOrEqual(log.crash.exceptionBacktrace.count, CrashLog.maxFrames)
        XCTAssertGreaterThan(log.crash.exceptionBacktrace.count, 50)
    }
}

final class IssueLinkBudgetTests: XCTestCase {
    func testTheLinkFitsWhatGitHubAcceptsAfterTheLoginRedirect() {
        XCTAssertEqual(IssueDraft.maxURLLength, 3900)
    }

    func testWithBothStacksTheBacktraceGetsTheRoom() throws {
        let scrubber = ReportScrubber(privateWords: SyntheticCrash.system.privateWords)
        let log = try XCTUnwrap(CrashLog.parse(
            SyntheticCrash.text(body: SyntheticCrash.body(frames: 40, extraBacktraceLines: 55)),
            date: SyntheticCrash.date, scrubber: scrubber))
        XCTAssertEqual(log.crash.frames.count, 40)
        // 61 lines: the first 60 are split off, one of them is not a frame.
        XCTAssertEqual(log.crash.exceptionBacktrace.count, 59)
        let report = ProblemReport.make(system: SyntheticCrash.system, modules: ["keyboard", "trackpad"], crashLog: log)
        let draft = report.issue(whatHappened: "It crashed when I swiped. 🙂")
        XCTAssertLessThanOrEqual(draft.url.absoluteString.utf8.count, 3900)

        let sections = draft.body.components(separatedBy: "**Exception backtrace**")
        XCTAssertEqual(sections.count, 2)
        let crashedShown = sections[0].components(separatedBy: "\n").filter { $0.range(of: #"^\d+ +"#, options: .regularExpression) != nil }
        let backtraceShown = sections[1].components(separatedBy: "\n").filter { $0.range(of: #"^\d+ +"#, options: .regularExpression) != nil }
        XCTAssertEqual(crashedShown.count, IssueDraft.crashedThreadFramesWithBacktrace)
        XCTAssertGreaterThan(backtraceShown.count, IssueDraft.crashedThreadFramesWithBacktrace)
        XCTAssertTrue(draft.body.contains("_The stack was shortened to fit in a link._"))
        XCTAssertTrue(draft.body.contains("It crashed when I swiped. 🙂"))
        XCTAssertEqual(URLComponents(url: draft.url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "body" }?.value, draft.body)
    }

    func testWithoutABacktraceTheCrashedThreadKeepsItsRoom() throws {
        var body = SyntheticCrash.body(frames: 60)
        body.removeValue(forKey: "asiBacktraces")
        let log = try XCTUnwrap(CrashLog.parse(SyntheticCrash.text(body: body), date: SyntheticCrash.date))
        let draft = ProblemReport.make(system: SyntheticCrash.system, modules: [], crashLog: log).issue(whatHappened: "")
        let shown = draft.body.components(separatedBy: "\n").filter { $0.range(of: #"^\d+ +"#, options: .regularExpression) != nil }
        XCTAssertGreaterThan(shown.count, IssueDraft.crashedThreadFramesWithBacktrace)
        XCTAssertLessThanOrEqual(draft.url.absoluteString.utf8.count, IssueDraft.maxURLLength)
    }

    func testAPastedMegabyteIsCutQuicklyAndFits() {
        let report = ProblemReport.make(system: SyntheticCrash.system, modules: [], crashLog: nil)
        let huge = String(repeating: "x🙂&", count: 350_000)
        let start = Date()
        let draft = report.issue(whatHappened: huge)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
        XCTAssertLessThanOrEqual(draft.url.absoluteString.utf8.count, IssueDraft.maxURLLength)
        XCTAssertTrue(draft.body.contains("_This text was shortened to fit in a link._"))
    }
}

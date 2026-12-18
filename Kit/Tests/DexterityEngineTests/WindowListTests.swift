import XCTest
import CoreGraphics
import DexterityCore
@testable import DexterityEngine

/// What the window server and the apps say, in memory. Never this Mac's real windows or Accessibility.
private final class FakeSources: WindowSources {
    var candidatesList: [WindowCandidate] = []
    var descriptionsByPid: [Int32: [WindowDescription]] = [:]
    /// These apps never answer (until `release`).
    var hung: Set<Int32> = []
    private let gate = DispatchSemaphore(value: 0)

    func candidates() -> [WindowCandidate] { candidatesList }

    func descriptions(pid: Int32) -> [WindowDescription] {
        if hung.contains(pid) { gate.wait() }
        return descriptionsByPid[pid] ?? []
    }

    func release() { for _ in 0..<10 { gate.signal() } }
}

/// The list of windows (#88, ADR-0044): order from the window server, titles from the apps matched by frame, a hung
/// app that never delays it, and what the window server's entries are filtered by.
final class WindowListTests: XCTestCase {
    private func candidate(_ number: UInt32, pid: Int32, _ frame: CGRect, name: String = "App") -> WindowCandidate {
        WindowCandidate(windowNumber: number, pid: pid, appName: name, bundleID: "test.\(pid)", frame: frame)
    }

    private let frameA = CGRect(x: 0, y: 25, width: 800, height: 600)
    private let frameB = CGRect(x: 100, y: 100, width: 500, height: 400)

    func testTheOrderIsTheWindowServersAndTheTitlesComeFromTheAppsByFrame() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(3, pid: 10, frameB), candidate(2, pid: 20, frameA), candidate(1, pid: 10, frameA)]
        sources.descriptionsByPid = [
            10: [WindowDescription(title: "Back", frame: frameA), WindowDescription(title: "Front", frame: frameB)],
            20: [WindowDescription(title: "Other", frame: frameA.offsetBy(dx: 2, dy: -2))]
        ]
        let list = WindowListBuilder(sources: sources).list()
        XCTAssertEqual(list.map(\.windowNumber), [3, 2, 1], "front to back, as the window server has them")
        XCTAssertEqual(list.map(\.title), ["Front", "Other", "Back"], "within a few points counts as the same place")
    }

    func testAWindowTheAppDoesNotKnowIsListedUnderTheAppsName() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA, name: "Mail")]
        sources.descriptionsByPid = [10: [WindowDescription(title: "Elsewhere", frame: frameB)]]
        let list = WindowListBuilder(sources: sources).list()
        XCTAssertEqual(list.map(\.title), [""])
        XCTAssertEqual(list.map(\.displayTitle), ["Mail"])
    }

    func testTwoWindowsInTheSamePlaceTakeTheirTitlesOneEach() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA), candidate(2, pid: 10, frameA)]
        sources.descriptionsByPid = [10: [WindowDescription(title: "One", frame: frameA), WindowDescription(title: "Two", frame: frameA)]]
        let list = WindowListBuilder(sources: sources).list()
        XCTAssertEqual(Set(list.map(\.title)), ["One", "Two"])
    }

    func testAHungAppOnlyLosesItsTitlesAndNeverDelaysTheList() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA), candidate(2, pid: 20, frameB), candidate(3, pid: 30, frameA)]
        sources.descriptionsByPid = [
            10: [WindowDescription(title: "Fine", frame: frameA)],
            20: [WindowDescription(title: "Never", frame: frameB)],
            30: [WindowDescription(title: "Also fine", frame: frameA)]
        ]
        sources.hung = [20]
        let started = Date()
        let list = WindowListBuilder(sources: sources, perAppTimeout: 0.3).list()
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "the hung app costs the timeout, once, not more")
        XCTAssertEqual(list.map(\.windowNumber), [1, 2, 3], "its window is still listed")
        XCTAssertEqual(list.map(\.title), ["Fine", "", "Also fine"])
        sources.release()
    }

    func testManyHungAppsCostOneTimeoutNotOneEach() {
        let sources = FakeSources()
        let pids: [Int32] = Array(1...8)
        sources.candidatesList = pids.map { candidate(UInt32($0), pid: $0, frameA) }
        sources.hung = Set(pids)
        let started = Date()
        let list = WindowListBuilder(sources: sources, perAppTimeout: 0.3).list()
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        XCTAssertEqual(list.count, 8)
        sources.release()
    }

    // MARK: - What the window server lists

    private func info(_ number: UInt32, pid: Int32, layer: Int = 0, alpha: Double = 1,
                      _ frame: CGRect = CGRect(x: 0, y: 0, width: 400, height: 300)) -> [String: Any] {
        [kCGWindowNumber as String: number, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
         kCGWindowAlpha as String: alpha, kCGWindowBounds as String: frame.dictionaryRepresentation as Any]
    }

    func testOnlyOrdinaryVisibleWindowsOfRegularAppsThatAreNotDexteritysAreListed() {
        let raw: [[String: Any]] = [
            info(1, pid: 10),                                    // kept
            info(2, pid: 99),                                    // Dexterity's own
            info(3, pid: 10, layer: 25),                         // the menu bar, a popup
            info(4, pid: 20),                                    // an app that is not a regular one
            info(5, pid: 10, alpha: 0),                          // invisible
            info(6, pid: 10, CGRect(x: 0, y: 0, width: 30, height: 30)),  // a sliver
            info(7, pid: 30),                                    // kept, behind the first
            [kCGWindowNumber as String: UInt32(8)]               // nothing else known: skipped
        ]
        var asked: [Int32] = []
        let found = SystemWindowSources.candidates(from: raw, own: 99) { pid in
            asked.append(pid)
            return pid == 20 ? nil : ("App \(pid)", "test.\(pid)")
        }
        XCTAssertEqual(found.map(\.windowNumber), [1, 7], "in the window server's order")
        XCTAssertEqual(found.map(\.appName), ["App 10", "App 30"])
        XCTAssertEqual(asked.filter { $0 == 10 }.count, 1, "an app is looked up once")
        XCTAssertFalse(asked.contains(99), "Dexterity is dropped before anything is asked about it")
    }

    func testNeitherTheDefaultNorTheFakeTouchesTheRealWindows() {
        XCTAssertEqual(NoWindowList().list(), [])
        XCTAssertFalse(NoWindowList().raise(WindowSwitchEntry(windowNumber: 1, pid: 1, appName: "x")))
        XCTAssertTrue(EngineDependencies(makeModules: { [] }, makeActionHandlers: { _ in [] }, isAccessibilityTrusted: { true },
                                         requestAccessibility: {}, loginItem: FakeLoginItem()).windows is NoWindowList)
    }
}

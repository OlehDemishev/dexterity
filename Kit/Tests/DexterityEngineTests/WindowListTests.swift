import XCTest
import CoreGraphics
import DexterityCore
@testable import DexterityEngine

/// A window of an app, as Accessibility would hand it out. `alive` false: closed, or its process is gone.
private final class FakeElement {
    let name: String
    var alive = true
    init(_ name: String) { self.name = name }
}

/// What the window server and the apps say, in memory. Never this Mac's real windows or Accessibility.
private final class FakeSources: WindowSources {
    private let lock = NSLock()
    var candidatesList: [WindowCandidate] = []
    /// An app that is not here does not answer.
    var answers: [Int32: AppWindows] = [:]
    /// These apps never answer (until `release`).
    var hung: Set<Int32> = []
    private let gate = DispatchSemaphore(value: 0)
    private(set) var queries: [(pid: Int32, titles: Bool)] = []
    private(set) var raisedNames: [String] = []

    func candidates() -> [WindowCandidate] { candidatesList }

    func windows(pid: Int32, titles: Bool, deadline: TimeInterval) -> AppWindows? {
        lock.lock(); queries.append((pid, titles)); lock.unlock()
        if hung.contains(pid) { _ = gate.wait(timeout: .now() + 5) }
        return answers[pid]
    }

    func raise(_ element: AnyObject) -> Bool {
        guard let element = element as? FakeElement else { return false }
        lock.lock(); defer { lock.unlock() }
        raisedNames.append(element.name)
        return element.alive
    }

    func release() { for _ in 0..<10 { gate.signal() } }
}

/// The list of windows (#88, ADR-0044): order from the window server, titles and the windows themselves from the
/// apps matched by frame, the window that was listed is the one that is raised, a hung app that never delays it.
final class WindowListTests: XCTestCase {
    private func candidate(_ number: UInt32, pid: Int32, _ frame: CGRect, name: String = "App") -> WindowCandidate {
        WindowCandidate(windowNumber: number, pid: pid, appName: name, bundleID: "test.\(pid)", frame: frame)
    }

    private func described(_ title: String, _ frame: CGRect, minimized: Bool = false, _ element: String? = nil) -> WindowDescription {
        WindowDescription(title: title, frame: frame, minimized: minimized, element: FakeElement(element ?? title))
    }

    private let frameA = CGRect(x: 0, y: 25, width: 800, height: 600)
    private let frameB = CGRect(x: 100, y: 100, width: 500, height: 400)

    func testTheOrderIsTheWindowServersAndTheTitlesComeFromTheAppsByFrame() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(3, pid: 10, frameB), candidate(2, pid: 20, frameA), candidate(1, pid: 10, frameA)]
        sources.answers = [
            10: AppWindows(windows: [described("Back", frameA), described("Front", frameB)]),
            20: AppWindows(windows: [described("Other", frameA.offsetBy(dx: 2, dy: -2))])
        ]
        let list = WindowListBuilder(sources: sources).list(token: 1)
        XCTAssertEqual(list.map(\.windowNumber), [3, 2, 1], "front to back, as the window server has them")
        XCTAssertEqual(list.map(\.title), ["Front", "Other", "Back"], "within a few points counts as the same place")
    }

    // MARK: - The window that was listed is the one raised

    func testTheRaisedWindowIsTheListedElementEvenWhenTwoAreAlikeInFrameAndTitle() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA), candidate(2, pid: 10, frameA)]
        sources.answers = [10: AppWindows(windows: [described("Same", frameA, "first"), described("Same", frameA, "second")])]
        let builder = WindowListBuilder(sources: sources)
        let list = builder.list(token: 1)
        XCTAssertEqual(list.map(\.title), ["Same", "Same"])
        XCTAssertTrue(builder.raise(list[1], token: 1))
        XCTAssertTrue(builder.raise(list[0], token: 1))
        XCTAssertEqual(sources.raisedNames, ["second", "first"], "each entry raises its own window")
        XCTAssertTrue(sources.queries.allSatisfy { $0.titles }, "nothing was looked for again")
        XCTAssertEqual(sources.queries.count, 1, "the app was asked once, when the list was made")
    }

    func testAStaleElementRaisesNothingAndNothingElseInItsPlace() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA)]
        let gone = described("Gone", frameA, "gone")
        sources.answers = [10: AppWindows(windows: [gone, described("Twin", frameA, "twin")])]
        let builder = WindowListBuilder(sources: sources)
        let list = builder.list(token: 1)
        (gone.element as? FakeElement)?.alive = false
        XCTAssertFalse(builder.raise(list[0], token: 1))
        XCTAssertEqual(sources.raisedNames, ["gone"], "only that window was tried, no other of the app")
        XCTAssertEqual(sources.queries.count, 1, "and the app was not asked again")
    }

    func testAListIsForgottenAndListsDoNotMixTheirWindows() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA)]
        sources.answers = [10: AppWindows(windows: [described("One", frameA)])]
        let builder = WindowListBuilder(sources: sources)
        let first = builder.list(token: 1)
        sources.answers = [10: AppWindows(windows: [described("Two", frameA)])]
        let second = builder.list(token: 2)
        builder.forget(token: 1)
        XCTAssertFalse(builder.raise(first[0], token: 1), "forgotten")
        XCTAssertTrue(builder.raise(second[0], token: 2), "the newer list is its own")
        XCTAssertEqual(sources.raisedNames, ["Two"])
        builder.forget(token: 2)
        XCTAssertFalse(builder.raise(second[0], token: 2))
        XCTAssertFalse(builder.raise(second[0], token: 99), "a list nobody made")
    }

    // MARK: - Minimized windows and helper windows

    func testAMinimizedWindowIsNeverMatched() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA), candidate(2, pid: 20, frameA)]
        sources.answers = [
            10: AppWindows(windows: [described("Minimized", frameA, minimized: true, "min"), described("Visible", frameA, "vis")]),
            20: AppWindows(windows: [described("Only minimized", frameA, minimized: true)])
        ]
        let builder = WindowListBuilder(sources: sources)
        let list = builder.list(token: 1)
        XCTAssertEqual(list.map(\.title), ["Visible"], "the second app answered and knows no such window: left out")
        XCTAssertTrue(builder.raise(list[0], token: 1))
        XCTAssertEqual(sources.raisedNames, ["vis"])
    }

    func testAWindowAnAnsweringAppDoesNotKnowIsAHelperAndIsLeftOut() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA), candidate(2, pid: 10, frameB)]
        sources.answers = [10: AppWindows(windows: [described("Real", frameA)])]
        let list = WindowListBuilder(sources: sources).list(token: 1)
        XCTAssertEqual(list.map(\.windowNumber), [1])
        sources.answers = [10: AppWindows(windows: [])]
        XCTAssertEqual(WindowListBuilder(sources: sources).list(token: 2).count, 0, "an app with no windows at all: all helpers")
    }

    func testAnAppThatDidNotAnswerKeepsItsWindowsUnderItsName() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA, name: "Mail"), candidate(2, pid: 20, frameB, name: "Notes")]
        sources.answers = [20: AppWindows(windows: [described("Note", frameB)], complete: false)]
        let list = WindowListBuilder(sources: sources).list(token: 1)
        XCTAssertEqual(list.map(\.displayTitle), ["Mail", "Note"])
        // An answer that stopped half way does not prove a window is a helper either.
        sources.answers = [10: AppWindows(windows: [], complete: false)]
        sources.candidatesList = [candidate(1, pid: 10, frameA, name: "Mail")]
        XCTAssertEqual(WindowListBuilder(sources: sources).list(token: 2).map(\.displayTitle), ["Mail"])
    }

    // MARK: - An app that did not answer: found again by frame, or nothing

    func testForAnUnansweredAppExactlyOneWindowAtThatFrameIsRaisedWithoutReadingTitles() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA)]
        let builder = WindowListBuilder(sources: sources)
        let list = builder.list(token: 1)
        XCTAssertEqual(list.count, 1)
        // The app answers now: one window there, one elsewhere, one minimized there.
        sources.answers = [10: AppWindows(windows: [described("A", frameA, "there"), described("B", frameB, "elsewhere"),
                                                    described("C", frameA, minimized: true, "minimized")])]
        XCTAssertTrue(builder.raise(list[0], token: 1))
        XCTAssertEqual(sources.raisedNames, ["there"])
        XCTAssertEqual(sources.queries.last?.titles, false, "titles are never read for this")
    }

    func testForAnUnansweredAppSeveralOrNoWindowsAtThatFrameRaiseNothing() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA)]
        let builder = WindowListBuilder(sources: sources)
        let list = builder.list(token: 1)
        sources.answers = [10: AppWindows(windows: [described("A", frameA), described("B", frameA)])]
        XCTAssertFalse(builder.raise(list[0], token: 1), "two alike: which one is not known")
        sources.answers = [10: AppWindows(windows: [described("B", frameB)])]
        XCTAssertFalse(builder.raise(list[0], token: 1), "none there")
        sources.answers = [:]
        XCTAssertFalse(builder.raise(list[0], token: 1), "no answer")
        XCTAssertEqual(sources.raisedNames, [])
    }

    func testAPartialAnswerRaisesNothingByFrame() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA)]
        let builder = WindowListBuilder(sources: sources)
        let list = builder.list(token: 1)
        sources.answers = [10: AppWindows(windows: [described("A", frameA, "only one seen")], complete: false)]
        XCTAssertFalse(builder.raise(list[0], token: 1), "one match in a partial answer proves nothing")
        XCTAssertEqual(sources.raisedNames, [])
    }

    func testOnlyAnAppThatDoesNotAnswerStopsBeingAskedNotAWindowThatJustClosed() {
        XCTAssertTrue(SystemWindowSources.stopsTheApp(.cannotComplete))
        XCTAssertTrue(SystemWindowSources.stopsTheApp(.apiDisabled))
        XCTAssertFalse(SystemWindowSources.stopsTheApp(.invalidUIElement), "that window only is skipped")
        XCTAssertFalse(SystemWindowSources.stopsTheApp(.noValue))
        XCTAssertTrue(AXHelpers.isFatal(.invalidUIElement), "the window actions keep their own rule")
        // A skipped window does not end the reading of the app's others.
        let read = SystemWindowSources.collect([1, 2, 3], deadline: 1000, now: { 0 }) { number in
            number == 2 ? .skipped : .window(WindowDescription(title: "\(number)", frame: .zero))
        }
        XCTAssertEqual(read.windows.map(\.title), ["1", "3"])
        XCTAssertTrue(read.complete)
    }

    // MARK: - A hung app

    func testAHungAppOnlyLosesItsTitlesAndNeverDelaysTheList() {
        let sources = FakeSources()
        sources.candidatesList = [candidate(1, pid: 10, frameA), candidate(2, pid: 20, frameB), candidate(3, pid: 30, frameA)]
        sources.answers = [
            10: AppWindows(windows: [described("Fine", frameA)]),
            20: AppWindows(windows: [described("Never", frameB)]),
            30: AppWindows(windows: [described("Also fine", frameA)])
        ]
        sources.hung = [20]
        let started = Date()
        let list = WindowListBuilder(sources: sources, perAppTimeout: 0.3).list(token: 1)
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
        let list = WindowListBuilder(sources: sources, perAppTimeout: 0.3).list(token: 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        XCTAssertEqual(list.count, 8)
        sources.release()
    }

    func testAnAppIsNotAskedAgainAfterItsFirstTimeoutOrOnceTheDeadlinePassed() {
        let deadline: TimeInterval = 1000
        var reads: [Int] = []
        let timedOut = SystemWindowSources.collect([1, 2, 3, 4], deadline: deadline, now: { 0 }) { number in
            reads.append(number)
            return number == 2 ? .cannotComplete : .window(WindowDescription(title: "\(number)", frame: .zero))
        }
        XCTAssertEqual(reads, [1, 2], "nothing is read after the first timeout")
        XCTAssertEqual(timedOut.windows.map(\.title), ["1"])
        XCTAssertFalse(timedOut.complete)

        reads = []
        var clock = 0.0
        let late = SystemWindowSources.collect([1, 2, 3, 4], deadline: deadline, now: { defer { clock += 400 }; return clock }) { number in
            reads.append(number)
            return .window(WindowDescription(title: "\(number)", frame: .zero))
        }
        XCTAssertEqual(reads, [1, 2, 3], "nothing is read once the deadline has passed")
        XCTAssertFalse(late.complete)

        let fine = SystemWindowSources.collect([1, 2], deadline: deadline, now: { 0 }) { number in
            number == 1 ? .skipped : .window(WindowDescription(title: "x", frame: .zero))
        }
        XCTAssertTrue(fine.complete)
        XCTAssertEqual(fine.windows.count, 1)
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
        XCTAssertEqual(NoWindowList().list(token: 1), [])
        XCTAssertFalse(NoWindowList().raise(WindowSwitchEntry(windowNumber: 1, pid: 1, appName: "x"), token: 1))
        XCTAssertTrue(EngineDependencies(makeModules: { [] }, makeActionHandlers: { _ in [] }, isAccessibilityTrusted: { true },
                                         requestAccessibility: {}, loginItem: FakeLoginItem()).windows is NoWindowList)
    }
}

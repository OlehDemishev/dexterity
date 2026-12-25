import XCTest
import DexterityCore
@testable import DexterityEngine

/// A store that can be held, slow and failing, and remembers what it was asked, in order.
private final class SlowStore: RuleApprovalStoring {
    let inner = InMemoryRuleApprovalStore()
    private let condition = NSCondition()
    private var blocked = false
    private var _calls: [(approve: Bool, fingerprint: RuleFingerprint, main: Bool)] = []
    private var _delay: TimeInterval = 0

    var calls: [(approve: Bool, fingerprint: RuleFingerprint, main: Bool)] { condition.lock(); defer { condition.unlock() }; return _calls }
    var delay: TimeInterval {
        get { condition.lock(); defer { condition.unlock() }; return _delay }
        set { condition.lock(); defer { condition.unlock() }; _delay = newValue }
    }

    /// Writes off main wait until `release`. Writes on main never do, or the test would hang instead of failing.
    func block() { condition.lock(); blocked = true; condition.unlock() }
    func release() { condition.lock(); blocked = false; _passes = Int.max; condition.broadcast(); condition.unlock() }

    /// Writes off main stop after this many calls in all.
    var passes: Int {
        get { condition.lock(); defer { condition.unlock() }; return _passes }
        set { condition.lock(); defer { condition.unlock() }; _passes = newValue; condition.broadcast() }
    }
    private var _passes = Int.max

    private func enter(_ approve: Bool, _ fingerprint: RuleFingerprint) {
        condition.lock()
        _calls.append((approve, fingerprint, Thread.isMainThread))
        let delay = _delay, place = _calls.count
        while blocked || place > _passes, !Thread.isMainThread { condition.wait() }
        condition.unlock()
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
    }

    /// Unblocks, but still stops after `passes` calls.
    func releaseUpToPasses() { condition.lock(); blocked = false; condition.broadcast(); condition.unlock() }

    func load() -> RuleApprovals { inner.load() }
    func approve(_ fingerprint: RuleFingerprint) throws { enter(true, fingerprint); try inner.approve(fingerprint) }
    func revoke(_ fingerprint: RuleFingerprint) throws { enter(false, fingerprint); try inner.revoke(fingerprint) }
}

/// Many approvals are written off the main thread (#109). A store of fakes, never the keychain.
final class ApprovalWriterEngineTests: XCTestCase {
    private var store: SlowStore!
    private var h: EngineHarness!

    override func setUp() {
        super.setUp()
        store = SlowStore()
        h = EngineHarness(ruleApprovals: store)
        h.engine.start()
    }

    override func tearDown() {
        store.release()
        h.tearDown()
        h = nil
        store = nil
        super.tearDown()
    }

    private func snippets(_ count: Int, text: String = "text") -> [Snippet] {
        (0..<count).map { Snippet(id: String(format: "00000000-0000-0000-0000-%012d", $0), name: "n\($0)", text: "\(text) \($0)") }
    }

    private func execute(_ command: Command, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(command, from: .ui), .ok, file: file, line: line)
    }

    private func list() -> SnippetList {
        guard case .snippets(let list) = h.engine.execute(.listSnippets, from: .ui) else {
            XCTFail("no list")
            return SnippetList(snippets: [], waiting: [])
        }
        return list
    }

    private func prints(_ snippets: [Snippet]) -> Set<RuleFingerprint> { Set(snippets.map(\.fingerprint)) }

    private func wait(file: StaticString = #filePath, line: UInt = #line, for condition: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(condition(), "did not happen", file: file, line: line)
    }

    /// Lets the writer's reports arrive.
    private func pump(_ seconds: TimeInterval = 0.3) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testAFewAreWrittenAtOnceOnMain() {
        let few = snippets(20)
        execute(.importSnippets(snippets: few))
        XCTAssertEqual(store.inner.stored, prints(few), "written before the command returned")
        XCTAssertEqual(store.calls.map(\.main), Array(repeating: true, count: 20))
        XCTAssertNil(h.engine.status.approvalStoreProblem)
    }

    func testManyDoNotHoldMainAndWorkAtOnce() {
        store.block()
        let many = snippets(21)
        execute(.importSnippets(snippets: many))
        XCTAssertEqual(store.inner.stored, [], "nothing written yet: main was not held")
        XCTAssertEqual(list().waiting, [], "they work already")
        XCTAssertNil(h.engine.status.approvalStoreProblem, "writing is no problem")
        store.release()
        wait { store.inner.stored == prints(many) }
        pump()
        XCTAssertFalse(store.calls.contains { $0.main })
        XCTAssertEqual(store.calls.count, 21, "nothing written twice")
        XCTAssertEqual(list().waiting, [])
        XCTAssertNil(h.engine.status.approvalStoreProblem)
    }

    func testARevocationNeverOvertakesItsApproval() {
        store.block()
        let many = snippets(30)
        execute(.importSnippets(snippets: many))
        // Few, but the queue has work: they go behind it.
        execute(.deleteSnippet(id: many[25].id))
        let added = snippets(31)[30]
        execute(.saveSnippet(snippet: added))
        XCTAssertFalse(store.calls.contains { $0.main }, "written on main past the queue")
        XCTAssertEqual(store.inner.stored, [])
        store.release()
        let expected = prints(many).subtracting([many[25].fingerprint]).union([added.fingerprint])
        wait { store.calls.count == 32 }
        pump()
        XCTAssertEqual(store.inner.stored, expected)
        let order = store.calls.filter { $0.fingerprint == many[25].fingerprint }.map(\.approve)
        XCTAssertEqual(order, [true, false])
    }

    /// Deleted while its approval is being written: gone from the gate at once and from the store in the end.
    func testASnippetDeletedDuringTheWritingStaysWithdrawn() {
        store.block()
        let many = snippets(30)
        execute(.importSnippets(snippets: many))
        execute(.deleteSnippet(id: many[0].id))
        // The same snippet comes back from outside before anything was written: it was withdrawn, so it waits.
        writeOutside(many)
        XCTAssertEqual(list().waiting.map(\.snippet.id), [many[0].id])
        store.release()
        wait { store.calls.count == 31 }
        pump()
        XCTAssertFalse(store.inner.stored.contains(many[0].fingerprint))
        XCTAssertEqual(list().waiting.map(\.snippet.id), [many[0].id])
    }

    func testAReloadDuringTheWritingLosesAndResurrectsNothing() {
        let old = snippets(5, text: "old")
        execute(.importSnippets(snippets: old))
        store.block()
        let new = snippets(30, text: "new")
        // Replaces the five and adds: the old approvals are withdrawn behind the new ones.
        execute(.importSnippets(snippets: new))
        execute(.reloadConfig)
        XCTAssertEqual(list().waiting, [], "a reload lost an approval under way")
        // The store still holds the old ones: they must not count.
        XCTAssertEqual(store.inner.stored, prints(old))
        writeOutside(old + new.dropFirst(5))
        XCTAssertEqual(list().waiting.count, 5, "a reload resurrected a withdrawn approval")
        store.release()
        wait { store.calls.count == 5 + 30 + 5 }
        pump()
        XCTAssertEqual(store.inner.stored, prints(new))
        XCTAssertEqual(list().waiting.count, 5)
    }

    func testAFailedWriteStaysWithThisSessionAndIsSaid() {
        store.inner.writeFailure = "refused"
        let many = snippets(30)
        execute(.importSnippets(snippets: many))
        wait { h.engine.status.approvalStoreProblem != nil && store.calls.count == 30 }
        pump()
        XCTAssertEqual(store.inner.stored, [])
        XCTAssertEqual(list().waiting, [], "they still work this session")
        XCTAssertEqual(h.engine.status.approvalStoreProblem, "refused")
        // Writable again: the next reload keeps them, off main.
        store.inner.writeFailure = nil
        execute(.reloadConfig)
        wait { store.inner.stored == prints(many) }
        pump()
        XCTAssertNil(h.engine.status.approvalStoreProblem)
        XCTAssertEqual(store.calls.filter(\.main).count, 0)
    }

    /// The store could not be read while they were approved: once it can, they are written once each, off main, and that is
    /// no problem to tell while it goes on.
    func testWhatWasHeldForTheSessionIsWrittenOnceAndQuietly() {
        store.inner.unreadableReason = "locked"
        execute(.reloadConfig)
        let many = snippets(30)
        execute(.importSnippets(snippets: many))
        XCTAssertEqual(h.engine.status.approvalStoreProblem, "locked")
        XCTAssertEqual(store.calls.count, 0)
        store.inner.unreadableReason = nil
        store.block()
        execute(.reloadConfig)
        execute(.reloadConfig)
        XCTAssertNil(h.engine.status.approvalStoreProblem)
        XCTAssertEqual(list().waiting, [])
        store.release()
        wait { store.inner.stored == prints(many) }
        pump()
        XCTAssertEqual(store.calls.count, 30, "written twice")
        XCTAssertFalse(store.calls.contains { $0.main })
        XCTAssertNil(h.engine.status.approvalStoreProblem)
    }

    /// #129: a failure whose approval was withdrawn since is not said again for later ones that are only being written.
    func testAWithdrawnApprovalTakesItsFailureWithIt() {
        store.inner.writeFailure = "refused"
        let one = snippets(1, text: "gone")
        execute(.importSnippets(snippets: one))
        execute(.deleteSnippet(id: one[0].id))
        store.inner.writeFailure = nil
        store.inner.unreadableReason = "locked"
        execute(.reloadConfig)
        execute(.importSnippets(snippets: snippets(30)))
        store.inner.unreadableReason = nil
        store.block()
        execute(.reloadConfig)
        XCTAssertNil(h.engine.status.approvalStoreProblem, "they are only being written")
    }

    func testQuitWritesOnForALimitedTime() {
        store.delay = 0.01
        let many = snippets(1000)
        execute(.importSnippets(snippets: many))
        let start = Date()
        h.engine.stop()
        let took = Date().timeIntervalSince(start)
        XCTAssertLessThan(took, 3)
        XCTAssertGreaterThan(took, 0.8, "it did not go on writing")
        let written = store.inner.stored.count
        XCTAssertGreaterThan(written, 0)
        XCTAssertLessThan(written, 1000)
        pump()
        XCTAssertLessThanOrEqual(store.inner.stored.count, written + 1, "it writes on after Quit")
    }

    /// Many revocations take longer than the second approvals get: Quit waits for them.
    func testQuitGivesRevocationsLongerThanApprovals() {
        // Few and slow, 1.5 s in all: many short sleeps take several times as long on a busy machine.
        let old = snippets(30, text: "old")
        execute(.importSnippets(snippets: old))
        wait { store.inner.stored == prints(old) }
        pump()
        store.delay = 0.05
        execute(.importSnippets(snippets: snippets(30, text: "new")))
        let start = Date()
        h.engine.stop()
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 1.2, "the revocations did not need more than the approvals get")
        XCTAssertTrue(store.inner.stored.isDisjoint(with: prints(old)), "a withdrawn approval is left in the store")
        XCTAssertLessThan(Date().timeIntervalSince(start), Engine.revocationQuitLimit + 0.5)
    }

    func testQuitDoesNotWaitForRevocationsForever() {
        let old = snippets(150, text: "old")
        execute(.importSnippets(snippets: old))
        wait { store.inner.stored == prints(old) }
        pump()
        store.delay = 0.1
        execute(.importSnippets(snippets: snippets(150, text: "new")))
        let start = Date()
        h.engine.stop()
        let took = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(took, Engine.revocationQuitLimit - 0.3)
        XCTAssertLessThan(took, Engine.revocationQuitLimit + 0.5)
    }

    /// The report of an earlier operation of a fingerprint must not settle a later one that is still under way.
    func testAnEarlierReportDoesNotSettleALaterOperation() {
        store.block()
        let many = snippets(30)
        execute(.importSnippets(snippets: many))
        execute(.deleteSnippet(id: many[0].id))
        // The approvals go through, the revocation behind them does not yet.
        store.passes = 30
        store.releaseUpToPasses()
        wait { store.inner.stored == prints(many) }
        pump()
        writeOutside(many)
        XCTAssertEqual(list().waiting.map(\.snippet.id), [many[0].id], "a deleted snippet came back allowed")
    }

    func testQuitWritesRevocationsFirst() {
        let old = snippets(3, text: "old")
        execute(.importSnippets(snippets: old))
        store.block()
        execute(.importSnippets(snippets: snippets(600, text: "new")))
        store.delay = 0.01
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [store] in store?.release() }
        h.engine.stop()
        XCTAssertTrue(store.inner.stored.isDisjoint(with: prints(old)), "a withdrawn approval is left in the store")
    }

    private func writeOutside(_ snippets: [Snippet]) {
        do {
            try writeText(String(decoding: JSONEncoder().encode(SnippetFile(snippets: snippets)), as: UTF8.self), to: h.store.snippetsURL)
        } catch {
            XCTFail("\(error)")
        }
        execute(.reloadConfig)
    }
}

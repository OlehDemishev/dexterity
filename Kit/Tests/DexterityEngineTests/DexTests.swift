import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// The `dex` command line (ADR-0069): what it accepts, what a running engine answers, and the socket on a temporary path.
final class DexTests: XCTestCase {
    func testOnlyTheFiveCommandsAreRead() {
        XCTAssertEqual(DexRequest(arguments: ["status"]), .status)
        XCTAssertEqual(DexRequest(arguments: ["awake"]), .awake(.untilOff))
        XCTAssertEqual(DexRequest(arguments: ["awake", "1h"]), .awake(.hour))
        XCTAssertEqual(DexRequest(arguments: ["run", "My rule"]), .run(name: "My rule"))
        for wrong in [[], ["run"], ["run", ""], ["run", "a", "b"], ["awake", "3h"], ["quit"], ["runActions", "x"], ["status", "x"]] {
            XCTAssertNil(DexRequest(arguments: wrong), "\(wrong)")
        }
    }

    @MainActor func testOnlyRulesThatAllowItAreListedAndRun() throws {
        let h = EngineHarness()
        defer { h.tearDown() }
        h.engine.start()
        var open = Rule(name: "Open", trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd, .opt])), actions: [.showHUD(text: "open")])
        open.allowExternalRun = true
        let closed = Rule(name: "Closed", trigger: .keyboardShortcut(combo: KeyCombo(key: "b", modifiers: [.cmd, .opt])), actions: [.showHUD(text: "closed")])
        for rule in [open, closed] { XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok) }

        XCTAssertEqual(h.engine.answer(.list), DexReply(ok: true, text: "Open"))
        XCTAssertEqual(h.engine.answer(.status), DexReply(ok: true, text: "running"))
        XCTAssertEqual(h.engine.answer(.run(name: "Open")), DexReply(ok: true, text: "ok"))
        XCTAssertFalse(h.engine.answer(.run(name: "Closed")).ok)
        XCTAssertFalse(h.engine.answer(.run(name: "No such rule")).ok)
    }

    func testARequestCrossesTheSocketAndOnlyItsOwnerMayOpenIt() throws {
        // A short path: a socket's is limited to about 100 bytes.
        let path = "/tmp/dex-\(UInt32.random(in: 0...UInt32.max)).sock"
        let server = DexSocket.Server(path: path) { request in DexReply(ok: true, text: "\(request)") }
        XCTAssertTrue(server.start())
        defer { server.stop() }
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)

        let done = expectation(description: "answered")
        var reply: DexReply?
        DispatchQueue.global().async {
            reply = DexSocket.ask(["awake", "15m"], path: path)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(reply, DexReply(ok: true, text: "awake(DexterityCore.KeepAwakeDuration.quarterHour)"))

        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertFalse(DexSocket.ask(["status"], path: path).ok)
        XCTAssertEqual(DexSocket.ask(["format disk"], path: path).text, DexRequest.usage)
    }
}

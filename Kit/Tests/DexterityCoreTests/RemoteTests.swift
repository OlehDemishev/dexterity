import XCTest
@testable import DexterityCore

final class RemoteTests: XCTestCase {
    func testMCPListsItsToolsAndAsksTheApp() throws {
        var asked: [[String]] = []
        let server = MCPServer { asked.append($0); return DexReply(ok: true, text: "running") }
        XCTAssertNil(server.answer("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"))
        XCTAssertNil(server.answer("not json"))
        XCTAssertEqual(server.answer("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}"), "{\"id\":1,\"jsonrpc\":\"2.0\",\"result\":{}}")
        XCTAssertTrue(try XCTUnwrap(server.answer("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")).contains("run_rule"))
        let called = try XCTUnwrap(server.answer(
            "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"run_rule\",\"arguments\":{\"name\":\"A\"}}}"))
        XCTAssertTrue(called.contains("running"))
        XCTAssertEqual(asked, [["run", "A"]])
        XCTAssertTrue(try XCTUnwrap(server.answer(
            "{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"delete_rule\"}}")).contains("-32602"))
        XCTAssertEqual(asked.count, 1)
    }

    private func parse(_ head: [String], body: String = "[\"status\"]") -> DexHTTP.Parsed {
        let lines = head + ["Content-Length: \(body.utf8.count)"]
        return DexHTTP.parse(Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8), token: "secret", port: 47321)
    }

    func testHTTPNeedsTheTokenTheAddressAndNoOrigin() {
        let good = ["POST /dex HTTP/1.1", "Host: 127.0.0.1:47321", "Authorization: Bearer secret"]
        XCTAssertEqual(parse(good), .ask(["status"]))
        XCTAssertEqual(parse(good + ["Origin: http://evil.example"]), .refuse(403, "Forbidden"))
        XCTAssertEqual(parse(["POST /dex HTTP/1.1", "Host: evil.example:47321", "Authorization: Bearer secret"]), .refuse(403, "Forbidden"))
        XCTAssertEqual(parse(["POST /dex HTTP/1.1", "Host: localhost:47321", "Authorization: Bearer wrong!"]), .refuse(401, "Unauthorized"))
        XCTAssertEqual(parse(["GET /dex HTTP/1.1", "Host: localhost:47321", "Authorization: Bearer secret"]), .refuse(404, "Not Found"))
        XCTAssertEqual(parse(good + ["Authorization: Bearer secret"]), .refuse(400, "Bad Request"))
        XCTAssertEqual(DexHTTP.parse(Data("POST /dex HTTP/1.1\r\n".utf8), token: "secret", port: 47321), .partial)
    }
}

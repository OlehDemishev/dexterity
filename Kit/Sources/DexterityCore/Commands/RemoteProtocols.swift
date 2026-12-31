import Foundation

/// The Model Context Protocol over stdio (ADR-0073), as much of it as three tools need: one JSON-RPC message per line.
/// `ask` sends the `dex` arguments to the running app.
public struct MCPServer {
    let ask: (_ arguments: [String]) -> DexReply

    public init(ask: @escaping (_ arguments: [String]) -> DexReply) { self.ask = ask }

    public static let protocolVersion = "2025-06-18"

    /// The line to write back, or nil for a notification or a line that is no message.
    public func answer(_ line: String) -> String? {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let method = message["method"] as? String, let id = message["id"] else { return nil }
        switch method {
        case "initialize":
            let asked = (message["params"] as? [String: Any])?["protocolVersion"] as? String
            return reply(id, result: [
                "protocolVersion": asked ?? Self.protocolVersion,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "dexterity", "version": "1"]
            ])
        case "ping": return reply(id, result: [:])
        case "tools/list": return reply(id, result: ["tools": Self.tools])
        case "tools/call":
            let params = message["params"] as? [String: Any]
            guard let arguments = Self.arguments(tool: params?["name"] as? String, params?["arguments"] as? [String: Any] ?? [:]) else {
                return reply(id, error: -32602, "Unknown tool or arguments")
            }
            let answer = ask(arguments)
            return reply(id, result: ["content": [["type": "text", "text": answer.text]], "isError": !answer.ok])
        default: return reply(id, error: -32601, "Unknown method")
        }
    }

    static func arguments(tool: String?, _ given: [String: Any]) -> [String]? {
        switch tool {
        case "status": return ["status"]
        case "list_rules": return ["list"]
        case "run_rule":
            guard let name = given["name"] as? String, !name.isEmpty else { return nil }
            return ["run", name]
        case "keep_awake":
            guard let duration = given["duration"] else { return ["awake"] }
            return (duration as? String).map { ["awake", $0] }
        case "stop_keeping_awake": return ["sleep"]
        default: return nil
        }
    }

    private static var tools: [[String: Any]] {
        func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            ["name": name, "description": description,
             "inputSchema": ["type": "object", "properties": properties, "required": required]]
        }
        return [
            tool("status", "Whether Dexterity is running or paused."),
            tool("list_rules", "Names of the rules that allow being run from outside, one per line."),
            tool("run_rule", "Run one of those rules. The user is asked in Dexterity first.",
                 ["name": ["type": "string"]], required: ["name"]),
            tool("keep_awake", "Keep the Mac awake. The user is asked in Dexterity first.",
                 ["duration": ["type": "string", "enum": ["15m", "1h", "2h"]]]),
            tool("stop_keeping_awake", "End that. The user is asked in Dexterity first.")
        ]
    }

    private func reply(_ id: Any, result: [String: Any]) -> String { line(["jsonrpc": "2.0", "id": id, "result": result]) }

    private func reply(_ id: Any, error code: Int, _ message: String) -> String {
        line(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private func line(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

/// One request of the HTTP door (ADR-0073): `POST /dex`, the token, a JSON array of the `dex` arguments.
public enum DexHTTP {
    public static let defaultPort: UInt16 = 47321
    public static let limit = 8192

    public enum Parsed: Equatable, Sendable {
        /// More bytes are needed.
        case partial
        case ask([String])
        /// The status line's code and reason.
        case refuse(Int, String)
    }

    public static func parse(_ data: Data, token: String, port: UInt16) -> Parsed {
        guard data.count <= limit else { return .refuse(413, "Too Large") }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return .partial }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .refuse(400, "Bad Request") }
        var lines = head.components(separatedBy: "\r\n")
        let request = lines.removeFirst().split(separator: " ")
        var headers: [String: String] = [:]
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return .refuse(400, "Bad Request") }
            let name = parts[0].lowercased()
            // Twice the same header: which one counts is anyone's guess.
            guard headers.updateValue(parts[1].trimmingCharacters(in: .whitespaces), forKey: name) == nil else {
                return .refuse(400, "Bad Request")
            }
        }
        // A web page always says where it comes from, and a name that was made to point here is not this address.
        guard headers["origin"] == nil, ["127.0.0.1:\(port)", "localhost:\(port)"].contains(headers["host"] ?? "") else {
            return .refuse(403, "Forbidden")
        }
        guard !token.isEmpty, same(headers["authorization"] ?? "", "Bearer " + token) else { return .refuse(401, "Unauthorized") }
        guard request.count == 3, request[0] == "POST", request[1] == "/dex" else { return .refuse(404, "Not Found") }
        guard let length = headers["content-length"].flatMap(Int.init), (0...limit).contains(length) else {
            return .refuse(411, "Length Required")
        }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .partial }
        guard let arguments = try? JSONDecoder().decode([String].self, from: Data(body.prefix(length))) else {
            return .refuse(400, "Bad Request")
        }
        return .ask(arguments)
    }

    /// Takes as long whatever differs.
    static func same(_ a: String, _ b: String) -> Bool {
        let first = Array(a.utf8), second = Array(b.utf8)
        guard first.count == second.count else { return false }
        return zip(first, second).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    public static func response(_ code: Int, _ reason: String, body: Data = Data()) -> Data {
        var data = Data("HTTP/1.1 \(code) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        return data
    }
}

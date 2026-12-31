import Foundation
import Network
import DexterityCore

/// The HTTP door of the `dex` verbs (ADR-0073): this Mac only, off until switched on, a token for every request.
public final class DexHTTPServer {
    private let port: UInt16
    private let token: String
    private let answer: @MainActor (DexRequest) -> DexReply
    private let queue = DispatchQueue(label: "app.dexterity.dex-http")
    private var listener: NWListener?
    private var open = 0

    public init(port: UInt16 = DexHTTP.defaultPort, token: String, answer: @escaping @MainActor (DexRequest) -> DexReply) {
        self.port = port
        self.token = token
        self.answer = answer
    }

    deinit { stop() }

    /// The port it listens on, once it does; `port` 0 takes a free one.
    public private(set) var boundPort: UInt16 = 0

    @discardableResult
    public func start(ready: (() -> Void)? = nil) -> Bool {
        guard listener == nil else { return true }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        guard let made = try? NWListener(using: parameters) else { return false }
        made.stateUpdateHandler = { [weak self, weak made] state in
            guard state == .ready, let self else { return }
            self.boundPort = made?.port?.rawValue ?? self.port
            ready?()
        }
        made.newConnectionHandler = { [weak self] in self?.accept($0) }
        made.start(queue: queue)
        listener = made
        return true
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        guard open < 8 else { return connection.cancel() }
        open += 1
        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state { self?.open -= 1 }
            if case .failed = state { connection.cancel() }
        }
        connection.start(queue: queue)
        // A caller that does not finish its request is let go.
        queue.asyncAfter(deadline: .now() + 5) { connection.cancel() }
        receive(connection, Data())
    }

    private func receive(_ connection: NWConnection, _ so: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: DexHTTP.limit + 1) { [weak self] data, _, done, error in
            guard let self else { return connection.cancel() }
            let all = so + (data ?? Data())
            switch DexHTTP.parse(all, token: self.token, port: self.boundPort) {
            case .partial:
                if done || error != nil { connection.cancel() } else { self.receive(connection, all) }
            case .refuse(let code, let reason):
                self.send(DexHTTP.response(code, reason), to: connection)
            case .ask(let arguments):
                let answer = self.answer
                DispatchQueue.main.async {
                    let reply = MainActor.assumeIsolated {
                        DexRequest(arguments: arguments).map(answer) ?? DexReply(ok: false, text: DexRequest.usage)
                    }
                    let body = (try? JSONEncoder().encode(reply)) ?? Data()
                    self.send(DexHTTP.response(200, "OK", body: body), to: connection)
                }
            }
        }
    }

    private func send(_ data: Data, to connection: NWConnection) {
        connection.send(content: data, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// The token of the HTTP door: 32 random bytes in a file only the user can read.
public enum DexToken {
    public static var defaultPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Dexterity/http-token").path
    }

    /// The token in the file, made if there is none. Nil if it cannot be kept.
    public static func load(path: String = defaultPath) -> String? {
        if let kept = try? String(contentsOfFile: path, encoding: .utf8), kept.count == 64 {
            chmod(path, 0o600)
            return kept
        }
        var random = SystemRandomNumberGenerator()
        let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &random)) }.joined()
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        guard FileManager.default.createFile(atPath: path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600]) else { return nil }
        return token
    }
}

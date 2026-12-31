import Foundation
import DexterityCore

/// The Unix socket of the `dex` command line (ADR-0069): in the user's Application Support folder, readable by that user
/// only, and a caller of another user is not heard. One request per connection: a JSON array of the arguments and a newline.
public enum DexSocket {
    public static var defaultPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Dexterity/dex.sock").path
    }

    static let limit = 4096

    private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func with<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// The first argument of a request an AI agent makes through `Dexterity mcp` (ADR-0073).
    static let agent = "mcp"

    /// How long the app waits for the user's answer to an agent, at most.
    static let agentWait = 65

    private static func prepare(_ descriptor: Int32, seconds: Int = 2) {
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Reads until a newline, the other side's end, or the limit.
    private static func readLine(_ descriptor: Int32, limit: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while data.count <= limit {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 { return nil }
            if count == 0 { return data }
            data.append(contentsOf: buffer[0..<count])
            if let end = data.firstIndex(of: 0x0A) { return data.prefix(upTo: end) }
        }
        return nil
    }

    private static func send(_ data: Data, to descriptor: Int32) {
        var data = data
        data.append(0x0A)
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { return }
                sent += count
            }
        }
    }

    public final class Server {
        private let path: String
        private let answer: @MainActor (DexRequest) -> DexReply
        /// An agent's request: answered when the user has been asked. Nil: agents are not heard.
        private let agentAnswer: (@MainActor (DexRequest, @escaping (DexReply) -> Void) -> Void)?
        private let queue = DispatchQueue(label: "app.dexterity.dex")
        /// An agent's request waits here for the user, so `dex` goes on being answered.
        private let agents = DispatchQueue(label: "app.dexterity.dex-agents", attributes: .concurrent)
        private var source: DispatchSourceRead?

        public init(path: String = DexSocket.defaultPath, answer: @escaping @MainActor (DexRequest) -> DexReply,
                    agentAnswer: (@MainActor (DexRequest, @escaping (DexReply) -> Void) -> Void)? = nil) {
            self.path = path
            self.answer = answer
            self.agentAnswer = agentAnswer
        }

        deinit { stop() }

        @discardableResult
        public func start() -> Bool {
            guard source == nil else { return true }
            guard var address = DexSocket.address(path) else { return false }
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            // What an earlier run left; anything that is not a socket stays, and the bind fails.
            var info = stat()
            if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK { unlink(path) }
            let bound = DexSocket.with(&address) { bind(descriptor, $0, $1) }
            guard bound == 0, chmod(path, 0o600) == 0, listen(descriptor, 4) == 0 else {
                close(descriptor)
                return false
            }
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            let answer = self.answer, agentAnswer = self.agentAnswer, agents = self.agents
            source.setEventHandler { Self.serve(descriptor, answer: answer, agentAnswer: agentAnswer, agents: agents) }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            self.source = source
            return true
        }

        public func stop() {
            guard let source else { return }
            source.cancel()
            self.source = nil
            unlink(path)
        }

        private static func serve(_ listener: Int32, answer: @escaping @MainActor (DexRequest) -> DexReply,
                                  agentAnswer: (@MainActor (DexRequest, @escaping (DexReply) -> Void) -> Void)?,
                                  agents: DispatchQueue) {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            DexSocket.prepare(client)
            var user = uid_t.max, group = gid_t.max
            guard getpeereid(client, &user, &group) == 0, user == geteuid(),
                  let line = DexSocket.readLine(client, limit: DexSocket.limit) else {
                close(client)
                return
            }
            var arguments = (try? JSONDecoder().decode([String].self, from: line)) ?? []
            let fromAgent = arguments.first == DexSocket.agent
            if fromAgent { arguments.removeFirst() }
            func finish(_ reply: DexReply) {
                if let data = try? JSONEncoder().encode(reply) { DexSocket.send(data, to: client) }
                close(client)
            }
            guard let request = DexRequest(arguments: arguments) else { return finish(DexReply(ok: false, text: DexRequest.usage)) }
            guard fromAgent else {
                return finish(DispatchQueue.main.sync { MainActor.assumeIsolated { answer(request) } })
            }
            guard let agentAnswer else { return finish(DexReply(ok: false, text: DexSocket.agentsOff)) }
            agents.async {
                let done = DispatchSemaphore(value: 0)
                var reply = DexReply(ok: false, text: "The user did not answer.")
                let lock = NSLock()
                // Not `sync`: the question stays open while the main queue goes on.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        agentAnswer(request) { given in
                            lock.withLock { reply = given }
                            done.signal()
                        }
                    }
                }
                _ = done.wait(timeout: .now() + .seconds(DexSocket.agentWait))
                finish(lock.withLock { reply })
            }
        }
    }

    static let agentsOff = "Dexterity does not answer AI agents: switch it on in General."

    /// The command line's side: asks the running app.
    public static func ask(_ arguments: [String], path: String = defaultPath, asAgent: Bool = false) -> DexReply {
        let gone = DexReply(ok: false, text: "Dexterity is not running, or the dex command is switched off (General).")
        guard DexRequest(arguments: arguments) != nil else { return DexReply(ok: false, text: DexRequest.usage) }
        let sent = asAgent ? [agent] + arguments : arguments
        guard var address = address(path), let line = try? JSONEncoder().encode(sent), line.count < limit else { return gone }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return gone }
        defer { close(descriptor) }
        prepare(descriptor, seconds: asAgent ? agentWait + 5 : 2)
        guard with(&address, { connect(descriptor, $0, $1) }) == 0 else { return gone }
        send(line, to: descriptor)
        guard let answer = readLine(descriptor, limit: 1 << 20),
              let reply = try? JSONDecoder().decode(DexReply.self, from: answer) else { return gone }
        return reply
    }
}

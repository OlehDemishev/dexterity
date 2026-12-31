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

    private static func prepare(_ descriptor: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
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
        private let queue = DispatchQueue(label: "app.dexterity.dex")
        private var source: DispatchSourceRead?

        public init(path: String = DexSocket.defaultPath, answer: @escaping @MainActor (DexRequest) -> DexReply) {
            self.path = path
            self.answer = answer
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
            let answer = self.answer
            source.setEventHandler { Self.serve(descriptor, answer: answer) }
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

        private static func serve(_ listener: Int32, answer: @escaping @MainActor (DexRequest) -> DexReply) {
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            defer { close(client) }
            DexSocket.prepare(client)
            var user = uid_t.max, group = gid_t.max
            guard getpeereid(client, &user, &group) == 0, user == geteuid(),
                  let line = DexSocket.readLine(client, limit: DexSocket.limit) else { return }
            let request = (try? JSONDecoder().decode([String].self, from: line)).flatMap(DexRequest.init(arguments:))
            let reply = request.map { request in
                DispatchQueue.main.sync { MainActor.assumeIsolated { answer(request) } }
            } ?? DexReply(ok: false, text: DexRequest.usage)
            if let data = try? JSONEncoder().encode(reply) { DexSocket.send(data, to: client) }
        }
    }

    /// The command line's side: asks the running app.
    public static func ask(_ arguments: [String], path: String = defaultPath) -> DexReply {
        let gone = DexReply(ok: false, text: "Dexterity is not running, or the dex command is switched off (General).")
        guard DexRequest(arguments: arguments) != nil else { return DexReply(ok: false, text: DexRequest.usage) }
        guard var address = address(path), let line = try? JSONEncoder().encode(arguments), line.count < limit else { return gone }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return gone }
        defer { close(descriptor) }
        prepare(descriptor)
        guard with(&address, { connect(descriptor, $0, $1) }) == 0 else { return gone }
        send(line, to: descriptor)
        guard let answer = readLine(descriptor, limit: 1 << 20),
              let reply = try? JSONDecoder().decode(DexReply.self, from: answer) else { return gone }
        return reply
    }
}

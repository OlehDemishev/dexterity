import Darwin
import DexterityCore
import Foundation

/// A listening port with the start of its process, so that a reused process id is never stopped.
public struct RunningPort: Identifiable, Equatable, Sendable {
    public let entry: PortEntry
    /// Nil: the process was not the same over the whole listing; it cannot be stopped from this list.
    public let startedAt: UInt64?
    public var id: String { entry.id }

    public init(entry: PortEntry, startedAt: UInt64?) { (self.entry, self.startedAt) = (entry, startedAt) }
}

/// What the Ports window reads and does (ADR-0075). The default reads nothing and stops nothing.
public struct PortAccess: Sendable {
    /// `done` comes on any thread; nil: the list could not be read.
    public var list: @Sendable (@escaping @Sendable ([RunningPort]?) -> Void) -> Void
    /// Asks the process to end (SIGTERM). False: it is gone, is another one by now, or may not be signalled.
    public var stop: @Sendable (RunningPort) -> Bool

    public init(list: @escaping @Sendable (@escaping @Sendable ([RunningPort]?) -> Void) -> Void = { $0([]) },
                stop: @escaping @Sendable (RunningPort) -> Bool = { _ in false }) {
        (self.list, self.stop) = (list, stop)
    }

    /// Without root `lsof` lists the user's own processes only.
    public static let live = PortAccess(list: { done in
        CommandOutput.run("/usr/sbin/lsof", PortList.lsofArguments, limit: 10) { run in
            // `lsof` ends with 1 when it finds nothing or has a warning: only no end at all is a failure.
            guard run.status != nil else { return done(nil) }
            done(PortList.parse(run.output).map { RunningPort(entry: $0, startedAt: processStart($0.pid)) })
        }
    }, stop: { port in
        guard let started = port.startedAt, port.entry.pid > 1, port.entry.pid != getpid(),
              processStart(port.entry.pid) == started else { return false }
        return kill(port.entry.pid, SIGTERM) == 0
    })

    /// Microseconds since 1970 at which the process started; nil: no such process.
    static func processStart(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec)
    }
}

import Foundation
import SystemConfiguration
import DexterityCore

/// Reads the crash logs macOS writes for Dexterity (#10). Behind a protocol so tests never read the
/// real `~/Library/Logs/DiagnosticReports`; `EngineDependencies.live` uses `DiagnosticReportsReader`.
/// Called on a background queue, never on the input thread or main (ADR-0006).
protocol CrashLogReading: Sendable {
    /// Dexterity crash logs modified after `after`, newest first, at most a few.
    func crashLogs(modifiedAfter after: Date) -> [CrashLogFile]
}

/// `~/Library/Logs/DiagnosticReports/Dexterity-*.ips`, read-only. Our own crash handler would be less
/// reliable than macOS's, and a third-party one would be a dependency (ADR-0015).
struct DiagnosticReportsReader: CrashLogReading {
    var folder: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
    /// Newest first. Several, because newer non-crash logs (CPU, hangs) must not hide a real crash.
    var maxFiles = 10

    func crashLogs(modifiedAfter after: Date) -> [CrashLogFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }
        let candidates = urls.compactMap { url -> (URL, Date)? in
            let name = url.lastPathComponent
            guard name.hasPrefix("Dexterity"), name.hasSuffix(".ips"),
                  let modified = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate,
                  modified > after else { return nil }
            return (url, modified)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(maxFiles)

        return candidates.compactMap { url, modified in
            guard let data = Self.readRegularFile(url, limit: CrashLog.maxFileSize) else { return nil }
            return CrashLogFile(name: url.lastPathComponent, modified: modified, text: String(decoding: data, as: UTF8.self))
        }
    }

    /// At most `limit` bytes of a regular file. A symlink, FIFO, socket or device is skipped: opening
    /// never follows a link and never blocks, and `fstat` checks what was opened. A huge file is cut;
    /// the parser then gives a report without the stack.
    static func readRegularFile(_ url: URL, limit: Int) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < limit {
            let wanted = min(buffer.count, limit - data.count)
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, wanted) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

extension SystemInfo {
    /// This Mac and the running app. No network: `sysctl`, `gethostname` and configd only. The engine
    /// reads it once and keeps it.
    static func current(bundle: Bundle = .main) -> SystemInfo {
        let info = bundle.infoDictionary ?? [:]
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var version = "\(os.majorVersion).\(os.minorVersion)"
        if os.patchVersion > 0 { version += ".\(os.patchVersion)" }
        if let build = sysctlString("kern.osversion") { version += " (\(build))" }

        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = sysctlInt("sysctl.proc_translated") == 1 ? "x86_64 (Rosetta)" : "x86_64"
        #endif

        var words = [NSUserName(), NSFullUserName(), FileManager.default.homeDirectoryForCurrentUser.lastPathComponent]
        words += NSFullUserName().split(separator: " ").map(String.init)
        if let computer = SCDynamicStoreCopyComputerName(nil, nil) as String? { words.append(computer) }
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String? { words.append(local) }
        // The host name from the kernel: no DNS lookup, unlike ProcessInfo.hostName.
        var host = [CChar](repeating: 0, count: 256)
        if gethostname(&host, host.count) == 0 {
            let name = String(cString: host)
            words.append(name)
            if let first = name.split(separator: ".").first { words.append(String(first)) }
        }

        return SystemInfo(
            appVersion: info["CFBundleShortVersionString"] as? String,
            appBuild: info["CFBundleVersion"] as? String,
            macOSVersion: version,
            macModel: sysctlString("hw.model"),
            architecture: architecture,
            privateWords: words
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}

/// Looks for a crash log from the previous run a few times after launch, then stops (#10). macOS may
/// write the `.ips` a little after the app was relaunched (by launchd at login, or by the user right
/// away), so one look at launch is not enough; looking for ever would be a poll.
/// Reading and parsing happen on a background queue; `onFound` is called on main, at most once.
final class CrashReportScan {
    /// Seconds after launch: 4 looks within about a minute and a half.
    static let defaultDelays: [TimeInterval] = [1, 5, 20, 60]

    private let source: CrashLogReading
    private let after: Date
    private let makeScrubber: () -> ReportScrubber
    private var scrubber: ReportScrubber?
    private let delays: [TimeInterval]
    private let queue = DispatchQueue(label: "app.dexterity.crash-reports", qos: .utility)
    private let cancelled = Atomic<Bool>(false)
    private let onFound: (CrashLog) -> Void

    /// `makeScrubber` runs once, on the scan's queue.
    init(source: CrashLogReading, after: Date, makeScrubber: @escaping () -> ReportScrubber, delays: [TimeInterval],
         onFound: @escaping (CrashLog) -> Void) {
        self.source = source
        self.after = after
        self.makeScrubber = makeScrubber
        self.delays = delays
        self.onFound = onFound
    }

    func start() {
        look(at: 0, elapsed: 0)
    }

    func cancel() {
        cancelled.set(true)
    }

    private func look(at step: Int, elapsed: TimeInterval) {
        guard step < delays.count else { return }
        let wait = max(0, delays[step] - elapsed)
        queue.asyncAfter(deadline: .now() + wait) { [self] in
            guard !cancelled.value else { return }
            let files = source.crashLogs(modifiedAfter: after)
            let scrubber = self.scrubber ?? makeScrubber()
            self.scrubber = scrubber
            if let log = CrashLog.newest(in: files, after: after, scrubber: scrubber) {
                DispatchQueue.main.async { [self] in
                    guard !cancelled.value else { return }
                    cancelled.set(true)
                    onFound(log)
                }
            } else {
                look(at: step + 1, elapsed: delays[step])
            }
        }
    }
}

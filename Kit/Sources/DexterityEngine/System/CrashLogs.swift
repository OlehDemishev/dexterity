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
    var maxFiles = 3

    func crashLogs(modifiedAfter after: Date) -> [CrashLogFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }
        let candidates = urls.compactMap { url -> (URL, Date)? in
            let name = url.lastPathComponent
            guard name.hasPrefix("Dexterity"), name.hasSuffix(".ips"),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified > after else { return nil }
            return (url, modified)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(maxFiles)

        return candidates.compactMap { url, modified in
            // Never more than the parser takes: a huge file is cut and gives a report without the stack.
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: CrashLog.maxFileSize) else { return nil }
            return CrashLogFile(name: url.lastPathComponent, modified: modified, text: String(decoding: data, as: UTF8.self))
        }
    }
}

extension SystemInfo {
    /// This Mac and the running app. Cheap: no network, no file reading beyond `sysctl`.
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
    private let scrubber: ReportScrubber
    private let delays: [TimeInterval]
    private let queue = DispatchQueue(label: "app.dexterity.crash-reports", qos: .utility)
    private let cancelled = Atomic<Bool>(false)
    private let onFound: (CrashLog) -> Void

    init(source: CrashLogReading, after: Date, scrubber: ReportScrubber, delays: [TimeInterval],
         onFound: @escaping (CrashLog) -> Void) {
        self.source = source
        self.after = after
        self.scrubber = scrubber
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

import Foundation

/// This Mac and this copy of Dexterity, for a report without a crash. The engine reads it from the
/// system; tests make one up.
public struct SystemInfo: Hashable, Sendable {
    public var appVersion: String?
    public var appBuild: String?
    /// "14.5 (23F79)".
    public var macOSVersion: String?
    /// "Mac16,10".
    public var macModel: String?
    /// "arm64", "x86_64" or "x86_64 (Rosetta)".
    public var architecture: String?
    /// The user name, full name and computer name: never in a report (`ReportScrubber`). Never shown.
    public var privateWords: [String]

    public init(
        appVersion: String? = nil,
        appBuild: String? = nil,
        macOSVersion: String? = nil,
        macModel: String? = nil,
        architecture: String? = nil,
        privateWords: [String] = []
    ) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.macOSVersion = macOSVersion
        self.macModel = macModel
        self.architecture = architecture
        self.privateWords = privateWords
    }
}

/// Everything a problem report may contain (#10, ADR-0015). The issue is public, so this is a closed
/// list: app version and build, macOS version, Mac model and architecture, the modules that are on,
/// and for a crash the exception, termination and the crashed thread's frames (image + symbol or
/// offset). No names, paths, identifiers, rules, apps, window titles or keys.
public struct ProblemReport: Codable, Hashable, Sendable {
    /// "0.1.0 (1)": the version that crashed, or the running one.
    public var appVersion: String?
    public var macOSVersion: String?
    public var macModel: String?
    public var architecture: String?
    /// Ids of the modules that are on now ("keyboard", "trackpad").
    public var modules: [String]
    /// The crash from the previous run that was not shown yet, if any.
    public var crash: CrashDetails?

    public init(
        appVersion: String? = nil,
        macOSVersion: String? = nil,
        macModel: String? = nil,
        architecture: String? = nil,
        modules: [String] = [],
        crash: CrashDetails? = nil
    ) {
        self.appVersion = appVersion
        self.macOSVersion = macOSVersion
        self.macModel = macModel
        self.architecture = architecture
        self.modules = modules
        self.crash = crash
    }

    /// A report for this Mac. With a crash log, its version and Mac details win: they describe the run
    /// that crashed.
    public static func make(system: SystemInfo, modules: [String], crashLog: CrashLog?) -> ProblemReport {
        let scrubber = ReportScrubber(privateWords: system.privateWords)
        let running = [scrubber.clean(system.appVersion, maxLength: 40),
                       scrubber.clean(system.appBuild, maxLength: 40).map { "(\($0))" }]
            .compactMap { $0 }.joined(separator: " ")
        return ProblemReport(
            appVersion: crashLog?.appVersion ?? (running.isEmpty ? nil : running),
            macOSVersion: crashLog?.macOSVersion ?? scrubber.clean(system.macOSVersion, maxLength: 60),
            macModel: crashLog?.macModel ?? scrubber.clean(system.macModel, maxLength: 40),
            architecture: crashLog?.architecture ?? scrubber.clean(system.architecture, maxLength: 30),
            modules: modules.prefix(30).compactMap { scrubber.clean($0, maxLength: 40) }.sorted(),
            crash: crashLog?.crash
        )
    }
}

/// What "Open GitHub Issue…" opens: the window shows `body` and the link carries exactly that text.
public struct IssueDraft: Hashable, Sendable {
    public var title: String
    public var body: String
    public var url: URL

    public static let newIssueURL = "https://github.com/OlehDemishev/dexterity/issues/new"
    /// GitHub refuses very long links; this keeps well under its limit.
    public static let maxURLLength = 8000
}

extension ProblemReport {
    public var issueTitle: String {
        let version = appVersion.map { " in Dexterity \($0)" } ?? ""
        guard let crash else { return "Problem report" + version }
        let what = [crash.exceptionType, crash.signal.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        return "Crash" + (what.isEmpty ? "" : ": " + what) + version
    }

    /// The issue as it will be opened. When the link would be too long, the stacks are shortened first
    /// (and the text says so), then the user's own words; `body` is always exactly what the link holds.
    public func issue(whatHappened: String, touchRecordingAttached: Bool = false, maxURLLength: Int = IssueDraft.maxURLLength) -> IssueDraft {
        let title = issueTitle
        let stackSize = max(crash?.frames.count ?? 0, crash?.exceptionBacktrace.count ?? 0)
        var limits = [stackSize, 40, 30, 20, 15, 10, 7, 5, 3, 2, 1, 0].filter { $0 <= stackSize }
        limits = limits.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }

        var draft: IssueDraft!
        for limit in limits {
            draft = makeDraft(title: title, whatHappened: whatHappened, userTextShortened: false,
                              touchRecordingAttached: touchRecordingAttached, frameLimit: limit)
            if draft.url.absoluteString.utf8.count <= maxURLLength { return draft }
        }
        // Still too long without any frames: shorten the user's text (longest that fits).
        let words = Array(whatHappened)
        var low = 0
        var high = words.count
        var best = makeDraft(title: title, whatHappened: "", userTextShortened: !words.isEmpty,
                             touchRecordingAttached: touchRecordingAttached, frameLimit: 0)
        while low <= high {
            let mid = (low + high) / 2
            let candidate = makeDraft(title: title, whatHappened: String(words.prefix(mid)), userTextShortened: true,
                                      touchRecordingAttached: touchRecordingAttached, frameLimit: 0)
            if candidate.url.absoluteString.utf8.count <= maxURLLength {
                best = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return best
    }

    private func makeDraft(title: String, whatHappened: String, userTextShortened: Bool,
                           touchRecordingAttached: Bool, frameLimit: Int) -> IssueDraft {
        let body = text(whatHappened: whatHappened, userTextShortened: userTextShortened,
                        touchRecordingAttached: touchRecordingAttached, frameLimit: frameLimit)
        let link = IssueDraft.newIssueURL + "?title=" + Self.encode(title) + "&body=" + Self.encode(body)
        // Every character outside A–Z a–z 0–9 - . _ ~ is percent-encoded, so this always parses.
        return IssueDraft(title: title, body: body, url: URL(string: link)!)
    }

    /// The issue's text (GitHub Markdown).
    func text(whatHappened: String, userTextShortened: Bool, touchRecordingAttached: Bool, frameLimit: Int) -> String {
        var lines: [String] = []
        lines.append("### What happened?")
        lines.append("")
        let words = whatHappened.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append(words.isEmpty ? "_Not filled in._" : words)
        if userTextShortened {
            lines.append("")
            lines.append("_This text was shortened to fit in a link._")
        }
        if touchRecordingAttached {
            lines.append("")
            lines.append("A touch recording is attached below (touch positions only, no keys).")
        }

        if let crash {
            lines.append("")
            lines.append("### Crash")
            lines.append("")
            let exception = [crash.exceptionType, crash.signal.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
            lines.append("- Exception: " + (exception.isEmpty ? "unknown" : exception))
            if let subtype = crash.exceptionSubtype { lines.append("- Details: " + subtype) }
            if let termination = crash.termination { lines.append("- Termination: " + termination) }
            if let thread = crash.crashedThread {
                lines.append("- Crashed thread: \(thread)" + (crash.crashedThreadIsMain ? " (main thread)" : ""))
            }
            var shortened = false
            for (heading, frames) in [("Crashed thread", crash.frames), ("Exception backtrace", crash.exceptionBacktrace)]
            where !frames.isEmpty {
                lines.append("")
                lines.append("**\(heading)**")
                lines.append("")
                lines.append("```text")
                let shown = frames.prefix(frameLimit)
                for (i, frame) in shown.enumerated() {
                    lines.append(String(i).padding(toLength: 4, withPad: " ", startingAt: 0) + frame.text)
                }
                if shown.count < frames.count {
                    shortened = true
                    lines.append("… \(frames.count - shown.count) more frames not shown")
                }
                lines.append("```")
            }
            if crash.frames.isEmpty && crash.exceptionBacktrace.isEmpty {
                lines.append("")
                lines.append("_The crash log had no readable stack._")
            }
            if shortened {
                lines.append("")
                lines.append("_The stack was shortened to fit in a link._")
            }
        }

        lines.append("")
        lines.append("### Mac")
        lines.append("")
        lines.append("- Dexterity: " + (appVersion ?? "unknown"))
        lines.append("- macOS: " + (macOSVersion ?? "unknown"))
        let mac = [macModel, architecture].compactMap { $0 }.joined(separator: ", ")
        lines.append("- Mac: " + (mac.isEmpty ? "unknown" : mac))
        lines.append("- Modules on: " + (modules.isEmpty ? "none" : modules.joined(separator: ", ")))
        lines.append("")
        lines.append("_Made with Report a Problem in Dexterity. Nothing else was collected._")
        return lines.joined(separator: "\n")
    }

    /// Percent-encodes everything but unreserved ASCII (RFC 3986), so `&`, `+`, `#`, `=`, newlines and
    /// emoji survive as text.
    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
}

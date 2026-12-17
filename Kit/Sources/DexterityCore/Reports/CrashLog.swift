import Foundation

/// A crash log file as the engine found it in `~/Library/Logs/DiagnosticReports` (#10). The engine
/// reads the folder; everything here is pure, so tests never touch the real folder.
public struct CrashLogFile: Hashable, Sendable {
    /// The file name only (`Dexterity-2026-01-02-030405.ips`), never the folder.
    public var name: String
    /// When macOS wrote the file. Decides "new since the last crash report shown".
    public var modified: Date
    /// The file's text, possibly cut at `CrashLog.maxFileSize` by the reader.
    public var text: String

    public init(name: String, modified: Date, text: String) {
        self.name = name
        self.modified = modified
        self.text = text
    }
}

/// What the report keeps from a macOS crash log (`.ips`). Only these fields, nothing else, are read
/// from the file (ADR-0015); every string has passed `ReportScrubber`.
public struct CrashLog: Codable, Hashable, Sendable {
    public var appVersion: String?
    public var macOSVersion: String?
    public var macModel: String?
    public var architecture: String?
    public var crash: CrashDetails

    public init(appVersion: String?, macOSVersion: String?, macModel: String?, architecture: String?, crash: CrashDetails) {
        self.appVersion = appVersion
        self.macOSVersion = macOSVersion
        self.macModel = macModel
        self.architecture = architecture
        self.crash = crash
    }

    public static let bundleID = "app.dexterity"
    /// Larger files are cut by the reader; a cut file has no readable body, so its report has no stack.
    public static let maxFileSize = 2 * 1024 * 1024
    /// Frames kept per stack before the link's length limit is applied.
    public static let maxFrames = 60

    /// Reads a `.ips` crash log: line 1 is a JSON header, the rest a JSON body (macOS 12+).
    ///
    /// Lenient: a missing field is left out; a body that cannot be read (truncated, unknown format)
    /// gives a report without the stack. Returns nil only when the file is not a Dexterity crash:
    /// the bundle id is missing or different, or the log is not a crash (`bug_type` other than 309).
    /// Never throws, never traps; JSONSerialization limits nesting, and the input is cut at
    /// `maxFileSize`.
    public static func parse(_ text: String, date: Date, scrubber: ReportScrubber = ReportScrubber()) -> CrashLog? {
        let limited = text.utf8.count > maxFileSize ? String(decoding: Data(text.utf8.prefix(maxFileSize)), as: UTF8.self) : text
        let headerLine: Substring
        let bodyText: Substring
        if let newline = limited.firstIndex(of: "\n") {
            headerLine = limited[..<newline]
            bodyText = limited[limited.index(after: newline)...]
        } else {
            headerLine = limited[...]
            bodyText = ""
        }
        let header = object(from: headerLine) ?? [:]
        let body = object(from: bodyText) ?? [:]

        // Ours? Header first, then the body's bundle info. A file named Dexterity-… is not enough.
        let bundleInfo = body["bundleInfo"] as? [String: Any] ?? [:]
        let bundle = (header["bundleID"] as? String) ?? (bundleInfo["CFBundleIdentifier"] as? String)
        guard bundle == bundleID else { return nil }
        if let type = (header["bug_type"] as? String) ?? (body["bug_type"] as? String), type != "309" {
            return nil
        }

        func clean(_ value: Any?, _ max: Int = 80) -> String? {
            scrubber.clean(value as? String, maxLength: max)
        }

        // Version: "0.1.0 (1)".
        let version = clean(bundleInfo["CFBundleShortVersionString"]) ?? clean(header["app_version"])
        let build = clean(bundleInfo["CFBundleVersion"]) ?? clean(header["build_version"])
        let appVersion = [version, build.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")

        // macOS: "27.2.1 (26B131)".
        var macOS: String?
        if let os = body["osVersion"] as? [String: Any], let train = clean(os["train"]) {
            let number = train.hasPrefix("macOS ") ? String(train.dropFirst(6)) : train
            macOS = [number, clean(os["build"]).map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        } else if let os = clean(header["os_version"]) {
            macOS = os.hasPrefix("macOS ") ? String(os.dropFirst(6)) : os
        }

        var architecture: String?
        switch body["cpuType"] as? String {
        case "ARM-64": architecture = "arm64"
        case "X86-64": architecture = "x86_64"
        case let other?: architecture = clean(other, 20)
        case nil: architecture = nil
        }
        if let arch = architecture, boolean(body["translated"]) == true {
            architecture = arch + " (Rosetta)"
        }

        var crash = CrashDetails(date: date)
        if let exception = body["exception"] as? [String: Any] {
            crash.exceptionType = clean(exception["type"], 60)
            crash.signal = clean(exception["signal"], 30)
            crash.exceptionSubtype = clean(exception["subtype"], 120)
        }
        if let termination = body["termination"] as? [String: Any] {
            // Namespace, code and the short indicator only. `reasons` and `details` can hold paths and
            // free text, so they are never read.
            let code = integer(termination["code"]).map { "code \($0)" }
            let parts = [clean(termination["namespace"], 30), code, clean(termination["indicator"], 80)]
            let joined = parts.compactMap { $0 }.joined(separator: ", ")
            crash.termination = joined.isEmpty ? nil : joined
        }

        // Image names are cleaned only for the frames that are kept, once each.
        let rawImages = body["usedImages"] as? [Any] ?? []
        var imageNames: [Int: String] = [:]
        func imageName(_ index: Int64?) -> String {
            guard let index, index >= 0, index < Int64(rawImages.count) else { return "???" }
            let i = Int(index)
            if let known = imageNames[i] { return known }
            // The image's name only: its `path` holds the user's folders.
            let name = clean((rawImages[i] as? [String: Any])?["name"], 80) ?? "???"
            imageNames[i] = name
            return name
        }

        if let faulting = integer(body["faultingThread"]),
           let threads = body["threads"] as? [Any], faulting >= 0, faulting < Int64(threads.count),
           let thread = threads[Int(faulting)] as? [String: Any] {
            crash.crashedThread = Int(faulting)
            crash.crashedThreadIsMain = (thread["queue"] as? String) == "com.apple.main-thread"
            crash.frames = (thread["frames"] as? [Any] ?? []).prefix(maxFrames).compactMap { item in
                guard let frame = item as? [String: Any] else { return nil }
                // Decided on the cleaned symbol: one that cleans to nothing falls back to the offset.
                let symbol = clean(frame["symbol"], 200)
                return StackFrame(
                    image: imageName(integer(frame["imageIndex"])),
                    symbol: symbol,
                    offset: symbol == nil ? integer(frame["imageOffset"]) : integer(frame["symbolLocation"])
                )
            }
        }

        // An uncaught exception's own stack, which the crashed thread no longer shows. Text lines like
        // "3   AppKit    0x000000019b8a1ae0 -[NSWindow …] + 1716"; the address is dropped. A line in any
        // other shape is left out, never copied. Only the first `maxFrames` lines are split off.
        if let backtraces = body["asiBacktraces"] as? [Any], let first = backtraces.first as? String {
            crash.exceptionBacktrace = first
                .split(maxSplits: maxFrames, omittingEmptySubsequences: true, whereSeparator: \.isNewline)
                .prefix(maxFrames)
                .compactMap { parseBacktraceLine($0, scrubber: scrubber) }
        }

        return CrashLog(
            appVersion: appVersion.isEmpty ? nil : appVersion,
            macOSVersion: macOS,
            macModel: clean(body["modelCode"], 40),
            architecture: architecture,
            crash: crash
        )
    }

    /// The newest Dexterity crash written after `after`, or nil. Files not named `Dexterity…ips` or not
    /// from Dexterity (bundle id) are skipped.
    public static func newest(in files: [CrashLogFile], after: Date, scrubber: ReportScrubber = ReportScrubber()) -> CrashLog? {
        let candidates = files
            // A little slack: the mark is stored with millisecond precision, file dates are finer.
            .filter { $0.name.hasPrefix("Dexterity") && $0.name.hasSuffix(".ips") && $0.modified.timeIntervalSince(after) > 0.01 }
            .sorted { $0.modified > $1.modified }
        for file in candidates {
            if let log = parse(file.text, date: file.modified, scrubber: scrubber) { return log }
        }
        return nil
    }

    /// A JSON integer. JSONSerialization gives booleans as NSNumber too: `true` is not 1 here.
    static func integer(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(), abs(double) < 9.0e18 else { return nil }
        return number.int64Value
    }

    /// A JSON boolean, never a number.
    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func object(from text: Substring) -> [String: Any]? {
        guard !text.isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static let backtraceLine = try! NSRegularExpression(
        pattern: "^\\s*\\d+\\s+(\\S(?:.*?\\S)?)\\s+0x[0-9A-Fa-f]+\\s+(.+?)\\s*$"
    )

    static func parseBacktraceLine(_ line: Substring, scrubber: ReportScrubber) -> StackFrame? {
        let text = String(line.prefix(1000))
        let range = NSRange(text.startIndex..., in: text)
        guard let match = backtraceLine.firstMatch(in: text, range: range),
              let imageRange = Range(match.range(at: 1), in: text),
              let restRange = Range(match.range(at: 2), in: text) else { return nil }
        let image = scrubber.clean(String(text[imageRange]), maxLength: 80) ?? "???"
        var rest = String(text[restRange])
        var offset: Int64?
        // "symbol + 1716"
        if let plus = rest.range(of: " + ", options: .backwards), let value = Int64(rest[plus.upperBound...]) {
            offset = value
            rest = String(rest[..<plus.lowerBound])
        }
        // An unsymbolicated frame repeats the image name or an address: keep the offset only.
        var symbol: String? = scrubber.clean(rest, maxLength: 200)
        if symbol == image || rest.hasPrefix("0x") { symbol = nil }
        return StackFrame(image: image, symbol: symbol, offset: offset)
    }
}

/// The crash itself. `date` stays on this Mac: it marks the crash as shown and is never in the report text.
public struct CrashDetails: Codable, Hashable, Sendable {
    public var date: Date
    public var exceptionType: String?
    public var signal: String?
    public var exceptionSubtype: String?
    public var termination: String?
    public var crashedThread: Int?
    public var crashedThreadIsMain: Bool
    public var frames: [StackFrame]
    /// The uncaught exception's backtrace, if macOS kept one.
    public var exceptionBacktrace: [StackFrame]

    public init(
        date: Date,
        exceptionType: String? = nil,
        signal: String? = nil,
        exceptionSubtype: String? = nil,
        termination: String? = nil,
        crashedThread: Int? = nil,
        crashedThreadIsMain: Bool = false,
        frames: [StackFrame] = [],
        exceptionBacktrace: [StackFrame] = []
    ) {
        self.date = date
        self.exceptionType = exceptionType
        self.signal = signal
        self.exceptionSubtype = exceptionSubtype
        self.termination = termination
        self.crashedThread = crashedThread
        self.crashedThreadIsMain = crashedThreadIsMain
        self.frames = frames
        self.exceptionBacktrace = exceptionBacktrace
    }
}

/// One frame: the image's name and the symbol, or the offset into the image when there is no symbol.
public struct StackFrame: Codable, Hashable, Sendable {
    public var image: String
    public var symbol: String?
    public var offset: Int64?

    public init(image: String, symbol: String?, offset: Int64?) {
        self.image = image
        self.symbol = symbol
        self.offset = offset
    }

    /// "AppKit  -[NSView layout] + 52", or "AppKit + 17079896" without a symbol.
    public var text: String {
        let offsetText = offset.map { " + \($0)" } ?? ""
        if let symbol { return "\(image)  \(symbol)\(offsetText)" }
        return image + offsetText
    }
}

import Foundation
import DexterityCore

/// Runs `hidutil property`. `SystemHIDUtil` is the real one; tests pass a fake, so they never read or change the
/// Mac's key mapping. `matching` is hidutil's `--matching` argument: a device string such as "keyboard" or JSON.
protocol HIDUtilRunning: AnyObject {
    /// `hidutil property [--matching m] --set json`: true if it exited with status 0 within `timeout`. Without
    /// `matching` it sets EVERY service (Dexterity never does). Blocks the calling thread.
    func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool
    /// What `hidutil property [--matching m] --get UserKeyMapping` printed (a table, see `HIDMapping.parseTable`);
    /// nil if it did not run, did not exit with status 0 within `timeout`, or printed no text. Blocks.
    func get(matching: String?, timeout: TimeInterval) -> String?
    /// What `hidutil list` printed (see `HIDDeviceList.parse`); nil as `get`. Blocks.
    func list(timeout: TimeInterval) -> String?
}

final class SystemHIDUtil: HIDUtilRunning, PointerHID {
    /// How long a hidutil that timed out gets to end after SIGTERM, and again after SIGKILL.
    static let killGrace: TimeInterval = 1

    private let executableURL: URL

    /// Tests pass a script of their own; nothing else changes the path.
    init(executableURL: URL = URL(fileURLWithPath: "/usr/bin/hidutil")) {
        self.executableURL = executableURL
    }

    func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool {
        run(Self.property(matching) + ["--set", json], timeout: timeout) != nil
    }

    func get(matching: String?, timeout: TimeInterval) -> String? {
        run(Self.property(matching) + ["--get", "UserKeyMapping"], timeout: timeout)
    }

    func list(timeout: TimeInterval) -> String? {
        run(["list"], timeout: timeout)
    }

    func read(_ key: String, matching: String, timeout: TimeInterval) -> String? {
        run(Self.property(matching) + ["--get", key], timeout: timeout)
    }

    private static func property(_ matching: String?) -> [String] {
        ["property"] + (matching.map { ["--matching", $0] } ?? [])
    }

    /// The output (text) if hidutil exited with status 0 within `timeout`. The output is read while hidutil runs,
    /// on another queue, so one that passes the pipe's 64 KB (`hidutil list` with docks) cannot block hidutil.
    private func run(_ arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            dexLog("Dexterity: hidutil failed: \(error)")
            return nil
        }
        // The parent's copy of the write end must go, or the reader never sees the end of the output.
        try? pipe.fileHandleForWriting.close()
        let collected = LockedBuffer()
        let readerDone = DispatchSemaphore(value: 0)
        let reading = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            collected.set(reading.readDataToEndOfFile())
            readerDone.signal()
        }
        // DispatchTime is monotonic: a clock change cannot cut the wait short or stretch it.
        guard Self.waitForExit(process, upTo: timeout) else {
            // A hidutil left running could set its mapping after a later run, with no marker to match.
            // End it before the next run starts.
            dexLog("Dexterity: hidutil did not finish within \(timeout) s; stopping it")
            process.terminate()
            if !Self.waitForExit(process, upTo: Self.killGrace) {
                kill(process.processIdentifier, SIGKILL)
                _ = Self.waitForExit(process, upTo: Self.killGrace)
            }
            return nil
        }
        if process.terminationStatus != 0 {
            dexLog("Dexterity: hidutil exited with status \(process.terminationStatus)")
            return nil
        }
        guard readerDone.wait(timeout: .now() + Self.killGrace) == .success else { return nil }
        // Lossy: a product name that is not UTF-8 elsewhere in the output must not make it all unreadable.
        return String(decoding: collected.data, as: UTF8.self)
    }

    private final class LockedBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = Data()
        func set(_ data: Data) { lock.lock(); stored = data; lock.unlock() }
        var data: Data { lock.lock(); defer { lock.unlock() }; return stored }
    }

    private static func waitForExit(_ process: Process, upTo seconds: TimeInterval) -> Bool {
        let deadline = DispatchTime.now() + seconds
        while process.isRunning && DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        return !process.isRunning
    }
}

/// One entry of hidutil's `UserKeyMapping`: a source usage and a destination usage, each with its usage page in
/// the upper 32 bits (the keyboard page 7 for Dexterity's own: `0x7_0000_0000 | usage`). Entries of other pages
/// (consumer 0xC, vendor pages) belong to other apps and are only ever carried along.
struct HIDMappingEntry: Hashable, Codable {
    var src: UInt64
    var dst: UInt64

    static let keyboardPage: UInt64 = 0x7_0000_0000

    init(src: UInt64, dst: UInt64) {
        self.src = src
        self.dst = dst
    }

    init(_ remap: HIDKeyRemap) {
        self.init(src: Self.keyboardPage | UInt64(remap.fromUsage), dst: Self.keyboardPage | UInt64(remap.toUsage))
    }
}

/// A keyboard service as `hidutil property --matching keyboard --get UserKeyMapping` shows it. `hidutil` keeps
/// one mapping PER SERVICE (a headset, a USB keyboard and a virtual keyboard can all differ).
struct HIDService: Equatable {
    /// Lowercase hexadecimal, no "0x": as the table prints it.
    var registryID: String
    var mapping: [HIDMappingEntry]
}

/// A service as `hidutil list` shows it: what a `--matching` can say about it. Never a name, a serial number or an
/// address (ADR-0035). A number that is "(null)" is nil: the matching leaves that key out.
struct HIDListedDevice: Equatable {
    var registryID: String
    var vendorID: UInt64?
    var productID: UInt64?
    var locationID: UInt64?
    /// The Transport column ("USB", "Bluetooth Low Energy", "Virtual"…); nil if it cannot be read.
    var transport: String?
    /// The Built-In column: true for the Mac's own keyboard; nil if it cannot be read.
    var isBuiltIn: Bool?
    var usagePage: UInt64?
    var usage: UInt64?

    init(registryID: String, vendorID: UInt64? = nil, productID: UInt64? = nil, locationID: UInt64? = nil,
         transport: String? = nil, isBuiltIn: Bool? = nil, usagePage: UInt64? = nil, usage: UInt64? = nil) {
        (self.usagePage, self.usage) = (usagePage, usage)
        self.registryID = registryID
        self.vendorID = vendorID
        self.productID = productID
        self.locationID = locationID
        self.transport = transport
        self.isBuiltIn = isBuiltIn
    }

    /// A USB keyboard's LocationID is a place on the bus. A Bluetooth keyboard's is made from its Bluetooth address:
    /// it is never put in a matching, the marker or a log, whatever the transport is called (ADR-0035). So only
    /// a transport that is exactly "USB" allows it, and one that cannot be read does not.
    var allowedLocation: UInt64? {
        guard transport == "USB", let locationID, locationID <= UInt64(UInt32.max) else { return nil }
        return locationID
    }
}

enum HIDMapping {
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"
    static let keyboards = "keyboard"

    /// What `hidutil property --matching … --get UserKeyMapping` printed: a header line, then one row per
    /// service, `<RegistryID>  UserKeyMapping  <value>`, the value being `(null)` or an old-style property list
    /// array that spans several lines until the next row. Nothing printed (nothing matched) is no services. nil
    /// if anything cannot be read: a mapping read in part would lose the rest when it is set back.
    static func parseTable(_ text: String) -> [HIDService]? {
        var services: [HIDService] = []
        var id: String?
        var value = ""
        var sawHeader = false
        func finish() -> Bool {
            guard let id else { return true }
            guard let mapping = parseEntries(value) else { return false }
            services.append(HIDService(registryID: id, mapping: mapping))
            return true
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(line)
            if let row = parseRowStart(line) {
                guard finish() else { return nil }
                id = row.id
                value = row.rest
            } else if id != nil {
                value += "\n" + line
            } else if line.hasPrefix("RegistryID"), !sawHeader {
                sawHeader = true
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                return nil
            }
        }
        guard finish() else { return nil }
        return services
    }

    private static func parseRowStart(_ line: String) -> (id: String, rest: String)? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[1] == "UserKeyMapping",
              !parts[0].isEmpty, parts[0].allSatisfy({ $0.isHexDigit }) else { return nil }
        return (parts[0].lowercased(), parts.count == 3 ? String(parts[2]) : "")
    }

    /// The entries of one value: "(null)" or nothing is no mapping. nil if it is neither an old-style property list
    /// nor JSON, or an entry is anything but a source and a destination.
    static func parseEntries(_ text: String) -> [HIDMappingEntry]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "(null)" { return [] }
        let data = Data(trimmed.utf8)
        let value: Any
        if let json = try? JSONSerialization.jsonObject(with: data) {
            value = json
        } else if let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            value = list
        } else {
            return nil
        }
        guard let items = value as? [Any] else { return nil }
        var entries: [HIDMappingEntry] = []
        for item in items {
            guard let dictionary = item as? [String: Any], dictionary.count == 2,
                  let src = number(dictionary[srcKey]), let dst = number(dictionary[dstKey])
            else { return nil }
            entries.append(HIDMappingEntry(src: src, dst: dst))
        }
        return entries
    }

    private static func number(_ value: Any?) -> UInt64? {
        if let text = value as? String { return UInt64(text) }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.uint64Value }
        return nil
    }

    /// JSON for `hidutil property --set`.
    static func json(_ entries: [HIDMappingEntry]) -> String {
        let items = entries.map { "{\"\(srcKey)\":\($0.src),\"\(dstKey)\":\($0.dst)}" }
        return "{\"UserKeyMapping\":[" + items.joined(separator: ",") + "]}"
    }
}

enum HIDDeviceList {
    /// The services `hidutil list` printed. A line is one when its first six columns are VendorID, ProductID and
    /// LocationID (hexadecimal or "(null)"), UsagePage and Usage (decimal) and RegistryID (hexadecimal). The
    /// Transport is read from the header's column offsets (it can contain spaces); if the row does not line up
    /// with them it is unknown. The product name and the rest are never read.
    static func parse(_ text: String) -> [HIDListedDevice] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        var transportStart: Int?
        var transportEnd: Int?
        // Built-In is the last column of the header: its value is then the last word of a row (the columns before it
        // can be wider than their header, and a product name can hold spaces and non-ASCII characters).
        var builtInIsLast = false
        if let header = lines.first(where: { $0.hasPrefix("VendorID") }),
           let transport = header.range(of: "Transport"),
           let end = header.range(of: "Class", range: transport.upperBound..<header.endIndex) {
            transportStart = header.distance(from: header.startIndex, to: transport.lowerBound)
            transportEnd = header.distance(from: header.startIndex, to: end.lowerBound)
        }
        if let header = lines.first(where: { $0.hasPrefix("VendorID") }) {
            builtInIsLast = header.trimmingCharacters(in: .whitespaces).hasSuffix("Built-In")
        }
        return lines.compactMap { line in
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count >= 6, UInt64(columns[3]) != nil, UInt64(columns[4]) != nil,
                  let id = hex(columns[5]), let vendor = optionalHex(columns[0]),
                  let product = optionalHex(columns[1]), let location = optionalHex(columns[2])
            else { return nil }
            return HIDListedDevice(registryID: String(id, radix: 16), vendorID: vendor, productID: product,
                                   locationID: location, transport: transport(of: line, idEnd: columns[5].endIndex,
                                                                                    start: transportStart, end: transportEnd),
                                   isBuiltIn: builtInIsLast ? builtIn(columns.last) : nil,
                                   usagePage: UInt64(columns[3]), usage: UInt64(columns[4]))
        }
    }

    /// The Built-In column's value: "1" or "0"; anything else is unknown.
    private static func builtIn(_ value: Substring?) -> Bool? {
        switch value {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    /// `idEnd` is where the RegistryID column's text ends in `line` (its own position, not a search for the same text).
    private static func transport(of line: String, idEnd: String.Index, start: Int?, end: Int?) -> String? {
        guard let start, let end,
              line.distance(from: line.startIndex, to: idEnd) <= start,
              line.count >= end else { return nil }
        let from = line.index(line.startIndex, offsetBy: start)
        let to = line.index(line.startIndex, offsetBy: end)
        let value = line[from..<to].trimmingCharacters(in: .whitespaces)
        return value.isEmpty || value == "(null)" ? nil : value
    }

    /// nil: the column is neither a hex number nor "(null)", so the row is not a service. `.some(nil)`: "(null)".
    private static func optionalHex(_ text: Substring) -> UInt64?? {
        if text == "(null)" { return .some(nil) }
        return hex(text).map { .some($0) }
    }

    private static func hex(_ text: Substring) -> UInt64? {
        guard text.hasPrefix("0x") else { return nil }
        return UInt64(text.dropFirst(2), radix: 16)
    }
}

enum HIDMatching {
    /// A `--matching` for these keyboard services: any of one dictionary per device with its vendor and product (a
    /// "(null)" one is left out) and the keyboard usage (page 1, usage 6), decimal numbers, plus the location of a
    /// device whose location may be used (`allowedLocation`) when `withLocation`. It may select more than these:
    /// the caller reads back what it selects (`--matching … --get`) before it sets anything.
    static func json(for devices: [HIDListedDevice], withLocation: Bool) -> String {
        var seen = Set<String>()
        var items: [String] = []
        for device in devices {
            var parts: [String] = []
            if let vendor = device.vendorID { parts.append("\"VendorID\":\(vendor)") }
            if let product = device.productID { parts.append("\"ProductID\":\(product)") }
            if withLocation, let location = device.allowedLocation { parts.append("\"LocationID\":\(location)") }
            parts.append("\"PrimaryUsagePage\":1")
            parts.append("\"PrimaryUsage\":6")
            let item = "{" + parts.joined(separator: ",") + "}"
            if seen.insert(item).inserted { items.append(item) }
        }
        return "[" + items.joined(separator: ",") + "]"
    }
}

/// Why Dexterity's key remaps are not all on, for the menu (never a pop-up).
enum HIDRemapProblem: Equatable {
    /// The mappings that are on could not be read, so nothing was changed: replacing a mapping nobody can see
    /// would take other apps' remaps away.
    case unreadable
    /// The marker could not be written or hidutil failed.
    case notApplied
    /// A keyboard could not be told apart from another with different remaps (a `--matching` that selects
    /// exactly it does not exist), so it got none.
    case someKeyboardsSkipped
    /// These keys (usages on the keyboard page) are already mapped by another app: theirs stay, ours is not applied.
    case conflicts([UInt32])
}

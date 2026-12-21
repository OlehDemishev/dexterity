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

final class SystemHIDUtil: HIDUtilRunning {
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

    private static func property(_ matching: String?) -> [String] {
        ["property"] + (matching.map { ["--matching", $0] } ?? [])
    }

    /// The output (text) if hidutil exited with status 0 within `timeout`. The output is a few lines to a few
    /// hundred, read after hidutil ended: one that fills the pipe (64 KB) stops hidutil, the wait times out and
    /// nothing is read, so the caller changes nothing.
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
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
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
/// address (ADR-0035).
struct HIDListedDevice: Equatable {
    var registryID: String
    var vendorID: UInt64
    var productID: UInt64
    var locationID: UInt64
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
    /// LocationID (hexadecimal), UsagePage and Usage (decimal) and RegistryID (hexadecimal); the rest (the
    /// transport, the product name) is never read.
    static func parse(_ text: String) -> [HIDListedDevice] {
        text.split(separator: "\n").compactMap { line in
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count >= 6,
                  let vendor = hex(columns[0]), let product = hex(columns[1]), let location = hex(columns[2]),
                  UInt64(columns[3]) != nil, UInt64(columns[4]) != nil, let id = hex(columns[5])
            else { return nil }
            return HIDListedDevice(registryID: String(id, radix: 16), vendorID: vendor, productID: product,
                                   locationID: location)
        }
    }

    private static func hex(_ text: Substring) -> UInt64? {
        guard text.hasPrefix("0x") else { return nil }
        return UInt64(text.dropFirst(2), radix: 16)
    }
}

enum HIDMatching {
    /// A `--matching` for these keyboard services: any of one dictionary per distinct vendor, product (and
    /// location, when asked) with the keyboard usage (page 1, usage 6), decimal numbers. It may select more
    /// than these: the caller reads back what it selects (`--matching … --get`) before it sets anything. A
    /// location above 32 bits (Bluetooth Low Energy prints a sign-extended one) never matches, so it is left out.
    static func json(for devices: [HIDListedDevice], withLocation: Bool) -> String {
        var seen = Set<String>()
        var items: [String] = []
        for device in devices {
            var item = "\"VendorID\":\(device.vendorID),\"ProductID\":\(device.productID)"
            if withLocation { item += ",\"LocationID\":\(device.locationID)" }
            item += ",\"PrimaryUsagePage\":1,\"PrimaryUsage\":6"
            if seen.insert(item).inserted { items.append("{" + item + "}") }
        }
        return "[" + items.joined(separator: ",") + "]"
    }

    static func canUseLocation(_ device: HIDListedDevice) -> Bool { device.locationID <= UInt64(UInt32.max) }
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

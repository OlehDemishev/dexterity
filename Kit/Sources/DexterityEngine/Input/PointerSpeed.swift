import DexterityCore
import Foundation
import IOKit
import IOKit.hid

/// What the pointer's speed needs from `hidutil`. The default does nothing, so tests never change this Mac's mouse.
protocol PointerHID: AnyObject {
    /// What `hidutil list` printed; nil if it failed. Blocks.
    func list(timeout: TimeInterval) -> String?
    /// What `hidutil property --matching m --get key` printed; nil if it failed. Blocks.
    func read(_ key: String, matching: String, timeout: TimeInterval) -> String?
    func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool
}

final class NoPointerHID: PointerHID {
    func list(timeout: TimeInterval) -> String? { nil }
    func read(_ key: String, matching: String, timeout: TimeInterval) -> String? { nil }
    func set(_ json: String, matching: String?, timeout: TimeInterval) -> Bool { false }
}

/// Says when a HID device arrives: a mouse that reconnects comes back with macOS's values.
protocol PointerDeviceWatching: AnyObject {
    var onArrival: (() -> Void)? { get set }
    func watch(_ on: Bool)
}

final class NoPointerDevices: PointerDeviceWatching {
    var onArrival: (() -> Void)?
    func watch(_ on: Bool) {}
}

/// IOKit's notification of new HID devices. Main thread.
final class PointerDeviceWatch: PointerDeviceWatching {
    var onArrival: (() -> Void)?
    private var port: IONotificationPortRef?
    private var iterator: io_iterator_t = 0

    func watch(_ on: Bool) {
        if on, port == nil {
            guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
            self.port = port
            IONotificationPortSetDispatchQueue(port, .main)
            let callback: IOServiceMatchingCallback = { context, iterator in
                guard let context, PointerDeviceWatch.drain(iterator) else { return }
                Unmanaged<PointerDeviceWatch>.fromOpaque(context).takeUnretainedValue().onArrival?()
            }
            IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching(kIOHIDDeviceKey), callback,
                                             Unmanaged.passUnretained(self).toOpaque(), &iterator)
            // The devices that are there already: taking them arms the notification.
            _ = Self.drain(iterator)
        } else if !on, let port {
            IOObjectRelease(iterator)
            IONotificationPortDestroy(port)
            self.port = nil
        }
    }

    private static func drain(_ iterator: io_iterator_t) -> Bool {
        var any = false
        while case let device = IOIteratorNext(iterator), device != 0 {
            IOObjectRelease(device)
            any = true
        }
        return any
    }
}

/// The values a mouse had, kept while Dexterity's are on.
private struct PointerMarker: Codable {
    struct Entry: Codable {
        var matching: String
        var acceleration: Int
        var linear: Int
    }
    var boot: String?
    var entries: [Entry]
}

/// Sets the speed and the acceleration of every mouse and puts back what each had (ADR-0067 point 5). The old values are
/// written down BEFORE anything is changed, so a start after a crash can put them back; a restart of the Mac resets them
/// by itself. A mouse whose old values cannot be read is left alone. Everything runs on a queue of its own.
/// Which keys to set was learned from LinearMouse (MIT, github.com/linearmouse/linearmouse); none of its code is copied.
final class PointerSpeedController {
    static let accelerationKey = "HIDMouseAcceleration"
    static let linearKey = "HIDUseLinearScalingMouseAcceleration"
    static let timeout: TimeInterval = 3
    static let quitTimeout: TimeInterval = 3

    private let markerURL: URL
    private let hid: PointerHID
    private let currentBoot: () -> String?
    private let queue = DispatchQueue(label: "app.dexterity.pointerspeed", qos: .userInitiated)
    /// Called on the controller's queue with how many mice have the chosen values.
    var onApplied: ((Int) -> Void)?

    init(markerURL: URL, hid: PointerHID, currentBoot: @escaping () -> String?) {
        (self.markerURL, self.hid, self.currentBoot) = (markerURL, hid, currentBoot)
    }

    /// Puts back what an earlier apply changed, then sets `settings` (nothing, if they change nothing).
    func apply(_ settings: PointerSettings) {
        queue.async { [self] in
            let kept = restoreNow()
            guard settings.changesSomething else { return }
            var entries = kept
            var count = 0
            for matching in mice() {
                // A mouse that could not be restored keeps the values written down for it: ours are never "the old ones".
                let entry: PointerMarker.Entry
                if let known = entries.first(where: { $0.matching == matching }) {
                    entry = known
                } else {
                    guard let acceleration = value(Self.accelerationKey, matching), let acceleration,
                          let linear = value(Self.linearKey, matching) else { continue }
                    entry = PointerMarker.Entry(matching: matching, acceleration: acceleration, linear: linear ?? 0)
                    entries.append(entry)
                    guard write(entries) else { break }
                }
                let speed = settings.speed.map { Int(($0 * 65_536).rounded()) } ?? entry.acceleration
                let linear = settings.withoutAcceleration ? 1 : entry.linear
                if hid.set(Self.json(speed, linear), matching: matching, timeout: Self.timeout) { count += 1 }
            }
            onApplied?(count)
        }
    }

    /// Puts back everything that is written down.
    func restore() {
        queue.async { [self] in _ = restoreNow() }
    }

    @discardableResult
    func waitUntilIdle(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    // MARK: - On the queue

    /// The entries that could not be put back.
    private func restoreNow() -> [PointerMarker.Entry] {
        guard let data = try? Data(contentsOf: markerURL) else { return [] }
        var marker = (try? JSONDecoder().decode(PointerMarker.self, from: data)) ?? PointerMarker(boot: nil, entries: [])
        // A restart has reset every value: what is written down is from before it.
        if let boot = marker.boot, let now = currentBoot(), boot != now { marker.entries = [] }
        let kept = marker.entries.filter { entry in
            // A mouse that is gone has forgotten our values with it.
            if let text = hid.read(Self.accelerationKey, matching: entry.matching, timeout: Self.timeout),
               Self.values(text, key: Self.accelerationKey).isEmpty { return false }
            return !hid.set(Self.json(entry.acceleration, entry.linear), matching: entry.matching, timeout: Self.timeout)
        }
        if kept.isEmpty { try? FileManager.default.removeItem(at: markerURL) } else { _ = write(kept) }
        return kept
    }

    private func write(_ entries: [PointerMarker.Entry]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: markerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(PointerMarker(boot: currentBoot(), entries: entries)).write(to: markerURL, options: .atomic)
            return true
        } catch {
            dexLog("Dexterity: could not write the pointer marker: \(error)")
            return false
        }
    }

    /// One `--matching` for each mouse `hidutil list` shows: the mouse usage, but never the built-in trackpad and never an
    /// Apple device other than the Magic Mouse (Apple's trackpads say they are mice too).
    private func mice() -> [String] {
        guard let text = hid.list(timeout: Self.timeout) else { return [] }
        let magicMice: Set<UInt64> = [0x030d, 0x0269, 0x0323]
        var result: [String] = []
        for device in HIDDeviceList.parse(text) where device.usagePage == 1 && device.usage == 2 && device.isBuiltIn != true {
            guard let vendor = device.vendorID, let product = device.productID, vendor != 0 else { continue }
            if vendor == 0x05ac || vendor == 0x004c, !magicMice.contains(product) { continue }
            let matching = "{\"VendorID\":\(vendor),\"ProductID\":\(product),\"PrimaryUsagePage\":1,\"PrimaryUsage\":2}"
            if !result.contains(matching) { result.append(matching) }
        }
        return result
    }

    /// nil: the read failed or selected nothing; `.some(nil)`: the value is "(null)".
    private func value(_ key: String, _ matching: String) -> Int?? {
        guard let text = hid.read(key, matching: matching, timeout: Self.timeout) else { return nil }
        let values = Self.values(text, key: key)
        guard !values.isEmpty else { return nil }
        return .some(values.compactMap { $0 }.first)
    }

    /// The rows `<RegistryID> <key> <value>` of hidutil's table.
    static func values(_ text: String, key: String) -> [Int?] {
        text.split(separator: "\n").compactMap { line -> Int?? in
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count == 3, columns[1] == key, columns[0].allSatisfy(\.isHexDigit) else { return nil }
            return .some(Int(columns[2]))
        }
    }

    private static func json(_ acceleration: Int, _ linear: Int) -> String {
        "{\"\(accelerationKey)\":\(acceleration),\"\(linearKey)\":\(linear)}"
    }
}

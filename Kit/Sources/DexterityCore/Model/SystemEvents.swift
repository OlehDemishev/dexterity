import Foundation

/// What can happen on the Mac and start a rule (ADR-0071). The trigger's `app` value holds what the kind needs beside itself:
/// the app's bundle id, the time, the device's or the network's name.
public enum SystemEventKind: String, Codable, Hashable, Sendable, CaseIterable {
    case appOpened, appQuit, powerConnected, powerDisconnected, wake
    case time
    case usbConnected, usbDisconnected, bluetoothConnected, bluetoothDisconnected
    case wifiJoined, wifiLeft
    case clipboardChanged

    public var needsApp: Bool { self == .appOpened || self == .appQuit }

    public var needsDetail: Bool {
        switch self {
        case .powerConnected, .powerDisconnected, .wake, .clipboardChanged: return false
        case .appOpened, .appQuit, .time, .usbConnected, .usbDisconnected, .bluetoothConnected, .bluetoothDisconnected,
             .wifiJoined, .wifiLeft: return true
        }
    }

    /// Whether the value can be used: a time is "HH:MM", anything else must just be there.
    public func accepts(_ detail: String?) -> Bool {
        guard needsDetail else { return true }
        guard let detail, !detail.isEmpty else { return false }
        return self != .time || ScheduledTime(detail) != nil
    }

    /// `app`: shown as written; a name the Mac has for a bundle id is the editor's business.
    public func title(app: String?) -> String {
        let name = app.flatMap { $0.isEmpty ? nil : $0 } ?? "…"
        switch self {
        case .appOpened: return Loc.format("%@ opens", name, comment: "Trigger: an app is started. %@ is the app's identifier. A short phrase: it also stands first in the rule sentence.")
        case .appQuit: return Loc.format("%@ quits", name, comment: "Trigger: an app is quit. %@ is the app's identifier. A short phrase. Use macOS's own word for Quit.")
        case .powerConnected: return Loc.string("Power adapter connected", comment: "Trigger: the Mac starts charging from its power adapter. A noun phrase.")
        case .powerDisconnected: return Loc.string("Power adapter disconnected", comment: "Trigger: the Mac goes over to its battery. A noun phrase.")
        case .wake: return Loc.string("The Mac wakes", comment: "Trigger: the Mac wakes from sleep. A short phrase.")
        case .time: return Loc.format("Every day at %@", name, comment: "Trigger: a time of day. %@ is the time as 24-hour hours and minutes.")
        case .usbConnected: return Loc.format("USB device “%@” connected", name, comment: "Trigger: a device is plugged in. %@ is its name. Use the quotation marks of your language.")
        case .usbDisconnected: return Loc.format("USB device “%@” disconnected", name, comment: "Trigger: a device is unplugged. %@ is its name. Use the quotation marks of your language.")
        case .bluetoothConnected: return Loc.format("Bluetooth device “%@” connected", name, comment: "Trigger: a Bluetooth device connects. %@ is its name. Use the quotation marks of your language.")
        case .bluetoothDisconnected: return Loc.format("Bluetooth device “%@” disconnected", name, comment: "Trigger: a Bluetooth device disconnects. %@ is its name. Use the quotation marks of your language.")
        case .wifiJoined: return Loc.format("Wi-Fi “%@” joined", name, comment: "Trigger: the Mac connects to a Wi-Fi network. %@ is its name. Use the quotation marks of your language.")
        case .wifiLeft: return Loc.format("Wi-Fi “%@” left", name, comment: "Trigger: the Mac leaves a Wi-Fi network. %@ is its name. Use the quotation marks of your language.")
        case .clipboardChanged: return Loc.string("The clipboard changes", comment: "Trigger: something is copied. A short phrase. Use macOS's word for the clipboard.")
        }
    }
}

/// A time of day, written "HH:MM" in 24 hours.
public struct ScheduledTime: Equatable, Sendable {
    public var hour: Int
    public var minute: Int

    public init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy { ("0"..."9").contains($0) } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), hour < 24, minute < 60 else { return nil }
        self.hour = hour
        self.minute = minute
    }

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    public var text: String { String(format: "%02d:%02d", hour, minute) }

    /// The next time it is this time of day, after `date`. A time the clock skips in spring is taken an hour late.
    public func next(after date: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)
    }
}

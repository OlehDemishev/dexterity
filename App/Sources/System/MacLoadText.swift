import Foundation
import DexterityCore

// What "Mac load" (#172) says, in the menu, the menu bar and the notifications: pure functions of the readings. A value that is
// not there is a dash, never 0.

/// Numbers in the app's language.
enum MacLoadText {
    static let dash = "—"

    static func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(Loc.locale))
    }

    /// Memory counts 1024 to the kilobyte, disks and networks 1000, as macOS does. In use: always one decimal, so the text keeps
    /// its width from reading to reading.
    static func memory(_ bytes: UInt64) -> String { gigabytes(bytes, decimals: 1...1) }

    /// The Mac's whole memory: "16 GB", not "16.0 GB".
    static func wholeMemory(_ bytes: UInt64) -> String { gigabytes(bytes, decimals: 0...1) }

    private static func gigabytes(_ bytes: UInt64, decimals: ClosedRange<Int>) -> String {
        Measurement(value: Double(bytes) / Double(1 << 30), unit: UnitInformationStorage.gigabytes)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(decimals)))
                .locale(Loc.locale))
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file).locale(Loc.locale))
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        let amount = bytes(Int64(bytesPerSecond.rounded()))
        return String(localized: "\(amount)/s", comment: "Menu, Mac: a network speed, per second. The value is an amount of data such as “1.2 MB”.")
    }

    static func time(minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow).locale(Loc.locale))
    }

    /// The numbers beside the menu bar icon, as short as they can be; nil: none are asked for or nothing was read.
    static func menuBar(_ state: MacLoadState) -> String? {
        guard state.enabled, state.settings.showsInMenuBar, let snapshot = state.snapshot else { return nil }
        var parts: [String] = []
        if state.settings.menuBarProcessor {
            // One digit takes the room of two (U+2007 is as wide as a digit), or the icon would move between 9 % and 10 %.
            parts.append(snapshot.processor.map { ($0.rounded() < 10 ? "\u{2007}" : "") + percent($0) } ?? dash)
        }
        if state.settings.menuBarMemory { parts.append(snapshot.memoryUsed.map(memory) ?? dash) }
        return parts.joined(separator: " · ")
    }

    static func notification(_ alert: MacAlert) -> (title: String, body: String) {
        switch alert {
        case .processor:
            let limit = percent(MacAlerts.processorHigh)
            return (String(localized: "The processor is busy", comment: "Title of a notification."),
                    String(localized: "It has been over \(limit) for 5 minutes. The section “Mac” in Dexterity’s menu shows the busiest apps.", comment: "Notification: the processor load has been high for 5 minutes. The value is a percentage. “Mac” is the name of a section of Dexterity's menu; use the quotation marks of your language."))
        case .memory:
            return (String(localized: "The Mac is short of memory", comment: "Title of a notification."),
                    String(localized: "macOS reports critical memory pressure. Quit apps you do not need.", comment: "Notification. “Memory pressure” as Activity Monitor says it."))
        case .swap(let used):
            let amount = memory(used)
            return (String(localized: "Swap has grown large", comment: "Title of a notification. “Swap” is the disk space macOS uses as extra memory, as Activity Monitor says it."),
                    String(localized: "\(amount) of swap is in use, and it takes space on the disk. Quit large apps or restart the Mac.", comment: "Notification. The value is an amount such as “9 GB”."))
        case .disk(let free):
            let amount = bytes(free)
            return (String(localized: "The disk is almost full", comment: "Title of a notification."),
                    String(localized: "\(amount) free.", comment: "Notification: how much space is left on the disk. The value is an amount such as “8 GB”."))
        case .battery(let level):
            let left = percent(Double(level))
            return (String(localized: "The battery is low", comment: "Title of a notification."),
                    String(localized: "\(left) left. Connect the power adapter.", comment: "Notification: how full the battery still is. The value is a percentage."))
        }
    }
}

/// One row of the menu's section "Mac".
struct MacRow: Identifiable, Equatable {
    enum Kind: Hashable { case processor, memory, graphics, disk, network, battery }

    var id: Kind
    var title: String
    var value: String
    /// What the value does not say: that it is high, the battery's state.
    var note: String?
    /// Percent, for the thin bar; nil: no bar.
    var share: Double?
    /// The bar is orange. Said by `note` too.
    var high = false
    /// What VoiceOver reads instead of `value`.
    var spokenValue: String?

    /// The whole row as one sentence.
    var spoken: String {
        let value = spokenValue ?? self.value
        guard let note else {
            return String(localized: "\(title): \(value)", comment: "VoiceOver, menu, Mac: one row, such as “Processor: 12 %”. Two values: the row's name and its value.")
        }
        return String(localized: "\(title): \(value), \(note)", comment: "VoiceOver, menu, Mac: one row with a remark, such as “Processor: 95 %, high”. Three values: the row's name, its value and the remark.")
    }

    static func rows(_ state: MacLoadState) -> [MacRow] {
        let snapshot = state.snapshot ?? MacSnapshot()
        let noValue = String(localized: "no value yet", comment: "VoiceOver, menu, Mac: instead of a dash, while a number is not known.")
        let high = String(localized: "high load", comment: "Menu, Mac: remark beside a load that is high (processor or graphics).")
        var rows: [MacRow] = []

        func share(_ id: Kind, _ title: String, _ load: Double?) -> MacRow {
            let isHigh = (load ?? 0) >= MacAlerts.processorHigh
            return MacRow(id: id, title: title, value: load.map(MacLoadText.percent) ?? MacLoadText.dash, note: isHigh ? high : nil,
                          share: load, high: isHigh, spokenValue: load == nil ? noValue : nil)
        }

        rows.append(share(.processor, String(localized: "Processor", comment: "Menu, Mac: the processor's load."), snapshot.processor))

        var memory = MacRow(id: .memory, title: String(localized: "Memory", comment: "Menu, Mac: the memory in use. As Activity Monitor says it."),
                            value: MacLoadText.dash, share: snapshot.memoryShare, spokenValue: noValue)
        if let used = snapshot.memoryUsed, let total = snapshot.memoryTotal {
            let usedText = MacLoadText.memory(used), totalText = MacLoadText.wholeMemory(total)
            memory.value = String(localized: "\(usedText) of \(totalText)", comment: "Menu, Mac: memory used of the Mac's memory, such as “9.4 GB of 16 GB”.")
            memory.spokenValue = nil
        }
        switch snapshot.pressure {
        case .warning:
            memory.note = String(localized: "memory pressure is high", comment: "Menu, Mac: macOS reports raised memory pressure. As Activity Monitor says “memory pressure”.")
            memory.high = true
        case .critical:
            memory.note = String(localized: "memory pressure is critical", comment: "Menu, Mac: macOS reports critical memory pressure.")
            memory.high = true
        case .normal, nil:
            break
        }
        rows.append(memory)

        if let graphics = snapshot.graphics {
            rows.append(share(.graphics, String(localized: "Graphics", comment: "Menu, Mac: the load of the graphics processor."), graphics))
        }

        var disk = MacRow(id: .disk, title: String(localized: "Disk", comment: "Menu, Mac: the startup disk."), value: MacLoadText.dash,
                          share: snapshot.diskUsedShare, spokenValue: noValue)
        if let free = snapshot.diskFree {
            let amount = MacLoadText.bytes(free)
            disk.value = String(localized: "\(amount) free", comment: "Menu, Mac: free space on the startup disk, such as “112 GB free”.")
            disk.spokenValue = nil
            if free < Int64(state.settings.diskLimitGB) * MacAlerts.gigabyte {
                disk.note = String(localized: "low on space", comment: "Menu, Mac: the disk has less free space than the limit set in the section System.")
                disk.high = true
            }
        }
        rows.append(disk)

        var network = MacRow(id: .network, title: String(localized: "Network", comment: "Menu, Mac: network traffic."), value: MacLoadText.dash,
                             spokenValue: noValue)
        if let received = snapshot.received, let sent = snapshot.sent {
            let down = MacLoadText.speed(received), up = MacLoadText.speed(sent)
            network.value = "↓ \(down)  ↑ \(up)"
            network.spokenValue = String(localized: "down \(down), up \(up)", comment: "VoiceOver, menu, Mac: network speeds, downloading and uploading.")
        }
        rows.append(network)

        if let battery = snapshot.battery {
            var row = MacRow(id: .battery, title: String(localized: "Battery", comment: "Menu, Mac: the battery."),
                             value: MacLoadText.percent(Double(battery.percent)), share: Double(battery.percent))
            let low = !battery.onAC && battery.percent < MacAlerts.batteryLow
            let left = battery.minutesLeft.map { MacLoadText.time(minutes: $0) }
            if battery.charging {
                row.note = String(localized: "charging", comment: "Menu, Mac, battery: it is being charged.")
            } else if battery.onAC {
                row.note = String(localized: "on power", comment: "Menu, Mac, battery: the Mac runs from its power adapter and the battery is not charging.")
            } else if let left {
                row.note = low
                    ? String(localized: "low, \(left) left", comment: "Menu, Mac, battery: nearly empty. The value is a time such as “25m”.")
                    : String(localized: "\(left) left", comment: "Menu, Mac, battery: how long it lasts. The value is a time such as “3h 20m”.")
            } else if low {
                row.note = String(localized: "low", comment: "Menu, Mac, battery: nearly empty.")
            }
            row.high = low
            rows.append(row)
        }
        return rows
    }
}

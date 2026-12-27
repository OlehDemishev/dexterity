import Foundation

// Mac load (#172, ADR-0062 point 5): what is read, how two readings make a number, and how often to read. Pure values, no clock
// and no system calls: the engine gives the readings and the time. A value macOS does not give is nil, never zero. Readings and
// process names are the user's (ADR-0015): they are never logged, stored or put in the status or a problem report.
//
// Adapted from AI Hub Bar (AIHubBar/Services/SystemMonitor.swift), MIT, Copyright (c) 2026 Oleh Demishev.

public enum MemoryPressure: Int, Codable, Hashable, Sendable {
    case normal = 1, warning = 2, critical = 4
}

public struct MacBattery: Codable, Hashable, Sendable {
    public var percent: Int
    public var charging: Bool
    public var onAC: Bool
    /// Minutes to empty while on the battery; nil while macOS is still estimating.
    public var minutesLeft: Int?

    public init(percent: Int, charging: Bool, onAC: Bool, minutesLeft: Int? = nil) {
        self.percent = percent
        self.charging = charging
        self.onAC = onAC
        self.minutesLeft = minutesLeft
    }
}

/// One process of "Busiest apps". The name is made visible (`VisibleText`) when it is read.
public struct MacProcess: Codable, Hashable, Sendable {
    public var name: String
    /// Percent of one core, as `ps` says it: it can be over 100.
    public var cpu: Double

    public init(name: String, cpu: Double) {
        self.name = name
        self.cpu = cpu
    }
}

/// What the menu and the notifications see of one reading. Shares are percent, rates bytes per second.
public struct MacSnapshot: Codable, Hashable, Sendable {
    public var processor: Double?
    public var memoryUsed: UInt64?
    public var memoryTotal: UInt64?
    public var pressure: MemoryPressure?
    public var swapUsed: UInt64?
    public var graphics: Double?
    public var diskFree: Int64?
    public var diskTotal: Int64?
    public var received: Double?
    public var sent: Double?
    public var battery: MacBattery?

    public init(processor: Double? = nil, memoryUsed: UInt64? = nil, memoryTotal: UInt64? = nil, pressure: MemoryPressure? = nil,
                swapUsed: UInt64? = nil, graphics: Double? = nil, diskFree: Int64? = nil, diskTotal: Int64? = nil,
                received: Double? = nil, sent: Double? = nil, battery: MacBattery? = nil) {
        self.processor = processor
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.pressure = pressure
        self.swapUsed = swapUsed
        self.graphics = graphics
        self.diskFree = diskFree
        self.diskTotal = diskTotal
        self.received = received
        self.sent = sent
        self.battery = battery
    }

    public var memoryShare: Double? {
        guard let used = memoryUsed, let total = memoryTotal, total > 0 else { return nil }
        return min(100, Double(used) / Double(total) * 100)
    }

    public var diskUsedShare: Double? {
        guard let free = diskFree, let total = diskTotal, total > 0 else { return nil }
        return min(100, max(0, Double(total - free) / Double(total) * 100))
    }
}

/// The processor's tick counters of one processor. They are unsigned 32-bit and wrap.
public struct ProcessorTicks: Hashable, Sendable {
    public var user, system, idle, nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// The byte counters of one network interface. 32-bit: they wrap.
public struct InterfaceBytes: Hashable, Sendable {
    public var received, sent: UInt32

    public init(received: UInt32, sent: UInt32) {
        self.received = received
        self.sent = sent
    }
}

/// Which interfaces count. Only the real ones, named `en…` and of the Ethernet type: built-in Wi-Fi and Ethernet, USB and
/// Thunderbolt adapters, a tethered iPhone. A VPN (utun, ipsec, ppp) carries the same bytes a second time over one of these, so
/// does a bridge (bridge…, also the virtual machines' vmenet…); loopback never leaves the Mac; awdl, llw, ap and anpi are Apple's
/// own side channels.
public enum MacNetwork {
    /// `IFT_ETHER`, which is also what Wi-Fi says it is.
    public static let ethernetType: UInt8 = 6

    public static func counts(name: String, type: UInt8) -> Bool {
        guard type == ethernetType, name.hasPrefix("en") else { return false }
        let number = name.dropFirst(2)
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }
}

/// Everything read from the Mac at one moment. A part that could not be read is nil.
public struct MacRawReading: Sendable {
    public var processors: [ProcessorTicks]?
    /// The interfaces that count (`MacNetwork`) and are up, by name.
    public var interfaces: [String: InterfaceBytes]?
    public var memoryUsed: UInt64?
    public var memoryTotal: UInt64?
    public var pressure: MemoryPressure?
    public var swapUsed: UInt64?
    public var graphics: Double?
    public var diskFree: Int64?
    public var diskTotal: Int64?
    public var battery: MacBattery?

    public init(processors: [ProcessorTicks]? = nil, interfaces: [String: InterfaceBytes]? = nil, memoryUsed: UInt64? = nil,
                memoryTotal: UInt64? = nil, pressure: MemoryPressure? = nil, swapUsed: UInt64? = nil, graphics: Double? = nil,
                diskFree: Int64? = nil, diskTotal: Int64? = nil, battery: MacBattery? = nil) {
        self.processors = processors
        self.interfaces = interfaces
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.pressure = pressure
        self.swapUsed = swapUsed
        self.graphics = graphics
        self.diskFree = diskFree
        self.diskTotal = diskTotal
        self.battery = battery
    }
}

/// Makes the processor and network numbers out of two readings. `time` is seconds of any clock that goes on while the Mac
/// sleeps.
public struct MacSampler: Sendable {
    /// Readings closer together than this say nothing about the load between them.
    public static let shortestSpan: TimeInterval = 0.5
    /// A processor share over more than this is stale (the slow rhythm is 30 s).
    public static let longestProcessorSpan: TimeInterval = 90
    /// The network rate is only shown on screen, where readings come every 2 s; over a long span a 32-bit counter can wrap twice.
    public static let longestNetworkSpan: TimeInterval = 10
    /// More ticks than this in one span is a counter that went back, not work (100 a second).
    private static let impossibleTicks: UInt32 = 1_000_000
    /// More bytes than this in one span is a counter that was reset, not traffic.
    private static let impossibleBytes: UInt32 = 1 << 31

    private var last: (reading: MacRawReading, time: TimeInterval, processor: Double?, rates: (Double, Double)?)?

    public init() {}

    /// Whether there is an earlier reading to compare with.
    public var hasBaseline: Bool { last != nil }

    /// Forgets the earlier reading: after a sleep, or when nothing is read any more.
    public mutating func reset() { last = nil }

    public mutating func take(_ reading: MacRawReading, at time: TimeInterval) -> MacSnapshot {
        var processor: Double?
        var rates: (Double, Double)?
        var keep = true
        if let last {
            let span = time - last.time
            if span >= 0, span < Self.shortestSpan {
                // Too soon: the numbers of the span before stay, and so does its start.
                processor = last.processor
                rates = last.rates
                keep = false
            } else {
                if span > 0, span <= Self.longestProcessorSpan {
                    processor = Self.processor(last.reading.processors, reading.processors)
                }
                if span > 0, span <= Self.longestNetworkSpan {
                    rates = Self.rates(last.reading.interfaces, reading.interfaces, seconds: span)
                }
            }
        }
        if keep { last = (reading, time, processor, rates) }
        return MacSnapshot(processor: processor, memoryUsed: reading.memoryUsed, memoryTotal: reading.memoryTotal,
                           pressure: reading.pressure, swapUsed: reading.swapUsed, graphics: reading.graphics,
                           diskFree: reading.diskFree, diskTotal: reading.diskTotal, received: rates?.0, sent: rates?.1,
                           battery: reading.battery)
    }

    /// The busy share of all processors together, each counter compared on its own with wrapping.
    static func processor(_ old: [ProcessorTicks]?, _ new: [ProcessorTicks]?) -> Double? {
        guard let old, let new, old.count == new.count, !new.isEmpty else { return nil }
        var busy: UInt64 = 0, total: UInt64 = 0
        for (before, after) in zip(old, new) {
            let user = after.user &- before.user, system = after.system &- before.system
            let idle = after.idle &- before.idle, nice = after.nice &- before.nice
            guard max(user, system, idle, nice) <= impossibleTicks else { continue }
            let work = UInt64(user) + UInt64(system) + UInt64(nice)
            busy += work
            total += work + UInt64(idle)
        }
        return total == 0 ? nil : Double(busy) / Double(total) * 100
    }

    /// Only interfaces that were there both times: one that came has no start, one that went takes its bytes with it.
    static func rates(_ old: [String: InterfaceBytes]?, _ new: [String: InterfaceBytes]?, seconds: TimeInterval) -> (Double, Double)? {
        guard let old, let new else { return nil }
        var received: UInt64 = 0, sent: UInt64 = 0
        for (name, after) in new {
            guard let before = old[name] else { continue }
            let down = after.received &- before.received, up = after.sent &- before.sent
            if down < impossibleBytes { received += UInt64(down) }
            if up < impossibleBytes { sent += UInt64(up) }
        }
        return (Double(received) / seconds, Double(sent) / seconds)
    }
}

/// How often to read, as one rule: often while the section is on screen, seldom while numbers in the menu bar or notifications
/// ask for it, else never. Never while the Mac or its display sleeps.
public enum MacLoadRhythm {
    public static let onScreen: TimeInterval = 2
    public static let background: TimeInterval = 30
    /// The processes are read at most this often, and only on screen.
    public static let processes: TimeInterval = 5

    public static func interval(running: Bool, onScreen: Bool, settings: MacLoadSettings, asleep: Bool) -> TimeInterval? {
        guard running, !asleep else { return nil }
        if onScreen { return Self.onScreen }
        return settings.showsInMenuBar || settings.notifies ? background : nil
    }
}

/// The lines of `ps -Axo pid=,pcpu=,comm= -r`, busiest first.
public enum MacProcessList {
    public static let count = 5
    static let longestName = 80

    /// `skipping`: the `ps` that was asked, which would otherwise list itself.
    public static func parse(_ output: String, skipping: Int32? = nil) -> [MacProcess] {
        var result: [MacProcess] = []
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), pid != skipping,
                  let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")), cpu >= 0, cpu.isFinite else { continue }
            // `comm` is the program's path: its last part is the name.
            let path = parts[2].trimmingCharacters(in: .whitespaces)
            let last = path.split(separator: "/").last.map(String.init) ?? path
            let name = VisibleText.make(String(last.prefix(longestName))).text
            guard !name.isEmpty else { continue }
            result.append(MacProcess(name: name, cpu: cpu))
            if result.count == count { break }
        }
        return result
    }
}

/// The module as the app reads it (`getMacLoad`), and as the engine sends each reading to it. Never stored.
public struct MacLoadState: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var settings: MacLoadSettings
    /// The newest reading; nil while nothing is read.
    public var snapshot: MacSnapshot?
    /// Only while the section is on screen.
    public var processes: [MacProcess]

    public init(enabled: Bool = false, settings: MacLoadSettings = MacLoadSettings(), snapshot: MacSnapshot? = nil,
                processes: [MacProcess] = []) {
        self.enabled = enabled
        self.settings = settings
        self.snapshot = snapshot
        self.processes = processes
    }
}

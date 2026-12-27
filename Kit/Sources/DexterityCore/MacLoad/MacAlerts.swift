import Foundation

// When to notify about the Mac's load (#172, ADR-0062 point 5): each event once, again only after it cleared.
// Adapted from AI Hub Bar (AIHubBar/Services/SystemMonitor.swift), MIT, Copyright (c) 2026 Oleh Demishev.

public enum MacAlert: Hashable, Sendable {
    case processor
    case memory
    case swap(used: UInt64)
    case disk(free: Int64)
    case battery(percent: Int)

    public var kind: MacAlertKind {
        switch self {
        case .processor: return .processor
        case .memory: return .memory
        case .swap: return .swap
        case .disk: return .disk
        case .battery: return .battery
        }
    }
}

public struct MacAlerts: Sendable {
    public static let processorHigh = 90.0, processorClear = 70.0
    public static let processorSustained: TimeInterval = 5 * 60
    public static let batteryLow = 15, batteryClear = 20
    /// Swap in use worth a word: half of the Mac's memory, and not less than this.
    public static let smallestSwapLimit: UInt64 = 4 << 30
    public static let swapMargin: UInt64 = 1 << 30
    /// Bytes of a GB as macOS counts disk space.
    public static let gigabyte: Int64 = 1_000_000_000
    public static let diskMargin: Int64 = 2 * gigabyte

    public static func swapLimit(memoryTotal: UInt64) -> UInt64 { max(memoryTotal / 2, smallestSwapLimit) }

    /// Since when the processor has been high without a break.
    private var highSince: TimeInterval?
    private var lastReading: TimeInterval?
    private var told: Set<MacAlertKind> = []

    public init() {}

    /// The readings stopped (a sleep): the five minutes start over. What was told stays told.
    public mutating func interrupted() {
        highSince = nil
        lastReading = nil
    }

    /// `interval`: the rhythm the readings come in. A much longer gap means they stopped in between.
    public mutating func take(_ snapshot: MacSnapshot, at time: TimeInterval, interval: TimeInterval,
                              settings: MacLoadSettings) -> [MacAlert] {
        if let last = lastReading, time - last > interval * 2 + 5 || time < last { highSince = nil }
        lastReading = time
        let kinds = settings.kinds
        told.formIntersection(kinds)
        var result: [MacAlert] = []
        func once(_ alert: MacAlert, when active: Bool, clearedWhen cleared: Bool) {
            guard kinds.contains(alert.kind) else { return }
            if active, !told.contains(alert.kind) {
                told.insert(alert.kind)
                result.append(alert)
            } else if cleared {
                told.remove(alert.kind)
            }
        }
        var cleared = false
        if let load = snapshot.processor {
            if load >= Self.processorHigh {
                if highSince == nil { highSince = time }
            } else {
                // Told only if it never went under: 95 % once and 75 % since then is not "over 90 % for 5 minutes".
                highSince = nil
                cleared = load < Self.processorClear
            }
        } else {
            highSince = nil
        }
        once(.processor, when: highSince.map { time - $0 >= Self.processorSustained } ?? false, clearedWhen: cleared)
        if let pressure = snapshot.pressure {
            once(.memory, when: pressure == .critical, clearedWhen: pressure == .normal)
        }
        if let used = snapshot.swapUsed, let total = snapshot.memoryTotal {
            let limit = Self.swapLimit(memoryTotal: total)
            once(.swap(used: used), when: used >= limit, clearedWhen: used < limit - Self.swapMargin)
        }
        if let free = snapshot.diskFree {
            let limit = Int64(settings.diskLimitGB) * Self.gigabyte
            once(.disk(free: free), when: free < limit, clearedWhen: free >= limit + Self.diskMargin)
        }
        if let battery = snapshot.battery {
            once(.battery(percent: battery.percent), when: !battery.onAC && battery.percent < Self.batteryLow,
                 clearedWhen: battery.onAC || battery.percent >= Self.batteryClear)
        }
        return result
    }
}

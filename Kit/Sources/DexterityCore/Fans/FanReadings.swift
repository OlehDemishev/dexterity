// Adapted from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Packages/MacFanOverrideKit/Sources/CoolingCore/FanReadings.swift and ThermalReadings.swift),
// MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md.

import Foundation

public struct FanSample: Codable, Hashable, Sendable {
    public let actual: Int?
    public let minimum: Int?
    public let maximum: Int?

    public init(actual: Int?, minimum: Int?, maximum: Int?) {
        self.actual = actual
        if let minimum, let maximum, minimum > maximum {
            self.minimum = nil
            self.maximum = nil
        } else {
            self.minimum = minimum
            self.maximum = maximum
        }
    }
}

public enum FanReadings: Codable, Hashable, Sendable {
    /// Empty: a Mac without a fan.
    case values([FanSample])
    case unavailable
}

public enum SensorGroup: CaseIterable, Sendable {
    case cpu, gpu, battery, power, wireless, trackpad, drive, other
}

public struct SensorReading: Codable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let celsius: Double?

    public init(id: String, label: String, celsius: Double?) {
        self.id = id
        self.label = label
        self.celsius = celsius
    }

    public var group: SensorGroup {
        switch id {
        case "ssd.internal": return .drive
        case "TB0T", "TB1T", "TB2T", "battery.gas-gauge": return .battery
        case "TPMP", "pmu.average": return .power
        case "TW0P": return .wireless
        case "Ts0P", "Ts1P": return .trackpad
        case "Tp0V", "cpu.average": return .cpu
        case "gpu.average": return .gpu
        default:
            if label.hasPrefix("CPU ") { return .cpu }
            if label.hasPrefix("GPU ") { return .gpu }
            return .other
        }
    }

    public var displayName: String {
        switch id {
        // On a Mac without a sensor map the average covers every zone, not named cores.
        case "cpu.average":
            return label == "CPU Average" ? Loc.string("CPU average", comment: "Temperature sensor: the mean of all processor zones.")
                : Loc.string("CPU core average", comment: "Temperature sensor: the mean of the processor cores.")
        case "gpu.average":
            return label == "GPU Average" ? Loc.string("GPU average", comment: "Temperature sensor: the mean of all graphics zones.")
                : Loc.string("GPU cluster average", comment: "Temperature sensor: the mean of the graphics clusters.")
        case "Tp0V": return Loc.string("CPU zone Tp0V", comment: "Temperature sensor. Tp0V is its code name.")
        case "TB0T": return Loc.string("Battery", comment: "Temperature sensor: the battery.")
        case "TB1T": return Loc.string("Battery sensor 1", comment: "Temperature sensor.")
        case "TB2T": return Loc.string("Battery sensor 2", comment: "Temperature sensor.")
        case "battery.gas-gauge": return Loc.string("Battery gas gauge", comment: "Temperature sensor: the chip that measures the battery's charge.")
        case "pmu.average": return Loc.string("Power manager average", comment: "Temperature sensor: the mean of the zones of the power management chip.")
        case "TPMP": return Loc.string("Power supply", comment: "Temperature sensor near the power supply.")
        case "TW0P": return Loc.string("Wi-Fi module", comment: "Temperature sensor near the Wi-Fi chip.")
        case "Ts0P": return Loc.string("Trackpad", comment: "Temperature sensor near the trackpad.")
        case "Ts1P": return Loc.string("Trackpad actuator", comment: "Temperature sensor near the part that makes the trackpad click.")
        case "ssd.internal": return Loc.string("Internal drive", comment: "Temperature sensor: the built-in SSD.")
        default:
            guard let number = label.split(separator: " ").last.flatMap({ Int($0) }) else { return label }
            if label.hasPrefix("CPU Efficiency Core ") {
                return Loc.format("CPU efficiency core %lld", number, comment: "Temperature sensor. %lld is the core's number.")
            }
            if label.hasPrefix("CPU Performance Core ") {
                return Loc.format("CPU performance core %lld", number, comment: "Temperature sensor. %lld is the core's number.")
            }
            if label.hasPrefix("GPU Cluster ") {
                return Loc.format("GPU cluster %lld", number, comment: "Temperature sensor. %lld is the cluster's number.")
            }
            return label
        }
    }
}

/// One reading of the Mac's fans and temperatures. Shown and forgotten, never stored or logged (ADR-0065).
public struct FanHardwareReading: Codable, Hashable, Sendable {
    public var fans: FanReadings
    /// Empty: this Mac has no sensor Dexterity knows.
    public var sensors: [SensorReading]

    public init(fans: FanReadings, sensors: [SensorReading]) {
        self.fans = fans
        self.sensors = sensors
    }
}

/// What `getFans` answers.
public struct FansState: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// nil: nothing is read now (off, nothing shown, asleep, or the first reading is still to come).
    public var reading: FanHardwareReading?

    public var control: FanControlState
    public var presets: [FanPreset]

    public init(enabled: Bool = false, reading: FanHardwareReading? = nil, control: FanControlState = FanControlState(),
                presets: [FanPreset] = []) {
        self.presets = presets
        self.enabled = enabled
        self.reading = reading
        self.control = control
    }
}

import CSMC
import DexterityCore
import Foundation

/// What the module "Fans" reads from the Mac. Reading only, no rights needed.
public protocol FanReading: AnyObject {
    /// Called on the module's own queue.
    func read() -> FanHardwareReading
}

/// Reads nothing: the default, so no test asks this Mac.
public final class NoFanReading: FanReading {
    public init() {}
    public func read() -> FanHardwareReading { FanHardwareReading(fans: .unavailable, sensors: []) }
}

// Adapted from MacFanOverride (commit 47c92f1, Sources/MacFanOverride/Adapters/HardwareReaders.swift),
// MIT License, Copyright (c) 2026 Huntly Digital. See THIRD-PARTY-NOTICES.md.
public final class LiveFanReading: FanReading {
    public init() {}

    public func read() -> FanHardwareReading {
        FanHardwareReading(fans: fans(), sensors: thermals() + drive())
    }

    private func fans() -> FanReadings {
        var raw = [FMFanInfo](repeating: FMFanInfo(actual: -1, minimum: -1, maximum: -1), count: Int(FMMaxFans))
        let count = Int(fm_read_fan_info(&raw))
        guard (0...raw.count).contains(count) else { return .unavailable }
        func rpm(_ value: Int32) -> Int? { value >= 0 ? Int(value) : nil }
        return .values(raw.prefix(count).map {
            FanSample(actual: rpm($0.actual), minimum: rpm($0.minimum), maximum: rpm($0.maximum))
        })
    }

    private func thermals() -> [SensorReading] {
        let count = Int(FMThermalCount())
        guard count > 0 else { return [] }
        var values = [Double](repeating: .nan, count: count)
        FMReadThermals(&values, Int32(count), nil)
        return values.enumerated().map { index, value in
            SensorReading(id: String(cString: FMThermalID(Int32(index))), label: String(cString: FMThermalLabel(Int32(index))),
                          celsius: value.isFinite ? value : nil)
        }
    }

    private func drive() -> [SensorReading] {
        var model = [CChar](repeating: 0, count: 128)
        var temperature = Double.nan
        guard FMReadInternalDriveTemperature(&model, Int32(model.count), &temperature) else { return [] }
        return [SensorReading(id: "ssd.internal", label: "Internal Drive", celsius: temperature.isFinite ? temperature : nil)]
    }
}

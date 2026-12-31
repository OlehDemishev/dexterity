// The curve of Silent and the formula of Adaptive are adapted from MacFanOverride (commit 47c92f1,
// Packages/MacFanOverrideKit/Sources/CoolingCore/Presets.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Not taken: trends, power readings, scenarios, the battery.

import FanContract

/// The speeds a profile asks for.
public enum FanCurves {
    /// nil: nothing can be asked, for lack of a temperature or of limits. `previous`: what was asked last, so that a curve rises
    /// and falls gently; empty at the start.
    public static func targets(_ profile: FanProfile, preset: FanPreset? = nil, fans: [CoolingFan], celsius: Double?,
                               previous: [Int] = []) -> [Int]? {
        guard !fans.isEmpty, fans.allSatisfy({ $0.minimum > 0 && $0.maximum > $0.minimum }) else { return nil }
        switch profile {
        case .system: return nil
        case .turbo: return fans.map(\.maximum)
        case .silent, .adaptive, .preset:
            if case .preset = profile, preset == nil { return nil }
            guard let celsius, celsius.isFinite, celsius > 0, celsius <= 125 else { return nil }
            return fans.enumerated().map { index, fan in
                let wanted = preset.map { fan.minimum + Int((Double(fan.maximum - fan.minimum) * $0.percent(at: celsius) / 100).rounded()) }
                    ?? rpm(profile, fan: fan, celsius: celsius)
                guard previous.indices.contains(index) else { return wanted }
                let old = previous[index]
                // Silent climbs slowly; both come down slowly.
                var next = min(wanted, profile == .silent ? old + 150 : old + 400)
                next = max(next, old - 100)
                return abs(next - old) < 50 ? old : min(fan.maximum, max(fan.minimum, next))
            }
        }
    }

    private static func rpm(_ profile: FanProfile, fan: CoolingFan, celsius: Double) -> Int {
        let low = fan.minimum, high = fan.maximum, span = Double(high - low)
        if profile == .adaptive {
            // Holds 65 °C; from 80 °C on, everything.
            if celsius >= 80 { return high }
            let raw = Double(low) + (celsius - 62) * span / 18
            return min(high, max(low, Int(raw.rounded())))
        }
        let cap = min(high, max(low + 1, 2200))
        let points: [(Double, Int)] = [(68, low), (80, min(cap, low + Int(span * 0.1))), (90, cap)]
        if celsius <= points[0].0 { return low }
        for (a, b) in zip(points, points.dropFirst()) where celsius <= b.0 {
            return a.1 + Int((Double(b.1 - a.1) * (celsius - a.0) / (b.0 - a.0)).rounded())
        }
        return cap
    }
}

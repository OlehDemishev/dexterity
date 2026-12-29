import Foundation

/// Any number of clamped steps of a level, composed into one (#65, ADR-0036).
///
/// A slide applies `x → min(1, max(0, x + d))` for every frame's change `d`. Such steps compose into one
/// step of the same form, `x → min(high, max(low, x + shift))`, so the input thread can add frames to a
/// pending step and the levels queue applies the newest composition once: no backlog, and the result is
/// exactly that of applying every frame in turn. That keeps the clamp honest: a finger that goes past the
/// top and turns round lowers the level at once, instead of first unwinding what it went past.
public struct LevelStep: Hashable, Sendable {
    public private(set) var shift: Double = 0
    public private(set) var low: Double = -.infinity
    public private(set) var high: Double = .infinity

    public init() {}

    /// Nothing to apply.
    public var isIdentity: Bool { shift == 0 && low == -.infinity && high == .infinity }

    /// Then this frame's change, clamped to 0…1.
    public mutating func add(_ delta: Double) {
        guard delta.isFinite, delta != 0 else { return }
        shift += delta
        low = Self.clamp(low + delta)
        high = Self.clamp(high + delta)
    }

    /// The level after every step added so far, from `level`.
    public func apply(to level: Double) -> Double {
        min(high, max(low, level + shift))
    }

    static func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}

/// Why a level cannot be changed on this Mac (ADR-0036, 0038). macOS offers no control for it and no app
/// answers its keys: an external display's brightness, sound over DisplayPort or HDMI. DDC is not used here.
public enum LevelUnavailable: String, Codable, Hashable, Sendable {
    /// No display whose brightness DisplayServices can change, and no app that answers the brightness keys.
    case noAdjustableDisplay
    /// No default sound output.
    case noOutput
    /// The output has no volume macOS can change (e.g. a display's speakers over DisplayPort).
    case noVolumeControl
    /// The brightness keys would work, but pressing keys needs the Accessibility permission (ADR-0038).
    case needsAccessibilityForKeys

    /// One short sentence for the indicator and Settings.
    public var message: String {
        switch self {
        case .noAdjustableDisplay: return Loc.string("This Mac has no display whose brightness macOS can change.", comment: "Shown by the edge slider and in the section Trackpad when brightness cannot be changed, e.g. a Mac mini with an external display.")
        case .noOutput: return Loc.string("There is no sound output.", comment: "Shown by the edge slider and in the section Trackpad when there is no sound output device at all.")
        case .noVolumeControl: return Loc.string("macOS cannot change the volume of this sound output.", comment: "Shown by the edge slider and in the section Trackpad when the current sound output has no volume control, e.g. a display's speakers over DisplayPort.")
        case .needsAccessibilityForKeys: return Loc.format("Dexterity needs the “%@” permission to press the brightness keys.", AccessibilityPane.current.name, comment: "Shown by the edge slider and in the section Trackpad when another app (such as BetterDisplay) changes the display's brightness through the brightness keys, and Dexterity may not press keys yet. %@ is the name of the pane in System Settings → Privacy & Security.")
        }
    }
}

/// A level as read from the system.
public enum LevelReading: Hashable, Sendable {
    /// `value` 0…1. `target` names what it belongs to (the display or the output device), so a change
    /// of output during a slide is noticed. `muted`: volume only.
    case available(value: Double, muted: Bool, target: UInt32)
    /// Brightness only (ADR-0038): macOS has none for the display, but `app` answers the brightness keys, so
    /// a slide presses them. The level itself cannot be read: there is no value, and no indicator of ours.
    case pressesKeys(app: String, target: UInt32)
    case unavailable(LevelUnavailable)
}

/// Whether a level can be changed on this Mac, for Settings (`listSystemLevels`).
public struct SystemLevelInfo: Codable, Hashable, Sendable {
    public var level: SystemLevel
    /// nil: it can be changed.
    public var unavailable: LevelUnavailable?
    /// The app whose brightness keys a slide presses (ADR-0038); nil: macOS changes the level itself.
    public var pressesKeysFor: String?

    public init(level: SystemLevel, unavailable: LevelUnavailable?, pressesKeysFor: String? = nil) {
        self.level = level
        self.unavailable = unavailable
        self.pressesKeysFor = pressesKeysFor
    }

    public init(level: SystemLevel, reading: LevelReading) {
        switch reading {
        case .available: self.init(level: level, unavailable: nil)
        case .pressesKeys(let app, _): self.init(level: level, unavailable: nil, pressesKeysFor: app)
        case .unavailable(let reason): self.init(level: level, unavailable: reason)
        }
    }
}

/// What the indicator shows during a slide: the level, or why it cannot change.
public struct LevelIndicator: Hashable, Sendable {
    public var level: SystemLevel
    /// 0…1; nil when the level cannot be changed (`unavailable`).
    public var value: Double?
    public var muted: Bool
    public var unavailable: LevelUnavailable?

    public init(level: SystemLevel, value: Double?, muted: Bool = false, unavailable: LevelUnavailable? = nil) {
        self.level = level
        self.value = value
        self.muted = muted
        self.unavailable = unavailable
    }

    public init(level: SystemLevel, reading: LevelReading) {
        switch reading {
        case .available(let value, let muted, _):
            self.init(level: level, value: value, muted: muted)
        case .pressesKeys:
            // Another app shows its own indicator; there is no value to show (ADR-0038).
            self.init(level: level, value: nil)
        case .unavailable(let reason):
            self.init(level: level, value: nil, unavailable: reason)
        }
    }

    /// False when there is nothing to show: the slide presses another app's brightness keys, and that app
    /// shows the level (ADR-0038).
    public var isShown: Bool { value != nil || unavailable != nil }

    /// SF Symbol for the indicator.
    public var symbol: String {
        switch level {
        case .brightness:
            return "sun.max.fill"
        case .volume:
            guard let value, !muted else { return "speaker.slash.fill" }
            if value <= 0 { return "speaker.fill" }
            if value < 0.34 { return "speaker.wave.1.fill" }
            if value < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }

    /// Whole percent, as VoiceOver reads it and as the bar shows it.
    public var percent: Int? {
        value.map { Int(($0 * 100).rounded()) }
    }

    /// What VoiceOver reads after the level's name: "40 %", "Muted", or why it cannot change.
    public var accessibilityValue: String {
        if let unavailable { return unavailable.message }
        if muted { return Loc.string("Muted", comment: "VoiceOver value of the volume indicator when the sound is muted.") }
        return Loc.percent(percent ?? 0)
    }
}

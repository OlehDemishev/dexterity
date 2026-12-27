import Foundation

// Keep awake (#172, ADR-0062 point 4): the rules, the hold by hand and what is around, as pure values. No clock and no system
// calls here; the engine gives the time and the situation. A Mac that never sleeps because of a mistake is an empty battery in a
// bag: whenever something is unclear, nothing holds it.
//
// Adapted from AI Hub Bar (AIHubBar/Services/KeepAwake.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// How long a hold by hand lasts.
public enum KeepAwakeDuration: String, Codable, CaseIterable, Sendable {
    case quarterHour, hour, twoHours, untilOff

    /// nil: until switched off.
    public var seconds: TimeInterval? {
        switch self {
        case .quarterHour: return 15 * 60
        case .hour: return 60 * 60
        case .twoHours: return 2 * 60 * 60
        case .untilOff: return nil
        }
    }
}

/// What the action "Keep awake" of a rule asks for. It changes the hold by hand only, never the settings of the module.
public enum KeepAwakeRequest: String, Codable, CaseIterable, Sendable {
    case quarterHour, hour, twoHours, untilOff
    /// Ends the hold by hand. A rule of the module that applies (on power, …) keeps holding.
    case off
    /// Ends the hold by hand if there is one, else holds until switched off.
    case toggle

    /// How long it holds; nil for `off` and `toggle`.
    public var duration: KeepAwakeDuration? { KeepAwakeDuration(rawValue: rawValue) }

    private struct Key: CodingKey {
        var stringValue: String
        init(stringValue: String) { self.stringValue = stringValue }
        var intValue: Int? { nil }
        init?(intValue: Int) { nil }
    }

    /// Strict, unlike settings: `{"mode":"hour"}` and nothing else. Anything unknown inside makes the rule unreadable, so it is
    /// kept and never run as something else (ADR-0030).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let mode = Key(stringValue: "mode")
        guard c.allKeys.count == 1, let value = KeepAwakeRequest(rawValue: try c.decode(String.self, forKey: mode)) else {
            throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath,
                                                                    debugDescription: "Keep awake needs a known mode and nothing else"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(rawValue, forKey: Key(stringValue: "mode"))
    }

    /// In the picker of the action.
    public var choiceTitle: String {
        switch self {
        case .quarterHour: return Loc.string("For 15 minutes", comment: "Picker of the action Keep awake: hold the Mac awake for this long.")
        case .hour: return Loc.string("For 1 hour", comment: "Picker of the action Keep awake: hold the Mac awake for this long.")
        case .twoHours: return Loc.string("For 2 hours", comment: "Picker of the action Keep awake: hold the Mac awake for this long.")
        case .untilOff: return Loc.string("Until switched off", comment: "Picker of the action Keep awake: hold the Mac awake until the user switches it off.")
        case .off: return Loc.string("Switch off", comment: "Picker of the action Keep awake: end the hold, so the Mac sleeps as usual again.")
        case .toggle: return Loc.string("Switch on or off", comment: "Picker of the action Keep awake: end the hold if there is one, else start one.")
        }
    }

    /// The action's title in rules.
    public var actionTitle: String {
        switch self {
        case .quarterHour: return Loc.string("Keep awake for 15 minutes", comment: "Action title: the Mac does not go to sleep by itself for this long. “Keep awake” is the name of the feature.")
        case .hour: return Loc.string("Keep awake for 1 hour", comment: "Action title: the Mac does not go to sleep by itself for this long.")
        case .twoHours: return Loc.string("Keep awake for 2 hours", comment: "Action title: the Mac does not go to sleep by itself for this long.")
        case .untilOff: return Loc.string("Keep awake until switched off", comment: "Action title: the Mac does not go to sleep by itself until the user switches this off.")
        case .off: return Loc.string("Switch Keep Awake off", comment: "Action title: end the hold of the feature “Keep Awake”. Use the feature's name in your language.")
        case .toggle: return Loc.string("Switch Keep Awake on or off", comment: "Action title: start or end the hold of the feature “Keep Awake”. Use the feature's name in your language.")
        }
    }
}

/// A hold by hand: until a time, or until switched off. Stored in Dexterity's state, so it survives a restart.
public struct KeepAwakeHold: Codable, Hashable, Sendable {
    public var duration: KeepAwakeDuration
    /// Nil exactly for `untilOff`.
    public var until: Date?

    /// How much further ahead than its own length a time may lie before it is taken for the work of a changed clock.
    public static let clockSlack: TimeInterval = 5 * 60

    public init(duration: KeepAwakeDuration, until: Date?) {
        self.duration = duration
        self.until = until
    }

    public static func starting(_ duration: KeepAwakeDuration, at now: Date) -> KeepAwakeHold {
        KeepAwakeHold(duration: duration, until: duration.seconds.map { now.addingTimeInterval($0) })
    }

    /// The hold as it stands at `now`, or nil if it is over: its time passed, it has no time although it should, or the time lies
    /// further ahead than the hold was ever long (the clock was set back: rather let the Mac sleep). A little too far, within
    /// `clockSlack`, is cut to the length.
    public func standing(at now: Date) -> KeepAwakeHold? {
        guard let length = duration.seconds else { return KeepAwakeHold(duration: duration, until: nil) }
        guard let until, until > now, until.timeIntervalSince(now) <= length + Self.clockSlack else { return nil }
        return KeepAwakeHold(duration: duration, until: min(until, now.addingTimeInterval(length)))
    }
}

/// The settings of the module "Keep Awake": the rules that hold by themselves, and the display.
public struct KeepAwakeSettings: Codable, Hashable, Sendable {
    /// The module option that holds the settings as JSON.
    public static let optionKey = "keepAwake"

    public var whileOnPower: Bool
    public var whileExternalDisplay: Bool
    /// Bundle ids. The user's own: never in a log, the status, a summary or a report.
    public var whileApps: [String]
    public var keepDisplayOn: Bool

    public init(whileOnPower: Bool = false, whileExternalDisplay: Bool = false, whileApps: [String] = [], keepDisplayOn: Bool = false) {
        self.whileOnPower = whileOnPower
        self.whileExternalDisplay = whileExternalDisplay
        var seen = Set<String>()
        self.whileApps = whileApps.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        self.keepDisplayOn = keepDisplayOn
    }

    private enum Key: String, CodingKey { case whileOnPower, whileExternalDisplay, whileApps, keepDisplayOn }

    /// Lenient: a missing or unreadable value is off.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        /// One entry that is no text does not take the others with it.
        struct Lossy: Decodable {
            var value: String?
            init(from decoder: Decoder) throws { value = try? String(from: decoder) }
        }
        self.init(whileOnPower: (try? c.decodeIfPresent(Bool.self, forKey: .whileOnPower)) ?? false,
                  whileExternalDisplay: (try? c.decodeIfPresent(Bool.self, forKey: .whileExternalDisplay)) ?? false,
                  whileApps: ((try? c.decodeIfPresent([Lossy].self, forKey: .whileApps)) ?? []).compactMap(\.value),
                  keepDisplayOn: (try? c.decodeIfPresent(Bool.self, forKey: .keepDisplayOn)) ?? false)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(KeepAwakeSettings.self, from: Data($0.utf8)) }
            ?? KeepAwakeSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        if self == KeepAwakeSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }
}

/// What is around now, as the rules see it. A part whose rule is off is left at false or empty.
public struct KeepAwakeSituation: Equatable, Sendable {
    public var onPower: Bool
    public var externalDisplay: Bool
    public var runningApps: Set<String>

    public init(onPower: Bool = false, externalDisplay: Bool = false, runningApps: Set<String> = []) {
        self.onPower = onPower
        self.externalDisplay = externalDisplay
        self.runningApps = runningApps
    }
}

/// Why the Mac is held awake.
public enum KeepAwakeReason: Codable, Hashable, Sendable {
    case manual(until: Date?)
    case power
    case display
    /// The bundle id of the app: private, for the app's own windows only.
    case app(String)

    public var kind: KeepAwakeReasonKind {
        switch self {
        case .manual: return .manual
        case .power: return .power
        case .display: return .display
        case .app: return .app
        }
    }
}

/// The reason without what is private, as the status says it.
public enum KeepAwakeReasonKind: String, Codable, Hashable, Sendable {
    case manual, power, display, app
}

public enum KeepAwakeRules {
    /// The reason that holds now, or nil. The hold by hand comes first, then on power, an external display and the apps in the
    /// order they are listed.
    public static func reason(hold: KeepAwakeHold?, settings: KeepAwakeSettings, situation: KeepAwakeSituation,
                              now: Date) -> KeepAwakeReason? {
        if let hold = hold?.standing(at: now) { return .manual(until: hold.until) }
        if settings.whileOnPower, situation.onPower { return .power }
        if settings.whileExternalDisplay, situation.externalDisplay { return .display }
        let running = Set(situation.runningApps.map { $0.lowercased() })
        return settings.whileApps.first { running.contains($0.lowercased()) }.map { .app($0) }
    }

    /// When to look again although nothing happens around: the end of a timed hold.
    public static func nextLook(hold: KeepAwakeHold?, now: Date) -> Date? {
        hold?.standing(at: now)?.until
    }
}

/// What the status says about it: whether the Mac is held awake, what kind of reason, and the end of a timed hold. Never which app.
public struct KeepAwakeStatus: Codable, Hashable, Sendable {
    public var holds: Bool
    public var kind: KeepAwakeReasonKind?
    public var until: Date?
    /// True while macOS refuses to hold the Mac, or its display, awake; else nil.
    public var refused: Bool?

    public init(holds: Bool = false, kind: KeepAwakeReasonKind? = nil, until: Date? = nil, refused: Bool? = nil) {
        self.holds = holds
        self.kind = kind
        self.until = until
        self.refused = refused
    }
}

/// The module as the app's own windows read it (`getKeepAwake`).
public struct KeepAwakeState: Codable, Hashable, Sendable {
    /// Whether the module is switched on.
    public var enabled: Bool
    public var settings: KeepAwakeSettings
    public var hold: KeepAwakeHold?
    /// Why the Mac should be held awake now.
    public var reason: KeepAwakeReason?
    /// Whether macOS holds it: false with a reason means macOS refused.
    public var holds: Bool
    public var holdsDisplay: Bool
    /// macOS refused to hold the Mac, or the display, awake.
    public var systemRefused: Bool
    public var displayRefused: Bool
    /// A Mac without a battery is always on power.
    public var hasBattery: Bool

    public init(enabled: Bool = false, settings: KeepAwakeSettings = KeepAwakeSettings(), hold: KeepAwakeHold? = nil,
                reason: KeepAwakeReason? = nil, holds: Bool = false, holdsDisplay: Bool = false, systemRefused: Bool = false,
                displayRefused: Bool = false, hasBattery: Bool = true) {
        self.enabled = enabled
        self.settings = settings
        self.hold = hold
        self.reason = reason
        self.holds = holds
        self.holdsDisplay = holdsDisplay
        self.systemRefused = systemRefused
        self.displayRefused = displayRefused
        self.hasBattery = hasBattery
    }
}

import Foundation

/// Protection from ⌘Q and ⌘W (#112, ADR-0060 point 1): the shortcut is kept back until it is held, or pressed twice.
///
/// A property of the keyboard, not a rule: the keyboard module's option `quitProtection` (lenient JSON, off by default, no schema
/// change). `QuitProtection` below is the whole decision: given events and times it says what to keep back and what to send. It has
/// no clock (`deadline` says when `timeUp` has work). Nothing it sees is logged, shown, recorded or reported (ADR-0015).

/// What a shortcut needs before it goes to the app.
public enum QuitProtectionMode: String, Codable, CaseIterable, Sendable {
    case off
    /// Held for the hold time, then sent once.
    case hold
    /// Pressed twice within the time.
    case pressTwice

    public init(from decoder: Decoder) throws {
        self = QuitProtectionMode(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .off
    }
}

/// Which apps are protected.
public enum QuitProtectionApps: String, Codable, CaseIterable, Sendable {
    case allExceptListed
    case onlyListed

    public init(from decoder: Decoder) throws {
        self = QuitProtectionApps(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .allExceptListed
    }
}

public enum ProtectedShortcut: String, Codable, CaseIterable, Sendable {
    case quit
    case close
}

public struct QuitProtectionSettings: Codable, Hashable, Sendable {
    public static let optionKey = "quitProtection"
    public static let holdTimeRange: ClosedRange<Double> = 0.3...1.5
    public static let defaultHoldTime = 0.6
    public static let secondPressRange: ClosedRange<Double> = 0.5...2
    public static let defaultSecondPressTime = 1.0

    /// ⌘Q.
    public var quit: QuitProtectionMode
    /// ⌘W.
    public var close: QuitProtectionMode
    public var holdTime: Double
    public var secondPressTime: Double
    /// A key pressed again this soon after it was let go is dropped (a worn keyboard, `KeyDebounce`). 0: off.
    public var debounce: Double
    public var appsRule: QuitProtectionApps
    /// Bundle ids, compared without case.
    public var apps: [String]

    public init(quit: QuitProtectionMode = .off, close: QuitProtectionMode = .off, holdTime: Double = defaultHoldTime,
                secondPressTime: Double = defaultSecondPressTime, appsRule: QuitProtectionApps = .allExceptListed, apps: [String] = [], debounce: Double = 0) {
        self.debounce = KeyDebounce.choices.contains(debounce) ? debounce : 0
        self.quit = quit
        self.close = close
        self.holdTime = Self.clamp(holdTime, Self.holdTimeRange, Self.defaultHoldTime)
        self.secondPressTime = Self.clamp(secondPressTime, Self.secondPressRange, Self.defaultSecondPressTime)
        self.appsRule = appsRule
        self.apps = apps.filter { !$0.isEmpty }
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }

    public var isOn: Bool { quit != .off || close != .off }

    public func mode(of shortcut: ProtectedShortcut) -> QuitProtectionMode { shortcut == .quit ? quit : close }

    public func applies(to app: String) -> Bool {
        let listed = apps.contains { $0.caseInsensitiveCompare(app) == .orderedSame }
        return appsRule == .onlyListed ? listed : !listed
    }

    private enum CodingKeys: String, CodingKey { case quit, close, holdTime, secondPressTime, appsRule, apps, debounce }

    private struct Slot: Decodable {
        var id: String?
        init(from decoder: Decoder) throws { id = try? decoder.singleValueContainer().decode(String.self) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(quit: (try? c.decodeIfPresent(QuitProtectionMode.self, forKey: .quit)) ?? .off,
                  close: (try? c.decodeIfPresent(QuitProtectionMode.self, forKey: .close)) ?? .off,
                  holdTime: (try? c.decodeIfPresent(Double.self, forKey: .holdTime)) ?? Self.defaultHoldTime,
                  secondPressTime: (try? c.decodeIfPresent(Double.self, forKey: .secondPressTime)) ?? Self.defaultSecondPressTime,
                  appsRule: (try? c.decodeIfPresent(QuitProtectionApps.self, forKey: .appsRule)) ?? .allExceptListed,
                  apps: ((try? c.decodeIfPresent([Slot].self, forKey: .apps)) ?? []).compactMap(\.id),
                  debounce: (try? c.decodeIfPresent(Double.self, forKey: .debounce)) ?? 0)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(QuitProtectionSettings.self, from: Data($0.utf8)) }
            ?? QuitProtectionSettings()
    }

    /// Writes the option. The defaults leave no option, as a file that never had it.
    public func write(into settings: inout ModuleSettings) {
        if self == QuitProtectionSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }

    /// The settings as a file would give them back.
    public var normalized: QuitProtectionSettings {
        QuitProtectionSettings(quit: quit, close: close, holdTime: holdTime, secondPressTime: secondPressTime, appsRule: appsRule, apps: apps,
                               debounce: debounce)
    }

    /// What is wrong. Shown, never fixed silently (#67).
    public enum Problem: Hashable, Codable, Sendable {
        /// The app is listed more than once.
        case duplicateApp(String)
        /// "Only the listed apps" with none listed: nothing is protected.
        case nothingListed

        public var message: String {
            switch self {
            case .duplicateApp(let app):
                return Loc.format("The app “%@” is in the list more than once.", app, comment: "Quit and close protection: shown when an app is listed twice. %@ is the app's identifier.")
            case .nothingListed:
                return Loc.string("Nothing is protected: “only the listed apps” is chosen and the list is empty.", comment: "Quit and close protection: shown when only the listed apps are protected and no app is listed.")
            }
        }
    }

    public var problems: [Problem] {
        var result: [Problem] = []
        var seen = Set<String>(), reported = Set<String>()
        for app in apps where !seen.insert(app.lowercased()).inserted && reported.insert(app.lowercased()).inserted {
            result.append(.duplicateApp(app))
        }
        if appsRule == .onlyListed, apps.isEmpty { result.append(.nothingListed) }
        return result
    }
}

/// The keys that type q and w with ⌘ in the layout in use, and the letters to show for them.
public struct ProtectedKeys: Equatable, Sendable {
    public var quit: UInt16?
    public var close: UInt16?
    public var quitLetter: String
    public var closeLetter: String

    public init(quit: UInt16?, close: UInt16?, quitLetter: String = "Q", closeLetter: String = "W") {
        self.quit = quit
        self.close = close
        self.quitLetter = quitLetter
        self.closeLetter = closeLetter
    }

    /// The places of Q and W on an ANSI keyboard.
    public static let ansi = ProtectedKeys(quit: 12, close: 13)

    /// `character`: what the key types with ⌘ held (nil or empty: nothing). The key that types q (w) is it; where the layout has
    /// no such key, the key at the ANSI place counts, unless that key types another Latin letter.
    public init(character: (UInt16) -> String?) {
        var found: [String: UInt16] = [:]
        for code in UInt16(0)..<50 {
            guard let typed = character(code)?.lowercased(), typed == "q" || typed == "w", found[typed] == nil else { continue }
            found[typed] = code
        }
        func pick(_ letter: String, _ place: UInt16) -> (UInt16?, String) {
            if let code = found[letter] { return (code, letter.uppercased()) }
            let typed = character(place) ?? ""
            if typed.count == 1, let first = typed.lowercased().first, ("a"..."z").contains(first) { return (nil, letter.uppercased()) }
            return (place, typed.isEmpty ? letter.uppercased() : typed.uppercased())
        }
        let q = pick("q", 12), w = pick("w", 13)
        self.init(quit: q.0, close: w.0, quitLetter: q.1, closeLetter: w.1)
    }

    public func shortcut(of code: UInt16) -> ProtectedShortcut? {
        if code == quit { return .quit }
        if code == close { return .close }
        return nil
    }
}

/// What the hint panel says: which shortcut, what it needs, and the key's letter.
public struct QuitHint: Equatable, Sendable {
    public var shortcut: ProtectedShortcut
    public var mode: QuitProtectionMode
    public var letter: String

    public init(shortcut: ProtectedShortcut, mode: QuitProtectionMode, letter: String) {
        self.shortcut = shortcut
        self.mode = mode
        self.letter = letter
    }

    public var text: String {
        let keys = "⌘" + letter
        switch (mode, shortcut) {
        case (.hold, .quit): return Loc.format("Hold %@ to quit", keys, comment: "Hint on screen while a quit shortcut is kept back: it must be held. %@ is the shortcut, e.g. ⌘Q. Use macOS's own word for Quit.")
        case (.hold, .close): return Loc.format("Hold %@ to close", keys, comment: "Hint on screen while a close shortcut is kept back: it must be held. %@ is the shortcut, e.g. ⌘W. Use macOS's own word for Close.")
        case (.pressTwice, .quit), (.off, .quit): return Loc.format("Press %@ again to quit", keys, comment: "Hint on screen after the first press of a quit shortcut. %@ is the shortcut, e.g. ⌘Q. Use macOS's own word for Quit.")
        case (.pressTwice, .close), (.off, .close): return Loc.format("Press %@ again to close", keys, comment: "Hint on screen after the first press of a close shortcut. %@ is the shortcut, e.g. ⌘W. Use macOS's own word for Close.")
        }
    }
}

/// The decision, for the keys as they are about to reach an app (after rules). One per tap, on one thread.
///
/// - A fresh press of the protected shortcut is kept back: down, repeats and up. **Hold**: at the deadline `timeUp` returns the
///   shortcut, once; an early release of the key or of ⌘, another key, another app or an end sends nothing. **Press twice**: a second
///   press in time, in the same app, goes on (its repeats do not).
/// - A down that went on never has its up kept back. `end()` forgets everything; only the repeats of a key that was taken stay
///   kept back until its up or next press, so an end never lets a held ⌘Q repeat into an app.
public struct QuitProtection: Sendable {
    private enum Fate: Sendable { case kept, noRepeat }
    private struct Pending: Sendable {
        var code: UInt16
        var shortcut: ProtectedShortcut
        var mode: QuitProtectionMode
        var app: String
        var deadline: TimeInterval
        var commandFlags: KeyFlags
    }

    public var settings: QuitProtectionSettings
    public var keys: ProtectedKeys
    private var pending: Pending?
    private var fates: [UInt16: Fate] = [:]
    private var passedDown: Set<UInt16> = []
    /// When the newest press of a key other than the shortcut's arrived, and when ⌘ alone was last over. Times only. A shortcut the
    /// key engine held for a while and types late may be older than what ended it (`keepsBack`).
    private var otherPress: [ProtectedShortcut: TimeInterval] = [:]
    private var commandOver = -TimeInterval.infinity
    /// Keys taken before an end that may still be held: their repeats stay kept back.
    public var repeatGuard: Set<UInt16> = []

    public init(settings: QuitProtectionSettings, keys: ProtectedKeys = .ansi) {
        self.settings = settings
        self.keys = keys
    }

    public var deadline: TimeInterval? { pending?.deadline }
    public var hint: QuitHint? {
        pending.map { QuitHint(shortcut: $0.shortcut, mode: $0.mode, letter: $0.shortcut == .quit ? keys.quitLetter : keys.closeLetter) }
    }

    /// Exactly ⌘: Caps Lock, Fn and the keypad do not matter; ⇧ ⌥ ⌃ make it another shortcut.
    public static func isExactlyCommand(_ flags: KeyFlags) -> Bool {
        flags.contains(.command) && flags.isDisjoint(with: [.shift, .option, .control])
    }

    /// A key went down on the keyboard, whatever becomes of it: another key ends what waits.
    /// `time`: when it arrived.
    public mutating func sawPress(_ code: UInt16, at time: TimeInterval = -.infinity) {
        for shortcut in ProtectedShortcut.allCases where keys.shortcut(of: code) != shortcut {
            otherPress[shortcut] = max(time, otherPress[shortcut] ?? time)
        }
        fates[code] = nil
        repeatGuard.remove(code)
        if let pending, pending.code != code { self.pending = nil }
    }

    /// A key came up on the keyboard: letting go of the held one ends the hold.
    public mutating func sawRelease(_ code: UInt16) {
        if pending?.mode == .hold, pending?.code == code { pending = nil }
    }

    /// The modifiers changed: letting go of ⌘, or adding one, ends a hold.
    public mutating func sawModifiers(_ flags: KeyFlags, at time: TimeInterval = -.infinity) {
        if !Self.isExactlyCommand(flags) { commandOver = max(time, commandOver) }
        if pending?.mode == .hold, !Self.isExactlyCommand(flags) { pending = nil }
    }

    /// Another app came to the front (nil: unknown, or one where nothing may be kept back).
    public mutating func appChanged(to app: String?) {
        if let pending, pending.app != app { self.pending = nil }
    }

    /// A key down or up that is about to reach the app: true keeps it back. `app`: the app in front, nil when nothing may be
    /// protected now (unknown, Dexterity, paused).
    public mutating func keepsBack(_ event: KeyEvent, app: String?) -> Bool {
        let code = event.code
        switch event.kind {
        case .flagsChanged:
            return false
        case .up:
            sawRelease(code)
            repeatGuard.remove(code)
            if passedDown.remove(code) != nil {
                if fates[code] == .noRepeat { fates[code] = nil }
                return false
            }
            return fates.removeValue(forKey: code) == .kept
        case .down:
            appChanged(to: app)
            let shortcut = Self.isExactlyCommand(event.flags) ? keys.shortcut(of: code) : nil
            let applies = shortcut.flatMap { shortcut in
                app.map { settings.mode(of: shortcut) != .off && settings.applies(to: $0) }
            } ?? false
            if event.isRepeat {
                // Also a repeat of a press that went on before ⌘ was added: the app would read it as the shortcut.
                return fates[code] != nil || repeatGuard.contains(code) || applies
            }
            let was = pending
            sawPress(code, at: event.time)
            pending = nil
            if let was, was.mode == .pressTwice, was.code == code, was.shortcut == shortcut, was.app == app, event.time < was.deadline {
                fates[code] = .noRepeat
                passedDown.insert(code)
                return false
            }
            guard let shortcut, let app, applies else {
                passedDown.insert(code)
                return false
            }
            let mode = settings.mode(of: shortcut)
            fates[code] = .kept
            // It waited in the key engine, and another key came, or ⌘ was let go, before it was typed: kept back, and over.
            if event.time < otherPress[shortcut] ?? -.infinity || (mode == .hold && event.time < commandOver) { return true }
            let time = mode == .hold ? settings.holdTime : settings.secondPressTime
            pending = Pending(code: code, shortcut: shortcut, mode: mode, app: app, deadline: event.time + time,
                              commandFlags: event.flags.intersection(KeyFlags(rawValue: KeyFlags.command.rawValue | 0x8 | 0x10)))
            return true
        }
    }

    /// The time may be up. What to send: the shortcut, down and up, once, or nothing. `flags`: the modifiers really down now,
    /// if known.
    public mutating func timeUp(now: TimeInterval, app: String?, flags: KeyFlags?) -> [KeyEvent] {
        appChanged(to: app)
        guard let due = pending, now >= due.deadline else { return [] }
        pending = nil
        guard due.mode == .hold, flags.map(Self.isExactlyCommand) ?? true else { return [] }
        return [.down(due.code, at: now, flags: due.commandFlags), .up(due.code, at: now, flags: due.commandFlags)]
    }

    /// Every end from outside: nothing is sent, and what comes up later goes on as typed.
    public mutating func end() {
        pending = nil
        repeatGuard.formUnion(fates.keys)
        fates = [:]
        passedDown = []
    }
}

/// What the protection's section of Settings shows (`CommandResult.quitProtection`).
public struct QuitProtectionState: Codable, Hashable, Sendable {
    public var settings: QuitProtectionSettings
    public var problems: [QuitProtectionSettings.Problem]
    public var moduleRunning: Bool

    public init(settings: QuitProtectionSettings, problems: [QuitProtectionSettings.Problem], moduleRunning: Bool) {
        self.settings = settings
        self.problems = problems
        self.moduleRunning = moduleRunning
    }
}

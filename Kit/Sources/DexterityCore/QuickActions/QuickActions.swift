import Foundation

// The quick actions (#172, ADR-0062 points 2 and 6): what the menu's buttons are, what a script's failure means and what the app is
// told. Pure; the engine does them.
// Adapted from AI Hub Bar (AIHubBar/Services/QuickTools.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// A button of the menu's card, in the order of the buttons.
public enum QuickAction: String, Codable, CaseIterable, Hashable, Sendable {
    case darkMode, lockScreen, displayOff, ejectDisks, emptyTrash

    /// What a rule runs for the same thing.
    public var command: SystemCommand {
        switch self {
        case .darkMode: return .toggleDarkMode
        case .lockScreen: return .lockScreen
        case .displayOff: return .sleepDisplay
        case .ejectDisks: return .ejectDisks
        case .emptyTrash: return .emptyTrash
        }
    }

    public var symbol: String { command.symbol }

    /// The full name: help tag, VoiceOver and Settings.
    public var title: String { command.title }
}

/// The settings of the module "Quick actions": which of the buttons the menu shows. All by default, also one that is new.
public struct QuickActionsSettings: Codable, Hashable, Sendable {
    /// The module option that holds the settings as JSON.
    public static let optionKey = "quickActions"

    public var hidden: Set<QuickAction>

    public init(hidden: Set<QuickAction> = []) {
        self.hidden = hidden
    }

    public var shown: [QuickAction] { QuickAction.allCases.filter { !hidden.contains($0) } }

    private enum Key: String, CodingKey { case hidden }

    /// Lenient (ADR-0004): a missing or unreadable value takes its default, an unknown button is dropped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let names = (try? c.decodeIfPresent([String].self, forKey: .hidden)) ?? []
        self.init(hidden: Set(names.compactMap(QuickAction.init(rawValue:))))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(QuickActionsSettings.self, from: Data($0.utf8)) }
            ?? QuickActionsSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        if self == QuickActionsSettings() {
            settings.options[Self.optionKey] = nil
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(self) { settings.options[Self.optionKey] = String(decoding: data, as: UTF8.self) }
    }
}

/// The two things another app of macOS does for Dexterity, with a fixed script each: never a text of the user's.
public enum QuickScript: String, Codable, CaseIterable, Hashable, Sendable {
    case toggleDarkMode, emptyTrash

    public var source: String {
        switch self {
        case .toggleDarkMode: return "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"
        case .emptyTrash: return "tell application \"Finder\" to empty trash"
        }
    }

    public var action: QuickAction { self == .toggleDarkMode ? .darkMode : .emptyTrash }
}

/// What came of running a script.
public struct QuickScriptRun: Equatable, Sendable {
    /// The exit status; nil: it could not be started or did not end by itself.
    public var status: Int32?
    public var errorOutput: String
    public var timedOut: Bool

    public init(status: Int32?, errorOutput: String = "", timedOut: Bool = false) {
        self.status = status
        self.errorOutput = errorOutput
        self.timedOut = timedOut
    }
}

/// Reading of `osascript`'s end. Nil: all went well, or the user said no in a dialog of the other app.
public enum QuickScriptFailure: Equatable, Sendable {
    /// macOS does not let Dexterity control the other app (Automation).
    case notAllowed
    case timedOut
    case failed

    public static func read(_ run: QuickScriptRun) -> QuickScriptFailure? {
        if run.timedOut { return .timedOut }
        guard let status = run.status else { return .failed }
        guard status != 0 else { return nil }
        // The number stands at the end, in parentheses, in every language.
        if run.errorOutput.contains("(-1743)") { return .notAllowed }
        if run.errorOutput.contains("(-128)") { return nil }
        return .failed
    }
}

/// What to say after a quick action. It may hold names of volumes, which are private (ADR-0015): it goes to the app's card
/// and to an on-screen notice, never to a log, the status, a file or a report.
public enum QuickNotice: Codable, Hashable, Sendable {
    case ejected(count: Int)
    case nothingToEject
    case notEjected(names: [String])
    case notAllowed(QuickScript)
    case timedOut(QuickScript)
    case failed(QuickScript)

    /// Something did not work.
    public var isFailure: Bool {
        switch self {
        case .ejected, .nothingToEject: return false
        case .notEjected, .notAllowed, .timedOut, .failed: return true
        }
    }

    public var text: String {
        switch self {
        case .ejected(let count):
            return Loc.format("%lld disks ejected.", count, comment: "Shown after “Eject disks”. The value is how many disks were ejected. Plural.")
        case .nothingToEject:
            return Loc.string("There are no disks to eject.", comment: "Shown after “Eject disks” when no external or removable disk is connected.")
        case .notEjected(let names):
            let list = names.map { VisibleText.make($0).text }.joined(separator: ", ")
            return Loc.format("Not ejected, may still be in use: %@", list, comment: "Shown after “Eject disks” when some disks could not be ejected, probably because an app uses them. The value is the disks' names, separated by commas. Use Finder's words.")
        case .notAllowed(.toggleDarkMode):
            return Loc.string("macOS does not let Dexterity control System Events. Allow it in System Settings → Privacy & Security → Automation.", comment: "Shown after “Switch Dark Mode on or off” when macOS refused. Use macOS's own names for System Settings, Privacy & Security and Automation. “System Events” is the name of a part of macOS and is not translated.")
        case .notAllowed(.emptyTrash):
            return Loc.string("macOS does not let Dexterity control Finder. Allow it in System Settings → Privacy & Security → Automation.", comment: "Shown after “Empty Trash” when macOS refused. Use macOS's own names for System Settings, Privacy & Security, Automation and Finder.")
        case .timedOut(.toggleDarkMode):
            return Loc.string("macOS did not answer in time, so Dark Mode may not have changed.", comment: "Shown after “Switch Dark Mode on or off” when macOS took too long. Use the macOS name for Dark Mode.")
        case .timedOut(.emptyTrash):
            return Loc.string("Finder did not answer in time. The Trash may still be emptying.", comment: "Shown after “Empty Trash” when Finder took too long. Use macOS's names for Finder and the Trash.")
        case .failed(.toggleDarkMode):
            return Loc.string("Dark Mode could not be switched.", comment: "Shown after “Switch Dark Mode on or off” when it did not work. Use the macOS name for Dark Mode.")
        case .failed(.emptyTrash):
            return Loc.string("The Trash could not be emptied.", comment: "Shown after “Empty Trash” when it did not work. Use macOS's name for the Trash.")
        }
    }
}

/// What the menu and Settings show.
public struct QuickActionsState: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var settings: QuickActionsSettings
    /// What runs now: its button cannot be pressed again.
    public var running: Set<QuickAction>
    public var notice: QuickNotice?

    public init(enabled: Bool = false, settings: QuickActionsSettings = QuickActionsSettings(), running: Set<QuickAction> = [],
                notice: QuickNotice? = nil) {
        self.enabled = enabled
        self.settings = settings
        self.running = running
        self.notice = notice
    }
}

/// The question before the Trash is emptied: asked (with its number, again while it is open) or gone.
public enum TrashQuestionState: Equatable, Sendable {
    case ask(Int)
    case closed
}

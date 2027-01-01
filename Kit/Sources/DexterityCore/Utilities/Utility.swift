import Foundation

/// The small windows of ADR-0075: each is opened from General or by a rule.
public enum Utility: String, CaseIterable, Sendable {
    case clipboardHistory, shelf, scratchpad, ports, uninstaller, cleaner, homebrew, commandBar
}

extension SystemCommand {
    /// The window this command opens, if it opens one.
    public var utility: Utility? {
        switch self {
        case .showClipboardHistory: return .clipboardHistory
        case .showShelf: return .shelf
        case .showScratchpad: return .scratchpad
        case .showPorts: return .ports
        case .showUninstaller: return .uninstaller
        case .showCleaner: return .cleaner
        case .showHomebrew: return .homebrew
        case .showCommandBar: return .commandBar
        default: return nil
        }
    }
}

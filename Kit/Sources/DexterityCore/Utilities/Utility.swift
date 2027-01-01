import Foundation

/// The small windows of ADR-0075: each is opened from General or by a rule.
public enum Utility: String, CaseIterable, Sendable {
    case clipboardHistory
}

extension SystemCommand {
    /// The window this command opens, if it opens one.
    public var utility: Utility? {
        self == .showClipboardHistory ? .clipboardHistory : nil
    }
}

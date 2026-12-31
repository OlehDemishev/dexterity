import Foundation

/// What can happen on the Mac and start a rule (ADR-0071).
public enum SystemEventKind: String, Codable, Hashable, Sendable, CaseIterable {
    case appOpened, appQuit, powerConnected, powerDisconnected, wake

    public var needsApp: Bool { self == .appOpened || self == .appQuit }

    /// `app`: the bundle id, shown as written; a name the Mac has for it is the editor's business.
    public func title(app: String?) -> String {
        let name = app.flatMap { $0.isEmpty ? nil : $0 } ?? "…"
        switch self {
        case .appOpened: return Loc.format("%@ opens", name, comment: "Trigger: an app is started. %@ is the app's identifier. A short phrase: it also stands first in the rule sentence.")
        case .appQuit: return Loc.format("%@ quits", name, comment: "Trigger: an app is quit. %@ is the app's identifier. A short phrase. Use macOS's own word for Quit.")
        case .powerConnected: return Loc.string("Power adapter connected", comment: "Trigger: the Mac starts charging from its power adapter. A noun phrase.")
        case .powerDisconnected: return Loc.string("Power adapter disconnected", comment: "Trigger: the Mac goes over to its battery. A noun phrase.")
        case .wake: return Loc.string("The Mac wakes", comment: "Trigger: the Mac wakes from sleep. A short phrase.")
        }
    }
}

import Foundation

/// What the panel of menu shortcuts shows (#113, ADR-0057). It goes to the panel and nowhere else; closing lets go of it.
public struct MenuPanelContent: Equatable, Sendable {
    public var appName: String
    public var list: MenuShortcutList

    public init(appName: String, list: MenuShortcutList) {
        self.appName = appName
        self.list = list
    }
}

public enum MenuPanelState: Equatable, Sendable {
    case closed
    case open(MenuPanelContent)
}

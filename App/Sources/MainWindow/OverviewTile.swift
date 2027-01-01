import SwiftUI
import DexterityCore

/// The tiles of the section Overview (#180, ADR-0064). Pure: AppCheck tests the list.
enum OverviewTile: Hashable, Identifiable {
    case trackpad, keyboard, layouts, menuShortcuts, snippets, keepAwake, macLoad, fans, quickActions, protection, shortcuts, windows, mouse, appVolume, microphone, radialMenu
    /// A module this version has no tile for: title and switch, so that no feature can get lost.
    case other(String)

    var id: Self { self }

    /// The module whose switch the tile has; nil: the tile stands for no module.
    var moduleID: String? {
        switch self {
        case .trackpad: return "trackpad"
        case .keyboard: return "keyboard"
        case .layouts: return "layouts"
        case .menuShortcuts: return "menushortcuts"
        case .keepAwake: return "keepawake"
        case .macLoad: return "macload"
        case .fans: return "fans"
        case .quickActions: return "quickactions"
        case .appVolume: return "appvolume"
        case .microphone: return "microphone"
        case .radialMenu: return "radialmenu"
        case .windows: return "windows"
        case .mouse: return "mouse"
        case .other(let id): return id
        case .snippets, .protection, .shortcuts: return nil
        }
    }

    /// In the order of the grid. A tile of a module is there only if the engine has the module.
    static func list(modules: [ModuleInfo]) -> [OverviewTile] {
        let known: [OverviewTile] = [.trackpad, .keyboard, .layouts, .menuShortcuts, .snippets, .keepAwake, .macLoad, .quickActions, .protection,
                                     .fans, .shortcuts, .windows, .mouse, .appVolume, .microphone, .radialMenu]
        let ids = modules.map(\.id)
        let knownIDs = Set(known.compactMap(\.moduleID))
        let shown = known.filter { tile in tile.moduleID.map(ids.contains) ?? true }
        return shown + ids.filter { !knownIDs.contains($0) }.map(OverviewTile.other)
    }

    /// How large the tile is: the trackpad's leads the page; the strips at its end have their picture beside their line.
    var size: Size {
        switch self {
        case .trackpad: return .large
        case .fans, .shortcuts, .windows, .mouse, .appVolume, .microphone, .radialMenu, .other: return .strip
        default: return .ordinary
        }
    }

    enum Size { case large, ordinary, strip }

    /// Its colour in the styles that give each section one (ADR-0070).
    var hue: LookHue {
        switch self {
        case .trackpad, .macLoad, .fans, .mouse, .other: return .blue
        case .keyboard, .protection, .windows: return .indigo
        case .layouts, .menuShortcuts, .shortcuts: return .purple
        case .snippets: return .pink
        case .keepAwake, .quickActions: return .orange
        case .appVolume, .microphone, .radialMenu: return .pink
        }
    }

    /// Where the title leads. nil: nowhere.
    var destination: MainSection.Destination? {
        switch self {
        case .trackpad: return .trackpad(.edges)
        case .keyboard: return .keyboard(.keys)
        case .layouts: return .keyboard(.layouts)
        case .menuShortcuts: return .keyboard(.menus)
        case .protection: return .keyboard(.protection)
        case .snippets: return .here(.snippets)
        case .keepAwake: return .system(.keepAwake)
        case .macLoad: return .system(.macLoad)
        case .fans: return .system(.fans)
        case .quickActions: return .system(.quickActions)
        case .appVolume, .microphone: return .system(.sound)
        case .radialMenu: return .system(.radialMenu)
        case .shortcuts: return .here(.shortcuts)
        case .windows: return .here(.windows)
        case .mouse: return .here(.mouse)
        case .other: return nil
        }
    }

    func title(modules: [ModuleInfo]) -> String {
        switch self {
        case .snippets: return String(localized: "Snippets")
        case .protection: return KeyboardPage.protection.title
        case .shortcuts: return String(localized: "Keyboard Shortcuts")
        default: return modules.first { $0.id == moduleID }?.title ?? moduleID ?? ""
        }
    }

    var symbol: String {
        switch self {
        case .trackpad: return MainSection.trackpad.symbol
        case .keyboard: return MainSection.keyboard.symbol
        case .layouts: return "globe"
        case .menuShortcuts: return "command.square"
        case .snippets: return MainSection.snippets.symbol
        case .keepAwake: return "cup.and.saucer"
        case .macLoad: return "gauge.with.dots.needle.33percent"
        case .fans: return "fan"
        case .quickActions: return "bolt"
        case .appVolume: return "speaker.wave.2"
        case .microphone: return "mic.slash"
        case .radialMenu: return "circle.grid.cross"
        case .protection: return "shield"
        case .shortcuts: return MainSection.shortcuts.symbol
        case .windows: return "macwindow"
        case .mouse: return "computermouse"
        case .other: return "puzzlepiece.extension"
        }
    }

    /// What the feature does, said while its module is off (and by a tile with nothing else to say).
    var about: Text? {
        switch self {
        case .trackpad: return Text("Runs your rules when you tap, swipe or click on a trackpad or Magic Mouse.", comment: "Overview: what the feature does, shown in its tile while it is switched off.")
        case .keyboard: return Text("Runs your rules from keys, and changes what keys do.", comment: "Overview: what the feature does, shown in its tile while it is switched off.")
        case .layouts: return Text("Gives each app its own keyboard layout, and shows the layout after a change.", comment: "Overview: what the feature does, shown in its tile while it is switched off.")
        case .menuShortcuts: return Text("Shows the shortcuts of an app’s menus while you hold Command.", comment: "Overview: what the feature does, shown in its tile while it is switched off. Command is the ⌘ key.")
        case .keepAwake: return Text("Stops the Mac from going to sleep by itself.", comment: "Overview: what the feature does, shown in its tile while it is switched off.")
        case .macLoad: return Text("Shows how busy the processor, memory and disk are.", comment: "Overview: what the feature does, shown in its tile while it is switched off.")
        case .fans: return Text("Shows fan speeds and temperatures.", comment: "Overview: what the feature does, shown in its tile while it is switched off.")
        case .quickActions: return Text("Buttons for Dark Mode, locking the screen, the display, ejecting disks and the Trash.", comment: "Overview: what the feature does, shown in its tile while it is switched off. Use macOS's names for Dark Mode and the Trash.")
        case .appVolume: return Text("Gives each app its own volume and sound output.", comment: "Overview: what the feature does, shown in its tile.")
        case .microphone: return Text("A sign while the microphone is off, and hold a key to talk.", comment: "Overview: what the feature does, shown in its tile.")
        case .radialMenu: return Text("Up to eight of your rules in a circle around the pointer.", comment: "Overview: what the feature does, shown in its tile.")
        case .mouse: return Text("Changes what a mouse wheel does. The trackpad stays as it is.", comment: "Overview: what the feature does, shown in its tile.")
        case .windows: return Text("Moves, minimizes and closes windows from your rules.", comment: "Overview: what the feature does, shown in its tile.")
        case .other: return Text("This feature is switched off.", comment: "Overview: in the tile of a feature that is off and has no description.")
        case .snippets, .protection, .shortcuts: return nil
        }
    }
}

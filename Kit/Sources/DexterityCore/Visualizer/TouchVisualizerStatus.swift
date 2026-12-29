import Foundation

/// A plain sentence the touch visualizer shows above the surface when it cannot show touches, or shows them
/// with a caveat (#54).
public enum TouchVisualizerNotice: Hashable, Sendable {
    /// The trackpad module is off in a tile of the Overview.
    case moduleOff
    /// The module is on but not running.
    case moduleNotRunning
    /// No multitouch device is connected.
    case noDevice
    /// Dexterity is paused: touches are shown and recognized, but no rule runs.
    case paused

    /// What applies now, most important first. `moduleEnabled`/`moduleRunning` describe the trackpad module.
    public static func current(moduleEnabled: Bool, moduleRunning: Bool, devices: Int,
                               paused: Bool) -> [TouchVisualizerNotice] {
        var notices: [TouchVisualizerNotice] = []
        if !moduleEnabled {
            notices.append(.moduleOff)
        } else if !moduleRunning {
            notices.append(.moduleNotRunning)
        } else if devices == 0 {
            notices.append(.noDevice)
        }
        if paused { notices.append(.paused) }
        return notices
    }

    /// No touches can come while this applies.
    public var hidesTouches: Bool { self != .paused }

    public var message: String {
        switch self {
        case .moduleOff:
            return Loc.string("The Trackpad & Magic Mouse module is off, so no touches are read. Turn it on in Dexterity’s Overview.", comment: "Touch Visualizer: the trackpad module is switched off. Use the module's name and the word for Overview as translated in the app.")
        case .moduleNotRunning:
            return Loc.string("The Trackpad & Magic Mouse module is not running, so no touches are read.", comment: "Touch Visualizer: the trackpad module is on but did not start.")
        case .noDevice:
            return Loc.string("No trackpad or Magic Mouse is connected.", comment: "Touch Visualizer: no multitouch device. Use the macOS word for trackpad; Magic Mouse is a product name.")
        case .paused:
            return Loc.string("Dexterity is paused: touches are shown and recognized, but no rule runs.", comment: "Touch Visualizer: Pause is on in the menu.")
        }
    }
}

public extension TouchDevice {
    /// What the device is, by kind: never its name, serial number or address (ADR-0015, 0035).
    var kindTitle: String {
        switch kind {
        case .builtInTrackpad: return Loc.string("Built-in trackpad", comment: "Touch Visualizer: the Mac's own trackpad. Use the macOS word for trackpad.")
        case .magicTrackpad: return Loc.string("Magic Trackpad", comment: "Touch Visualizer: Apple's external trackpad. A product name; keep it as Apple writes it in your language.")
        case .magicMouse: return Loc.string("Magic Mouse", comment: "Touch Visualizer: Apple's mouse with a touch surface. A product name; keep it as Apple writes it in your language.")
        case .unknown: return Loc.string("Multitouch device", comment: "Touch Visualizer: a touch device of an unknown kind.")
        }
    }

    /// The kind, with the device's number when several are connected: "Magic Trackpad (device 3)".
    func title(numbered: Bool) -> String {
        guard numbered else { return kindTitle }
        return Loc.format("%1$@ (device %2$@)", kindTitle, Loc.integer(id), comment: "Touch Visualizer: a device's kind and the number Dexterity gave it while it runs, when several are connected. Not a model number.")
    }
}

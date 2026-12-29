import DexterityCore

/// The pages of the section Keyboard (#180, ADR-0064), in the order of their chips. Pure: AppCheck tests it.
enum KeyboardPage: CaseIterable, Hashable {
    case keys, hyper, timing, layouts, menus, protection

    var title: String {
        switch self {
        case .keys: return String(localized: "Keys", comment: "Keyboard section: the page with the drawn keyboard, where each key is given something to do. A noun, plural.")
        case .hyper: return String(localized: "Hyper and Super", comment: "Keyboard section: the page of the Hyper key and the Super key. Hyper and Super are names.")
        case .timing: return String(localized: "Timing and Layers", comment: "Keyboard section: the page with the times for held keys, double presses and key sequences, and with layers.")
        case .layouts: return String(localized: "Layouts", comment: "Keyboard section: the page about keyboard layouts (input sources).")
        case .menus: return String(localized: "Menus", comment: "Keyboard section: the page about showing the shortcuts of an app's menus.")
        case .protection: return String(localized: "Protection", comment: "Overview: title of the tile with the protection from ⌘Q and ⌘W and the lock for cleaning.")
        }
    }

    /// The page that has the setting which keeps a key from being changed on the page Keys. Asked only for reasons whose place
    /// is the settings.
    static func holding(_ why: KeyElsewhere) -> KeyboardPage {
        why == .hyperSuper ? .hyper : .timing
    }

    /// Whether a problem of the key remaps (`keyRemapProblem`) is shown on this page: it has a setting that uses a remap. The
    /// page Keys says every problem itself.
    func showsRemapProblem(_ settings: HyperSuperSettings?, _ layers: LayerSettings?) -> Bool {
        switch self {
        case .hyper: return settings.map { $0.hyper.enabled || $0.super.enabled } ?? false
        case .timing: return layers?.layers.contains { $0.key == "capslock" } ?? false
        case .keys, .layouts, .menus, .protection: return false
        }
    }
}

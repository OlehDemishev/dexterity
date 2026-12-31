import Foundation

/// The options of a module that hold JSON text of their own. Each setting reads itself leniently and falls back to its defaults;
/// this says when the text as a whole could not be read, so it is kept and shown instead of being written over in silence (#160).
/// A new option that holds JSON belongs in `readers`.
public enum ModuleOptions {
    static let readers: [String: @Sendable (String) -> Bool] = [
        HyperSuperSettings.hyperOption: reads(HyperSettings.self),
        HyperSuperSettings.superOption: reads(SuperSettings.self),
        KeyPressSettings.optionKey: reads(KeyPressSettings.self),
        LayerSettings.optionKey: reads(LayerSettings.self),
        LayoutModuleSettings.optionKey: reads(LayoutModuleSettings.self),
        MenuShortcutsSettings.optionKey: reads(MenuShortcutsSettings.self),
        QuitProtectionSettings.optionKey: reads(QuitProtectionSettings.self),
        CleaningLockSettings.optionKey: reads(CleaningLockSettings.self),
        KeepAwakeSettings.optionKey: reads(KeepAwakeSettings.self),
        MacLoadSettings.optionKey: reads(MacLoadSettings.self),
        QuickActionsSettings.optionKey: reads(QuickActionsSettings.self),
        FanPreset.optionKey: reads([FanPreset].self),
        WindowSettings.optionKey: reads(WindowSettings.self),
        WindowLayout.optionKey: reads([WindowLayout].self),
        ScrollSettings.optionKey: reads(ScrollSettings.self),
        PointerSettings.optionKey: reads(PointerSettings.self),
        KeyRemapList.optionKey: { KeyRemapList.isReadable($0) },
        KeyRemapList.legacyOptionKey: { KeyRemapList.isReadable($0) }
    ]

    private static func reads<T: Decodable>(_ type: T.Type) -> @Sendable (String) -> Bool {
        { (try? JSONDecoder().decode(type, from: Data($0.utf8))) != nil }
    }

    /// The names of the options that are there and cannot be read, sorted. Never their text.
    public static func unreadable(in settings: ModuleSettings) -> [String] {
        settings.options.filter { readers[$0.key]?($0.value) == false }.keys.sorted()
    }
}

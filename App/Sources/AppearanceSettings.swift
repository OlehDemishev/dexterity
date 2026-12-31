import AppKit
import SwiftUI

/// Light, dark, or as macOS (#180, ADR-0064 point 4), in the section General. UI-only, like the language (LanguageSettings): the
/// value is in the app's own defaults, not a `Command`. Panels that are always dark set their own appearance and stay so.
enum AppearanceChoice: String, CaseIterable, Hashable {
    case auto, light, dark

    /// What `NSApplication.appearance` takes; nil follows macOS.
    var appearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    /// The words of System Settings → Appearance.
    var title: String {
        switch self {
        case .auto: return String(localized: "Auto", comment: "Appearance picker: follow macOS. Use the word of System Settings → Appearance.")
        case .light: return String(localized: "Light", comment: "Appearance picker. Use the word of System Settings → Appearance.")
        case .dark: return String(localized: "Dark", comment: "Appearance picker. Use the word of System Settings → Appearance.")
        }
    }
}

@MainActor
final class AppearanceModel: ObservableObject {
    static let defaultsKey = "appearance"
    @Published private(set) var choice: AppearanceChoice
    private let defaults: UserDefaults
    private let apply: (NSAppearance?) -> Void

    /// Checks give a temporary defaults domain and their own `apply`. The stored choice is applied at once.
    init(defaults: UserDefaults = .standard,
         apply: @escaping (NSAppearance?) -> Void = { NSApplication.shared.appearance = $0 }) {
        self.defaults = defaults
        self.apply = apply
        choice = defaults.string(forKey: Self.defaultsKey).flatMap(AppearanceChoice.init(rawValue:)) ?? .auto
        apply(choice.appearance)
    }

    func choose(_ newChoice: AppearanceChoice) {
        choice = newChoice
        if newChoice == .auto {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(newChoice.rawValue, forKey: Self.defaultsKey)
        }
        apply(newChoice.appearance)
    }
}

/// The "Appearance" group of the section General.
struct AppearanceSettingsSection: View {
    @EnvironmentObject var appearance: AppearanceModel

    var body: some View {
        Section("Appearance") {
            Picker("Appearance", selection: Binding(get: { appearance.choice }, set: { appearance.choose($0) })) {
                ForEach(AppearanceChoice.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker(selection: Binding(get: { LookStore.shared.scale }, set: { LookStore.shared.choose(scale: $0) })) {
                ForEach(InterfaceScale.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
            } label: {
                Text("Scale", comment: "General → Appearance: how large the whole interface is, in percent.")
            }
            .pickerStyle(.segmented)
            LookStylePicker()
        }
    }
}

import SwiftUI
import DexterityCore

/// General → Utilities: where the small windows are opened by hand.
struct UtilitiesSettingsSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            ForEach(Utility.allCases, id: \.self) { utility in
                LabeledContent {
                    Button { model.show(utility) } label: { Text("Open", comment: "Button: open the small window of a utility.") }
                        .accessibilityLabel(Text(verbatim: utility.name))
                } label: {
                    Text(verbatim: utility.name)
                }
            }
        } header: {
            Text("Utilities", comment: "General: heading of the list of small tools.")
        }
    }
}

extension Utility {
    var name: String {
        switch self {
        case .clipboardHistory: return String(localized: "Clipboard History", comment: "Name of a small tool, on its window and in the list of utilities.")
        case .shelf: return String(localized: "Shelf", comment: "Name of a small tool where files are put aside, on its window and in the list of utilities.")
        case .ports: return String(localized: "Ports", comment: "Name of a small tool that lists network ports, on its window and in the list of utilities.")
        case .uninstaller: return String(localized: "Uninstaller", comment: "Name of a small tool that removes apps, on its window and in the list of utilities.")
        case .cleaner: return String(localized: "Cleaner", comment: "Name of a small tool that removes cache files, on its window and in the list of utilities.")
        case .homebrew: return "Homebrew"
        case .commandBar: return String(localized: "Command Bar", comment: "Name of a small tool with one search field, on its window and in the list of utilities.")
        case .scratchpad: return String(localized: "Scratchpad", comment: "Name of a small tool for quick notes, on its window and in the list of utilities.")
        }
    }

    var size: NSSize {
        switch self {
        case .clipboardHistory: return NSSize(width: 420, height: 460)
        case .shelf: return NSSize(width: 360, height: 320)
        case .scratchpad: return NSSize(width: 420, height: 360)
        case .commandBar: return NSSize(width: 520, height: 380)
        case .homebrew: return NSSize(width: 460, height: 480)
        case .cleaner: return NSSize(width: 500, height: 480)
        case .uninstaller: return NSSize(width: 520, height: 460)
        case .ports: return NSSize(width: 520, height: 440)
        }
    }
}

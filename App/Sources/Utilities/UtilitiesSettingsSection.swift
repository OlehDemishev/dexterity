import SwiftUI
import DexterityCore

/// General → Utilities: where the small windows are opened by hand.
struct UtilitiesSettingsSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section {
            ForEach(Utility.allCases, id: \.self) { utility in
                Button { model.show(utility) } label: { Text(verbatim: utility.name) }
                    .buttonStyle(.link)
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
        }
    }

    var size: NSSize {
        switch self {
        case .clipboardHistory: return NSSize(width: 420, height: 460)
        }
    }
}

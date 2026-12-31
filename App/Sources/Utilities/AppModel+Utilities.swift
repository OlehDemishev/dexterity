import SwiftUI
import DexterityCore

@MainActor extension AppModel {
    func show(_ utility: Utility) {
        switch utility {
        case .clipboardHistory:
            utilityWindows.show(utility, title: utility.name, size: utility.size) {
                ClipboardHistoryView(model: clipboardHistory, close: { [weak self] in self?.utilityWindows.close(utility) })
            }
        }
    }
}

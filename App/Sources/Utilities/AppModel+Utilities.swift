import SwiftUI
import DexterityCore

@MainActor extension AppModel {
    func show(_ utility: Utility) {
        switch utility {
        case .clipboardHistory:
            utilityWindows.show(utility, title: utility.name, size: utility.size) {
                ClipboardHistoryView(model: clipboardHistory, close: { [weak self] in self?.utilityWindows.close(utility) })
            }
        case .shelf:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { ShelfView(model: shelf) }
        case .ports:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { PortsView(model: ports) }
        case .scratchpad:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { ScratchpadView(model: scratchpad) }
        }
    }
}

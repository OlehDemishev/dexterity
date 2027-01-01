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
        case .uninstaller:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { UninstallerView(model: uninstaller) }
        case .cleaner:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { CleanerView(model: cleaner) }
        case .homebrew:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { HomebrewView(model: homebrew) }
        case .commandBar:
            commandBar.open(rules: rules)
            utilityWindows.show(utility, title: utility.name, size: utility.size) {
                CommandBarView(model: commandBar) { [weak self] in self?.choose($0) }
            }
        case .scratchpad:
            utilityWindows.show(utility, title: utility.name, size: utility.size) { ScratchpadView(model: scratchpad) }
        }
    }

    /// The Command Bar closes first, so that a rule finds the app in front as it was.
    func choose(_ entry: CommandBarEntry) {
        utilityWindows.close(.commandBar)
        switch entry.kind {
        case .rule(let name): run(.runRule(name: name))
        case .utility(let utility): show(utility)
        case .app(let url): commandBar.openApp(url)
        }
    }
}

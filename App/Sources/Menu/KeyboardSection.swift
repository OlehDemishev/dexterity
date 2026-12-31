import SwiftUI
import DexterityCore

/// The places of the keyboard, each with a line of what it is for.
struct KeyboardSection: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            MenuHeader(title: MenuSection.keyboard.title) { EmptyView() }
            MenuScroll {
                MenuRow(symbol: "keyboard",
                        subtitle: Text("Give a key something to do on a drawn keyboard", comment: "Menu, Keyboard section: what the Keyboard section of the main window is for."),
                        action: {
                            model.mainWindow.showKeyboard(.keys)
                            openWindow.front(MainWindow.id, closing: dismiss)
                        }) {
                    Text("Keyboard…", comment: "Opens the Keyboard section of the main window, where a key is chosen on a drawn keyboard and given something to do.")
                }
                MenuRow(symbol: "command",
                        subtitle: Text("Every shortcut of Dexterity and macOS in one list", comment: "Menu, Keyboard section: what the section Keyboard Shortcuts of the main window is for."),
                        action: {
                            model.mainWindow.showShortcuts()
                            openWindow.front(MainWindow.id, closing: dismiss)
                        }) {
                    Text("Keyboard Shortcuts…", comment: "Opens the section Keyboard Shortcuts of the main window: every keyboard shortcut of Dexterity and macOS in one list.")
                }
                MenuRow(symbol: "text.cursor",
                        subtitle: Text("Saved texts, inserted by an abbreviation", comment: "Menu, Keyboard section: what the section Snippets of the main window is for."),
                        action: {
                            model.mainWindow.showSnippets()
                            openWindow.front(MainWindow.id, closing: dismiss)
                        }) {
                    Text("Snippets…")
                }
            }
        }
    }
}

import SwiftUI
import DexterityCore

/// The section Keyboard of the main window (#180, ADR-0064): the head with a chip for each page, and the chosen page.
struct KeyboardSectionView: View {
    @ObservedObject var section: KeyboardSectionModel
    @ObservedObject var keys: KeyboardWindowModel
    let app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            head
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(Look.accentFill)
    }

    private var head: some View {
        SectionHead(title: MainSection.keyboard.title, pages: KeyboardPage.allCases, selected: section.page, name: { $0.title },
                    choose: { section.choose($0) }) {
            // The shape of the drawing, up here so that the drawing and the chosen key have the room.
            if section.page == .keys { KeyboardShapeControls(model: keys) }
        }
    }

    @ViewBuilder private var page: some View {
        switch section.page {
        case .keys:
            KeyboardKeysPage()
                .environmentObject(keys)
                .environmentObject(keys.editor)
                .environmentObject(keys.editor.apps)
        case .hyper:
            HyperSuperPage(model: app.hyperSuper, layers: app.layers)
                .environmentObject(section.apps)
        case .timing:
            KeyTimingPage(keyPresses: app.keyPresses, layers: app.layers)
                .environmentObject(section.apps)
        case .layouts:
            LayoutsPage(model: app.layoutSettings)
                .environmentObject(section.apps)
        case .menus:
            MenuShortcutsPage(model: app.menuShortcuts)
                .environmentObject(section.apps)
        case .protection:
            ProtectionPage(quitProtection: app.quitProtection, cleaning: app.cleaning)
                .environmentObject(section.apps)
        }
    }
}

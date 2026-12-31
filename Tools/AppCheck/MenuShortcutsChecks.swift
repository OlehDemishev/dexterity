import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// "Menu shortcuts" in the app (#113): the settings, the tile and the ways in. No panel is shown and no app is asked for menus.
let menuShortcutsChecks: [Check] = [
    Check(name: "menu shortcuts: the settings are saved and read back, and saving does not switch the module on") { h in
        let model = h.app.menuShortcuts
        model.load()
        h.expect(!model.state.enabled, "the module is on by itself")
        h.expect(model.settings == MenuShortcutsSettings(), "not the defaults: \(model.settings)")
        model.change { $0.holdSeconds = 2; $0.side = .right; $0.showAppleMenu = true; $0.exceptions = ["com.example.game"] }
        h.expect(model.settings == MenuShortcutsSettings(holdSeconds: 2, side: .right, showAppleMenu: true,
                                                        exceptions: ["com.example.game"]), "not saved: \(model.settings)")
        h.expect(!model.state.enabled, "saving switched the module on")
        model.setEnabled(true)
        h.expect(model.state.enabled, "the switch did not switch the module on")
        model.setEnabled(false)
        h.expect(!model.state.enabled, "the module stayed on")
        h.expect(h.app.message == nil, "an error was shown: \(h.app.message ?? "")")
    },
    Check(name: "menu shortcuts: the tile of Overview leads to its page, which reads the settings as it comes") { h in
        h.expect(OverviewTile.list(modules: h.app.modules).contains(.menuShortcuts), "no tile")
        h.expect(OverviewTile.menuShortcuts.destination == .keyboard(.menus), "the tile leads elsewhere")
        h.expect(OverviewTile.menuShortcuts.about != nil, "nothing is said while it is off")
        var reads: [KeyboardPage] = []
        h.app.keyboardSection.onRead = { reads.append($0) }
        let window = h.app.mainWindow
        window.windowOpened()
        window.showOverview()
        guard let destination = OverviewTile.menuShortcuts.destination else { return h.expect(false, "no destination") }
        window.follow(destination)
        h.pump(0.2)
        h.expect(window.section == .keyboard && h.app.keyboardSection.page == .menus, "not the page")
        h.expect(reads == [.menus], "not read as it came: \(reads)")
        window.windowClosed()
    },
    Check(name: "menu shortcuts: the tile's switch and the page show the same, also after a change elsewhere") { h in
        let model = h.app.menuShortcuts
        model.load()
        let window = h.app.mainWindow
        window.windowOpened()
        window.showOverview()
        h.app.overview.setEnabled(.menuShortcuts, true)
        h.expect(model.state.enabled, "the tile's switch did nothing")
        h.app.run(.setModuleEnabled(moduleID: "menushortcuts", enabled: false), quiet: true)
        h.pump(0.3)
        h.expect(!model.state.enabled, "a change from elsewhere is not shown")
        window.windowClosed()
    }
]

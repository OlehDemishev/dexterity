import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// `AppCheck --render DIR scale [-AppleLanguages "(de)"]`: every section of the main window and the menu at 100 % and at the
/// largest scale, at the default and the smallest window size, to look for anything cut off. Not part of the checks.
@MainActor
func renderScale(into directory: String) -> Int32 {
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    let harness = Harness()
    defer { harness.tearDown() }
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let editor = app.editor
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }
    let updater = UpdaterModel()
    LookStore.shared.pictureWallpaper = (light: [0xFFD0AE, 0xB7C6FF, 0xA5E0E6], dark: [0x8A4A35, 0x3A459C, 0x0F5A66])

    func draw(_ name: String, _ size: NSSize, dark: Bool, @ViewBuilder _ view: () -> some View) {
        let content = view()
            .interfaceScaled()
            .environmentObject(app)
            .environmentObject(editor)
            .environmentObject(editor.apps)
            .environmentObject(appearance)
            .environmentObject(updater)
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            harness.pump(0.1)
        }
        guard let rep = pictureRep(size) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
            print("drawn \(name)")
        }
        window.contentView = nil
    }

    for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }
    let swipe = Rule(name: "Show all windows", trigger: .trackpadSwipe(fingers: 3, direction: .up),
                     actions: [.system(command: .missionControl)])
    for rule in [swipe, Rule(name: "Volume at the edge", trigger: .trackpadEdgeSlide(edge: .left), actions: [.adjustLevel(level: .volume)]),
                 Rule(name: "Window to the left", trigger: .keyboardShortcut(combo: KeyCombo(key: "left", modifiers: [.ctrl, .opt])),
                      actions: [.snapWindow(position: .leftHalf)])] {
        app.run(.upsertRule(rule: rule), quiet: true)
    }
    let modules = ["trackpad", "keyboard", "layouts", "menushortcuts", "keepawake", "macload", "quickactions", "windows", "mouse"].map {
        ModuleInfo(id: $0, title: $0.capitalized, enabled: true, running: true, missingPermissions: [])
    }
    harness.pump(0.5)

    for scale in [InterfaceScale.standard, .largest] {
        LookStore.shared.choose(scale: scale)
        func times(_ width: CGFloat, _ height: CGFloat) -> NSSize {
            NSSize(width: width * scale.factor, height: height * scale.factor)
        }
        app.showForRender({
            $0.accessibilityGranted = true
            $0.keyboardTapActive = true
            $0.trackpadDevices = 1
        }, modules: modules)
        app.overview.setOpen(true)
        app.overview.setWatched(true)
        for section in MainSection.allCases {
            app.mainWindow.choose(section)
            if section == .rules { editor.selection = swipe.id }
            app.message = nil
            // The smallest window, and one of the usual shape: what a screen of 1470 points still holds.
            for (suffix, size) in [("", times(1230, 720)), ("-small", times(MainWindow.minimumSize.width, MainWindow.minimumSize.height))] {
                draw("window-\(section)-\(scale.rawValue)-\(language)\(suffix)", size, dark: false) { MainWindow(window: app.mainWindow) }
            }
        }
        for section in MenuSection.allCases {
            app.menu.section = section
            draw("menu-\(section)-\(scale.rawValue)-\(language)", times(MenuLook.size.width, MenuLook.size.height), dark: false) { MenuView() }
        }
    }
    LookStore.shared.choose(scale: .standard)
    return 0
}

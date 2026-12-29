import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR` (also of `--render DIR window`): the section Keyboard (#149, #180) in the real main window with
/// the sidebar, every page at the default and the smallest size, the page Keys in its states, the trigger list and the Key Remaps
/// sheet, drawn off screen on the engine of fakes. Not part of the checks.
@MainActor
func renderKeyboardViews(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    harness.fake.keyboardLayouts = madeUpLayouts
    let model = harness.openKeyboard()
    model.close()
    let updater = UpdaterModel()
    let languageModel = LanguageModel()
    let defaults = UserDefaults(suiteName: "app.dexterity.appcheck.render")!
    let appearance = AppearanceModel(defaults: defaults) { _ in }

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize) {
        let content = view
            .environmentObject(app)
            .environmentObject(app.editor)
            .environmentObject(app.editor.apps)
            .environmentObject(updater)
            .environmentObject(languageModel)
            .environmentObject(appearance)
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        // Never ordered in: only a place for the views to be laid out and drawn.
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
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(language)\(dark ? "-dark" : "").png"))
            print("drawn \(name)-\(language)\(dark ? "-dark" : "")")
        }
        window.contentView = nil
    }
    let full = NSSize(width: 1230, height: 720)
    let small = NSSize(width: MainWindow.minimumSize.width, height: MainWindow.minimumSize.height)
    /// The section as it is now, in the whole window.
    func shot(_ name: String, _ size: NSSize = small) {
        draw("keyboard-\(name)", MainWindow(window: app.mainWindow), size)
    }
    func both(_ name: String) {
        shot(name, full)
        shot("\(name)-small")
    }

    app.mainWindow.windowOpened()
    app.mainWindow.showKeyboard(.keys)
    both("keys")
    model.selection = 0xE7
    model.choose(.language)
    both("modifier-language")
    model.selection = 0x39
    model.choose(.otherKey)
    model.choose(target: 0x29)
    shot("capslock-other-key")
    app.run(.upsertRule(rule: Rule(name: "", enabled: false, trigger: .modifierTap(key: .rightOption), actions: [.hideFrontApp])), quiet: true)
    harness.pump()
    model.selection = 0xE6
    shot("elsewhere")
    model.selection = 0x3E
    model.choose(.action)
    harness.add(model, .runShell, "open ~/Documents")
    both("action")
    app.run(.upsertRule(rule: Rule(name: "Backup", trigger: .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: [])),
                                   actions: [.hideFrontApp])), quiet: true)
    harness.pump()
    both("changed-elsewhere")
    model.discardDraft()
    model.selection = 0x04
    model.choose(.language)
    shot("typing-key")
    // Caps Lock whose rule is off.
    model.selection = 0x39
    model.choose(.language)
    if let rule = app.rules.first(where: { $0.trigger == .keyboardShortcut(combo: KeyCombo(key: "keycode:80", modifiers: [])) }) {
        app.run(.setRuleEnabled(id: rule.id, enabled: false), quiet: true)
    }
    harness.pump()
    shot("capslock-nothing")
    model.selection = 0x3A
    model.choose(.language)
    model.fullSize = true
    model.form = .iso
    both("full-size")
    model.fullSize = false
    model.form = .ansi

    // The settings pages with something in them.
    var hyperSuper = HyperSuperSettings()
    hyperSuper.hyper.enabled = true
    app.run(.saveHyperSuper(settings: hyperSuper), quiet: true)
    var keyPresses = KeyPressSettings()
    keyPresses.tapHold = [TapHoldKey(key: "a", modifiers: .init(.ctrl))]
    app.run(.saveKeyPresses(settings: keyPresses), quiet: true)
    app.layoutSettings.setEnabled(true)
    app.layoutSettings.change { $0.apps = [AppLayout(app: "com.apple.Safari", layout: madeUpLayouts[0].id)] }
    app.quitProtection.change { $0.quit = .hold }
    app.message = nil
    for (name, page) in [("hyper", KeyboardPage.hyper), ("timing", .timing), ("layouts", .layouts), ("protection", .protection)] {
        app.mainWindow.showKeyboard(page)
        both("page-\(name)")
    }
    app.mainWindow.windowClosed()

    draw("keyboard-trigger-list", TriggerPicker(pick: { _ in }, record: {}), NSSize(width: 300, height: 380))
    app.keyRemaps.open()
    draw("keyboard-remaps-sheet", KeyRemapSheet(model: app.keyRemaps), NSSize(width: 660, height: 560))
    return 0
}

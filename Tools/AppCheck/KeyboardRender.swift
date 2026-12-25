import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR`: the Keyboard window (#149) in its states, the trigger list and the Key Remaps sheet, drawn
/// off screen on the engine of fakes. Not part of the checks.
@MainActor
func renderKeyboardViews(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    harness.fake.keyboardLayouts = madeUpLayouts
    let model = harness.openKeyboard()

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize) {
        let content = view
            .environmentObject(app)
            .environmentObject(model)
            .environmentObject(model.editor)
            .environmentObject(model.editor.apps)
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
    let size = NSSize(width: 760, height: 760)

    draw("keyboard-default", KeyboardWindow(), size)
    model.selection = 0xE7
    model.choose(.language)
    draw("keyboard-modifier-language", KeyboardWindow(), size)
    // The narrowest the window gets.
    draw("keyboard-narrow", KeyboardWindow(), NSSize(width: 640, height: 760))
    model.selection = 0x39
    model.choose(.otherKey)
    model.choose(target: 0x29)
    draw("keyboard-capslock-other-key", KeyboardWindow(), size)
    app.run(.upsertRule(rule: Rule(name: "", enabled: false, trigger: .modifierTap(key: .rightOption), actions: [.hideFrontApp])), quiet: true)
    harness.pump()
    model.selection = 0xE6
    draw("keyboard-elsewhere", KeyboardWindow(), size)
    model.selection = 0x3E
    model.choose(.action)
    harness.add(model, .runShell, "open ~/Documents")
    // As it opens, and the smallest it gets: Save is in sight in both.
    draw("keyboard-action", KeyboardWindow(), NSSize(width: 820, height: 940))
    draw("keyboard-action-smallest", KeyboardWindow(), NSSize(width: 640, height: 560))
    app.run(.upsertRule(rule: Rule(name: "Backup", trigger: .keyboardShortcut(combo: KeyCombo(key: "f5", modifiers: [])),
                                   actions: [.hideFrontApp])), quiet: true)
    harness.pump()
    draw("keyboard-changed-elsewhere", KeyboardWindow(), NSSize(width: 760, height: 1060))
    model.discardDraft()
    model.selection = 0x04
    model.choose(.language)
    draw("keyboard-typing-key", KeyboardWindow(), size)
    // Caps Lock whose rule is off.
    model.selection = 0x39
    model.choose(.language)
    if let rule = app.rules.first(where: { $0.trigger == .keyboardShortcut(combo: KeyCombo(key: "keycode:79", modifiers: [])) }) {
        app.run(.setRuleEnabled(id: rule.id, enabled: false), quiet: true)
    }
    harness.pump()
    draw("keyboard-capslock-nothing", KeyboardWindow(), size)
    model.selection = 0x3A
    model.choose(.language)
    model.fullSize = true
    model.form = .iso
    draw("keyboard-full-size", KeyboardWindow(), NSSize(width: 1100, height: 760))
    draw("keyboard-full-size-narrow", KeyboardWindow(), NSSize(width: 640, height: 760))
    model.fullSize = false

    draw("keyboard-trigger-list", TriggerPicker(pick: { _ in }, record: {}), NSSize(width: 300, height: 380))
    app.keyRemaps.open()
    draw("keyboard-remaps-sheet", KeyRemapSheet(model: app.keyRemaps), NSSize(width: 660, height: 560))
    return 0
}

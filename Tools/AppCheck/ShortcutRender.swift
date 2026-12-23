import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Part of `AppCheck --render DIR`: draws the Shortcuts window (#113) into PNGs off screen, with made-up rules and settings
/// on the engine of fakes. Not part of the checks.
@MainActor
func renderShortcutsWindow(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    let model = app.shortcuts

    func add(_ name: String, _ trigger: Trigger, enabled: Bool = true, only: [String]? = nil, except: [String]? = nil) {
        app.run(.upsertRule(rule: Rule(name: name, enabled: enabled, trigger: trigger, onlyInApps: only, exceptApps: except,
                                       actions: [.hideFrontApp])), quiet: true)
    }
    add("Open the quick notes of the whole team", .keyboardShortcut(combo: KeyCombo(key: "space", modifiers: [.cmd])))
    add("Window to the right half", .keySequence(leader: KeyCombo(key: "w", modifiers: [.ctrl, .opt, .shift, .cmd]), keys: ["l"]),
        only: ["com.example.editor", "com.example.terminal"])
    add("Fill the screen", .keyboardShortcut(combo: KeyCombo(key: "f", modifiers: [.ctrl])))
    add("Lock the screen", .doublePress("command"), enabled: false)
    add("Paste as plain text", .chord("j", "k"), except: ["com.example.mail"])
    add("Pause the music", .typed(";pause"))
    add("Pause everything", .typed(";pause"))
    add("Sign a letter", .typed(";sig"))
    add("Open the team page", .keySequence(leader: KeyCombo(key: "keycode:105", modifiers: []), keys: ["t"]))
    add("Open the team calendar", .keySequence(leader: KeyCombo(key: "keycode:105", modifiers: []), keys: ["t", "c"]))
    add("Mute the microphone", .doublePress("keycode:105"))
    app.run(.saveSnippet(snippet: Snippet(name: "Signature", abbreviation: ";signature", text: "made up"), basedOn: nil), quiet: true)
    harness.fake.symbolicHotKeys = .dictionary([
        "237": .dictionary(["enabled": .number(1)]),
        "998": .dictionary(["enabled": .number(1), "value": .dictionary([
            "type": .text("standard"), "parameters": .array([.number(65535), .number(102), .number(1_048_576)])])]),
        "15": .dictionary(["enabled": .number(0), "value": .dictionary([
            "type": .text("standard"), "parameters": .array([.number(56), .number(28), .number(1_572_864)])])])
    ])
    model.open()

    func draw(_ name: String, _ size: NSSize, _ view: some View) {
        let content = view
            .environmentObject(app)
            .environmentObject(model)
            .environmentObject(app.editor.apps)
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
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(language)\(dark ? "-dark" : "").png"))
            print("drawn \(name)-\(language)\(dark ? "-dark" : "")")
        }
        window.contentView = nil
    }

    draw("shortcuts-window", NSSize(width: 760, height: 620), ShortcutsWindow())
    // At the smallest width, the rows that conflict.
    model.filter = .conflicts
    draw("shortcuts-conflicts", NSSize(width: 620, height: 700), ShortcutsWindow())
    model.filter = .dexterity
    draw("shortcuts-own", NSSize(width: 620, height: 620), ShortcutsWindow())
    model.filter = .macOS
    draw("shortcuts-macos", NSSize(width: 620, height: 1100), ShortcutsWindow())
    model.query = "zzz"
    draw("shortcuts-empty", NSSize(width: 620, height: 420), ShortcutsWindow())
    return 0
}

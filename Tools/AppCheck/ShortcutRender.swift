import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// `AppCheck --render DIR [shortcuts]`: draws the section Keyboard Shortcuts of the main window (#113, #180) into PNGs off screen,
/// with made-up rules and settings on the engine of fakes. Not part of the checks.
@MainActor
func renderShortcutsSection(into directory: String, dark: Bool) -> Int32 {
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
    // As long as the names of the app's own features get, a rule that waits and one in words.
    let rules = harness.fake.root.appendingPathComponent("rules/default.json")
    let outside = [Rule(name: "Tidy the desktop", trigger: .keyboardShortcut(combo: KeyCombo(key: "t", modifiers: [.ctrl, .opt])),
                        actions: [.runShell(command: "echo made up")])]
    if let data = try? Data(contentsOf: rules), var file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       let added = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(outside)) as? [Any] {
        file["rules"] = (file["rules"] as? [Any] ?? []) + added
        try? JSONSerialization.data(withJSONObject: file).write(to: rules)
        app.run(.reloadConfig, quiet: true)
    }
    app.mainWindow.windowOpened()
    app.mainWindow.showShortcuts()

    func draw(_ name: String, _ size: NSSize) {
        let content = MainWindow(window: app.mainWindow)
            .environmentObject(app)
            .environmentObject(app.editor)
            .environmentObject(app.editor.apps)
            .environmentObject(UpdaterModel())
            .environment(\.locale, Loc.locale)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        // Never ordered in: only a place for the views to be laid out and drawn.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        for _ in 0..<6 {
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

    let full = NSSize(width: 1230, height: 720), small = NSSize(width: MainWindow.minimumSize.width, height: MainWindow.minimumSize.height)
    func both(_ name: String) {
        draw("shortcuts-\(name)", full)
        draw("shortcuts-\(name)-small", small)
    }

    both("all")
    model.filter = .dexterity
    both("own")
    model.filter = .macOS
    both("macos")
    model.filter = .conflicts
    both("conflicts")
    draw("shortcuts-conflicts-tall", NSSize(width: MainWindow.minimumSize.width, height: 1500))
    model.filter = .all
    model.query = "zzz"
    both("empty")
    model.query = ""
    for rule in app.rules { app.run(.deleteRule(id: rule.id), quiet: true) }
    harness.pump(0.2)
    model.filter = .conflicts
    both("no-conflicts")
    return 0
}

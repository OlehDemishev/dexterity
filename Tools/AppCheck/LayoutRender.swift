import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Made-up layouts (#110): nothing is read from this Mac.
let madeUpLayouts = [KeyboardLayoutInfo(id: "com.example.layout.us", name: "U.S."),
                     KeyboardLayoutInfo(id: "com.example.layout.german", name: "German"),
                     KeyboardLayoutInfo(id: "com.example.layout.ukrainian", name: "Ukrainian"),
                     KeyboardLayoutInfo(id: "com.example.input.pinyin", name: "Pinyin – Simplified", composes: true)]

/// Part of `AppCheck --render DIR`: the rule editor with "a modifier pressed alone" and "Switch keyboard layout", and the
/// Settings section of the trigger, drawn off screen on the engine of fakes. Not part of the checks.
@MainActor
func renderLayoutViews(into directory: String, dark: Bool) -> Int32 {
    let harness = Harness()
    defer { harness.tearDown() }
    let language = Bundle.main.preferredLocalizations.first ?? "en"
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let app = harness.app
    harness.fake.keyboardLayouts = madeUpLayouts
    app.editor.refreshLayouts()

    func draw<V: View>(_ name: String, _ view: V, _ size: NSSize) {
        let content = view
            .environmentObject(app)
            .environmentObject(app.editor)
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
        guard let rep = pictureRep(size) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-\(language)\(dark ? "-dark" : "").png"))
            print("drawn \(name)-\(language)\(dark ? "-dark" : "")")
        }
        window.contentView = nil
    }

    /// Saves a rule with the right Command alone and this layout, and draws the editor with it.
    func editor(_ name: String, _ target: KeyboardLayoutTarget, width: CGFloat = 640) {
        let rule = Rule(name: "", trigger: .modifierTap(key: .rightCommand), actions: [.switchLayout(target: target)])
        app.run(.upsertRule(rule: rule), quiet: true)
        app.editor.selection = rule.id
        draw(name, RuleDetailView(ruleID: rule.id), NSSize(width: width, height: 900))
        app.run(.deleteRule(id: rule.id), quiet: true)
    }

    editor("layout-rule", .chosen(id: "com.example.layout.german"))
    // The narrowest the Rules window gets.
    editor("layout-rule-narrow", .chosen(id: "com.example.layout.german"), width: 480)
    editor("layout-composing", .chosen(id: "com.example.input.pinyin"))
    editor("layout-gone", .chosen(id: "com.example.layout.gone"))
    // A real id is longer than a name: at the narrowest it has the least room.
    editor("layout-gone-narrow", .chosen(id: "com.apple.keylayout.Ukrainian-PC"), width: 480)
    app.run(.upsertRule(rule: Rule(name: "Lock the screen", trigger: .doublePress("command"), actions: [.hideFrontApp])), quiet: true)
    editor("layout-double-press", .next)

    app.keyPresses.open()
    draw("layout-settings", Form { KeyPressSections(model: app.keyPresses) }.formStyle(.grouped), NSSize(width: 680, height: 900))

    // The module "Keyboard layouts" (#110): a list with an input method, a layout that is gone and an app listed twice.
    app.layoutSettings.setEnabled(true)
    app.layoutSettings.change {
        $0 = LayoutModuleSettings(apps: [AppLayout(app: "com.apple.TextEdit", layout: "com.example.layout.german"),
                                         AppLayout(app: "com.apple.Terminal", layout: "com.example.input.pinyin"),
                                         AppLayout(app: "com.apple.Safari", layout: "com.example.layout.gone"),
                                         AppLayout(app: "com.apple.TextEdit", layout: "com.example.layout.us")],
                                  otherApps: "com.example.layout.us", remember: true)
    }
    draw("layouts-per-app", Form { LayoutSettingsSections(model: app.layoutSettings) }.formStyle(.grouped),
         NSSize(width: 680, height: 1150))
    return 0
}

/// The picker of the action must not change a rule just by being shown (#110).
let layoutChecks: [Check] = [
    Check(name: "layouts: the settings of keyboard layouts per app are saved and read back, and saving does not switch the module on") { h in
        h.fake.keyboardLayouts = madeUpLayouts
        let model = h.app.layoutSettings
        model.load()
        h.expect(!model.state.enabled, "the module is on by itself")
        h.expect(model.state.layouts == madeUpLayouts, "the layouts were not listed")
        model.change { $0.apps = [AppLayout(app: "com.example.app", layout: "com.example.layout.german")] }
        h.expect(model.settings.apps.count == 1, "the list was not saved")
        h.expect(!model.state.enabled, "saving switched the module on")
        model.setEnabled(true)
        h.expect(model.state.enabled, "the switch did not switch the module on")
        model.change { $0.labelPlace = .middle; $0.labelSeconds = 2 }
        h.expect(model.settings.labelPlace == .middle && model.settings.labelSeconds == 2, "the label settings were not saved")
        model.setEnabled(false)
        h.expect(!model.state.enabled, "the module stayed on")
        h.expect(h.app.message == nil, "an error was shown: \(h.app.message ?? "")")
    },
    Check(name: "layouts: a rule naming a layout that is not switched on keeps it through the editor") { h in
        h.fake.keyboardLayouts = madeUpLayouts
        h.editor.refreshLayouts()
        h.expect(h.editor.layouts == madeUpLayouts, "the layouts were not listed: \(h.editor.layouts.count)")
        let action = Action.switchLayout(target: .chosen(id: "com.example.layout.gone"))
        let rule = Rule(name: "Gone", trigger: .modifierTap(key: .rightCommand), actions: [action])
        h.app.run(.upsertRule(rule: rule), quiet: true)
        h.editor.selection = rule.id

        // The real editor, laid out off screen: its picker is made with a choice that is not in the list.
        let view = RuleDetailView(ruleID: rule.id).environmentObject(h.app).environmentObject(h.editor)
            .environmentObject(h.editor.apps)
        let host = NSHostingView(rootView: view.frame(width: 640, height: 900))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 640, height: 900), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            h.pump()
        }
        h.expect(h.editor.state(rule.id) == .clean, "showing the editor changed the rule: \(h.editor.state(rule.id))")
        h.editor.update(rule.id) { $0.name = "Gone, renamed" }
        h.editor.save(rule.id)
        h.pump()
        window.contentView = nil
        let saved = h.app.rules.first { $0.id == rule.id }
        h.expect(saved?.name == "Gone, renamed", "the rule was not saved")
        h.expect(saved?.actions == [action], "the layout of the rule changed: \(String(describing: saved?.actions))")
    }
]

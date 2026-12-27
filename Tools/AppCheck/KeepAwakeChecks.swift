import AppKit
import DexterityCore
import DexterityEngine

/// Keep awake (#172): the menu's and Settings' model on the engine with a made-up Mac.
let keepAwakeChecks: [Check] = [
    Check(name: "keep awake: the module is switched on, a hold is set, said and let go") { h in
        let model = h.app.keepAwake
        model.load()
        h.expect(!model.state.enabled && h.app.status.keepAwake == nil, "the module is on by itself")
        model.change { $0.keepDisplayOn = true }
        h.expect(!model.state.enabled, "saving switched the module on")
        model.setEnabled(true)
        h.expect(model.state.enabled && h.app.status.keepAwake != nil, "the switch did not switch the module on")
        h.expect(h.fake.heldAssertions == 0, "something is held without a reason")
        model.hold(.hour)
        h.expect(h.fake.heldAssertions == 2, "system and display: \(h.fake.heldAssertions)")
        h.expect(h.app.status.keepAwake?.kind == .manual, "the status does not say it holds")
        let line = KeepAwakeModel.line(model.state, now: Date(), appName: { $0 })
        h.expect(line.contains("60"), "the minutes are not said: \(line)")
        let later = KeepAwakeModel.line(model.state, now: Date().addingTimeInterval(59.5 * 60), appName: { $0 })
        h.expect(later.contains("1") && !later.contains("60"), "the last minute: \(later)")
        model.release()
        h.expect(h.fake.heldAssertions == 0, "let go")
        h.expect(h.app.message == nil, "an error was shown: \(h.app.message ?? "")")
    },
    Check(name: "keep awake: the apps of the settings are saved once, and a running one is named in the menu only") { h in
        let model = h.app.keepAwake
        h.fake.runningApps = ["com.example.render"]
        model.setEnabled(true)
        model.addApp("com.example.render")
        model.addApp("com.example.render")
        h.expect(model.settings.whileApps == ["com.example.render"], "saved: \(model.settings.whileApps.count)")
        h.expect(model.state.reason == .app("com.example.render"), "the running app does not hold")
        let line = KeepAwakeModel.line(model.state, now: Date(), appName: { _ in "Render" })
        h.expect(line.contains("Render"), "the app's name is not said: \(line)")
        h.expect(h.app.status.keepAwake == KeepAwakeStatus(holds: true, kind: .app), "the status says more or less than the kind")
        model.setEnabled(false)
        h.expect(h.fake.heldAssertions == 0 && h.app.status.keepAwake == nil, "switched off it still holds")
    },
    Check(name: "keep awake: a change made before anything was shown keeps the other settings") { h in
        h.app.run(.saveKeepAwake(settings: KeepAwakeSettings(whileOnPower: true)))
        h.app.keepAwake.addApp("com.example.render")
        h.expect(h.app.keepAwake.settings == KeepAwakeSettings(whileOnPower: true, whileApps: ["com.example.render"]), "a setting was lost")
    },
    Check(name: "keep awake: the menu bar icon with its mark is a template image with a description") { h in
        let image = MenuBarGlyph.keepingAwake(symbol: "hand.tap")
        h.expect(image.isTemplate, "not a template")
        h.expect(image.size.width > 8 && image.size.height > 8, "empty: \(image.size)")
        h.expect((image.accessibilityDescription ?? "").count > 10, "no description")
    },
    Check(name: "keep awake: an action of a rule keeps its choice through the editor") { h in
        let rule = Rule(name: "Awake", trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [.cmd])),
                        actions: [.keepAwake(request: .quarterHour)])
        h.app.run(.upsertRule(rule: rule), quiet: true)
        h.editor.selection = rule.id
        h.editor.update(rule.id) { $0.name = "Awake, renamed" }
        h.editor.save(rule.id)
        h.expect(h.app.rules.first { $0.id == rule.id }?.actions == [.keepAwake(request: .quarterHour)], "the action changed")
        h.expect(h.app.waitingRules.isEmpty, "it waits for approval")
    }
]

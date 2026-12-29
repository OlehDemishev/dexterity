import AppKit
import SwiftUI
import DexterityCore
import DexterityEngine

/// Round 2 of the review of the Keyboard section (#149): each check fails without its fix. U and V click in the real dialog, in a
/// window far off screen.
private let rcmd: UInt32 = 0xE7
private let caps: UInt32 = 0x39
private let esc: UInt32 = 0x29

final class FreeWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
private func buttons(_ v: NSView) -> [NSButton] { (v as? NSButton).map { [$0] } ?? v.subviews.flatMap(buttons) }

/// The elements of a window as VoiceOver finds them. SwiftUI's own buttons are no NSButtons, and their elements answer the
/// accessibility methods without declaring the protocol, so they are asked as plain objects.
@MainActor private func elements(_ element: AnyObject, depth: Int = 0) -> [AnyObject] {
    guard depth < 40 else { return [] }
    let children = (element.accessibilityChildren?() ?? nil) ?? []
    return [element] + children.flatMap { elements($0 as AnyObject, depth: depth + 1) }
}
/// Every element of a window.
@MainActor func accessibilityElements(_ window: NSWindow) -> [AnyObject] { window.contentView.map { elements($0) } ?? [] }

@MainActor func shownButton(_ title: String, in window: NSWindow) -> AnyObject? {
    guard let content = window.contentView else { return nil }
    return elements(content).first { ($0.accessibilityRole?() ?? nil) == .button && ($0.accessibilityLabel?() ?? nil) == title }
}

let keyboardReviewChecks: [Check] = [
    Check(name: "keyboard review: S back from Runs an action to the other key it already is") { h in
        h.app.run(.saveKeyRemaps(remaps: [KeyRemap(fromUsage: rcmd, toUsage: esc)]), quiet: true)
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.pump()
        m.choose(.otherKey); h.pump()
        h.expect(m.choice == .otherKey && m.target == esc, "shown \(String(describing: m.choice)) unsaved \(m.isUnsaved(rcmd))")
        m.close()
    },
    Check(name: "keyboard review: T Put Caps Lock back drops an unsaved draft") { h in
        let m = h.openKeyboard()
        m.selection = caps
        m.choose(.language)
        m.choose(.action)
        h.add(m, .runShell, "long script")
        h.app.run(.setRuleEnabled(id: h.app.rules[0].id, enabled: false), quiet: true); h.pump()
        h.expect(m.isUnsaved(caps), "draft gone early")
        m.releaseCapsLock(); h.pump()
        h.expect(m.isUnsaved(caps) || m.confirmation != nil, "the typed command is dropped without a question")
        m.close()
    },
    Check(name: "keyboard review: U two questions in a row, in the real dialog") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.completeOpenApp(m); m.saveAction(); h.pump()
        h.add(m, .runShell, "x")
        let app = h.app
        let view = KeyboardKeysPage().environmentObject(app).environmentObject(m).environmentObject(m.editor).environmentObject(m.editor.apps)
        let w = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: 760, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        w.alphaValue = 0
        w.contentView = NSHostingView(rootView: view.frame(width: 760, height: 760))
        w.orderBack(nil)
        h.pump(0.5)
        m.choose(.asUsual); h.pump(1)
        print("   asked: \(String(describing: m.confirmation).prefix(40)) sheet \(w.attachedSheet != nil) at \(String(describing: w.attachedSheet?.frame.origin))")
        if let sheet = w.attachedSheet, let c = sheet.contentView {
            let bs = buttons(c); print("   buttons \(bs.map(\.title))")
            bs.first { $0.title == "Remove Action" }?.performClick(nil)
            h.pump(1.5)
            print("   after yes: confirmation \(String(describing: m.confirmation).prefix(40)) sheet \(w.attachedSheet != nil) rules \(app.rules.count) unsaved \(m.isUnsaved(rcmd))")
            h.expect(app.rules.isEmpty && m.confirmation == nil, "one yes did not do both; the edits are gone and the rule stays")
        } else { h.expect(false, "no sheet") }
        w.orderOut(nil); w.contentView = nil
        m.close()
    },
    Check(name: "keyboard review: V one question in the real dialog") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.completeOpenApp(m); m.saveAction(); h.pump()
        let app = h.app
        let view = KeyboardKeysPage().environmentObject(app).environmentObject(m).environmentObject(m.editor).environmentObject(m.editor.apps)
        let w = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: 760, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        w.alphaValue = 0
        w.contentView = NSHostingView(rootView: view.frame(width: 760, height: 760))
        w.orderBack(nil)
        h.pump(0.5)
        m.choose(.asUsual); h.pump(1)
        if let c = w.attachedSheet?.contentView {
            buttons(c).first { $0.title == "Remove Action" }?.performClick(nil)
            h.pump(1.5)
            h.expect(app.rules.isEmpty, "yes did nothing")
        } else { h.expect(false, "no sheet") }
        w.orderOut(nil); w.contentView = nil
        m.close()
    },
    Check(name: "keyboard review: W module off, Caps Lock without a rule") { h in
        let m = h.openKeyboard()
        m.selection = caps
        m.choose(.language)
        h.app.run(.deleteRule(id: h.app.rules[0].id), quiet: true)
        h.app.run(.setModuleEnabled(moduleID: "keyboard", enabled: false), quiet: true); h.pump()
        h.expect(!m.doesNothing(caps), "says '\(m.roleText(caps))' \(m.notes) while the module is off and Caps Lock is as usual")
        m.close()
    },
    Check(name: "keyboard review: X a rename makes a draft stale") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.completeOpenApp(m); m.saveAction(); h.pump()
        h.add(m, .runShell, "long script")
        var r = h.app.rules[0]; let fp = r.fingerprint.value; r.name = "New name"
        h.app.run(.upsertRule(rule: r, basedOn: fp), quiet: true); h.pump()
        h.expect(!m.draftIsStale, "a new name alone forces the typed command to be thrown away")
        m.close()
    },
    Check(name: "keyboard review: Y the module cannot be switched off when its file cannot be written") { h in
        _ = h.openKeyboard()
        h.app.run(.saveKeyRemaps(remaps: []), quiet: true)
        let dir = h.app.engine.store.modulesDirectory
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        let r = h.app.run(.setModuleEnabled(moduleID: "keyboard", enabled: false), quiet: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        h.pump()
        h.expect(h.app.modules.first { $0.id == "keyboard" }?.running == false, "still running after switching off: \(r)")
    },
    Check(name: "keyboard review: Z an unrelated broken remap: what the row says; put back") { h in
        h.fake.writeKeyboardSettings(["keyRemaps": #"[{"fromUsage":4,"toUsage":4},{"fromUsage":57,"toUsage":41}]"#])
        h.app.run(.reloadConfig, quiet: true)
        let m = h.openKeyboard()
        m.selection = caps
        h.expect(m.refusal(.language)?.contains("Another entry in Key Remaps") == true, "says \(m.refusal(.language) ?? "-")")
        m.close()
    },
    Check(name: "keyboard review: AA Cancel after picking a key") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.completeOpenApp(m); m.saveAction(); h.pump()
        m.choose(.otherKey); m.choose(target: esc)
        h.expect(m.confirmation != nil, "no question")
        m.cancelConfirmation(); h.pump()
        h.expect(m.choice == .action && m.actionDraft != nil, "after Cancel the window shows \(String(describing: m.choice)); the key still runs \(m.roleText(rcmd))")
        m.close()
    },
    Check(name: "keyboard review: BB an action over a named language rule that may run from outside") { h in
        let m = h.openKeyboard()
        h.app.run(.upsertRule(rule: Rule(name: "Lang", trigger: .modifierTap(key: .rightCommand), actions: [.switchLayout(target: .next)], allowExternalRun: true)), quiet: true); h.pump()
        m.selection = rcmd
        m.choose(.action); h.add(m, .runShell, "echo x"); m.saveAction(); h.pump()
        let r = h.app.rules[0]
        h.expect(!(r.allowExternalRun && m.confirmation == nil), "\(r.name) \(r.actions) external \(r.allowExternalRun), not asked")
        m.close()
    },
    Check(name: "keyboard review: CC F5 notes") { h in
        let m = h.openKeyboard()
        m.selection = 0x3E
        m.choose(.language)
        h.expect(!(m.notes.contains(.functionKeys) && m.notes.contains(.losesOwnFunction)), "\(m.notes) standard \(m.functionKeysStandard)")
        m.close()
    },
    Check(name: "keyboard review: DD a saved action replaced after a failed write keeps nothing") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.add(m, .runShell, "long script")
        m.choose(.language)
        let folder = h.app.engine.store.ruleFileURL("default").deletingLastPathComponent()
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        m.confirm(); h.pump()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        h.expect(m.error != nil && m.isUnsaved(rcmd) && m.choice == .action, "the actions are gone: \(m.error ?? "-")")
        m.close()
    },
    Check(name: "keyboard review: a question left open while the key changes writes nothing") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.completeOpenApp(m); m.saveAction(); h.pump()
        m.choose(.asUsual)
        var rule = h.app.rules[0]; let print = rule.fingerprint.value; rule.actions = [.runShell(command: "newer")]
        h.app.run(.upsertRule(rule: rule, basedOn: print), quiet: true); h.pump()
        m.confirm(); h.pump()
        h.expect(h.app.rules.map(\.actions) == [[.runShell(command: "newer")]] && m.error != nil, "removed what was not shown")
        m.close()
    },
    Check(name: "keyboard review: a typing key warns only for what is saved; a stale draft has one way out") { h in
        let m = h.openKeyboard()
        m.selection = 0x04
        m.choose(.otherKey)
        h.expect(m.notes == [.typingKeyChosen] && m.warnedNote == nil, "notes \(m.notes)")
        m.choose(target: esc)
        h.expect(m.warnedNote == .typingKey, "notes \(m.notes)")
        m.close()
    },
    Check(name: "keyboard: Save is in sight in the smallest window, however long the actions are") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action)
        for number in 1...3 { h.add(m, .runShell, "echo \(number)") }
        let view = KeyboardKeysPage().environmentObject(h.app).environmentObject(m).environmentObject(m.editor).environmentObject(m.editor.apps)
        let w = FreeWindow(contentRect: NSRect(x: -20000, y: -20000, width: 640, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        w.alphaValue = 0
        w.contentView = NSHostingView(rootView: view.frame(width: 640, height: 560))
        w.orderBack(nil)
        h.pump(0.5)
        // SwiftUI makes its elements only for an app that is being read.
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        h.pump(0.3)
        for title in ["Save", "Discard"] {
            guard let button = shownButton(title, in: w) else { h.expect(false, "no \(title)"); continue }
            let frame = button.accessibilityFrame?() ?? .zero
            h.expect(!frame.isEmpty && w.frame.contains(frame), "\(title) is out of sight: \(frame) in \(w.frame)")
        }
        h.expect(m.savingNote == "Not saved", "note \(m.savingNote ?? "-")")
        _ = shownButton("Save", in: w)?.accessibilityPerformPress?()
        h.pump(0.5)
        h.expect(h.app.rules.first?.actions.count == 3 && m.savingNote == nil, "Save did not save, or still says so")
        w.orderOut(nil); w.contentView = nil
        m.close()
    },
    Check(name: "keyboard review: a stale draft offers to start again, not to discard") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.add(m, .runShell, "mine")
        h.expect(m.offersDiscard, "no Discard for unsaved actions")
        h.app.run(.upsertRule(rule: Rule(name: "Other", trigger: .modifierTap(key: .rightCommand), actions: [.hideFrontApp])), quiet: true); h.pump()
        h.expect(m.draftIsStale && !m.offersDiscard, "Discard beside Start Again")
        m.close()
    },
    Check(name: "keyboard review: a confirmed Discard for another key leaves no draft") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.action); h.add(m, .runShell, "echo")
        m.choose(.otherKey)
        h.expect(m.isUnsaved(rcmd), "lost before the yes")
        m.confirm(); h.pump()
        h.expect(!m.isUnsaved(rcmd) && m.actionDraft == nil && m.choice == .otherKey, "the discarded draft stayed")
        m.close()
    },
    Check(name: "keyboard review: a yes counts in either order with the dialog's own closing") { h in
        let m = h.openKeyboard()
        defer { m.close() }
        m.selection = rcmd
        for closedFirst in [true, false] {
            m.choose(.action); h.completeOpenApp(m); m.saveAction(); h.pump()
            m.choose(.asUsual)
            guard let asked = m.confirmation else { return h.expect(false, "not asked") }
            // What the binding of the dialog does when it closes.
            func closes() { if m.confirmation != nil { m.cancelConfirmation() } }
            if closedFirst { closes() }
            m.confirm(asked); h.pump()
            if !closedFirst { closes() }
            h.expect(h.app.rules.isEmpty && m.confirmation == nil, "the yes was lost, dialog closed first: \(closedFirst)")
        }
    },
    Check(name: "keyboard review: a change from elsewhere ends the choosing of a key") { h in
        let m = h.openKeyboard()
        m.selection = rcmd
        m.choose(.otherKey)
        h.app.run(.upsertRule(rule: Rule(name: "", trigger: .modifierTap(key: .rightCommand), actions: [.switchLayout(target: .next)])), quiet: true)
        h.pump()
        h.expect(m.choice == .language, "shown \(String(describing: m.choice))")
        m.close()
    },
    Check(name: "keyboard review: a key set up elsewhere keeps the draft and warns of nothing") { h in
        let m = h.openKeyboard()
        m.selection = 0x04
        m.choose(.action); h.add(m, .runShell, "echo")
        h.app.run(.upsertRule(rule: Rule(name: "", enabled: false, trigger: .keyboardShortcut(combo: KeyCombo(key: "a", modifiers: [])),
                                         actions: [.hideFrontApp])), quiet: true)
        h.pump()
        h.expect(m.actionDraft != nil && m.isUnsaved(0x04), "the draft is gone")
        h.expect(m.choice == nil && m.notes.isEmpty, "choice \(String(describing: m.choice)) notes \(m.notes)")
        m.close()
    },
]

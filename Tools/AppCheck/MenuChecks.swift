import Foundation
import DexterityCore
import DexterityEngine

/// The menu in sections (#175): what needs attention, the remembered section, what the Keep Awake card offers.
private func allWell() -> EngineStatus {
    EngineStatus(accessibilityGranted: true, keyboardTapActive: true)
}

private func warnings(_ status: EngineStatus, modules: [ModuleInfo] = [], message: String? = nil, notice: String? = nil,
                      updaterFailure: String? = nil) -> [MenuWarning] {
    MenuWarning.list(status: status, modules: modules, message: message, notice: notice, updaterFailure: updaterFailure)
}

private func module(_ id: String, enabled: Bool) -> ModuleInfo {
    ModuleInfo(id: id, title: id, enabled: enabled, running: enabled, missingPermissions: [])
}

let menuChecks: [Check] = [
    Check(name: "menu: every warning alone needs attention, and is listed") { h in
        h.expect(warnings(allWell()).isEmpty, "all well, yet: \(warnings(allWell()))")
        let cases: [(String, (inout EngineStatus) -> Void, MenuWarning)] = [
            ("gesture check", { $0.rulesHeldByGestureCheck = true }, .gestureCheckHoldsRules),
            ("access", { $0.accessibilityGranted = false }, .accessMissing),
            ("keyboard", { $0.keyboardTapActive = false }, .keyboardNeedsAccess),
            ("remaps", { $0.keyRemapProblem = "p" }, .keyRemaps("p")),
            ("config", { $0.configError = "c" }, .configError("c")),
            ("unreadable", { $0.unreadableRules = ["u"] }, .unreadableRules(["u"])),
            ("rules", { $0.waitingRules = 2 }, .waitingRules(2)),
            ("snippets", { $0.waitingSnippets = 3 }, .waitingSnippets(3)),
            ("crash", { $0.crashReportPending = true }, .crashReport),
            ("keep awake", { $0.keepAwake = KeepAwakeStatus(holds: false, kind: .manual) }, .keepAwakeRefused)
        ]
        for (name, edit, expected) in cases {
            var status = allWell()
            edit(&status)
            h.expect(warnings(status) == [expected], "\(name): \(warnings(status))")
        }
        h.expect(warnings(allWell(), message: "m") == [.message("m")], "a message")
        h.expect(warnings(allWell(), updaterFailure: "f") == [.updatesFailed("f")], "an updater that did not start")
    },
    Check(name: "menu: a mode, a recording, Pause, a saved recording and an off keyboard module need nothing") { h in
        var status = allWell()
        status.variablesOn = 2
        status.recordingTouches = true
        status.paused = true
        status.keepAwake = KeepAwakeStatus(holds: true, kind: .manual)
        status.waitingSnippets = 0
        status.lastEvent = "x"
        h.expect(warnings(status).isEmpty, "\(warnings(status))")
        h.expect(warnings(status, message: "saved", notice: "saved").isEmpty, "a saved recording is a warning")
        h.expect(warnings(status, message: "failed", notice: "saved") == [.message("failed")], "a later failure is hidden")
        status.keyboardTapActive = false
        h.expect(warnings(status, modules: [module("keyboard", enabled: false)]).isEmpty, "the keyboard module is off")
        h.expect(warnings(status, modules: [module("keyboard", enabled: true)]) == [.keyboardNeedsAccess], "on, but no tap")
    },
    Check(name: "menu: the chosen section is remembered in the model, and a module that is off has none") { h in
        let menu = h.app.menu
        h.expect(menu.section == .now, "a new launch does not begin with Now")
        menu.section = .touches
        h.expect(h.app.menu.section == .touches && h.app.menu.shown(h.app.modules) == .touches, "not remembered")
        let off = [module("keyboard", enabled: true), module("trackpad", enabled: false)]
        h.expect(MenuSection.visible(off) == [.now, .keyboard], "\(MenuSection.visible(off))")
        h.expect(menu.shown(off) == .now, "a section of an off module is drawn")
        h.expect(menu.shown([]) == .touches, "the choice was lost")
    },
    Check(name: "menu: Keep Awake marks the length of the hold by hand and offers to end only that") { h in
        let model = h.app.keepAwake
        model.setEnabled(true)
        for duration in KeepAwakeDuration.allCases {
            model.hold(duration)
            h.expect(KeepAwakeChoice.marked(model.state, now: Date()) == duration, "\(duration) is not marked")
            h.expect(KeepAwakeChoice.offersEnd(model.state), "\(duration): no way to end it")
        }
        model.release()
        h.expect(KeepAwakeChoice.marked(model.state, now: Date()) == nil && !KeepAwakeChoice.offersEnd(model.state), "off")
        // After a restart the hold may not be known: nothing is marked, never a wrong one.
        let unknown = KeepAwakeState(enabled: true, reason: .manual(until: nil), holds: true)
        h.expect(KeepAwakeChoice.marked(unknown, now: Date()) == nil, "an unknown length is marked")
        let past = KeepAwakeState(enabled: true, hold: KeepAwakeHold(duration: .hour, until: Date().addingTimeInterval(-1)))
        h.expect(KeepAwakeChoice.marked(past, now: Date()) == nil, "a hold that is over is marked")
        h.fake.runningApps = ["com.example.render"]
        model.addApp("com.example.render")
        h.expect(model.state.holds, "the app does not hold")
        h.expect(!KeepAwakeChoice.offersEnd(model.state), "a rule is offered to be ended")
        h.expect(KeepAwakeChoice.marked(model.state, now: Date()) == nil, "a rule marks a length")
    },
    Check(name: "menu: a saved recording is told without a warning") { h in
        h.app.run(.startTouchRecording(label: nil))
        h.app.run(.stopTouchRecording, revealRecording: false)
        if let message = h.app.message {
            h.expect(h.app.noticeMessage == message || h.app.noticeMessage == nil, "another notice")
        }
    }
]

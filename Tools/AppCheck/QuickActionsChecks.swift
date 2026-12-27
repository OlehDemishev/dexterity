import AppKit
import Combine
import SwiftUI
import DexterityCore

/// Quick actions (#172): the menu's and Settings' model on the engine with a made-up Mac, and the question about the Trash with
/// a presenter that shows nothing. No script runs and nothing is ejected.
private final class FakeQuestion: TrashQuestionPresenting {
    private(set) var shown: [Int] = []
    private(set) var closes = 0
    var answer: ((Bool) -> Void)?

    func show(number: Int, answer: @escaping (Bool) -> Void) {
        shown.append(number)
        self.answer = answer
    }

    func close() { closes += 1 }
}

let quickActionsChecks: [Check] = [
    Check(name: "quick actions: off until switched on; the buttons are chosen and keep their order") { h in
        let model = h.app.quickActions
        h.expect(!model.state.enabled, "the module is on by itself")
        model.setEnabled(true)
        h.expect(model.state.enabled, "not switched on")
        h.expect(model.settings.shown == [.darkMode, .lockScreen, .displayOff, .ejectDisks, .emptyTrash], "\(model.settings.shown)")
        model.setShown(.lockScreen, false)
        model.setShown(.emptyTrash, false)
        model.setShown(.lockScreen, true)
        h.expect(model.settings.shown == [.darkMode, .lockScreen, .displayOff, .ejectDisks], "\(model.settings.shown)")
        h.expect([1, 2, 3, 4, 5].map(QuickActionsCard.columns) == [1, 2, 3, 2, 3], "columns")
        h.expect(h.app.message == nil, "an error: \(h.app.message ?? "")")
    },
    Check(name: "quick actions: one run at a time, and a failure stays until it is dismissed") { h in
        let model = h.app.quickActions
        model.perform(.darkMode)
        h.expect(model.state.running == [.darkMode], "not running: \(model.state.running)")
        h.resetCommands()
        model.perform(.darkMode)
        h.expect(h.commands.isEmpty && h.fake.quickScripts == [.toggleDarkMode], "started twice")
        h.fake.answerQuickScript(QuickScriptRun(status: 1, errorOutput: "Not authorised (-1743)"))
        h.pump(0.2)
        h.expect(model.state.running.isEmpty && model.state.notice == .notAllowed(.toggleDarkMode), "\(model.state)")
        model.dismissNotice()
        h.expect(model.state.notice == nil, "still there")

        h.fake.setVolumes([MountedVolume(path: "/Volumes/Stick", name: "Stick", isEjectable: true, devices: ["disk9"])],
                          inUse: ["/Volumes/Stick"])
        model.perform(.ejectDisks)
        for _ in 0..<250 where !model.state.running.isEmpty { h.pump(0.02) }
        h.pump(0.1)
        h.expect(model.state.notice == .notEjected(names: ["Stick"]), "\(String(describing: model.state.notice))")

        // What went well leaves by itself; a failure does not. Everything that was shown is written down: on a slow Mac the message
        // may be gone before the check looks.
        var said: [QuickNotice?] = []
        let watch = model.$state.map(\.notice).removeDuplicates().sink { said.append($0) }
        model.doneStays = 0.1
        h.pump(0.3)
        h.expect(said == [.notEjected(names: ["Stick"])], "a failure left by itself: \(said)")
        h.fake.setVolumes([])
        model.perform(.ejectDisks)
        for _ in 0..<250 where !(said.contains(.nothingToEject) && model.state.notice == nil) { h.pump(0.02) }
        h.expect(said.suffix(2) == [.nothingToEject, nil], "said: \(said)")
        watch.cancel()
        h.expect(model.state.notice == nil, "still there")
    },
    Check(name: "quick actions: one question about the Trash; a yes empties once and an old yes is refused") { h in
        let model = h.app.quickActions
        let question = FakeQuestion()
        model.presenter = question
        model.perform(.emptyTrash)
        model.perform(.emptyTrash)
        h.expect(question.shown == [1, 1], "asked: \(question.shown)")
        h.expect(h.fake.quickScripts.isEmpty, "emptied without a yes")
        let yes = question.answer
        yes?(true)
        h.expect(h.fake.quickScripts == [.emptyTrash] && question.closes == 1, "not emptied: \(h.fake.quickScripts)")
        h.fake.answerQuickScript(QuickScriptRun(status: 0))
        h.pump(0.2)
        yes?(true)
        h.pump(0.1)
        h.expect(h.fake.quickScripts.isEmpty, "a second yes emptied")
        h.expect(h.app.message != nil, "an old yes is not refused")
        h.app.message = nil
        model.perform(.emptyTrash)
        question.answer?(false)
        h.expect(question.shown.last == 2 && h.fake.quickScripts.isEmpty, "no emptied")
        model.perform(.emptyTrash)
        let late = question.answer
        h.app.setPaused(true)
        h.expect(question.closes == 3, "Pause left the question open: \(question.closes)")
        late?(true)
        h.pump(0.1)
        h.expect(h.fake.quickScripts.isEmpty, "a yes after Pause emptied")
        h.app.message = nil
    },
    Check(name: "quick actions: Return, Enter and a repeating key do not answer the question") { h in
        h.expect(TrashQuestionPanel.ignores(keyCode: 36, isRepeat: false), "Return")
        h.expect(TrashQuestionPanel.ignores(keyCode: 76, isRepeat: false), "Enter")
        h.expect(TrashQuestionPanel.ignores(keyCode: 49, isRepeat: true), "a held Space")
        h.expect(TrashQuestionPanel.ignores(keyCode: 49, isRepeat: false, isOwn: true), "a Space Dexterity presses itself")
        h.expect(!TrashQuestionPanel.ignores(keyCode: 49, isRepeat: false), "Space on a chosen button")
        // The view builds and takes room, and pressing nothing answers nothing.
        var answers = 0
        let host = NSHostingView(rootView: TrashQuestionView(cancel: { answers += 1 }, empty: { answers += 1 }))
        h.expect(host.fittingSize.width >= 400 && host.fittingSize.height > 60, "\(host.fittingSize)")
        h.expect(answers == 0, "answered by itself")
    }
]

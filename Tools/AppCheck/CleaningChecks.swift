import AppKit
import DexterityCore

/// The windows of the cleaning lock (#112), with the three things that would show or say anything replaced: nothing appears.
let cleaningChecks: [Check] = [
    Check(name: "cleaning: the windows follow the screens and close with the lock") { h in
        guard let screen = NSScreen.screens.first else { return }
        var left: CleaningProgress?
        var finished = 0
        var said: [String] = []
        let windows = CleaningWindows(read: { left }, finish: { finished += 1 })
        var screens = [screen, screen]
        windows.screens = { screens }
        windows.activeScreen = { screens.first }
        windows.present = { _ in true }
        windows.announce = { said.append($0) }

        let black = CleaningScreenInfo(screen: .black, locksPointer: true, duration: 120)
        h.expect(windows.handle(.open(black)), "the black windows did not open")
        h.expect(windows.panels.count == 2, "one window per screen, got \(windows.panels.count)")
        h.expect(windows.panels.allSatisfy { !$0.isVisible }, "a check must show nothing")
        h.expect(windows.content.timeLeft == "2:00", "the time at the start: \(windows.content.timeLeft)")
        left = CleaningProgress(session: 1, secondsLeft: 61.2, commandProgress: 0.5)
        windows.refresh()
        h.expect(windows.content.timeLeft == "1:02" && windows.content.commandProgress == 0.5, "the clock did not reach the view")
        screens = [screen]
        windows.screensChanged()
        h.expect(windows.panels.count == 1 && finished == 0, "a screen that went was not handled")
        screens = []
        windows.screensChanged()
        h.expect(finished == 1, "with no screen left the lock must end")
        _ = windows.handle(.closed)
        h.expect(windows.panels.isEmpty, "the windows did not close")
        h.expect(said.count == 2, "VoiceOver is told of the end also when the last screen went")

        h.expect(!windows.handle(.open(black)), "no screen, so nothing was shown")
        screens = [screen]
        let windowsBefore = said.count
        h.expect(windows.handle(.open(CleaningScreenInfo(screen: .sign, locksPointer: false, duration: 30))), "the sign did not open")
        h.expect(windows.panels.count == 1 && (windows.panels.first?.frame.width ?? 0) > 100, "the sign has no size")
        _ = windows.handle(.closed)
        h.expect(said.count == windowsBefore + 2, "VoiceOver is told at the start and at the end")

        windows.present = { _ in false }
        h.expect(!windows.handle(.open(black)), "a window that cannot be shown must be reported")
        h.expect(windows.panels.isEmpty, "nothing is left behind")
    },
]

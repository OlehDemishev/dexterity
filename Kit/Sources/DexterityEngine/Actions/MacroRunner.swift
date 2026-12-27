import Foundation
import DexterityCore

/// What was so when a rule with a macro was decided. A key press, a click or any stop between then and the start, and the
/// macro does not start.
struct MacroTicket: Equatable {
    var stops: Int
    var presses: Int
    var decidedAt: TimeInterval
}

/// The one owner that plays macros (#114, ADR-0061 part 2): one at a time, on a queue of its own, never on the actions
/// queue, main or the input thread. Keys and clicks are posted only here, each whole, under the lock that `stop` takes, so
/// nothing is posted after a stop and nothing stays down. Its waits are waits on a condition, ended at once by a stop.
/// Nothing of a macro is logged (ADR-0015).
final class MacroRunner {
    struct Environment {
        var now: () -> TimeInterval
        var frontApp: () -> String?
        /// Why nothing may be played now; nil: it may. Snapshots only, any thread.
        var blocked: () -> MacroStop?
    }

    struct Timing {
        var gap = MacroPlayer.stepGap
        var appWait = MacroPlayer.appWait
        /// How often a wait is looked into (the app in front, Secure Input, clicks).
        var poll: TimeInterval = 0.02
    }

    /// One playback. Read and written under the lock.
    final class Run {
        fileprivate var player: MacroPlayer
        fileprivate var clicks: MacroClickWatch
        fileprivate let origin: MacroOrigin
        fileprivate let pointer: CGPoint?
        fileprivate var finished = false

        fileprivate init(player: MacroPlayer, clicks: MacroClickWatch, origin: MacroOrigin, pointer: CGPoint?) {
            self.player = player
            self.clicks = clicks
            self.origin = origin
            self.pointer = pointer
        }
    }

    enum Start {
        case run(Run)
        /// Another macro is playing: nothing happens.
        case busy
        case refused(MacroStop)
    }

    /// A macro stopped before its end. Called once per stop of one that plays, from the thread that stopped it, under the
    /// lock: it must only hand the reason on.
    var onStopped: (MacroStop) -> Void = { _ in }

    private let system: MacroSystem
    private var environment: Environment
    private let timing: Timing
    private let condition = NSCondition()
    private let queue = DispatchQueue(label: "app.dexterity.macro", qos: .userInitiated, attributes: .concurrent)
    private var current: Run?
    private var stops = 0
    /// Why the last of `stops` came: what a macro that does not start because of it says.
    private var lastStop = MacroStop.rulesChanged
    private var presses = 0
    private var closed = false

    init(system: MacroSystem, environment: Environment, timing: Timing = Timing()) {
        self.system = system
        self.environment = environment
        self.timing = timing
    }

    private func locked<T>(_ body: () -> T) -> T {
        condition.lock()
        defer { condition.unlock() }
        return body()
    }

    var isPlaying: Bool { locked { current != nil } }

    func ticket() -> MacroTicket {
        locked { MacroTicket(stops: stops, presses: presses, decidedAt: environment.now()) }
    }

    /// The user pressed a key (not a repeat, not an up), or a click that Dexterity keeps back. Input thread.
    func userPressed() {
        locked {
            presses += 1
            stopCurrent(.userInput)
        }
    }

    /// Every end from outside comes here. Any thread; never waits for a pause, a window or the queue.
    func stop(_ reason: MacroStop) {
        locked {
            stops += 1
            lastStop = reason
            stopCurrent(reason)
        }
    }

    /// Quit: nothing is played any more.
    func close() {
        locked {
            closed = true
            stops += 1
            lastStop = .quit
            stopCurrent(.quit)
        }
    }

    /// Under the lock. The slot is free at once; the worker posts nothing more.
    private func stopCurrent(_ reason: MacroStop) {
        guard let run = current else { return }
        current = nil
        run.player.stop(reason)
        onStopped(reason)
        condition.broadcast()
    }

    /// Takes the one slot for this macro, if nothing says otherwise. Posts nothing: `play` does.
    func begin(_ macro: Macro, ticket: MacroTicket) -> Start {
        let pointer = macro.origin == .pointer ? system.pointer() : nil
        let glance = look()
        return locked {
            guard !closed else { return .refused(.quit) }
            guard current == nil else { return .busy }
            if let reason = glance.blocked { return .refused(reason) }
            let now = environment.now()
            // Something happened since the rule was decided: a key, a stop, or a click well after it (the click that ran
            // the rule may be counted a moment late).
            guard ticket.presses == presses, glance.secondsSinceClick >= now - ticket.decidedAt - MacroClickWatch.margin
            else { return .refused(.userInput) }
            guard ticket.stops == stops else { return .refused(lastStop) }
            let run = Run(player: MacroPlayer(macro, gap: timing.gap, appWait: timing.appWait),
                          clicks: MacroClickWatch(count: glance.clicks, now: now), origin: macro.origin,
                          pointer: pointer)
            current = run
            return .run(run)
        }
    }

    /// Plays on a queue of its own. `finished` is called only if the macro got to its end.
    func play(_ run: Run, finished: @escaping () -> Void) {
        queue.async { [self] in
            while let wait = step(run) {
                guard wait > 0 else { continue }
                condition.lock()
                if current === run { condition.wait(until: Date(timeIntervalSinceNow: min(wait, timing.poll))) }
                condition.unlock()
            }
            if locked({ run.finished }) { finished() }
        }
    }

    /// One turn of the player: how long to wait before the next, or nil when the macro is over. Tests call it themselves.
    func step(_ run: Run) -> TimeInterval? {
        let glance = look()
        condition.lock()
        guard current === run, mayGoOn(run, glance) else {
            condition.unlock()
            return nil
        }
        let command = run.player.next(now: environment.now(), front: environment.frontApp())
        switch command {
        case .wait(let seconds):
            condition.unlock()
            return seconds
        case .finished:
            run.finished = true
            current = nil
            condition.unlock()
            return nil
        case .stopped(let reason):
            stops += 1
            lastStop = reason
            stopCurrent(reason)
            condition.unlock()
            return nil
        case .press(let combo, _):
            let posted = system.press(combo)
            if !posted { stopCurrent(.cannotPost) }
            condition.unlock()
            return posted ? 0 : nil
        case .click(let click):
            // Asking the window takes time: not under the lock.
            condition.unlock()
            return post(click, of: run) ? 0 : nil
        }
    }

    /// Everything that is asked before anything is posted and at every turn. NOT under the lock: asking the system can take
    /// a moment, and the input thread takes the lock at every key of the user's.
    private struct Glance {
        var blocked: MacroStop?
        var clicks: Int
        var secondsSinceClick: TimeInterval
    }

    private func look() -> Glance {
        Glance(blocked: environment.blocked(), clicks: system.clickCount(), secondsSinceClick: system.secondsSinceClick())
    }

    /// Under the lock.
    private func mayGoOn(_ run: Run, _ glance: Glance) -> Bool {
        if let reason = glance.blocked {
            stopCurrent(reason)
            return false
        }
        if run.clicks.userClicked(count: glance.clicks, secondsSince: glance.secondsSinceClick, now: environment.now()) {
            stopCurrent(.userInput)
            return false
        }
        return true
    }

    private func post(_ click: MacroClick, of run: Run) -> Bool {
        // Before the window is asked, which takes time: the place belongs to this app's window and to no other's.
        let front = environment.frontApp()
        let origin: CGPoint?
        switch run.origin {
        case .screen: origin = .zero
        case .pointer: origin = run.pointer
        case .window: origin = front.flatMap { system.windowOrigin(bundleID: $0) }
        }
        let screens = system.screens()
        let glance = look()
        return locked {
            // Stopped, or something changed while the window was asked.
            guard current === run, mayGoOn(run, glance) else { return false }
            guard MacroPlayer.accepts(app: click.app, front: environment.frontApp()),
                  run.origin != .window || front == environment.frontApp() else {
                stopCurrent(.otherApp)
                return false
            }
            guard let origin else {
                stopCurrent(run.origin == .window ? .noWindow : .cannotPost)
                return false
            }
            guard let point = MacroPlace.point(click, origin: origin, screens: screens) else {
                stopCurrent(.offScreen)
                return false
            }
            let downs = system.click(click.button, at: point, count: click.count)
            guard downs > 0 else {
                stopCurrent(.cannotPost)
                return false
            }
            run.clicks.posted(downs, at: environment.now())
            return true
        }
    }
}

import CoreGraphics
import DexterityCore
import Foundation

/// Corners and edges as triggers, on the input thread: the listener and one timer.
final class ScreenEdgeController {
    private var rest = ScreenRest()
    /// Input thread only.
    var restTime = ScreenEdges.restTime
    private var timer: InputTimer?
    private var lastWheel = -1.0
    private var screens: [CGRect] = []
    private var screensRead = -1.0
    private let listener: PointerListening
    private let now: () -> TimeInterval
    /// Whether a rule may run now (not paused, not Dexterity's own window, not an excluded app).
    private let mayRun: (PointerEvent) -> Bool
    private let fire: (Trigger) -> Void

    init(listener: PointerListening, now: @escaping () -> TimeInterval, mayRun: @escaping (PointerEvent) -> Bool,
         fire: @escaping (Trigger) -> Void) {
        (self.listener, self.now, self.mayRun, self.fire) = (listener, now, mayRun, fire)
        listener.onEvent = { [weak self] event in self?.handle(event) }
    }

    func start() -> Bool { listener.start(on: CFRunLoopGetCurrent()) }

    func end() {
        rest.cancel()
        schedule()
    }

    func stop() {
        end()
        listener.stop()
    }

    private func handle(_ event: PointerEvent) {
        let time = now()
        // Screens change rarely; asked at most once a second, not at every move.
        if time - screensRead >= 1 {
            screens = listener.screens
            screensRead = time
        }
        let place = ScreenEdges.place(x: event.x, y: event.y, screens: screens)
        switch event.kind {
        case .moved:
            let before = rest.place
            rest.moved(to: place, at: time, restTime: restTime)
            if rest.place != before {
                if !mayRun(event) { rest.cancel() }
                schedule()
            }
        case .pressed:
            rest.cancel()
            schedule()
        case .wheel(let up):
            guard let place, mayRun(event), time - lastWheel >= 0.3 else { return }
            lastWheel = time
            fire(.screenEdge(place: place, action: up ? .wheelUp : .wheelDown))
        }
    }

    private func schedule() {
        timer?.cancel()
        timer = nil
        guard let deadline = rest.deadline else { return }
        timer = InputTimer(after: deadline - now()) { [weak self] in
            guard let self, let place = self.rest.timeUp(at: max(self.now(), deadline)) else { return }
            self.fire(.screenEdge(place: place, action: .rest))
        }
    }
}

import DexterityCore
import Foundation

/// Runs `MouseButtonMachine` on the input thread: the events of the tap and one timer.
final class MouseButtonController {
    private var machine = MouseButtonMachine()
    private var timer: InputTimer?
    private let tap: ButtonTapping
    private let now: () -> TimeInterval
    /// The presses a rule can run for now; empty: the button is the app's.
    private let wanted: (ButtonEvent) -> Set<MousePress>
    private let fire: (Trigger) -> Void

    init(tap: ButtonTapping, now: @escaping () -> TimeInterval, wanted: @escaping (ButtonEvent) -> Set<MousePress>,
         fire: @escaping (Trigger) -> Void) {
        (self.tap, self.now, self.wanted, self.fire) = (tap, now, wanted, fire)
        tap.onEvent = { [weak self] event in self?.handle(event) ?? false }
    }

    func start() -> Bool { tap.start(on: CFRunLoopGetCurrent()) }

    /// Nothing under way is run. A kept press whose button is still down keeps its release only while the tap lives.
    func end() {
        machine.end()
        schedule()
    }

    func stop() {
        end()
        tap.stop()
    }

    private func handle(_ event: ButtonEvent) -> Bool {
        let result = event.isDown
            ? machine.down(button: event.button, held: event.held, wanted: wanted(event), x: event.x, y: event.y, at: now())
            : machine.up(button: event.button, x: event.x, y: event.y, at: now())
        perform(result.outputs)
        schedule()
        return result.swallow
    }

    private func schedule() {
        timer?.cancel()
        timer = nil
        guard let deadline = machine.deadline else { return }
        timer = InputTimer(after: deadline - now()) { [weak self] in
            guard let self else { return }
            // The timer may be a moment early by the other clock: never wait for it again.
            self.perform(self.machine.timeUp(at: max(self.now(), deadline), pointer: self.tap.pointer))
            self.schedule()
        }
    }

    private func perform(_ outputs: [MouseButtonMachine.Output]) {
        for output in outputs {
            switch output {
            case .click(let button): tap.click(button: button)
            case .fire(let button, let press, let held):
                fire(.mouseButton(button: button, press: press, modifiers: held.isEmpty ? nil : ModifierKeys(Array(held))))
            }
        }
    }
}

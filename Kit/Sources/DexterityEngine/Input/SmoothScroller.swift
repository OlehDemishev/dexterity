import DexterityCore
import Foundation

/// Runs a glide on the input thread. It ends at a button press, when the pointer moves away, when another app comes to the
/// front, and never later than `SmoothScroll.longest` after the last step (ADR-0067 point 4).
final class SmoothScroller {
    private var glide = SmoothScroll()
    private var timer: InputTimer?
    private var held: Set<KeyModifier> = []
    private var start = (x: 0.0, y: 0.0)
    private var app: String?
    private let tap: ScrollTapping
    private let now: () -> TimeInterval
    /// The app in front, or nil when nothing may be posted any more (paused, asleep).
    private let front: () -> String?

    init(tap: ScrollTapping, now: @escaping () -> TimeInterval, front: @escaping () -> String?) {
        (self.tap, self.now, self.front) = (tap, now, front)
    }

    func add(x: Double, y: Double, held: Set<KeyModifier>) {
        if !glide.isMoving { app = front() }
        self.held = held
        start = tap.pointer
        glide.add(x: x, y: y, at: now())
        if timer == nil { schedule() }
    }

    func end() {
        glide.end()
        timer?.cancel()
        timer = nil
    }

    private func schedule() {
        timer = InputTimer(after: SmoothScroll.tick) { [weak self] in self?.tick() }
    }

    private func tick() {
        timer = nil
        let pointer = tap.pointer
        guard let app, front() == app, abs(pointer.x - start.x) < 40, abs(pointer.y - start.y) < 40 else { return end() }
        let step = glide.step(at: now())
        if step.x != 0 || step.y != 0 { tap.post(x: step.x, y: step.y, held: held) }
        if glide.isMoving { schedule() }
    }
}

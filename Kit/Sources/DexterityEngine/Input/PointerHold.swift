import CoreGraphics
import Foundation
import DexterityCore

/// Keeps the pointer where it is while a slide runs (#65, ADR-0036). Called on the slider's pointer queue
/// only. `live` uses the real pointer; tests pass a fake, so they never touch it.
protocol PointerHolding: AnyObject {
    func hold()
    /// Called again and again (`LevelSlider.Timing.watchdogInterval`) while held. A hold that is not kept
    /// must end by itself: nobody releases it after a crash.
    func keep()
    /// Must be safe to call any number of times, held or not.
    func release()
}

/// Never touches the pointer. The default outside `EngineDependencies.live`.
final class NoPointerHold: PointerHolding {
    func hold() {}
    func keep() {}
    func release() {}
}

/// Puts the pointer back where it is, again and again. After a warp, macOS ignores the movements of every
/// pointing device for the event source's suppression interval; the next warp comes before that is over,
/// so the pointer stays. Nothing is called per event, no event tap, no permission.
///
/// Measured with a real finger and another app in front (macOS 27.3): the pointer moved 1 pt in 2.2 s.
/// `CGAssociateMouseAndMouseCursorPosition(false)`, the obvious call, holds it only for the app in front,
/// which Dexterity never is: 474 and 722 pt.
///
/// A crash or a stuck queue frees the pointer after `lasts`, without anybody's help.
final class WarpPointerHold: PointerHolding {
    /// How long one warp holds the pointer, in seconds.
    static let lasts: TimeInterval = 0.25

    /// The window server, as far as this needs it. Tests pass fakes.
    struct System {
        var position: () -> CGPoint?
        var warp: (CGPoint) -> Void
        /// How long movements are ignored after the warps that follow. Keys keep working meanwhile.
        var ignoreMovements: (TimeInterval) -> Void
        /// Everything as macOS has it by default.
        var restoreDefaults: () -> Void

        static func live() -> System {
            let source = CGEventSource(stateID: .combinedSessionState)
            let state = CGEventSuppressionState.eventSuppressionStateSuppressionInterval
            let usualInterval = source?.localEventsSuppressionInterval ?? WarpPointerHold.lasts
            let usualFilter = source?.getLocalEventsFilterDuringSuppressionState(state) ?? []
            return System(
                position: { CGEvent(source: nil)?.location },
                warp: { point in
                    let error = CGWarpMouseCursorPosition(point)
                    if error != .success { dexLog("Dexterity: could not hold the pointer: \(error.rawValue)") }
                },
                ignoreMovements: { seconds in
                    source?.localEventsSuppressionInterval = seconds
                    source?.setLocalEventsFilterDuringSuppressionState(
                        [.permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: state)
                },
                restoreDefaults: {
                    source?.localEventsSuppressionInterval = usualInterval
                    source?.setLocalEventsFilterDuringSuppressionState(usualFilter, state: state)
                }
            )
        }
    }

    private lazy var system = makeSystem()
    private let makeSystem: () -> System
    /// Where the pointer is held, or nil.
    private var place: CGPoint?

    init(system makeSystem: @escaping () -> System = System.live) {
        self.makeSystem = makeSystem
    }

    func hold() {
        guard place == nil, let position = system.position() else { return }
        place = position
        system.ignoreMovements(Self.lasts)
        system.warp(position)
    }

    func keep() {
        guard let place else { return }
        system.warp(place)
    }

    func release() {
        guard let place else { return }
        self.place = nil
        // Only another warp ends what the last one started: one that ignores nothing.
        system.ignoreMovements(0)
        system.warp(place)
        system.restoreDefaults()
    }
}

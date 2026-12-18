import Foundation

/// How a trigger recording ended (#5). The rule editor (#6, ADR-0017) records a trigger by asking the
/// engine for the next gesture or key combo instead of making the user pick it from a list.
///
/// Privacy (ADR-0015): `.recorded(.keyboardShortcut)` is a key press. It goes only to the caller that
/// started the recording, never into status, logs or files.
public enum TriggerRecordingOutcome: Codable, Hashable, Sendable {
    case recorded(Trigger)
    /// Cancelled by the caller, by plain Esc, by a new recording, or because the engine or every
    /// input module stopped.
    case cancelled
    case timedOut
}

public enum TriggerRecording {
    /// How long the engine waits for a trigger before giving up.
    public static let defaultTimeout: TimeInterval = 10

    /// Plain Esc, without modifiers, cancels a recording instead of being recorded.
    public static let cancelKey = KeyCombo(key: "escape", modifiers: [])

    /// What the trackpad arms while recording. Normally it arms only triggers that have rules
    /// (ADR-0005); while recording, every trigger a rule could use, so the user can record a new one.
    ///
    /// Left out on purpose: one-finger taps and two-finger swipes. They are a click and a scroll; the
    /// user's hand on the trackpad would record them by accident before making the gesture they meant.
    /// Double taps are left out too (#55, ADR-0039): armed, every recorded tap would wait for a second one. So are
    /// holds (#57, ADR-0043): a hand that rests while the user gets ready for the gesture would record one.
    /// A recorded tap is made a double tap in the rule editor; its list offers all of them
    /// (`TriggerCatalog.listedTrackpadTriggers`).
    public static let recordableTrackpadTriggers: Set<Trigger> = {
        var triggers = Set<Trigger>()
        for fingers in 2...5 {
            triggers.insert(.trackpadTap(fingers: fingers))
            for direction in PinchDirection.allCases {
                triggers.insert(.trackpadPinch(fingers: fingers, direction: direction))
            }
        }
        // Diagonals too (#58): while recording, a swipe of 3-5 fingers is judged in eight directions, so a
        // swipe near 45° may record nothing (ADR-0041's dead band) instead of a straight one.
        for fingers in 3...5 {
            for direction in SwipeDirection.everyDirection {
                triggers.insert(.trackpadSwipe(fingers: fingers, direction: direction))
            }
        }
        // A fresh touch on an edge that slides along it (#65): deliberate, unlike a one-finger tap. Recorded
        // when it begins; nothing follows it while recording.
        for edge in TrackpadEdge.allCases {
            triggers.insert(.trackpadEdgeSlide(edge: edge))
        }
        // Two fingers that land on an edge and swipe in (#58): only from a fresh touch on the strip, which a
        // scroll in the middle of the trackpad never is.
        for edge in SwipeEdge.allCases {
            triggers.insert(.trackpadEdgeSwipe(edge: edge))
        }
        // Rotations with 2-5 fingers (#59): fingers that turn in place, which a scroll, a swipe or a pinch does
        // not (ADR-0042). Two fingers included: a rotation needs a turn of 25° with the centre nearly still.
        for fingers in 2...5 {
            for direction in RotateDirection.allCases {
                triggers.insert(.trackpadRotate(fingers: fingers, direction: direction))
            }
        }
        // Taps beside 1-3 resting fingers (#57): the resting fingers must rest first and the other finger tap
        // beside them, which no other gesture does; armed, they change how nothing else is decided (ADR-0043).
        for resting in TipTapSettings.restingCounts {
            for side in TipTapSide.allCases {
                triggers.insert(.trackpadTipTap(resting: resting, side: side))
            }
        }
        return triggers
    }()
}

/// Who owns the current trigger recording. Thread-safe: the input thread (a gesture, a key) and the
/// main thread (cancel, timeout, a new recording, stop) race to finish a recording, and exactly one
/// of them must win. Every transition happens under one lock (ADR-0006: short, never blocks on I/O).
///
/// `idle → recording(id)` on `begin`; `recording(id) → closing(id)` for the one caller of `claim`
/// that wins; `closing(id) → idle` on `close(id)`, once the modules are back to normal.
///
/// The winner leaves its outcome in the slot; the main thread reports it with `takeOutcome`, which
/// hands it out once. A claim on the input thread queues a `takeOutcome` on main, but main may get
/// there first (a new recording, cancel, stop): whoever takes it reports it, the other finds nothing.
/// So an outcome is reported exactly once, and always before the next recording begins.
public final class TriggerRecordingSlot: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case recording(UInt64)
        /// Finished, but the modules may still be armed for recording. Nothing is recorded or fired
        /// from the trackpad until `close`.
        case closing(UInt64)
    }

    private let lock = NSLock()
    private var current: State = .idle
    private var lastID: UInt64 = 0
    private var pending: (id: UInt64, outcome: TriggerRecordingOutcome)?

    public init() {}

    public var state: State {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// Starts a recording and returns its id. Claim the previous one first if it must be reported.
    public func begin() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        lastID += 1
        current = .recording(lastID)
        return lastID
    }

    /// Finishes the recording in progress, or only recording `id` if given, with `outcome`. Returns the
    /// id of the recording this caller finished, or nil if there was none or another caller won.
    @discardableResult
    public func claim(_ id: UInt64? = nil, outcome: TriggerRecordingOutcome) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        guard case .recording(let active) = current, id == nil || id == active else { return nil }
        current = .closing(active)
        pending = (active, outcome)
        return active
    }

    /// The outcome of a finished recording that nobody has reported yet. Returns it once.
    public func takeOutcome() -> (id: UInt64, outcome: TriggerRecordingOutcome)? {
        lock.lock()
        defer { lock.unlock() }
        defer { pending = nil }
        return pending
    }

    /// The modules are back to normal after recording `id`. Ignored if a newer recording has begun.
    public func close(_ id: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        if current == .closing(id) { current = .idle }
    }
}

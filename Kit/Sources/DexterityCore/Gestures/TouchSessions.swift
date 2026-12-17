import Foundation

/// One touch session per device (#53): each device has its own `GestureArbiter`, so two trackpads used
/// at once never mix their fingers, and a device that goes away takes its session with it.
///
/// - Frames name their device (`TouchFrame.device`). A frame of a device that is not in `devices` is
///   dropped: it is a late frame of a device that is gone, and must not start a session that never lifts.
/// - Frames without a device (recordings made before #53, tests) share one session of their own.
/// - `configure` and `reset` apply to every session; a session mid-touch stays silent until its own
///   fingers lift (GestureArbiter rule 4).
///
/// Not thread-safe: call it from the input thread only (ADR-0006).
public final class TouchSessions {
    public private(set) var devices: [Int: TouchDevice] = [:]
    private var arbiters: [Int: GestureArbiter] = [:]
    private let unnamed: GestureArbiter
    private var activeTriggers: Set<Trigger> = []
    private var settings: GestureSettings

    public init(settings: GestureSettings) {
        self.settings = settings
        unnamed = GestureArbiter(settings: settings)
    }

    /// Arms every session, those of devices that appear later too, for exactly these triggers (ADR-0005).
    public func configure(activeTriggers: Set<Trigger>, settings: GestureSettings) {
        self.activeTriggers = activeTriggers
        self.settings = settings
        unnamed.configure(activeTriggers: activeTriggers, settings: settings)
        arbiters.values.forEach { $0.configure(activeTriggers: activeTriggers, settings: settings) }
    }

    /// Forgets every touch in progress, e.g. when the device streams restart and lifts may have been lost.
    public func reset() {
        unnamed.reset()
        arbiters.values.forEach { $0.reset() }
    }

    /// The devices present now. A new one gets a fresh session; one that is gone loses its session,
    /// so fingers it had down never fire; the others keep theirs, mid-touch or not.
    public func setDevices(_ list: [TouchDevice]) {
        let present = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for id in arbiters.keys where present[id] == nil {
            arbiters[id] = nil
        }
        for id in present.keys where arbiters[id] == nil {
            let arbiter = GestureArbiter(settings: settings)
            arbiter.configure(activeTriggers: activeTriggers, settings: settings)
            arbiters[id] = arbiter
        }
        devices = present
    }

    /// Feeds a frame to its device's session. Returns the triggers that fired.
    public func process(_ frame: TouchFrame) -> [Trigger] {
        guard let id = frame.device else { return unnamed.process(frame) }
        return arbiters[id]?.process(frame) ?? []
    }

    /// The device a frame came from, if it is present.
    public func device(_ id: Int?) -> TouchDevice? {
        id.flatMap { devices[$0] }
    }
}

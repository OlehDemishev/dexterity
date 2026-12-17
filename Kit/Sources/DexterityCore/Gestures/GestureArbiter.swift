import Foundation

/// Runs recognizers in parallel and decides whose gesture it was (ADR-0005).
///
/// Rules:
/// 1. Only recognizers for triggers that have enabled rules exist (`configure(activeTriggers:)`).
///    No rule for a 3-finger tap → no 3-finger tap recognizer → nothing waits for it.
///    A tap recognizer is armed for a finger count if any rule uses it, with or without a zone, and
///    reports the zone as precisely as the most precise of those rules needs (#19).
/// 2. The first recognizer to reach `.recognized` wins the session; all others fail until the lift.
///    On a tie within one frame, the lower `priority` wins.
/// 3. A session ends when all fingers lift. Recognizers that decide on lift (tap) decide then.
/// 4. Reconfiguring while fingers are down makes the arbiter silent until they all lift. Swipes and
///    pinches are recognized mid-movement; without this, the rest of the same movement would start a
///    fresh session with the new recognizers and could fire a second trigger (trigger recording, #5).
/// 5. A stale first frame starts the session over (#4). After the trackpad has been idle, the first
///    frame of a touch can carry an old timestamp: the next frame, with the same fingers in the same
///    places, comes minutes later. A tap would then look minutes long and be lost. So when a session has
///    exactly one frame and the next frame with fingers comes more than `staleFirstFrameGap` later, or
///    earlier at all (a clock that goes backwards makes the first timestamp just as useless), the
///    session starts over at that frame. Never with two or more frames: fingers
///    resting through a Bluetooth dropout also leave a gap, and restarting then could turn the lift into
///    a tap, and a 4-finger tap may quit an app. A decided session is never started over either. The rule
///    lives here, so live input, trigger recording and replayed recordings behave the same.
///
/// Not thread-safe: call it from the input thread only (ADR-0006).
public final class GestureArbiter {
    public private(set) var recognizers: [GestureRecognizer] = []
    public private(set) var settings: GestureSettings
    private var sessionActive = false
    private var sessionDecided = false
    /// The last frame had fingers on the trackpad.
    private var fingersDown = false
    /// Reconfigured mid-gesture: ignore frames until all fingers lift (rule 4).
    private var waitingForLift = false
    /// Frames with fingers in the current session, counted up to 2: only "exactly one" matters (rule 5).
    private var sessionFrames = 0
    /// Timestamp of the session's first frame.
    private var sessionStart: Double = 0

    /// Rule 5: a second frame this much later than the first means the first one was stale.
    /// While fingers are down the trackpad sends a frame every ~15 ms, even when they rest, so a real
    /// touch never leaves a second-long gap after its first frame unless the device dropped out. One
    /// second is far above that and above the longest tap the settings allow (0.6 s), so a real tap
    /// is never shortened into one; the owner's recording had a gap of 940.669 s.
    public static let staleFirstFrameGap: Double = 1.0

    public init(settings: GestureSettings) {
        self.settings = settings
    }

    /// Rebuild recognizers for the triggers that have rules.
    public func configure(activeTriggers: Set<Trigger>, settings: GestureSettings) {
        self.settings = settings
        // Fingers → how precisely the tap's zone is needed: the most precise zone any rule uses (#19).
        var taps: [Int: TapZone.Precision] = [:]
        var swipes: [Int: Set<SwipeDirection>] = [:]
        var pinches: [Int: Set<PinchDirection>] = [:]
        for trigger in activeTriggers {
            switch trigger {
            case .trackpadTap(let fingers, let zone):
                taps[fingers] = max(taps[fingers] ?? .none, zone?.precision ?? .none)
            case .trackpadSwipe(let fingers, let direction):
                swipes[fingers, default: []].insert(direction)
            case .trackpadPinch(let fingers, let direction):
                pinches[fingers, default: []].insert(direction)
            case .keyboardShortcut:
                break
            }
        }
        var built: [GestureRecognizer] = []
        built += taps.keys.sorted().map { TapRecognizer(fingers: $0, zonePrecision: taps[$0] ?? .none, settings: settings) }
        built += swipes.keys.sorted().map { SwipeRecognizer(fingers: $0, directions: swipes[$0] ?? [], settings: settings) }
        built += pinches.keys.sorted().map { PinchRecognizer(fingers: $0, directions: pinches[$0] ?? [], settings: settings) }
        install(built)
    }

    /// Arms exactly these recognizers. `configure` builds them from triggers; tests may pass their own.
    func install(_ built: [GestureRecognizer]) {
        recognizers = built.sorted { $0.priority < $1.priority }
        sessionActive = false
        sessionDecided = false
        sessionFrames = 0
        if fingersDown { waitingForLift = true }
    }

    /// Forget the current touch session, e.g. when the device stream restarts and the last lift may
    /// have been missed.
    public func reset() {
        sessionActive = false
        sessionDecided = false
        sessionFrames = 0
        fingersDown = false
        waitingForLift = false
    }

    /// Feed one frame. Returns the triggers that fired on this frame (zero or one today).
    public func process(_ frame: TouchFrame) -> [Trigger] {
        fingersDown = !frame.touches.isEmpty
        if waitingForLift {
            if !fingersDown { waitingForLift = false }
            return []
        }
        if frame.touches.isEmpty {
            guard sessionActive else { return [] }
            sessionActive = false
            if sessionDecided { return [] }
            for recognizer in recognizers where recognizer.state == .possible {
                recognizer.end(at: frame.timestamp)
            }
            return firstRecognized()
        }

        if !sessionActive {
            sessionActive = true
            sessionDecided = false
            startSession(at: frame)
        } else if sessionFrames == 1, !sessionDecided,
                  frame.timestamp - sessionStart > Self.staleFirstFrameGap || frame.timestamp < sessionStart {
            // Rule 5: the only frame so far was stale; this one is where the touch really starts.
            startSession(at: frame)
        } else {
            sessionFrames = min(sessionFrames + 1, 2)
        }
        guard !sessionDecided else { return [] }
        for recognizer in recognizers where recognizer.state == .possible {
            recognizer.update(with: frame)
        }
        let fired = firstRecognized()
        if !fired.isEmpty { sessionDecided = true }
        return fired
    }

    private func startSession(at frame: TouchFrame) {
        sessionFrames = 1
        sessionStart = frame.timestamp
        recognizers.forEach { $0.begin(at: frame) }
    }

    private func firstRecognized() -> [Trigger] {
        for recognizer in recognizers {
            if case .recognized(let trigger) = recognizer.state {
                return [trigger]
            }
        }
        return []
    }
}

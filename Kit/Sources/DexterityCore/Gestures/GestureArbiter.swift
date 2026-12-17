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
///    places, comes minutes later. A tap would then look minutes long and be lost. So when the second
///    frame with fingers comes more than `staleFirstFrameGap` after the first, and every finger of the
///    first is still there and has not moved, the session starts over at the second. At most once per
///    touch and never later: fingers resting through a Bluetooth dropout also leave a gap, and
///    restarting then could turn the lift into a tap, and a 4-finger tap may quit an app.
/// 6. If time goes backwards during a touch, its length is unknown: nothing fires until all fingers lift.
///    A long rest could otherwise look like a short tap.
/// 7. Continuous gestures (ADR-0036). When a continuous recognizer reaches `began`, `shouldBegin` is asked
///    once. No: that recognizer fails and the session goes on as if it had not been armed. Yes: it wins the
///    session (rule 2) and the arbiter emits `began`, then `changed` on every frame with fingers (a resting
///    finger too: it is the heartbeat), then `ended` exactly once: on the lift, when the recognizer stops
///    (a second finger), when time goes backwards, or on `reset`, a reconfiguration (`configure`,
///    `install`) or the arbiter being dropped by `TouchSessions` (a device that is gone).
/// Rules 5 and 6 live here, so live input, trigger recording and replayed recordings behave the same.
///
/// Not thread-safe: call it from the input thread only (ADR-0006).
public final class GestureArbiter {
    public private(set) var recognizers: [GestureRecognizer] = []
    public private(set) var settings: GestureSettings
    /// The device this session reads, if known. A Magic Mouse never arms edge slides (#63).
    public let device: TouchDevice?
    /// The continuous gesture under way, with the trigger it began as (rule 7).
    private var continuing: (recognizer: ContinuousGestureRecognizer, trigger: Trigger)?
    private var sessionActive = false
    private var sessionDecided = false
    /// The last frame had fingers on the trackpad.
    private var fingersDown = false
    /// Reconfigured mid-gesture: ignore frames until all fingers lift (rule 4).
    private var waitingForLift = false
    /// The session's first frame while it is the only one; nil from the second frame on (rule 5).
    private var onlyFrame: TouchFrame?
    /// Timestamp of the session's latest frame (rule 6).
    private var lastTimestamp: Double = 0

    /// Rule 5: a second frame this much later than the first means the first one was stale.
    /// While fingers are down the trackpad sends a frame every ~15 ms, even when they rest, so a real
    /// touch never leaves a second-long gap after its first frame unless the device dropped out. One
    /// second is far above that and above the longest tap the settings allow (0.6 s), so a real tap
    /// is never shortened into one; the owner's recording had a gap of 940.669 s.
    public static let staleFirstFrameGap: Double = 1.0

    public init(settings: GestureSettings, device: TouchDevice? = nil) {
        self.settings = settings
        self.device = device
    }

    /// Whether this session's device can have edge slides: not a Magic Mouse (#63).
    private var armsEdges: Bool { device?.kind != .magicMouse }

    /// Rebuild recognizers for the triggers that have rules. Ends a continuous gesture under way (rule 7).
    @discardableResult
    public func configure(activeTriggers: Set<Trigger>, settings: GestureSettings) -> [GestureEvent] {
        self.settings = settings
        // Fingers → how precisely the tap's zone is needed: the most precise zone any rule uses (#19).
        var taps: [Int: TapZone.Precision] = [:]
        var swipes: [Int: Set<SwipeDirection>] = [:]
        var pinches: [Int: Set<PinchDirection>] = [:]
        var edges: Set<TrackpadEdge> = []
        for trigger in activeTriggers {
            switch trigger {
            case .trackpadTap(let fingers, let zone):
                taps[fingers] = max(taps[fingers] ?? .none, zone?.precision ?? .none)
            case .trackpadSwipe(let fingers, let direction):
                swipes[fingers, default: []].insert(direction)
            case .trackpadPinch(let fingers, let direction):
                pinches[fingers, default: []].insert(direction)
            case .trackpadEdgeSlide(let edge):
                edges.insert(edge)
            case .keyboardShortcut:
                break
            }
        }
        var built: [GestureRecognizer] = []
        if !edges.isEmpty, armsEdges {
            built.append(EdgeSlideRecognizer(edges: edges, device: device, settings: settings))
        }
        built += taps.keys.sorted().map { TapRecognizer(fingers: $0, zonePrecision: taps[$0] ?? .none, settings: settings) }
        built += swipes.keys.sorted().map { SwipeRecognizer(fingers: $0, directions: swipes[$0] ?? [], settings: settings) }
        built += pinches.keys.sorted().map { PinchRecognizer(fingers: $0, directions: pinches[$0] ?? [], settings: settings) }
        return install(built)
    }

    /// Arms exactly these recognizers. `configure` builds them from triggers; tests may pass their own.
    @discardableResult
    func install(_ built: [GestureRecognizer]) -> [GestureEvent] {
        let ended = endContinuing()
        recognizers = built.sorted { $0.priority < $1.priority }
        sessionActive = false
        sessionDecided = false
        onlyFrame = nil
        if fingersDown { waitingForLift = true }
        return ended
    }

    /// Forget the current touch session, e.g. when the device stream restarts and the last lift may
    /// have been missed. Ends a continuous gesture under way.
    @discardableResult
    public func reset() -> [GestureEvent] {
        let ended = endContinuing()
        sessionActive = false
        sessionDecided = false
        onlyFrame = nil
        fingersDown = false
        waitingForLift = false
        return ended
    }

    /// The arbiter is about to be dropped (its device is gone): ends a continuous gesture under way.
    public func close() -> [GestureEvent] {
        reset()
    }

    /// A continuous gesture is under way.
    public var isContinuing: Bool { continuing != nil }

    private func endContinuing() -> [GestureEvent] {
        guard let active = continuing else { return [] }
        continuing = nil
        active.recognizer.refuse()
        return [.ended(active.trigger)]
    }

    /// Feed one frame. Returns the triggers that fired on this frame (zero or one today); a continuous
    /// gesture counts once, when it begins (every one may begin). Recordings and tests use this.
    public func process(_ frame: TouchFrame) -> [Trigger] {
        processEvents(frame).compactMap { event in
            switch event {
            case .fired(let trigger), .began(let trigger): return trigger
            case .changed, .ended: return nil
            }
        }
    }

    /// Feed one frame. `shouldBegin` is asked once when a continuous gesture would begin (rule 7).
    public func processEvents(_ frame: TouchFrame, shouldBegin: (Trigger) -> Bool = { _ in true }) -> [GestureEvent] {
        fingersDown = !frame.touches.isEmpty
        if waitingForLift {
            if !fingersDown { waitingForLift = false }
            return []
        }
        if frame.touches.isEmpty {
            guard sessionActive else { return [] }
            sessionActive = false
            if continuing != nil { return endContinuing() }
            if sessionDecided || frame.timestamp < lastTimestamp { return [] }
            for recognizer in recognizers where recognizer.state == .possible {
                recognizer.end(at: frame.timestamp)
            }
            return firstRecognized().map { [.fired($0)] } ?? []
        }

        if !sessionActive {
            sessionActive = true
            sessionDecided = false
            onlyFrame = frame
            recognizers.forEach { $0.begin(at: frame) }
        } else {
            if frame.timestamp < lastTimestamp {
                sessionDecided = true // rule 6
                if continuing != nil {
                    lastTimestamp = frame.timestamp
                    return endContinuing()
                }
            } else if !sessionDecided, let first = onlyFrame, isStale(first, before: frame) {
                recognizers.forEach { $0.begin(at: frame) } // rule 5
            }
            onlyFrame = nil
        }
        lastTimestamp = frame.timestamp
        if let active = continuing {
            active.recognizer.update(with: frame)
            guard case .began = active.recognizer.state else { return endContinuing() }
            return [.changed(active.trigger, progress: active.recognizer.progress)]
        }
        guard !sessionDecided else { return [] }
        for recognizer in recognizers where recognizer.state == .possible {
            recognizer.update(with: frame)
        }
        // In priority order: the first recognized gesture fires; the first continuous one that may begin, begins.
        for recognizer in recognizers {
            switch recognizer.state {
            case .recognized(let trigger):
                sessionDecided = true
                return [.fired(trigger)]
            case .began(let trigger):
                guard let continuous = recognizer as? ContinuousGestureRecognizer else { continue }
                guard shouldBegin(trigger) else {
                    continuous.refuse()
                    continue
                }
                sessionDecided = true
                continuing = (continuous, trigger)
                return [.began(trigger)]
            case .possible, .failed:
                continue
            }
        }
        return []
    }

    /// Rule 5: `next` comes much later than `first`, yet every finger of `first` is where it was. More
    /// fingers may have landed; a lifted or moved one means the time in between was real.
    private func isStale(_ first: TouchFrame, before next: TouchFrame) -> Bool {
        guard next.timestamp - first.timestamp > Self.staleFirstFrameGap else { return false }
        return first.touches.allSatisfy { old in
            next.touches.contains { new in
                let dx = new.x - old.x, dy = new.y - old.y
                return new.id == old.id && (dx * dx + dy * dy).squareRoot() <= settings.tapMaxMovement
            }
        }
    }

    private func firstRecognized() -> Trigger? {
        for recognizer in recognizers {
            if case .recognized(let trigger) = recognizer.state {
                return trigger
            }
        }
        return nil
    }
}

/// What a touch session reports on a frame (ADR-0036).
public enum GestureEvent: Equatable, Sendable {
    /// A discrete gesture was recognized.
    case fired(Trigger)
    /// A continuous gesture began; `shouldBegin` said yes.
    case began(Trigger)
    /// A frame of a continuous gesture: its travel since the start (`ContinuousGestureRecognizer.progress`).
    case changed(Trigger, progress: Double)
    /// The continuous gesture is over. Exactly once after every `began`.
    case ended(Trigger)
}

import Foundation

/// The touch visualizer's own look at the frames (#54, ADR-0037). Exists only while the visualizer is open.
///
/// It runs a second set of touch sessions, armed with every gesture a rule could use (taps zoned to the
/// quarter), fed with the same frames as the trackpad's real sessions. It never decides anything: what
/// fires and what runs is still the real sessions' and the engine's business, and nothing here calls back
/// into them. From the two it tells, per touch session, what happened:
///
/// - the real session fired a gesture (or began a slide): `TouchVerdict.handled`, with what the engine did;
/// - only the check recognized one: `.unarmed` (no rule armed it; the engine says why on main);
/// - neither: `.nothing`, with the reasons the check's recognizers gave when they failed (`GestureMiss`).
///   The reasons are the recognizers' own, with the user's settings; nothing here repeats a threshold.
///   Ordinary pointing (one finger far from the edge strips) gets no verdict at all (`isOrdinaryPointing`).
///
/// Session numbers go on from `sessionsBefore`: the trackpad module passes the count of the check before,
/// so a number names one touch for the life of the process, across sleep and module restarts.
///
/// Not thread-safe: the input thread only, like `TouchSessions` (ADR-0006).
public final class TouchDiagnostics {
    /// Every trigger a rule can use (`TriggerRecording.recordableTrackpadTriggers`), taps zoned to the quarter
    /// so a tap is reported with the zone it landed in.
    public static let checkedTriggers: Set<Trigger> = {
        var triggers = TriggerRecording.recordableTrackpadTriggers
        for case .trackpadTap(let fingers, _) in TriggerRecording.recordableTrackpadTriggers {
            triggers.insert(.trackpadTap(fingers: fingers, zone: .topLeft))
        }
        return triggers
    }()

    /// What the trackpad's real session did on a frame, as the trackpad module saw it.
    public struct Real: Sendable {
        /// A discrete gesture fired, or a slide began, with what the engine did.
        public var fired: (trigger: Trigger, outcome: FireOutcome)?
        /// A slide would have begun, but the engine said no: why.
        public var refused: (trigger: Trigger, outcome: FireOutcome)?

        public init(fired: (trigger: Trigger, outcome: FireOutcome)? = nil, refused: (trigger: Trigger, outcome: FireOutcome)? = nil) {
            self.fired = fired
            self.refused = refused
        }

        public static let none = Real()
    }

    private struct Session {
        var number = 0
        var touching = false
        var fingers = 0
        var fired: (trigger: Trigger, outcome: FireOutcome)?
        var refused: (trigger: Trigger, outcome: FireOutcome)?
        var checked: Trigger?
        /// The check was reconfigured while fingers were down: it sat this session out.
        var interrupted = false
    }

    private let check: TouchSessions
    private var settings: GestureSettings
    private var armed: Set<GestureKind> = []
    private var sessions: [Int: Session] = [:]
    /// The number of the last touch session; numbers never repeat (see the type's notes).
    public private(set) var sessionCount: Int
    private var latest: SessionVerdict?

    public init(settings: GestureSettings, sessionsBefore: Int = 0) {
        self.settings = settings
        sessionCount = sessionsBefore
        check = TouchSessions(settings: settings)
        check.configure(activeTriggers: Self.checkedTriggers, settings: settings)
    }

    /// The gestures the real sessions are armed for, to tell which reasons matter most. A change of the
    /// settings re-arms the check; a session under way then has no reasons.
    public func configure(realTriggers: Set<Trigger>, settings: GestureSettings) {
        armed = Set(realTriggers.compactMap(GestureKind.init))
        guard settings != self.settings else { return }
        self.settings = settings
        check.configure(activeTriggers: Self.checkedTriggers, settings: settings)
        for key in sessions.keys where sessions[key]?.touching == true {
            sessions[key]?.interrupted = true
        }
    }

    /// The devices present, as the real sessions have them. When a device goes with fingers on it, returns
    /// an update without fingers (and without a device), so nothing stays frozen on the screen; nil otherwise.
    @discardableResult
    public func setDevices(_ list: [TouchDevice]) -> TouchVisualizerUpdate? {
        check.setDevices(list)
        let present = Set(list.map(\.id))
        let gone = sessions.filter { $0.key != Self.unnamed && !present.contains($0.key) }
        sessions = sessions.filter { gone[$0.key] == nil }
        // An idle device that goes must not take the fingers on another one off the screen.
        guard gone.values.contains(where: \.touching) else { return nil }
        return TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: []), device: nil, session: sessionCount,
                                     touching: false, fingers: 0, latest: latest)
    }

    /// The key of frames without a device.
    private static let unnamed = -1

    /// Looks at one frame after the real session processed it. `real` is what the real session did with it.
    public func observe(_ frame: TouchFrame, real: Real) -> TouchVisualizerUpdate {
        let key = frame.device ?? Self.unnamed
        var session = sessions[key] ?? Session()
        if !frame.touches.isEmpty && !session.touching {
            sessionCount += 1
            session = Session(number: sessionCount, touching: true)
        }
        session.fingers = max(session.fingers, frame.touches.count)
        // The real session fires once per session; its verdict is published once, below.
        var firedNow = false
        if session.fired == nil, let fired = real.fired {
            session.fired = fired
            firedNow = true
        }
        if let refused = real.refused { session.refused = refused }

        // The check's own verdict; it never asks anyone whether a slide may begin.
        let checked = check.processEvents(frame) { _ in true }
        if session.checked == nil {
            for event in checked {
                switch event {
                case .fired(let trigger), .began(let trigger): session.checked = trigger
                case .changed, .ended: continue
                }
            }
        }

        if firedNow, let fired = session.fired, session.touching {
            publish(session, handled(fired, checked: session.checked))
        }
        if frame.touches.isEmpty && session.touching {
            session.touching = false
            if session.fired == nil, let verdict = verdict(of: session, device: frame.device) {
                publish(session, verdict)
            }
        }
        sessions[key] = session
        return TouchVisualizerUpdate(frame: frame, device: check.device(frame.device), session: session.number,
                                     touching: session.touching, fingers: session.fingers, latest: latest)
    }

    private func publish(_ session: Session, _ verdict: TouchVerdict) {
        guard latest?.session != session.number || latest?.verdict != verdict else { return }
        latest = SessionVerdict(session: session.number, fingers: session.fingers, verdict: verdict)
    }

    /// What the real session fired. "No rule" is left for the rules to explain on main (`.unarmed`): a tap
    /// fires for every zone once any rule uses its finger count, so its rule may be off or wait, and the
    /// check knows the quarter it landed in, for a rule of a quarter.
    private func handled(_ fired: (trigger: Trigger, outcome: FireOutcome), checked: Trigger?) -> TouchVerdict {
        guard fired.outcome == .noRule else { return .handled(fired.trigger, fired.outcome) }
        if let checked, Self.chain(of: checked).contains(fired.trigger) { return .unarmed(checked, nil) }
        return .unarmed(fired.trigger, nil)
    }

    /// A trigger and the less specific ones a rule for it may use (a quarter, its part, the whole trackpad).
    static func chain(of trigger: Trigger) -> [Trigger] {
        var result: [Trigger] = []
        var next: Trigger? = trigger
        while let current = next {
            result.append(current)
            next = current.lessSpecific
        }
        return result
    }

    /// At the lift, when the real session fired nothing. Nil for ordinary pointing: nothing to say.
    private func verdict(of session: Session, device: Int?) -> TouchVerdict? {
        if let refused = session.refused { return .handled(refused.trigger, refused.outcome) }
        if let checked = session.checked { return .unarmed(checked, nil) }
        let misses = session.interrupted ? [] : check.recognizers(of: device).compactMap { recognizer -> RecognizerMiss? in
            guard let kind = recognizer.kind, let miss = recognizer.miss else { return nil }
            return RecognizerMiss(kind: kind, miss: miss)
        }
        let relevant = Self.relevantMisses(misses, fingers: session.fingers, armed: armed)
        if Self.isOrdinaryPointing(fingers: session.fingers, misses: relevant) { return nil }
        return .nothing(fingers: session.fingers, misses: relevant)
    }

    /// A one-finger touch that only failed to be an edge slide because it landed far from the edge strips:
    /// more than twice the strip's width from the edge (any landing outside the strip when the device's size
    /// is unknown). That is the pointer moving, clicking or scrolling as always, and gets no verdict: it
    /// would push the explanation of the last gesture away. A finger near or in a strip still gets one.
    public static func isOrdinaryPointing(fingers: Int, misses: [RecognizerMiss]) -> Bool {
        guard fingers == 1 else { return false }
        return misses.allSatisfy { entry in
            guard case .edgeOutsideStrip(let distance, let strip) = entry.miss else { return false }
            guard let distance, let strip else { return true }
            return distance > 2 * strip
        }
    }

    /// Which reasons to show for a touch with `fingers` fingers at most, and in which order. Those of
    /// gestures made with that many fingers (another count failed for a reason anyone can see), the
    /// gestures that have rules first. With none of those, the reasons of the gestures that have rules.
    public static func relevantMisses(_ misses: [RecognizerMiss], fingers: Int, armed: Set<GestureKind>) -> [RecognizerMiss] {
        func sorted(_ list: [RecognizerMiss]) -> [RecognizerMiss] {
            list.sorted { a, b in
                let aa = armed.contains(a.kind), ba = armed.contains(b.kind)
                if aa != ba { return aa }
                return a.kind.order < b.kind.order
            }
        }
        let sameCount = misses.filter { $0.kind.fingers == fingers }
        if !sameCount.isEmpty { return sorted(sameCount) }
        return sorted(misses.filter { armed.contains($0.kind) })
    }
}

/// The verdict of one touch session (#54).
public struct SessionVerdict: Hashable, Sendable {
    /// Counts touch sessions since the visualizer opened.
    public var session: Int
    public var fingers: Int
    public var verdict: TouchVerdict

    public init(session: Int, fingers: Int, verdict: TouchVerdict) {
        self.session = session
        self.fingers = fingers
        self.verdict = verdict
    }
}

/// What the touch visualizer draws and says after a frame (#54). The newest one wins: older ones are
/// dropped on the way to the screen (`LatestValueMailbox`), so it carries the latest verdict, not only
/// the one of this frame.
public struct TouchVisualizerUpdate: Hashable, Sendable {
    /// The newest frame: where the fingers are.
    public var frame: TouchFrame
    /// The device that sent it, if known.
    public var device: TouchDevice?
    /// The touch session the frame belongs to (0 before the first touch).
    public var session: Int
    /// Fingers are down.
    public var touching: Bool
    /// The most fingers down at once in this session so far.
    public var fingers: Int
    /// The newest verdict: of this session if it is decided, else of the one before.
    public var latest: SessionVerdict?

    public init(frame: TouchFrame, device: TouchDevice?, session: Int, touching: Bool, fingers: Int, latest: SessionVerdict?) {
        self.frame = frame
        self.device = device
        self.session = session
        self.touching = touching
        self.fingers = fingers
        self.latest = latest
    }
}

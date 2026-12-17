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
    private var sessionCount = 0
    private var latest: SessionVerdict?

    public init(settings: GestureSettings) {
        self.settings = settings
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

    /// The devices present, as the real sessions have them.
    public func setDevices(_ list: [TouchDevice]) {
        check.setDevices(list)
        let present = Set(list.map(\.id))
        sessions = sessions.filter { $0.key == Self.unnamed || present.contains($0.key) }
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
        if session.fired == nil, let fired = real.fired { session.fired = fired }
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

        if let fired = session.fired, session.touching {
            publish(session, .handled(fired.trigger, fired.outcome))
        }
        if frame.touches.isEmpty && session.touching {
            session.touching = false
            if session.fired == nil {
                publish(session, verdict(of: session, device: frame.device))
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

    /// At the lift, when the real session fired nothing.
    private func verdict(of session: Session, device: Int?) -> TouchVerdict {
        if let refused = session.refused { return .handled(refused.trigger, refused.outcome) }
        if let checked = session.checked { return .unarmed(checked, nil) }
        if session.interrupted { return .nothing(fingers: session.fingers, misses: []) }
        let misses = check.recognizers(of: device).compactMap { recognizer -> RecognizerMiss? in
            guard let kind = recognizer.kind, let miss = recognizer.miss else { return nil }
            return RecognizerMiss(kind: kind, miss: miss)
        }
        return .nothing(fingers: session.fingers, misses: Self.relevantMisses(misses, fingers: session.fingers, armed: armed))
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

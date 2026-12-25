import Foundation

/// The touch visualizer's own look at the frames (#54, ADR-0037). Exists only while the visualizer is open.
///
/// It runs a second set of touch sessions, armed with every gesture a rule could use (taps zoned to the
/// quarter, or to the corners and edges when a rule uses those), fed with the same frames as the trackpad's
/// real sessions. One-finger taps are checked only when a rule uses them, so ordinary pointing stays quiet;
/// double taps are never checked (the check has no timer): a tap that waits for a second one in the real
/// session gets its verdict when it fires (`Real.late`) or as the double tap of the next touch (#55). It never decides anything: what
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
    /// Every trigger a rule can use (`TriggerRecording.recordableTrackpadTriggers`) but double taps, taps zoned
    /// to the quarter so a tap is reported with the zone it landed in.
    public static let checkedTriggers: Set<Trigger> = checkedTriggers(for: [])

    /// `checkedTriggers`, and for the rules in `real`: one-finger taps if a rule uses a one-finger tap or
    /// double tap; taps zoned to the corners and edges if a rule uses one of those zones; swipes in from an
    /// edge only as `real` has them (#58): a two-finger scroll that lands on another edge is no news; diagonal
    /// swipes only for the finger counts `real` has a diagonal for; rotations (both ways) only for the finger counts
    /// `real` has a rotation for (#59); holds and taps beside resting fingers (both sides) only for the counts
    /// `real` has one for (#57).
    public static func checkedTriggers(for real: Set<Trigger>) -> Set<Trigger> {
        let border = real.contains { $0.tapZone?.precision == .border }
        var fingers: Set<Int> = []
        for trigger in TriggerRecording.recordableTrackpadTriggers {
            if case .trackpadTap(let n, _) = trigger { fingers.insert(n) }
        }
        for trigger in real {
            switch trigger {
            case .trackpadTap(1, _), .trackpadDoubleTap(1, _): fingers.insert(1)
            default: continue
            }
        }
        // A diagonal armed for a finger count splits that count's circle into eight (ADR-0041), which changes
        // what its straight swipes are: the check arms diagonals only for the counts `real` has one for, so
        // it sees a swipe exactly as the real session does.
        var diagonalFingers: Set<Int> = []
        for trigger in real {
            if case .trackpadSwipe(let n, let direction) = trigger, direction.isDiagonal { diagonalFingers.insert(n) }
        }
        // An armed rotation can win a touch that would otherwise be a pinch, a swipe or a tap of its finger count
        // (ADR-0042): the check arms exactly the rotations the real session has, direction included, so that it
        // explains pinches and swipes as the real session decides them. A turn the other way is let go there
        // (`otherDirection`) and a pinch or a swipe may follow; armed both ways, the check would take the turn.
        // An armed hold wins a touch whose fingers rest before they swipe, pinch or turn, and a tap beside resting
        // fingers wins the rest of its touch (ADR-0043): the check arms exactly those the real session has, the
        // side of a tap included, so it explains a resting hand exactly as the real session decides it.
        var restCounts: Set<Int> = []
        for trigger in real {
            if case .trackpadHold(let n) = trigger { restCounts.insert(n) }
        }
        var triggers = TriggerRecording.recordableTrackpadTriggers.filter {
            switch $0 {
            case .trackpadDoubleTap, .trackpadEdgeSwipe, .trackpadRotate, .trackpadTipTap: return false
            case .trackpadSwipe(let n, let direction): return !direction.isDiagonal || diagonalFingers.contains(n)
            default: return true
            }
        }
        for trigger in real {
            switch trigger {
            // A slide only as `real` has it (#84, ADR-0044), as rotations: armed for every count it would take the
            // touches the real session gives to a swipe.
            case .trackpadEdgeSwipe, .trackpadRotate, .trackpadTipTap, .trackpadSlide, .trackpadTurn, .trackpadSpread,
                 .trackpadShape:
                triggers.insert(trigger)
            default: continue
            }
        }
        for n in restCounts { triggers.insert(.trackpadHold(fingers: n)) }
        for n in fingers {
            triggers.insert(.trackpadTap(fingers: n))
            triggers.insert(.trackpadTap(fingers: n, zone: border ? .topLeftCorner : .topLeft))
        }
        return triggers
    }

    /// What the trackpad's real session did on a frame, as the trackpad module saw it.
    public struct Real: Sendable {
        /// A discrete gesture fired, or a slide began, with what the engine did.
        public var fired: (trigger: Trigger, outcome: FireOutcome)?
        /// A slide would have begun, but the engine said no: why.
        public var refused: (trigger: Trigger, outcome: FireOutcome)?
        /// At this lift, a tap began to wait for a second one (GestureArbiter rule 9): no verdict yet.
        public var waiting = false
        /// A tap of the touch before, that had waited, fired as a single tap after all (`GestureEvent.resolved`).
        public var late: (trigger: Trigger, outcome: FireOutcome)?
        /// A tap of the touch before, that had waited, ended without firing (`GestureEvent.expired`).
        public var expired: Trigger?
        /// A slide began, went on or ended on this frame (`GestureEvent.began/changed/ended`), as the real session
        /// had it (ADR-0044).
        public var slide: SlideReadout?
        /// The rules the real session has for the touch under way (GestureArbiter rule 16); nil when every armed
        /// gesture can run.
        public var rules: TouchRules?

        public init(fired: (trigger: Trigger, outcome: FireOutcome)? = nil, refused: (trigger: Trigger, outcome: FireOutcome)? = nil,
                    waiting: Bool = false, late: (trigger: Trigger, outcome: FireOutcome)? = nil, expired: Trigger? = nil,
                    slide: SlideReadout? = nil) {
            self.slide = slide
            self.fired = fired
            self.refused = refused
            self.waiting = waiting
            self.late = late
            self.expired = expired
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
        /// Its tap waits for a second one (#55): the verdict comes when it fires.
        var waiting = false
        /// The trackpad module gave this touch's click its verdict (#56): the lift says nothing more.
        var clickJudged = false
        /// The button was seen up during this touch: a button down after that is its click (#56).
        var buttonUpSeen = false
        /// A click the frames showed (button down while fingers press), with its zone (#56).
        var checkedClick: Trigger?
        /// The newest frame of this touch: what to draw when a hold fires between frames (#57).
        var lastFrame = TouchFrame(timestamp: 0, touches: [])
        /// The slide of this touch, from its start to how it ended (ADR-0044).
        var slide: SlideReadout?
        /// The gesture of this touch that `ruled` recognized and no rule applied to, with why.
        var dead: (trigger: Trigger, outcome: FireOutcome)?
        /// The shape drawn in this touch and what came of it (ADR-0046).
        var shape: ShapeReadout?
        /// What palm rejection did in this touch (ADR-0047). The flags stay to the end of the touch; the ids are the palms now.
        var palm: PalmReadout?
        /// Which rules applied as this touch began (#132); nil: all of them.
        var rules: TouchRules?
    }

    private let check: TouchSessions
    /// Armed with exactly the rules' gestures, as if each applied (#132): the real sessions leave out those that do
    /// not apply now, and this says which of them the touch was. The check cannot: it arms gestures no rule uses, which
    /// may take the touch first (a drawn circle read as a swipe), and not every gesture a rule may use.
    private let ruled: TouchSessions
    private var settings: GestureSettings
    private var armed: Set<GestureKind> = []
    private var ruledTriggers: Set<Trigger> = []
    private var checked: Set<Trigger> = TouchDiagnostics.checkedTriggers
    private var sessions: [Int: Session] = [:]
    /// Per device key: the session whose tap waits for a second one, and its finger count.
    private var waitingSessions: [Int: (number: Int, fingers: Int, rules: TouchRules?)] = [:]
    /// Draw the corner and edge zones: a rule uses them (#55).
    public private(set) var borderZones = false
    /// A rule uses a single one-finger tap. Without one, a one-finger tap the check recognizes is ordinary
    /// pointing (a click by tap to click) and gets no verdict, even where a double-tap rule armed it (#55).
    private var singleOneFingerTap = false
    /// Finger counts a click or Force Click rule uses (#56): a click with them is judged by the trackpad
    /// module; a click with another count gets a verdict here, only with three fingers or more.
    private var clickFingers: Set<Int> = []
    /// The number of the last touch session; numbers never repeat (see the type's notes).
    public private(set) var sessionCount: Int
    private var latest: SessionVerdict?
    /// The known drawn shapes the check compares with (ADR-0046), the same the real sessions have.
    private var shapes = ShapeLibrary.readyMade

    public init(settings: GestureSettings, sessionsBefore: Int = 0) {
        self.settings = settings
        sessionCount = sessionsBefore
        check = TouchSessions(settings: settings)
        check.configure(activeTriggers: Self.checkedTriggers, settings: settings)
        ruled = TouchSessions(settings: settings)
    }

    /// The gestures the real sessions are armed for, to tell which reasons matter most. A change of the
    /// settings re-arms the check; a session under way then has no reasons.
    public func configure(realTriggers: Set<Trigger>, settings: GestureSettings) {
        configure(realTriggers: realTriggers, checkTriggers: [], settings: settings)
    }

    /// `configure(realTriggers:settings:)`, with the triggers a step of the gesture check (#79, ADR-0045) arms on
    /// top: the check then decides as a real session with rules for `realTriggers` and `checkTriggers` would
    /// (`checkedTriggers(for:)` of both). Only this check: the real sessions, what fires and what runs never see
    /// `checkTriggers`. Clicks stay the real rules' alone: a click is judged by the trackpad module, which knows
    /// only those.
    public func configure(realTriggers: Set<Trigger>, checkTriggers: Set<Trigger>, settings: GestureSettings,
                          shapes: ShapeLibrary = .readyMade) {
        if realTriggers != ruledTriggers || settings != self.settings || shapes != self.shapes {
            ruledTriggers = realTriggers
            ruled.configure(activeTriggers: realTriggers, settings: settings, shapes: shapes)
        }
        let both = realTriggers.union(checkTriggers)
        armed = Set(both.compactMap(GestureKind.init))
        borderZones = both.contains { $0.tapZone?.precision == .border }
        singleOneFingerTap = both.contains { if case .trackpadTap(1, _) = $0 { return true }; return false }
        clickFingers = Set(realTriggers.compactMap { trigger -> Int? in
            switch trigger {
            case .trackpadClick(let n, _), .trackpadForceClick(let n, _): return n
            default: return nil
            }
        })
        let checked = Self.checkedTriggers(for: both)
        guard settings != self.settings || checked != self.checked || shapes != self.shapes else { return }
        self.settings = settings
        self.checked = checked
        self.shapes = shapes
        check.configure(activeTriggers: checked, settings: settings, shapes: shapes)
        for key in sessions.keys where sessions[key]?.touching == true {
            sessions[key]?.interrupted = true
        }
    }

    /// The devices present, as the real sessions have them. When a device goes with fingers on it, returns
    /// an update without fingers (and without a device), so nothing stays frozen on the screen; nil otherwise.
    @discardableResult
    public func setDevices(_ list: [TouchDevice]) -> TouchVisualizerUpdate? {
        check.setDevices(list)
        ruled.setDevices(list)
        let present = Set(list.map(\.id))
        let gone = sessions.filter { $0.key != Self.unnamed && !present.contains($0.key) }
        sessions = sessions.filter { gone[$0.key] == nil }
        // An idle device that goes must not take the fingers on another one off the screen.
        guard gone.values.contains(where: \.touching) else { return nil }
        return TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: []), device: nil, session: sessionCount,
                                     touching: false, fingers: 0, latest: latest, borderZones: borderZones)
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
        session.lastFrame = frame
        session.rules = real.rules
        noteClick(frame, in: &session)
        // The real session fires once per session; its verdict is published once, below.
        var firedNow = false
        if session.fired == nil, let fired = real.fired {
            session.fired = fired
            firedNow = true
        }
        if let refused = real.refused { session.refused = refused }
        if var slide = real.slide {
            // The end carries no progress of its own: the slide ended where its last frame left it.
            if slide.ended != nil, let before = session.slide { slide.progress = before.progress }
            // Said once, when it began.
            // Not from a slide that has ended: a level slide later in the same touch is not a window switch.
            if let before = session.slide, before.ended == nil, before.switchesWindows { slide.switchesWindows = true }
            session.slide = slide
        }
        // The tap of a touch before, that waited for a second one, fired after all: its verdict, in its place.
        if let late = real.late {
            waitEnded(late.trigger, outcome: late.outcome, key: key)
        } else if let expired = real.expired {
            waitEnded(expired, outcome: nil, key: key)
        }
        if let fired = real.fired, case .trackpadDoubleTap = fired.trigger {
            waitingSessions[key] = nil
        }
        if real.waiting { session.waiting = true }

        // The check's own verdict; it never asks anyone whether a slide may begin.
        let checked = check.processEvents(frame) { _ in true }
        if session.checked == nil {
            for event in checked {
                switch event {
                case .fired(let trigger), .began(let trigger): session.checked = trigger
                case .changed, .ended, .waiting, .resolved, .expired, .holding: continue
                }
            }
        }
        for event in ruled.processEvents(frame, shouldBegin: { _ in true }) where session.dead == nil {
            // A tap that waited belongs to the touch before, not to this one.
            if case .resolved = event { continue }
            guard let trigger = event.firedTrigger, let outcome = session.rules?.whyNot(trigger) else { continue }
            session.dead = (trigger, outcome)
        }
        if let shape = shapeReadout(device: frame.device) { session.shape = shape }
        session.palm = Self.merged(session.palm, check.palmReadout(device: frame.device))

        if firedNow, let fired = session.fired, session.touching {
            publish(session, handled(fired, checked: session.checked, rules: session.rules))
        }
        if frame.touches.isEmpty && session.touching {
            session.touching = false
            // What the check itself recognized may come after the real session fired (#79): the verdict of
            // this session carries the check's last word, without being decided again.
            // Also after a click the trackpad module judged: a tap the check takes the touch for at the lift
            // is what the gesture check's click steps look for.
            if latest?.session == session.number, latest?.checked != session.checked {
                latest?.checked = session.checked
            }
            if session.clickJudged {
                // The trackpad module said what came of the click (`click`).
            } else if session.fired == nil, let click = session.checkedClick, let fingers = click.clickFingers,
                      fingers >= 3, !clickFingers.contains(fingers) {
                // A click no rule uses. With one or two fingers it is how everybody clicks: no verdict. With a
                // rule for these fingers the module judges it; if it did not (no Accessibility), say nothing.
                publish(session, .unarmed(click, nil))
            } else if session.waiting {
                waitingSessions[key] = (session.number, session.fingers, session.rules)
            } else if session.fired == nil, let verdict = verdict(of: session, device: frame.device) {
                publish(session, verdict)
            }
        }
        sessions[key] = session
        return TouchVisualizerUpdate(frame: frame, device: check.device(frame.device), session: session.number,
                                     touching: session.touching, fingers: session.fingers, latest: latest,
                                     borderZones: borderZones, slide: session.slide, shape: session.shape, palm: session.palm)
    }

    /// What palm rejection said so far in a touch: what was left out and what ended it stays to the end of the touch; the
    /// palms are those of the newest frame.
    static func merged(_ before: PalmReadout?, _ now: PalmReadout?) -> PalmReadout? {
        guard before != nil || now != nil else { return nil }
        return PalmReadout(ids: now?.ids ?? [], leftOut: (before?.leftOut ?? false) || (now?.leftOut ?? false),
                           endedTheTouch: (before?.endedTheTouch ?? false) || (now?.endedTheTouch ?? false))
    }

    /// The drawing of the check's own shape recognizers on a device, once one has begun (ADR-0046): the path so far and
    /// what came of it. Several ways may be armed, and a finger with Control a frame before Option makes a one-point
    /// drawing of another way: the recognized drawing wins, then one under way, then the failed one with most points.
    func shapeReadout(device: Int?) -> ShapeReadout? {
        var best: ShapeReadout?
        var bestRank = -1
        for case let recognizer as ShapeRecognizer in check.recognizers(of: device) {
            guard let readout = recognizer.readout else { continue }
            let rank: Int
            switch readout.outcome {
            case .matched?: rank = 2
            case nil: rank = 1
            case .missed?: rank = 0
            }
            if rank > bestRank || (rank == bestRank && readout.points.count > (best?.points.count ?? 0)) {
                best = readout
                bestRank = rank
            }
        }
        return best
    }

    /// A slide under way on a device ended without a frame to say so: the device is gone, the module or the engine
    /// stopped, a reconfiguration (ADR-0044). Returns the update to show, or nil when no slide was under way.
    public func slideInterrupted(device: Int?) -> TouchVisualizerUpdate? {
        let key = device ?? Self.unnamed
        guard var session = sessions[key], var slide = session.slide, slide.ended == nil else { return nil }
        slide.ended = .interrupted
        session.slide = slide
        sessions[key] = session
        return TouchVisualizerUpdate(frame: session.lastFrame, device: check.device(device), session: session.number,
                                     touching: session.touching, fingers: session.fingers, latest: latest,
                                     borderZones: borderZones, slide: slide, shape: session.shape)
    }

    /// A click the frames show (#56): the button goes down, after it was seen up in this touch, while fingers
    /// press. Only noted, never acted on; frames without the button state show none.
    private func noteClick(_ frame: TouchFrame, in session: inout Session) {
        guard let pressed = frame.pressed else { return }
        if !pressed {
            session.buttonUpSeen = true
            return
        }
        guard session.buttonUpSeen, session.checkedClick == nil else { return }
        var count = 0, x = 0.0, y = 0.0
        for touch in frame.touches where touch.phase?.isPressing == true {
            count += 1
            x += touch.x
            y += touch.y
        }
        guard count > 0 else { return }
        let touch = ClickTouch(device: check.device(frame.device), fingers: count, x: x / Double(count), y: y / Double(count))
        session.checkedClick = touch.trigger(precision: borderZones ? .border : .quarter, settings: settings)
    }

    /// What came of a click of the trackpad, as the trackpad module decided it (#56): the verdict of the touch
    /// under way on that device. The lift adds nothing after it.
    public func click(_ verdict: TouchVerdict, device: Int?) -> TouchVisualizerUpdate {
        // Without a device (fingers unknown), the touch under way on any trackpad.
        let key = device.map { sessions[$0]?.touching == true ? $0 : nil }
            ?? sessions.first(where: { $0.value.touching })?.key
        var session = key.flatMap { sessions[$0] }
        if let key, var judged = session, judged.touching {
            judged.clickJudged = true
            sessions[key] = judged
            session = judged
        }
        latest = SessionVerdict(session: session?.number ?? sessionCount, fingers: session?.fingers ?? 0, verdict: verdict)
        let shown = key == Self.unnamed ? nil : key
        return TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: [], device: shown ?? device),
                                     device: check.device(shown ?? device), session: session?.number ?? sessionCount,
                                     touching: session?.touching ?? false, fingers: session?.fingers ?? 0,
                                     latest: latest, borderZones: borderZones)
    }

    /// The real session's hold fired when its timer ran out, between frames (#57), with what the engine did. The
    /// check's own hold of that touch fires too (it has no timer), so the verdict says what the check saw. Returns
    /// the update to show: the touch's newest frame, with the verdict.
    public func holdFired(_ trigger: Trigger, outcome: FireOutcome, device: Int?) -> TouchVisualizerUpdate {
        let key = device ?? Self.unnamed
        var session = sessions[key] ?? Session()
        if session.checked == nil {
            for case .fired(let checked) in check.expireHold(device: device) { session.checked = checked }
        }
        if session.fired == nil, session.touching {
            session.fired = (trigger, outcome)
            publish(session, handled((trigger, outcome), checked: session.checked, rules: session.rules))
        }
        sessions[key] = session
        return TouchVisualizerUpdate(frame: session.lastFrame, device: check.device(device), session: session.number,
                                     touching: session.touching, fingers: session.fingers, latest: latest,
                                     borderZones: borderZones)
    }

    /// Pause or sleep (#57): the check's holds and taps beside resting fingers of the touches under way stop, as
    /// the real sessions' do, so it does not explain a hold the real session dropped as one no rule uses.
    public func interruptRests() {
        check.interruptRests()
        ruled.interruptRests()
    }

    /// A tap that waited for a second one fired when its wait ran out (the trackpad module's timer), with what
    /// the engine did. Returns the update to show: the latest frame of no fingers, with the tap's verdict in
    /// the place of its own touch session.
    public func lateTap(_ trigger: Trigger, outcome: FireOutcome, device: Int?) -> TouchVisualizerUpdate {
        waitEnded(trigger, outcome: outcome, device: device)
    }

    /// A tap that waited for a second one ended without firing when its wait ran out: no rule uses a single
    /// tap with its fingers (`GestureEvent.expired`). The update to show, as `lateTap`.
    public func expiredTap(_ trigger: Trigger, device: Int?) -> TouchVisualizerUpdate {
        waitEnded(trigger, outcome: nil, device: device)
    }

    /// The verdict of the touch whose tap waited, in its own place: what the engine did with the single tap,
    /// or (no outcome) that no second tap came. Clears the waiting entry.
    private func waitEnded(_ trigger: Trigger, outcome: FireOutcome?, key: Int) {
        guard let earlier = waitingSessions.removeValue(forKey: key) else { return }
        let verdict: TouchVerdict
        switch outcome {
        // No second tap and the tap's own rule does not apply: that is the reason to say, if it has one.
        case nil: verdict = earlier.rules?.whyNot(trigger).map { .handled(trigger, $0) } ?? .noSecondTap(trigger)
        case .noRule?: verdict = unarmed(trigger, earlier.rules)
        case let outcome?: verdict = .handled(trigger, outcome)
        }
        latest = SessionVerdict(session: earlier.number, fingers: earlier.fingers, verdict: verdict)
    }

    private func waitEnded(_ trigger: Trigger, outcome: FireOutcome?, device: Int?) -> TouchVisualizerUpdate {
        let key = device ?? Self.unnamed
        waitEnded(trigger, outcome: outcome, key: key)
        let session = sessions[key]
        return TouchVisualizerUpdate(frame: TouchFrame(timestamp: 0, touches: [], device: device),
                                     device: check.device(device), session: session?.number ?? sessionCount,
                                     touching: session?.touching ?? false, fingers: session?.fingers ?? 0,
                                     latest: latest, borderZones: borderZones)
    }

    private func publish(_ session: Session, _ verdict: TouchVerdict) {
        guard latest?.session != session.number || latest?.verdict != verdict || latest?.checked != session.checked else { return }
        latest = SessionVerdict(session: session.number, fingers: session.fingers, verdict: verdict, checked: session.checked)
    }

    /// What the real session fired. "No rule" is left for the rules to explain on main (`.unarmed`): a tap
    /// fires for every zone once any rule uses its finger count, so its rule may be off or wait, and the
    /// check knows the quarter it landed in, for a rule of a quarter.
    private func handled(_ fired: (trigger: Trigger, outcome: FireOutcome), checked: Trigger?,
                         rules: TouchRules?) -> TouchVerdict {
        guard fired.outcome == .noRule else { return .handled(fired.trigger, fired.outcome) }
        if let checked, Self.chain(of: checked).contains(fired.trigger) { return unarmed(checked, rules) }
        return unarmed(fired.trigger, rules)
    }

    /// A gesture only the check recognized. Rules that use it but did not apply as the touch began are why the real
    /// session did not arm it (#132): that is said here. Anything else is for the rules to explain on main.
    private func unarmed(_ trigger: Trigger, _ rules: TouchRules?) -> TouchVerdict {
        if let outcome = rules?.whyNot(trigger) { return .handled(trigger, outcome) }
        // The check has no double taps: a tap that only double-tap rules use says why those do not apply.
        if let rules, case .trackpadTap(let fingers, let zone) = trigger, !rules.index.hasRules(for: trigger),
           let outcome = rules.whyNot(.trackpadDoubleTap(fingers: fingers, zone: zone)) {
            return .handled(trigger, outcome)
        }
        return .unarmed(trigger, nil)
    }

    /// A trigger and the less specific ones a rule for it may use (a corner, its edges, its quarter, its
    /// part, the whole trackpad).
    static func chain(of trigger: Trigger) -> [Trigger] {
        trigger.matchChain
    }

    /// At the lift, when the real session fired nothing. Nil for ordinary pointing: nothing to say.
    private func verdict(of session: Session, device: Int?) -> TouchVerdict? {
        if let refused = session.refused { return .handled(refused.trigger, refused.outcome) }
        if let dead = session.dead { return .handled(dead.trigger, dead.outcome) }
        if let checked = session.checked {
            // A one-finger tap and no rule for it alone: tap to click, ordinary pointing (see `singleOneFingerTap`).
            if case .trackpadTap(1, _) = checked, !singleOneFingerTap { return nil }
            return unarmed(checked, session.rules)
        }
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
    /// is unknown), and, where a one-finger tap rule exists (#55), failed to be a tap only because it moved or
    /// stayed down long. That is the pointer moving, clicking or scrolling as always, and gets no verdict: it
    /// would push the explanation of the last gesture away. A finger near or in a strip still gets one, and so
    /// does a touch that was no tap for another reason (a click, a palm).
    public static func isOrdinaryPointing(fingers: Int, misses: [RecognizerMiss]) -> Bool {
        guard fingers == 1 else { return false }
        return misses.allSatisfy { entry in
            switch entry.miss {
            case .edgeOutsideStrip(let distance?, let strip?): return distance > 2 * strip
            case .edgeOutsideStrip: return true
            case .tapMoved, .tapFingerMoved, .tapTooLong: return entry.kind == .tap(fingers: 1)
            // Pointing without the keys of a drawn shape's way (ADR-0046): nothing to say.
            case .shapeKeysNotHeld: return true
            default: return false
            }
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
    /// What the visualizer's own check recognized in this session, if anything (#79): the gesture check judges by
    /// it, since the check is armed for the step's gestures and the real session is not. nil where only the
    /// trackpad module decided (clicks) or a waiting tap was decided later.
    public var checked: Trigger?

    public init(session: Int, fingers: Int, verdict: TouchVerdict, checked: Trigger? = nil) {
        self.session = session
        self.fingers = fingers
        self.verdict = verdict
        self.checked = checked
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
    /// A rule uses a corner or edge zone: the window draws those zones too (#55).
    public var borderZones: Bool
    /// The slide of this touch session, if one began: how far it went and, once over, how it ended (ADR-0044).
    public var slide: SlideReadout?
    /// The shape drawn in this touch session, if one is being drawn or was: its path and what came of it (ADR-0046).
    public var shape: ShapeReadout?
    /// What palm rejection did in this touch session, if it is on and saw a palm (ADR-0047): the contacts that are palms now
    /// (the window draws them marked), whether one was left out, whether a finger became a palm and ended the gesture.
    public var palm: PalmReadout?

    public init(frame: TouchFrame, device: TouchDevice?, session: Int, touching: Bool, fingers: Int, latest: SessionVerdict?,
                borderZones: Bool = false, slide: SlideReadout? = nil, shape: ShapeReadout? = nil, palm: PalmReadout? = nil) {
        self.slide = slide
        self.palm = palm
        self.shape = shape
        self.frame = frame
        self.device = device
        self.session = session
        self.touching = touching
        self.fingers = fingers
        self.latest = latest
        self.borderZones = borderZones
    }
}

/// A slide, for the touch visualizer (ADR-0044): which one, how far its centre has gone in units of the full range
/// (1 = the whole range, negative the other way), and how it ended (nil while it goes on).
public struct SlideReadout: Hashable, Sendable {
    public var trigger: Trigger
    public var progress: Double
    public var ended: GestureEndReason?
    /// The slide switches windows instead of changing a level (#88). Whether, never which windows: titles are private
    /// and are not in anything the visualizer shows or keeps.
    public var switchesWindows: Bool

    public init(trigger: Trigger, progress: Double, ended: GestureEndReason? = nil, switchesWindows: Bool = false) {
        self.trigger = trigger
        self.progress = progress
        self.ended = ended
        self.switchesWindows = switchesWindows
    }

    /// The edge slide is made with one finger: its sentences say "finger", the others "fingers".
    private var onOneFinger: Bool {
        if case .trackpadEdgeSlide = trigger { return true }
        return false
    }

    /// One sentence, in the app's language: the progress while it goes on, how it ended after.
    public var sentence: String {
        let percent = Int((progress * 100).rounded())
        if switchesWindows { return windowsSentence(percent) }
        switch ended {
        case nil:
            return Loc.format("%1$@: %2$lld %% of the full range so far.", trigger.title, percent, comment: "Touch Visualizer: a slide with 3-5 fingers is under way. %1$@ is its name, e.g. “3-finger slide up and down”; %2$lld is how far the fingers have moved, in percent of the distance that changes a level from 0 to 100 %. Negative means the other way. Write the percent sign as %% as in the English text.")
        case .lifted? where onOneFinger:
            return Loc.format("%1$@: ended when the finger lifted, at %2$lld %% of the full range.", trigger.title, percent, comment: "Touch Visualizer: an edge slide (one finger) ended in the normal way, when the finger lifted. %1$@ is its name; %2$lld is how far the finger had moved, in percent of the distance that changes a level from 0 to 100 %. Write the percent sign as %% as in the English text.")
        case .lifted?:
            return Loc.format("%1$@: ended when the fingers lifted, at %2$lld %% of the full range.", trigger.title, percent, comment: "Touch Visualizer: a slide with 3-5 fingers ended in the normal way, when a finger lifted. %1$@ is its name; %2$lld is how far the fingers had moved, in percent of the distance that changes a level from 0 to 100 %. Write the percent sign as %% as in the English text.")
        case .interrupted?:
            return Loc.format("%1$@: interrupted (a finger landed or the gesture was stopped), at %2$lld %% of the full range.", trigger.title, percent, comment: "Touch Visualizer: a slide with 3-5 fingers was stopped before the fingers lifted: another finger landed, or Dexterity ended it (pause, the rules changed, sleep). %1$@ is its name; %2$lld is how far the fingers had moved, in percent of the distance that changes a level from 0 to 100 %. Write the percent sign as %% as in the English text.")
        }
    }

    /// The same, for a slide that switches windows (#88): what became of the selection. It never names a window.
    private func windowsSentence(_ percent: Int) -> String {
        switch ended {
        case nil where onOneFinger:
            return Loc.format("%1$@: the selection of the window list follows the finger, %2$lld %% of the full range so far.", trigger.title, percent, comment: "Touch Visualizer: an edge slide (one finger) that switches windows is under way: a list of the open windows is on screen and the selection moves with the finger. %1$@ is its name; %2$lld is how far the finger has moved, in percent of the distance of the whole range (eight windows). Negative means the other way. Write the percent sign as %% as in the English text.")
        case nil:
            return Loc.format("%1$@: the selection of the window list follows the fingers, %2$lld %% of the full range so far.", trigger.title, percent, comment: "Touch Visualizer: a slide that switches windows is under way: a list of the open windows is on screen and the selection moves with the fingers. %1$@ is its name, e.g. “5-finger slide left and right”; %2$lld is how far the fingers have moved, in percent of the distance of the whole range (eight windows). Negative means the other way. Write the percent sign as %% as in the English text.")
        case .lifted? where onOneFinger:
            return Loc.format("%1$@: lifted, so the selected window was switched to (unless the rule waits for the finger to rest first), at %2$lld %% of the full range.", trigger.title, percent, comment: "Touch Visualizer: an edge slide (one finger) that switches windows ended in the normal way, when the finger lifted: the window selected at that moment comes to the front, if it is not the front one already. A rule can ask that the finger rests on a window first; then lifting while still moving cancels. %1$@ is its name; %2$lld is how far the finger had moved, in percent of the whole range. Write the percent sign as %% as in the English text.")
        case .lifted?:
            return Loc.format("%1$@: lifted, so the selected window was switched to (unless the rule waits for the fingers to rest first), at %2$lld %% of the full range.", trigger.title, percent, comment: "Touch Visualizer: a slide that switches windows ended in the normal way, when a finger lifted: the window selected at that moment comes to the front, if it is not the front one already. A rule can ask that the fingers rest on a window first; then lifting while still moving cancels. %1$@ is its name; %2$lld is how far the fingers had moved, in percent of the whole range. Write the percent sign as %% as in the English text.")
        case .interrupted?:
            return Loc.format("%1$@: cancelled (a finger landed or the gesture was stopped), no window was switched to, at %2$lld %% of the full range.", trigger.title, percent, comment: "Touch Visualizer: a slide that switches windows was stopped before the fingers lifted: another finger landed, or Dexterity ended it (pause, the rules changed, sleep). Nothing is switched. %1$@ is its name; %2$lld is how far the fingers had moved, in percent of the whole range. Write the percent sign as %% as in the English text.")
        }
    }
}

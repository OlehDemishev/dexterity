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
/// 8. 1- and 2-finger taps (#55, ADR-0039) are armed like every trigger: only when a rule uses them, and
///    never on a Magic Mouse (whose surface is under the fingers all the time, #63).
/// 9. Double taps (#55, ADR-0039). A tap whose finger count and zone have an armed double-tap rule does not
///    fire at the lift: it waits (`GestureEvent.waiting`). Whoever runs the arbiter calls
///    `expireWaitingTap(token:)` when the wait is over (the trackpad module: a one-shot timer on the input
///    thread; replays: `TouchSessions.expireWaitingTaps`). Then:
///    - no new touch began within `doubleTapInterval` of the lift: the single tap fires (`.resolved`), late;
///    - a new touch began in time: it decides. A tap with as many fingers, landing within
///      `doubleTapMaxDistance` of the first, fires the double tap and nothing else. Anything else (another
///      count, moved, too long, too far, a swipe, a slide) fires the waiting single tap first, at the frame
///      that shows it, and then whatever the new touch is, as if nothing had waited.
///    A waiting tap fires at most once and never together with its double tap. `reset`, `configure`,
///    `install` and `close` drop it without firing: a wait dies with the module, a pause, sleep, a device
///    that goes and a reload (the engine resets or reconfigures the sessions on each).
///    Whether a tap waits depends on where it landed (its zone's chain), never on other rules. Before it
///    waits, `mayWait` is asked with the double tap it could become: the engine says no while paused,
///    asleep or another user is in front, and when no double-tap rule applies in the app in front. Then
///    the tap is decided at once, as if no double-tap rule existed.
///    A single tap fires only if a single-tap rule uses its finger count (in any zone, as for 3–5 fingers
///    before #55). With only double-tap rules, a tap that is no double tap ends as `.expired`: nothing fires.
///    When rule 5 starts a touch over, the waiting tap is judged again at the new first frame: a stale first
///    frame never makes a touch seconds later the second tap.
/// 10. Swipes in from an edge (#58, ADR-0041) are armed like every trigger, never on a Magic Mouse. Their
///    recognizer measures the movement exactly as the swipe recognizer does, so with a swipe of two fingers
///    armed as well both are decided on the same frame; its priority (15, between pinch and swipe) makes a
///    fresh two-finger touch in an armed edge strip an edge swipe, never also a swipe (rule 2). Diagonal
///    swipes need no rule here: the swipe recognizer of a finger count splits the circle into eight only while
///    a diagonal of that count is armed.
/// 11. Rotations (#59, ADR-0042) are armed per finger count like every trigger, never on a Magic Mouse; with no
///    rotate rule for a count, that count has no rotate recognizer and is decided exactly as before. Priority 12:
///    after the pinch (10), before the edge swipe (15), the swipe (20) and the tap (30). A rotation fails once
///    the centre has moved a swipe's distance (measured as the swipe, the edge swipe and the pinch measure it),
///    so it is never recognized on the frame a swipe or an edge swipe is; it fails once the spread changed by
///    `RotateSettings.maxSpreadChange`, a pinch's threshold, so for a pinch measured the same way it has
///    failed as the pinch is recognized. Only where the two measure differently (the rotation's spread in
///    millimetres, the pinch's normalized, on a device that reports its size) could both be recognized on one
///    frame: then the pinch wins by its priority (rule 2), as a pinch that fires today must keep firing. A tap
///    needs still fingers, a click (`noteClick`) fails the rotation.
/// 12. Holds and taps beside resting fingers (#57, ADR-0043) are armed per finger count like every trigger,
///    holds for 2–5 fingers and taps beside 1–3 resting fingers only, never on a Magic Mouse; with no such rule
///    for a count, that count is decided exactly as before. Both need still fingers, so neither is ever
///    recognized on the frame a swipe, pinch, rotation or edge gesture is (those need movement); a tap decides
///    at the lift, before any hold time is over. A hold is decided by time, not by a frame: when its fingers
///    have landed together and rest, the arbiter emits `GestureEvent.holding` with a number (token) and the
///    time left; whoever runs it calls `holdTimeUp(token:)` then (the trackpad module: a one-shot timer on the
///    input thread, as rule 9's; replays: the frames' own timestamps, since the recognizer also decides on any
///    frame that comes late enough). The hold fires once, while the fingers are down, and decides the session:
///    nothing of that touch fires after it (rule 2). A token of a rest that ended, of a touch that lifted or of
///    recognizers built since finds nothing. `reset`, `configure`, `install` and `close` drop a hold with the
///    recognizers; `interruptRests` (Pause, sleep) fails every hold and tap beside resting fingers of the touch
///    under way, so nothing of it fires after the condition ends. A hold of N fingers and a tap beside N resting
///    fingers are never both: the tapping finger landing ends the hold (a finger landed); a hold that fired
///    first decided the touch.
/// 13. Slides with 3-5 fingers (#84, ADR-0044) are armed per finger count and axis like every trigger, never on a
///    Magic Mouse. Their recognizer measures exactly as the swipe of that count does (`SwipeMeasure`) and has
///    priority 19, so on the frame where both would be recognized the slide is asked first (rule 7). Refused, it
///    fails and the swipe, recognized on that same frame, fires as it would without the slide. Every `ended` says
///    why: `.lifted` when the recognizer's finger count went down (or the last finger left), `.interrupted` for
///    everything else (a finger landed, a reset, a reconfiguration, a device gone, time going backwards).
/// 14. Spreads with 2-5 fingers (#91, ADR-0044) are armed per finger count like every trigger, never on a Magic
///    Mouse. Their recognizer measures exactly as the pinch of that count does (`PinchMeasure`), either direction,
///    and has priority 9, so on the frame where the pinch would be recognized the spread is asked first (rule 7).
///    Refused, it fails and the pinch, recognized on that same frame, fires. Ends as for slides (rule 13).
/// 15. Drawn shapes (#61, ADR-0046) are armed per way like every trigger (one finger with exactly these modifier keys
///    held, or 3, 4 or 5 fingers), never on a Magic Mouse, and only for a shape that exists (a rule for another one
///    arms nothing). With no shape rule nothing is built and nothing is read: every touch is decided exactly as
///    before. A shape is decided at the end of its drawing, so its recognizer has priority 40, after the tap (30): a
///    gesture that decided the touch first (an edge slide, a swipe, a slide, a rotation, a turn, a pinch, a spread, a
///    hold, a tap) leaves no drawing, and the fingers of a drawing cannot be those of another gesture of the same count
///    that is armed (rule 2 decides on the frame, and the drawing decides last). A click of the trackpad (`noteClick`)
///    cancels the drawing; `interruptRests` (Pause, sleep) drops it. It fires once, as a discrete trigger.
/// 16. A rule that does not apply now takes no touch (#132, ADR-0053 point 4). When a touch begins, `rules` is asked:
///    one snapshot of the app in front and the variables. The touch is read by the recognizers of exactly the armed
///    triggers that have an applying rule, decided as if the others had no rule at all: priorities, holds, edge swipes,
///    diagonals, double taps. nil (the usual case: no rule has conditions or an app filter): every armed trigger, and
///    nothing is worked out or compared. The sets built for the combinations seen are kept (`maxKeptSets`, the least
///    recently used goes first), so a combination is built once.
///
///    The context may change while fingers are down (a finger resting on a Magic Mouse, a click into another app, the
///    activation notification arriving after the landing). While a touch is undecided, each frame compares one number
///    (`ContextChanges`); when it moved, the rules are asked again. If the same triggers apply, nothing happens.
///    Otherwise the touch goes on with the other set. A decided touch (something fired or is followed) stays as it is.
///    - Swipe, slide (3-5 fingers), pinch, spread, rotate and turn measure movement: each starts over at the frame of
///      the change, with those fingers where they are then, as under rule 5; one for fewer
///      fingers than the touch has had takes no part (three fingers of which one lifted make no two-finger swipe).
///    - Tap, hold, tap beside resting fingers, edge slide, swipe in from an edge and shape are about where and when the
///      fingers landed, and the touch keeps its real beginning for them. While the touch is no older than a tap may
///      last (`tapMaxDuration`), each reads it from its real first frame (the frames are kept for that long), exactly
///      as if it had been armed all along; what it would have recognized before the change does not fire. Later, one
///      that was armed before goes on with what it has seen (a hold its rest and its timer, a tap beside resting fingers
///      its rest, an edge gesture only with the same edges, a shape its drawing), and a newly armed one takes no part
///      (a resting hand becomes no hold and no tap), but for a tap beside resting fingers: its fingers rest from the
///      change, and only a finger that lands later can tap.
///    - A click (`noteClick`) and Pause or sleep (`interruptRests`) earlier in the touch count for the new set too.
///    - A tap waiting for its second one (rule 9) stays; it is one only if the set in use still arms that double tap,
///      else it fires as the single tap it was, at once.
///    A click of the trackpad fails taps as always; it fails the other recognizers only if a click or Force Click rule
///    applies (without one there would be no mouse tap to tell of it).
/// Rules 5, 6, 9 and 12 live here, so live input, trigger recording and replayed recordings behave the same.
///
/// Not thread-safe: call it from the input thread only (ADR-0006).
public final class GestureArbiter {
    public private(set) var recognizers: [GestureRecognizer] = []
    /// The settings the recognizers use: the raw ones with their sensitivity steps applied, once, here (ADR-0047).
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

    /// A tap that waits for a second one (rule 9).
    private struct WaitingTap {
        let token: Int
        /// The single tap, with the zone it landed in.
        let tap: Trigger
        let fingers: Int
        let landing: (x: Double, y: Double)
        let liftTime: Double
        /// A new touch began in time: it decides, not the timer.
        var contested = false
    }
    private var waiting: WaitingTap?
    private var lastToken = 0
    /// Finger counts with an armed double-tap rule, and the zones of those rules (nil: whole trackpad).
    private var doubleTapZones: [Int: Set<TapZone?>] = [:]
    /// Finger counts with an armed single-tap rule: a waiting tap only fires if one exists.
    private var singleTapFingers: Set<Int> = []
    /// A hold is armed: after each frame, a rest that began asks for its timer (rule 12).
    private var holdsArmed = false
    /// The number of the last hold timer asked for (rule 12).
    private var lastHoldToken = 0

    /// What one set of triggers arms (`build`).
    private struct Armed {
        var recognizers: [GestureRecognizer] = []
        var doubleTapZones: [Int: Set<TapZone?>] = [:]
        var singleTapFingers: Set<Int> = []
        var holdsArmed = false
    }
    /// The set of every armed trigger.
    private var all = Armed()
    /// The armed triggers that have recognizers (not clicks), in a fixed order, as `configure` got them: rule 16 leaves
    /// some of these out. Empty for `install`, which then never leaves anything out.
    private var candidates: [Trigger] = []
    private var library = ShapeLibrary.readyMade
    /// Bit i: `candidates[i]` has no applying rule in this touch. Written in place at each touch.
    private var dead: [UInt64] = []
    /// `dead` of the set in use.
    private var inUse: [UInt64] = []
    /// The rules of the latest touch, nil when every armed trigger applied. Kept after the lift for the visualizer.
    private(set) var touchRules: TouchRules?
    /// The frames of the touch from its first, while it can still be replayed (rule 16). Empty without a counter.
    private var history: [TouchFrame] = []
    /// `history` has every frame of the touch.
    private var historyWhole = false
    /// The stale first frame this touch began again after (rule 5): a replay must judge the button by it too.
    private var staleFrame: TouchFrame?
    /// The most fingers this touch has had at once: one that lifted does not make it a gesture of fewer (rule 16).
    private var mostFingers = 0
    /// Longer than any tap may last at ~100 frames a second.
    private static let historyCapacity = 128
    /// The touch under way clicked, or had its rests interrupted: counts for recognizers put to use later too.
    private var touchClicked = false
    private var restsInterrupted = false
    /// The sets built for the combinations seen, the latest used first.
    private var kept: [(dead: [UInt64], armed: Armed)] = []
    /// How many combinations of applying rules keep their recognizers; a ninth throws the longest unused away.
    static let maxKeptSets = 8
    /// How many sets rule 16 has built (tests).
    private(set) var setsBuilt = 0

    /// How much longer than `doubleTapInterval` the timer waits, so a second touch that began in time has
    /// surely reached the arbiter before the timer (both run on the input thread).
    public static let waitSlack: Double = 0.05

    /// Rule 5: a second frame this much later than the first means the first one was stale.
    /// While fingers are down the trackpad sends a frame every ~15 ms, even when they rest, so a real
    /// touch never leaves a second-long gap after its first frame unless the device dropped out. One
    /// second is far above that and above the longest tap the settings allow (0.6 s), so a real tap
    /// is never shortened into one; the owner's recording had a gap of 940.669 s.
    public static let staleFirstFrameGap: Double = 1.0

    public init(settings: GestureSettings, device: TouchDevice? = nil) {
        self.settings = settings.effective
        self.device = device
    }

    /// Whether this session's device can have edge slides and swipes in from an edge: not a Magic Mouse (#63).
    private var armsEdges: Bool { device?.kind != .magicMouse }
    /// Whether this session's device can have slides with 3-5 fingers: not a Magic Mouse (#84, #63).
    private var armsSlides: Bool { device?.kind != .magicMouse }
    /// Whether this session's device can have 1- and 2-finger taps: not a Magic Mouse (#63).
    private var armsSmallTaps: Bool { device?.kind != .magicMouse }
    /// Whether this session's device can have rotations: not a Magic Mouse, whose surface is under the fingers
    /// all the time and has never been measured turning (#59, #63).
    private var armsRotations: Bool { device?.kind != .magicMouse }
    /// Whether this session's device can have holds and taps beside resting fingers: not a Magic Mouse, whose
    /// surface is under the fingers all the time (#57, #63).
    private var armsRests: Bool { device?.kind != .magicMouse }
    /// Whether this session's device can have drawn shapes: not a Magic Mouse (#61, #63).
    private var armsShapes: Bool { device?.kind != .magicMouse }

    /// Rebuild recognizers for the triggers that have rules. Ends a continuous gesture under way (rule 7).
    @discardableResult
    public func configure(activeTriggers: Set<Trigger>, settings: GestureSettings,
                          shapes library: ShapeLibrary = .readyMade) -> [GestureEvent] {
        // The one place where the steps of the sensitivity are applied (ADR-0047): every recognizer is made from this.
        self.settings = settings.effective
        self.library = library
        let armed = build(activeTriggers)
        let ended = replace(with: armed)
        candidates = activeTriggers.filter {
            switch $0 {
            case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .modifierTap, .mouseButton, .screenEdge, .systemEvent, .trackpadClick, .trackpadForceClick: return false
            default: return true
            }
        }
        dead = Array(repeating: 0, count: (candidates.count + 63) / 64)
        inUse = dead
        kept.reserveCapacity(Self.maxKeptSets)
        history.reserveCapacity(Self.historyCapacity)
        return ended
    }

    /// The recognizers of these triggers, and what else of the arbiter depends on which are armed.
    private func build(_ activeTriggers: Set<Trigger>) -> Armed {
        let settings = self.settings
        // Fingers → how precisely the tap's zone is needed: the most precise zone any rule uses (#19).
        var taps: [Int: TapZone.Precision] = [:]
        var swipes: [Int: Set<SwipeDirection>] = [:]
        var pinches: [Int: Set<PinchDirection>] = [:]
        var edges: Set<TrackpadEdge> = []
        var edgeSwipes: Set<SwipeEdge> = []
        var slides: [Int: Set<SlideAxis>] = [:]
        var rotations: [Int: Set<RotateDirection>] = [:]
        var turns: Set<Int> = []
        var spreads: Set<Int> = []
        var shapes: [ShapeWay: Set<String>] = [:]
        var holds: Set<Int> = []
        var tipTaps: [Int: Set<TipTapSide>] = [:]
        var doubles: [Int: Set<TapZone?>] = [:]
        var singles: Set<Int> = []
        for trigger in activeTriggers {
            switch trigger {
            case .trackpadTap(let fingers, let zone):
                guard fingers > 2 || armsSmallTaps else { continue }
                taps[fingers] = max(taps[fingers] ?? .none, zone?.precision ?? .none)
                singles.insert(fingers)
            case .trackpadDoubleTap(let fingers, let zone):
                // The tap recognizer finds both taps; its zone is as precise as the double tap needs.
                guard fingers > 2 || armsSmallTaps else { continue }
                taps[fingers] = max(taps[fingers] ?? .none, zone?.precision ?? .none)
                doubles[fingers, default: []].insert(zone)
            case .trackpadSwipe(let fingers, let direction):
                swipes[fingers, default: []].insert(direction)
            case .trackpadPinch(let fingers, let direction):
                pinches[fingers, default: []].insert(direction)
            case .trackpadEdgeSlide(let edge):
                edges.insert(edge)
            case .trackpadSlide(let fingers, let axis):
                // 3-5 fingers only (two scroll), whatever a file says; never on a Magic Mouse.
                guard armsSlides, (3...5).contains(fingers) else { continue }
                slides[fingers, default: []].insert(axis)
            case .trackpadTurn(let fingers):
                // 2-5 fingers (one finger has no turn), whatever a file says; never on a Magic Mouse.
                guard armsRotations, (2...5).contains(fingers) else { continue }
                turns.insert(fingers)
            case .trackpadSpread(let fingers):
                // 2-5 fingers (one finger has no spread), whatever a file says; never on a Magic Mouse.
                guard armsRotations, (2...5).contains(fingers) else { continue }
                spreads.insert(fingers)
            case .trackpadShape(let shape, let fingers, let modifiers):
                // Only a way a rule can use and a shape that exists, whatever a file says; never on a Magic Mouse.
                let way = ShapeWay(fingers: fingers, keys: modifiers ?? [])
                guard armsShapes, way.isValid, library.exists(shape) else { continue }
                shapes[way, default: []].insert(shape)
            case .trackpadEdgeSwipe(let edge):
                edgeSwipes.insert(edge)
            case .trackpadRotate(let fingers, let direction):
                guard armsRotations else { continue }
                rotations[fingers, default: []].insert(direction)
            case .trackpadHold(let fingers):
                // One resting finger is every moment of pointing (ADR-0043): never armed, whatever a file says.
                guard armsRests, HoldSettings.fingerCounts.contains(fingers) else { continue }
                holds.insert(fingers)
            case .trackpadTipTap(let resting, let side):
                guard armsRests, TipTapSettings.restingCounts.contains(resting) else { continue }
                tipTaps[resting, default: []].insert(side)
            case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText, .modifierTap, .mouseButton, .screenEdge, .systemEvent:
                break
            case .trackpadClick, .trackpadForceClick:
                // Clicks come from the mouse tap, not from a recognizer (#56, ADR-0040).
                break
            }
        }
        var built: [GestureRecognizer] = []
        if !edges.isEmpty, armsEdges {
            built.append(EdgeSlideRecognizer(edges: edges, device: device, settings: settings))
        }
        built += taps.keys.sorted().map {
            TapRecognizer(fingers: $0, zonePrecision: taps[$0] ?? .none, device: device, settings: settings)
        }
        if !edgeSwipes.isEmpty, armsEdges {
            built.append(EdgeSwipeRecognizer(edges: edgeSwipes, device: device, settings: settings))
        }
        built += swipes.keys.sorted().map {
            SwipeRecognizer(fingers: $0, directions: swipes[$0] ?? [], settings: settings, device: device)
        }
        for fingers in slides.keys.sorted() {
            let diagonal = swipes[fingers]?.contains(where: \.isDiagonal) ?? false
            for axis in SlideAxis.allCases where slides[fingers]?.contains(axis) == true {
                built.append(SlideRecognizer(fingers: fingers, axis: axis, diagonalArmed: diagonal, device: device,
                                             settings: settings))
            }
        }
        built += spreads.sorted().map { SpreadRecognizer(fingers: $0, device: device, settings: settings) }
        built += pinches.keys.sorted().map { PinchRecognizer(fingers: $0, directions: pinches[$0] ?? [], settings: settings) }
        built += turns.sorted().map { TurnRecognizer(fingers: $0, device: device, settings: settings) }
        built += rotations.keys.sorted().map {
            RotateRecognizer(fingers: $0, directions: rotations[$0] ?? [], device: device, settings: settings)
        }
        let ways = shapes.keys.sorted { ($0.fingers, $0.keys.rawValue) < ($1.fingers, $1.keys.rawValue) }
        for way in ways {
            let armed = Set((shapes[way] ?? []).sorted().prefix(ShapeSettings.maxArmedShapes))
            built.append(ShapeRecognizer(way: way, shapes: armed, library: library, device: device, settings: settings))
        }
        built += holds.sorted().map { HoldRecognizer(fingers: $0, device: device, settings: settings) }
        built += tipTaps.keys.sorted().map {
            TipTapRecognizer(resting: $0, sides: tipTaps[$0] ?? [], device: device, settings: settings)
        }
        return Self.armed(built, doubleTapZones: doubles, singleTapFingers: singles)
    }

    private static func armed(_ built: [GestureRecognizer], doubleTapZones: [Int: Set<TapZone?>],
                              singleTapFingers: Set<Int>) -> Armed {
        let sorted = built.sorted { $0.priority < $1.priority }
        return Armed(recognizers: sorted, doubleTapZones: doubleTapZones, singleTapFingers: singleTapFingers,
                     holdsArmed: sorted.contains { $0 is HoldRecognizer })
    }

    private func use(_ armed: Armed) {
        recognizers = armed.recognizers
        doubleTapZones = armed.doubleTapZones
        singleTapFingers = armed.singleTapFingers
        holdsArmed = armed.holdsArmed
    }

    /// Arms exactly these recognizers. `configure` builds them from triggers; tests may pass their own.
    @discardableResult
    func install(_ built: [GestureRecognizer]) -> [GestureEvent] {
        replace(with: Self.armed(built, doubleTapZones: doubleTapZones, singleTapFingers: singleTapFingers))
    }

    private func replace(with armed: Armed) -> [GestureEvent] {
        let ended = endContinuing()
        all = armed
        candidates = []
        dead = []
        inUse = []
        kept = []
        touchRules = nil
        history.removeAll(keepingCapacity: true)
        use(armed)
        waiting = nil
        sessionActive = false
        sessionDecided = false
        onlyFrame = nil
        if fingersDown { waitingForLift = true }
        return ended
    }

    /// Rule 16: the recognizers for the rules as they are now. True if that is another set than the one in use.
    /// Nothing is allocated unless a combination is new.
    @discardableResult
    private func choose(_ rules: () -> TouchRules?) -> Bool {
        guard !candidates.isEmpty else { return false }
        touchRules = rules()
        var any = false
        for word in dead.indices { dead[word] = 0 }
        if let touchRules {
            for index in candidates.indices where !touchRules.applies(candidates[index]) {
                dead[index / 64] |= 1 << (index % 64)
                any = true
            }
        }
        var changed = false
        for word in dead.indices where inUse[word] != dead[word] {
            inUse[word] = dead[word]
            changed = true
        }
        guard any else {
            use(all)
            return changed
        }
        for place in kept.indices where kept[place].dead == dead {
            if place > 0 { kept.insert(kept.remove(at: place), at: 0) }
            use(kept[0].armed)
            return changed
        }
        var alive = Set<Trigger>(minimumCapacity: candidates.count)
        for index in candidates.indices where dead[index / 64] & (1 << (index % 64)) == 0 {
            alive.insert(candidates[index])
        }
        setsBuilt += 1
        let armed = build(alive)
        if kept.count == Self.maxKeptSets { kept.removeLast() }
        // A copy made now, so that writing `dead` at the next touch allocates nothing.
        kept.insert((dead.map { $0 }, armed), at: 0)
        use(armed)
        return changed
    }

    /// A touch begins (or begins again, rule 5) with `frame`: the rules for it, and its recognizers from there.
    private func beginRecognizers(at frame: TouchFrame, _ rules: () -> TouchRules?) {
        choose(rules)
        recognizers.forEach { $0.begin(at: frame) }
        history.removeAll(keepingCapacity: true)
        historyWhole = touchRules?.changes != nil
        staleFrame = nil
        mostFingers = 0
        applyFlags()
    }

    /// Rule 16: the context changed while the touch is undecided. `frame` is not yet in `history`.
    private func contextChanged(at frame: TouchFrame, _ rules: () -> TouchRules?) -> [GestureEvent] {
        let before = recognizers
        guard choose(rules) else { return [] }
        let first = history.first
        let young = historyWhole && first.map { frame.timestamp - $0.timestamp <= settings.tapMaxDuration } == true
        for recognizer in recognizers {
            guard let anchored = recognizer as? AnchoredRecognizer else {
                recognizer.begin(at: frame)
                if let moving = recognizer as? MovementRecognizer, moving.fingers < mostFingers { moving.abandon() }
                continue
            }
            if young, let first {
                anchored.begin(at: first)
                if let staleFrame { (anchored as? TapRecognizer)?.restarted(after: staleFrame) }
                for old in history { anchored.update(with: old) }
                // What it would have recognized before the change happened under other rules.
                switch anchored.state {
                case .recognized, .began: anchored.abandon()
                case .possible, .failed: break
                }
            } else if !before.contains(where: { $0.id == anchored.id && anchored.takeOver($0) }) {
                anchored.beginLate(at: frame)
                // Fingers that lifted count too: a touch that already had more than rest is no tap beside them.
                if let tipTap = anchored as? TipTapRecognizer, mostFingers > tipTap.resting { tipTap.abandon() }
            }
        }
        applyFlags()
        if let waiting, waiting.contested, !wantsDoubleTap(fingers: waiting.fingers, zone: waiting.tap.tapZone) {
            return resolveContested()
        }
        return []
    }

    private func applyFlags() {
        if touchClicked { failClicked() }
        if restsInterrupted { failRests() }
    }

    private func remember(_ frame: TouchFrame) {
        guard historyWhole else { return }
        if history.count < Self.historyCapacity, frame.timestamp - (history.first ?? frame).timestamp <= settings.tapMaxDuration {
            history.append(frame)
        } else {
            historyWhole = false
        }
    }

    /// Forget the current touch session, e.g. when the device stream restarts and the last lift may
    /// have been missed. Ends a continuous gesture under way.
    @discardableResult
    public func reset() -> [GestureEvent] {
        let ended = endContinuing()
        waiting = nil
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

    /// The touch under way has been decided: a gesture fired or began. The palm filter reads it (ADR-0047).
    public var touchIsDecided: Bool { sessionActive && (sessionDecided || continuing != nil) }

    /// A finger of the touch under way became a palm (ADR-0047): its gestures end here. A continuous gesture under way ends
    /// as `.interrupted`, never `.lifted`, so a window switch cancels and a level stays where it was; a tap that waited
    /// for a second one fires as the single tap it was (this touch can no longer be the second); nothing else of the
    /// touch fires, and the frames that follow are ignored until all fingers lift, as after a reconfiguration (rule 4).
    /// Every recognizer forgets the touch (`abandon`), so nothing reads it or goes on. Changing the finger count in the
    /// middle of a gesture would invent one.
    public func abandonTouch() -> [GestureEvent] {
        guard sessionActive, !waitingForLift else { return [] }
        let events = endContinuing() + resolveContested()
        recognizers.forEach { $0.abandon() }
        sessionActive = false
        sessionDecided = false
        onlyFrame = nil
        waitingForLift = true
        return events
    }

    /// A finger the touch had was a palm from its first frames after all (ADR-0047): the touch starts over with the fingers
    /// that are left, as if they had landed on the next frame. Nothing fires; a tap waiting from an earlier touch is not
    /// touched (the new touch judges it again when it begins, as every first frame does); with no finger left nothing begins,
    /// so nothing can come of it. Only before the touch was decided: after that a palm ends it (`abandonTouch`).
    public func restartTouch() -> [GestureEvent] {
        guard sessionActive, !waitingForLift else { return [] }
        if sessionDecided || continuing != nil { return abandonTouch() }
        recognizers.forEach { $0.abandon() }
        sessionActive = false
        onlyFrame = nil
        waiting?.contested = false
        return []
    }

    /// The fingers of the touch under way clicked the trackpad (#56): no tap recognizer may take it as a tap,
    /// whichever came first, the click or the frame that shows the button down; nor as a swipe in from an
    /// edge (#58): that is a click and a drag; nor as a rotation (#59); nor as a hold or a tap beside resting
    /// fingers (#57).
    public func noteClick() {
        guard sessionActive, !waitingForLift else { return }
        touchClicked = true
        failClicked()
    }

    private func failClicked() {
        for case let tap as TapRecognizer in recognizers { tap.clicked() }
        guard touchRules?.clickRulesApply ?? true else { return }
        for case let swipe as EdgeSwipeRecognizer in recognizers { swipe.clicked() }
        for case let rotate as RotateRecognizer in recognizers { rotate.clicked() }
        for case let turn as TurnRecognizer in recognizers { turn.clicked() }
        for case let hold as HoldRecognizer in recognizers { hold.clicked() }
        for case let tipTap as TipTapRecognizer in recognizers { tipTap.clicked() }
        for case let shape as ShapeRecognizer in recognizers { shape.clicked() }
    }

    /// Ends the gesture under way: `reason` for the lift; `.interrupted` for every other way out.
    private func endContinuing(_ reason: GestureEndReason = .interrupted) -> [GestureEvent] {
        guard let active = continuing else { return [] }
        continuing = nil
        active.recognizer.refuse()
        return [.ended(active.trigger, reason: reason)]
    }

    /// Feed one frame. Returns the triggers that fired on this frame (zero, one, or a waiting tap and what
    /// came after it, rule 9); a continuous gesture counts once, when it begins (every one may begin).
    /// Recordings and tests use this.
    public func process(_ frame: TouchFrame) -> [Trigger] {
        processEvents(frame).compactMap(\.firedTrigger)
    }

    /// Feed one frame. `shouldBegin` is asked once when a continuous gesture would begin (rule 7); `mayWait`
    /// when a tap would wait for a second one, with the double tap it could become (rule 9); `rules` once when a
    /// touch begins (rule 16).
    public func processEvents(_ frame: TouchFrame, shouldBegin: (Trigger) -> Bool = { _ in true },
                              mayWait: (Trigger) -> Bool = { _ in true },
                              rules: () -> TouchRules? = { nil }) -> [GestureEvent] {
        fingersDown = !frame.touches.isEmpty
        if waitingForLift {
            if !fingersDown { waitingForLift = false }
            return []
        }
        if frame.touches.isEmpty {
            guard sessionActive else { return [] }
            sessionActive = false
            if continuing != nil { return endContinuing(.lifted) }
            if sessionDecided || frame.timestamp < lastTimestamp { return resolveContested() }
            for recognizer in recognizers where recognizer.state == .possible {
                recognizer.end(at: frame.timestamp)
            }
            return lifted(at: frame.timestamp, mayWait: mayWait)
        }

        var events: [GestureEvent] = []
        if !sessionActive {
            sessionActive = true
            sessionDecided = false
            onlyFrame = frame
            touchClicked = false
            restsInterrupted = false
            beginRecognizers(at: frame, rules)
            events += newTouchBegan(at: frame.timestamp)
        } else {
            if frame.timestamp < lastTimestamp {
                sessionDecided = true // rule 6
                if continuing != nil {
                    lastTimestamp = frame.timestamp
                    return endContinuing()
                }
            } else if !sessionDecided, let first = onlyFrame, isStale(first, before: frame) {
                beginRecognizers(at: frame, rules) // rule 5: the touch begins now
                staleFrame = first
                for case let tap as TapRecognizer in recognizers { tap.restarted(after: first) }
                // The touch begins now, not at its stale first frame: is it still in time to be the second tap?
                if waiting?.contested == true {
                    waiting?.contested = false
                    events += newTouchBegan(at: frame.timestamp)
                }
            } else if !sessionDecided, continuing == nil, touchRules?.isOutdated == true {
                events += contextChanged(at: frame, rules) // rule 16
            }
            onlyFrame = nil
        }
        mostFingers = max(mostFingers, frame.touches.count)
        if !sessionDecided { remember(frame) }
        lastTimestamp = frame.timestamp
        if let active = continuing {
            active.recognizer.update(with: frame)
            guard case .began = active.recognizer.state else { return endContinuing(active.recognizer.endReason) }
            return [.changed(active.trigger, progress: active.recognizer.progress)]
        }
        guard !sessionDecided else { return events + resolveContested() }
        for recognizer in recognizers where recognizer.state == .possible {
            recognizer.update(with: frame)
        }
        // The new touch can no longer be the second tap: the waiting one fires first (rule 9).
        if let waiting, waiting.contested, secondTapFailed(waiting) {
            events += resolveContested()
        }
        // In priority order: the first recognized gesture fires; the first continuous one that may begin, begins.
        for recognizer in recognizers {
            switch recognizer.state {
            case .recognized(let trigger):
                sessionDecided = true
                return events + resolveContested() + [.fired(trigger)]
            case .began(let trigger):
                guard let continuous = recognizer as? ContinuousGestureRecognizer else { continue }
                guard shouldBegin(trigger) else {
                    continuous.refuse()
                    continue
                }
                sessionDecided = true
                continuing = (continuous, trigger)
                return events + resolveContested() + [.began(trigger)]
            case .possible, .failed:
                continue
            }
        }
        if holdsArmed { events += holdTimerRequests() }
        return events
    }

    // MARK: - Holds (rule 12)

    /// A rest that began on this frame asks for its timer: `.holding` with a new token.
    private func holdTimerRequests() -> [GestureEvent] {
        var events: [GestureEvent] = []
        for case let hold as HoldRecognizer in recognizers {
            guard let after = hold.takeTimerRequest(at: lastTimestamp) else { continue }
            lastHoldToken += 1
            hold.token = lastHoldToken
            events.append(.holding(.trackpadHold(fingers: hold.fingers), token: lastHoldToken, after: after))
        }
        return events
    }

    /// The timer `token` of a rest ran out: its hold fires now, if the same fingers still rest and nothing else
    /// decided the touch; nothing otherwise (the token of a rest that ended, a lift, a reconfiguration).
    public func holdTimeUp(token: Int) -> [GestureEvent] {
        guard sessionActive, !sessionDecided, !waitingForLift, continuing == nil else { return [] }
        for case let hold as HoldRecognizer in recognizers where hold.token == token && hold.state == .possible {
            hold.timeUp()
            guard case .recognized(let trigger) = hold.state else { return [] }
            sessionDecided = true
            return resolveContested() + [.fired(trigger)]
        }
        return []
    }

    /// The token of the hold whose fingers rest now, if any (tests, replays, the touch visualizer's check).
    public var holdToken: Int? {
        for case let hold as HoldRecognizer in recognizers where hold.state == .possible && hold.token != nil {
            return hold.token
        }
        return nil
    }

    /// Pause or sleep (rules 12 and 15): no hold, no tap beside resting fingers and no drawn shape of the touch under
    /// way fires, even after the condition ended. The touch goes on for everything else.
    public func interruptRests() {
        if sessionActive { restsInterrupted = true }
        failRests()
    }

    private func failRests() {
        for case let hold as HoldRecognizer in recognizers { hold.interrupt() }
        for case let tipTap as TipTapRecognizer in recognizers { tipTap.interrupt() }
        for case let shape as ShapeRecognizer in recognizers { shape.interrupt() }
    }

    // MARK: - Double taps (rule 9)

    /// The wait named `token` is over (the timer). Fires the waiting tap unless a new touch has begun in
    /// time, which then decides; nothing for a token that is no longer waiting.
    public func expireWaitingTap(token: Int) -> [GestureEvent] {
        guard let waiting, waiting.token == token, !waiting.contested else { return [] }
        return resolveWaiting()
    }

    /// Forgets the waiting tap without firing it (Pause, sleep). A touch under way goes on as if no tap had
    /// waited: it can be no second tap.
    public func dropWaitingTap() {
        waiting = nil
    }

    /// The token of the tap waiting for a second one, if any (tests, replays).
    public var waitingToken: Int? { waiting?.token }

    /// The first frame of a new touch: within the interval it may be the second tap; later, the waiting tap
    /// fires now (its timer was late or the frames' clock runs ahead of it).
    private func newTouchBegan(at timestamp: Double) -> [GestureEvent] {
        guard let current = waiting else { return [] }
        let gap = timestamp - current.liftTime
        // Rule 16: a second tap only if this touch still arms the double tap (always so unless a rule stopped applying).
        if gap >= 0, gap <= settings.doubleTapInterval, wantsDoubleTap(fingers: current.fingers, zone: current.tap.tapZone) {
            waiting?.contested = true
            return []
        }
        return resolveWaiting()
    }

    /// The new touch cannot be the second tap any more: its tap recognizer failed.
    private func secondTapFailed(_ waiting: WaitingTap) -> Bool {
        guard let tap = tapRecognizer(fingers: waiting.fingers) else { return true }
        return tap.state == .failed
    }

    private func tapRecognizer(fingers: Int) -> TapRecognizer? {
        for case let tap as TapRecognizer in recognizers where tap.fingers == fingers { return tap }
        return nil
    }

    /// Fires the waiting tap if the touch under way had contested it; nothing otherwise.
    private func resolveContested() -> [GestureEvent] {
        guard waiting?.contested == true else { return [] }
        return resolveWaiting()
    }

    /// The waiting tap fires as a single tap, if any rule uses a single tap with its fingers; otherwise it
    /// ends without firing (`.expired`).
    private func resolveWaiting() -> [GestureEvent] {
        guard let current = waiting else { return [] }
        waiting = nil
        return singleTapFingers.contains(current.fingers) ? [.resolved(current.tap)] : [.expired(current.tap)]
    }

    /// The lift of a session that nothing decided before: taps decide now.
    private func lifted(at timestamp: Double, mayWait: (Trigger) -> Bool) -> [GestureEvent] {
        guard let (trigger, recognizer) = firstRecognized() else { return resolveContested() }
        if let current = waiting, current.contested {
            if case .trackpadTap(let fingers, _) = trigger, fingers == current.fingers,
               let tap = recognizer as? TapRecognizer,
               settings.taps.geometry(for: device).distance(tap.landing, current.landing)
                   <= settings.taps.geometry(for: device).doubleTapMaxDistance {
                waiting = nil
                return [.fired(.trackpadDoubleTap(fingers: fingers, zone: current.tap.tapZone))]
            }
            // Not the second tap: the first fires, then this one is judged on its own.
            return resolveWaiting() + decide(trigger, recognizer, liftedAt: timestamp, mayWait: mayWait)
        }
        return resolveWaiting() + decide(trigger, recognizer, liftedAt: timestamp, mayWait: mayWait)
    }

    /// A tap that a double-tap rule may want waits; a tap that no single-tap rule uses fires nothing;
    /// everything else fires.
    private func decide(_ trigger: Trigger, _ recognizer: GestureRecognizer, liftedAt timestamp: Double,
                        mayWait: (Trigger) -> Bool) -> [GestureEvent] {
        guard case .trackpadTap(let fingers, let zone) = trigger, let tap = recognizer as? TapRecognizer else {
            return [.fired(trigger)]
        }
        guard wantsDoubleTap(fingers: fingers, zone: zone), mayWait(.trackpadDoubleTap(fingers: fingers, zone: zone)) else {
            return singleTapFingers.contains(fingers) ? [.fired(trigger)] : []
        }
        lastToken += 1
        waiting = WaitingTap(token: lastToken, tap: trigger, fingers: fingers, landing: tap.landing, liftTime: timestamp)
        return [.waiting(trigger, token: lastToken, after: settings.doubleTapInterval + Self.waitSlack)]
    }

    /// An armed double-tap rule covers a tap with these fingers in this zone: one for the whole trackpad, for
    /// the zone itself, or for a zone that holds it (`TapZone.lessSpecificZones`).
    private func wantsDoubleTap(fingers: Int, zone: TapZone?) -> Bool {
        guard let zones = doubleTapZones[fingers] else { return false }
        if zones.contains(nil) { return true }
        guard let zone else { return false }
        return zones.contains(zone) || zone.lessSpecificZones.contains { zones.contains($0) }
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

    private func firstRecognized() -> (Trigger, GestureRecognizer)? {
        for recognizer in recognizers {
            if case .recognized(let trigger) = recognizer.state {
                return (trigger, recognizer)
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
    /// The continuous gesture is over, and how (ADR-0044). Exactly once after every `began`.
    case ended(Trigger, reason: GestureEndReason)
    /// A tap waits for a second one (GestureArbiter rule 9, ADR-0039): call `expireWaitingTap(token:)` after
    /// `after` seconds. Nothing has fired yet.
    case waiting(Trigger, token: Int, after: Double)
    /// A tap that waited fires as a single tap after all, late: the wait ran out or the next touch was no
    /// second tap. It belongs to the touch that ended before, not to the frame it came with.
    case resolved(Trigger)
    /// A tap that waited ended without firing: no second tap came and no rule uses a single tap with its
    /// fingers (only double-tap rules do). Like `resolved`, it belongs to the touch before.
    case expired(Trigger)
    /// Fingers landed together and rest (GestureArbiter rule 12, ADR-0043): call `holdTimeUp(token:)` after
    /// `after` seconds; the hold fires then if they still rest. Nothing has fired yet.
    case holding(Trigger, token: Int, after: Double)

    /// The trigger that fires with this event: a discrete gesture, a waiting tap that fires after all, or a
    /// continuous gesture when it begins.
    public var firedTrigger: Trigger? {
        switch self {
        case .fired(let trigger), .began(let trigger), .resolved(let trigger): return trigger
        case .changed, .ended, .waiting, .expired, .holding: return nil
        }
    }
}

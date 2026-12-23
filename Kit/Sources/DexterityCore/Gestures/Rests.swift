import Foundation

/// Holds (#57, ADR-0043). The one place for their thresholds; `GestureSettings.hold`. Not written to
/// config.json: tuned on recordings, in code.
///
/// Every value here is a guess. The real fixtures (taps, swipes, scrolls, pointing and resting hands on a Magic
/// Trackpad, none of them a hold) were measured against them; the numbers are in ADR-0043. There are no
/// recordings of holds yet (`Fixtures/touches/README.md`).
public struct HoldSettings: Hashable, Sendable {
    /// The finger counts a hold can have. One resting finger is every moment of pointing and clicking.
    public static let fingerCounts: ClosedRange<Int> = 2...5

    /// Seconds the fingers rest, from the frame on which all of them press, before the hold fires. Longer than
    /// a tap may last (`GestureSettings.tapMaxDuration`) and than an edge swipe may wait (`edgeMaxDuration`).
    public var duration: Double
    /// All fingers land within this many seconds of the first: a hand put down, not fingers gathering one by one.
    public var maxLandingSpread: Double
    /// How far each finger may move from where it was when all had landed, in millimetres where the device
    /// reports its size ...
    public var maxMovementMM: Double
    /// ... and as a fraction of the trackpad where it does not.
    public var maxMovementFallback: Double

    public init(duration: Double = 0.6, maxLandingSpread: Double = 0.15, maxMovementMM: Double = 3,
                maxMovementFallback: Double = 0.02) {
        self.duration = duration
        self.maxLandingSpread = maxLandingSpread
        self.maxMovementMM = maxMovementMM
        self.maxMovementFallback = maxMovementFallback
    }
}

/// Taps beside resting fingers (#57, ADR-0043). The one place for their thresholds; `GestureSettings.tipTap`.
/// Not written to config.json. The tapping finger is a tap as ADR-0039 defines one: `tapMaxDuration`,
/// `TapSettings.smallTapMaxMovementMM` and `smallTapMaxContactSize`. Every value here is a guess; there are no
/// recordings of such taps yet.
public struct TipTapSettings: Hashable, Sendable {
    /// The numbers of resting fingers a tap beside them can have.
    public static let restingCounts: ClosedRange<Int> = 1...3

    /// Seconds the resting fingers must have rested (the same fingers, down and still) when the tapping finger
    /// lands. At least `GestureSettings.tapMaxDuration`, so a tap of all the fingers is never one.
    public var minRest: Double
    /// How far a resting finger may move from where it rests, in millimetres where the device reports its size
    /// ...
    public var restMaxMovementMM: Double
    /// ... and as a fraction of the trackpad where it does not.
    public var restMaxMovementFallback: Double
    /// The tapping finger lands at least this far to the side of the nearest resting finger (horizontally), in
    /// millimetres where the device reports its size ...
    public var minSideDistanceMM: Double
    /// ... and as a fraction of the trackpad's width where it does not.
    public var minSideDistanceFallback: Double
    /// ... and at most this many degrees above or below level with that finger: beside it, not above or below.
    public var maxSideAngle: Double

    public init(minRest: Double = 0.3, restMaxMovementMM: Double = 3, restMaxMovementFallback: Double = 0.02,
                minSideDistanceMM: Double = 8, minSideDistanceFallback: Double = 0.05, maxSideAngle: Double = 45) {
        self.minRest = minRest
        self.restMaxMovementMM = restMaxMovementMM
        self.restMaxMovementFallback = restMaxMovementFallback
        self.minSideDistanceMM = minSideDistanceMM
        self.minSideDistanceFallback = minSideDistanceFallback
        self.maxSideAngle = maxSideAngle
    }
}

extension TouchPoint {
    /// Presses on the surface, or says nothing about it (recordings made before #53): 3–5 finger gestures never
    /// needed the phases, and a hold does not either.
    var pressesOrUnknown: Bool { phase.map(\.isPressing) ?? true }
}

/// N fingers land together and rest still (#57, ADR-0043). Discrete: fires once, while the fingers are still
/// down, `HoldSettings.duration` after all of them pressed.
///
/// - **Landing.** All N fingers press within `maxLandingSpread` of the touch's first frame; more than N fingers
///   at any moment fail it. Fingers that gather one by one (a resting hand) are no hold.
/// - **Resting.** From the frame on which all N press, each finger stays within `maxMovement` of where it was
///   then, and the same N fingers stay down and pressing. A finger that lifts, lands or lets go (its phase is
///   no longer making or touching) ends it (`holdTooShort`, the same whether one finger lifts first or all at
///   once); one that moves fails it (`restMoved`).
/// - **The time.** It is recognized on the first frame, with the same N fingers still down and still, at least
///   `duration` after the rest began. Frames may stop while fingers rest perfectly still, so the arbiter also
///   asks for a timer when the rest begins (`takeTimerRequest`) and calls `timeUp` when it runs out
///   (GestureArbiter rule 12). A lift is never a hold: the hold must have fired while the fingers were down.
/// - **Never**: with a mouse button down (`TouchFrame.pressed`) or a click of the trackpad (`clicked()`), with a
///   contact larger than a finger where sizes are reported (a palm), or after the arbiter interrupted it
///   (Pause, sleep: `interrupt()`).
public final class HoldRecognizer: AnchoredRecognizer {
    public let fingers: Int
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "hold.\(fingers)" }
    public var kind: GestureKind? { .hold(fingers: fingers) }
    /// After the swipe (20) and before the tap (30): GestureArbiter rule 12. It needs still fingers, every
    /// gesture that is recognized mid-touch needs moving ones, so none is ever recognized on the same frame.
    public var priority: Int { 26 }

    private var scale: (x: Double, y: Double)
    private var firstTime = 0.0
    private var maxFingers = 0
    /// Where each finger was when all had landed and pressed; empty before. At most `fingers` entries.
    private var anchors: [(id: Int, x: Double, y: Double)] = []
    /// When all fingers had landed and pressed: the hold's time runs from here. nil before.
    public private(set) var restingSince: Double?
    /// The rest began on the last frame and the arbiter has not been told yet.
    private var timerWanted = false
    /// The arbiter's number of this rest's timer (GestureArbiter rule 12).
    var token: Int?

    public init(fingers: Int, device: TouchDevice? = nil, settings: GestureSettings) {
        self.fingers = fingers
        self.device = device
        self.settings = settings
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        anchors.reserveCapacity(fingers)
    }

    private var inMillimetres: Bool { scale.x > 1 }
    private var maxMovement: Double {
        inMillimetres ? settings.hold.maxMovementMM : settings.hold.maxMovementFallback
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        firstTime = frame.timestamp
        maxFingers = 0
        anchors.removeAll(keepingCapacity: true)
        restingSince = nil
        timerWanted = false
        token = nil
        check(frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        check(frame)
    }

    private func distance(_ touch: TouchPoint, _ anchor: (id: Int, x: Double, y: Double)) -> Double {
        let dx = (touch.x - anchor.x) * scale.x, dy = (touch.y - anchor.y) * scale.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private func check(_ frame: TouchFrame) {
        guard state == .possible else { return }
        let count = frame.touches.count
        maxFingers = max(maxFingers, count)
        if maxFingers > fingers {
            fail(.tooManyFingers(touched: maxFingers))
            return
        }
        if frame.pressed == true {
            fail(.holdClicked)
            return
        }
        for touch in frame.touches {
            if let size = touch.size, size > settings.taps.smallTapMaxContactSize {
                fail(.holdTooLarge)
                return
            }
        }
        guard let since = restingSince else {
            // Landing: all N fingers down and pressing.
            guard count == fingers, frame.touches.allSatisfy(\.pressesOrUnknown) else { return }
            guard frame.timestamp - firstTime <= settings.hold.maxLandingSpread else {
                fail(.holdLandedApart(limit: settings.hold.maxLandingSpread))
                return
            }
            for touch in frame.touches { anchors.append((touch.id, touch.x, touch.y)) }
            restingSince = frame.timestamp
            timerWanted = true
            return
        }
        // Resting: the same N fingers, down, pressing and still.
        guard count == fingers else {
            fail(.holdTooShort(held: frame.timestamp - since, needed: settings.hold.duration))
            return
        }
        for touch in frame.touches {
            guard let anchor = anchors.first(where: { $0.id == touch.id }), touch.pressesOrUnknown else {
                fail(.holdTooShort(held: frame.timestamp - since, needed: settings.hold.duration))
                return
            }
            if distance(touch, anchor) > maxMovement {
                fail(.restMoved(limit: maxMovement, inMillimetres: inMillimetres))
                return
            }
        }
        if frame.timestamp - since >= settings.hold.duration {
            state = .recognized(.trackpadHold(fingers: fingers))
        }
    }

    /// The rest began on the last frame: how long until the hold fires, once; nil otherwise. The arbiter starts
    /// a timer with it. `time` is the last frame's: a rest replayed after the rules changed (rule 16) began earlier,
    /// and only what is left of its time is waited for.
    func takeTimerRequest(at time: Double) -> Double? {
        guard timerWanted, state == .possible else { return nil }
        timerWanted = false
        return max(0, settings.hold.duration - max(0, time - (restingSince ?? time)))
    }

    func takeOver(_ old: GestureRecognizer) -> Bool {
        guard let old = old as? HoldRecognizer else { return false }
        state = old.state
        miss = old.miss
        scale = old.scale
        firstTime = old.firstTime
        maxFingers = old.maxFingers
        anchors = old.anchors
        restingSince = old.restingSince
        timerWanted = old.timerWanted
        token = old.token
        return true
    }

    /// The timer of this rest ran out (GestureArbiter rule 12): the fingers have rested the whole time, since no
    /// frame said otherwise.
    func timeUp() {
        guard state == .possible, restingSince != nil else { return }
        state = .recognized(.trackpadHold(fingers: fingers))
    }

    /// Pause or sleep while the fingers rest: no hold in this touch.
    public func interrupt() {
        guard state == .possible else { return }
        fail(.restInterrupted)
    }

    /// The mouse tap saw these fingers click the trackpad (#56): a click, not a hold.
    public func clicked() {
        guard state == .possible else { return }
        fail(.holdClicked)
    }

    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
        token = nil
        timerWanted = false
    }

    /// The fingers lifted before the hold fired. A lift is never a hold, even when the fingers rested long
    /// enough: the timer fires while they are down (a lift after a gap in the frames could follow a stale one).
    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        if let since = restingSince {
            fail(.holdTooShort(held: timestamp - since, needed: settings.hold.duration))
        } else if maxFingers < fingers {
            fail(.tooFewFingers(touched: maxFingers))
        } else if timestamp - firstTime <= settings.hold.maxLandingSpread {
            // All of them were there in time but never pressed together: they did not rest at all.
            fail(.holdTooShort(held: 0, needed: settings.hold.duration))
        } else {
            fail(.holdLandedApart(limit: settings.hold.maxLandingSpread))
        }
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
        timerWanted = false
    }
}

/// One to three fingers rest, and one other finger taps beside them (#57, ADR-0043; other apps call it a
/// "tip-tap"). Discrete: fires when the tapping finger lifts, while the resting fingers are still down.
///
/// - **Resting.** While at most `resting` fingers are down, they rest: the same fingers, each within
///   `restMaxMovement` of where it rests. A finger that lands, lifts or moves starts the rest over, so a finger
///   that pointed and then stopped rests from when it stopped.
/// - **The tap.** One more finger lands while exactly `resting` fingers rest and have rested `minRest`; less,
///   or several landing at once (a two-finger tap or scroll) fails it for the touch. From then on: the resting
///   fingers stay down and still; the tapping finger lifts within `tapMaxDuration`, moves at most the small
///   tap's `smallTapMaxMovement`, pressed on the surface, is no palm, and no button goes down. Like a tap with one
///   finger (ADR-0039) it needs the phases and the button state: a recording without them never shows one.
/// - **The side**, at the lift, from where the tapping finger landed: left of the leftmost resting finger or
///   right of the rightmost; between them is neither (`tipTapBetween`). It must be at least `minSideDistance`
///   to the side of that finger and at most `maxSideAngle` above or below level with it.
/// - A resting finger that lifts before the tapping one, or with it, makes it none (the same reason whether it
///   lifts a frame before or all lift at once).
public final class TipTapRecognizer: AnchoredRecognizer {
    public let resting: Int
    public var sides: Set<TipTapSide>
    public let device: TouchDevice?
    public var settings: GestureSettings
    public private(set) var state: RecognizerState = .possible
    public private(set) var miss: GestureMiss?
    public var id: String { "tipTap.\(resting)" }
    public var kind: GestureKind? { .tipTap(resting: resting) }
    /// After the hold (26), before the tap (30): GestureArbiter rule 12.
    public var priority: Int { 27 }

    private var scale: (x: Double, y: Double)
    private var maxFingers = 0
    /// The fingers that rest now and where; at most `resting` entries while no finger taps.
    private var rest: [(id: Int, x: Double, y: Double)] = []
    private var restSince = 0.0
    /// The tapping finger: where and when it landed, and whether it pressed on the surface.
    private var tapper: (id: Int, x: Double, y: Double, landed: Double, contact: Bool)?
    private var phaseUnknown = false
    private var buttonKnown = false

    public init(resting: Int, sides: Set<TipTapSide>, device: TouchDevice? = nil, settings: GestureSettings) {
        self.resting = resting
        self.sides = sides
        self.device = device
        self.settings = settings
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        rest.reserveCapacity(resting + 1)
    }

    private var inMillimetres: Bool { scale.x > 1 }
    private var restMaxMovement: Double {
        inMillimetres ? settings.tipTap.restMaxMovementMM : settings.tipTap.restMaxMovementFallback
    }
    private var tapMaxMovement: Double {
        inMillimetres ? settings.taps.smallTapMaxMovementMM : settings.taps.smallTapMaxMovementFallback
    }
    private var minSideDistance: Double {
        inMillimetres ? settings.tipTap.minSideDistanceMM : settings.tipTap.minSideDistanceFallback
    }

    public func begin(at frame: TouchFrame) {
        state = .possible
        miss = nil
        scale = device?.millimetreScale ?? (x: 1, y: 1)
        maxFingers = 0
        rest.removeAll(keepingCapacity: true)
        restSince = frame.timestamp
        tapper = nil
        phaseUnknown = false
        buttonKnown = false
        check(frame)
    }

    public func update(with frame: TouchFrame) {
        guard state == .possible else { return }
        check(frame)
    }

    private func distance(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Double {
        let dx = (ax - bx) * scale.x, dy = (ay - by) * scale.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private func check(_ frame: TouchFrame) {
        guard state == .possible else { return }
        let count = frame.touches.count
        maxFingers = max(maxFingers, count)
        if count > resting + 1 {
            fail(.tooManyFingers(touched: count))
            return
        }
        if frame.pressed != nil { buttonKnown = true }
        if frame.pressed == true {
            fail(.tapClicked)
            return
        }
        if let tapper {
            follow(frame, tapper: tapper)
        } else if count == resting + 1 {
            landed(frame)
        } else {
            keepResting(frame)
        }
    }

    /// At most `resting` fingers and no tap: they rest. A finger that lands, lifts or moves starts it over, and
    /// so does one that does not press on the surface (hovering, or already leaving): it has not rested.
    private func keepResting(_ frame: TouchFrame) {
        var changed = frame.touches.count != rest.count
        if !changed {
            for touch in frame.touches {
                guard touch.pressesOrUnknown, let anchor = rest.first(where: { $0.id == touch.id }),
                      distance(touch.x, touch.y, anchor.x, anchor.y) <= restMaxMovement else {
                    changed = true
                    break
                }
            }
        }
        guard changed else { return }
        rest.removeAll(keepingCapacity: true)
        for touch in frame.touches { rest.append((touch.id, touch.x, touch.y)) }
        restSince = frame.timestamp
    }

    /// `resting + 1` fingers and no tap yet: one finger landed beside the resting ones, or several landed at once.
    private func landed(_ frame: TouchFrame) {
        let restComplete = rest.count == resting
            && rest.allSatisfy { anchor in frame.touches.contains { $0.id == anchor.id } }
        guard restComplete else {
            // Fingers landing together (a tap or a scroll with all of them): nothing rested before.
            fail(.tipTapNotRested(rested: 0, needed: settings.tipTap.minRest))
            return
        }
        let rested = frame.timestamp - restSince
        guard rested >= settings.tipTap.minRest else {
            fail(.tipTapNotRested(rested: rested, needed: settings.tipTap.minRest))
            return
        }
        guard restStill(frame) else { return }
        guard let new = frame.touches.first(where: { touch in !rest.contains { $0.id == touch.id } }) else { return }
        if let size = new.size, size > settings.taps.smallTapMaxContactSize {
            fail(.tapTooLarge)
            return
        }
        if new.phase == nil { phaseUnknown = true }
        tapper = (new.id, new.x, new.y, frame.timestamp, new.phase?.isContact == true)
    }

    /// The resting fingers are all down, pressing on the surface, no larger than a finger and within
    /// `restMaxMovement` of where they rest; fails it otherwise. As a hold's fingers (`HoldRecognizer`): a
    /// resting finger that is already leaving lifted with the tapping one, and a palm is no resting finger.
    private func restStill(_ frame: TouchFrame) -> Bool {
        for anchor in rest {
            guard let touch = frame.touches.first(where: { $0.id == anchor.id }), touch.pressesOrUnknown else {
                fail(.tipTapRestLifted)
                return false
            }
            if let size = touch.size, size > settings.taps.smallTapMaxContactSize {
                fail(.tapTooLarge)
                return false
            }
            if distance(touch.x, touch.y, anchor.x, anchor.y) > restMaxMovement {
                fail(.restMoved(limit: restMaxMovement, inMillimetres: inMillimetres))
                return false
            }
        }
        return true
    }

    /// A frame while the tapping finger is (or was until now) down.
    private func follow(_ frame: TouchFrame, tapper: (id: Int, x: Double, y: Double, landed: Double, contact: Bool)) {
        guard restStill(frame) else { return }
        guard let touch = frame.touches.first(where: { $0.id == tapper.id }) else {
            decide(liftedAt: frame.timestamp, tapper: tapper)
            return
        }
        if let size = touch.size, size > settings.taps.smallTapMaxContactSize {
            fail(.tapTooLarge)
            return
        }
        if let phase = touch.phase {
            if phase.isContact { self.tapper?.contact = true }
        } else {
            phaseUnknown = true
        }
        if distance(touch.x, touch.y, tapper.x, tapper.y) > tapMaxMovement {
            fail(.tipTapFingerMoved(limit: tapMaxMovement, inMillimetres: inMillimetres))
            return
        }
        if frame.timestamp - tapper.landed > settings.tapMaxDuration {
            fail(.tapTooLong(limit: settings.tapMaxDuration))
        }
    }

    /// The tapping finger lifted, the resting ones are still down and still: which side, if any.
    private func decide(liftedAt timestamp: Double, tapper: (id: Int, x: Double, y: Double, landed: Double, contact: Bool)) {
        guard timestamp - tapper.landed <= settings.tapMaxDuration else {
            fail(.tapTooLong(limit: settings.tapMaxDuration))
            return
        }
        guard !phaseUnknown, buttonKnown else {
            fail(.tipTapContactUnknown)
            return
        }
        guard tapper.contact else {
            fail(.tapNoContact)
            return
        }
        guard var leftmost = rest.first else { return }
        var rightmost = leftmost
        for anchor in rest.dropFirst() {
            if anchor.x < leftmost.x { leftmost = anchor }
            if anchor.x > rightmost.x { rightmost = anchor }
        }
        let side: TipTapSide
        let nearest: (id: Int, x: Double, y: Double)
        if tapper.x < leftmost.x {
            side = .left
            nearest = leftmost
        } else if tapper.x > rightmost.x {
            side = .right
            nearest = rightmost
        } else {
            fail(.tipTapBetween)
            return
        }
        let dx = abs(tapper.x - nearest.x) * scale.x, dy = abs(tapper.y - nearest.y) * scale.y
        let angle = atan2(dy, dx) * 180 / .pi
        guard angle <= settings.tipTap.maxSideAngle else {
            fail(.tipTapNotBeside(angle: angle, limit: settings.tipTap.maxSideAngle))
            return
        }
        guard dx >= minSideDistance else {
            fail(.tipTapTooClose(distance: dx, needed: minSideDistance, inMillimetres: inMillimetres))
            return
        }
        if sides.contains(side) {
            state = .recognized(.trackpadTipTap(resting: resting, side: side))
        } else {
            fail(.otherDirection)
        }
    }

    func takeOver(_ old: GestureRecognizer) -> Bool {
        guard let old = old as? TipTapRecognizer else { return false }
        state = old.state
        miss = old.miss
        scale = old.scale
        maxFingers = old.maxFingers
        rest = old.rest
        restSince = old.restSince
        tapper = old.tapper
        phaseUnknown = old.phaseUnknown
        buttonKnown = old.buttonKnown
        return true
    }

    /// Armed late in an old touch: the fingers rest from now, and only a finger that lands later can tap.
    func beginLate(at frame: TouchFrame) { begin(at: frame) }

    /// Pause or sleep while the fingers rest: nothing of this touch fires after it.
    public func interrupt() {
        guard state == .possible else { return }
        fail(.restInterrupted)
    }

    /// The mouse tap saw these fingers click the trackpad (#56): a click, not a tap.
    public func clicked() {
        guard state == .possible else { return }
        fail(.tapClicked)
    }

    /// The touch was abandoned (a palm, ADR-0047): nothing of it may be read or go on. Its data is replaced by `begin` at the
    /// next touch.
    public func abandon() {
        state = .failed
    }

    /// All fingers lifted: with a tapping finger down, the resting ones lifted with it.
    public func end(at timestamp: Double) {
        guard state == .possible else { return }
        if tapper != nil {
            fail(.tipTapRestLifted)
        } else {
            fail(.tooFewFingers(touched: maxFingers))
        }
    }

    private func fail(_ reason: GestureMiss) {
        state = .failed
        miss = reason
    }
}

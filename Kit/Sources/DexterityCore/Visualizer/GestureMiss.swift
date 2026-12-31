import Foundation

/// Which gesture a recognizer watches for, without the details a rule adds (direction, zone, edge).
/// The touch visualizer (#54) names a recognizer by it: "For a 4-finger tap: …".
public enum GestureKind: Hashable, Sendable {
    case tap(fingers: Int)
    case swipe(fingers: Int)
    case pinch(fingers: Int)
    case edgeSlide
    /// Fingers sliding with the level following them (#84): the swipe's measurement, either axis.
    case slide(fingers: Int)
    /// Fingers turning with the level following them (#86): the rotation's measurement, either way.
    case turn(fingers: Int)
    /// Fingers moving apart or together with the level following them (#91): the pinch's measurement, either way.
    case spread(fingers: Int)
    /// A shape drawn with the finger or fingers (#61, ADR-0046): one finger with keys held, or 3-5 fingers.
    case shape(fingers: Int)
    /// A two-finger swipe in from an edge (#58).
    case edgeSwipe
    /// Fingers turning around their centre (#59).
    case rotate(fingers: Int)
    /// Fingers landing together and resting (#57).
    case hold(fingers: Int)
    /// A tap beside this many resting fingers (#57): made with one finger more.
    case tipTap(resting: Int)
    /// A click or a Force Click of the trackpad (#56): decided by the mouse tap, not by a recognizer.
    case click(fingers: Int)

    /// How many fingers the gesture is made with.
    public var fingers: Int {
        switch self {
        case .tap(let n), .swipe(let n), .pinch(let n), .click(let n), .rotate(let n), .hold(let n), .slide(let n), .turn(let n), .spread(let n), .shape(let n): return n
        case .tipTap(let resting): return resting + 1
        case .edgeSlide: return 1
        case .edgeSwipe: return EdgeSwipeRecognizer.fingers
        }
    }

    /// The kind of a trigger a rule can have; nil for a key combo.
    public init?(_ trigger: Trigger) {
        switch trigger {
        case .trackpadTap(let n, _): self = .tap(fingers: n)
        // A double tap is two taps of the tap recognizer (#55): its reasons are the tap's.
        case .trackpadDoubleTap(let n, _): self = .tap(fingers: n)
        case .trackpadSwipe(let n, _): self = .swipe(fingers: n)
        case .trackpadPinch(let n, _): self = .pinch(fingers: n)
        case .trackpadEdgeSlide: self = .edgeSlide
        case .trackpadSlide(let n, _): self = .slide(fingers: n)
        case .trackpadTurn(let n): self = .turn(fingers: n)
        case .trackpadSpread(let n): self = .spread(fingers: n)
        case .trackpadShape(_, let n, _): self = .shape(fingers: n)
        case .trackpadEdgeSwipe: self = .edgeSwipe
        case .trackpadRotate(let n, _): self = .rotate(fingers: n)
        case .trackpadHold(let n): self = .hold(fingers: n)
        case .trackpadTipTap(let resting, _): self = .tipTap(resting: resting)
        case .trackpadClick(let n, _), .trackpadForceClick(let n, _): self = .click(fingers: n)
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText, .modifierTap, .mouseButton, .screenEdge, .systemEvent: return nil
        }
    }

    /// "4-finger tap", "4-finger swipe", "Edge slide".
    public var title: String {
        switch self {
        case .tap(let n): return Trigger.trackpadTap(fingers: n).title
        case .swipe(let n): return Loc.format("%lld-finger swipe", n, comment: "Touch Visualizer: a swipe with this many fingers, in any direction. A noun phrase, like “4-finger tap”.")
        case .pinch(let n): return Loc.format("%lld-finger pinch", n, comment: "Touch Visualizer: a pinch with this many fingers, in or out. A noun phrase, like “4-finger tap”.")
        case .slide(let n): return Loc.format("%lld-finger slide", n, comment: "Touch Visualizer: this many fingers sliding on the trackpad with a level (volume, brightness) following them, either way. A noun phrase, like “4-finger tap”.")
        case .turn(let n): return Loc.format("%lld-finger turn", n, comment: "Trigger: this many fingers turn around their centre on the trackpad, like a knob, and something (the volume, the brightness) follows the turn while they move: clockwise is more. A noun phrase: it also stands first in the rule sentence. “Rotate” is the macOS trackpad gesture of turning a picture; this is a different gesture, so do not use that name.")
        case .spread(let n): return Trigger.trackpadSpread(fingers: n).title
        case .shape(let n): return Loc.format("Drawn shape with %lld fingers", n, comment: "Touch Visualizer: a shape drawn on the trackpad (one finger with modifier keys held, or 3-5 fingers), named by how many fingers draw it. A noun phrase, like “4-finger tap”. Plural.")
        case .edgeSlide: return Loc.string("Edge slide", comment: "Section of the trigger list: one finger slides along an edge of the trackpad to change brightness or volume. A noun.")
        case .edgeSwipe: return Loc.string("Two-finger swipe in from an edge", comment: "Touch Visualizer: two fingers land at an edge of the trackpad and swipe into it, from any edge. A noun phrase, like “4-finger tap”.")
        case .rotate(let n): return Loc.format("%lld-finger rotate", n, comment: "Touch Visualizer: this many fingers turning around their centre, either way. A noun phrase, like “4-finger tap”. “Rotate” is the macOS trackpad gesture: use its name.")
        case .hold(let n): return Trigger.trackpadHold(fingers: n).title
        case .tipTap(let resting): return Loc.format("Tap beside %lld resting fingers", resting, comment: "Touch Visualizer: one or more fingers rest on the trackpad and one other finger taps beside them, to the left or the right. The number is how many fingers rest. A noun phrase, like “4-finger tap”. Other apps call it “tip-tap”; describe it plainly instead.")
        case .click(let n): return Trigger.trackpadClick(fingers: n).title
        }
    }

    /// Order in which the visualizer lists them: taps, swipes, pinches, rotations, holds, taps beside resting
    /// fingers, then the edge slide.
    var order: Int {
        switch self {
        case .tap: return 0
        case .swipe: return 1
        case .pinch: return 2
        case .rotate: return 3
        case .hold: return 4
        case .tipTap: return 5
        case .edgeSlide: return 6
        case .edgeSwipe: return 7
        case .click: return 8
        case .slide: return 9
        case .turn: return 10
        case .spread: return 11
        case .shape: return 12
        }
    }
}

/// Why a recognizer failed in a touch session (#54). Each recognizer says it itself, with the threshold it
/// used, at the moment it fails; nothing else keeps a copy of the thresholds. Distances of taps, swipes and
/// pinches are in units of the trackpad's size (0…1), as the recognizers measure them; an edge slide's are
/// in millimetres where the device reports its size (`EdgeSlideSettings.Geometry`).
///
/// Setting it costs nothing the recognizers did not do already: no allocation, no extra measurement.
public enum GestureMiss: Hashable, Sendable {
    /// The fingers stayed down longer than a tap may last.
    case tapTooLong(limit: Double)
    /// Not every finger had landed when the time a tap may last was over.
    case tapLastFingerLate(limit: Double)
    /// The fingers moved farther than a tap may.
    case tapMoved(limit: Double)
    /// One finger of a 1- or 2-finger tap moved farther than it may (#55): millimetres when the device
    /// reports its size, else a fraction of the trackpad.
    case tapFingerMoved(limit: Double, inMillimetres: Bool)
    /// A mouse button went down while the fingers pressed: a physical click, not a tap (#55).
    case tapClicked
    /// A contact larger than a finger, such as a palm (#55).
    case tapTooLarge
    /// A finger came near the trackpad but never pressed on it (#55).
    case tapNoContact
    /// The touch did not say whether the fingers pressed or whether the trackpad was clicked (a recording
    /// made before #55), so it cannot be a 1- or 2-finger tap.
    case tapContactUnknown
    /// More fingers touched than the gesture is made with.
    case tooManyFingers(touched: Int)
    /// Fewer fingers touched than the gesture is made with.
    case tooFewFingers(touched: Int)
    /// The fingers lifted before they had moved far enough for a swipe.
    case swipeTooShort(moved: Double, needed: Double)
    /// The fingers moved apart or together while moving: neither a clean swipe nor a pinch.
    case swipeSpreadChanged
    /// A swipe or pinch in a direction no rule uses (only where the recognizer was armed for some directions).
    case otherDirection
    /// The fingers moved as a group: a swipe, not a pinch.
    case pinchMoved
    /// The fingers lifted before they had moved apart or together enough for a pinch.
    case pinchTooSmall(change: Double, needed: Double)
    /// An edge slide starts with one finger alone; this touch began with more.
    case edgeNotAlone(fingers: Int)
    /// The finger landed outside the edge strips. Millimetres when the device size is known, else nil.
    case edgeOutsideStrip(distanceMM: Double?, stripMM: Double?)
    /// A second finger touched before or during the slide.
    case edgeSecondFinger
    /// The finger rested too long before it began to slide.
    case edgeTooSlow(limit: Double)
    /// The finger moved across or inwards instead of along the edge.
    case edgeAcross(angle: Double, limit: Double)
    /// The finger lifted before it had slid far enough to start.
    case edgeLiftedEarly
    /// Diagonals armed (#58): the swipe went between a straight and a diagonal direction, so neither fired.
    /// Degrees off the nearest straight direction, and the limits of both.
    case swipeBetweenDirections(offStraight: Double, straightMax: Double, diagonalMin: Double)
    /// No finger of a swipe from the edge landed in the strip of an edge a rule uses (#58). Millimetres to
    /// the nearest such edge, and the strip's width, when the device size is known; else nil.
    case edgeSwipeOutsideStrip(distanceMM: Double?, stripMM: Double?)
    /// The two fingers of a swipe from the edge landed too far apart in time.
    case edgeSwipeLandedApart(limit: Double)
    /// The fingers rested at the edge too long before they swiped.
    case edgeSwipeTooSlow(limit: Double)
    /// The fingers moved along the edge or away from it, not into the trackpad.
    case edgeSwipeNotInward(angle: Double, limit: Double)
    /// The trackpad was clicked during the touch: a click and a drag, not a swipe from the edge.
    case edgeSwipeClicked
    /// The fingers of a rotation turned too little (#59): degrees turned at most, and needed. Also when one of
    /// them lifted before the turn was enough.
    case rotateTooSmall(turned: Double, needed: Double)
    /// The fingers turned, but their centre moved too far for a rotation (a scroll or a swipe): the degrees,
    /// and how far the centre moved in millimetres when the device size is known, else nil.
    case rotateCentreMoved(turned: Double, movedMM: Double?)
    /// The distance between the fingers changed too much for a rotation (a pinch): fraction changed, and allowed.
    case rotateSpreadChanged(change: Double, limit: Double)
    /// The trackpad was clicked during the touch: not a rotation.
    case rotateClicked
    /// The fingers had already turned as far as a rotation needs before they moved apart or together (#91): so it
    /// was a rotation that went on, and no spread.
    case spreadAfterRotation
    /// The fingers were so close together, or their positions so odd, that the spread could not be measured at
    /// the moment it would have begun (#91).
    case spreadUnmeasurable
    /// A drawing was shorter than a shape needs (#61, ADR-0046): its length and the least, in millimetres where the
    /// device reports its size, else as fractions of the trackpad's width.
    case shapeTooShort(length: Double, needed: Double, inMillimetres: Bool)
    /// A drawing was smaller than a shape needs: its longer side and the least, as above.
    case shapeTooSmall(size: Double, needed: Double, inMillimetres: Bool)
    /// A drawing was nearly a straight line: that is a swipe.
    case shapeStraightLine
    /// A drawing took longer than a shape may: seconds taken, seconds allowed.
    case shapeTooSlow(seconds: Double, limit: Double)
    /// A drawing was like none of the armed shapes: the closest one (its id) and its score, 0…1.
    case shapeLikeNone(closest: String, score: Double)
    /// A drawing was as like two armed shapes as the other, so neither is taken.
    case shapeBetween(first: String, firstScore: Double, second: String, secondScore: Double)
    /// A drawing looked like a known shape that no rule here uses: its id and score. Nothing runs.
    case shapeNotArmed(shape: String, score: Double)
    /// A drawing had more points than the buffer holds (a device that reports very fast): the most points.
    case shapeTooManyPoints(limit: Int)
    /// A frame did not say whether the trackpad was pressed: missing information means no drawing.
    case shapeButtonUnknown
    /// A second finger landed (or another took the place of the first) while a shape was being drawn.
    case shapeSecondFinger
    /// A one-finger touch that was not held with the keys of the shape's way (the symbols of the keys).
    case shapeKeysNotHeld(keys: String)
    /// Dexterity paused or the Mac went to sleep while a shape was being drawn.
    case shapeInterrupted
    /// The trackpad was clicked during the touch: a click and a drag, not a drawing.
    case shapeClicked
    /// The fingers of a hold landed too far apart in time (#57): seconds allowed.
    case holdLandedApart(limit: Double)
    /// A resting finger of a hold or of a tap beside resting fingers moved too far (#57): millimetres when the
    /// device reports its size, else a fraction of the trackpad.
    case restMoved(limit: Double, inMillimetres: Bool)
    /// The fingers of a hold lifted, or one lifted or landed, before the time was over: seconds rested, needed.
    case holdTooShort(held: Double, needed: Double)
    /// The trackpad was clicked during the touch: not a hold.
    case holdClicked
    /// A contact larger than a finger, such as a palm, rested on the trackpad: not a hold.
    case holdTooLarge
    /// Dexterity paused or the Mac or its screens went to sleep while the fingers rested (#57).
    case restInterrupted
    /// The finger beside resting fingers landed before they had rested long enough, or together with them:
    /// seconds rested, needed.
    case tipTapNotRested(rested: Double, needed: Double)
    /// A resting finger lifted before the tapping finger did, or with it.
    case tipTapRestLifted
    /// The tapping finger moved too far: millimetres when the device reports its size, else a fraction.
    case tipTapFingerMoved(limit: Double, inMillimetres: Bool)
    /// The touch did not say whether the fingers pressed or the trackpad was clicked (a recording made before
    /// #55), so it cannot be a tap beside resting fingers.
    case tipTapContactUnknown
    /// The finger tapped between the resting fingers.
    case tipTapBetween
    /// The finger tapped above or below the resting fingers rather than beside them: degrees off level, allowed.
    case tipTapNotBeside(angle: Double, limit: Double)
    /// The finger tapped too close beside the resting fingers: the distance and the least, in millimetres when
    /// the device reports its size, else as fractions of the trackpad's width.
    case tipTapTooClose(distance: Double, needed: Double, inMillimetres: Bool)

    private func percent(_ fraction: Double) -> String {
        Loc.percent(Int((fraction * 100).rounded()))
    }

    /// A percentage that missed `limit` (a fraction too): never shown as having reached it (`MissedValue`).
    private func percent(_ fraction: Double, missing limit: Double, below: Bool) -> String {
        MissedValue.percent(fraction, missing: limit, below: below)
    }

    /// One sentence, in the app's language. Percentages are of the trackpad's size.
    public var message: String { message(shapes: .readyMade) }

    /// The sentence, with the names of `shapes`: a drawing may be like one of the user's own.
    public func message(shapes: ShapeLibrary) -> String {
        switch self {
        case .tapTooLong(let limit):
            return Loc.format("The fingers stayed down longer than %.2f s, the longest a tap may take.", limit, comment: "Touch Visualizer: why a touch was not a tap. %.2f is seconds, e.g. 0.25.")
        case .tapLastFingerLate(let limit):
            return Loc.format("The last finger landed more than %.2f s after the first. All fingers of a tap land and lift within that time.", limit, comment: "Touch Visualizer: why a touch was not a tap; one finger joined too late. %.2f is seconds.")
        case .tapMoved(let limit):
            return Loc.format("The fingers moved too far for a tap: more than %@ of the trackpad.", percent(limit), comment: "Touch Visualizer: why a touch was not a tap. %@ is a percentage of the trackpad's size, e.g. “4%”.")
        case .tapFingerMoved(let limit, true):
            return Loc.format("A finger moved more than %.1f mm, too far for a tap with one or two fingers.", limit, comment: "Touch Visualizer: why a 1- or 2-finger touch was not a tap. %.1f is millimetres, e.g. 2.0.")
        case .tapFingerMoved(let limit, false):
            return Loc.format("A finger moved more than %@ of the trackpad, too far for a tap with one or two fingers.", percent(limit), comment: "Touch Visualizer: why a 1- or 2-finger touch was not a tap. %@ is a percentage of the trackpad's size, e.g. “2%”.")
        case .tapClicked:
            return Loc.string("The trackpad was clicked, so it was not a tap.", comment: "Touch Visualizer: why a 1- or 2-finger touch was not a tap: the user pressed the trackpad down (a physical click).")
        case .tapTooLarge:
            return Loc.string("The contact was larger than a finger, like a palm, so it was not a tap.", comment: "Touch Visualizer: why a 1- or 2-finger touch was not a tap.")
        case .tapNoContact:
            return Loc.string("A finger only came near the trackpad and never pressed on it.", comment: "Touch Visualizer: why a 1- or 2-finger touch was not a tap.")
        case .tapContactUnknown:
            return Loc.string("This touch does not say whether the fingers pressed or the trackpad was clicked, so it cannot be a tap with one or two fingers.", comment: "Touch Visualizer: why a 1- or 2-finger touch was not a tap (an older recording without that information).")
        case .tooManyFingers(let touched):
            return Loc.format("%lld fingers touched: more than this gesture uses.", touched, comment: "Touch Visualizer: why a gesture was not recognized. The number of fingers that touched. Plural.")
        case .tooFewFingers(let touched):
            return Loc.format("Only %lld fingers touched: fewer than this gesture uses.", touched, comment: "Touch Visualizer: why a gesture was not recognized. The number of fingers that touched. Plural.")
        case .swipeTooShort(let moved, let needed):
            return Loc.format("The fingers moved %1$@ of the trackpad; a swipe needs %2$@.", percent(moved, missing: needed, below: true), percent(needed), comment: "Touch Visualizer: why a touch was not a swipe. Both are percentages of the trackpad's size, e.g. “8%”.")
        case .swipeSpreadChanged:
            return Loc.string("The fingers moved apart or together while they moved, so it was not a clean swipe.", comment: "Touch Visualizer: why a touch was not a swipe.")
        case .otherDirection:
            return Loc.string("It went in a direction no rule uses.", comment: "Touch Visualizer: a swipe or pinch went the other way than the rules for it.")
        case .pinchMoved:
            return Loc.string("The fingers moved together in one direction: that is a swipe, not a pinch.", comment: "Touch Visualizer: why a touch was not a pinch.")
        case .pinchTooSmall(let change, let needed):
            return Loc.format("The distance between the fingers changed by %1$@; a pinch needs %2$@.", percent(change, missing: needed, below: true), percent(needed), comment: "Touch Visualizer: why a touch was not a pinch. Both are percentages, e.g. “20%”.")
        case .edgeNotAlone(let fingers):
            return Loc.format("The touch began with %lld fingers; an edge slide begins with one finger alone.", fingers, comment: "Touch Visualizer: why a touch was not an edge slide. Plural.")
        case .edgeOutsideStrip(let distance?, let strip?):
            return Loc.format("The finger landed %1$.0f mm from the edge; an edge slide starts within %2$.0f mm of it.", MissedValue.shown(distance, missing: strip, below: false), strip, comment: "Touch Visualizer: why a touch was not an edge slide. Both are millimetres.")
        case .edgeOutsideStrip:
            return Loc.string("The finger landed outside the strips along the left and right edges.", comment: "Touch Visualizer: why a touch was not an edge slide (the device does not report its size).")
        case .edgeSecondFinger:
            return Loc.string("A second finger touched, so it was not an edge slide.", comment: "Touch Visualizer: why a touch was not an edge slide.")
        case .edgeTooSlow(let limit):
            return Loc.format("The finger rested for more than %.1f s before it began to slide.", limit, comment: "Touch Visualizer: why a touch was not an edge slide. %.1f is seconds.")
        case .edgeAcross(let angle, let limit):
            return Loc.format("The finger moved %1$.0f° away from the edge's direction; an edge slide allows %2$.0f°.", MissedValue.shown(angle, missing: limit, below: false), limit, comment: "Touch Visualizer: why a touch was not an edge slide: it moved across or inwards. Both are angles in degrees.")
        case .edgeLiftedEarly:
            return Loc.string("The finger lifted before it had slid far enough to start.", comment: "Touch Visualizer: why a touch was not an edge slide.")
        case .swipeBetweenDirections(let off, let straight, let diagonal):
            return Loc.format("The swipe went %1$.0f° off straight: between a straight swipe (up to %2$.0f°) and a diagonal one (from %3$.0f°), so neither counts.", MissedValue.shown(off, between: straight, and: diagonal), straight, diagonal, comment: "Touch Visualizer: why a swipe fired nothing while a diagonal swipe rule exists. All three are angles in degrees away from straight up, down, left or right.")
        case .edgeSwipeOutsideStrip(let distance?, let strip?):
            return Loc.format("The nearest finger landed %1$.0f mm from an edge a rule uses; a swipe in from the edge starts within %2$.0f mm of it.", MissedValue.shown(distance, missing: strip, below: false), strip, comment: "Touch Visualizer: why a two-finger touch was not a swipe in from an edge. Both are millimetres.")
        case .edgeSwipeOutsideStrip:
            return Loc.string("No finger landed in the strip along an edge a rule uses.", comment: "Touch Visualizer: why a two-finger touch was not a swipe in from an edge (the device does not report its size).")
        case .edgeSwipeLandedApart(let limit):
            return Loc.format("The fingers landed more than %.2f s apart; a swipe in from the edge begins with both fingers landing together.", limit, comment: "Touch Visualizer: why a two-finger touch was not a swipe in from an edge. %.2f is seconds.")
        case .edgeSwipeTooSlow(let limit):
            return Loc.format("The fingers took more than %.1f s after landing to swipe in from the edge.", limit, comment: "Touch Visualizer: why a two-finger touch was not a swipe in from an edge: they rested first. %.1f is seconds.")
        case .edgeSwipeNotInward(let angle, let limit):
            return Loc.format("The fingers moved %1$.0f° away from straight in from the edge; a swipe in from the edge allows %2$.0f°.", MissedValue.shown(angle, missing: limit, below: false), limit, comment: "Touch Visualizer: why a two-finger touch was not a swipe in from an edge: it went along the edge or back out. Both are angles in degrees.")
        case .edgeSwipeClicked:
            return Loc.string("The trackpad was clicked, so it was not a swipe in from the edge.", comment: "Touch Visualizer: why a two-finger touch was not a swipe in from an edge: the user pressed the trackpad down (a click and a drag).")
        case .rotateTooSmall(let turned, let needed):
            return Loc.format("The fingers turned %1$.0f°; a rotation needs %2$.0f°.", MissedValue.shown(turned, missing: needed, below: true), needed, comment: "Touch Visualizer: why a touch was not a rotation: the fingers turned too little around their centre. Both are angles in degrees.")
        case .rotateCentreMoved(let turned, let moved?):
            return Loc.format("The fingers turned %1$.0f°, but their centre moved %2$.0f mm, as in a scroll or a swipe: a rotation turns in place.", turned, moved, comment: "Touch Visualizer: why a touch was not a rotation. %1$.0f is degrees the fingers turned, %2$.0f millimetres their centre moved.")
        case .rotateCentreMoved(let turned, nil):
            return Loc.format("The fingers turned %.0f°, but their centre moved too far, as in a scroll or a swipe: a rotation turns in place.", turned, comment: "Touch Visualizer: why a touch was not a rotation (the device does not report its size). %.0f is degrees the fingers turned.")
        case .rotateSpreadChanged(let change, let limit):
            return Loc.format("The distance between the fingers changed by %1$@, as in a pinch; a rotation allows %2$@.", percent(change, missing: limit, below: false), percent(limit), comment: "Touch Visualizer: why a touch was not a rotation. Both are percentages, e.g. “30%”.")
        case .rotateClicked:
            return Loc.string("The trackpad was clicked, so it was not a rotation.", comment: "Touch Visualizer: why a touch was not a rotation: the user pressed the trackpad down.")
        case .spreadAfterRotation:
            return Loc.string("The fingers had turned like a rotation before they moved apart or together, so it was not a spread.", comment: "Touch Visualizer: why a touch was not a spread (fingers moving apart or together with a level following them): it began as a rotation, so the rotation had it first.")
        case .spreadUnmeasurable:
            return Loc.string("The fingers were too close together to measure how far apart they were, so it was not a spread.", comment: "Touch Visualizer: why a touch was not a spread (fingers moving apart or together with a level following them): at the moment it would have begun, the fingers were practically on top of each other.")
        case .shapeTooShort(let length, let needed, true):
            return Loc.format("The drawing was %1$.0f mm long; a shape needs at least %2$.0f mm.", MissedValue.shown(length, missing: needed, below: true), needed, comment: "Touch Visualizer: why a touch was not a drawn shape. %1$.0f is the length of the path the finger or fingers drew, in millimetres; %2$.0f is the least a shape needs.")
        case .shapeTooShort(let length, let needed, false):
            return Loc.format("The drawing was %1$@ of the trackpad's width long; a shape needs at least %2$@.", percent(length, missing: needed, below: true), percent(needed), comment: "Touch Visualizer: why a touch was not a drawn shape (the device does not report its size). Both are percentages of the trackpad's width.")
        case .shapeTooSmall(let size, let needed, true):
            return Loc.format("The drawing was %1$.0f mm across; a shape needs at least %2$.0f mm.", MissedValue.shown(size, missing: needed, below: true), needed, comment: "Touch Visualizer: why a touch was not a drawn shape. %1$.0f is the longer side of the box around the path, in millimetres; %2$.0f is the least a shape needs.")
        case .shapeTooSmall(let size, let needed, false):
            return Loc.format("The drawing was %1$@ of the trackpad's width across; a shape needs at least %2$@.", percent(size, missing: needed, below: true), percent(needed), comment: "Touch Visualizer: why a touch was not a drawn shape (the device does not report its size). Both are percentages of the trackpad's width.")
        case .shapeStraightLine:
            return Loc.string("The drawing was nearly a straight line: that is a swipe, not a shape.", comment: "Touch Visualizer: why a touch was not a drawn shape.")
        case .shapeTooSlow(let seconds, let limit):
            return Loc.format("The drawing took %1$.1f s; a shape may take at most %2$.1f s.", MissedValue.shown(seconds, missing: limit, below: false, decimals: 1), limit, comment: "Touch Visualizer: why a touch was not a drawn shape: it took too long. %1$.1f is the seconds taken; %2$.1f is the most a shape may take.")
        case .shapeLikeNone(let closest, let score):
            return Loc.format("The drawing is like none of the armed shapes; the closest is %1$@, %2$@.", shapes.displayName(for: closest), Loc.percent(Int((score * 100).rounded())), comment: "Touch Visualizer: why a touch was not a drawn shape. %1$@ is the name of the armed shape it was closest to, e.g. “Circle”; %2$@ is how well it fits that shape, a percentage, e.g. “71%”.")
        case .shapeBetween(let first, let firstScore, let second, let secondScore):
            return Loc.format("The drawing is between %1$@ (%2$@) and %3$@ (%4$@), too close to tell apart.", shapes.displayName(for: first), Loc.percent(Int((firstScore * 100).rounded())), shapes.displayName(for: second), Loc.percent(Int((secondScore * 100).rounded())), comment: "Touch Visualizer: why a touch was not a drawn shape: two armed shapes fit it about equally well. %1$@ and %3$@ are the names of the shapes, e.g. “Circle”; %2$@ and %4$@ are how well it fits each, percentages.")
        case .shapeNotArmed(let shape, let score):
            return Loc.format("The drawing looks like %1$@ (%2$@), but no rule here uses that shape, so nothing ran.", shapes.displayName(for: shape), Loc.percent(Int((score * 100).rounded())), comment: "Touch Visualizer: why a touch ran no drawn-shape rule. %1$@ is the name of the shape it looked most like, e.g. “Square”; %2$@ is how well it fits, a percentage, e.g. “88%”.")
        case .shapeTooManyPoints:
            return Loc.string("The drawing had more points than a shape may have.", comment: "Touch Visualizer: why a touch was not a drawn shape: the trackpad reported more positions than Dexterity keeps for one drawing.")
        case .shapeButtonUnknown:
            return Loc.string("Dexterity could not tell whether the trackpad was pressed, so it was not taken for a drawing.", comment: "Touch Visualizer: why a touch was not a drawn shape.")
        case .shapeSecondFinger:
            return Loc.string("Another finger touched while the shape was being drawn, so the drawing was cancelled.", comment: "Touch Visualizer: why a touch was not a drawn shape.")
        case .shapeKeysNotHeld(let keys):
            return Loc.format("The keys %@ were not held, so the finger was only pointing.", keys, comment: "Touch Visualizer: why a one-finger touch was not a drawn shape. %@ is the modifier keys the rule asks to hold, as symbols, e.g. “⌃⌥”.")
        case .shapeClicked:
            return Loc.string("The trackpad was clicked, so it was not a drawn shape.", comment: "Touch Visualizer: why a touch was not a drawn shape: the user pressed the trackpad down.")
        case .shapeInterrupted:
            return Loc.string("Dexterity was paused, or the Mac went to sleep, while the shape was being drawn.", comment: "Touch Visualizer: why a touch was not a drawn shape.")
        case .holdLandedApart(let limit):
            return Loc.format("The fingers landed more than %.2f s apart; a hold begins with all fingers landing together.", limit, comment: "Touch Visualizer: why a touch was not a hold (fingers that land and rest still). %.2f is seconds.")
        case .restMoved(let limit, true):
            return Loc.format("A resting finger moved more than %.1f mm; resting fingers must stay still.", limit, comment: "Touch Visualizer: why a touch was not a hold, or not a tap beside resting fingers. %.1f is millimetres, e.g. 3.0.")
        case .restMoved(let limit, false):
            return Loc.format("A resting finger moved more than %@ of the trackpad; resting fingers must stay still.", percent(limit), comment: "Touch Visualizer: why a touch was not a hold, or not a tap beside resting fingers. %@ is a percentage of the trackpad's size, e.g. “2%”.")
        case .holdTooShort(let held, let needed):
            return Loc.format("The fingers rested %1$.2f s; a hold needs %2$.2f s.", MissedValue.shown(held, missing: needed, below: true, decimals: 2), needed, comment: "Touch Visualizer: why a touch was not a hold: the fingers lifted (or one of them lifted or another landed) too early. Both are seconds.")
        case .holdClicked:
            return Loc.string("The trackpad was clicked, so it was not a hold.", comment: "Touch Visualizer: why a touch was not a hold: the user pressed the trackpad down.")
        case .holdTooLarge:
            return Loc.string("The contact was larger than a finger, like a palm, so it was not a hold.", comment: "Touch Visualizer: why a touch was not a hold.")
        case .restInterrupted:
            return Loc.string("Dexterity was paused, or the Mac went to sleep, while the fingers rested.", comment: "Touch Visualizer: why a touch was not a hold or a tap beside resting fingers.")
        case .tipTapNotRested(let rested, let needed):
            return Loc.format("The other fingers had rested %1$.2f s when this finger landed; a tap beside resting fingers needs %2$.2f s of rest first.", MissedValue.shown(rested, missing: needed, below: true, decimals: 2), needed, comment: "Touch Visualizer: why a touch was not a tap beside resting fingers: the finger landed too soon after the others, or all landed together. Both are seconds.")
        case .tipTapRestLifted:
            return Loc.string("A resting finger lifted before the tapping finger did.", comment: "Touch Visualizer: why a touch was not a tap beside resting fingers.")
        case .tipTapFingerMoved(let limit, true):
            return Loc.format("The tapping finger moved more than %.1f mm, too far for a tap.", limit, comment: "Touch Visualizer: why a touch was not a tap beside resting fingers. %.1f is millimetres, e.g. 2.0.")
        case .tipTapFingerMoved(let limit, false):
            return Loc.format("The tapping finger moved more than %@ of the trackpad, too far for a tap.", percent(limit), comment: "Touch Visualizer: why a touch was not a tap beside resting fingers. %@ is a percentage of the trackpad's size, e.g. “2%”.")
        case .tipTapContactUnknown:
            return Loc.string("This touch does not say whether the fingers pressed or the trackpad was clicked, so it cannot be a tap beside resting fingers.", comment: "Touch Visualizer: why a touch was not a tap beside resting fingers (an older recording without that information).")
        case .tipTapBetween:
            return Loc.string("The finger tapped between the resting fingers, not to their left or right.", comment: "Touch Visualizer: why a touch was not a tap beside resting fingers.")
        case .tipTapNotBeside(let angle, let limit):
            return Loc.format("The finger tapped %1$.0f° above or below the resting fingers; a tap beside them may be at most %2$.0f° off level.", MissedValue.shown(angle, missing: limit, below: false), limit, comment: "Touch Visualizer: why a touch was not a tap beside resting fingers: it was above or below them rather than beside. Both are angles in degrees from horizontal.")
        case .tipTapTooClose(let distance, let needed, true):
            return Loc.format("The finger tapped %1$.0f mm to the side of the resting fingers; a tap beside them needs at least %2$.0f mm.", MissedValue.shown(distance, missing: needed, below: true), needed, comment: "Touch Visualizer: why a touch was not a tap beside resting fingers: too close to them. Both are millimetres.")
        case .tipTapTooClose(let distance, let needed, false):
            return Loc.format("The finger tapped %1$@ of the trackpad to the side of the resting fingers; a tap beside them needs at least %2$@.", percent(distance, missing: needed, below: true), percent(needed), comment: "Touch Visualizer: why a touch was not a tap beside resting fingers: too close to them. Both are percentages of the trackpad's width, e.g. “5%”.")
        }
    }
}

/// One recognizer's miss, with the gesture it watched for.
public struct RecognizerMiss: Hashable, Sendable {
    public var kind: GestureKind
    public var miss: GestureMiss

    public init(kind: GestureKind, miss: GestureMiss) {
        self.kind = kind
        self.miss = miss
    }
}

/// How a value that missed a limit is shown next to it (#82). A text prints the value with the whole numbers (or
/// the decimals) of its own format; rounding it normally can print the limit itself, "turned 25°, needs 25°", so
/// a value that missed is rounded away from the limit it missed, and only then. Everything else is rounded as
/// before. The limit is printed with the same format, so its normal rounding is what a value must not reach.
enum MissedValue {
    /// `value` for a text printing `decimals` places, beside `limit`: below a minimum (`below`) or above a
    /// maximum (or at it, where a recognizer already fails there). Rounded normally unless that would show it at or past the limit as the text prints it; then the
    /// next shown step on its own side of the limit. The limit may have a fraction of its own (a strip of 15.6 mm
    /// is printed as 16), so rounding the value down or up alone is not enough. Never below zero.
    static func shown(_ value: Double, missing limit: Double, below: Bool, decimals: Int = 0) -> Double {
        guard value.isFinite, limit.isFinite else { return value }
        let step = pow(10, -Double(decimals))
        return beside(printed(value, decimals), limit: printed(limit, decimals), step: step,
                      isBelow: below && value < limit, isAbove: !below && value >= limit)
    }

    /// The number a text with `%.nf` prints: the format itself decides, not a rounding that may differ from it.
    private static func printed(_ value: Double, _ decimals: Int) -> Double {
        Double(String(format: "%.\(decimals)f", value)) ?? value
    }

    /// `value` and `limit` as printed: `value` moved one step off the limit if it would be shown at or past it.
    private static func beside(_ value: Double, limit: Double, step: Double, isBelow: Bool, isAbove: Bool) -> Double {
        if isBelow, value >= limit { return max(0, limit - step) }
        if isAbove, value <= limit { return limit + step }
        return value
    }

    /// A value between two limits, never shown as either (a dead band): rounded normally, kept inside the shown
    /// limits when there is a whole number between them.
    static func shown(_ value: Double, between low: Double, and high: Double) -> Double {
        guard value.isFinite, low.isFinite, high.isFinite else { return value }
        let rounded = value.rounded(.toNearestOrEven)
        let lowest = low.rounded(.toNearestOrEven) + 1, highest = high.rounded(.toNearestOrEven) - 1
        guard lowest <= highest else { return rounded }
        return min(max(rounded, lowest), highest)
    }

    /// A fraction as whole percents in the app's language, missing `limit` (also a fraction, printed by
    /// `Loc.percent` after `rounded()`).
    static func percent(_ fraction: Double, missing limit: Double, below: Bool) -> String {
        let whole = beside((fraction * 100).rounded(), limit: (limit * 100).rounded(), step: 1,
                           isBelow: below && fraction < limit, isAbove: !below && fraction >= limit)
        return Loc.percent(Int(exactly: whole) ?? 0)
    }
}

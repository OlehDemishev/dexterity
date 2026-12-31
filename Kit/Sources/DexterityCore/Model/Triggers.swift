import Foundation

/// The direction of a swipe. The four straight ones since the start; the four diagonals since #58 (ADR-0041).
///
/// `allCases` is the four straight directions only, on purpose (like `TapZone.allCases` leaves out landing
/// zones): everything that armed "every swipe" before #58 (tests, `SystemGestureMap`) still arms exactly what
/// it armed then, and a swipe recognizer with no diagonal armed splits the circle into four as before. Code
/// that wants the diagonals too says so: `everyDirection`.
public enum SwipeDirection: String, Codable, CaseIterable, Sendable {
    case up, down, left, right
    case upLeft, upRight, downLeft, downRight

    /// The four straight directions, as before #58.
    public static let allCases: [SwipeDirection] = [.up, .down, .left, .right]
    /// The four diagonals (#58).
    public static let diagonals: [SwipeDirection] = [.upLeft, .upRight, .downLeft, .downRight]
    /// All eight, straight ones first.
    public static let everyDirection: [SwipeDirection] = allCases + diagonals

    public var isDiagonal: Bool {
        switch self {
        case .up, .down, .left, .right: return false
        case .upLeft, .upRight, .downLeft, .downRight: return true
        }
    }

    /// The straight directions a diagonal is made of (vertical first); a straight direction is its own.
    public var components: [SwipeDirection] {
        switch self {
        case .up, .down, .left, .right: return [self]
        case .upLeft: return [.up, .left]
        case .upRight: return [.up, .right]
        case .downLeft: return [.down, .left]
        case .downRight: return [.down, .right]
        }
    }
}

/// The edge a two-finger swipe comes in from (#58, ADR-0041): the fingers land in that edge's strip and move
/// inwards, away from it. All four edges, unlike edge slides (`TrackpadEdge`), so an enum of its own: a rule
/// file can never name an edge slide along the top.
public enum SwipeEdge: String, Codable, CaseIterable, Sendable {
    case left, right, top, bottom
}

public enum PinchDirection: String, Codable, CaseIterable, Sendable {
    case inward = "in"
    case outward = "out"
}

/// Which way the fingers of a rotation turn (#59, ADR-0042), as the user sees it, looking down at the trackpad.
/// Measured with the trackpad's y axis pointing away from the user (0 at the bottom edge, after `invertY`): a
/// positive angle there is counterclockwise. A device that reports y the other way round needs `invertY`, as
/// for swipes up and down; the tests pin both.
public enum RotateDirection: String, Codable, CaseIterable, Sendable {
    case clockwise
    case counterclockwise
}

/// Where the tapping finger of a tap beside resting fingers lands (#57, ADR-0043): to the left of the leftmost
/// resting finger or to the right of the rightmost, in the trackpad's x (0 at the left edge). A tap between
/// resting fingers, or above or below them, is neither.
public enum TipTapSide: String, Codable, CaseIterable, Sendable {
    case left, right
}

/// The axis a slide with 3-5 fingers follows (#84, ADR-0044). A slide goes both ways along it: up and right are more.
public enum SlideAxis: String, Codable, CaseIterable, Sendable {
    case vertical, horizontal

    /// The two straight swipe directions along the axis: the swipes a slide on it takes over, and the directions
    /// macOS's swipes of the same fingers use.
    public var directions: [SwipeDirection] {
        switch self {
        case .vertical: return [.up, .down]
        case .horizontal: return [.left, .right]
        }
    }
}

/// An edge of the trackpad that a finger can slide along (#65, ADR-0036). Top and bottom may follow.
public enum TrackpadEdge: String, Codable, CaseIterable, Sendable {
    case left, right
}

/// What starts a rule. JSON example: {"trackpadSwipe": {"fingers": 4, "direction": "down"}}.
/// Adding a case: give it a `title`, teach a module to emit it, add a JSON test (CLAUDE.md).
///
/// A tap may carry a zone (#19): {"trackpadTap": {"fingers": 4, "zone": "upper"}}. No "zone" key, or
/// a nil zone, is the whole trackpad, and a nil zone is encoded without the key, so files written before
/// zones existed keep loading and are written back unchanged.
///
/// A double tap (#55) is a case of its own, {"trackpadDoubleTap": {"fingers": 2}}, with the same optional
/// zone (where the first tap landed): files without it read exactly as before, no migration (ADR-0039).
public enum Trigger: Codable, Hashable, Sendable {
    case trackpadTap(fingers: Int, zone: TapZone? = nil)
    /// Two taps with the same fingers in quick succession, close together (`GestureSettings.doubleTapInterval`,
    /// `doubleTapMaxDistanceMM`). A single tap with as many fingers waits for the second one only while a
    /// double-tap rule is armed for its finger count and zone (ADR-0039).
    case trackpadDoubleTap(fingers: Int, zone: TapZone? = nil)
    case trackpadSwipe(fingers: Int, direction: SwipeDirection)
    case trackpadPinch(fingers: Int, direction: PinchDirection)
    case keyboardShortcut(combo: KeyCombo)
    /// An abbreviation is typed (#109, ADR-0054), {"typedText": {"text": ";pause"}}: the key that completes it is held
    /// back, the characters before it are deleted and the rule runs. `wordStart` (only at the start of a word) is true when
    /// left out, `exactCase` false.
    case typedText(text: String, wordStart: Bool? = nil, exactCase: Bool? = nil)
    /// One finger lands on the edge strip and slides along it (#65). Continuous (ADR-0036): its rule has
    /// exactly one action that follows the finger (`Action.adjustLevel`). Up is more.
    case trackpadEdgeSlide(edge: TrackpadEdge)
    /// A physical click of the trackpad with this many fingers pressing, in the zone where they pressed (#56,
    /// ADR-0040), {"trackpadClick": {"fingers": 3, "zone": "upper"}}. Whether the normal click still happens is
    /// the rule's `suppressClick`; by default it does.
    case trackpadClick(fingers: Int, zone: TapZone? = nil)
    /// A click pressed on into a Force Click (the trackpad's second pressure stage, #56, ADR-0040), with the
    /// fingers and zone of the click it began as. Only on a trackpad with Force Touch; never suppresses anything.
    case trackpadForceClick(fingers: Int, zone: TapZone? = nil)
    /// Two fingers land in the strip along an edge and swipe inwards, away from it (#58, ADR-0041),
    /// {"trackpadEdgeSwipe": {"edge": "right"}}. Always two fingers: one would be the pointer coming back from
    /// the edge, and more fingers are macOS's own swipes. Told apart from an ordinary swipe or scroll only by
    /// where the fingers landed.
    case trackpadEdgeSwipe(edge: SwipeEdge)
    /// The fingers turn around their common centre, clockwise or counterclockwise, with 2–5 fingers (#59,
    /// ADR-0042), {"trackpadRotate": {"fingers": 2, "direction": "clockwise"}}. Discrete: fires once, when the
    /// turn passes a threshold, like a swipe or a pinch. Never on a Magic Mouse.
    case trackpadRotate(fingers: Int, direction: RotateDirection)
    /// N fingers land together and rest still for a moment (#57, ADR-0043), {"trackpadHold":{"fingers":3}}.
    /// Fires once, while they are still down, when the time (`HoldSettings.duration`) is over. 2–5 fingers;
    /// never on a Magic Mouse.
    case trackpadHold(fingers: Int)
    /// One to three fingers rest, and one other finger taps to their left or right (#57, ADR-0043; "tip-tap" in
    /// other apps), {"trackpadTipTap":{"resting":1,"side":"right"}}. Fires when the tapping finger lifts, while
    /// the resting ones stay down. Never on a Magic Mouse.
    case trackpadTipTap(resting: Int, side: TipTapSide)
    /// 3-5 fingers slide along an axis and a level follows their centre (#84, ADR-0044),
    /// {"trackpadSlide":{"fingers":3,"axis":"vertical"}}. Continuous like the edge slide: it begins where the swipe
    /// of that count would be recognized (`SlideRecognizer`), and goes both ways along the axis; up and right are
    /// more. Never on a Magic Mouse. Two fingers never slide: they scroll.
    case trackpadSlide(fingers: Int, axis: SlideAxis)
    /// 2-5 fingers turn around their centre and a level follows the turn (#86, ADR-0044), {"trackpadTurn":{"fingers":3}}.
    /// Continuous: it begins where the rotation of that count would be recognized (`TurnRecognizer`); clockwise is
    /// more. Never on a Magic Mouse.
    case trackpadTurn(fingers: Int)
    /// 2-5 fingers move apart or together and a level follows the spread (#91, ADR-0044), {"trackpadSpread":{"fingers":3}}.
    /// Continuous: it begins where the pinch of that count would be recognized (`SpreadRecognizer`), in either direction,
    /// and goes both ways; apart is more. Never on a Magic Mouse.
    case trackpadSpread(fingers: Int)
    /// A shape drawn on the trackpad (#61, ADR-0046), {"trackpadShape":{"shape":"circle","fingers":5}} or
    /// {"trackpadShape":{"shape":"circle","fingers":1,"modifiers":["ctrl","opt"]}}. Discrete: fires once, at the end of the
    /// drawing. The shape is a ready-made one named by a word (own shapes come with step 2); an id that names none is
    /// kept, but its rule never runs. How the drawing begins: one finger while exactly `modifiers` are held (at least
    /// one), or 3-5 fingers (`modifiers` nil). Any other way (one finger without keys, two fingers, keys with 3-5
    /// fingers, more than five) is not well formed and never runs. Never on a Magic Mouse. `modifiers` is a set: the
    /// order and repeats of a file mean nothing; use `canonical` to compare, and `Trigger.shape` to make one.
    case trackpadShape(shape: String, fingers: Int, modifiers: ModifierKeys? = nil)
    /// A key pressed twice in a row (#106, ADR-0051), {"keyDoublePress":{"key":"command"}}. `key` is a modifier by its long
    /// name (`command`, `shift`, `option`, `control`: either side) or any other key by its `KeyCodes` name. Two presses of the
    /// same key with nothing in between, within `KeyPressSettings.doublePressWindow`; the modifier keys are never held back.
    /// Use `Trigger.doublePress` to make one and `canonical` to compare.
    case keyDoublePress(key: String)
    /// Two keys pressed together (#106, ADR-0051), {"keyChord":{"keys":["j","k"]}}: both go down within
    /// `KeyPressSettings.chordWindow`, in either order. Typed one after the other they stay letters. Exactly two different keys
    /// that are no modifiers, else it is not well formed and never runs. Use `Trigger.chord` and `canonical`.
    case keyChord(keys: [String])
    /// A leader key, then one to four keys (#107, ADR-0052), {"keySequence":{"leader":{"key":"w","modifiers":["ctrl","opt","shift","cmd"]},
    /// "keys":["l","r"]}}. The leader (a key with modifiers, Hyper being all four, or a plain key that types nothing, such as F13) swallows
    /// itself and starts a mode in which the next keys are not typed but matched; a complete match runs the rule. Picked from lists in
    /// the editor, never recorded. Use `Trigger.sequence` to make one and `canonical` to compare.
    case keySequence(leader: KeyCombo, keys: [String])
    /// One modifier key pressed and let go with nothing else (#110, ADR-0055), {"modifierTap":{"key":"right_command"}}. It holds
    /// nothing back: the key goes to the app as always. Within `KeyPressSettings.modifierTapLimit`, with no other key, modifier,
    /// click or scroll in between.
    case modifierTap(key: ModifierTapKey)
    /// A mouse button beyond the left and right one (ADR-0067), {"mouseButton":{"button":3,"press":"click"}}: `button` as
    /// events number it (2 the wheel, 3 and 4 usually back and forward). Modifier keys must be held exactly.
    case mouseButton(button: Int, press: MousePress, modifiers: ModifierKeys? = nil)
    /// A corner or edge of a screen (ADR-0067), {"screenEdge":{"place":"topLeft","action":"rest"}}: the pointer rests there, or
    /// the wheel turns there.
    case screenEdge(place: ScreenPlace, action: ScreenPlaceAction)
    /// Something happens on the Mac, not under the user's hands (ADR-0070), {"systemEvent":{"kind":"appOpened","app":"com.apple.Safari"}}.
    /// `app` is the bundle id of the app that opens or quits; the other kinds have none.
    case systemEvent(kind: SystemEventKind, app: String? = nil)

    /// "4-finger tap on the upper part", in the app's language (#41). Whole texts per zone and direction,
    /// never glued words: other languages put them in another order and form.
    public var title: String { title(shapes: .readyMade) }

    /// The title with the names of `shapes`: a drawn shape may be one of the user's own.
    public func title(shapes: ShapeLibrary) -> String {
        switch self {
        case .trackpadTap(let fingers, let zone):
            return Self.tapTitle(fingers, zone)
        case .trackpadDoubleTap(let fingers, let zone):
            return Self.doubleTapTitle(fingers, zone)
        case .trackpadSwipe(let fingers, let direction):
            switch direction {
            case .up: return Loc.format("%lld-finger swipe up", fingers, comment: "Trigger: a swipe up on the trackpad with this many fingers. A noun phrase.")
            case .down: return Loc.format("%lld-finger swipe down", fingers, comment: "Trigger: a swipe down on the trackpad with this many fingers.")
            case .left: return Loc.format("%lld-finger swipe left", fingers, comment: "Trigger: a swipe to the left on the trackpad with this many fingers.")
            case .right: return Loc.format("%lld-finger swipe right", fingers, comment: "Trigger: a swipe to the right on the trackpad with this many fingers.")
            case .upLeft: return Loc.format("%lld-finger swipe to the top left", fingers, comment: "Trigger: a diagonal swipe on the trackpad with this many fingers, towards the top left corner. A noun phrase.")
            case .upRight: return Loc.format("%lld-finger swipe to the top right", fingers, comment: "Trigger: a diagonal swipe on the trackpad with this many fingers, towards the top right corner. A noun phrase.")
            case .downLeft: return Loc.format("%lld-finger swipe to the bottom left", fingers, comment: "Trigger: a diagonal swipe on the trackpad with this many fingers, towards the bottom left corner. A noun phrase.")
            case .downRight: return Loc.format("%lld-finger swipe to the bottom right", fingers, comment: "Trigger: a diagonal swipe on the trackpad with this many fingers, towards the bottom right corner. A noun phrase.")
            }
        case .trackpadPinch(let fingers, let direction):
            switch direction {
            case .inward: return Loc.format("%lld-finger pinch in", fingers, comment: "Trigger: fingers move together on the trackpad (zoom out). A noun phrase.")
            case .outward: return Loc.format("%lld-finger pinch out", fingers, comment: "Trigger: fingers spread apart on the trackpad (zoom in). A noun phrase.")
            }
        case .keyboardShortcut(let combo):
            return combo.title
        case .typedText:
            return typedTitle
        case .keyDoublePress, .keyChord, .keySequence:
            return keyPressTitle
        case .mouseButton(let button, let press, let modifiers):
            return Self.mouseTitle(button, press, modifiers ?? [])
        case .screenEdge(let place, let action):
            switch action {
            case .rest: return Loc.format("Pointer at the %@", place.title, comment: "Trigger: the pointer rests in a corner or at an edge of the screen. %@ is which, e.g. “top left corner”. A noun phrase.")
            case .wheelUp: return Loc.format("Wheel up at the %@", place.title, comment: "Trigger: the mouse wheel turns away from the user while the pointer is in a corner or at an edge. %@ is which, e.g. “top edge”. A noun phrase.")
            case .wheelDown: return Loc.format("Wheel down at the %@", place.title, comment: "Trigger: the mouse wheel turns towards the user while the pointer is in a corner or at an edge. %@ is which, e.g. “top edge”. A noun phrase.")
            }
        case .systemEvent(let kind, let app):
            return kind.title(app: app)
        case .modifierTap(let key):
            return key.tapTitle
        case .trackpadEdgeSlide(let edge):
            switch edge {
            case .left: return Loc.string("Slide along the left edge", comment: "Trigger: one finger lands on the left edge of the trackpad and slides up or down along it. A noun phrase: it also stands first in the rule sentence.")
            case .right: return Loc.string("Slide along the right edge", comment: "Trigger: one finger lands on the right edge of the trackpad and slides up or down along it. A noun phrase.")
            }
        case .trackpadClick(let fingers, let zone):
            return Self.clickTitle(fingers, zone)
        case .trackpadForceClick(let fingers, let zone):
            return Self.forceClickTitle(fingers, zone)
        case .trackpadEdgeSwipe(let edge):
            switch edge {
            case .left: return Loc.string("Two-finger swipe in from the left edge", comment: "Trigger: two fingers land at the left edge of the trackpad and swipe to the right, into the trackpad. A noun phrase: it also stands first in the rule sentence.")
            case .right: return Loc.string("Two-finger swipe in from the right edge", comment: "Trigger: two fingers land at the right edge of the trackpad and swipe to the left, into the trackpad (macOS uses this for Notification Center). A noun phrase.")
            case .top: return Loc.string("Two-finger swipe in from the top edge", comment: "Trigger: two fingers land at the top edge of the trackpad and swipe down, into the trackpad. A noun phrase.")
            case .bottom: return Loc.string("Two-finger swipe in from the bottom edge", comment: "Trigger: two fingers land at the bottom edge of the trackpad and swipe up, into the trackpad. A noun phrase.")
            }
        case .trackpadRotate(let fingers, let direction):
            switch direction {
            case .clockwise: return Loc.format("%lld-finger rotate clockwise", fingers, comment: "Trigger: this many fingers turn clockwise around their centre on the trackpad. A noun phrase: it also stands first in the rule sentence. “Rotate” is the macOS trackpad gesture (System Settings → Trackpad → Scroll & Zoom): use its name.")
            case .counterclockwise: return Loc.format("%lld-finger rotate counterclockwise", fingers, comment: "Trigger: this many fingers turn counterclockwise (anticlockwise) around their centre on the trackpad. A noun phrase. “Rotate” is the macOS trackpad gesture: use its name.")
            }
        case .trackpadHold(let fingers):
            return Loc.format("%lld-finger hold", fingers, comment: "Trigger: this many fingers land on the trackpad together and stay there, still, for a moment (they are not pressed down, no click). A noun phrase, like “4-finger tap”: it also stands first in the rule sentence.")
        case .trackpadSlide(let fingers, let axis):
            switch axis {
            case .vertical: return Loc.format("%lld-finger slide up and down", fingers, comment: "Trigger: this many fingers slide up and down on the trackpad and something (the volume, the brightness) follows them while they move. A noun phrase: it also stands first in the rule sentence.")
            case .horizontal: return Loc.format("%lld-finger slide left and right", fingers, comment: "Trigger: this many fingers slide left and right on the trackpad and something (the volume, the brightness) follows them while they move. A noun phrase: it also stands first in the rule sentence.")
            }
        case .trackpadTurn(let fingers):
            return Loc.format("%lld-finger turn", fingers, comment: "Trigger: this many fingers turn around their centre on the trackpad, like a knob, and something (the volume, the brightness) follows the turn while they move: clockwise is more. A noun phrase: it also stands first in the rule sentence. “Rotate” is the macOS trackpad gesture of turning a picture; this is a different gesture, so do not use that name.")
        case .trackpadSpread(let fingers):
            return Loc.format("%lld-finger spread", fingers, comment: "Trigger: this many fingers move apart or together on the trackpad, like a pinch, and something (the volume, the brightness) follows the spread while they move: apart is more. A noun phrase: it also stands first in the rule sentence. “Pinch” is the macOS trackpad gesture of zooming; this is a different gesture, so do not use that name.")
        case .trackpadShape(let shape, let fingers, let modifiers):
            let name = shapes.displayName(for: shape)
            // A way that no rule can use (a hand-edited file) is not described as if it worked.
            guard ShapeWay(fingers: fingers, keys: modifiers ?? []).isValid else {
                return Loc.format("Drawing: %@", name, comment: "Trigger: a shape drawn on the trackpad, in a way that no rule can use (a hand-edited file). %@ is the shape's name, e.g. “Circle”. A noun phrase.")
            }
            if fingers == 1 {
                return Loc.format("Drawing: %1$@ (%2$@ held)", name, (modifiers ?? []).symbols, comment: "Trigger: a shape drawn on the trackpad with one finger while modifier keys are held. %1$@ is the shape's name, e.g. “Circle”; %2$@ is the keys as symbols, e.g. “⌃⌥”, which are not translated. A noun phrase: it also stands first in the rule sentence.")
            }
            switch fingers {
            case 3: return Loc.format("Drawing: %@ (3 fingers)", name, comment: "Trigger: a shape drawn on the trackpad with three fingers. %@ is the shape's name, e.g. “Circle”. A noun phrase: it also stands first in the rule sentence.")
            case 4: return Loc.format("Drawing: %@ (4 fingers)", name, comment: "Trigger: a shape drawn on the trackpad with four fingers. %@ is the shape's name, e.g. “Circle”. A noun phrase: it also stands first in the rule sentence.")
            case 5: return Loc.format("Drawing: %@ (5 fingers)", name, comment: "Trigger: a shape drawn on the trackpad with five fingers. %@ is the shape's name, e.g. “Circle”. A noun phrase: it also stands first in the rule sentence.")
            default: return Loc.format("Drawing: %@", name, comment: "Trigger: a shape drawn on the trackpad, in a way that no rule can use (a hand-edited file). %@ is the shape's name, e.g. “Circle”. A noun phrase.")
            }
        case .trackpadTipTap(let resting, let side):
            switch side {
            case .left: return Loc.format("Tap to the left of %lld resting fingers", resting, comment: "Trigger: one or more fingers rest on the trackpad and one other finger taps once, to their left. The number is how many fingers rest. A noun phrase: it also stands first in the rule sentence. Other apps call it “tip-tap”; describe it plainly instead.")
            case .right: return Loc.format("Tap to the right of %lld resting fingers", resting, comment: "Trigger: one or more fingers rest on the trackpad and one other finger taps once, to their right. The number is how many fingers rest. A noun phrase: it also stands first in the rule sentence. Other apps call it “tip-tap”; describe it plainly instead.")
            }
        }
    }

    /// The trigger goes on while the finger moves and its rule follows it (ADR-0036), instead of firing once.
    public var isContinuous: Bool {
        switch self {
        case .trackpadEdgeSlide, .trackpadSlide, .trackpadTurn, .trackpadSpread: return true
        default: return false
        }
    }

    /// The pointer is held while this trigger's gesture goes on (ADR-0044): only the edge slide, the one continuous
    /// gesture made with one finger. Three to five fingers do not move the pointer.
    public var holdsPointer: Bool {
        if case .trackpadEdgeSlide = self { return true }
        return false
    }

    /// Which module produces this trigger. Used to tell a module which triggers it must watch for.
    public var sourceModuleID: String {
        switch self {
        case .trackpadTap, .trackpadDoubleTap, .trackpadSwipe, .trackpadPinch, .trackpadEdgeSlide,
             .trackpadClick, .trackpadForceClick, .trackpadEdgeSwipe, .trackpadRotate, .trackpadHold,
             .trackpadTipTap, .trackpadSlide, .trackpadTurn, .trackpadSpread, .trackpadShape: return "trackpad"
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText, .modifierTap: return "keyboard"
        case .mouseButton, .screenEdge: return "mouse"
        // No module: the engine watches for these itself.
        case .systemEvent: return "system"
        }
    }

    /// The same tap in the zone that holds this one (`TapZone.enclosing`), or nil if there is none: a quarter
    /// tap → its part → the whole trackpad → nil. Rules are matched along the longer `matchChain`.
    public var lessSpecific: Trigger? {
        guard let zone = tapZone else { return nil }
        return withTapZone(zone.enclosing)
    }

    /// This trigger, then the same tap in every zone that also holds it, then on the whole trackpad: the
    /// order in which rules are tried (`RuleIndex.match`, ADR-0039). Just itself for other triggers. Allocates;
    /// `RuleIndex.match` walks the same order without it.
    public var matchChain: [Trigger] {
        guard let zone = tapZone else { return [self] }
        return [self] + zone.lessSpecificZones.map { withTapZone($0) } + [withTapZone(nil)]
    }

    /// The trigger without a zone. Trigger recording returns taps like this; the editor offers the zone.
    public var withoutZone: Trigger {
        withTapZone(nil)
    }

    /// "4-finger tap on the upper part": a whole text per zone (#41).
    private static func mouseTitle(_ button: Int, _ press: MousePress, _ modifiers: ModifierKeys) -> String {
        // People count buttons from 1: the wheel is button 3.
        let n = button + 1
        let title: String
        switch press {
        case .click: title = Loc.format("Click of mouse button %lld", n, comment: "Trigger: a button of a mouse is clicked. The number counts from 1 (3 is the wheel). A noun phrase.")
        case .doubleClick: title = Loc.format("Double click of mouse button %lld", n, comment: "Trigger. The number is the mouse button. A noun phrase.")
        case .hold: title = Loc.format("Holding mouse button %lld", n, comment: "Trigger: a mouse button is held down for a moment. A noun phrase.")
        case .up: title = Loc.format("Mouse button %lld and move up", n, comment: "Trigger: a mouse button is held, the mouse moved up, then let go. A noun phrase.")
        case .down: title = Loc.format("Mouse button %lld and move down", n, comment: "Trigger: a mouse button is held, the mouse moved down, then let go. A noun phrase.")
        case .left: title = Loc.format("Mouse button %lld and move left", n, comment: "Trigger: a mouse button is held, the mouse moved left, then let go. A noun phrase.")
        case .right: title = Loc.format("Mouse button %lld and move right", n, comment: "Trigger: a mouse button is held, the mouse moved right, then let go. A noun phrase.")
        }
        let keys = modifiers.modifiers
        return keys.isEmpty ? title : keys.map(\.symbol).joined() + " " + title
    }

    private static func tapTitle(_ n: Int, _ zone: TapZone?) -> String {
        // A landing zone has its edge's title (TapZone.named).
        switch zone?.named {
        case nil: return Loc.format("%lld-finger tap", n, comment: "Trigger: a tap with this many fingers on the whole trackpad. A noun phrase: it also stands first in the rule sentence.")
        case .upper?: return Loc.format("%lld-finger tap on the upper part", n, comment: "Trigger: a tap in the upper part of the trackpad (the top 40 %).")
        case .lower?: return Loc.format("%lld-finger tap on the lower part", n, comment: "Trigger: a tap in the lower part of the trackpad.")
        case .topLeft?: return Loc.format("%lld-finger tap on the top left quarter", n, comment: "Trigger: a tap in the top left quarter of the trackpad.")
        case .topRight?: return Loc.format("%lld-finger tap on the top right quarter", n, comment: "Trigger: a tap in the top right quarter of the trackpad.")
        case .bottomLeft?: return Loc.format("%lld-finger tap on the bottom left quarter", n, comment: "Trigger: a tap in the bottom left quarter of the trackpad.")
        case .bottomRight?: return Loc.format("%lld-finger tap on the bottom right quarter", n, comment: "Trigger: a tap in the bottom right quarter of the trackpad.")
        case .topEdge?: return Loc.format("%lld-finger tap on the top edge", n, comment: "Trigger: a tap in the narrow strip along the top edge of the trackpad.")
        case .bottomEdge?: return Loc.format("%lld-finger tap on the bottom edge", n, comment: "Trigger: a tap in the narrow strip along the bottom edge of the trackpad.")
        case .leftEdge?: return Loc.format("%lld-finger tap on the left edge", n, comment: "Trigger: a tap in the narrow strip along the left edge of the trackpad.")
        case .rightEdge?: return Loc.format("%lld-finger tap on the right edge", n, comment: "Trigger: a tap in the narrow strip along the right edge of the trackpad.")
        case .topLeftCorner?: return Loc.format("%lld-finger tap in the top left corner", n, comment: "Trigger: a tap in the small square in the top left corner of the trackpad.")
        case .topRightCorner?: return Loc.format("%lld-finger tap in the top right corner", n, comment: "Trigger: a tap in the small square in the top right corner of the trackpad.")
        case .bottomLeftCorner?: return Loc.format("%lld-finger tap in the bottom left corner", n, comment: "Trigger: a tap in the small square in the bottom left corner of the trackpad.")
        case .bottomRightCorner?: return Loc.format("%lld-finger tap in the bottom right corner", n, comment: "Trigger: a tap in the small square in the bottom right corner of the trackpad.")
        default: return tapTitle(n, nil) // never: `named` is never a landing zone
        }
    }

    /// "2-finger double tap on the upper part": a whole text per zone (#41).
    private static func doubleTapTitle(_ n: Int, _ zone: TapZone?) -> String {
        // A landing zone has its edge's title (TapZone.named).
        switch zone?.named {
        case nil: return Loc.format("%lld-finger double tap", n, comment: "Trigger: two quick taps with this many fingers on the whole trackpad. A noun phrase: it also stands first in the rule sentence.")
        case .upper?: return Loc.format("%lld-finger double tap on the upper part", n, comment: "Trigger: two quick taps in the upper part of the trackpad (the top 40 %).")
        case .lower?: return Loc.format("%lld-finger double tap on the lower part", n, comment: "Trigger: two quick taps in the lower part of the trackpad.")
        case .topLeft?: return Loc.format("%lld-finger double tap on the top left quarter", n, comment: "Trigger: two quick taps in the top left quarter of the trackpad.")
        case .topRight?: return Loc.format("%lld-finger double tap on the top right quarter", n, comment: "Trigger: two quick taps in the top right quarter of the trackpad.")
        case .bottomLeft?: return Loc.format("%lld-finger double tap on the bottom left quarter", n, comment: "Trigger: two quick taps in the bottom left quarter of the trackpad.")
        case .bottomRight?: return Loc.format("%lld-finger double tap on the bottom right quarter", n, comment: "Trigger: two quick taps in the bottom right quarter of the trackpad.")
        case .topEdge?: return Loc.format("%lld-finger double tap on the top edge", n, comment: "Trigger: two quick taps in the narrow strip along the top edge of the trackpad.")
        case .bottomEdge?: return Loc.format("%lld-finger double tap on the bottom edge", n, comment: "Trigger: two quick taps in the narrow strip along the bottom edge of the trackpad.")
        case .leftEdge?: return Loc.format("%lld-finger double tap on the left edge", n, comment: "Trigger: two quick taps in the narrow strip along the left edge of the trackpad.")
        case .rightEdge?: return Loc.format("%lld-finger double tap on the right edge", n, comment: "Trigger: two quick taps in the narrow strip along the right edge of the trackpad.")
        case .topLeftCorner?: return Loc.format("%lld-finger double tap in the top left corner", n, comment: "Trigger: two quick taps in the small square in the top left corner of the trackpad.")
        case .topRightCorner?: return Loc.format("%lld-finger double tap in the top right corner", n, comment: "Trigger: two quick taps in the small square in the top right corner of the trackpad.")
        case .bottomLeftCorner?: return Loc.format("%lld-finger double tap in the bottom left corner", n, comment: "Trigger: two quick taps in the small square in the bottom left corner of the trackpad.")
        case .bottomRightCorner?: return Loc.format("%lld-finger double tap in the bottom right corner", n, comment: "Trigger: two quick taps in the small square in the bottom right corner of the trackpad.")
        default: return doubleTapTitle(n, nil) // never: `named` is never a landing zone
        }
    }

    /// "3-finger click on the upper part": a whole text per zone (#41, #56).
    private static func clickTitle(_ n: Int, _ zone: TapZone?) -> String {
        // A landing zone has its edge's title (TapZone.named).
        switch zone?.named {
        case nil: return Loc.format("%lld-finger click", n, comment: "Trigger: a physical click of the trackpad (pressed down until it clicks) with this many fingers, anywhere on it. A noun phrase: it also stands first in the rule sentence. Use the macOS word for a click.")
        case .upper?: return Loc.format("%lld-finger click on the upper part", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the upper part of the trackpad (the top 40 %).")
        case .lower?: return Loc.format("%lld-finger click on the lower part", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the lower part of the trackpad.")
        case .topLeft?: return Loc.format("%lld-finger click on the top left quarter", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the top left quarter of the trackpad.")
        case .topRight?: return Loc.format("%lld-finger click on the top right quarter", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the top right quarter of the trackpad.")
        case .bottomLeft?: return Loc.format("%lld-finger click on the bottom left quarter", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the bottom left quarter of the trackpad.")
        case .bottomRight?: return Loc.format("%lld-finger click on the bottom right quarter", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the bottom right quarter of the trackpad.")
        case .topEdge?: return Loc.format("%lld-finger click on the top edge", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the narrow strip along the top edge of the trackpad.")
        case .bottomEdge?: return Loc.format("%lld-finger click on the bottom edge", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the narrow strip along the bottom edge of the trackpad.")
        case .leftEdge?: return Loc.format("%lld-finger click on the left edge", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the narrow strip along the left edge of the trackpad.")
        case .rightEdge?: return Loc.format("%lld-finger click on the right edge", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the narrow strip along the right edge of the trackpad.")
        case .topLeftCorner?: return Loc.format("%lld-finger click in the top left corner", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the small square in the top left corner of the trackpad.")
        case .topRightCorner?: return Loc.format("%lld-finger click in the top right corner", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the small square in the top right corner of the trackpad.")
        case .bottomLeftCorner?: return Loc.format("%lld-finger click in the bottom left corner", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the small square in the bottom left corner of the trackpad.")
        case .bottomRightCorner?: return Loc.format("%lld-finger click in the bottom right corner", n, comment: "Trigger: a physical click of the trackpad with this many fingers, in the small square in the bottom right corner of the trackpad.")
        default: return clickTitle(n, nil) // never: `named` is never a landing zone
        }
    }

    /// "3-finger Force Click on the upper part": a whole text per zone (#41, #56).
    private static func forceClickTitle(_ n: Int, _ zone: TapZone?) -> String {
        // A landing zone has its edge's title (TapZone.named).
        switch zone?.named {
        case nil: return Loc.format("%lld-finger Force Click", n, comment: "Trigger: a Force Click (pressing the trackpad on, past the click, until it clicks a second time) with this many fingers, anywhere on it. A noun phrase. “Force Click” is an Apple term: use the name macOS uses in your language.")
        case .upper?: return Loc.format("%lld-finger Force Click on the upper part", n, comment: "Trigger: a Force Click with this many fingers, in the upper part of the trackpad (the top 40 %).")
        case .lower?: return Loc.format("%lld-finger Force Click on the lower part", n, comment: "Trigger: a Force Click with this many fingers, in the lower part of the trackpad.")
        case .topLeft?: return Loc.format("%lld-finger Force Click on the top left quarter", n, comment: "Trigger: a Force Click with this many fingers, in the top left quarter of the trackpad.")
        case .topRight?: return Loc.format("%lld-finger Force Click on the top right quarter", n, comment: "Trigger: a Force Click with this many fingers, in the top right quarter of the trackpad.")
        case .bottomLeft?: return Loc.format("%lld-finger Force Click on the bottom left quarter", n, comment: "Trigger: a Force Click with this many fingers, in the bottom left quarter of the trackpad.")
        case .bottomRight?: return Loc.format("%lld-finger Force Click on the bottom right quarter", n, comment: "Trigger: a Force Click with this many fingers, in the bottom right quarter of the trackpad.")
        case .topEdge?: return Loc.format("%lld-finger Force Click on the top edge", n, comment: "Trigger: a Force Click with this many fingers, in the narrow strip along the top edge of the trackpad.")
        case .bottomEdge?: return Loc.format("%lld-finger Force Click on the bottom edge", n, comment: "Trigger: a Force Click with this many fingers, in the narrow strip along the bottom edge of the trackpad.")
        case .leftEdge?: return Loc.format("%lld-finger Force Click on the left edge", n, comment: "Trigger: a Force Click with this many fingers, in the narrow strip along the left edge of the trackpad.")
        case .rightEdge?: return Loc.format("%lld-finger Force Click on the right edge", n, comment: "Trigger: a Force Click with this many fingers, in the narrow strip along the right edge of the trackpad.")
        case .topLeftCorner?: return Loc.format("%lld-finger Force Click in the top left corner", n, comment: "Trigger: a Force Click with this many fingers, in the small square in the top left corner of the trackpad.")
        case .topRightCorner?: return Loc.format("%lld-finger Force Click in the top right corner", n, comment: "Trigger: a Force Click with this many fingers, in the small square in the top right corner of the trackpad.")
        case .bottomLeftCorner?: return Loc.format("%lld-finger Force Click in the bottom left corner", n, comment: "Trigger: a Force Click with this many fingers, in the small square in the bottom left corner of the trackpad.")
        case .bottomRightCorner?: return Loc.format("%lld-finger Force Click in the bottom right corner", n, comment: "Trigger: a Force Click with this many fingers, in the small square in the bottom right corner of the trackpad.")
        default: return forceClickTitle(n, nil) // never: `named` is never a landing zone
        }
    }
}

import Foundation

/// The triggers the rule editor offers in its searchable list (#6, ADR-0017).
///
/// The list holds every trackpad trigger the user could also record (`TriggerRecording.recordableTrackpadTriggers`),
/// plus the one-finger tap, which recording leaves out because a hand on the trackpad would make it by accident
/// (#55, `listedTrackpadTriggers`). Double taps are not separate entries: any tap, picked or recorded, becomes
/// one with the Double tap checkbox next to it (`Trigger.withDoubleTap`), so the list stays short. Key combos have no list: there are too many, they are recorded.
///
/// Adding a trigger: a new `Trigger` case lands here in `entries`, `group(of:)` and `symbol(for:)`; the compiler
/// points at the switches. Options of a trigger (for example a tap zone) are edited next to the chosen trigger,
/// not as separate list entries, so the list stays short.
public enum TriggerCatalog {
    public enum Group: String, CaseIterable, Sendable {
        /// The keyboard is first (#149): it was at the end, under every gesture, and nobody found it.
        case keyboard, tap, click, swipe, pinch, rotate, hold, edge, shape, mouse, system

        public var title: String {
            switch self {
            case .tap: return Loc.string("Tap", comment: "Section of the trigger list: taps on the trackpad. A noun.")
            case .click: return Loc.string("Click", comment: "Section of the trigger list: physical clicks of the trackpad (pressing it down). A noun. Use the macOS word for a click.")
            case .swipe: return Loc.string("Swipe", comment: "Section of the trigger list: swipes on the trackpad. A noun.")
            case .pinch: return Loc.string("Pinch", comment: "Section of the trigger list: pinches on the trackpad. A noun.")
            case .rotate: return SystemGesture.rotate.title
            case .hold: return Loc.string("Hold", comment: "Section of the trigger list: fingers that land on the trackpad together and stay there, still, for a moment (not pressed down). A noun.")
            case .edge: return Loc.string("Edge slide", comment: "Section of the trigger list: one finger slides along an edge of the trackpad to change brightness or volume. A noun.")
            case .shape: return Loc.string("Shapes", comment: "Section of the trigger list: shapes drawn on the trackpad (a circle, a check mark, …) that run a rule. A noun, plural.")
            case .system: return Loc.string("The Mac", comment: "Section of the trigger list: things that happen on the Mac itself, such as an app opening or the power being connected. A noun.")
            case .mouse: return Loc.string("Mouse", comment: "The name of the feature about a mouse: its module in the Overview and its section.")
            case .keyboard: return Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.")
            }
        }
    }

    public struct Entry: Identifiable, Hashable, Sendable {
        public var trigger: Trigger
        public var title: String
        public var keywords: [String]
        public var symbol: String
        public var group: Group

        public var id: String { title }

        /// The gesture acts while the fingers move (`Trigger.isContinuous`): the list marks it.
        public var followsFingers: Bool { trigger.isContinuous }
    }

    /// All list entries in the app's language, grouped tap → swipe → pinch, then by finger count. Ordered by
    /// the English titles, so the order is the same in every language.
    /// The trackpad triggers of the list: the recordable ones, the one-finger tap, clicks with 1–5 fingers
    /// (#56; recording leaves clicks out: the user clicks to get around in the Rules window) and holds with 2–5
    /// fingers (#57; recording leaves them out: a hand that rests while the user gets ready would record one). A
    /// Force Click is not a separate entry: the Force Click checkbox turns a click into one (`Trigger.withForceClick`).
    public static let listedTrackpadTriggers: Set<Trigger> = TriggerRecording.recordableTrackpadTriggers
        .union([.trackpadTap(fingers: 1)])
        .union((1...5).map { .trackpadClick(fingers: $0) })
        .union(HoldSettings.fingerCounts.map { .trackpadHold(fingers: $0) })
        .union(slideTriggers)
        .union(turnTriggers)
        .union(spreadTriggers)
        .union(shapeTriggers)
        .union(keyPressTriggers)
        .union([defaultTypedTrigger])
        .union([defaultMouseTrigger, defaultEdgeTrigger, defaultEventTrigger])

    /// The event a new rule starts from; which, and which app, are chosen beside the trigger.
    public static let defaultEventTrigger = Trigger.systemEvent(kind: .powerConnected)

    /// The mouse button a new rule starts from; button and way are chosen beside the trigger.
    public static let defaultMouseTrigger = Trigger.mouseButton(button: 3, press: .click)

    /// The corner a new rule starts from; place and way are chosen beside the trigger.
    public static let defaultEdgeTrigger = Trigger.screenEdge(place: .topLeft, action: .rest)

    /// A double press of each modifier key, and one of an ordinary key and one of two keys together to start from (#106, ADR-0051):
    /// which key is chosen beside the trigger in the editor. Listed but never recorded: a double press is not a key combo, and
    /// the keys of a recording are the user's own.
    public static let keyPressTriggers: Set<Trigger> = Set(KeyModifier.allCases.map { Trigger.doublePress(PressedKey.name(of: $0)) })
        .union([Trigger.doublePress("escape"), Trigger.chord("j", "k"), Trigger.defaultSequence,
                Trigger.modifierTap(key: .rightCommand)])

    /// The abbreviation a new rule starts from (#109, ADR-0054); the editor's field beside the trigger changes it. Listed
    /// but never recorded: what the user types is not a recording.
    public static let defaultTypedTrigger = Trigger.typed(";run")

    /// Slides with 3-5 fingers, both axes (#84, ADR-0044). Listed but never recorded: armed while recording they
    /// would take every swipe of 3-5 fingers (priority 19, before the swipe's 20), so they are picked from the
    /// list. Edge slides record as before.
    public static let slideTriggers: Set<Trigger> = {
        var triggers = Set<Trigger>()
        for fingers in 3...5 {
            for axis in SlideAxis.allCases { triggers.insert(.trackpadSlide(fingers: fingers, axis: axis)) }
        }
        return triggers
    }()

    /// Turns with 2-5 fingers (#86, ADR-0044). Listed under Rotate but never recorded: armed while recording they
    /// would take every rotation (priority 11, before the rotation's 12), so they are picked from the list.
    public static let turnTriggers: Set<Trigger> = Set((2...5).map { .trackpadTurn(fingers: $0) })

    /// Spreads with 2-5 fingers (#91, ADR-0044). Listed under Pinch but never recorded: armed while recording they
    /// would take every pinch (priority 9, before the pinch's 10), so they are picked from the list.
    public static let spreadTriggers: Set<Trigger> = Set((2...5).map { .trackpadSpread(fingers: $0) })

    /// The ready-made shapes (#61, ADR-0046), each with the way a drawing begins that a new rule has: one finger while
    /// Control and Option are held. Listed but never recorded: a drawing is picked from the list, and its way is
    /// chosen beside it.
    public static let shapeTriggers: Set<Trigger> = Set(ShapeLibrary.readyMadeIDs.map {
        Trigger.shape($0, way: ShapeWay(fingers: 1, keys: .defaultForShapes))
    })

    public static var entries: [Entry] {
        let all = listedTrackpadTriggers.map { trigger in
            (entry: entry(for: trigger), english: Loc.inEnglish { trigger.title })
        }
        return all.sorted { a, b in
            let ga = Group.allCases.firstIndex(of: a.entry.group)!, gb = Group.allCases.firstIndex(of: b.entry.group)!
            if ga != gb { return ga < gb }
            return a.english.localizedStandardCompare(b.english) == .orderedAscending
        }.map { $0.entry }
    }

    public static func search(_ query: String) -> [Entry] {
        entries.filter { CatalogSearch.matches(query, title: $0.title, keywords: $0.keywords) }
    }

    /// The entry with its search words in the app's language and in English, so "swipe" still finds swipes
    /// in German (#41).
    public static func entry(for trigger: Trigger) -> Entry {
        let localized = keywords(for: trigger)
        // The English title too, as ActionCatalog does: "pinch in" must find the pinch in, not only the
        // pinch out whose English keywords hold "in" (#42 review).
        let english = Loc.inEnglish { (trigger.sourceModuleID == "mouse" ? [] : CatalogSearch.words(trigger.title)) + keywords(for: trigger) }
        // The list offers the kind, not one abbreviation: the one is edited beside the chosen trigger.
        var mouse = false
        if case .mouseButton = trigger { mouse = true }
        var edge = false
        if case .screenEdge = trigger { edge = true }
        var event = false
        if case .systemEvent = trigger { event = true }
        let title = event
            ? Loc.string("Something happens on the Mac", comment: "Entry of the list of triggers: an app opens or quits, the power is connected, the Mac wakes. A short phrase.")
            : edge
            ? Loc.string("A screen corner or edge", comment: "Entry of the list of triggers. A noun phrase, like the other entries.")
            : mouse
            ? Loc.string("A mouse button", comment: "Entry of the list of triggers: a button of a mouse beyond left and right. A noun phrase, like the other entries.")
            : trigger.modifierTapKey != nil
            ? Loc.string("A modifier key pressed alone", comment: "Entry of the list of triggers: the rule runs when Command, Option, Control or Shift is pressed and let go with nothing else. A noun phrase, like the other entries.")
            : trigger.typedParts == nil ? trigger.title
            : Loc.string("Typing an abbreviation", comment: "Entry of the list of triggers: the rule runs when a short text the user chooses is typed. A noun phrase, like the other entries.")
        return Entry(trigger: trigger, title: title,
                     keywords: localized == english ? localized : localized + english,
                     symbol: symbol(for: trigger), group: group(of: trigger))
    }

    private static func keywords(for trigger: Trigger) -> [String] {
        let group = group(of: trigger)
        var keywords = [Loc.string("trackpad", comment: "Search word for every trackpad trigger. Not shown. Use the macOS word for trackpad."),
                        Loc.string("fingers", comment: "Search word for every trackpad trigger. Not shown."),
                        group.title]
        switch trigger {
        case .trackpadTap(1, _):
            keywords.append(Loc.string("click", comment: "Search word for the 1-finger tap (macOS calls it tap to click). Not shown."))
        case .trackpadDoubleTap:
            keywords.append(Loc.string("double twice", comment: "Search words for double taps, separated by spaces. Not shown."))
        case .trackpadClick, .trackpadForceClick:
            keywords.append(Loc.string("press button force middle", comment: "Search words for clicks of the trackpad, separated by spaces. Not shown."))
        case .trackpadSwipe(_, let direction):
            // A diagonal's title names its corner ("to the top left"); its search words do not hold "up" or
            // "left", so "3 swipe up" finds the straight swipe only.
            keywords.append(direction.isDiagonal
                ? Loc.string("diagonal corner", comment: "Search words for diagonal swipes (towards a corner of the trackpad), separated by spaces. Not shown.")
                : directionWord(direction))
        case .trackpadEdgeSwipe:
            // The title names the edge; these words find all four.
            keywords.append(Loc.string("edge border notification", comment: "Search words for two-finger swipes in from an edge of the trackpad, separated by spaces (one of them opens Notification Center). Not shown."))
        case .trackpadRotate(_, let direction):
            // "Rotate left" and "rotate right", as other gesture apps call them.
            keywords.append(direction == .clockwise
                ? Loc.string("right turn twist", comment: "Search words for a clockwise rotation of the fingers on the trackpad, separated by spaces. Not shown.")
                : Loc.string("left turn twist anticlockwise", comment: "Search words for a counterclockwise rotation of the fingers on the trackpad, separated by spaces. Not shown."))
        case .trackpadHold:
            keywords.append(Loc.string("rest still wait long keep", comment: "Search words for holds (fingers that land together and rest still on the trackpad), separated by spaces. Not shown."))
        case .trackpadTipTap(_, let side):
            // Other apps' name for it ("tip-tap") finds it too, in English.
            keywords.append(Loc.string("tiptap tip resting beside", comment: "Search words for a tap beside resting fingers (other apps call it “tip-tap”), separated by spaces. Not shown."))
            keywords.append(directionWord(side == .left ? .left : .right))
        case .trackpadPinch(_, let direction):
            keywords.append(direction == .inward
                ? Loc.string("zoom out squeeze", comment: "Search words for a pinch in, separated by spaces. Not shown.")
                : Loc.string("zoom in spread", comment: "Search words for a pinch out, separated by spaces. Not shown."))
        case .keyboardShortcut:
            keywords = [Loc.string("key shortcut combo", comment: "Search words for a key combo trigger, separated by spaces. Not shown.")]
        case .keyDoublePress:
            keywords = [Loc.string("key double twice press modifier command shift option control", comment: "Search words for a key pressed twice in a row (two Commands, two Shifts, any key), separated by spaces. Not shown. Use the macOS names of the modifier keys.")]
        case .keySequence:
            keywords = [Loc.string("leader sequence key then keys hyper hint", comment: "Search words for a leader sequence (a leader key, then a few keys, with a hint of what can follow), separated by spaces. Not shown. Hyper is the name of a modifier combination.")]
        case .typedText:
            keywords = [Loc.string("typing typed text abbreviation snippet expand word", comment: "Search words for the trigger “an abbreviation is typed” (text expansion), separated by spaces. Not shown.")]
        case .modifierTap:
            keywords = [Loc.string("modifier alone single tap left right command option control shift", comment: "Search words for a modifier key (Command, Option, Control, Shift, left or right) pressed on its own, separated by spaces. Not shown. Use the macOS names of the modifier keys.")]
        case .mouseButton:
            keywords = [Loc.string("mouse button middle back forward side", comment: "Search words for the buttons of a mouse, separated by spaces. Not shown.")]
        case .systemEvent:
            keywords = [Loc.string("app opens quits launch power adapter battery charger wake sleep event time clock usb bluetooth device wifi network clipboard copy", comment: "Search words for triggers that happen on the Mac itself, separated by spaces. Not shown.")]
        case .screenEdge:
            keywords = [Loc.string("screen corner edge hot pointer wheel", comment: "Search words for the corners and edges of the screen, separated by spaces. Not shown.")]
        case .keyChord:
            keywords = [Loc.string("keys together chord same time simultaneous", comment: "Search words for two keys pressed together, separated by spaces. Not shown.")]
        case .trackpadSlide(_, let axis):
            keywords.append(Loc.string("slide slider follow brightness volume sound display", comment: "Search words for slides with 3-5 fingers (the level of the volume or the brightness follows the fingers), separated by spaces. Not shown."))
            keywords += axis.directions.map(directionWord)
        case .trackpadTurn:
            keywords.append(Loc.string("turn knob follow clockwise brightness volume sound display", comment: "Search words for turns with 2-5 fingers (the level of the volume or the brightness follows the turn, like a knob), separated by spaces. Not shown."))
        case .trackpadSpread:
            keywords.append(Loc.string("spread pinch apart together follow brightness volume sound display", comment: "Search words for spreads with 2-5 fingers (the level of the volume or the brightness follows the fingers moving apart or together), separated by spaces. Not shown."))
        case .trackpadShape:
            keywords.append(Loc.string("draw drawing shape sketch pen gesture symbol", comment: "Search words for shapes drawn on the trackpad, separated by spaces. Not shown."))
        case .trackpadEdgeSlide(let edge):
            keywords.append(Loc.string("edge slider brightness volume sound display", comment: "Search words for the edge slides, separated by spaces. Not shown."))
            keywords.append(directionWord(edge == .left ? .left : .right))
        default:
            break
        }
        return keywords.flatMap { $0.split(separator: " ").map(String.init) }
    }

    /// The search word of a straight direction.
    private static func directionWord(_ direction: SwipeDirection) -> String {
        switch direction {
        case .up: return Loc.string("up", comment: "Search word for swipes up. Not shown.")
        case .down: return Loc.string("down", comment: "Search word for swipes down. Not shown.")
        case .left: return Loc.string("left", comment: "Search word for swipes to the left. Not shown.")
        case .right: return Loc.string("right", comment: "Search word for swipes to the right. Not shown.")
        case .upLeft, .upRight, .downLeft, .downRight: return "" // never: diagonals have their own words
        }
    }

    public static func group(of trigger: Trigger) -> Group {
        switch trigger {
        case .trackpadTap, .trackpadDoubleTap, .trackpadTipTap: return .tap
        case .trackpadClick, .trackpadForceClick: return .click
        case .trackpadSwipe, .trackpadEdgeSwipe, .trackpadSlide: return .swipe
        case .trackpadPinch, .trackpadSpread: return .pinch
        case .trackpadRotate, .trackpadTurn: return .rotate
        case .trackpadHold: return .hold
        case .trackpadEdgeSlide: return .edge
        case .trackpadShape: return .shape
        case .keyboardShortcut, .keyDoublePress, .keyChord, .keySequence, .typedText, .modifierTap: return .keyboard
        case .mouseButton, .screenEdge: return .mouse
        case .systemEvent: return .system
        }
    }

    /// SF Symbol name for a trigger.
    public static func symbol(for trigger: Trigger) -> String {
        switch trigger {
        case .trackpadTap: return "hand.tap"
        case .trackpadDoubleTap: return "hand.tap.fill"
        case .trackpadClick: return "cursorarrow.click"
        case .trackpadForceClick: return "cursorarrow.click.2"
        case .trackpadSwipe(_, let direction):
            switch direction {
            case .up: return "arrow.up"
            case .down: return "arrow.down"
            case .left: return "arrow.left"
            case .right: return "arrow.right"
            case .upLeft: return "arrow.up.left"
            case .upRight: return "arrow.up.right"
            case .downLeft: return "arrow.down.left"
            case .downRight: return "arrow.down.right"
            }
        case .trackpadEdgeSwipe(let edge):
            // The arrow points the way the fingers go: inwards, away from the edge.
            switch edge {
            case .left: return "arrow.right.circle"
            case .right: return "arrow.left.circle"
            case .top: return "arrow.down.circle"
            case .bottom: return "arrow.up.circle"
            }
        case .trackpadPinch(_, let direction):
            return direction == .inward
                ? "arrow.down.right.and.arrow.up.left"
                : "arrow.up.left.and.arrow.down.right"
        case .trackpadRotate(_, let direction):
            return direction == .clockwise ? "arrow.clockwise" : "arrow.counterclockwise"
        case .trackpadSlide(_, let axis): return axis == .vertical ? "arrow.up.and.down" : "arrow.left.and.right"
        case .trackpadTurn: return "arrow.clockwise.circle"
        case .trackpadSpread: return "arrow.up.left.and.arrow.down.right"
        case .trackpadHold: return "hand.raised"
        case .trackpadShape(let shape, _, _):
            switch ReadyMadeShape(rawValue: shape) {
            case .circle?: return "circle"
            case .triangle?: return "triangle"
            case .square?: return "square"
            case .check?: return "checkmark"
            case .caret?: return "chevron.up"
            case .zigzag?: return "bolt"
            case .l?: return "l.square"
            case .s?: return "s.square"
            case nil: return "pencil.and.scribble"
            }
        case .trackpadTipTap(_, let side): return side == .left ? "hand.point.left" : "hand.point.right"
        case .keyboardShortcut: return "keyboard"
        case .keyDoublePress: return "keyboard.badge.ellipsis"
        case .keyChord: return "keyboard.chevron.compact.down"
        case .modifierTap: return "command.square"
        case .mouseButton: return "computermouse"
        case .screenEdge: return "rectangle.inset.topleft.filled"
        case .systemEvent: return "bolt"
        case .keySequence: return "list.bullet.indent"
        case .typedText: return "character.cursor.ibeam"
        case .trackpadEdgeSlide(let edge):
            return edge == .left ? "rectangle.lefthalf.inset.filled" : "rectangle.righthalf.inset.filled"
        }
    }
}

// MARK: - Tap zones (#19)

extension Trigger {
    /// The zone of a tap, double tap, click or Force Click (#56: clicks have the same zones as taps); nil for
    /// the whole trackpad and for other triggers.
    public var tapZone: TapZone? {
        switch self {
        case .trackpadTap(_, let zone), .trackpadDoubleTap(_, let zone),
             .trackpadClick(_, let zone), .trackpadForceClick(_, let zone): return zone
        default: return nil
        }
    }

    /// Whether the trigger can carry a zone (taps, double taps, clicks and Force Clicks can).
    public var acceptsTapZone: Bool {
        switch self {
        case .trackpadTap, .trackpadDoubleTap, .trackpadClick, .trackpadForceClick: return true
        default: return false
        }
    }

    /// A click or a Force Click of the trackpad (#56).
    public var isClick: Bool {
        switch self {
        case .trackpadClick, .trackpadForceClick: return true
        default: return false
        }
    }

    /// Whether the trigger is a Force Click.
    public var isForceClick: Bool {
        if case .trackpadForceClick = self { return true }
        return false
    }

    /// The same click as a plain click or a Force Click, fingers and zone kept (#56). Other triggers are
    /// returned unchanged.
    public func withForceClick(_ force: Bool) -> Trigger {
        switch self {
        case .trackpadClick(let fingers, let zone), .trackpadForceClick(let fingers, let zone):
            return force ? .trackpadForceClick(fingers: fingers, zone: zone) : .trackpadClick(fingers: fingers, zone: zone)
        default:
            return self
        }
    }

    /// A slide with 3-5 fingers (#84).
    public var isSlide: Bool {
        if case .trackpadSlide = self { return true }
        return false
    }

    /// A turn with 2-5 fingers (#86).
    public var isTurn: Bool {
        if case .trackpadTurn = self { return true }
        return false
    }

    /// A spread with 2-5 fingers (#91).
    public var isSpread: Bool {
        if case .trackpadSpread = self { return true }
        return false
    }

    /// A two-finger swipe in from an edge (#58).
    public var isEdgeSwipe: Bool {
        if case .trackpadEdgeSwipe = self { return true }
        return false
    }

    /// Fingers turning around their centre (#59).
    public var isRotate: Bool {
        if case .trackpadRotate = self { return true }
        return false
    }

    /// Fingers landing together and resting (#57).
    public var isHold: Bool {
        if case .trackpadHold = self { return true }
        return false
    }

    /// A tap beside resting fingers (#57).
    public var isTipTap: Bool {
        if case .trackpadTipTap = self { return true }
        return false
    }

    /// Whether the trigger is a double tap.
    public var isDoubleTap: Bool {
        if case .trackpadDoubleTap = self { return true }
        return false
    }

    /// The same tap as a single or a double tap, zone kept (#55): a recorded tap becomes a double tap in the
    /// rule editor. Other triggers are returned unchanged.
    public func withDoubleTap(_ double: Bool) -> Trigger {
        switch self {
        case .trackpadTap(let fingers, let zone), .trackpadDoubleTap(let fingers, let zone):
            return double ? .trackpadDoubleTap(fingers: fingers, zone: zone) : .trackpadTap(fingers: fingers, zone: zone)
        default:
            return self
        }
    }

    /// The same tap, double tap, click or Force Click with another zone (nil: the whole trackpad). Other
    /// triggers are returned unchanged.
    public func withTapZone(_ zone: TapZone?) -> Trigger {
        switch self {
        case .trackpadTap(let fingers, _): return .trackpadTap(fingers: fingers, zone: zone)
        case .trackpadDoubleTap(let fingers, _): return .trackpadDoubleTap(fingers: fingers, zone: zone)
        case .trackpadClick(let fingers, _): return .trackpadClick(fingers: fingers, zone: zone)
        case .trackpadForceClick(let fingers, _): return .trackpadForceClick(fingers: fingers, zone: zone)
        default: return self
        }
    }
}

extension TriggerCatalog {
    /// Choices of the zone picker, in order: the whole trackpad (nil), the two parts, the four quarters, the
    /// four edges, the four corners.
    public static let tapZoneChoices: [TapZone?] = [nil] + TapZone.allCases.map { Optional($0) }

    public static func tapZoneTitle(_ zone: TapZone?) -> String {
        guard let zone else { return Loc.string("Whole trackpad", comment: "Tap zone picker: the tap counts anywhere on the trackpad.") }
        return zone.title.prefix(1).uppercased() + zone.title.dropFirst()
    }
}

import Foundation

/// The parts of the gesture check (#79, ADR-0045), in the order the check goes through them.
public enum GestureCheckGroup: String, Codable, CaseIterable, Hashable, Sendable {
    /// Diagonal swipes, straight swipes with diagonals armed, swipes in from an edge (#58).
    case swipes
    /// Rotations and what must not be one (#59).
    case rotations
    /// Holds and taps beside resting fingers (#57).
    case rests
    /// 1- and 2-finger taps and double taps (#55).
    case taps
    /// Clicks of the trackpad (#56).
    case clicks
    /// Holds with the user's own rules (#57).
    case holdsWithRules

    public var title: String {
        switch self {
        case .swipes: return Loc.string("Swipes", comment: "Gesture check: title of the group of steps with diagonal swipes and swipes in from an edge.")
        case .rotations: return Loc.string("Rotations", comment: "Gesture check: title of the group of steps with fingers turning around their centre (the macOS gesture Rotate).")
        case .rests: return Loc.string("Holds and taps beside resting fingers", comment: "Gesture check: title of the group of steps where fingers rest still (a hold) or rest while another finger taps beside them.")
        case .taps: return Loc.string("Taps with one and two fingers", comment: "Gesture check: title of the group of steps with 1- and 2-finger taps and double taps.")
        case .clicks: return Loc.string("Clicks", comment: "Gesture check: title of the group of steps where the trackpad is pressed down until it clicks. Use the macOS word for a click.")
        case .holdsWithRules: return Loc.string("Holds with your rules", comment: "Gesture check: title of the last group, where a hold is tried with a real rule of the user's.")
        }
    }
}

/// The answer to a step the user judges himself (`GestureCheckStep.Kind.manual`).
public enum GestureCheckManualAnswer: String, Codable, Hashable, Sendable {
    case works
    case doesNotWork
    case skipped
}

/// One step of the gesture check (#79, ADR-0045): one gesture, asked for a few times, or one thing to try by
/// hand. The id is stable: it is also the name of the step's touch recording and the start of the fixture
/// names made from it (`Fixtures/touches/README.md`, "Recordings still needed").
public struct GestureCheckStep: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// Each touch passes if the check recognized exactly this gesture (or this tap in any zone of it).
        case expect(Trigger)
        /// Each touch passes if the check recognized none of these.
        case expectNone(of: Set<Trigger>)
        /// No pass or fail: what the check said is kept, to be looked at later.
        case observe
        /// The user tries it with his real rules and says whether it works.
        case manual
    }

    /// How to make a gesture: one short sentence after the generic "Make this gesture: …".
    public enum Hint: Hashable, Sendable {
        case diagonal, quickStraight, edgeSwipe, rotation, pinchTurning, hold, tipTap, restThenSwipe, tap
    }

    /// What the step asks for, when it is not "make this gesture".
    public enum Ask: Hashable, Sendable {
        case gesture(Hint?)
        case scrollFromEdge, scrollToEdge, smallTwist, scrollArc, restThumbPoint, tapBetween, scrollLate
        case restHand(fingers: Int), restPalm
        case doubleTap(fingers: Int)
        case click(fingers: Int)
        case clicksWithoutRule, middleClickRule, pauseWhilePressed, menuBarIcon, restAndMouseClick, forceClick, holdAndPause
    }

    public let id: String
    public let group: GestureCheckGroup
    public let kind: Kind
    public let ask: Ask
    /// Touches asked for; 0 for a manual step.
    public let repetitions: Int
    /// What the check arms for this step, on top of what the real rules arm (`TouchDiagnostics.configure(…
    /// checkTriggers:…)`): the step's gestures and their rivals, so the check decides as a real session with
    /// rules for them would. Never armed in the real sessions.
    public let arm: Set<Trigger>
    /// The fewest fingers a touch of this step has: a touch with fewer is a stray one (the pointer moved to a
    /// button) and is no attempt.
    public let fingers: Int

    public init(id: String, group: GestureCheckGroup, kind: Kind, ask: Ask, repetitions: Int, arm: Set<Trigger>, fingers: Int) {
        self.id = id
        self.group = group
        self.kind = kind
        self.ask = ask
        self.repetitions = kind == .manual ? 0 : max(1, repetitions)
        // An expected gesture, and every gesture that must not come, is always armed: unarmed, it could not be seen.
        var arm = arm
        switch kind {
        case .expect(let trigger): arm.insert(trigger)
        case .expectNone(let triggers): arm.formUnion(triggers)
        case .observe, .manual: break
        }
        self.arm = kind == .manual ? [] : arm
        self.fingers = max(1, fingers)
    }

    /// Automatic steps hold the user's rules back (nothing of his runs while he makes a gesture he was asked
    /// for) and record the touches; manual steps need his rules and record nothing.
    public var isManual: Bool { kind == .manual }

    /// The gesture asked for, if the step asks for one.
    public var expected: Trigger? {
        if case .expect(let trigger) = kind { return trigger }
        return nil
    }

    /// What to do, in the app's language: whole sentences.
    public var instruction: String {
        switch ask {
        case .gesture:
            guard let expected else { return "" }
            return Loc.format("Make this gesture: %@.", expected.title, comment: "Gesture check: what to do in a step. %@ is the name of a gesture as the trigger list has it, e.g. “3-finger swipe to the top right”. The step asks for it a few times; the window counts.")
        case .scrollFromEdge:
            return Loc.string("Scroll with two fingers as when reading, slowly, starting near an edge of the trackpad.", comment: "Gesture check: a step of ordinary scrolling that must not be taken for a swipe in from an edge.")
        case .scrollToEdge:
            return Loc.string("Scroll with two fingers until they reach an edge of the trackpad, then scroll back.", comment: "Gesture check: a step of ordinary scrolling that must not be taken for a swipe in from an edge.")
        case .smallTwist:
            return Loc.string("Twist two fingers a little, about 10 to 15 degrees, then lift them.", comment: "Gesture check: small careless turns that must not be taken for a rotation.")
        case .scrollArc:
            return Loc.string("Scroll with two fingers along an arc, the wrist resting, up and down and sideways.", comment: "Gesture check: scrolls along a curve that must not be taken for a rotation.")
        case .restThumbPoint:
            return Loc.string("Rest the thumb near the bottom edge while the index finger moves the pointer sideways and in circles.", comment: "Gesture check: a resting thumb and a pointing finger, which must be no rotation, no hold and no tap beside a resting finger.")
        case .tapBetween:
            return Loc.string("Rest two fingers a little apart, then tap once with a third finger between them.", comment: "Gesture check: a tap between resting fingers, which must not be taken for a tap beside them.")
        case .scrollLate:
            return Loc.string("Scroll with two fingers, the second finger landing a moment after the first.", comment: "Gesture check: a scroll whose second finger lands late, which must not be taken for a tap beside a resting finger.")
        case .restHand(let fingers):
            return Loc.format("Put your hand down to rest as when reading, with %lld fingers touching, for a few seconds, then lift it.", fingers, comment: "Gesture check: a step that only watches what a resting hand is taken for. The number of fingers touching. Plural.")
        case .restPalm:
            return Loc.string("Rest your palm and fingers on the trackpad for a few seconds, then lift them.", comment: "Gesture check: a step that only watches what a resting palm is taken for.")
        case .doubleTap(let fingers):
            return Loc.format("Keep the pointer over the drawing of the trackpad in this window, then double-tap with %lld fingers. Wait a moment before the next double tap.", fingers, comment: "Gesture check: double taps are recorded for later, the window counts each tap. The number of fingers. Plural.")
        case .click(let fingers):
            return Loc.format("Keep the pointer over the drawing of the trackpad in this window, then press the trackpad down with %lld fingers until it clicks.", fingers, comment: "Gesture check: physical clicks of the trackpad are recorded for later. The number of fingers. Plural. Use the macOS word for a click.")
        case .clicksWithoutRule:
            return Loc.string("Make sure no click rule is on in the Rules window. Then click, double-click, drag a window and select some text as always. Does everything work as before?", comment: "Gesture check: a step the user judges himself, with his real rules; he answers Works or Does Not Work.")
        case .middleClickRule:
            return Loc.format("In the Rules window, add the ready-made rule “%@” and switch it on. Click a link in your browser with three fingers: does it open in a new tab, while ordinary clicks stay as they were?", Self.middleClickRuleName, comment: "Gesture check: a step the user judges himself. %@ is the name of Dexterity's ready-made rule, as the Add Ready-Made Rule menu shows it. Use the quotation marks of your language.")
        case .pauseWhilePressed:
            return Loc.string("With that rule on, press the trackpad down with three fingers and keep it pressed. With the mouse, choose Pause in Dexterity's menu, then let go. Does every button still work afterwards? Turn Pause off again.", comment: "Gesture check: a step the user judges himself. Use the name of the Pause item of Dexterity's menu as translated.")
        case .menuBarIcon:
            return Loc.string("With another app in front, click Dexterity's menu bar icon with three fingers, then click in the Rules window with three fingers. Do both react as to an ordinary click?", comment: "Gesture check: a step the user judges himself, with the middle click rule on.")
        case .restAndMouseClick:
            return Loc.string("Rest your fingers on the trackpad and click with the mouse. Is it an ordinary click, without the rule running?", comment: "Gesture check: a step the user judges himself, with the middle click rule on.")
        case .forceClick:
            return Loc.string("Optional: add a rule for a 1-finger Force Click and Force Click with one finger. Does the rule run? Delete the rule afterwards.", comment: "Gesture check: a step the user judges himself; skipped without a Force Touch trackpad. “Force Click” is an Apple term: use the name macOS uses in your language.")
        case .holdAndPause:
            return Loc.string("Add a rule for a 3-finger hold. Rest three fingers on the trackpad; while they rest, turn Pause on with the mouse, then off again, then lift the fingers. Is it true that nothing ran, neither during the pause nor at the lift?", comment: "Gesture check: a step the user judges himself, with his real rules. Use the name of the Pause item of Dexterity's menu as translated.")
        }
    }

    /// How to make the gesture, if the step has a hint.
    public var hint: String? {
        guard case .gesture(let hint?) = ask else { return nil }
        switch hint {
        case .diagonal:
            return Loc.string("Swipe towards that corner of the trackpad.", comment: "Gesture check: how to make a diagonal swipe.")
        case .quickStraight:
            return Loc.string("Swipe quickly, as you would without thinking.", comment: "Gesture check: how to make a straight swipe while diagonal swipes are armed: carelessly, as in daily use.")
        case .edgeSwipe:
            return Loc.string("Land both fingers right at that edge, then swipe into the trackpad.", comment: "Gesture check: how to make a two-finger swipe in from an edge.")
        case .rotation:
            return Loc.string("Turn the fingers in place, as if turning a knob, as far as feels natural.", comment: "Gesture check: how to make a rotation (the macOS gesture Rotate).")
        case .pinchTurning:
            return Loc.string("Pinch carelessly, letting the fingers turn a little as they go.", comment: "Gesture check: how to make a careless pinch that turns a little; it must still be a pinch, not a rotation.")
        case .hold:
            return Loc.string("Land all fingers together, keep them still for about a second, then lift them.", comment: "Gesture check: how to make a hold (fingers that rest still).")
        case .tipTap:
            return Loc.string("Rest the fingers still for a moment, then tap once with one more finger on the side named.", comment: "Gesture check: how to make a tap beside resting fingers.")
        case .restThenSwipe:
            return Loc.string("Rest the fingers for a moment, less than half a second, then swipe up.", comment: "Gesture check: a swipe that begins with a short rest; it must still be a swipe, not a hold.")
        case .tap:
            return Loc.string("Keep the pointer over the drawing of the trackpad in this window, then tap as you tap anything.", comment: "Gesture check: how to make a 1- or 2-finger tap. With tap to click on, macOS also clicks where the pointer is, so the pointer stays over the window's drawing.")
        }
    }

    /// The name of Dexterity's ready-made rule for a middle click with a 3-finger click, as the Rules window
    /// offers it.
    static var middleClickRuleName: String {
        RuleFile.defaultRules.rules.first { $0.trigger == .trackpadClick(fingers: 3) }?.name ?? ""
    }
}

/// The standard plan of the gesture check (#79, ADR-0045): every new gesture of #55–#59, in groups, with the
/// recordings still needed (`Fixtures/touches/README.md`). About 230 touches, some 15 minutes.
public enum GestureCheckPlan {
    public static let standard: [GestureCheckStep] = swipes + rotations + rests + taps + clicks + holdsWithRules

    // MARK: - Arming

    /// Every swipe direction of a finger count, diagonals included.
    public static func swipes(fingers: Int) -> Set<Trigger> {
        Set(SwipeDirection.everyDirection.map { .trackpadSwipe(fingers: fingers, direction: $0) })
    }

    public static func rotations(fingers: Int) -> Set<Trigger> {
        Set(RotateDirection.allCases.map { .trackpadRotate(fingers: fingers, direction: $0) })
    }

    public static func pinches(fingers: Int) -> Set<Trigger> {
        Set(PinchDirection.allCases.map { .trackpadPinch(fingers: fingers, direction: $0) })
    }

    public static func tipTaps(resting: Int) -> Set<Trigger> {
        Set(TipTapSide.allCases.map { .trackpadTipTap(resting: resting, side: $0) })
    }

    public static var edgeSwipes: Set<Trigger> {
        Set(SwipeEdge.allCases.map { .trackpadEdgeSwipe(edge: $0) })
    }

    // MARK: - Groups

    private static func step(_ id: String, _ group: GestureCheckGroup, _ kind: GestureCheckStep.Kind,
                             _ ask: GestureCheckStep.Ask, _ repetitions: Int, arm: Set<Trigger> = [],
                             fingers: Int? = nil) -> GestureCheckStep {
        let least = fingers ?? kind.expectedFingers ?? 2
        return GestureCheckStep(id: id, group: group, kind: kind, ask: ask, repetitions: repetitions, arm: arm, fingers: least)
    }

    static var swipes: [GestureCheckStep] {
        var steps: [GestureCheckStep] = []
        let diagonals: [(String, SwipeDirection)] = [("up-left", .upLeft), ("up-right", .upRight), ("down-left", .downLeft),
                                                     ("down-right", .downRight)]
        for (name, direction) in diagonals {
            steps.append(step("swipe3-\(name)", .swipes, .expect(.trackpadSwipe(fingers: 3, direction: direction)),
                              .gesture(.diagonal), 5, arm: swipes(fingers: 3)))
        }
        for (name, direction) in [("up-left", SwipeDirection.upLeft), ("down-right", .downRight)] {
            steps.append(step("swipe4-\(name)", .swipes, .expect(.trackpadSwipe(fingers: 4, direction: direction)),
                              .gesture(.diagonal), 5, arm: swipes(fingers: 4)))
        }
        for direction in [SwipeDirection.up, .down, .left, .right] {
            steps.append(step("swipe3-\(direction.rawValue)", .swipes, .expect(.trackpadSwipe(fingers: 3, direction: direction)),
                              .gesture(.quickStraight), 5, arm: swipes(fingers: 3)))
        }
        // Only the step's own edge: a real session with a rule for it arms only that one.
        for edge in SwipeEdge.allCases {
            steps.append(step("swipe2-from-\(edge.rawValue)", .swipes, .expect(.trackpadEdgeSwipe(edge: edge)),
                              .gesture(.edgeSwipe), 5))
        }
        steps.append(step("scroll-from-edge", .swipes, .expectNone(of: edgeSwipes), .scrollFromEdge, 5))
        steps.append(step("scroll-to-edge", .swipes, .expectNone(of: edgeSwipes), .scrollToEdge, 3))
        return steps
    }

    static var rotations: [GestureCheckStep] {
        var steps: [GestureCheckStep] = []
        for (fingers, repetitions) in [(2, 5), (3, 3), (5, 3)] {
            for (name, direction) in [("cw", RotateDirection.clockwise), ("ccw", .counterclockwise)] {
                steps.append(step("rotate\(fingers)-\(name)", .rotations,
                                  .expect(.trackpadRotate(fingers: fingers, direction: direction)), .gesture(.rotation), repetitions,
                                  arm: rotations(fingers: fingers).union(pinches(fingers: fingers))
                                    .union(fingers >= 3 ? swipes(fingers: fingers) : [])))
            }
        }
        for direction in PinchDirection.allCases {
            steps.append(step("pinch2-turning-\(direction.rawValue)", .rotations, .expect(.trackpadPinch(fingers: 2, direction: direction)),
                              .gesture(.pinchTurning), 5, arm: rotations(fingers: 2).union(pinches(fingers: 2))))
        }
        steps.append(step("rotate2-small", .rotations, .expectNone(of: rotations(fingers: 2)), .smallTwist, 5))
        steps.append(step("scroll-arc", .rotations, .expectNone(of: rotations(fingers: 2)), .scrollArc, 5))
        steps.append(step("rest2-point", .rotations,
                          .expectNone(of: rotations(fingers: 2).union([.trackpadHold(fingers: 2)]).union(tipTaps(resting: 1))),
                          .restThumbPoint, 5))
        return steps
    }

    static var rests: [GestureCheckStep] {
        var steps: [GestureCheckStep] = []
        for fingers in 2...5 {
            steps.append(step("hold\(fingers)", .rests, .expect(.trackpadHold(fingers: fingers)), .gesture(.hold), 5))
        }
        for resting in 1...3 {
            for side in TipTapSide.allCases {
                steps.append(step("tiptap\(resting)-\(side.rawValue)", .rests, .expect(.trackpadTipTap(resting: resting, side: side)),
                                  .gesture(.tipTap), resting == 1 ? 5 : 3, arm: tipTaps(resting: resting)))
            }
        }
        for fingers in [3, 4] {
            steps.append(step("rest-then-swipe\(fingers)", .rests, .expect(.trackpadSwipe(fingers: fingers, direction: .up)),
                              .gesture(.restThenSwipe), 5, arm: [.trackpadHold(fingers: fingers)]))
        }
        steps.append(step("tiptap-between", .rests, .expectNone(of: tipTaps(resting: 2)), .tapBetween, 3, fingers: 3))
        steps.append(step("scroll2-late", .rests, .expectNone(of: tipTaps(resting: 1)), .scrollLate, 5))
        for fingers in [3, 4] {
            steps.append(step("rest-hand\(fingers)", .rests, .observe, .restHand(fingers: fingers), 3,
                              arm: [.trackpadHold(fingers: fingers)], fingers: fingers))
        }
        steps.append(step("rest-palm", .rests, .observe, .restPalm, 3,
                          arm: Set((2...5).map { .trackpadHold(fingers: $0) }), fingers: 2))
        return steps
    }

    /// 1- and 2-finger taps: the visualizer's frames carry the button state and the fingers' phases while it is
    /// open, so the check judges them without arming anything in the real session. Double taps are only
    /// watched: the check has no timer, so it never waits for a second tap (ADR-0037) and sees two taps.
    static var taps: [GestureCheckStep] {
        var steps: [GestureCheckStep] = []
        for fingers in [1, 2] {
            steps.append(step("tap\(fingers)", .taps, .expect(.trackpadTap(fingers: fingers)), .gesture(.tap), 5))
        }
        for fingers in [1, 2] {
            steps.append(step("doubletap\(fingers)", .taps, .observe, .doubleTap(fingers: fingers), 10,
                              arm: [.trackpadTap(fingers: fingers)], fingers: fingers))
        }
        return steps
    }

    /// Physical clicks are only watched (the trackpad module judges a click only for a click rule); then the
    /// manual steps with the user's own rules.
    static var clicks: [GestureCheckStep] {
        var steps: [GestureCheckStep] = []
        for fingers in 3...5 {
            steps.append(step("click\(fingers)", .clicks, .observe, .click(fingers: fingers), 3,
                              arm: [.trackpadTap(fingers: fingers)], fingers: fingers))
        }
        let manual: [(String, GestureCheckStep.Ask)] = [
            ("clicks-without-rule", .clicksWithoutRule), ("middle-click-rule", .middleClickRule),
            ("pause-while-pressed", .pauseWhilePressed), ("menu-bar-icon", .menuBarIcon),
            ("rest-and-mouse-click", .restAndMouseClick), ("force-click", .forceClick)
        ]
        for (id, ask) in manual {
            steps.append(step(id, .clicks, .manual, ask, 0, fingers: 1))
        }
        return steps
    }

    static var holdsWithRules: [GestureCheckStep] {
        [step("hold-and-pause", .holdsWithRules, .manual, .holdAndPause, 0, fingers: 1)]
    }
}

extension GestureCheckStep.Kind {
    /// The fingers of the expected gesture, for an `expect` step.
    var expectedFingers: Int? {
        guard case .expect(let trigger) = self else { return nil }
        return GestureKind(trigger)?.fingers
    }
}

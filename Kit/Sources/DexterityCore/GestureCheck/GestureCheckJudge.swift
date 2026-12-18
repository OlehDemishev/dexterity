import Foundation

/// One touch session of a step, judged (#79, ADR-0045). Its words are English, like a problem report: it goes
/// into the results file, which is read by whoever tunes the thresholds (rule 10).
public struct GestureCheckAttempt: Codable, Hashable, Sendable {
    public enum Result: String, Codable, Hashable, Sendable {
        case passed, failed, observed
    }

    /// A reason a recognizer gave, in English.
    public struct Miss: Codable, Hashable, Sendable {
        public var gesture: String
        public var reason: String

        public init(gesture: String, reason: String) {
            self.gesture = gesture
            self.reason = reason
        }
    }

    public var result: Result
    /// The touch session's number (`SessionVerdict.session`), to find it in the step's recording by order.
    public var session: Int
    /// The most fingers down at once.
    public var fingers: Int
    /// What the check recognized, if anything.
    public var recognized: Trigger?
    /// Its name, in English.
    public var recognizedTitle: String?
    /// The visualizer's sentence for the touch, in English.
    public var verdict: String
    /// Why nothing was recognized, most relevant first, in English.
    public var misses: [Miss]

    public init(result: Result, session: Int, fingers: Int, recognized: Trigger?, recognizedTitle: String?, verdict: String,
                misses: [Miss]) {
        self.result = result
        self.session = session
        self.fingers = fingers
        self.recognized = recognized
        self.recognizedTitle = recognizedTitle
        self.verdict = verdict
        self.misses = misses
    }

    enum CodingKeys: String, CodingKey {
        case result, session, fingers, recognized, recognizedTitle, verdict, misses
    }

    /// Lenient (ADR-0004): missing keys get defaults, a trigger this version does not know is left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        result = (try? c.decodeIfPresent(Result.self, forKey: .result)) ?? .observed
        session = (try? c.decodeIfPresent(Int.self, forKey: .session)) ?? 0
        fingers = (try? c.decodeIfPresent(Int.self, forKey: .fingers)) ?? 0
        recognized = try? c.decodeIfPresent(Trigger.self, forKey: .recognized)
        recognizedTitle = try? c.decodeIfPresent(String.self, forKey: .recognizedTitle)
        verdict = (try? c.decodeIfPresent(String.self, forKey: .verdict)) ?? ""
        misses = (try? c.decodeIfPresent([Miss].self, forKey: .misses)) ?? []
    }
}

/// Judges one finished touch session for a step of the gesture check (#79, ADR-0045).
///
/// One attempt is one touch session the visualizer gave a verdict for (ordinary pointing gets none, so moving
/// the pointer to a button burns nothing). The gesture is what the visualizer's check recognized
/// (`SessionVerdict.checked`): it is armed for the step, the real session is not. Two kinds of touches are
/// stray, not attempts, as far as the verdict alone tells cheaply:
/// - fewer fingers than the step's gesture has, unless the expected gesture was recognized anyway;
/// - a touch in which the trackpad was clicked, outside the click steps: a click on a button of the window.
public enum GestureCheckJudge {
    public enum Decision: Hashable, Sendable {
        case attempt(GestureCheckAttempt)
        case stray
    }

    /// What the check recognized in the session: its own trigger. Never what only the real session recognized:
    /// that one is armed with the user's rules alone, without the step's rivals, so a rule of his for the
    /// expected gesture would pass a touch the check let go. A click is the exception: the trackpad module
    /// alone judges clicks, the check never does.
    public static func recognized(_ verdict: SessionVerdict) -> Trigger? {
        if let checked = verdict.checked { return checked }
        if let trigger = verdict.verdict.trigger, trigger.clickFingers != nil { return trigger }
        return nil
    }

    /// `recognized` is `expected`, or a tap of it in one of its zones (the check zones taps to the quarter).
    public static func matches(_ recognized: Trigger, _ expected: Trigger) -> Bool {
        recognized == expected || recognized.matchChain.contains(expected)
    }

    public static func judge(_ step: GestureCheckStep, _ verdict: SessionVerdict) -> Decision {
        let found = recognized(verdict)
        let result: GestureCheckAttempt.Result
        switch step.kind {
        case .manual:
            return .stray
        case .expect(let expected):
            let hit = found.map { matches($0, expected) } ?? false
            if !hit, verdict.fingers < step.fingers { return .stray }
            if !hit, !isClickStep(step), wasClicked(verdict) { return .stray }
            result = hit ? .passed : .failed
        case .expectNone(let forbidden):
            if verdict.fingers < step.fingers || wasClicked(verdict) { return .stray }
            let hit = found.map { found in forbidden.contains { matches(found, $0) } } ?? false
            result = hit ? .failed : .passed
        case .observe:
            if verdict.fingers < step.fingers { return .stray }
            if !isClickStep(step), wasClicked(verdict) { return .stray }
            result = .observed
        }
        return .attempt(attempt(result, verdict, recognized: found))
    }

    /// The attempt, with every word in English.
    static func attempt(_ result: GestureCheckAttempt.Result, _ verdict: SessionVerdict, recognized: Trigger?) -> GestureCheckAttempt {
        Loc.inEnglish {
            GestureCheckAttempt(
                result: result, session: verdict.session, fingers: verdict.fingers, recognized: recognized,
                recognizedTitle: recognized?.title, verdict: verdict.verdict.headline,
                misses: verdict.verdict.misses.map { GestureCheckAttempt.Miss(gesture: $0.kind.title, reason: $0.miss.message) }
            )
        }
    }

    private static func isClickStep(_ step: GestureCheckStep) -> Bool {
        if case .click = step.ask { return true }
        return false
    }

    /// The trackpad was clicked during the touch, as far as the verdict says.
    static func wasClicked(_ verdict: SessionVerdict) -> Bool {
        switch verdict.verdict {
        case .clickDragged, .clickFingersUnknown: return true
        case .handled(let trigger, _), .unarmed(let trigger, _):
            if trigger.clickFingers != nil { return true }
        case .nothing, .noSecondTap: break
        }
        return verdict.verdict.misses.contains { entry in
            switch entry.miss {
            case .tapClicked, .holdClicked, .rotateClicked, .edgeSwipeClicked: return true
            default: return false
            }
        }
    }
}

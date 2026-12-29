import Foundation

/// Things worth knowing about a draft that do not stop it from being saved (#6).
public enum RuleWarning: Hashable, Sendable {
    /// Another enabled rule has the same trigger and works in some of the same apps. Only one of them
    /// runs: an app-specific rule wins over a global one, otherwise the earlier rule in the file.
    case sameTrigger(ruleID: UUID, ruleName: String)
    /// A key without ⌘, ⌃ or ⌥ is taken from typing everywhere the rule works.
    case plainKey
    /// The same, for a rule that has conditions (#108): the key is taken only while they hold, which is the point of a mode.
    case plainKeyWhile
    /// A condition asks about a variable that no other enabled rule ever sets or switches, and the draft does not either, so the
    /// condition never holds (`is off` and `is not` another value aside). `variable` is the name as the draft writes it.
    case variableNeverSet(variable: String)
    /// The draft sets or switches a variable that no enabled rule, the draft included, ever tests.
    case variableNeverTested(variable: String)
    /// A variable name of the draft looks like another name the rules use (a Cyrillic "а" for a Latin "a"), but is not the same: they are
    /// two variables. `name` is the draft's, `other` the one it looks like.
    case variableLooksAlike(name: String, other: String)
    /// The conditions of the draft can never all hold at once (a variable is two values), so the rule never runs.
    case conditionsNeverHold
    /// The rule runs a shell command or AppleScript.
    case runsCode
    /// macOS uses the same gesture (#7). We cannot stop it, so both happen.
    case systemGesture(SystemGesture)
    /// A Force Click rule that cannot fire on this Mac now (#56): no trackpad with Force Touch, or Force
    /// Click is off in Trackpad settings.
    case forceClickUnavailable(ForceClickAvailability)
    /// A click rule that keeps the normal click back, while a macOS setting is on that makes clicks from
    /// touches alone (#56): the click is never kept back then; the rule runs at the up (ADR-0040).
    case clickNotKeptBack(ButtonlessClickSetting)
    /// A hold rule (#57, ADR-0043): it also runs when a hand merely rests on the trackpad with that many fingers,
    /// landed together and still for `seconds`. Shown for every enabled hold rule: the editor cannot tell a
    /// deliberate hold from a resting hand, nor can Dexterity.
    case holdRunsOnRestingHand(seconds: Double)
    /// A slide with 3-5 fingers and a swipe of the same fingers along its axis, in some of the same apps
    /// (ADR-0044). Where both apply the slide begins and the swipe never fires. `draftIsTheSlide` says which of the
    /// two the draft is; the name is the other rule's.
    case followedInstead(ruleID: UUID, ruleName: String, draftIsTheSlide: Bool)
    /// A turn with 2-5 fingers and a rotation of the same fingers, either way round, in some of the same apps
    /// (ADR-0044, #86). Where both apply the turn begins and the rotation never fires. `draftIsTheTurn` says which
    /// of the two the draft is; the name is the other rule's.
    case rotationFollowedInstead(ruleID: UUID, ruleName: String, draftIsTheTurn: Bool)
    /// A spread with 2-5 fingers and a pinch of the same fingers, in or out, in some of the same apps (ADR-0044, #91).
    /// Where both apply the spread begins and the pinch never fires. `draftIsTheSpread` says which of the two the
    /// draft is; the name is the other rule's.
    case pinchFollowedInstead(ruleID: UUID, ruleName: String, draftIsTheSpread: Bool)
    /// A shape drawn with 3-5 fingers and a swipe, slide, rotation, turn, pinch or spread of the same fingers, in some of
    /// the same apps (ADR-0046). The movement is decided first, so the drawing never gets to be one. `draftIsTheShape`
    /// says which of the two the draft is; the name is the other rule's.
    case shapeTakenFirst(ruleID: UUID, ruleName: String, draftIsTheShape: Bool)
    /// The rule's shape is none that exists (ADR-0046): the rule never runs. The id as the file has it.
    case shapeDoesNotExist(id: String)
    /// The draft's shape looks like another shape that another enabled rule uses with the same way to begin (ADR-0046):
    /// a drawing of either may be too close to tell apart, and then neither runs. The names of the two shapes, the other
    /// rule's name and how alike they are, in percent.
    case shapesLookAlike(shape: String, other: String, ruleName: String, percent: Int)
    /// A double press or keys together whose keys cannot be used (#106): a modifier key as one of two keys, Caps Lock, Fn, two
    /// equal keys, a key Dexterity does not know. The rule is kept but never armed.
    case keyPressUnusable
    /// A leader sequence whose leader is a key that types (a letter, a digit, a symbol, with no modifier but Shift or Option): that key
    /// could not be typed any more where the rule works (#107, ADR-0052).
    case sequenceLeaderTypes
    /// Another enabled rule is a shortcut on the very key combination this sequence begins with: the shortcut wins, so this sequence
    /// never starts where both work (ADR-0052 part 2 point 1).
    case sequenceLeaderIsShortcut(ruleID: UUID, ruleName: String)
    /// The draft is a keyboard shortcut and a leader sequence begins with the very same combination: the shortcut runs and the
    /// sequence never starts where both work.
    case shortcutIsASequenceLeader(ruleID: UUID, ruleName: String)
    /// The draft is a leader sequence with a plain leader, and a double press of that key exists: the leader is taken first and the
    /// double press never runs. And the other way round for `doublePressIsASequenceLeader`.
    case sequenceLeaderIsDoublePress(ruleID: UUID, ruleName: String)
    case doublePressIsASequenceLeader(ruleID: UUID, ruleName: String)
    /// A plain leader that is also one of the two keys of a chord: pressed first it starts the sequence, so the chord runs only when its
    /// other key comes first. `draftIsTheChord` says which one the draft is; the name is the other rule's.
    case sequenceLeaderIsInChord(ruleID: UUID, ruleName: String, draftIsTheChord: Bool)
    /// The draft is a modifier pressed alone and another rule is a double press of the same modifier (#110, ADR-0055 point 3):
    /// both run, this one already at the first press.
    case tapAlsoDoublePressed(ruleID: UUID, ruleName: String)
    /// The other way round: the draft is the double press.
    case doublePressAlsoTapped(ruleID: UUID, ruleName: String)
    /// Why a leader sequence can never run: no keys, more than four, Escape (it leaves the mode), or keys that cannot be used.
    case sequenceUnusable(SequenceUnusable)
    /// Two sequences with the same leader where one is the start of the other, in some of the same apps: the shorter runs at once, so the
    /// longer never can. `draftIsTheLonger` says which one the draft is; the name is the other rule's.
    case sequenceShadowed(ruleID: UUID, ruleName: String, draftIsTheLonger: Bool)
    /// The leader is a plain key that Hyper, Super, a tap-hold key or a layer already uses: the rule never starts.
    case sequenceLeaderIsHolder
    /// One rule's abbreviation is the start of another's (#109, ADR-0054 point 4): the shorter one fires the moment it is
    /// typed, so the longer never runs where both work. `draftIsTheLonger` says which one the draft is.
    case abbreviationShadowed(ruleID: UUID, ruleName: String, draftIsTheLonger: Bool)
    /// Another rule has this abbreviation, with other options (exact capitals, start of a word), or one is the end of the other (#144).
    case abbreviationMeets(ruleID: UUID, ruleName: String, how: AbbreviationMeeting)
    /// A shortcut on a key that a double press or keys pressed together hold back (#144): typed late, the key is Dexterity's own and
    /// no shortcut rule sees it (ADR-0048).
    case keyHeldBack(ruleID: UUID, ruleName: String, how: HeldKeyMeeting)

    /// The System Settings pane the editor should offer to open next to this warning.
    public var settingsPane: SystemSettingsPane? {
        if case .systemGesture(let gesture) = self { return gesture.settingsPane }
        if case .forceClickUnavailable(.turnedOff) = self { return .trackpad }
        if case .clickNotKeptBack(let setting) = self { return setting.settingsPane }
        return nil
    }

    public var message: String {
        switch self {
        case .sameTrigger(_, let name):
            return Loc.format("“%@” has the same trigger in the same apps. Only one of them will run.", name, comment: "Warning in the rule editor. %@ is the name of the other rule. Use the quotation marks of your language.")
        case .plainKey:
            return Loc.string("This key has no ⌘, ⌃ or ⌥: you will not be able to type it where the rule works.", comment: "Warning in the rule editor: a key combo without Command, Control or Option takes that key away from typing.")
        case .plainKeyWhile:
            return Loc.string("This key has no ⌘, ⌃ or ⌥: while the conditions of this rule hold, you will not be able to type it where the rule works.", comment: "Warning in the rule editor: a key combo without Command, Control or Option takes that key away from typing, but only while the rule's “While” conditions hold (a mode of the keyboard).")
        case .variableNeverSet(let variable):
            return Loc.format("No rule sets or switches “%@”, so it stays off and this condition never holds.", variable, comment: "Warning in the rule editor: a condition tests a variable (a named switch) that no rule ever sets, so it stays off. %@ is the variable's name. Use the quotation marks of your language. “off” is the value a variable has before anything sets it: keep it as it is.")
        case .variableNeverTested(let variable):
            return Loc.format("No rule has a condition on “%@”, so setting it changes nothing.", variable, comment: "Warning in the rule editor: this rule sets or switches a variable (a named switch) that no rule tests in its “While” conditions. %@ is the variable's name. Use the quotation marks of your language.")
        case .variableLooksAlike(let name, let other):
            let shown = VisibleText.make(name).text, otherShown = VisibleText.make(other).text
            return Loc.format("“%1$@” looks like “%2$@”, which another rule uses, but they are two different variables. Check the letters.", shown, otherShown, comment: "Warning in the rule editor: two variable names look the same but differ in a letter (for example a Cyrillic letter in a Latin word), so they are two variables. %1$@ is the name in this rule, %2$@ the other one. Use the quotation marks of your language.")
        case .conditionsNeverHold:
            return Loc.string("These conditions can never hold together, so this rule never runs.", comment: "Warning in the rule editor: the “While” conditions of a rule contradict each other, for example a variable is “on” and “off” at once.")
        case .runsCode:
            return Loc.string("This rule runs code with your permissions. Only use code you trust.", comment: "Warning in the rule editor for shell commands, AppleScript and links that can run programs.")
        case .systemGesture(let gesture):
            return Loc.format("macOS uses this gesture for %1$@. Both will happen: %2$@, and this rule runs.", gesture.title, gesture.effect, comment: "Warning in the rule editor. %1$@ is the name of a macOS trackpad gesture as in Trackpad settings (e.g. “Mission Control”), %2$@ a clause saying what macOS does (e.g. “Mission Control opens”).")
        case .forceClickUnavailable(let availability):
            return availability.problem ?? ""
        case .clickNotKeptBack(let setting):
            return Loc.format("While “%@” is on in macOS, Dexterity does not keep the normal click back: the click happens, and this rule runs when you let go.", setting.title, comment: "Warning in the rule editor for a click rule with “Instead of the normal click” on. %@ is the name of a macOS setting as in System Settings (e.g. “Tap to click”). Use the quotation marks of your language.")
        case .followedInstead(_, let name, let draftIsTheSlide):
            return draftIsTheSlide
                ? Loc.format("Where this rule works, the swipe rule “%@” never runs: the slide takes the same fingers.", name, comment: "Warning in the rule editor for a slide with 3-5 fingers (a level follows the fingers). %@ is the name of another rule, for a swipe of the same fingers along the same axis. Use the quotation marks of your language.")
                : Loc.format("Where the slide rule “%@” works, this swipe never runs: the slide takes the same fingers.", name, comment: "Warning in the rule editor for a swipe with 3-5 fingers. %@ is the name of another rule, a slide of the same fingers along the same axis, which follows the fingers instead. Use the quotation marks of your language.")
        case .rotationFollowedInstead(_, let name, let draftIsTheTurn):
            return draftIsTheTurn
                ? Loc.format("Where this rule works, the rotation rule “%@” never runs: the turn takes the same fingers.", name, comment: "Warning in the rule editor for a turn with 2-5 fingers (a level follows the turn, like a knob). %@ is the name of another rule, for a rotation of the same fingers, either way round. Use the quotation marks of your language.")
                : Loc.format("Where the turn rule “%@” works, this rotation never runs: the turn takes the same fingers.", name, comment: "Warning in the rule editor for a rotation with 2-5 fingers. %@ is the name of another rule, a turn of the same fingers, which follows the fingers instead. Use the quotation marks of your language.")
        case .pinchFollowedInstead(_, let name, let draftIsTheSpread):
            return draftIsTheSpread
                ? Loc.format("Where this rule works, the pinch rule “%@” never runs: the spread takes the same fingers.", name, comment: "Warning in the rule editor for a spread with 2-5 fingers (a level follows the fingers moving apart or together). %@ is the name of another rule, for a pinch of the same fingers, in or out. Use the quotation marks of your language.")
                : Loc.format("Where the spread rule “%@” works, this pinch never runs: the spread takes the same fingers.", name, comment: "Warning in the rule editor for a pinch with 2-5 fingers. %@ is the name of another rule, a spread of the same fingers, which follows the fingers instead. Use the quotation marks of your language.")
        case .shapeTakenFirst(_, let name, let draftIsTheShape):
            return draftIsTheShape
                ? Loc.format("Where this rule works, the rule “%@” takes the same fingers first, so this shape is never drawn there.", name, comment: "Warning in the rule editor for a shape drawn with 3-5 fingers. %@ is the name of another rule, for a swipe, slide, rotation, turn, pinch or spread with the same number of fingers, which is decided before a drawing is. Use the quotation marks of your language.")
                : Loc.format("Where the shape rule “%@” works, this rule takes the same fingers first, so that shape is never drawn there.", name, comment: "Warning in the rule editor for a swipe, slide, rotation, turn, pinch or spread with 3-5 fingers. %@ is the name of another rule, a shape drawn with the same number of fingers, which is decided after this one. Use the quotation marks of your language.")
        case .shapesLookAlike(let shape, let other, let ruleName, let percent):
            return Loc.format("The shape “%1$@” looks like “%2$@” (%4$@), which the rule “%3$@” uses with the same fingers or keys. A drawing of either may be too close to tell apart, and then neither runs.", shape, other, ruleName, Loc.percent(percent), comment: "Warning in the rule editor: two shapes drawn on the trackpad look alike. %1$@ is the name of the shape of this rule, %2$@ the name of the other shape, e.g. “Circle”; %3$@ is the name of the other rule that uses it; %4$@ is how alike they are, a percentage, e.g. “86%”. Use the quotation marks of your language.")
        case .keyPressUnusable:
            return Loc.string("These keys cannot be used here (a modifier key, Caps Lock, Fn or an unknown key), so this rule never runs. Choose other keys.", comment: "Warning in the rule editor: the keys of a double press or of two keys pressed together are none that can be recognized, e.g. Caps Lock or Fn, which send no key down and up of their own.")
        case .sequenceLeaderTypes:
            return Loc.string("This leader is a key you type with: where the rule works you could not type it any more. Use a function key such as F13, or a key with ⌘ or ⌃.", comment: "Warning in the rule editor for a leader sequence whose first key is a letter, digit or symbol: the key is taken for the sequence and no longer typed. Use the macOS names or symbols of the keys.")
        case .sequenceLeaderIsShortcut(_, let name):
            return Loc.format("The shortcut rule “%@” uses the same keys as this leader. Where both work, that shortcut runs and this sequence never starts.", name, comment: "Warning in the rule editor for a leader sequence. %@ is the name of another rule, a keyboard shortcut on the same key combination, which wins. Use the quotation marks of your language.")
        case .shortcutIsASequenceLeader(_, let name):
            return Loc.format("The sequence rule “%@” begins with the same keys. Where both work, this shortcut runs and that sequence never starts.", name, comment: "Warning in the rule editor for a keyboard shortcut. %@ is the name of a leader sequence rule whose first key is the same combination; the shortcut wins. Use the quotation marks of your language.")
        case .sequenceLeaderIsDoublePress(_, let name):
            return Loc.format("The double press rule “%@” is on this leader key. The leader is taken first, so that double press never runs where this sequence works.", name, comment: "Warning in the rule editor for a leader sequence with a plain leader key. %@ is the name of a rule that is a double press of the same key, which never runs. Use the quotation marks of your language.")
        case .doublePressIsASequenceLeader(_, let name):
            return Loc.format("The sequence rule “%@” has this key as its leader. The leader is taken first, so this double press never runs where that sequence works.", name, comment: "Warning in the rule editor for a double press of a key. %@ is the name of a leader sequence rule whose plain leader is that key; the leader wins. Use the quotation marks of your language.")
        case .sequenceLeaderIsInChord(_, let name, let draftIsTheChord):
            return draftIsTheChord
                ? Loc.format("The sequence rule “%@” has one of these two keys as its leader. Pressed first, that key starts the sequence, so press the other one first.", name, comment: "Warning in the rule editor for a rule on two keys pressed together. %@ is the name of a leader sequence rule whose plain leader is one of the two keys. Use the quotation marks of your language.")
                : Loc.format("The rule “%@” is this leader key and another key pressed together. Pressed first, the leader starts this sequence, so that rule only runs when its other key comes first.", name, comment: "Warning in the rule editor for a leader sequence with a plain leader key. %@ is the name of a rule on two keys pressed together, one of them this leader. Use the quotation marks of your language.")
        case .tapAlsoDoublePressed(_, let name):
            return Loc.format("The rule “%@” is a double press of the same key. Both run: this one right after the first press, that one after the second.", name, comment: "Warning in the rule editor for a modifier key pressed alone. %@ is the name of a rule that is a double press of the same modifier. Use the quotation marks of your language.")
        case .doublePressAlsoTapped(_, let name):
            return Loc.format("The rule “%@” runs when this key is pressed alone. Both run: that one right after the first press, this one after the second.", name, comment: "Warning in the rule editor for a double press of a modifier key. %@ is the name of a rule that runs when that key is pressed once on its own. Use the quotation marks of your language.")
        case .sequenceUnusable(let reason):
            switch reason {
            case .noKeys:
                return Loc.string("This sequence has no key after the leader, so it never runs. Add a key.", comment: "Warning in the rule editor for a leader sequence with nothing after the leader key.")
            case .tooManyKeys:
                return Loc.string("A sequence can have at most four keys after the leader, so this one never runs. Take some out.", comment: "Warning in the rule editor for a leader sequence that has more than four keys after the leader (a hand-edited file).")
            case .escapeLeader:
                return Loc.string("Escape on its own cannot be the leader: Escape leaves a sequence. Choose another key, or add a modifier.", comment: "Warning in the rule editor for a leader sequence whose leader is the Escape key with no modifier. Use the macOS name of the key.")
            case .escapeKey:
                return Loc.string("Escape cannot be a key of a sequence: it leaves the sequence. Choose another key.", comment: "Warning in the rule editor for a leader sequence with the Escape key after the leader. Use the macOS name of the key.")
            case .otherKeys:
                return RuleWarning.keyPressUnusable.message
            }
        case .sequenceShadowed(_, let name, let draftIsTheLonger):
            return draftIsTheLonger
                ? Loc.format("Where the rule “%@” works, its shorter sequence runs first and at once, so this longer one never runs there.", name, comment: "Warning in the rule editor for a leader sequence. %@ is the name of another rule whose sequence is the first part of this one. Use the quotation marks of your language.")
                : Loc.format("Where this rule works, the longer sequence of “%@” never runs: this one runs at once.", name, comment: "Warning in the rule editor for a leader sequence. %@ is the name of another rule whose sequence begins with this one. Use the quotation marks of your language.")
        case .abbreviationShadowed(_, let name, let draftIsTheLonger):
            return draftIsTheLonger
                ? Loc.format("Where the rule “%@” works, its shorter abbreviation fires first, so this longer one is never typed to the end there.", name, comment: "Warning in the rule editor for a rule that runs when an abbreviation is typed. %@ is the name of another rule whose abbreviation is the first part of this one. Use the quotation marks of your language.")
                : Loc.format("Where this rule works, the longer abbreviation of “%@” never fires: this one fires first.", name, comment: "Warning in the rule editor for a rule that runs when an abbreviation is typed. %@ is the name of another rule whose abbreviation begins with this one. Use the quotation marks of your language.")
        // The sentences the list of the section Keyboard Shortcuts shows for the same clash.
        case .abbreviationMeets(_, let name, let how):
            switch how {
            case .same: return ShortcutConflicts.sentence(.sameAbbreviation, name)
            case .draftIsTheEnd: return ShortcutConflicts.sentence(.abbreviationEndOf, name)
            case .otherIsTheEnd: return ShortcutConflicts.sentence(.abbreviationEndsWith, name)
            }
        case .keyHeldBack(_, let name, let how):
            switch how {
            case .draftWaitsForDouble: return ShortcutConflicts.sentence(.shortcutWaitsForDouble, name)
            case .draftWaitsForChord: return ShortcutConflicts.sentence(.shortcutWaitsForChord, name)
            case .doubleHoldsOther: return ShortcutConflicts.sentence(.doubleHoldsShortcut, name)
            case .chordHoldsOther: return ShortcutConflicts.sentence(.chordHoldsShortcut, name)
            }
        case .sequenceLeaderIsHolder:
            return Loc.string("This leader key is already the key of Hyper, Super, a tap-hold key or a layer, so the rule never starts. Choose another key, or add a modifier.", comment: "Warning in the rule editor for a leader sequence whose first key (with no modifier) is already used by Hyper, Super, a tap-hold key or a layer in Keyboard section.")
        case .shapeDoesNotExist(let id) where OwnShape.isID(id):
            return Loc.string("The shape this rule uses was deleted, so the rule never runs. Choose another shape.", comment: "Warning in the rule editor: the rule's drawn shape was one of the user's own, and it has been deleted.")
        case .shapeDoesNotExist(let id):
            return Loc.format("There is no shape “%@”, so this rule never runs.", id, comment: "Warning in the rule editor: the rule names a shape that does not exist (a hand-edited file). %@ is the name as the file has it. Use the quotation marks of your language.")
        case .holdRunsOnRestingHand(let seconds):
            return Loc.format("This rule runs whenever that many fingers land together and stay still for %.1f s, also when you only rest your hand on the trackpad.", seconds, comment: "Warning in the rule editor for a hold rule (fingers that land on the trackpad together and rest still). %.1f is seconds, e.g. 0.6.")
        }
    }
}

/// How the draft's abbreviation meets another rule's.
public enum AbbreviationMeeting: Hashable, Sendable {
    case same
    /// The draft's is the end of the other: typing the other runs only the other.
    case draftIsTheEnd
    case otherIsTheEnd
}

/// Which of two rules has its shortcut's key held back by the other.
public enum HeldKeyMeeting: Hashable, Sendable {
    case draftWaitsForDouble, draftWaitsForChord, doubleHoldsOther, chordHoldsOther
}

public enum RuleWarnings {
    /// Warnings for `draft` against the saved `rules` (the draft's own saved version is skipped) and the
    /// gestures macOS uses (`SystemGestureMap.uses`). A switched-off rule collides with nothing.
    public static func check(
        _ draft: RuleDraft,
        against rules: [Rule],
        systemGestures: [SystemGestureUse] = [],
        forceClick: ForceClickAvailability? = nil,
        clicksWithoutTheButton: [ButtonlessClickSetting] = [],
        shapes: ShapeLibrary = .readyMade,
        keyHolders: Set<UInt16> = []
    ) -> [RuleWarning] {
        var list: [RuleWarning] = []
        // "Only in" with no app yet works nowhere: nothing to collide with until an app is chosen.
        let worksSomewhere = !(draft.scope == .onlyIn && draft.apps.isEmpty)
        if let trigger = draft.trigger, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            // Two rules with the same trigger meet only while their conditions can hold together (ADR-0053 point 5).
            for rule in conflicting(trigger: trigger, scope: scope, excluding: draft.id, in: rules) {
                list.append(.sameTrigger(ruleID: rule.id, ruleName: rule.name))
            }
            if case .keyboardShortcut(let combo) = trigger, isPlainKey(combo) {
                list.append(draft.conditions.isEmpty ? .plainKey : .plainKeyWhile)
            }
        }
        list += variableWarnings(draft, against: rules)
        if let trigger = draft.trigger, draft.enabled, trigger.isKeyPress, !trigger.hasUsableKeys {
            if let reason = trigger.sequenceUnusable { list.append(.sequenceUnusable(reason)) } else { list.append(.keyPressUnusable) }
        }
        if let trigger = draft.trigger, draft.enabled, worksSomewhere, let (leader, keys) = trigger.sequenceParts {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            if trigger.sequenceLeaderTypes { list.append(.sequenceLeaderTypes) }
            if leader.modifiers.isEmpty, keyHolders.contains(leader.code) { list.append(.sequenceLeaderIsHolder) }
            for rule in sequenceNeighbours(leader: leader, keys: keys, scope: scope, excluding: draft.id, in: rules) {
                switch rule.kind {
                case .shortcut: list.append(.sequenceLeaderIsShortcut(ruleID: rule.rule.id, ruleName: rule.rule.name))
                case .doublePress: list.append(.sequenceLeaderIsDoublePress(ruleID: rule.rule.id, ruleName: rule.rule.name))
                case .chord: list.append(.sequenceLeaderIsInChord(ruleID: rule.rule.id, ruleName: rule.rule.name, draftIsTheChord: false))
                case .shadows(let draftIsTheLonger): list.append(.sequenceShadowed(ruleID: rule.rule.id, ruleName: rule.rule.name, draftIsTheLonger: draftIsTheLonger))
                }
            }
        }
        if let parts = draft.trigger?.typedParts, draft.enabled, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            for other in rules where other.id != draft.id && other.enabled && other.isWellFormed && AppScope(rule: other).overlaps(scope) {
                guard let theirs = other.trigger.typedParts, Abbreviation.isValid(parts.text) else { continue }
                // As the matcher does it: at the start of the longer one or inside it.
                if SnippetAbbreviationClash.firesInside(theirs.pattern, parts.pattern) != nil {
                    list.append(.abbreviationShadowed(ruleID: other.id, ruleName: other.name, draftIsTheLonger: true))
                } else if SnippetAbbreviationClash.firesInside(parts.pattern, theirs.pattern) != nil {
                    list.append(.abbreviationShadowed(ruleID: other.id, ruleName: other.name, draftIsTheLonger: false))
                } else if let how = abbreviationMeeting(parts.pattern, theirs.pattern), other.trigger.matchKey != draft.trigger?.matchKey {
                    // The very same trigger is said above.
                    list.append(.abbreviationMeets(ruleID: other.id, ruleName: other.name, how: how))
                }
            }
        }
        if let trigger = draft.trigger, draft.enabled, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            for other in rules where other.id != draft.id && other.enabled && other.isWellFormed && AppScope(rule: other).overlaps(scope) {
                if let how = heldKey(trigger, other.trigger) {
                    list.append(.keyHeldBack(ruleID: other.id, ruleName: other.name, how: how))
                }
            }
        }
        // The other side: a shortcut or a double press that a sequence's leader takes (or wins over).
        if let trigger = draft.trigger, draft.enabled, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            for other in rules where other.id != draft.id && other.enabled && other.isWellFormed
                && AppScope(rule: other).overlaps(scope) {
                guard let (leader, _) = other.trigger.sequenceParts else { continue }
                switch trigger.canonical {
                case .keyboardShortcut(let combo) where KeyCodes.code(for: combo.key) == leader.code && ModifierKeys(combo.modifiers) == leader.modifiers:
                    list.append(.shortcutIsASequenceLeader(ruleID: other.id, ruleName: other.name))
                case .keyDoublePress(let key) where leader.modifiers.isEmpty && KeyCodes.code(for: key) == leader.code:
                    list.append(.doublePressIsASequenceLeader(ruleID: other.id, ruleName: other.name))
                case .keyChord(let keys) where leader.modifiers.isEmpty && keys.contains(where: { KeyCodes.code(for: $0) == leader.code }):
                    list.append(.sequenceLeaderIsInChord(ruleID: other.id, ruleName: other.name, draftIsTheChord: true))
                default: break
                }
            }
        }
        if let trigger = draft.trigger, draft.enabled, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            for other in rules where other.id != draft.id && other.enabled && other.isWellFormed && AppScope(rule: other).overlaps(scope) {
                if let key = trigger.modifierTapKey, case .modifier(let modifier)? = other.trigger.doublePressKey, modifier == key.modifier {
                    list.append(.tapAlsoDoublePressed(ruleID: other.id, ruleName: other.name))
                } else if case .modifier(let modifier)? = trigger.doublePressKey, let key = other.trigger.modifierTapKey, key.modifier == modifier {
                    list.append(.doublePressAlsoTapped(ruleID: other.id, ruleName: other.name))
                }
            }
        }
        if let trigger = draft.trigger, draft.enabled {
            // Even a rule for no app yet: the system gesture happens everywhere, whatever the rule's apps.
            for gesture in SystemGestureMap.gestures(using: trigger, in: systemGestures) {
                list.append(.systemGesture(gesture))
            }
        }
        if draft.trigger?.isForceClick == true, let forceClick, forceClick != .available {
            list.append(.forceClickUnavailable(forceClick))
        }
        if draft.enabled, draft.suppressesNormalClick {
            list.append(contentsOf: clicksWithoutTheButton.map(RuleWarning.clickNotKeptBack))
        }
        if draft.enabled, draft.trigger?.isHold == true {
            list.append(.holdRunsOnRestingHand(seconds: holdDuration))
        }
        if let trigger = draft.trigger, draft.enabled, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            for rule in takenOver(trigger: trigger, scope: scope, excluding: draft.id, in: rules) {
                list.append(.followedInstead(ruleID: rule.id, ruleName: rule.name, draftIsTheSlide: trigger.isSlide))
            }
            for rule in rotationsTakenOver(trigger: trigger, scope: scope, excluding: draft.id, in: rules) {
                list.append(.rotationFollowedInstead(ruleID: rule.id, ruleName: rule.name, draftIsTheTurn: trigger.isTurn))
            }
            for rule in pinchesTakenOver(trigger: trigger, scope: scope, excluding: draft.id, in: rules) {
                list.append(.pinchFollowedInstead(ruleID: rule.id, ruleName: rule.name, draftIsTheSpread: trigger.isSpread))
            }
            for rule in shapesTakenOver(trigger: trigger, scope: scope, excluding: draft.id, in: rules, shapes: shapes) {
                list.append(.shapeTakenFirst(ruleID: rule.id, ruleName: rule.name, draftIsTheShape: trigger.isShape))
            }
        }
        if let (shape, _) = draft.trigger?.shapeAndWay, draft.enabled, !shapes.exists(shape) {
            list.append(.shapeDoesNotExist(id: shape))
        }
        if let trigger = draft.trigger, draft.enabled, worksSomewhere {
            let scope = AppScope(only: draft.onlyInApps, except: draft.exceptApps, conditions: draft.savedConditions)
            list += shapesLookingAlike(trigger: trigger, scope: scope, excluding: draft.id, in: rules, shapes: shapes)
        }
        if draft.executesCode { list.append(.runsCode) }
        return list
    }

    /// Two abbreviations of which neither fires inside the other: equal, or one the end of the other.
    private static func abbreviationMeeting(_ mine: AbbreviationPattern, _ theirs: AbbreviationPattern) -> AbbreviationMeeting? {
        let other = SnippetAbbreviationClash.Other(name: "", abbreviation: theirs.text, exactCase: theirs.exactCase, wordStart: theirs.wordStart)
        switch SnippetAbbreviationClash.find(mine.text, exactCase: mine.exactCase, wordStart: mine.wordStart, others: [other]).first?.clash {
        case .same, .sameCapitalsDecide: return .same
        case .endOf: return .draftIsTheEnd
        case .endsWith: return .otherIsTheEnd
        case .startOf, .startsWith, .partOf, .contains, nil: return nil
        }
    }

    /// Whether one of the two holds back the key of the other's shortcut, as the list of the section Keyboard Shortcuts has it: a double press
    /// holds only a key with no modifier, keys pressed together also one with Shift (their recognizers).
    private static func heldKey(_ mine: Trigger, _ theirs: Trigger) -> HeldKeyMeeting? {
        func holds(_ holder: Trigger, _ shortcut: Trigger) -> SequenceNeighbour? {
            guard let keys = ShortcutConflicts.combination(shortcut: shortcut.matchKey) else { return nil }
            switch holder.canonical {
            case .keyDoublePress(let key) where keys.modifiers.isEmpty && KeyCodes.code(for: key) == keys.code: return .doublePress
            case .keyChord(let both) where keys.modifiers.isSubset(of: .shift) && both.contains { KeyCodes.code(for: $0) == keys.code }: return .chord
            default: return nil
            }
        }
        if let kind = holds(theirs, mine) { return kind == .chord ? .draftWaitsForChord : .draftWaitsForDouble }
        if let kind = holds(mine, theirs) { return kind == .chord ? .chordHoldsOther : .doubleHoldsOther }
        return nil
    }

    /// The other enabled rules that meet a leader sequence (#107, ADR-0052): a keyboard shortcut on the leader's own key combination,
    /// and sequences with the same leader where one is the start of the other. Only where their apps overlap `scope`.
    static func sequenceNeighbours(leader: SequenceLeader, keys: [UInt16], scope: AppScope, excluding: UUID?, in rules: [Rule])
        -> [(rule: Rule, kind: SequenceNeighbour)] {
        var found: [(rule: Rule, kind: SequenceNeighbour)] = []
        let starts = properStarts(of: keys)
        for rule in rules where rule.id != excluding && rule.enabled && rule.isWellFormed
            && AppScope(rule: rule).overlaps(scope) {
            if let claim = leaderClaims(rule).first(where: { $0.leader == leader }) {
                found.append((rule, claim.kind))
            } else if let (other, otherKeys) = rule.trigger.sequenceParts, other == leader {
                if starts.contains(otherKeys) { found.append((rule, .shadows(draftIsTheLonger: true))) }
                if properStarts(of: otherKeys).contains(keys) { found.append((rule, .shadows(draftIsTheLonger: false))) }
            }
        }
        return found
    }

    /// The leaders a rule that is no sequence meets (#107): the key combination of a shortcut, the plain key of a double press,
    /// each plain key of two keys pressed together. The list of the section Keyboard Shortcuts (#113) asks the same.
    static func leaderClaims(_ rule: Rule) -> [(leader: SequenceLeader, kind: SequenceNeighbour)] {
        switch rule.trigger.canonical {
        case .keyboardShortcut(let combo):
            return KeyCodes.code(for: combo.key).map { [(SequenceLeader(code: $0, modifiers: ModifierKeys(combo.modifiers)), .shortcut)] } ?? []
        case .keyDoublePress(let key):
            return KeyCodes.code(for: key).map { [(SequenceLeader(code: $0, modifiers: []), .doublePress)] } ?? []
        case .keyChord(let keys):
            return keys.compactMap { KeyCodes.code(for: $0) }.map { (SequenceLeader(code: $0, modifiers: []), .chord) }
        default:
            return []
        }
    }

    /// The shorter sequences that are the start of `keys`: they run first, so `keys` never gets typed to its end.
    static func properStarts(of keys: [UInt16]) -> [[UInt16]] {
        keys.indices.dropFirst().map { Array(keys[..<$0]) }
    }

    /// The other enabled rules a slide and a swipe take from each other (ADR-0044): for a slide, the swipes of the same
    /// finger count up and down (vertical) or left and right (horizontal); for a swipe, the slides it is one
    /// direction of. Only where their apps overlap `scope`.
    public static func takenOver(trigger: Trigger, scope: AppScope, excluding: UUID?, in rules: [Rule]) -> [Rule] {
        let others: Set<Trigger>
        switch trigger {
        case .trackpadSlide(let fingers, let axis):
            // Only the finger counts the arbiter arms (3-5): a hand-edited rule with another count never runs.
            guard (3...5).contains(fingers) else { return [] }
            others = Set(axis.directions.map { .trackpadSwipe(fingers: fingers, direction: $0) })
        case .trackpadSwipe(let fingers, let direction):
            guard (3...5).contains(fingers) else { return [] }
            others = Set(SlideAxis.allCases.filter { $0.directions.contains(direction) }
                .map { .trackpadSlide(fingers: fingers, axis: $0) })
        default:
            return []
        }
        return rules.filter { rule in
            rule.id != excluding && rule.enabled && rule.isWellFormed && others.contains(rule.trigger)
                && AppScope(rule: rule).overlaps(scope)
        }
    }

    /// The other enabled rules a turn and a rotation take from each other (ADR-0044, #86): for a turn, the rotations
    /// of the same finger count, both ways round; for a rotation, the turn of its count. Only where their apps
    /// overlap `scope`.
    public static func rotationsTakenOver(trigger: Trigger, scope: AppScope, excluding: UUID?, in rules: [Rule]) -> [Rule] {
        let others: Set<Trigger>
        switch trigger {
        case .trackpadTurn(let fingers):
            // Turns are armed with 2-5 fingers only.
            guard (2...5).contains(fingers) else { return [] }
            others = Set(RotateDirection.allCases.map { .trackpadRotate(fingers: fingers, direction: $0) })
        case .trackpadRotate(let fingers, _):
            guard (2...5).contains(fingers) else { return [] }
            others = [.trackpadTurn(fingers: fingers)]
        default:
            return []
        }
        return rules.filter { rule in
            rule.id != excluding && rule.enabled && rule.isWellFormed && others.contains(rule.trigger)
                && AppScope(rule: rule).overlaps(scope)
        }
    }

    /// The other enabled rules a spread and a pinch take from each other (ADR-0044, #91): for a spread, the pinches of the
    /// same finger count, in and out; for a pinch, the spread of its count. Only where their apps overlap `scope`.
    public static func pinchesTakenOver(trigger: Trigger, scope: AppScope, excluding: UUID?, in rules: [Rule]) -> [Rule] {
        let others: Set<Trigger>
        switch trigger {
        case .trackpadSpread(let fingers):
            // Spreads are armed with 2-5 fingers only.
            guard (2...5).contains(fingers) else { return [] }
            others = Set(PinchDirection.allCases.map { .trackpadPinch(fingers: fingers, direction: $0) })
        case .trackpadPinch(let fingers, _):
            guard (2...5).contains(fingers) else { return [] }
            others = [.trackpadSpread(fingers: fingers)]
        default:
            return []
        }
        return rules.filter { rule in
            rule.id != excluding && rule.enabled && rule.isWellFormed && others.contains(rule.trigger)
                && AppScope(rule: rule).overlaps(scope)
        }
    }

    /// The other enabled rules a drawn shape and the movements of the same fingers take from each other (ADR-0046): for a
    /// shape drawn with 3-5 fingers, the swipes, slides, rotations, turns, pinches and spreads of that count (they are
    /// decided first); for such a movement, the shapes drawn with its count. Only where their apps overlap `scope`.
    public static func shapesTakenOver(trigger: Trigger, scope: AppScope, excluding: UUID?, in rules: [Rule],
                                       shapes: ShapeLibrary = .readyMade) -> [Rule] {
        func movementFingers(_ trigger: Trigger) -> Int? {
            switch trigger {
            case .trackpadSwipe(let n, _), .trackpadSlide(let n, _), .trackpadRotate(let n, _), .trackpadTurn(let n),
                 .trackpadPinch(let n, _), .trackpadSpread(let n): return n
            default: return nil
            }
        }
        let wantsShapes: Bool
        let fingers: Int
        if let (shape, way) = trigger.shapeAndWay {
            // Shapes begin with keys held or with 3-5 fingers; only the fingers collide with movements. A shape that
            // does not exist is never drawn: nothing to take.
            guard way.isValid, way.fingers >= 3, shapes.exists(shape) else { return [] }
            wantsShapes = false
            fingers = way.fingers
        } else if let n = movementFingers(trigger), (3...5).contains(n) {
            wantsShapes = true
            fingers = n
        } else {
            return []
        }
        return rules.filter { rule in
            guard rule.id != excluding, rule.enabled, rule.isWellFormed,
                  AppScope(rule: rule).overlaps(scope) else { return false }
            if wantsShapes {
                guard let (shape, way) = rule.trigger.shapeAndWay else { return false }
                return way.fingers == fingers && shapes.exists(shape)
            }
            return movementFingers(rule.trigger) == fingers
        }
    }

    /// The shapes other enabled rules draw in the same way (the same fingers, the same keys: one recognizer, so they are
    /// compared with each other) that look like the draft's shape, `ShapeSettings.minScore` or more (ADR-0046). One warning
    /// for each other shape, with the first rule that uses it. Only where the apps of the two rules overlap.
    public static func shapesLookingAlike(trigger: Trigger, scope: AppScope, excluding: UUID?, in rules: [Rule],
                                          shapes: ShapeLibrary) -> [RuleWarning] {
        guard let (shape, way) = trigger.shapeAndWay, way.isValid, shapes.exists(shape) else { return [] }
        var seen: Set<String> = [shape]
        var found: [RuleWarning] = []
        for rule in rules {
            guard rule.id != excluding, rule.enabled, rule.isWellFormed,
                  let (other, otherWay) = rule.trigger.shapeAndWay, otherWay == way,
                  !seen.contains(other), shapes.exists(other),
                  AppScope(rule: rule).overlaps(scope),
                  let alike = shapes.similarity(shape, other), alike >= ShapeSettings().minScore else { continue }
            // Marked as seen only now: an earlier rule whose apps do not overlap must not hide a later one that does.
            seen.insert(other)
            found.append(.shapesLookAlike(shape: shapes.displayName(for: shape), other: shapes.displayName(for: other),
                                          ruleName: rule.name, percent: Int((alike * 100).rounded())))
        }
        return found
    }

    /// How long fingers rest before a hold fires (#57): the one value in code (`HoldSettings.duration`).
    public static var holdDuration: Double { HoldSettings().duration }

    /// Enabled rules other than `excluding` with exactly this trigger whose apps overlap `scope` and whose conditions can hold at
    /// the same time as `conditions` (none: always).
    public static func conflicting(trigger: Trigger, scope: AppScope, excluding: UUID?, in rules: [Rule]) -> [Rule] {
        rules.filter { rule in
            guard rule.id != excluding, rule.enabled, rule.trigger.matchKey == trigger.matchKey else { return false }
            return AppScope(rule: rule).overlaps(scope)
        }
    }

    /// What the draft's variables say (#108): conditions that contradict each other, a condition on a variable nothing sets, and a
    /// variable that is set but never tested. The other enabled rules and the draft itself count.
    static func variableWarnings(_ draft: RuleDraft, against rules: [Rule]) -> [RuleWarning] {
        guard draft.enabled else { return [] }
        var list: [RuleWarning] = []
        let others = rules.filter { $0.id != draft.id && $0.enabled }
        let mine = draft.savedConditions
        if !mine.isEmpty, !ConditionCompatibility.possible(mine) { list.append(.conditionsNeverHold) }
        var setByAnyone = Set<String>()
        var testedByAnyone = Set<String>()
        for rule in others {
            for condition in rule.conditions { testedByAnyone.insert(condition.variable) }
            for action in rule.actions { if let name = action.variableName { setByAnyone.insert(name) } }
        }
        for condition in mine { testedByAnyone.insert(condition.variable) }
        for action in draft.actions { if let name = action.action.variableName { setByAnyone.insert(name) } }
        // Two names that look the same and are not.
        var elsewhere = Set<String>()
        for rule in others {
            for condition in rule.conditions { elsewhere.insert(condition.variable) }
            for action in rule.actions { if let name = action.variableName { elsewhere.insert(name) } }
        }
        var mineNames = Set(mine.map(\.variable))
        for action in draft.actions { if let name = action.action.variableName { mineNames.insert(name) } }
        for name in mineNames.sorted() where !name.isEmpty {
            let skeleton = VariableRules.skeleton(name)
            if let other = elsewhere.sorted().first(where: { $0 != name && VariableRules.skeleton($0) == skeleton }) {
                list.append(.variableLooksAlike(name: name, other: other))
            }
        }
        var seen = Set<String>()
        for condition in mine where !condition.variable.isEmpty && !setByAnyone.contains(condition.variable) {
            // A test for `off` holds for a variable nobody sets: nothing to warn about.
            let alwaysOff = condition.isNegated ? condition.value != VariableRules.off : condition.value == VariableRules.off
            if !alwaysOff, seen.insert(condition.variable).inserted { list.append(.variableNeverSet(variable: condition.variable)) }
        }
        seen = []
        for item in draft.actions {
            guard let name = item.action.variableName, !name.isEmpty, !testedByAnyone.contains(name) else { continue }
            if seen.insert(name).inserted { list.append(.variableNeverTested(variable: name)) }
        }
        return list
    }

    /// Function keys and keys with ⌘, ⌃ or ⌥ do not get in the way of typing.
    static func isPlainKey(_ combo: KeyCombo) -> Bool {
        let typingModifiers: Set<KeyModifier> = [.cmd, .ctrl, .opt]
        if !typingModifiers.isDisjoint(with: combo.modifiers) { return false }
        let key = combo.key.lowercased()
        if key.hasPrefix("f"), Int(key.dropFirst()) != nil { return false }
        return true
    }
}

/// The set of apps a rule works in: all apps minus `except`, or `only` minus `except`.
/// The global exclusion list applies to every rule alike, so it plays no part in overlaps.
public struct AppScope: Hashable, Sendable {
    /// nil: every app.
    public var only: Set<String>?
    public var except: Set<String>
    /// The conditions of the rule (#108): two scopes meet only while their conditions can hold at the same time too. So every clash
    /// warning asks the one question "can these two rules apply together?" (apps and conditions) by asking `overlaps`.
    public var conditions: [RuleCondition]

    /// The scope of a saved rule: its apps and its conditions.
    public init(rule: Rule) {
        self.init(only: rule.onlyInApps, except: rule.exceptApps, conditions: rule.conditions)
    }

    public init(only: [String]?, except: [String]?, conditions: [RuleCondition] = []) {
        self.conditions = conditions
        if let only, !only.isEmpty { self.only = Set(only.map { $0.lowercased() }) } else { self.only = nil }
        self.except = Set((except ?? []).map { $0.lowercased() })
    }

    /// Whether some app is in both scopes.
    public func overlaps(_ other: AppScope) -> Bool {
        guard ConditionCompatibility.canHoldTogether(conditions, other.conditions) else { return false }
        return appsOverlap(other)
    }

    private func appsOverlap(_ other: AppScope) -> Bool {
        switch (only, other.only) {
        case (nil, nil):
            // Two "all apps except a few" always share the rest.
            return true
        case (let mine?, nil):
            return !mine.subtracting(except).subtracting(other.except).isEmpty
        case (nil, let theirs?):
            return !theirs.subtracting(other.except).subtracting(except).isEmpty
        case (let mine?, let theirs?):
            return !mine.subtracting(except).intersection(theirs.subtracting(other.except)).isEmpty
        }
    }
}

/// How another rule meets a leader sequence (`RuleWarnings.sequenceNeighbours`).
enum SequenceNeighbour: Equatable {
    case shortcut
    case doublePress
    case chord
    case shadows(draftIsTheLonger: Bool)
}

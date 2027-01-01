import CryptoKit
import Foundation

// Rules from outside ask before they act (ADR-0034, #38): which rules need an approval, and the fingerprint
// of what a rule does, which is what gets approved. Pure; the engine keeps approvals in the keychain.

extension Action {
    /// Runs code (`executesCode`) or presses keys: a few key presses can open Terminal and type a command.
    /// No `default`: a new action does not compile until it says whether it asks.
    public var needsApproval: Bool {
        switch self {
        case .runShell, .runAppleScript, .sendShortcut:
            return true
        case .pressKeys:
            // Several key presses in one go: as much as "Send shortcut", and more (ADR-0053).
            return true
        case .playMacro:
            // Types and clicks (ADR-0061): the same as pressing keys, and more.
            return true
        case .lockForCleaning:
            // It takes the keyboard away (ADR-0060): a rules file from elsewhere must not do that by itself.
            return true
        case .middleClick:
            // It clicks in whatever app is in front; a middle click pastes the selection in some terminals,
            // where a line with a return runs a command (#56, ADR-0040). Like pressing keys.
            return true
        case .openURL:
            return executesCode
        case .system(let command):
            // Emptying the Trash cannot be undone (ADR-0062 point 6): a rules file from elsewhere must not ask for it by itself.
            // Cut and paste in Finder press ⌘X and ⌘V in whatever app is in front: like "Send shortcut".
            return command == .emptyTrash || command == .finderCut || command == .finderPaste
        case .quitFrontApp, .forceQuitFrontApp, .hideFrontApp, .closeFrontWindow, .minimizeFrontWindow,
             .openApp, .snapWindow, .snapToArea, .restoreLayout, .showHUD, .delay, .adjustLevel, .switchWindows,
             .setVariable, .toggleVariable, .showSnippets, .switchLayout, .keepAwake, .showMenuShortcuts:
            // Keep awake runs no code, presses no key and takes no input away (ADR-0034's criterion): it only stops the Mac
            // from going to sleep by itself, as long as Dexterity runs, with a mark in the menu bar and a switch in the menu.
            // Switching to another layout that is already on runs no code and presses no key (ADR-0055 point 4).
            // The panel of snippets inserts nothing by itself: the user picks on screen, and only an approved snippet goes in
            // (ADR-0054 point 9), so it asks no more than "Switch windows" does.
            // A variable changes what other rules do, but it runs no code and presses no key (ADR-0053 point 2).
            // The menu shortcuts are read and drawn: nothing runs and no key is pressed (ADR-0057 point 4).
            // A window switch runs no code and presses no key of the file's: it does what the user picks on screen
            // (ADR-0044).
            return false
        }
    }
}

extension Snippet {
    public var fingerprint: RuleFingerprint { RuleFingerprint(snippet: self) }
}

extension Rule {
    /// The rule may run only once its fingerprint has been approved (ADR-0034). Window, app, HUD, delay and
    /// system actions, and links to web pages or new mails, never ask. A click rule that keeps back the normal
    /// click asks too (#56, ADR-0040): it changes what the user's trackpad does, and a program could use one
    /// to take clicking away. So does every rule that typing an abbreviation runs, whatever its actions (ADR-0054): it
    /// makes Dexterity read what is typed and deletes some of it, which no file from outside may switch on.
    public var needsApproval: Bool {
        actions.contains(where: \.needsApproval) || suppressesNormalClick || trigger.typedParts != nil
    }

    /// What is approved: trigger, app filter, actions and `allowExternalRun`; for a click, also whether it
    /// keeps back the normal click (#56). Not the id, the name or on/off.
    public var fingerprint: RuleFingerprint {
        RuleFingerprint(rule: self)
    }
}

/// SHA-256 over a canonical, versioned encoding of what a rule does (ADR-0034), written as "v1:<64 hex>".
///
/// The encoding is written by hand, not by `JSONEncoder`: key order, number formatting and the lenient
/// decoding of the rule file must never change it, and adding a JSON field must not silently change every
/// approval. Each value is one atom, `<UTF-8 byte count>:<bytes>`, so no text inside a value can look like
/// the boundary between two values. Lists start with their count. Equal rules give equal fingerprints:
/// app lists are sorted and without duplicates (their order means nothing), nil and an empty list are both
/// "no filter", a key combo is lowercased with its modifiers sorted (as `KeyCombo ==` compares them).
///
/// Changing the encoding of anything that already exists would ask the user to approve every such rule
/// again. If that is ever wanted, bump `version`; new trigger or action cases just add new tags.
///
/// Not `Codable` on purpose: nothing serializes it yet, and a synthesized decoder would skip the check in
/// `init?(storedValue:)`. Whoever needs it later decodes a single string through that initializer.
public struct RuleFingerprint: Hashable, Sendable, CustomStringConvertible {
    public static let version = 1
    static let prefix = "v\(version):"

    /// "v1:" followed by 64 lowercase hex digits.
    public let value: String

    public init(rule: Rule) {
        let digest = SHA256.hash(data: Self.canonicalEncoding(of: rule))
        value = Self.prefix + digest.map { String(format: "%02x", $0) }.joined()
    }

    /// What is approved of a snippet (ADR-0054 point 8): its text, abbreviation, apps, way of inserting and options; not its
    /// id, name or on/off. It begins with its own word, so it can never equal a rule's.
    public init(snippet: Snippet) {
        var w = CanonicalWriter()
        w.atom("dexterity-snippet")
        w.atom(String(Self.version))
        w.atom(Abbreviation.canonical(snippet.abbreviation))
        w.atom(snippet.text)
        w.appList(snippet.onlyInApps)
        w.appList(snippet.exceptApps)
        w.atom(snippet.insert.rawValue)
        w.atom(snippet.wordStart ? "true" : "false")
        w.atom(snippet.exactCase ? "true" : "false")
        let digest = SHA256.hash(data: w.data)
        value = Self.prefix + digest.map { String(format: "%02x", $0) }.joined()
    }

    /// A fingerprint read back from storage; nil unless it has the exact form this version writes.
    public init?(storedValue: String) {
        guard storedValue.hasPrefix(Self.prefix) else { return nil }
        let hex = storedValue.dropFirst(Self.prefix.count)
        guard hex.count == 64, hex.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        value = storedValue
    }

    public var description: String { value }

    /// The bytes that are hashed. Internal so that tests can see them.
    static func canonicalEncoding(of rule: Rule) -> Data {
        var w = CanonicalWriter()
        w.atom("dexterity-rule")
        w.atom(String(version))
        w.atom("trigger")
        w.trigger(rule.trigger)
        // Only for clicks (#56, ADR-0040), after the trigger: every rule that existed before clicks keeps its
        // encoding, and so its approval.
        if case .trackpadClick = rule.trigger {
            w.atom("suppressClick")
            w.atom(rule.suppressClick ? "true" : "false")
        }
        w.atom("onlyInApps")
        w.appList(rule.onlyInApps)
        w.atom("exceptApps")
        w.appList(rule.exceptApps)
        w.atom("actions")
        w.atom(String(rule.actions.count))
        for action in rule.actions { w.action(action) }
        w.atom("allowExternalRun")
        w.atom(rule.allowExternalRun ? "true" : "false")
        // Conditions only when there are any, after everything else, so no rule that exists today changes its fingerprint (ADR-0053
        // point 7). In a canonical order (a set: the order of a file means nothing), each as length-counted atoms.
        if !rule.conditions.isEmpty {
            w.atom("conditions")
            var unique = Set<Triple>()
            for condition in rule.conditions {
                unique.insert(Triple(variable: VariableRules.canonical(condition.variable), negated: condition.isNegated, value: VariableRules.canonical(condition.value)))
            }
            let list = unique.sorted(by: Triple.precedes)
            w.number(list.count)
            for item in list {
                w.atom(item.variable)
                w.atom(item.negated ? "isNot" : "is")
                w.atom(item.value)
            }
        }
        return w.data
    }
}

private struct Triple: Hashable {
    var variable: String
    var negated: Bool
    var value: String

    /// The canonical order: by name, then "is" before "is not", then by value.
    static func precedes(_ a: Triple, _ b: Triple) -> Bool {
        if a.variable != b.variable { return a.variable < b.variable }
        if a.negated != b.negated { return !a.negated }
        return a.value < b.value
    }
}

/// Writes the atoms of the canonical encoding. The switches have no `default`: a new trigger or action
/// case does not compile until it says how it is encoded.
private struct CanonicalWriter {
    var data = Data()

    mutating func atom(_ text: String) {
        let bytes = Data(text.utf8)
        data.append(Data("\(bytes.count):".utf8))
        data.append(bytes)
    }

    mutating func number(_ value: Int) { atom(String(value)) }

    /// The exact bits, so no formatting can change it.
    mutating func number(_ value: Double) { atom(String(value.bitPattern, radix: 16)) }

    mutating func appList(_ apps: [String]?) {
        let sorted = Array(Set(apps ?? [])).sorted()
        number(sorted.count)
        for app in sorted { atom(app) }
    }

    mutating func combo(_ combo: KeyCombo) {
        atom(combo.key.lowercased())
        let modifiers = Array(Set(combo.modifiers)).sorted()
        number(modifiers.count)
        for modifier in modifiers { atom(modifier.rawValue) }
    }

    mutating func trigger(_ trigger: Trigger) {
        switch trigger {
        case .trackpadTap(let fingers, let zone):
            atom("trackpadTap"); number(fingers); atom(zone?.rawValue ?? "")
        case .trackpadDoubleTap(let fingers, let zone):
            atom("trackpadDoubleTap"); number(fingers); atom(zone?.rawValue ?? "")
        case .trackpadSwipe(let fingers, let direction):
            atom("trackpadSwipe"); number(fingers); atom(direction.rawValue)
        case .trackpadPinch(let fingers, let direction):
            atom("trackpadPinch"); number(fingers); atom(direction.rawValue)
        case .keyboardShortcut(let combo):
            atom("keyboardShortcut"); self.combo(combo)
        case .trackpadEdgeSlide(let edge):
            atom("trackpadEdgeSlide"); atom(edge.rawValue)
        case .trackpadClick(let fingers, let zone):
            atom("trackpadClick"); number(fingers); atom(zone?.rawValue ?? "")
        case .trackpadForceClick(let fingers, let zone):
            atom("trackpadForceClick"); number(fingers); atom(zone?.rawValue ?? "")
        case .trackpadEdgeSwipe(let edge):
            atom("trackpadEdgeSwipe"); atom(edge.rawValue)
        case .trackpadRotate(let fingers, let direction):
            atom("trackpadRotate"); number(fingers); atom(direction.rawValue)
        case .trackpadHold(let fingers):
            atom("trackpadHold"); number(fingers)
        case .trackpadTipTap(let resting, let side):
            atom("trackpadTipTap"); number(resting); atom(side.rawValue)
        case .trackpadSlide(let fingers, let axis):
            atom("trackpadSlide"); number(fingers); atom(axis.rawValue)
        case .trackpadTurn(let fingers):
            atom("trackpadTurn"); number(fingers)
        case .trackpadSpread(let fingers):
            atom("trackpadSpread"); number(fingers)
        case .keyDoublePress, .keyChord, .keySequence:
            // The canonical spelling, so the order and case of a file change nothing (#106).
            switch trigger.canonical {
            case .keyDoublePress(let key): atom("keyDoublePress"); atom(key)
            case .keyChord(let keys): atom("keyChord"); number(keys.count); for key in keys { atom(key) }
            case .keySequence(let leader, let keys):
                // The leader's modifiers as a sorted set, then the keys in order: what runs is the same however the file spells it.
                atom("keySequence"); atom(leader.key); number(leader.modifiers.count)
                for modifier in leader.modifiers { atom(modifier.rawValue) }
                number(keys.count); for key in keys { atom(key) }
            default: break
            }
        case .modifierTap(let key):
            atom("modifierTap"); atom(key.rawValue)
        case .systemEvent(let kind, let app):
            atom("systemEvent"); atom(kind.rawValue); atom(kind.needsDetail ? (app ?? "") : "")
        case .screenEdge(let place, let action):
            atom("screenEdge"); atom(place.rawValue); atom(action.rawValue)
        case .mouseButton(let button, let press, let modifiers):
            atom("mouseButton"); number(button); atom(press.rawValue)
            let held = (modifiers ?? []).modifiers
            number(held.count)
            for key in held { atom(key.rawValue) }
        case .typedText:
            // The canonical spelling: composed characters, and the options as they act.
            guard let typed = trigger.typedParts else { return }
            atom("typedText"); atom(typed.text); atom(typed.wordStart ? "true" : "false"); atom(typed.exactCase ? "true" : "false")
        case .trackpadShape(let shape, let fingers, let modifiers):
            // The points of a shape are not in it, as a tap zone's size is not (ADR-0046): what the rule does is what is
            // approved. The keys are a set, written sorted, so the order of a file changes nothing.
            atom("trackpadShape"); atom(shape); number(fingers)
            let keys = (modifiers ?? []).modifiers
            number(keys.count)
            for key in keys { atom(key.rawValue) }
        }
    }

    mutating func action(_ action: Action) {
        switch action {
        case .quitFrontApp: atom("quitFrontApp")
        case .forceQuitFrontApp: atom("forceQuitFrontApp")
        case .hideFrontApp: atom("hideFrontApp")
        case .closeFrontWindow: atom("closeFrontWindow")
        case .minimizeFrontWindow: atom("minimizeFrontWindow")
        case .sendShortcut(let combo): atom("sendShortcut"); self.combo(combo)
        case .openApp(let bundleID): atom("openApp"); atom(bundleID)
        case .openURL(let url): atom("openURL"); atom(url)
        case .runShell(let command): atom("runShell"); atom(command)
        case .runAppleScript(let source): atom("runAppleScript"); atom(source)
        case .snapWindow(let position): atom("snapWindow"); atom(position.rawValue)
        case .restoreLayout(let name): atom("restoreLayout"); atom(name)
        case .snapToArea(let area):
            atom("snapToArea")
            for value in [area.columns, area.rows, area.x, area.y, area.width, area.height] { number(Double(value)) }
        case .system(let command): atom("system"); atom(command.rawValue)
        case .showHUD(let text): atom("showHUD"); atom(text)
        case .delay(let seconds): atom("delay"); number(seconds)
        case .adjustLevel(let level): atom("adjustLevel"); atom(level.rawValue)
        case .middleClick: atom("middleClick")
        case .showSnippets: atom("showSnippets")
        case .lockForCleaning: atom("lockForCleaning")
        case .showMenuShortcuts: atom("showMenuShortcuts")
        case .keepAwake(let request): atom("keepAwake"); atom(request.rawValue)
        case .switchLayout(let target):
            atom("switchLayout")
            switch target {
            case .chosen(let id): atom("id"); atom(id)
            case .next: atom("next")
            case .previous: atom("previous")
            }
        case .switchWindows(let style, let pick): atom("switchWindows"); atom(style.rawValue); atom(pick.rawValue)
        case .pressKeys(let combos):
            atom("pressKeys"); number(combos.count)
            for combo in combos { self.combo(combo) }
        case .playMacro(let macro):
            atom("playMacro"); atom(macro.origin.rawValue); number(macro.steps.count)
            for step in macro.steps {
                switch step {
                case .key(let combo, let app): atom("key"); self.combo(combo); atom(app ?? "")
                case .click(let click):
                    // + 0: a place of -0 is the same place as 0.
                    atom("click"); atom(click.button.macroName); number(click.x + 0); number(click.y + 0); number(click.count)
                    atom(click.app ?? "")
                case .pause(let seconds): atom("pause"); number(seconds + 0)
                }
            }
        case .setVariable(let name, let value): atom("setVariable"); atom(VariableRules.canonical(name)); atom(VariableRules.canonical(value))
        case .toggleVariable(let name): atom("toggleVariable"); atom(VariableRules.canonical(name))
        }
    }
}

/// The approvals as read from their store (ADR-0034). A store that cannot be read is not the same as an
/// empty one, so the app can say why rules wait, but both approve nothing.
public enum RuleApprovals: Equatable, Sendable {
    case loaded(Set<RuleFingerprint>)
    /// Why the store could not be read, for the log and the Rules window. Never contains a fingerprint.
    case unreadable(reason: String)

    public var isReadable: Bool {
        if case .loaded = self { return true }
        return false
    }

    /// Whether this rule may run: it needs no approval, or its fingerprint was approved.
    public func allows(_ rule: Rule) -> Bool {
        guard rule.needsApproval else { return true }
        return contains(rule.fingerprint)
    }

    public func contains(_ fingerprint: RuleFingerprint) -> Bool {
        guard case .loaded(let approved) = self else { return false }
        return approved.contains(fingerprint)
    }
}

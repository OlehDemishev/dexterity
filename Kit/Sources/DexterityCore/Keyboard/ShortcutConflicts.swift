import Foundation

/// What the section Keyboard Shortcuts marks (#113). Only rules that can run are compared. The rules are grouped once (by the trigger
/// the index uses, by key and modifiers, sequences by their leader, abbreviations by their text) and each group is walked once
/// for each set of apps and conditions that asks, so thousands of rules stay fast. Every comparison is one the engine or the
/// rule editor makes: `AppScope.overlaps`, `RuleWarnings.leaderClaims` and `properStarts`, `SnippetAbbreviationClash.find`.
struct ShortcutConflicts {
    /// The kinds of sentences, in the order a row shows them: macOS first, so it is never among the ones left out.
    enum Kind: Int, CaseIterable {
        case macOS, macOSWithFn, runsWithFn
        case sameKeys, sameAbbreviation, abbreviationStartsWith, abbreviationStartOf, abbreviationEndOf, abbreviationEndsWith, abbreviationPartOf, abbreviationContains
        case sequenceAfterShorter, sequenceBeforeLonger, leaderIsDoublePress, doublePressIsLeader, leaderIsInChord, chordHasLeader
        /// A plain key held back by a double press or by keys pressed together: the shortcut on it does not run.
        case shortcutWaitsForDouble, doubleHoldsShortcut, shortcutWaitsForChord, chordHoldsShortcut
        case snippetSame, snippetCapitalsDecide, snippetStartsWith, snippetStartOf, snippetEndOf, snippetEndsWith, snippetPartOf, snippetContains
    }

    private struct Abbreviated: Hashable {
        var text: String
        var exactCase: Bool
        var wordStart: Bool
    }

    /// The members of one group, or of several: rules that compare the same way.
    private enum Group: Hashable {
        case trigger(Trigger)
        case combination(SequenceLeader)
        case claims(SequenceLeader, Claim)
        case sequences(SequenceLeader)
        case sequence(SequenceLeader, [UInt16])
        case longer(SequenceLeader, [UInt16])
        case rulesAbbreviated(Abbreviated)
        case snippetsAbbreviated(Abbreviated)
    }

    private enum Claim: Hashable { case shortcut, doublePress, chord }

    /// What one rule is compared by, worked out once.
    private struct Prepared {
        var name: String
        var scope: Int
        var matchKey: Trigger
        var typed: Abbreviated?
        var sequence: (leader: SequenceLeader, keys: [UInt16])?
        var combination: SequenceLeader?
        var claims: [(SequenceLeader, Claim)]
    }

    private struct Member {
        var order: Int
        var name: String
        var scope: Int
    }

    /// The different names of the groups' members that can apply together with one scope.
    private struct Names {
        /// The first of them, in file order: enough to fill a row even without the row's own name.
        var first: [String] = []
        var count: [String: Int] = [:]
    }

    private struct Question: Hashable {
        var groups: [Group]
        var scope: Int
    }

    /// Where one row's sentences of one kind come from.
    private struct Source {
        var names: Names
        /// The row's own name, if the row is in the group itself.
        var excluding: String?
    }

    /// A group's members by the apps they are limited to: two rules limited to apps only meet in one they both name.
    private struct AppIndex {
        var anywhere: [Member] = []
        var byApp: [String: [Member]] = [:]
    }

    private final class Cache {
        var apps: [Group: AppIndex] = [:]
        var names: [Question: Names] = [:]
        var overlaps: [Int: [Int: Bool]] = [:]
    }

    private var groups: [Group: [Member]] = [:]
    private var prepared: [UUID: Prepared] = [:]
    private var scopes: [AppScope] = []
    private var scopeIDs: [AppScope: Int] = [:]
    private var related: [Abbreviated: [Kind: [Abbreviated]]] = [:]
    /// macOS's shortcuts by their keys, under the sentence a rule with those keys gets.
    private var system: [SequenceLeader: [Kind: [String]]] = [:]
    private let cache = Cache()
    private let everywhere: Int = 0

    init(rules: [Rule], system shortcuts: [SystemShortcut], snippets: [Snippet]) {
        _ = intern(AppScope(only: nil, except: nil))
        var abbreviations: [Abbreviated] = []
        var seen = Set<Abbreviated>()
        func note(_ key: Abbreviated) {
            if seen.insert(key).inserted { abbreviations.append(key) }
        }
        for (order, rule) in rules.enumerated() {
            let name = ShortcutSheet.visible(rule.name), scope = intern(AppScope(rule: rule))
            let member = Member(order: order, name: name, scope: scope)
            if let typed = rule.trigger.typedParts {
                let key = Abbreviated(text: typed.text, exactCase: typed.exactCase, wordStart: typed.wordStart)
                note(key)
                groups[.rulesAbbreviated(key), default: []].append(member)
                prepared[rule.id] = Prepared(name: name, scope: scope, matchKey: rule.trigger, typed: key, claims: [])
                continue
            }
            let matchKey = rule.trigger.matchKey, sequence = rule.trigger.sequenceParts
            let combination = sequence?.leader ?? Self.combination(shortcut: matchKey)
            var claims: [(SequenceLeader, Claim)] = []
            if sequence == nil {
                var seen = Set<SequenceLeader>()
                for (leader, kind) in RuleWarnings.leaderClaims(rule) where seen.insert(leader).inserted {
                    switch kind {
                    case .shortcut: if combination != nil { claims.append((leader, .shortcut)) }
                    case .doublePress: claims.append((leader, .doublePress))
                    case .chord: claims.append((leader, .chord))
                    case .shadows: break
                    }
                }
            }
            prepared[rule.id] = Prepared(name: name, scope: scope, matchKey: matchKey, sequence: sequence, combination: combination, claims: claims)
            groups[.trigger(matchKey), default: []].append(member)
            if let combination { groups[.combination(combination), default: []].append(member) }
            if let (leader, keys) = sequence {
                groups[.sequences(leader), default: []].append(member)
                groups[.sequence(leader, keys), default: []].append(member)
                for start in RuleWarnings.properStarts(of: keys) {
                    groups[.longer(leader, start), default: []].append(member)
                }
            }
            for (leader, claim) in claims {
                groups[.claims(leader, claim), default: []].append(member)
            }
        }
        // Only a rule run by an abbreviation is compared with snippets: without one, thousands of them are not even grouped.
        let typed = rules.contains { if case .typedText = $0.trigger { return true } else { return false } }
        for (order, snippet) in (typed ? snippets : []).enumerated() where snippet.enabled && !snippet.abbreviation.isEmpty {
            let key = Abbreviated(text: Abbreviation.canonical(snippet.abbreviation), exactCase: snippet.exactCase,
                                  wordStart: snippet.wordStart)
            note(key)
            let name = snippet.name.isEmpty ? snippet.abbreviation : snippet.name
            groups[.snippetsAbbreviated(key), default: []].append(Member(
                order: order, name: SnippetMenu.preview(name, length: SnippetLimits.maxNameLength),
                scope: intern(AppScope(only: snippet.onlyInApps, except: snippet.exceptApps))))
        }
        relate(abbreviations)
        for shortcut in shortcuts where shortcut.enabled && shortcut.reachesRules {
            let kind: Kind = shortcut.globe ? .macOSWithFn : .macOS
            let title = ShortcutSheet.title(of: shortcut.id)
            let keys = SequenceLeader(code: shortcut.code, modifiers: shortcut.modifiers)
            if system[keys]?[kind]?.contains(title) != true { system[keys, default: [:]][kind, default: []].append(title) }
        }
    }

    /// Which abbreviations get in each other's way. Only those that are equal, or one the start or end of the other without
    /// regard to capitals, are asked; `SnippetAbbreviationClash.find` then says how.
    private mutating func relate(_ keys: [Abbreviated]) {
        var byText: [String: [Abbreviated]] = [:]
        for key in keys { byText[Abbreviation.folded(key.text), default: []].append(key) }
        func ask(_ a: Abbreviated, _ b: Abbreviated) {
            let other = SnippetAbbreviationClash.Other(name: "", abbreviation: b.text, exactCase: b.exactCase, wordStart: b.wordStart)
            guard let clash = SnippetAbbreviationClash.find(a.text, exactCase: a.exactCase, wordStart: a.wordStart, others: [other]).first?.clash else { return }
            let kind: Kind
            switch clash {
            case .same, .sameCapitalsDecide: kind = .sameAbbreviation
            case .startOf: kind = .abbreviationStartOf
            case .startsWith: kind = .abbreviationStartsWith
            case .partOf: kind = .abbreviationPartOf
            case .contains: kind = .abbreviationContains
            case .endOf: kind = .abbreviationEndOf
            case .endsWith: kind = .abbreviationEndsWith
            }
            related[a, default: [:]][kind, default: []].append(b)
        }
        for key in keys {
            let text = Abbreviation.folded(key.text)
            // Each pair once: keys of one text ask from their own side, a shorter one is found only by the longer.
            for other in byText[text] ?? [] { ask(key, other) }
            var parts = Set<String>()
            for start in text.indices {
                var end = start
                while end < text.endIndex {
                    text.formIndex(after: &end)
                    parts.insert(String(text[start..<end]))
                }
            }
            parts.remove(text)
            for part in parts {
                for other in byText[part] ?? [] {
                    ask(key, other)
                    ask(other, key)
                }
            }
        }
    }

    func sentences(for rule: Rule) -> [String] {
        // Only rules that can run were prepared.
        guard let mine = prepared[rule.id] else { return [] }
        let own = mine.name, scope = mine.scope
        var sources: [Kind: Source] = [:]
        func ask(_ kind: Kind, _ asked: [Group], includesSelf: Bool = false) {
            let existing = asked.filter { groups[$0] != nil }
            if !existing.isEmpty { sources[kind] = Source(names: names(existing, for: scope), excluding: includesSelf ? own : nil) }
        }
        var fixed: [Kind: [String]] = [:]
        if let key = mine.typed {
            for (kind, others) in related[key] ?? [:] {
                ask(kind, others.map { .rulesAbbreviated($0) }, includesSelf: kind == .sameAbbreviation)
            }
            let snippetKinds: [Kind: Kind] = [.sameAbbreviation: .snippetSame, .abbreviationStartsWith: .snippetStartsWith,
                                              .abbreviationStartOf: .snippetStartOf, .abbreviationEndOf: .snippetEndOf,
                                              .abbreviationPartOf: .snippetPartOf, .abbreviationContains: .snippetContains,
                                              .abbreviationEndsWith: .snippetEndsWith]
            for (kind, others) in related[key] ?? [:] {
                guard let snippetKind = snippetKinds[kind] else { continue }
                var others = others
                // Of two abbreviations as long, the one that keeps capitals wins (`AbbreviationMatcher`).
                if kind == .sameAbbreviation, !key.exactCase {
                    ask(.snippetCapitalsDecide, others.filter(\.exactCase).map { .snippetsAbbreviated($0) })
                    others.removeAll(where: \.exactCase)
                }
                ask(snippetKind, others.map { .snippetsAbbreviated($0) })
            }
        } else if let (leader, keys) = mine.sequence {
            // The same sequence, and a shortcut on the leader's own keys: both "the same keys".
            let same: [Group] = [.trigger(mine.matchKey), .claims(leader, .shortcut)]
            ask(.sameKeys, same, includesSelf: true)
            ask(.leaderIsDoublePress, [.claims(leader, .doublePress)])
            ask(.leaderIsInChord, [.claims(leader, .chord)])
            ask(.sequenceAfterShorter, RuleWarnings.properStarts(of: keys).map { .sequence(leader, $0) })
            ask(.sequenceBeforeLonger, [.longer(leader, keys)])
        } else {
            var same: [Group] = [.trigger(mine.matchKey)]
            var doubled: [Group] = [], chorded: [Group] = []
            for (leader, claim) in mine.claims {
                switch claim {
                case .shortcut: same.append(.sequences(leader))
                case .doublePress: doubled.append(.sequences(leader))
                case .chord: chorded.append(.sequences(leader))
                }
            }
            ask(.sameKeys, same, includesSelf: true)
            ask(.doublePressIsLeader, doubled)
            ask(.chordHasLeader, chorded)
            askAboutHeldKeys(mine, ask: { ask($0, $1) })
        }
        if let combination = mine.combination { fixed = system[combination] ?? [:] }
        return sentences(sources, fixed)
    }

    /// A double press and keys pressed together hold their key back; typed late, it is Dexterity's own and no shortcut rule
    /// sees it. A double press holds only a key with no modifier, keys together also one with Shift (their recognizers).
    private func askAboutHeldKeys(_ mine: Prepared, ask: (Kind, [Group]) -> Void) {
        if case .keyboardShortcut = mine.matchKey, let combination = mine.combination {
            let plain = SequenceLeader(code: combination.code, modifiers: [])
            if combination.modifiers.isEmpty { ask(.shortcutWaitsForDouble, [.claims(plain, .doublePress)]) }
            if combination.modifiers.isSubset(of: .shift) { ask(.shortcutWaitsForChord, [.claims(plain, .chord)]) }
        }
        var doubled: [Group] = [], chorded: [Group] = []
        for (leader, claim) in mine.claims {
            switch claim {
            case .shortcut: break
            case .doublePress: doubled.append(.claims(leader, .shortcut))
            case .chord:
                chorded.append(.claims(leader, .shortcut))
                chorded.append(.claims(SequenceLeader(code: leader.code, modifiers: .shift), .shortcut))
            }
        }
        ask(.doubleHoldsShortcut, doubled)
        ask(.chordHoldsShortcut, chorded)
    }

    func sentences(for shortcut: SystemShortcut) -> [String] {
        guard shortcut.enabled, shortcut.reachesRules else { return [] }
        let group = Group.combination(SequenceLeader(code: shortcut.code, modifiers: shortcut.modifiers))
        guard groups[group] != nil else { return [] }
        return sentences([shortcut.globe ? .runsWithFn : .sameKeys: Source(names: names([group], for: everywhere))], [:])
    }

    private func sentences(_ sources: [Kind: Source], _ fixed: [Kind: [String]]) -> [String] {
        var shown: [String] = []
        var total = 0
        for kind in Kind.allCases {
            var list = fixed[kind] ?? []
            var count = list.count
            if let source = sources[kind] {
                list = source.names.first
                count = source.names.count.count
                if let own = source.excluding, source.names.count[own] == 1 {
                    list.removeAll { $0 == own }
                    count -= 1
                }
            }
            total += count
            for name in list.prefix(max(0, ShortcutSheet.maxSentences - shown.count)) {
                shown.append(Self.sentence(kind, name))
            }
        }
        if total > shown.count {
            shown.append(Loc.format("and %lld more", total - shown.count, comment: "In the list of the section Keyboard Shortcuts, after five conflicts of one shortcut. %lld is how many more there are. Plural."))
        }
        return shown
    }

    private func names(_ asked: [Group], for scope: Int) -> Names {
        let question = Question(groups: asked, scope: scope)
        if let known = cache.names[question] { return known }
        var members = asked.flatMap { candidates($0, for: scope) }
        if asked.count > 1 { members.sort { $0.order < $1.order } }
        var result = Names()
        for member in members where overlaps(scope, member.scope) {
            if result.count[member.name] == nil, result.first.count <= ShortcutSheet.maxSentences { result.first.append(member.name) }
            result.count[member.name, default: 0] += 1
        }
        cache.names[question] = result
        return result
    }

    /// The members of a group that can share an app with `scope`, in file order. Without this, thousands of rules on one
    /// trigger, each for its own app, would each be compared with all the others.
    private func candidates(_ group: Group, for scope: Int) -> [Member] {
        let all = groups[group] ?? []
        guard let apps = scopes[scope].only else { return all }
        let index: AppIndex
        if let known = cache.apps[group] {
            index = known
        } else {
            var made = AppIndex()
            for member in all {
                if let theirs = scopes[member.scope].only {
                    for app in theirs { made.byApp[app, default: []].append(member) }
                } else {
                    made.anywhere.append(member)
                }
            }
            cache.apps[group] = made
            index = made
        }
        var seen = Set<Int>()
        var found = index.anywhere
        for app in apps {
            found += (index.byApp[app] ?? []).filter { seen.insert($0.order).inserted }
        }
        return found.sorted { $0.order < $1.order }
    }

    private func overlaps(_ a: Int, _ b: Int) -> Bool {
        if let known = cache.overlaps[a]?[b] { return known }
        let result = scopes[a].overlaps(scopes[b])
        cache.overlaps[a, default: [:]][b] = result
        return result
    }

    private mutating func intern(_ scope: AppScope) -> Int {
        if let id = scopeIDs[scope] { return id }
        scopes.append(scope)
        scopeIDs[scope] = scopes.count - 1
        return scopes.count - 1
    }

    /// A shortcut's keys, only as the key tap would ask for it (`Trigger.matchKey`): a hand-written "keycode:49" never
    /// runs, so it shares nothing with ⌘Space.
    static func combination(shortcut matchKey: Trigger) -> SequenceLeader? {
        guard case .keyboardShortcut(let combo) = matchKey, let code = KeyCodes.code(for: combo.key),
              KeyCodes.name(for: code) == combo.key.lowercased() else { return nil }
        return SequenceLeader(code: code, modifiers: ModifierKeys(combo.modifiers))
    }

    static func sentence(_ kind: Kind, _ name: String) -> String {
        switch kind {
        case .sameKeys:
            return Loc.format("The rule “%@” uses the same keys.", name, comment: "Conflict in the list of the section Keyboard Shortcuts. %@ is the name of another of the user's rules with the same keys. Use the quotation marks of your language.")
        case .sameAbbreviation:
            return Loc.format("The rule “%@” has the same abbreviation.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, for a rule that runs when an abbreviation is typed. %@ is the name of another rule with the same abbreviation. Use the quotation marks of your language.")
        case .abbreviationStartsWith:
            return Loc.format("The abbreviation of “%@” is the start of this one and fires first.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .abbreviationPartOf, .snippetPartOf:
            return Loc.format("This abbreviation is part of the abbreviation of “%@”, which can then never be typed to the end.", name, comment: "Warning about abbreviations: this one is found in the middle of the other, so it fires while the other is typed. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .abbreviationContains, .snippetContains:
            return Loc.format("The abbreviation of “%@” is part of this one and fires first.", name, comment: "Warning about abbreviations: the other one is found in the middle of this one, so it fires while this one is typed. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .abbreviationStartOf:
            return Loc.format("This abbreviation is the start of the abbreviation of “%@”, which can then never be typed to the end.", name, comment: "Warning in the snippet editor. %@ is the name of another snippet or rule. Use the quotation marks of your language.")
        case .abbreviationEndOf:
            return Loc.format("This abbreviation is the end of the abbreviation of “%@”: typing that one runs only that rule.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of another such rule whose longer abbreviation ends with this one. Use the quotation marks of your language.")
        case .abbreviationEndsWith:
            return Loc.format("This abbreviation ends with the abbreviation of “%@”: typing this one runs only this rule.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of another such rule whose shorter abbreviation is the end of this one. Use the quotation marks of your language.")
        case .sequenceAfterShorter:
            return Loc.format("The shorter sequence of “%@” runs first, so this one never runs where both work.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule with a leader sequence. %@ is the name of another rule whose sequence is the first part of this one. Use the quotation marks of your language.")
        case .sequenceBeforeLonger:
            return Loc.format("This sequence runs first, so the longer one of “%@” never runs where both work.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule with a leader sequence. %@ is the name of another rule whose sequence begins with this one. Use the quotation marks of your language.")
        case .leaderIsDoublePress:
            return Loc.format("The leader is taken first, so the double press of “%@” never runs where this sequence works.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule with a leader sequence. %@ is the name of a rule that is a double press of the leader key. Use the quotation marks of your language.")
        case .doublePressIsLeader:
            return Loc.format("This key is the leader of “%@”, so this double press never runs where that sequence works.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that is a double press of a key. %@ is the name of a leader sequence rule whose plain leader is that key. Use the quotation marks of your language.")
        case .leaderIsInChord:
            return Loc.format("Pressed first, the leader starts this sequence instead of the keys pressed together of “%@”.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule with a leader sequence. %@ is the name of a rule on two keys pressed together, one of them the leader key. Use the quotation marks of your language.")
        case .chordHasLeader:
            return Loc.format("One of these keys is the leader of “%@”: pressed first, it starts that sequence instead.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule on two keys pressed together. %@ is the name of a leader sequence rule whose plain leader is one of the two keys. Use the quotation marks of your language.")
        case .snippetSame:
            return Loc.format("The snippet “%@” has the same abbreviation. The rule wins.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of a snippet (a saved text) with the same abbreviation. Use the quotation marks of your language.")
        case .snippetCapitalsDecide:
            return Loc.format("The snippet “%@” has the same abbreviation. The snippet runs when the capitals match.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed in any capitals. %@ is the name of a snippet (a saved text) with the same abbreviation that asks for exact capitals. Use the quotation marks of your language.")
        case .shortcutWaitsForDouble:
            return Loc.format("This key is held for the double press of “%@”, so this shortcut does not run where that rule works.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule with a shortcut of one key. %@ is the name of a rule that is a double press of that key. Use the quotation marks of your language.")
        case .doubleHoldsShortcut:
            return Loc.format("A single press is held for this double press, so the shortcut of “%@” does not run where both work.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that is a double press of a key. %@ is the name of a rule with a shortcut of that one key. Use the quotation marks of your language.")
        case .shortcutWaitsForChord:
            return Loc.format("This key is held for the keys pressed together of “%@”, so this shortcut does not run where that rule works.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule with a shortcut of one key, with or without Shift. %@ is the name of a rule on two keys pressed together, one of them that key. Use the quotation marks of your language.")
        case .chordHoldsShortcut:
            return Loc.format("Each of these keys is held for the other, so the shortcut of “%@” does not run where both work.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule on two keys pressed together. %@ is the name of a rule with a shortcut of one of the two keys, with or without Shift. Use the quotation marks of your language.")
        case .snippetStartsWith:
            return Loc.format("The abbreviation of the snippet “%@” is the start of this one and fires first.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of a snippet (a saved text). Use the quotation marks of your language.")
        case .snippetStartOf:
            return Loc.format("This abbreviation is the start of the one of the snippet “%@”, which can then never be typed to the end.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of a snippet (a saved text). Use the quotation marks of your language.")
        case .snippetEndOf:
            return Loc.format("This abbreviation is the end of the one of the snippet “%@”: typing that one inserts the snippet, not this rule.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of a snippet (a saved text) with a longer abbreviation. Use the quotation marks of your language.")
        case .snippetEndsWith:
            return Loc.format("This abbreviation ends with the one of the snippet “%@”: typing this one runs this rule, not the snippet.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a rule that runs when an abbreviation is typed. %@ is the name of a snippet (a saved text) with a shorter abbreviation. Use the quotation marks of your language.")
        case .macOS:
            return Loc.format("macOS uses the same keys: %@.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on one of the user's rules. %@ is the name of the macOS keyboard shortcut with the same keys.")
        case .macOSWithFn:
            return Loc.format("macOS uses these keys together with fn: %@.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on one of the user's rules: the rule also runs while the fn (Globe) key is held, and macOS has a shortcut with fn and the same keys. %@ is the name of that macOS shortcut.")
        case .runsWithFn:
            return Loc.format("The rule “%@” also runs while fn is held.", name, comment: "Conflict in the list of the section Keyboard Shortcuts, on a macOS shortcut that is made with the fn (Globe) key. %@ is the name of the user's rule with the same keys without fn. Use the quotation marks of your language.")
        }
    }
}

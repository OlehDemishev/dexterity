import XCTest
@testable import DexterityCore

/// A model test of the key arbiter (ADR-0048, as `AppSwitcherModelTests` is for #90): random streams of downs, ups, repeats,
/// modifier changes, time steps, timer calls, changes of the armed set and ends, against the test recognizers. The seed is
/// logged and can be set with `MODEL_SEED`; `MODEL_ONE=<round>` runs one round and prints the events up to its first failure. After every stream (the user lets go of everything at the end) it must hold:
/// - every down that reached the world has its up; no key is down in it, none Dexterity holds either;
/// - no key waited longer than the longest own time of the armed recognizers (the 1 s cap included), and what reaches the world
///   was typed in the order it was typed;
/// - no key waited longer than its recognizer allows (the cap included) while the timer was called at the deadline;
/// - every event was decided once: a typed event reached the world at most once, and none is waiting at the end;
/// - after `endAll` nothing is held and nothing that waited is typed later;
/// - leader sequences (#107, ADR-0052 part 2) with every hazard of the others: the mode always ends (no mode without a deadline, none left
///   at the end, none after an end or a new armed set), no key that is no leader and follows nothing is swallowed outside the mode, and
///   every key the mode took has its up swallowed and nothing is left down;
/// - ups that are really lost (never given to the arbiter, no end after them) heal: once every key that is no holder is pressed and let
///   go once more, nothing is down and every key types normally; the keys that hold modifiers heal the same way (ADR-0050 point 7).
final class KeyModelTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func chance(_ percent: Int) -> Bool { int(100) < percent }
    }

    // The right Shift (60) is a modifier: it only changes through `flagsChanged`, in its own branch below. The left ones (59, 58, 56, 55)
    // are the ones Hyper and Super put down, so the user's differs from them.
    /// The modifier keys of the user: the left ones too (#105), which Hyper and Super put down as well.
    private static let userModifiers: [UInt16] = [60, 59, 58, 56, 55]
    private static let allFourFlags: [(code: UInt16, flag: KeyFlags)] = [
        (59, .control), (58, .option), (56, .shift), (55, .command)
    ]
    private static let keys: [UInt16] = [KeyTest.tapKey, KeyTest.doubleKey, 102, 4, 5, 6, 7, 8, 9, 10, KeyTest.hyperKey, KeyTest.superKey,
                                          layerKey, 13, 14, 15, secondLayerKey, 123, 125, 17, 18, 21, 22, 23, 53]
    /// Leader sequences (#107): 17 is a plain leader, 18 a leader with the four Hyper modifiers; 21, 22 and 23 follow them and are
    /// nothing else, so a press of one of them outside the mode must always be typed; 53 is Escape, which leaves the mode.
    static let plainLeader: UInt16 = 17, hyperLeader: UInt16 = 18
    private static let followKeys: Set<UInt16> = [21, 22, 23]
    private static func sequence(_ leader: UInt16, _ modifiers: [KeyModifier], _ keys: [UInt16]) -> Trigger {
        Trigger.keySequence(leader: KeyCombo(key: "keycode:\(leader)", modifiers: modifiers), keys: keys.map { "keycode:\($0)" }).canonical
    }
    private static func sequences(timeout: Double) -> SequenceSet {
        KeyPressSettings(sequenceTimeout: timeout).sequenceSet(triggers: [
            sequence(plainLeader, [], [21]), sequence(plainLeader, [], [22, 23]), sequence(plainLeader, [], [22, 21, 23]),
            sequence(hyperLeader, [.ctrl, .opt, .shift, .cmd], [21, 22]), sequence(hyperLeader, [.ctrl, .opt, .shift, .cmd], [23])])
    }
    /// Layers (#107): 12 holds a layer, 16 holds another. Layer 12 turns 13 into Left (123), 14 into Shift-Down (125) and 15 into Left
    /// too (two keys, one target); layer 16 turns 13 into Right (124) and 15 into Down-arrow-like 126. 123 and 125 are also pressed
    /// themselves. Every press of 13, 14 and 15 reaches the world once, as itself or as what a layer made of it (or, when its target
    /// is down already, as nothing: the target is put down once), and a mapped code is accepted only when an armed layer maps it.
    static let layerKey: UInt16 = 12
    static let secondLayerKey: UInt16 = 16
    private static let layerSources: Set<UInt16> = [13, 14, 15]
    private static let targetCodes: Set<UInt16> = [123, 124, 125, 126]
    private static func layer(tap: LayerTap, decision: TapHoldDecision = .onRelease, holdTime: Double = 0.2) -> LayerRecognizer {
        LayerRecognizer(code: layerKey, remaps: [13: LayerKey(code: 123), 14: LayerKey(code: 125, modifiers: [.shift]), 15: LayerKey(code: 123)],
                        tap: tap, holdTime: holdTime, decision: decision)
    }
    private static func secondLayer(tap: LayerTap = .nothing) -> LayerRecognizer {
        LayerRecognizer(code: secondLayerKey, remaps: [13: LayerKey(code: 124), 15: LayerKey(code: 126)], tap: tap, holdTime: 0.2, decision: .onRelease)
    }
    /// What the armed layers turn keys into: target → the keys that can become it.
    private static func layerTargets(_ recognizers: [any KeyRecognizer]) -> [UInt16: Set<UInt16>] {
        var targets: [UInt16: Set<UInt16>] = [:]
        for case let layer as LayerRecognizer in recognizers {
            for (source, key) in layer.remaps { targets[key.code, default: []].insert(source) }
        }
        return targets
    }
    /// The keys of the real recognizers of #106 (ADR-0051): tap-hold on 4 and 5, keys together on 6 and 7, a double press on 8.
    /// 9 and 10 belong to none of them: whatever the armed set, every press of them is typed, once, in order.
    private static let tapHoldKeys: [UInt16] = [4, 5]
    private static let plainKeys: Set<UInt16> = [9, 10, 13, 14, 15, 123, 125]
    nonisolated(unsafe) static var plainTyped = 0
    nonisolated(unsafe) static var holdsSeen = 0
    nonisolated(unsafe) static var triggersSeen = 0
    nonisolated(unsafe) static var layerMapped = 0
    nonisolated(unsafe) static var lostUps = 0
    nonisolated(unsafe) static var modesStarted = 0
    nonisolated(unsafe) static var sequencesRun = 0

    /// An armed set: recognizers and watchers (a double press of Shift).
    private struct ArmedSet {
        var recognizers: [any KeyRecognizer]
        var watchers: [ModifierDoublePressWatcher] = []
        var sequences = SequenceSet.none
        var taps: [ModifierTapWatcher] = []
        init(_ recognizers: [any KeyRecognizer], watchers: [ModifierDoublePressWatcher] = [], sequences: SequenceSet = .none,
             taps: [ModifierTapWatcher] = []) {
            self.taps = taps
            self.recognizers = recognizers
            self.watchers = watchers
            self.sequences = sequences
        }
    }

    private static func realKeyPresses(decision: TapHoldDecision = .onRelease) -> [any KeyRecognizer] {
        [ChordRecognizer(first: 6, second: 7, window: 0.05, trigger: .chord("j", "k")),
         DoublePressRecognizer(code: 8, window: 0.3, trigger: .doublePress("escape")),
         TapHoldRecognizer(code: 4, modifiers: [.shift, .opt], holdTime: 0.2, decision: decision),
         TapHoldRecognizer(code: 5, modifiers: [.ctrl, .cmd], holdTime: 0.15, decision: decision)]
    }
    /// Modifiers pressed alone (#110): of the user's modifier keys in this model.
    private static let tapLimit = 0.3
    private static let modifierTaps: [ModifierTapWatcher] = [ModifierTapKey.leftShift, .rightShift, .leftControl, .leftOption, .leftCommand].map {
        ModifierTapWatcher(key: $0, limit: tapLimit, trigger: .modifierTap(key: $0))
    }
    nonisolated(unsafe) static var tapsFired = 0
    private static let shiftWatcher = ModifierDoublePressWatcher(modifier: .shift, window: 0.3, trigger: .doublePress("shift"))

    func testRandomStreamsKeepEveryInvariant() {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        let rounds = environment["MODEL_ROUNDS"].flatMap { Int($0) } ?? 600
        print("KeyModelTests seed \(seed) rounds \(rounds)")
        var failures: [String] = []
        for round in (environment["MODEL_ONE"].flatMap { Int($0) }.map { $0..<($0 + 1) } ?? 0..<rounds) {
            failures += run(seed: seed &+ UInt64(round)).map { "seed \(seed) round \(round): \($0)" }
            if failures.count >= 5 { break }
        }
        print("plain keys typed: \(Self.plainTyped), events with a hold on: \(Self.holdsSeen), rules asked to run: \(Self.triggersSeen), keys a layer mapped: \(Self.layerMapped), ups lost: \(Self.lostUps), leader modes: \(Self.modesStarted), sequences run: \(Self.sequencesRun), modifiers pressed alone: \(Self.tapsFired)")
        if !failures.isEmpty { print(failures.joined(separator: "\n")) }
        if failures.isEmpty, rounds >= 600 { XCTAssertGreaterThan(Self.tapsFired, 0, "no modifier was ever pressed alone: the check would pass empty") }
        XCTAssertEqual(failures, [], "re-run with MODEL_SEED=\(seed)")
    }

    private func armedSets() -> [ArmedSet] {
        [ArmedSet([KeyTest.TapOrHold(), KeyTest.DoublePress()]), ArmedSet([KeyTest.TapOrHold()]),
         ArmedSet([KeyTest.DoublePress(), KeyTest.Patient()]),
         // Two recognizers on one key, with their own times (the short one must not cut the long one short).
         ArmedSet([KeyTest.ShortChord(), KeyTest.TapOrHold(), KeyTest.DoublePress()]), ArmedSet([KeyTest.TapOrHold(), KeyTest.ShortChord()]), ArmedSet([]),
         // Hyper and Super (#105): modifiers held for the user, a wait that ends by itself.
         ArmedSet([KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: []))), KeyTest.superKey(tap: .nothing)]),
         ArmedSet([KeyTest.hyper(tap: .itself), KeyTest.TapOrHold(), KeyTest.superKey(tap: .key(KeyCombo(key: "space", modifiers: [.opt])), holdTime: 0.1)]),
         // Tap-hold, keys together and a double press (#106), the way the module orders them (ADR-0051), with and without Hyper.
         ArmedSet(Self.realKeyPresses()), ArmedSet(Self.realKeyPresses(decision: .onPress), watchers: [Self.shiftWatcher]),
         ArmedSet([], watchers: [Self.shiftWatcher]),
         ArmedSet([KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: [])))] + Self.realKeyPresses(), watchers: [Self.shiftWatcher]),
         ArmedSet([KeyTest.superKey(tap: .nothing, holdTime: 0.1)] + Self.realKeyPresses(decision: .onPress)),
         // Layers (#107), alone and with everything else, the way the module orders them (the layer key last).
         ArmedSet([Self.layer(tap: .escape)]), ArmedSet([Self.layer(tap: .itself, decision: .onPress, holdTime: 0.1)]),
         ArmedSet([Self.layer(tap: .nothing)], watchers: [Self.shiftWatcher]),
         ArmedSet([KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: [])))] + Self.realKeyPresses() + [Self.layer(tap: .itself)],
                  watchers: [Self.shiftWatcher]),
         ArmedSet([KeyTest.superKey(tap: .nothing, holdTime: 0.1)] + Self.realKeyPresses(decision: .onPress) + [Self.layer(tap: .escape, holdTime: 0.3)]),
         // Two layers at once (the older one wins a key both map).
         ArmedSet([Self.layer(tap: .nothing), Self.secondLayer()]), ArmedSet([Self.layer(tap: .escape, decision: .onPress, holdTime: 0.1), Self.secondLayer(tap: .escape)]),
         ArmedSet([KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: [])))] + Self.realKeyPresses() + [Self.layer(tap: .itself), Self.secondLayer()],
                  watchers: [Self.shiftWatcher]),
         // Leader sequences (#107, ADR-0052 part 2): alone, with each timeout, and with everything else the module can arm.
         ArmedSet([], sequences: Self.sequences(timeout: 0.5)), ArmedSet([], sequences: Self.sequences(timeout: 1.0)),
         ArmedSet([KeyTest.TapOrHold(), KeyTest.DoublePress()], sequences: Self.sequences(timeout: 0.8)),
         ArmedSet([KeyTest.hyper(tap: .nothing, holdTime: 0.3)], sequences: Self.sequences(timeout: 0.8)),
         ArmedSet([KeyTest.hyper(tap: .key(KeyCombo(key: "escape", modifiers: [])))] + Self.realKeyPresses() + [Self.layer(tap: .itself), Self.secondLayer()],
                  watchers: [Self.shiftWatcher], sequences: Self.sequences(timeout: 0.6)),
         ArmedSet([KeyTest.superKey(tap: .nothing, holdTime: 0.1)] + Self.realKeyPresses(decision: .onPress) + [Self.layer(tap: .escape, holdTime: 0.3)],
                  sequences: Self.sequences(timeout: 0.5)),
         // Modifiers pressed alone (#110, ADR-0055): alone, and with everything else.
         ArmedSet([], taps: Self.modifierTaps), ArmedSet([], watchers: [Self.shiftWatcher], taps: Self.modifierTaps),
         ArmedSet([KeyTest.hyper(tap: .nothing)] + Self.realKeyPresses() + [Self.layer(tap: .itself)],
                  watchers: [Self.shiftWatcher], sequences: Self.sequences(timeout: 0.6), taps: Self.modifierTaps)]
    }

    private func run(seed: UInt64) -> [String] {
        var random = Generator(state: seed)
        var failures: [String] = []
        // The user's own left Command and the test recognizer's Command (a made-up hold) would be one key in the model: a run has one.
        let allowCommand = random.chance(50)
        let sets = armedSets().filter { !allowCommand || !$0.recognizers.contains { $0 is KeyTest.TapOrHold } }
        let userModifiers = Self.userModifiers.filter { allowCommand || $0 != 55 }
        let firstSet = sets[random.int(sets.count)]
        let firstSetHasTapOrHold = firstSet.recognizers.contains { $0 is KeyTest.TapOrHold }
        var arbiter = KeyArbiter(recognizers: firstSet.recognizers, watchers: firstSet.watchers, sequences: firstSet.sequences,
                                 modifierTaps: firstSet.taps)
        /// The mouse check, at random; asked only when everything else matched.
        var mouseQuiet = true
        arbiter.modifierTapMayFire = { _ in mouseQuiet }
        /// The model's own view: the modifier whose down was the last event given, with nothing else held then, and when.
        var alone: (code: UInt16, at: TimeInterval)?
        var lastTriggers: [Trigger] = []
        /// Whether a rule can run the triggers of recognizers and watchers now: it flips between events and timer ticks (another app
        /// comes to the front, a rule is switched off), as the engine's snapshot does. A trigger may come out only while it is true.
        var canFireNow = true
        arbiter.canFire = { trigger in if case .keyboardShortcut = trigger { return false }; return canFireNow }
        var world = KeyWorld()
        /// Where the generator is; `now` is when the world sees what is decided (the timer at a deadline, or an event).
        var cursor: TimeInterval = 0
        var now: TimeInterval = 0
        /// Keys the user holds: code → whether the arbiter has been told of its down.
        var physical: Set<UInt16> = []
        /// How many keyboards hold a key down (a second keyboard can press the same key: Caps Lock is F19 on every one).
        var pressCount: [UInt16: Int] = [:]
        /// The modifiers held for the user before and after the arbiter call whose posts are being looked at.
        var heldWindow: KeyFlags = []
        var hasTapOrHold = firstSetHasTapOrHold
        var arrival: Set<String> = []  // the events given (time, key, kind), to see a typed event only once
        var typedEvents: Set<String> = []
        /// What the keyboard really showed when each event arrived, whether a holder's key was down then, and whether a modifier
        /// change of the user was a down.
        var arrivalFlags: [String: KeyFlags] = [:]
        var holderDownAtArrival: Set<String> = []
        var modifierWasDown: [String: Bool] = [:]
        /// Command is also the test recognizer's, which holds it for nobody: it is not checked once that one has been armed.
        var commandTainted = !allowCommand
        var worstWait: TimeInterval = 0
        var armedLimit = Self.longestTime(firstSet.recognizers)
        /// Presses of the plain keys (9, 10) that arrived and are not typed yet: all of them must be, unless an end came first.
        var plainPending: Set<String> = []
        // Key codes whose press the leader mode took (a leader or a key after it) and whose up has not come: that up is swallowed, even
        // after the mode ended, until an end forgets the fates or the key is pressed again.
        var takenCodes: Set<UInt16> = []
        var takenNow: Set<UInt16> = []
        // Keys down in the app that the arbiter forgot with an end or never saw (a blind gap): it cannot let those go, nobody can.
        var unknownDown: Set<UInt16> = []
        // Keys the arbiter saw go down (and not up since): a repeat of one that was never typed (taken by a mode, a chord, a layer, a
        // replacement or an end) must never type it, not even after an end forgot every fate (ADR-0052).
        var seenDown: Set<UInt16> = []
        var plainOrder: [String] = []
        /// Layers: what the armed layers can turn keys into; which presses reached the world as themselves or as a mapped key; the
        /// mapped keys that hold each target now; and every press with when it came down and up (to see why a press left no trace).
        arbiter.sequenceTookHook = { event in
            plainPending.remove(Self.identity(event))
            takenCodes.insert(event.code)
            takenNow.insert(event.code)
        }
        var armedTargets = Self.layerTargets(firstSet.recognizers)
        var typedAsItself: Set<String> = []
        var claimedMapped: Set<String> = []
        var ending = false
        var lostCodes: Set<UInt16> = []
        /// Holders (Hyper, Super, tap-hold) whose up never came: the arbiter cannot know, so it goes on holding their modifiers until
        /// the key is pressed again or an end. Those, and only those, count as held by a key the user no longer has down.
        var lostHolders: Set<UInt16> = []
        var heldForLostAtArrival: [String: KeyFlags] = [:]
        /// The modifiers Dexterity itself posted that are down now: the system shows them in the flags of every later event.
        var postedDown: Set<UInt16> = []
        /// How many of the armed recognizers put modifiers down for the user (Hyper, Super).
        var limitOf: [String: TimeInterval] = [:]
        var lastTypedTime: TimeInterval = -1
        let cap = KeyArbiter.maxWaitCap

        var trace: [String] = []
        var printedTrace = false
        func receive(_ posted: [KeyEvent], isTimer: Bool) {
            defer { if ProcessInfo.processInfo.environment["MODEL_ONE"] != nil, !failures.isEmpty, !printedTrace { printedTrace = true; print((trace + ["FAIL \(failures[0])"]).suffix(60).joined(separator: "\n")) } }
            trace.append("  post \(posted.map { "\($0.code)\($0.isDown == true ? "d" : "u")@\($0.time)" }) now=\(now)")
            for event in posted where event.isRepeat == false {
                if event.kind == .down, Self.layerSources.contains(event.code), arrival.contains(Self.identity(event)) {
                    typedAsItself.insert(Self.identity(event))
                    if claimedMapped.contains(Self.identity(event)) { failures.append("a pressed key reached the world as itself and as a mapped key") }
                }
                if event.kind == .down, Self.plainKeys.contains(event.code), arrival.contains(Self.identity(event)) {
                    // A plain key reaches the world once, after the plain keys typed before it.
                    if plainPending.remove(Self.identity(event)) != nil { plainOrder.append(Self.identity(event)); Self.plainTyped += 1 }
                }
                // A key a layer turned into another reaches the world as that key, at the time of its own press, once: it is that press
                // in every check of order, and it is accepted only if an armed layer maps a pressed key to it.
                if event.kind == .down, !arrival.contains(Self.identity(event)), let sources = armedTargets[event.code] {
                    let claimed = sources.filter { arrival.contains("\(event.time)/\($0)/down") }
                    if let source = claimed.first {
                        let id = "\(event.time)/\(source)/down"
                        if !claimedMapped.insert(id).inserted { failures.append("a pressed key was turned into \(event.code) twice") }
                        if typedAsItself.contains(id) { failures.append("a pressed key reached the world as itself and as \(event.code)") }
                        if plainPending.remove(id) != nil { plainOrder.append(id); Self.layerMapped += 1 }
                        if event.time < lastTypedTime { failures.append("a mapped key reached the world out of order") }
                        lastTypedTime = max(lastTypedTime, event.time)
                    } else if !ending {
                        failures.append("a mapped key \(event.code) reached the world and no key was pressed for it")
                    }
                }
                // Every mapped key lets go of its target with its own up (or, when the same key is pressed again before its up came,
                // with the new press, which closes the old one first). A target may come up early while another key still maps to it.
                if event.kind == .up, !arrival.contains(Self.identity(event)), let sources = armedTargets[event.code], !ending {
                    let released = sources.filter { arrival.contains("\(event.time)/\($0)/up") }
                    let closed = sources.filter { arrival.contains("\(event.time)/\($0)/down") }
                    if !released.isEmpty {
                        if event.time < lastTypedTime { failures.append("a mapped key's up reached the world out of order") }
                        lastTypedTime = max(lastTypedTime, event.time)
                    } else if closed.isEmpty && !(takenNow.contains(event.code) && arrival.contains("\(event.time)/\(event.code)/down")) {
                        // (Not the target's own key taken by a leader sequence just now: an older typed press of it, whose up was
                        // lost, is let go first.)
                        failures.append("an up of \(event.code) reached the world and no key came up or was pressed again for it")
                    }
                }
                // A typed event (one that was given to the arbiter) reaches the world once.
                let id = Self.identity(event)
                if arrival.contains(id), event.isDown != nil {
                    // A modifier change of the user and a synthetic one that looks the same (an up with no flags left) are told apart by their
                    // effect, which the checks below see; only keys are counted.
                    // (An end lets a held target go with the time of the last event, which can be the time of the user's own up of that key: the
                    // same event twice is not the question there.)
                    let endsHeldTarget = ending && event.kind == .up && Self.targetCodes.contains(event.code)
                    if event.kind != .flagsChanged, !typedEvents.insert(id).inserted, !endsHeldTarget { failures.append("an event of the user reached the world twice") }
                    if event.kind == .down {
                        worstWait = max(worstWait, now - event.time)
                        let allowed = limitOf[id] ?? KeyArbiter.maxWaitCap
                        if now - event.time > allowed + 1e-6 { failures.append("a key waited \(now - event.time) s, its recognizers allow \(allowed) s") }
                    }
                    // What reaches the world was typed in the order it was typed.
                    if event.time < lastTypedTime { failures.append("typed events reached the world out of order") }
                    lastTypedTime = max(lastTypedTime, event.time)
                }
            }
            // A key of the user's that reaches the world carries exactly the modifiers that are down in it at that moment: the ones that
            // are down in the world (the user's and every holder's) are in its flags, and a modifier that is none of those is there only
            // if the keyboard showed it when the key arrived or a holder's key was down then, never one that was let go before.
            // A modifier change of the user's never changes what it is (down stays down).
            for (place, event) in posted.enumerated() {
                defer { world.receive([event]) }
                let id = Self.identity(event)
                // (An end lets go of a modifier it posted at the very time of the user's own change of it: the same identity, still its own.)
                if event.kind == .flagsChanged, !arrival.contains(id) || ending, let down = event.isDown, !down || !arrival.contains(id) {
                    if down { postedDown.insert(event.code) } else { postedDown.remove(event.code) }
                }
                guard arrival.contains(id) else {
                    // What a holder's tap types goes out with exactly what is down in the world at that moment (Space always; Escape
                    // where the test recognizer that also types it is not armed): never one let go before, none missing.
                    if event.kind != .flagsChanged, !event.isRepeat, event.code == 49 || (event.code == 53 && !hasTapOrHold) {
                        for item in Self.allFourFlags where !(item.code == 55 && commandTainted) {
                            let twin: [UInt16: UInt16] = [59: 62, 58: 61, 56: 60, 55: 54]
                            // An end lets go of what Dexterity put down even if the user holds the same key: his own flags still show it.
                            let isDown = world.down.contains(item.code) || (twin[item.code].map { world.down.contains($0) } ?? false)
                                || physical.contains(item.code) || (twin[item.code].map { physical.contains($0) } ?? false)
                            // The user has let go already and that release goes out right behind this tap (it waited behind the key): the
                            // tap says what the keyboard shows now, the world has not heard of it yet.
                            let releaseFollows = !event.flags.contains(item.flag) && !physical.contains(item.code)
                                && !(twin[item.code].map { physical.contains($0) } ?? false)
                                && posted.dropFirst(place + 1).contains {
                                    $0.kind == .flagsChanged && $0.isDown == false && ($0.code == item.code || $0.code == twin[item.code])
                                        && arrival.contains(Self.identity($0))
                                }
                            if isDown != event.flags.contains(item.flag), !releaseFollows,
                               !(event.flags.contains(item.flag) && heldWindow.contains(item.flag)) {
                                failures.append("a tap output \(event.code) had flags that do not match what was down (\(item.code))")
                            }
                        }
                    }
                    continue
                }
                if event.kind == .flagsChanged {
                    if let was = modifierWasDown[id], event.isDown != was { failures.append("modifier \(event.code) changed from down=\(was) to \(event.isDown as Any)") }
                    continue
                }
                // A repeat goes on at once, ahead of keys that wait (as before): the world may not have seen their modifier changes yet.
                for item in Self.allFourFlags where !(item.code == 55 && commandTainted) && !event.isRepeat {
                    if world.down.contains(item.code) && !event.flags.contains(item.flag) {
                        failures.append("key \(event.code) went on without the modifier \(item.code) that was down")
                    }
                    let shown = arrivalFlags[id] ?? []
                    if event.flags.contains(item.flag) && !shown.contains(item.flag) && !world.down.contains(item.code)
                        && !holderDownAtArrival.contains(id) && !(heldForLostAtArrival[id]?.contains(item.flag) ?? false) {
                        failures.append("key \(event.code) carried the modifier \(item.code) that nobody held")
                    }
                }
            }
        }
        /// The engine's timer: asked at every deadline that passed before `time`.
        func fireDueTimers(upTo time: TimeInterval) {
            while let deadline = arbiter.deadline, deadline <= time {
                now = max(now, deadline)
                canFireNow = !random.chance(arbiter.isInSequence ? 8 : 25)
                receive(call { arbiter.timeUp(now: now) }, isTimer: true)
            }
        }
        func physicalFlags() -> KeyFlags {
            var flags: KeyFlags = []
            for code in Self.userModifiers where physical.contains(code) { flags.formUnion(KeyFlags.flags(forModifierCode: code) ?? []) }
            return flags
        }
        /// What the system's modifier state shows: the user's and everything Dexterity posted (as the live one does).
        func systemFlags() -> KeyFlags {
            var flags = physicalFlags()
            for item in Self.allFourFlags where world.down.contains(item.code) { flags.formUnion(KeyFlags.flags(forModifierCode: item.code) ?? []) }
            return flags
        }
        /// What the keyboard shows in the flags of an event, the way macOS does: the user's modifiers and the ones Dexterity posted
        /// that are down in the world (a posted modifier is in every later event's flags). `changing`: a modifier key whose own
        /// state is the user's, as the event says (the world cannot tell the user's Shift from a posted one).
        func eventFlags(changing code: UInt16? = nil) -> KeyFlags {
            var flags = physicalFlags()
            for item in Self.allFourFlags where postedDown.contains(item.code) && world.down.contains(item.code) && item.code != code {
                flags.formUnion(KeyFlags.flags(forModifierCode: item.code) ?? [])
            }
            return flags
        }
        func call<T>(_ body: () -> T) -> T {
            let before = arbiter.heldModifierFlags
            let result = body()
            heldWindow = before.union(arbiter.heldModifierFlags)
            // A rule runs only when it can run in the very call that asked for it (the engine's snapshot is taken once per call).
            let triggers = arbiter.takeTriggers()
            lastTriggers = triggers
            if !triggers.isEmpty { Self.triggersSeen += 1 }
            if !triggers.isEmpty, !canFireNow { failures.append("a rule was asked to run while it could not: \(triggers.map(\.canonical))") }
            Self.sequencesRun += triggers.filter(\.isKeySequence).count
            // A leader mode that has no deadline is a dead keyboard: it must always be one timer call away from its end, and the hint
            // (what can follow) exists exactly while it is on.
            if arbiter.isInSequence, arbiter.deadline == nil { failures.append("a leader sequence is on and nothing will end it") }
            if arbiter.isInSequence != (arbiter.sequenceStep != nil) { failures.append("the leader hint and the leader mode disagree") }
            if arbiter.isInSequence, arbiter.isIdle { failures.append("a leader sequence is on and the arbiter says it is idle: the engine would stop watching") }
            return result
        }
        func give(_ event: KeyEvent) {
            trace.append("give \(event.code) \(event.kind) \(event.isDown as Any) rep=\(event.isRepeat) t=\(event.time) flags=\(event.flags.rawValue)")
            arrival.insert(Self.identity(event))
            arrivalFlags[Self.identity(event)] = event.flags
            if physical.contains(KeyTest.hyperKey) || physical.contains(KeyTest.superKey) || Self.tapHoldKeys.contains(where: { physical.contains($0) }) {
                holderDownAtArrival.insert(Self.identity(event))
            }
            if !lostHolders.isEmpty { heldForLostAtArrival[Self.identity(event)] = arbiter.heldModifierFlags }
            if event.kind == .down, !event.isRepeat { lostHolders.remove(event.code) }
            if event.kind == .down, !event.isRepeat, Self.plainKeys.contains(event.code) { plainPending.insert(Self.identity(event)) }
            if event.kind == .flagsChanged { modifierWasDown[Self.identity(event)] = event.isDown }
            limitOf[Self.identity(event)] = armedLimit
            fireDueTimers(upTo: event.time)
            now = event.time
            canFireNow = !random.chance(arbiter.isInSequence ? 8 : 25)
            let canWait = !random.chance(5)
            trace.append("  canWait \(canWait) armed \(arbiter.recognizerIDs) waiting \(arbiter.waitingCount) held \(arbiter.heldCodes) wanted \(arbiter.heldModifierFlags.rawValue)")
            let preMode = arbiter.isInSequence
            let preWaiting = arbiter.waitingCount
            let preDeadline = arbiter.deadline
            let preMisses = arbiter.sequenceMisses
            // The mode is still on when this event comes only if keys may wait, every rule can run and its time is not up.
            let modeHolds = preMode && canWait && canFireNow && (preDeadline ?? .infinity) > event.time + 0.002
            // The key's up must find it swallowed if the mode took its down, whatever happened to the mode meanwhile.
            let upOfTaken = event.kind == .up && takenCodes.contains(event.code)
            if event.kind == .down, !event.isRepeat { takenCodes.remove(event.code) }
            let repeatOfTaken = event.kind == .down && event.isRepeat && takenCodes.contains(event.code)
            takenNow = []
            // A repeat of a key whose press the arbiter never saw (it came while the tap was blind): the app already has that key down,
            // from a press nobody here can let go of.
            if event.kind == .down, event.isRepeat, !seenDown.contains(event.code) { unknownDown.insert(event.code) }
            let wasUnknown = unknownDown.contains(event.code)
            let wasTypedBefore = world.down.contains(event.code)
            if event.kind == .up { unknownDown.remove(event.code) }
            var repeatTypesUntyped = false
            mouseQuiet = !random.chance(20)
            let heldBefore = !arbiter.heldCodes.isEmpty || arbiter.isInSequence
            lastTriggers = []
            let decision = call { arbiter.handle(event, canWait: canWait) }
            for case .modifierTap(let key) in lastTriggers {
                Self.tapsFired += 1
                if !(canWait && canFireNow && mouseQuiet) { failures.append("\(key) fired while it could not") }
                if heldBefore { failures.append("\(key) fired while Dexterity held a key") }
                if !(event.kind == .flagsChanged && event.code == key.keyCode && event.isDown == false) {
                    failures.append("\(key) fired on something else than its own up")
                }
                if let alone, alone.code == key.keyCode, event.time - alone.at <= Self.tapLimit + 1e-6 {} else {
                    failures.append("\(key) fired and was not pressed alone")
                }
            }
            alone = nil
            if event.kind == .flagsChanged, event.isDown == true,
               Self.userModifiers.allSatisfy({ $0 == event.code || !physical.subtracting([event.code]).contains($0) }) {
                alone = (event.code, event.time)
            }
            if !preMode, arbiter.isInSequence { Self.modesStarted += 1 }
            if upOfTaken {
                // Swallowed, or a flush of keys that waited before it (their own posts), never the up itself.
                var letGo = false
                switch decision {
                case .pass, .passAfter: letGo = true
                case .swallow: break
                case .replace(let events): letGo = events.contains { $0.code == event.code && $0.kind == .up }
                }
                if letGo { failures.append("the up of key \(event.code), which a leader mode took, was not swallowed: \(decision)") }
                takenCodes.remove(event.code)
            }
            // (The arrow keys are the layers' targets: a mapped key may let one go while the user holds it typed, so the world is no witness.)
            if event.kind == .down, event.isRepeat, seenDown.contains(event.code), !wasTypedBefore, !(123...126).contains(event.code) {
                var types = false
                switch decision {
                case .pass, .passAfter: types = true
                case .swallow: break
                case .replace(let events): types = events.contains { $0.code == event.code && $0.kind == .down && $0.isRepeat }
                }
                repeatTypesUntyped = types
            }
            if event.kind == .down, !event.isRepeat { seenDown.insert(event.code) } else if event.kind == .up { seenDown.remove(event.code) }
            var repeatLetThrough = false
            switch decision {
            case .pass, .passAfter: repeatLetThrough = true
            case .swallow: break
            case .replace(let events): repeatLetThrough = events.contains { $0.code == event.code && $0.kind == .down && $0.isRepeat }
            }
            if repeatOfTaken, repeatLetThrough { failures.append("a repeat of key \(event.code), which a leader mode took, was not swallowed: \(decision)") }
            if event.kind == .flagsChanged, modeHolds, !arbiter.isInSequence { failures.append("a modifier change ended a leader sequence") }
            if modeHolds, event.kind == .down, !event.isRepeat {
                // A key that matches nothing leaves the mode and adds a miss; Escape leaves it with none. Either way the key is swallowed.
                if !Self.followKeys.contains(event.code), event.code != 53, !arbiter.isInSequence, arbiter.sequenceMisses != preMisses + 1,
                   !event.flags.intersection([.control, .option, .command]).isEmpty == false {
                    failures.append("a key of no sequence left the mode without being counted as a miss")
                }
                if event.code == 53 {
                    if arbiter.isInSequence { failures.append("Escape did not leave the leader mode") }
                    if arbiter.sequenceMisses != preMisses { failures.append("Escape was counted as a miss") }
                    // Swallowed; at most the up of an older typed press of Escape whose up never came is let go first (never its down).
                    var typesEscape = false
                    switch decision {
                    case .pass, .passAfter: typesEscape = true
                    case .swallow: break
                    case .replace(let events): typesEscape = events.contains { $0.code == 53 && $0.kind != .up }
                    }
                    if typesEscape { failures.append("Escape was not swallowed in the leader mode: \(decision)") }
                }
            }
            // A mode whose time ran out, that no rule can finish, or that may not go on is over before the event is looked at.
            if preMode, !modeHolds, event.kind == .down, !event.isRepeat, arbiter.isInSequence,
               !canWait || !canFireNow || (preDeadline ?? .infinity) <= event.time - 0.002 {
                // The key may have started a new mode itself (a leader), never the old one going on.
                if !(event.code == Self.plainLeader || event.code == Self.hyperLeader) { failures.append("a leader mode went on past its end (key \(event.code))") }
            }
            if !canWait, !preMode, event.kind == .down, arbiter.isInSequence { failures.append("a leader started while keys may not wait") }
            // A key that is no leader and follows nothing is never swallowed outside the mode (nothing waits for it, nothing took it).
            if event.kind == .down, !event.isRepeat, Self.followKeys.contains(event.code), !modeHolds, preWaiting == 0 {
                var reached = false
                switch decision {
                case .pass: reached = true
                case .passAfter: reached = true
                case .replace(let events): reached = events.contains { $0.code == event.code && $0.kind == .down }
                case .swallow: reached = false
                }
                if !reached { failures.append("key \(event.code) was swallowed outside a leader sequence") }
            }
            // A leader that is swallowed with nothing waiting starts the mode: nothing else takes it.
            if event.kind == .down, !event.isRepeat, event.code == Self.plainLeader || event.code == Self.hyperLeader, !preMode, preWaiting == 0,
               decision == .swallow, !arbiter.isInSequence {
                failures.append("leader \(event.code) was swallowed and no sequence started")
            }
            if !arbiter.heldModifierFlags.isEmpty, arbiter.recognizerIDs.contains(where: { $0.hasPrefix("tap-hold") }) { Self.holdsSeen += 1 }
            switch decision {
            case .pass: receive([event], isTimer: false)
            case .swallow: break
            case .replace(let events): receive(events, isTimer: false)
            case .passAfter(let events, let flags):
                if event.kind == .flagsChanged { failures.append("a modifier change was answered as a key that carries flags") }
                var carried = event
                carried.flags.formUnion(flags)
                receive(events + [carried], isTimer: false)
            }
            // A press the arbiter forgot (an end, a blind gap) stays down in the app until something lets it go: only then is it known again.
            unknownDown.formIntersection(world.down)
            // (A repeat that comes out of a flush of waiting keys is the key's own press typed late: then it is in the world by now.)
            if repeatTypesUntyped, !world.down.contains(event.code) { failures.append("a repeat of key \(event.code), whose press was never typed, started typing: \(decision)") }
            // A key the mode took in this call is not down in the app: an older typed press of it (its up was lost) was let go first.
            // Unless the arbiter holds that code for another key that is still down (a layer's target): its own up lets it go, and every
            // run ends with the check that nothing stays down.
            if event.kind == .down, !event.isRepeat, takenNow.contains(event.code), !wasUnknown, world.down.contains(event.code),
               !arbiter.heldCodes.contains(event.code) {
                failures.append("key \(event.code) is down in the app although the leader mode took its press: the old press was not let go")
            }
            // A press of a plain key that is not typed yet is waiting in the arbiter, nowhere else: none is taken for a recognizer.
            if plainPending.count > arbiter.waitingCount { failures.append("a key of no recognizer disappeared: \(plainPending.count) press(es) pending, \(arbiter.waitingCount) waiting") }
        }

        for _ in 0..<(20 + random.int(60)) {
            // Half of the steps are fast, so that presses land inside the windows of chords, double presses and tap-hold (#106).
            cursor += Double(random.chance(50) ? random.int(5) : random.int(40)) / 100
            fireDueTimers(upTo: cursor)
            var key = Self.keys[random.int(Self.keys.count)]
            // While a tap-hold key is down the next presses are mostly other keys: that is what decides it.
            if Self.tapHoldKeys.contains(where: { physical.contains($0) }), random.chance(50) {
                key = [9, 10, 6, 7, 8][random.int(5)]
                // A plain key that is down is let go soon: a whole press and release inside the hold is the case that decides it.
                if let down = [UInt16(9), 10].first(where: { physical.contains($0) }), random.chance(60) { key = down }
            }
            // While a layer key is down the next presses are mostly the keys it maps (and a key that is down is let go soon).
            if physical.contains(Self.layerKey) || physical.contains(Self.secondLayerKey), random.chance(60) {
                key = [13, 14, 15, 9, 123, 125][random.int(6)]
                if let down = [UInt16(13), 14, 15, 123, 125].first(where: { physical.contains($0) }), random.chance(60) { key = down }
            }
            // While a leader mode is on the next presses are mostly the keys that follow it, the key of no sequence, and Escape.
            if arbiter.isInSequence, random.chance(60) {
                key = [21, 22, 23, 9, 21, 23, 53][random.int(7)]
            }
            // ... and often a key that was typed before and whose up was lost: pressed again inside the mode, it must be let go first.
            if arbiter.isInSequence, random.chance(35), let stale = [UInt16(21), 22, 23, 17, 18].filter({ world.down.contains($0) && !physical.contains($0) }).first {
                key = stale
            }
            if random.chance(8) {
                // A blind gap (lock screen, Secure Input, a disabled tap): the user presses and lets go of keys and modifiers that
                // reach the system and the world but never the arbiter; then events resume, with an end or without one.
                // The engine's watch ends everything that waits, is held or has a pending up when the tap goes blind; only an idle
                // arbiter has nothing to end, and that is where a missed up could be left behind in its records.
                if !arbiter.isIdle || arbiter.hasPendingUps {
                    trace.append("endAll at the start of the blind gap")
                    plainPending = []
                    ending = true
                    takenCodes = []
                    unknownDown.formUnion(world.down)
                    lostHolders = []
                    receive(call { arbiter.endAll(flags: systemFlags()) }, isTimer: false)
                    ending = false
                }
                trace.append("blind gap")
                for _ in 0..<(1 + random.int(4)) {
                    let blindModifier = random.chance(60)
                    // Letting go of a modifier the arbiter saw go down is the case that matters (Ctrl+Cmd+Q, then the unlock).
                    let heldModifiers = userModifiers.filter { physical.contains($0) }
                    let code = blindModifier
                        ? (!heldModifiers.isEmpty && random.chance(70) ? heldModifiers[random.int(heldModifiers.count)] : userModifiers[random.int(userModifiers.count)])
                        : [4, 5, 6, 7, 8, 12, 13, 14, 15, 16][random.int(10)]
                    let wasDown = physical.contains(code)
                    if wasDown { physical.remove(code) } else { physical.insert(code) }
                    let time = nextTime(&cursor)
                    let event: KeyEvent = blindModifier
                        ? KeyEvent(code: code, kind: .flagsChanged, flags: physicalFlags(), time: time)
                        : (wasDown ? .up(code, at: time, flags: physicalFlags()) : .down(code, at: time, flags: physicalFlags()))
                    trace.append("blind \(code) down=\(!wasDown)")
                    world.receive([event])
                }
                unknownDown.formUnion(world.down)
                if random.chance(50) {
                    trace.append("endAll after the gap")
                    plainPending = []
                    ending = true
                    takenCodes = []
                    unknownDown.formUnion(world.down)
                    lostHolders = []
                    receive(call { arbiter.endAll(flags: systemFlags()) }, isTimer: false)
                    ending = false
                }
                continue
            }
            if random.chance(14) {
                // A quick pattern of the new recognizers: keys together, a key pressed twice, a Shift pressed twice, as fingers do it
                // (spaced 0.02 to 0.12 s), so the rules they stand for really run in some rounds.
                let gap = { Double(2 + random.int(10)) / 100 }
                func press(_ code: UInt16, down: Bool, flagsOf modifier: Bool = false) {
                    cursor += gap()
                    fireDueTimers(upTo: cursor)
                    if down { physical.insert(code) } else { physical.remove(code) }
                    if modifier {
                        give(KeyEvent(code: code, kind: .flagsChanged, flags: eventFlags(changing: code), time: nextTime(&cursor)))
                    } else if down {
                        give(.down(code, at: nextTime(&cursor), flags: eventFlags()))
                    } else {
                        give(.up(code, at: nextTime(&cursor), flags: eventFlags()))
                    }
                }
                switch random.int(6) {
                case 5 where ![Self.plainLeader, Self.hyperLeader, 21, 22, 23].contains(where: physical.contains):
                    // A leader and its keys, typed fast, sometimes with Hyper (the four modifiers of the user) held through it all.
                    let hyper = random.chance(40)
                    let leader = hyper ? Self.hyperLeader : Self.plainLeader
                    let mods: [UInt16] = [59, 58, 56, 55]
                    if hyper && random.chance(50) { for code in mods where !physical.contains(code) { press(code, down: true, flagsOf: true) } }
                    press(leader, down: true); press(leader, down: false)
                    let typed: [[UInt16]] = [[21], [22, 23], [22, 21, 23], [23], [22, 21], [21, 22], [22]]
                    for key in typed[random.int(typed.count)] { press(key, down: true); press(key, down: false) }
                    for code in mods where physical.contains(code) { press(code, down: false, flagsOf: true) }
                case 4 where ![Self.layerKey, Self.secondLayerKey, 13, 14, 15, 123].contains(where: physical.contains):
                    // Keys that share a target, the target typed itself, a second keyboard on a mapped key, either order of every up.
                    let holder = random.chance(30) ? Self.secondLayerKey : Self.layerKey
                    press(holder, down: true); press(9, down: true); press(9, down: false)
                    press(13, down: true)
                    let secondKeyboard = random.chance(40)
                    if secondKeyboard { give(.down(13, at: nextTime(&cursor), flags: eventFlags())) }
                    press(15, down: true)
                    var codes: [UInt16] = [13, 15]
                    if random.chance(40) { press(123, down: true); codes.append(123) }
                    if random.chance(30) { press(holder, down: false) }
                    for code in codes.shuffled() {
                        press(code, down: false)
                        if code == 13, secondKeyboard { give(.up(13, at: nextTime(&cursor), flags: eventFlags())) }
                    }
                    if physical.contains(holder) { press(holder, down: false) }
                case 3 where ![Self.layerKey, 13, 14].contains(where: physical.contains):
                    // A layer: its key, a mapped key pressed and let go, held and repeated, the layer key let go before or after it.
                    press(Self.layerKey, down: true); press(13, down: true); press(13, down: false)
                    press(14, down: true); give(.down(14, at: nextTime(&cursor), flags: eventFlags(), isRepeat: true))
                    if random.chance(50) { press(Self.layerKey, down: false); press(14, down: false) } else { press(14, down: false); press(Self.layerKey, down: false) }
                case 0 where ![6, 7].contains(where: physical.contains):
                    press(6, down: true); press(7, down: true); press(7, down: false); press(6, down: false)
                case 1 where !physical.contains(8):
                    press(8, down: true); press(8, down: false); press(8, down: true); press(8, down: false)
                case 2 where !physical.contains(56):
                    press(56, down: true, flagsOf: true); press(56, down: false, flagsOf: true)
                    press(56, down: true, flagsOf: true); press(56, down: false, flagsOf: true)
                default: break
                }
                continue
            }
            switch random.int(100) {
            case 0..<35:
                if !physical.contains(key) {
                    physical.insert(key)
                    pressCount[key] = 1
                    give(.down(key, at: nextTime(&cursor), flags: eventFlags()))
                } else if (key == KeyTest.hyperKey || key == KeyTest.superKey || key == Self.layerKey || key == Self.secondLayerKey || Self.layerSources.contains(key)
                           || key == Self.plainLeader || key == Self.hyperLeader || Self.followKeys.contains(key)) && random.chance(40) {
                    // A second keyboard presses the same key while the first still holds it.
                    pressCount[key, default: 1] += 1
                    give(.down(key, at: nextTime(&cursor), flags: eventFlags()))
                }
            case 35..<65:
                if physical.contains(key) {
                    pressCount[key, default: 1] -= 1
                    var lastKeyboard = false
                    if pressCount[key, default: 0] <= 0 { physical.remove(key); pressCount[key] = nil; lastKeyboard = true }
                    if lastKeyboard, random.chance(7) {
                        // An up that is really lost: the arbiter is never told (a keyboard that dropped it, a tap that was blind with
                        // nothing for the engine to end), the system sees the key come up. Every key must heal at its next press.
                        lostCodes.insert(key)
                        if key == KeyTest.hyperKey || key == KeyTest.superKey || Self.tapHoldKeys.contains(key) { lostHolders.insert(key) }
                        Self.lostUps += 1
                        trace.append("lost up of \(key)")
                        world.receive([.up(key, at: nextTime(&cursor), flags: physicalFlags())])
                    } else {
                        give(.up(key, at: nextTime(&cursor), flags: eventFlags()))
                    }
                }
            case 65..<75:
                if physical.contains(key) { give(.down(key, at: nextTime(&cursor), flags: eventFlags(), isRepeat: true)) }
            case 75..<80:
                // A modifier change of a key: down or up by the bit (the user's Shift goes down, then up).
                let code = userModifiers[random.int(userModifiers.count)]
                if physical.contains(code) { physical.remove(code) } else { physical.insert(code) }
                give(KeyEvent(code: code, kind: .flagsChanged, flags: eventFlags(changing: code), time: nextTime(&cursor)))
            case 80..<88:
                // The timer at the deadline.
                if let deadline = arbiter.deadline {
                    now = max(now, deadline)
                    canFireNow = !random.chance(arbiter.isInSequence ? 8 : 25)
                    receive(call { arbiter.timeUp(now: now) }, isTimer: true)
                }
            case 88..<93:
                trace.append("endAll")
                plainPending = []
                let before = world.down
                let waitingBefore = arbiter.waitingCount
                ending = true
                takenCodes = []
                    unknownDown.formUnion(world.down)
                    lostHolders = []
                    receive(call { arbiter.endAll(flags: systemFlags()) }, isTimer: false)
                ending = false
                if !arbiter.heldCodes.isEmpty { failures.append("held after endAll") }
                if arbiter.isInSequence { failures.append("a leader sequence is still on after endAll") }
                if arbiter.waitingCount != 0 { failures.append("waiting after endAll (was \(waitingBefore), world \(before.count))") }
                receive(call { arbiter.timeUp(now: cursor + 10) }, isTimer: true)
            default:
                let chosen = sets[random.int(sets.count)]
                armedLimit = Self.longestTime(chosen.recognizers)
                trace.append("configure \(chosen.recognizers.map(\.id)) \(chosen.watchers.map(\.id))")
                hasTapOrHold = chosen.recognizers.contains { $0 is KeyTest.TapOrHold }
                plainPending = []
                ending = true
                takenCodes = []
                    unknownDown.formUnion(world.down)
                let posts = call { arbiter.configure(chosen.recognizers, watchers: chosen.watchers, sequences: chosen.sequences, modifierTaps: chosen.taps, flags: systemFlags()) }
                if arbiter.isInSequence { failures.append("a leader sequence is still on after a new armed set") }
                armedTargets = Self.layerTargets(chosen.recognizers)
                receive(posts, isTimer: false)
                ending = false
            }
        }
        // The user lets go of everything, with the timer called as it would be.
        for key in physical.sorted() {
            cursor += 0.01
            physical.remove(key)
            for _ in 1..<max(pressCount[key] ?? 1, 1) { give(.up(key, at: nextTime(&cursor), flags: eventFlags())) }
            let event: KeyEvent = Self.userModifiers.contains(key)
                ? KeyEvent(code: key, kind: .flagsChanged, flags: eventFlags(changing: key), time: nextTime(&cursor))
                : .up(key, at: nextTime(&cursor), flags: eventFlags())
            give(event)
        }
        while let deadline = arbiter.deadline {
            now = max(now, deadline)
            receive(call { arbiter.timeUp(now: now) }, isTimer: true)
        }
        // Healing: every key is pressed and let go once more, slowly. Whatever an up that never came left behind
        // (a fate, a target held down) ends there, and every key types normally again.
        for code in Self.keys {
            cursor += 2
            fireDueTimers(upTo: cursor)
            canFireNow = true
            give(.down(code, at: nextTime(&cursor), flags: []))
            cursor += 0.3
            give(.up(code, at: nextTime(&cursor), flags: []))
            while let deadline = arbiter.deadline {
                now = max(now, deadline)
                receive(call { arbiter.timeUp(now: now) }, isTimer: true)
            }
        }
        // A tap-hold key held that long types nothing, by design. So a press of it that an end has forgotten (and whose up then never
        // came) is let go only by a tap of the key.
        for code in Self.tapHoldKeys {
            cursor += 2
            fireDueTimers(upTo: cursor)
            canFireNow = true
            give(.down(code, at: nextTime(&cursor), flags: []))
            cursor += 0.05
            give(.up(code, at: nextTime(&cursor), flags: []))
            while let deadline = arbiter.deadline {
                now = max(now, deadline)
                receive(call { arbiter.timeUp(now: now) }, isTimer: true)
            }
        }
        // Hyper, Super and a layer key may type nothing at all, so such a press (typed, forgotten by an end, its up never sent) is let go
        // only once nothing is armed on the key: it is pressed once more then. Only keys whose up this round dropped (#223).
        let neverTyping = lostCodes.intersection([KeyTest.hyperKey, KeyTest.superKey, Self.layerKey, Self.secondLayerKey])
        if !neverTyping.isEmpty {
            ending = true
            receive(call { arbiter.configure([], watchers: [], sequences: .none, modifierTaps: [], flags: []) }, isTimer: false)
            ending = false
            for code in neverTyping.sorted() {
                cursor += 2
                give(.down(code, at: nextTime(&cursor), flags: []))
                cursor += 0.05
                give(.up(code, at: nextTime(&cursor), flags: []))
            }
        }
        if !plainPending.isEmpty { failures.append("a key of no recognizer was lost: \(plainPending.count) press(es) never reached the world") }
        if arbiter.waitingCount != 0 { failures.append("a key still waits after everything was let go and time passed") }
        if arbiter.isInSequence { failures.append("a leader sequence is still on after everything was let go and time passed") }
        if !arbiter.heldCodes.isEmpty { failures.append("a synthetic key is held at the end: \(arbiter.heldCodes)") }
        if !arbiter.heldModifierFlags.isEmpty { failures.append("modifiers are still added to keys at the end") }
        if !world.kindViolations.isEmpty { failures.append("a modifier came out as a key or the other way: \(world.kindViolations)") }
        if !world.down.isEmpty { failures.append("keys left down in the world: \(world.down.sorted())") }
        if worstWait > cap + 1e-6 { failures.append("a key waited \(worstWait) s, over the \(cap) s cap") }
        if !failures.isEmpty { failures.append(trace.joined(separator: "\n")) }
        return failures
    }

    // MARK: Mouse keys and switched-on layers (#114)

    /// Random streams over a held layer and two that a tap switches on, all with mouse targets, with repeats, a second keyboard,
    /// lost ups, keys that may not wait, ends and timer calls. Always true: a target begins only when it is off and ends only when it
    /// is on; after an end nothing is on and no layer is switched on; a key that is of no layer is never swallowed with nothing
    /// waiting; once everything is let go and time has passed, nothing is on, no layer is switched on and no key is down.
    func testRandomStreamsWithMouseKeys() {
        let seed = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap(UInt64.init) ?? 0x114
        print("KeyModelTests mouse seed: \(seed) (MODEL_SEED to change)")
        var random = Generator(state: seed)
        var switchedOn = 0, began = 0
        for round in 0..<3000 {
            let failures = mouseRound(&random, switchedOn: &switchedOn, began: &began)
            if !failures.isEmpty { return XCTFail("seed \(seed), round \(round): \(failures.prefix(3).joined(separator: "\n"))") }
        }
        XCTAssertGreaterThan(switchedOn, 500, "the layers were really switched on")
        XCTAssertGreaterThan(began, 2000, "the mouse was really worked")
    }

    private static func mouseLayers(holdTime: Double, offAfter: Double) -> [any KeyRecognizer] {
        func remaps(_ list: [(String, String)]) -> [LayerRemap] { list.map { LayerRemap(from: $0.0, to: $0.1) } }
        return LayerSettings(layers: [
            Layer(key: "space", remaps: remaps([("i", "mouse.up"), ("u", "mouse.click"), ("e", "mouse.click"), ("h", "left")])),
            Layer(key: "tab", remaps: remaps([("i", "mouse.down"), ("o", "mouse.rightclick"), ("f", "mouse.slower")]),
                  toggles: true, offAfter: offAfter),
            Layer(key: "a", remaps: remaps([("u", "mouse.middleclick"), ("h", "down")]), toggles: true, offAfter: offAfter),
        ], holdTime: holdTime).recognizers()
    }

    private func mouseRound(_ random: inout Generator, switchedOn: inout Int, began: inout Int) -> [String] {
        // Space, Tab, A hold the layers; I U E H O F are mapped; Escape; 7 and 11 are of no layer; 55 is Command.
        let holders: [UInt16] = [49, 48, 0]
        let mapped: [UInt16] = [34, 32, 14, 4, 31, 3]
        let strangers: [UInt16] = [7, 11]
        let offAfter = Double(5 + random.int(10))
        var arbiter = KeyArbiter(recognizers: Self.mouseLayers(holdTime: 0.2, offAfter: offAfter))
        var world = KeyWorld()
        var on: Set<MouseKeyTarget> = []
        // The keys held, with how many keyboards hold each (every keyboard lets go with an up of its own).
        var physical: [UInt16: Int] = [:]
        var now = 1.0
        var failures: [String] = []
        var trace: [String] = []
        var wasSwitched = false
        // A lost up followed by an end: the end forgets every record (ADR-0048), so nobody can let that typed press go any more.
        var lost: Set<UInt16> = [], forgotten: Set<UInt16> = []

        func note() {
            for change in arbiter.takeMouseChanges() {
                switch change {
                case .began(let target, _):
                    if !on.insert(target).inserted { failures.append("\(target) began twice") }
                    began += 1
                case .ended(let target, _):
                    if on.remove(target) == nil { failures.append("\(target) ended while off") }
                case .modifiers:
                    if on.isEmpty { failures.append("modifiers with no mouse key on") }
                }
            }
            if on.isEmpty == arbiter.hasMouseWork, arbiter.switchedLayerCode == nil { failures.append("hasMouseWork disagrees: \(on)") }
            let isSwitched = arbiter.switchedLayerCode != nil
            if isSwitched, !wasSwitched { switchedOn += 1 }
            wasSwitched = isSwitched
        }
        func flags() -> KeyFlags { physical[55] != nil ? [.command, KeyFlags(rawValue: 0x8)] : [] }
        func give(_ event: KeyEvent, canWait: Bool = true) {
            trace.append("\(event.kind) \(event.code)\(event.isRepeat ? " repeat" : "") at \(event.time) canWait \(canWait)")
            let idle = arbiter.waitingCount == 0
            let decision = arbiter.handle(event, canWait: canWait)
            if idle, event.kind == .down, !event.isRepeat, strangers.contains(event.code), decision == .swallow {
                failures.append("key \(event.code), of no layer, was swallowed")
            }
            world.apply(decision, to: event)
            note()
            if !canWait, arbiter.switchedLayerCode != nil { failures.append("still switched on although keys may not wait") }
        }
        func end() {
            trace.append("endAll")
            forgotten.formUnion(lost)
            world.receive(arbiter.endAll(flags: flags()))
            note()
            if !on.isEmpty { failures.append("on after an end: \(on)") }
            if arbiter.switchedLayerCode != nil { failures.append("switched on after an end") }
        }

        for _ in 0..<(30 + random.int(60)) where failures.isEmpty {
            now += random.chance(3) ? Double(random.int(40)) : Double(random.int(random.chance(50) ? 6 : 35)) / 100
            while let deadline = arbiter.deadline, deadline <= now, failures.isEmpty {
                world.receive(arbiter.timeUp(now: deadline))
                note()
                if let next = arbiter.deadline, next <= deadline { failures.append("the deadline does not move on") }
            }
            let group = random.int(100)
            let code: UInt16 = group < 30 ? holders[random.int(3)] : group < 80 ? mapped[random.int(6)]
                : group < 88 ? 53 : group < 96 ? strangers[random.int(2)] : 55
            switch random.int(100) {
            case 0..<45:
                if code == 55 {
                    physical[55] = 1
                    give(KeyEvent(code: 55, kind: .flagsChanged, flags: flags(), time: now))
                } else if physical[code] == nil || random.chance(20) {
                    physical[code, default: 0] += 1
                    give(.down(code, at: now, flags: flags()), canWait: !random.chance(3))
                }
            case 45..<85:
                guard let up = physical.keys.sorted().randomElement(using: &random) else { break }
                physical[up]! -= 1
                if physical[up] == 0 { physical[up] = nil }
                if up == 55 {
                    give(KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: now))
                } else if physical[up] == nil, random.chance(6) {
                    trace.append("lost up of \(up)")
                    lost.insert(up)
                    world.receive([.up(up, at: now)])
                } else {
                    give(.up(up, at: now, flags: flags()))
                }
            case 85..<95:
                if physical[code] != nil, code != 55 { give(.down(code, at: now, flags: flags(), isRepeat: true)) }
            default:
                end()
            }
        }
        for code in physical.keys.sorted() where failures.isEmpty {
            let presses = physical[code] ?? 1
            physical[code] = nil
            for _ in 0..<presses {
                now += 0.01
                give(code == 55 ? KeyEvent(code: 55, kind: .flagsChanged, flags: [], time: now) : .up(code, at: now, flags: flags()))
            }
        }
        var calls = 0
        while let deadline = arbiter.deadline, failures.isEmpty {
            now = max(now, deadline)
            world.receive(arbiter.timeUp(now: now))
            note()
            calls += 1
            if calls > 50 { failures.append("a layer never goes off") }
        }
        // What a lost up left behind heals at the key's next press: each layer key once more (a held layer whose key's up was
        // lost ends), then, with every switched-on layer off again, each mapped key as itself.
        for code in holders + [53] + mapped + strangers where failures.isEmpty {
            // A switched-on layer goes off by its time first, or the mapped keys would not be typed.
            if mapped.contains(code) || strangers.contains(code) { now += 400 }
            while let deadline = arbiter.deadline, deadline <= now, failures.isEmpty {
                world.receive(arbiter.timeUp(now: deadline))
                note()
            }
            now += 1
            give(.down(code, at: now))
            now += 0.05
            give(.up(code, at: now))
        }
        while let deadline = arbiter.deadline, failures.isEmpty {
            now = max(now, deadline)
            world.receive(arbiter.timeUp(now: now))
            note()
        }
        if failures.isEmpty {
            if !on.isEmpty { failures.append("on at the end: \(on)") }
            if arbiter.switchedLayerCode != nil { failures.append("switched on at the end") }
            let stuck = world.down.subtracting(forgotten)
            if !stuck.isEmpty { failures.append("keys left down: \(stuck.sorted())") }
            if !arbiter.isIdle { failures.append("not idle at the end") }
        }
        if !failures.isEmpty { failures.append(trace.joined(separator: "\n")) }
        return failures
    }

    /// The longest own time of a set, capped: how long a key may wait while it is armed. With none armed nothing waits.
    private static func longestTime(_ set: [any KeyRecognizer]) -> TimeInterval {
        min(set.map(\.maxWait).max() ?? 0, KeyArbiter.maxWaitCap)
    }

    /// A modifier change keeps its flags (they are what it says), a key's flags may have the held modifiers added.
    private static func identity(_ event: KeyEvent) -> String {
        "\(event.time)/\(event.code)/\(event.kind)" + (event.kind == .flagsChanged ? "/\(event.flags.rawValue)" : "")
    }

    /// Events carry distinct times, so the model can tell one from another.
    private func nextTime(_ now: inout TimeInterval) -> TimeInterval {
        now += 0.0001
        return now
    }
}

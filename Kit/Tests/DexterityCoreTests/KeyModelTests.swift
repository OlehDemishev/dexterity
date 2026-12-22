import XCTest
@testable import DexterityCore

/// A model test of the key arbiter (ADR-0048, as `AppSwitcherModelTests` is for #90): random streams of downs, ups, repeats,
/// modifier changes, time steps, timer calls, changes of the armed set and ends, against the test recognizers. The seed is
/// logged and can be set with `MODEL_SEED`. After every stream (the user lets go of everything at the end) it must hold:
/// - every down that reached the world has its up; no key is down in it, none Dexterity holds either;
/// - no key waited longer than the longest own time of the armed recognizers (the 1 s cap included), and what reaches the world
///   was typed in the order it was typed;
/// - no key waited longer than its recognizer allows (the cap included) while the timer was called at the deadline;
/// - every event was decided once: a typed event reached the world at most once, and none is waiting at the end;
/// - after `endAll` nothing is held and nothing that waited is typed later.
final class KeyModelTests: XCTestCase {
    private struct Generator {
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
                                          layerKey, 13, 14, 15, secondLayerKey, 123, 125]
    /// Layers (#107): 12 holds a layer, 16 holds another. Layer 12 turns 13 into Left (123), 14 into Shift-Down (125) and 15 into Left
    /// too (two keys, one target); layer 16 turns 13 into Right (124) and 15 into Down-arrow-like 126. 123 and 125 are also pressed
    /// themselves. Every press of 13, 14 and 15 reaches the world once, as itself or as what a layer made of it (or, when its target
    /// is down already, as nothing: the target is put down once), and a mapped code is accepted only when an armed layer maps it.
    static let layerKey: UInt16 = 12
    static let secondLayerKey: UInt16 = 16
    private static let layerSources: Set<UInt16> = [13, 14, 15]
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

    /// An armed set: recognizers and watchers (a double press of Shift).
    private struct ArmedSet {
        var recognizers: [any KeyRecognizer]
        var watchers: [ModifierDoublePressWatcher] = []
        init(_ recognizers: [any KeyRecognizer], watchers: [ModifierDoublePressWatcher] = []) {
            self.recognizers = recognizers
            self.watchers = watchers
        }
    }

    private static func realKeyPresses(decision: TapHoldDecision = .onRelease) -> [any KeyRecognizer] {
        [ChordRecognizer(first: 6, second: 7, window: 0.05, trigger: .chord("j", "k")),
         DoublePressRecognizer(code: 8, window: 0.3, trigger: .doublePress("escape")),
         TapHoldRecognizer(code: 4, modifiers: [.shift, .opt], holdTime: 0.2, decision: decision),
         TapHoldRecognizer(code: 5, modifiers: [.ctrl, .cmd], holdTime: 0.15, decision: decision)]
    }
    private static let shiftWatcher = ModifierDoublePressWatcher(modifier: .shift, window: 0.3, trigger: .doublePress("shift"))

    func testRandomStreamsKeepEveryInvariant() {
        let environment = ProcessInfo.processInfo.environment
        let seed = environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        let rounds = environment["MODEL_ROUNDS"].flatMap { Int($0) } ?? 600
        print("KeyModelTests seed \(seed) rounds \(rounds)")
        var failures: [String] = []
        for round in 0..<rounds {
            failures += run(seed: seed &+ UInt64(round)).map { "seed \(seed) round \(round): \($0)" }
            if failures.count >= 5 { break }
        }
        print("plain keys typed: \(Self.plainTyped), events with a hold on: \(Self.holdsSeen), rules asked to run: \(Self.triggersSeen), keys a layer mapped: \(Self.layerMapped)")
        if !failures.isEmpty { print(failures.joined(separator: "\n")) }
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
                  watchers: [Self.shiftWatcher])]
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
        var arbiter = KeyArbiter(recognizers: firstSet.recognizers, watchers: firstSet.watchers)
        /// Whether a rule can run the triggers of recognizers and watchers now: it flips between events and timer ticks (another app
        /// comes to the front, a rule is switched off), as the engine's snapshot does. A trigger may come out only while it is true.
        var canFireNow = true
        arbiter.canFire = { _ in canFireNow }
        var world = KeyWorld()
        /// Where the generator is; `now` is when the world sees what is decided (the timer at a deadline, or an event).
        var cursor: TimeInterval = 0
        var now: TimeInterval = 0
        /// Keys the user holds: code → whether the arbiter has been told of its down.
        var physical: Set<UInt16> = []
        /// How many keyboards hold a key down (a second keyboard can press the same key: Caps Lock is F18 on every one).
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
        var plainOrder: [String] = []
        /// Layers: what the armed layers can turn keys into; which presses reached the world as themselves or as a mapped key; the
        /// mapped keys that hold each target now; and every press with when it came down and up (to see why a press left no trace).
        var armedTargets = Self.layerTargets(firstSet.recognizers)
        var everTargets = armedTargets
        var typedAsItself: Set<String> = []
        var claimedMapped: Set<String> = []
        var openClaims: [UInt16: [UInt16]] = [:]
        var ending = false
        var typedTargets: Set<UInt16> = []
        var pressLog: [(code: UInt16, down: TimeInterval, up: TimeInterval?)] = []
        /// The modifiers Dexterity itself posted that are down now: the system shows them in the flags of every later event.
        var postedDown: Set<UInt16> = []
        /// How many of the armed recognizers put modifiers down for the user (Hyper, Super).
        var limitOf: [String: TimeInterval] = [:]
        var lastTypedTime: TimeInterval = -1
        let cap = KeyArbiter.maxWaitCap

        func receive(_ posted: [KeyEvent], isTimer: Bool) {
            trace.append("  post \(posted.map { "\($0.code)\($0.isDown == true ? "d" : "u")@\($0.time)" }) now=\(now)")
            for event in posted where event.isRepeat == false {
                if event.kind == .down, [123, 125].contains(event.code), arrival.contains(Self.identity(event)) { typedTargets.insert(event.code) }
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
                        // The target is put down once: not again while a key that was turned into it holds it, nor while it is typed itself.
                        if !(openClaims[event.code] ?? []).isEmpty || (typedTargets.contains(event.code) && physical.contains(event.code)) {
                            failures.append("target \(event.code) was put down at \(event.time) while it is down already")
                        }
                        // It holds the target only while it is down (its up may have come already: it waited behind the layer key).
                        if pressLog.contains(where: { $0.code == source && $0.down == event.time && $0.up == nil }) { openClaims[event.code, default: []].append(source) }
                        if event.time < lastTypedTime { failures.append("a mapped key reached the world out of order") }
                        lastTypedTime = max(lastTypedTime, event.time)
                    } else if !ending {
                        failures.append("a mapped key \(event.code) reached the world and no key was pressed for it")
                    }
                }
                if event.kind == .up, !arrival.contains(Self.identity(event)), let sources = armedTargets[event.code], !ending {
                    let released = sources.filter { arrival.contains("\(event.time)/\($0)/up") }
                    if let source = released.first {
                        if !(openClaims[event.code] ?? []).isEmpty { failures.append("target \(event.code) came up at \(event.time) while another mapped key still holds it \(openClaims[event.code] ?? [])") }
                        if physical.contains(event.code), typedTargets.contains(event.code) { failures.append("target \(event.code) came up while it is typed itself") }
                        if event.time < lastTypedTime { failures.append("a mapped key's up reached the world out of order") }
                        lastTypedTime = max(lastTypedTime, event.time)
                    } else {
                        failures.append("an up of \(event.code) reached the world and no key came up for it")
                    }
                }
                // The up of a target typed itself does not reach the world while a key turned into it holds it: the mapped key lets go.
                if event.kind == .up, !ending, [123, 125].contains(event.code), arrival.contains(Self.identity(event)), !(openClaims[event.code] ?? []).isEmpty {
                    failures.append("the up of the typed target \(event.code) reached the world while a mapped key holds it")
                }
                // A typed event (one that was given to the arbiter) reaches the world once.
                let id = Self.identity(event)
                if arrival.contains(id), event.isDown != nil {
                    // A modifier change of the user and a synthetic one that looks the same (an up with no flags left) are told apart by their
                    // effect, which the checks below see; only keys are counted.
                    if event.kind != .flagsChanged, !typedEvents.insert(id).inserted { failures.append("an event of the user reached the world twice") }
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
            for event in posted {
                defer { world.receive([event]) }
                let id = Self.identity(event)
                if event.kind == .flagsChanged, !arrival.contains(id), let down = event.isDown {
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
                            if isDown != event.flags.contains(item.flag), !(event.flags.contains(item.flag) && heldWindow.contains(item.flag)) {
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
                        && !holderDownAtArrival.contains(id) {
                        failures.append("key \(event.code) carried the modifier \(item.code) that nobody held")
                    }
                }
            }
        }
        var trace: [String] = []
        /// The engine's timer: asked at every deadline that passed before `time`.
        func fireDueTimers(upTo time: TimeInterval) {
            while let deadline = arbiter.deadline, deadline <= time {
                now = max(now, deadline)
                canFireNow = !random.chance(25)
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
            for item in Self.allFourFlags where postedDown.contains(item.code) && item.code != code {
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
            if !triggers.isEmpty { Self.triggersSeen += 1 }
            if !triggers.isEmpty, !canFireNow { failures.append("a rule was asked to run while it could not: \(triggers.map(\.canonical))") }
            return result
        }
        func give(_ event: KeyEvent) {
            trace.append("give \(event.code) \(event.kind) \(event.isDown as Any) rep=\(event.isRepeat) t=\(event.time)")
            arrival.insert(Self.identity(event))
            arrivalFlags[Self.identity(event)] = event.flags
            if physical.contains(KeyTest.hyperKey) || physical.contains(KeyTest.superKey) || Self.tapHoldKeys.contains(where: { physical.contains($0) }) {
                holderDownAtArrival.insert(Self.identity(event))
            }
            if event.kind == .down, !event.isRepeat, Self.plainKeys.contains(event.code) { plainPending.insert(Self.identity(event)) }
            if event.kind == .down, !event.isRepeat { pressLog.append((event.code, event.time, nil)) }
            if event.kind == .up, let open = pressLog.lastIndex(where: { $0.code == event.code && $0.up == nil }) { pressLog[open].up = event.time }
            if event.kind == .up { typedTargets.remove(event.code) }
            // A key that was turned holds its target only while it is down: its up ends that, whether the target comes up with it or not.
            if event.kind == .up, Self.layerSources.contains(event.code) {
                for target in openClaims.keys { if let at = openClaims[target]?.firstIndex(of: event.code) { openClaims[target]?.remove(at: at) } }
            }
            if event.kind == .flagsChanged { modifierWasDown[Self.identity(event)] = event.isDown }
            limitOf[Self.identity(event)] = armedLimit
            fireDueTimers(upTo: event.time)
            now = event.time
            canFireNow = !random.chance(25)
            let canWait = !random.chance(5)
            trace.append("  canWait \(canWait) armed \(arbiter.recognizerIDs) waiting \(arbiter.waitingCount) held \(arbiter.heldCodes) wanted \(arbiter.heldModifierFlags.rawValue)")
            let decision = call { arbiter.handle(event, canWait: canWait) }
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
            // A press of a plain key that is not typed yet is waiting in the arbiter, nowhere else: none is taken for a recognizer.
            // (A press of a key a layer can turn is not counted: where its target is down already it leaves no trace by design; the end
            // of the run sees to those, by what held the target.)
            let untraced = plainPending.filter { !Self.layerSources.contains(UInt16($0.split(separator: "/")[1]) ?? 0) }
            if untraced.count > arbiter.waitingCount { failures.append("a key of no recognizer disappeared: \(untraced.count) press(es) pending, \(arbiter.waitingCount) waiting") }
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
            if random.chance(8) {
                // A blind gap (lock screen, Secure Input, a disabled tap): the user presses and lets go of keys and modifiers that
                // reach the system and the world but never the arbiter; then events resume, with an end or without one.
                // The engine's watch ends everything that waits, is held or has a pending up when the tap goes blind; only an idle
                // arbiter has nothing to end, and that is where a missed up could be left behind in its records.
                if !arbiter.isIdle || arbiter.hasPendingUps {
                    trace.append("endAll at the start of the blind gap")
                    plainPending = []
                    ending = true
                    receive(call { arbiter.endAll(flags: systemFlags()) }, isTimer: false)
                    ending = false
                    openClaims = [:]
                    typedTargets = []  // an end forgets every fate: a target typed before it is no longer known to be held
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
                    world.receive([event])
                }
                if random.chance(50) {
                    trace.append("endAll after the gap")
                    plainPending = []
                    ending = true
                    receive(call { arbiter.endAll(flags: systemFlags()) }, isTimer: false)
                    ending = false
                    openClaims = [:]
                    typedTargets = []  // an end forgets every fate: a target typed before it is no longer known to be held
                }
                continue
            }
            if random.chance(10) {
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
                switch random.int(5) {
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
                } else if (key == KeyTest.hyperKey || key == KeyTest.superKey || key == Self.layerKey || key == Self.secondLayerKey || Self.layerSources.contains(key)) && random.chance(40) {
                    // A second keyboard presses the same key while the first still holds it.
                    pressCount[key, default: 1] += 1
                    give(.down(key, at: nextTime(&cursor), flags: eventFlags()))
                }
            case 35..<65:
                if physical.contains(key) {
                    pressCount[key, default: 1] -= 1
                    if pressCount[key, default: 0] <= 0 { physical.remove(key); pressCount[key] = nil }
                    give(.up(key, at: nextTime(&cursor), flags: eventFlags()))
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
                    canFireNow = !random.chance(25)
                    receive(call { arbiter.timeUp(now: now) }, isTimer: true)
                }
            case 88..<93:
                trace.append("endAll")
                plainPending = []
                let before = world.down
                let waitingBefore = arbiter.waitingCount
                ending = true
                receive(call { arbiter.endAll(flags: systemFlags()) }, isTimer: false)
                ending = false
                openClaims = [:]
                typedTargets = []
                if !arbiter.heldCodes.isEmpty { failures.append("held after endAll") }
                if arbiter.waitingCount != 0 { failures.append("waiting after endAll (was \(waitingBefore), world \(before.count))") }
                receive(call { arbiter.timeUp(now: cursor + 10) }, isTimer: true)
            default:
                let chosen = sets[random.int(sets.count)]
                armedLimit = Self.longestTime(chosen.recognizers)
                trace.append("configure \(chosen.recognizers.map(\.id)) \(chosen.watchers.map(\.id))")
                hasTapOrHold = chosen.recognizers.contains { $0 is KeyTest.TapOrHold }
                plainPending = []
                ending = true
                let posts = call { arbiter.configure(chosen.recognizers, watchers: chosen.watchers, flags: systemFlags()) }
                armedTargets = Self.layerTargets(chosen.recognizers)
                for (target, sources) in armedTargets { everTargets[target, default: []].formUnion(sources) }
                receive(posts, isTimer: false)
                ending = false
                openClaims = [:]
                typedTargets = []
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
        // A press of a key a layer can turn that left no trace is allowed only when its target was held at that moment, by a key that
        // was turned into it (and not yet up) or by the target typed itself, or by an earlier press of the same key.
        for id in plainPending {
            let parts = id.split(separator: "/")
            guard let code = UInt16(parts[1]), let time = Double(parts[0]), Self.layerSources.contains(code) else { continue }
            let covered = pressLog.contains { other in
                guard other.down < time || other.down == time, other.up == nil || other.up! >= time else { return false }
                let otherID = "\(other.down)/\(other.code)/down"
                if other.code == code { return other.down < time && claimedMapped.contains(otherID) }
                guard let targets = Optional(everTargets.filter { $0.value.contains(code) }.keys) else { return false }
                if claimedMapped.contains(otherID) { return targets.contains { everTargets[$0]?.contains(other.code) == true } }
                return targets.contains(other.code) && typedAsItself.contains(otherID) || (targets.contains(other.code) && arrival.contains(otherID) && [123, 125].contains(other.code))
            }
            if !covered { failures.append("a key of no recognizer was lost: the press at \(time) of \(code) never reached the world") }
        }
        if plainPending.contains(where: { !Self.layerSources.contains(UInt16($0.split(separator: "/")[1]) ?? 0) }) {
            failures.append("a key of no recognizer was lost: \(plainPending.count) press(es) never reached the world")
        }
        if arbiter.waitingCount != 0 { failures.append("a key still waits after everything was let go and time passed") }
        if !arbiter.heldCodes.isEmpty { failures.append("a synthetic key is held at the end: \(arbiter.heldCodes)") }
        if !arbiter.heldModifierFlags.isEmpty { failures.append("modifiers are still added to keys at the end") }
        if !world.kindViolations.isEmpty { failures.append("a modifier came out as a key or the other way: \(world.kindViolations)") }
        if !world.down.isEmpty { failures.append("keys left down in the world: \(world.down.sorted())") }
        if worstWait > cap + 1e-6 { failures.append("a key waited \(worstWait) s, over the \(cap) s cap") }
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

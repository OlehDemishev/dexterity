import Foundation
@testable import DexterityCore

/// Recognizers for the tests of the key engine (ADR-0048). They are made up for the tests: no user-facing trigger exists
/// yet (#105, #106). Key codes here are arbitrary numbers, not real typing.
enum KeyTest {
    static let tapKey: UInt16 = 100
    static let doubleKey: UInt16 = 101
    static let escape: UInt16 = 53
    static let command: UInt16 = 55
    static let zed: UInt16 = 6
    /// Flags of a Command key change that puts the left Command down (the device bit says which key).
    static let commandDown: KeyFlags = [.command, KeyFlags(rawValue: 0x8)]

    /// "A key tapped alone vs held with another key": `tapKey` pressed and let go alone gives Escape; with another key
    /// pressed while it is down it becomes Command (held until it comes up); alone for longer than `maxWait` it is typed.
    struct TapOrHold: KeyRecognizer {
        var id: String { "test-tap-or-hold" }
        var maxWait: TimeInterval = 0.2

        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == KeyTest.tapKey, first.isDown == true else { return .no }
            var tapUp: Int?
            for (index, event) in window.enumerated().dropFirst() {
                if event.code == KeyTest.tapKey, event.isDown == false {
                    tapUp = index
                    continue
                }
                if event.isDown == true {
                    if tapUp != nil { return .no }
                    return .matched(KeyMatch(
                        consumed: 1,
                        output: [KeyEvent(code: KeyTest.command, kind: .flagsChanged, flags: KeyTest.commandDown, time: event.time)],
                        release: [KeyEvent(code: KeyTest.command, kind: .flagsChanged, flags: [], time: event.time)]))
                }
            }
            if let tapUp {
                // Everything up to the tap key's up is taken (ups of earlier keys in between go on, the arbiter sees to it).
                let time = window[tapUp].time
                return .matched(KeyMatch(consumed: tapUp + 1, output: [.down(KeyTest.escape, at: time), .up(KeyTest.escape, at: time)]))
            }
            return .maybe
        }
    }

    /// A key pressed twice quickly gives Z; anything else in between, or too slow, and it is typed.
    struct DoublePress: KeyRecognizer {
        var id: String { "test-double-press" }
        var maxWait: TimeInterval = 0.3

        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            guard let first = window.first, first.code == KeyTest.doubleKey, first.isDown == true else { return .no }
            let shape: [Bool] = [true, false, true]
            for (index, event) in window.prefix(3).enumerated() {
                if event.code != KeyTest.doubleKey || event.isDown != shape[index] { return .no }
            }
            if window.count >= 3 {
                let time = window[2].time
                return .matched(KeyMatch(consumed: 3, output: [.down(KeyTest.zed, at: time), .up(KeyTest.zed, at: time)]))
            }
            return .maybe
        }
    }

    /// A made-up recognizer that waits a long time, to see the cap.
    struct Patient: KeyRecognizer {
        var id: String { "test-patient" }
        var maxWait: TimeInterval = 5
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            window.first?.code == 102 ? .maybe : .no
        }
    }

    /// A recognizer that answers nonsense, to see the arbiter fail open.
    struct Nonsense: KeyRecognizer {
        var id: String { "test-nonsense" }
        var maxWait: TimeInterval = 0.2
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            window.first?.code == 103 ? .matched(KeyMatch(consumed: 99, output: [])) : .no
        }
    }

    /// A recognizer that says `.maybe` for anything that starts with its key, and never matches: a "chord"-like one with a short
    /// time that shares a key with a longer one.
    struct ShortChord: KeyRecognizer {
        var id: String { "test-short-chord" }
        var maxWait: TimeInterval = 0.05
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict {
            window.first?.code == KeyTest.tapKey ? .maybe : .no
        }
    }

    /// Says whatever the closure says, with its own time.
    struct Scripted: KeyRecognizer {
        var id: String
        var maxWait: TimeInterval
        var verdict: @Sendable ([KeyEvent]) -> KeyVerdict
        func evaluate(_ window: [KeyEvent]) -> KeyVerdict { verdict(window) }
    }

    /// Hyper on a made-up key (79 is F18 in real life, but nothing here is a real key press) and a Super on 105.
    static let hyperKey: UInt16 = 79
    static let superKey: UInt16 = 105
    static func hyper(tap: HeldModifiersRecognizer.Tap, holdTime: TimeInterval = 0.5) -> HeldModifiersRecognizer {
        HeldModifiersRecognizer(code: hyperKey, modifiers: [.ctrl, .opt, .shift, .cmd], tap: tap, holdTime: holdTime)
    }
    static func superKey(tap: HeldModifiersRecognizer.Tap, holdTime: TimeInterval = 0.5) -> HeldModifiersRecognizer {
        HeldModifiersRecognizer(code: superKey, modifiers: [.ctrl, .cmd], tap: tap, holdTime: holdTime)
    }

    static func arbiter() -> KeyArbiter {
        KeyArbiter(recognizers: [TapOrHold(), DoublePress()])
    }
}

/// A made-up world that the decisions are applied to: which keys are down in it, in what order things reached it.
struct KeyWorld {
    private(set) var down: Set<UInt16> = []
    private(set) var log: [KeyEvent] = []
    /// Events whose kind does not fit their key: a modifier key as a plain down or up, or another key as a modifier change.
    private(set) var kindViolations: [String] = []

    mutating func receive(_ events: [KeyEvent]) {
        for event in events {
            let isModifier = KeyFlags.deviceBit(forModifierCode: event.code) != nil
            if isModifier != (event.kind == .flagsChanged) { kindViolations.append("key \(event.code) as \(event.kind)") }
            log.append(event)
            switch event.isDown {
            case true?: down.insert(event.code)
            case false?: down.remove(event.code)
            case nil: break
            }
        }
    }

    /// Applies what the tap does with `event`.
    mutating func apply(_ decision: KeyDecision, to event: KeyEvent) {
        switch decision {
        case .pass: receive([event])
        case .swallow: break
        case .replace(let events): receive(events)
        case .passAfter(let events, let flags):
            receive(events)
            var carried = event
            carried.flags.formUnion(flags)
            receive([carried])
        }
    }
}

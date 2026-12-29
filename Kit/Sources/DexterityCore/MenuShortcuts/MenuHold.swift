import Foundation

/// When the list of menu shortcuts opens and closes (#113, ADR-0057 points 2 to 4 and 7). Pure: it is given events and times and
/// reads no clock. It only looks: no event is changed, held back or made by it. It remembers which ordinary keys are down, by
/// code and in memory only.

/// What the caller does.
public enum MenuHoldEffect: Equatable, Sendable {
    /// Read the menus of the app in front now; what comes of it belongs to `generation`.
    case read(generation: Int, byHold: Bool)
    /// The list is to be on screen, as soon as what was read is there.
    case open(generation: Int)
    /// Stop reading and take the list away.
    case close
}

/// What the caller knows when the timer fires.
public struct MenuHoldSurroundings {
    /// Seconds since the last click, scroll, drag or key press from the keyboard; 0 while a button is down; nil: not known.
    public var secondsSinceActivity: TimeInterval?
    public var secureInput: Bool
    public var isKeyDown: (UInt16) -> Bool

    public init(secondsSinceActivity: TimeInterval?, secureInput: Bool = false, isKeyDown: @escaping (UInt16) -> Bool = { _ in true }) {
        self.secondsSinceActivity = secondsSinceActivity
        self.secureInput = secureInput
        self.isKeyDown = isKeyDown
    }
}

public struct MenuHoldMachine {
    /// How often a list on screen looks for a click, a scroll, Secure Input and a Command key that went up unseen.
    public static let watchInterval: TimeInterval = 0.1
    /// Activity this close before the Command key went down still counts as after it.
    static let pointerMargin: TimeInterval = 0.05
    /// A key seen going down within this time and not up is held: Command is then not alone (as for a modifier tapped alone).
    static let heldKeyMemory: TimeInterval = 2
    /// Opened by a rule, the list waits until the mouse has been quiet this long before a click closes it: the click or swipe
    /// that opened it is not over at once.
    static let quietBeforeWatching: TimeInterval = 0.1
    /// An action that arrives this soon after a key closed the list it opened is that key: the list stays closed.
    public static let sameTrigger: TimeInterval = 0.3

    private enum Phase: Equatable {
        case idle
        /// Command is held alone.
        case holding(downAt: TimeInterval, reading: Bool)
        /// Held Command opened it.
        case held(openedAt: TimeInterval, nextLook: TimeInterval)
        /// An action opened it. `since`: a click or scroll after this closes it (nil: the mouse was not quiet yet).
        case stays(since: TimeInterval?, nextLook: TimeInterval)
        /// Command was used for something else: nothing opens until it is pressed again.
        case spoiled
    }

    public private(set) var settings: MenuShortcutsSettings
    private var phase = Phase.idle
    public private(set) var generation = 0
    private var keysDown: [UInt16: TimeInterval] = [:]
    private var closedByKeyAt: TimeInterval?

    /// `generation`: where the count of openings goes on.
    public init(settings: MenuShortcutsSettings = MenuShortcutsSettings(), generation: Int = 0) {
        self.settings = settings
        self.generation = generation
    }

    /// The keys `tick` will ask about: the Command keys that count and those believed to be down.
    public var codesToAsk: Set<UInt16> { Set(settings.side.keyCodes).union(keysDown.keys) }

    /// Whether the list is, or is about to be, on screen.
    public var isOpen: Bool {
        switch phase {
        case .held, .stays: return true
        case .idle, .holding, .spoiled: return false
        }
    }

    /// Whether nothing of it is under way and no timer is wanted.
    public var isAtRest: Bool { deadline == nil }

    /// When `tick` is next wanted.
    public var deadline: TimeInterval? {
        switch phase {
        case .holding(let downAt, let reading):
            return downAt + settings.holdSeconds * (reading ? 1 : 0.5)
        case .held(_, let next), .stays(_, let next):
            return next
        case .idle, .spoiled:
            return nil
        }
    }

    /// Every event of the keyboard as it arrives.
    public mutating func see(_ event: KeyEvent) -> [MenuHoldEffect] {
        if event.kind != .flagsChanged { keysDown[event.code] = event.kind == .down ? event.time : nil }
        if case .stays = phase {
            // Opened by a rule: a key press closes it. A modifier alone is on the way to the trigger's own keys.
            guard event.kind == .down, !event.isRepeat else { return [] }
            closedByKeyAt = event.time
            return finish(.idle)
        }
        if event.kind != .flagsChanged { return spoil() }
        if isCommandAlone(event) {
            var effects = end()
            guard !keysDown.values.contains(where: { event.time - $0 < Self.heldKeyMemory }) else {
                phase = .spoiled
                return effects
            }
            phase = .holding(downAt: event.time, reading: false)
            return effects
        }
        // Any other modifier change. With no Command left the next press starts afresh.
        if !event.flags.contains(.command) {
            return finish(.idle)
        }
        return spoil()
    }

    /// The timer.
    public mutating func tick(now: TimeInterval, _ surroundings: MenuHoldSurroundings) -> [MenuHoldEffect] {
        guard let deadline, now + 1e-9 >= deadline else { return [] }
        switch phase {
        case .holding(let downAt, let reading):
            guard !surroundings.secureInput, quietSince(downAt, now: now, surroundings.secondsSinceActivity),
                  settings.side.keyCodes.contains(where: surroundings.isKeyDown) else { return spoil() }
            for code in Array(keysDown.keys) {
                guard !surroundings.isKeyDown(code) else { return spoil() }
                keysDown[code] = nil
            }
            var effects: [MenuHoldEffect] = []
            if !reading {
                generation += 1
                effects.append(.read(generation: generation, byHold: true))
            }
            if now + 1e-9 >= downAt + settings.holdSeconds {
                phase = .held(openedAt: now, nextLook: now + Self.watchInterval)
                effects.append(.open(generation: generation))
            } else {
                phase = .holding(downAt: downAt, reading: true)
            }
            return effects
        case .held(let openedAt, _):
            guard !surroundings.secureInput, quietSince(openedAt, now: now, surroundings.secondsSinceActivity),
                  settings.side.keyCodes.contains(where: surroundings.isKeyDown) else { return finish(.spoiled) }
            phase = .held(openedAt: openedAt, nextLook: now + Self.watchInterval)
            return []
        case .stays(let since, _):
            guard !surroundings.secureInput, let quiet = surroundings.secondsSinceActivity, quiet.isFinite else {
                return finish(.idle)
            }
            if let since {
                guard now - quiet <= since else { return finish(.idle) }
                phase = .stays(since: since, nextLook: now + Self.watchInterval)
            } else {
                phase = .stays(since: quiet > Self.quietBeforeWatching ? now : nil, nextLook: now + Self.watchInterval)
            }
            return []
        case .idle, .spoiled:
            return []
        }
    }

    /// The action "Show menu shortcuts": it closes a list that is open, else opens one that stays.
    public mutating func action(now: TimeInterval) -> [MenuHoldEffect] {
        if let closedByKeyAt, now - closedByKeyAt < Self.sameTrigger {
            self.closedByKeyAt = nil
            return []
        }
        if isOpen { return finish(.idle) }
        var effects = end()
        generation += 1
        phase = .stays(since: nil, nextLook: now + Self.watchInterval)
        effects += [.read(generation: generation, byHold: false), .open(generation: generation)]
        return effects
    }

    /// Every end from outside. A Command key still held does nothing more until it is pressed again. Safe at any time.
    public mutating func end() -> [MenuHoldEffect] {
        switch phase {
        case .idle: return []
        case .holding, .held, .spoiled: return finish(.spoiled)
        case .stays: return finish(.idle)
        }
    }

    public mutating func change(_ settings: MenuShortcutsSettings) -> [MenuHoldEffect] {
        let effects = end()
        self.settings = settings
        return effects
    }

    /// Command was used for something else.
    private mutating func spoil() -> [MenuHoldEffect] {
        switch phase {
        case .idle, .spoiled, .stays: return []
        case .holding, .held: return finish(.spoiled)
        }
    }

    private mutating func finish(_ next: Phase) -> [MenuHoldEffect] {
        let wasUnderWay: Bool
        switch phase {
        case .holding(_, let reading): wasUnderWay = reading
        case .held, .stays: wasUnderWay = true
        case .idle, .spoiled: wasUnderWay = false
        }
        phase = next
        guard wasUnderWay else { return [] }
        generation += 1
        return [.close]
    }

    /// A Command key that counts went down, with no other modifier beside it. Caps Lock being on is no key held.
    private func isCommandAlone(_ event: KeyEvent) -> Bool {
        guard event.kind == .flagsChanged, settings.side.keyCodes.contains(event.code), event.isDown == true else { return false }
        var general = event.flags.intersection([.control, .option, .command, .shift, .function])
        general.subtract(.command)
        let twin: UInt16 = event.code == 55 ? 54 : 55
        let twinDown = KeyFlags.deviceBit(forModifierCode: twin).map { event.flags.rawValue & $0 != 0 } ?? false
        return general.isEmpty && !twinDown
    }

    /// No click, scroll or key since `start`, and no button down. Unknown means no.
    private func quietSince(_ start: TimeInterval, now: TimeInterval, _ quiet: TimeInterval?) -> Bool {
        guard let quiet, quiet.isFinite else { return false }
        return quiet > max(0, now - start) + Self.pointerMargin
    }
}

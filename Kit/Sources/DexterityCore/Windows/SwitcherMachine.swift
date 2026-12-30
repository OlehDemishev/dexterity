import Foundation

/// The shortcut of the window switcher (ADR-0066 point 4). ⌘Tab stays macOS's.
public enum SwitcherShortcut: String, Codable, CaseIterable, Sendable {
    case off, optionTab, optionGrave, controlOptionTab

    public var keyCode: UInt16 { self == .optionGrave ? 50 : 48 }

    public var modifiers: Set<KeyModifier> {
        switch self {
        case .off: return []
        case .optionTab, .optionGrave: return [.opt]
        case .controlOptionTab: return [.ctrl, .opt]
        }
    }

    public var label: String {
        switch self {
        case .off: return ""
        case .optionTab: return "⌥Tab"
        case .optionGrave: return "⌥`"
        case .controlOptionTab: return "⌃⌥Tab"
        }
    }
}

/// What the switcher's keys do. Pure: given one key event, whether it is kept from the apps and what happens.
///
/// It opens on the shortcut, goes on with more presses of its key (⇧ goes back) or the arrows, picks when the held keys are
/// let go and ends on Escape. A key that goes down without the held keys means a release was missed: it closes and the key
/// goes on. The release of a key whose press was kept is kept too.
public struct SwitcherMachine: Sendable {
    public enum Event: Sendable {
        case down(key: UInt16, held: Set<KeyModifier>, repeats: Bool)
        case up(key: UInt16)
        case modifiers(held: Set<KeyModifier>)
    }

    public enum Effect: Equatable, Sendable {
        case open(step: Int)
        case step(Int)
        case pick
        case cancel
    }

    public private(set) var isOpen = false
    private var shortcut = SwitcherShortcut.off
    private var taken: Set<UInt16> = []

    private static let escape: UInt16 = 53, left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126

    public init(shortcut: SwitcherShortcut = .off) {
        self.shortcut = shortcut
    }

    public mutating func setShortcut(_ next: SwitcherShortcut) -> Effect? {
        guard next != shortcut else { return nil }
        shortcut = next
        return end(.cancel)
    }

    /// Pause, sleep, Quit, a lost event: closes without picking.
    public mutating func end() -> Effect? { end(.cancel) }

    private mutating func end(_ effect: Effect) -> Effect? {
        guard isOpen else { return nil }
        isOpen = false
        return effect
    }

    /// `mayOpen` is false while paused, asleep, with an excluded app in front and so on.
    public mutating func handle(_ event: Event, mayOpen: Bool) -> (swallow: Bool, effect: Effect?) {
        let needed = shortcut.modifiers
        switch event {
        case .modifiers(let held):
            // Never kept: the apps saw the key go down.
            return (false, isOpen && !held.isSuperset(of: needed) ? end(.pick) : nil)
        case .up(let key):
            return (taken.remove(key) != nil, nil)
        case .down(let key, let held, let repeats):
            if isOpen {
                guard held.isSuperset(of: needed) else { return (false, end(.cancel)) }
                taken.insert(key)
                switch key {
                case shortcut.keyCode: return (true, .step(held.contains(.shift) ? -1 : 1))
                case Self.right, Self.down: return (true, .step(1))
                case Self.left, Self.up: return (true, .step(-1))
                case Self.escape: return (true, end(.cancel))
                default: return (true, nil)
                }
            }
            guard shortcut != .off, mayOpen, !repeats, key == shortcut.keyCode, held.subtracting([.shift]) == needed else {
                return (false, nil)
            }
            isOpen = true
            taken.insert(key)
            return (true, .open(step: held.contains(.shift) ? -1 : 1))
        }
    }
}

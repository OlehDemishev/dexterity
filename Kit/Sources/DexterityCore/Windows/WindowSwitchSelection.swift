import CoreGraphics
import Foundation

/// One window of the list a window switch shows (#88, ADR-0044). The title is private: it goes to the panel and
/// nowhere else, so it is never logged, stored, recorded or put in a problem report. `description` leaves it out, so
/// even a careless `dexLog("\(entry)")` cannot write it.
public struct WindowSwitchEntry: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The window's number in the window server (`kCGWindowNumber`).
    public var windowNumber: UInt32
    public var pid: Int32
    /// The app's name, for the panel (and as the title of a window that has none).
    public var appName: String
    public var bundleID: String?
    /// The window's title; empty if the app gives none.
    public var title: String
    /// Where the window is, in the coordinates of the window server (top left origin), to find it again.
    public var frame: CGRect

    public init(windowNumber: UInt32, pid: Int32, appName: String, bundleID: String? = nil, title: String = "",
                frame: CGRect = .zero) {
        self.windowNumber = windowNumber
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.frame = frame
    }

    /// What the panel shows: the title, or the app's name when there is none.
    public var displayTitle: String { title.isEmpty ? appName : title }

    public var description: String { "window \(windowNumber)" }
    public var debugDescription: String { description }
}

/// Why switching apps did not begin (#90): nothing was pressed, and the panel says why in one plain sentence. Every one
/// of them is a case where the Command key could not be held or could not be made sure to be let go.
public enum AppSwitchRefusal: String, Equatable, Sendable, CaseIterable {
    /// The user holds Shift, Control, Option or Command.
    case modifierHeld
    /// Secure Input is on: macOS hides the keys from Dexterity, so a typed key could not cancel the switch.
    case secureInput
    /// Dexterity may not press keys.
    case accessibility
    /// The keyboard module is off: its key tap is what cancels the switch when the user types.
    case keyTapOff
    /// The marker that lets Dexterity let go of Command after a crash could not be written.
    case cannotProtect

    public var message: String {
        switch self {
        case .modifierHeld: return Loc.string("Let go of Shift, Control, Option and Command to switch apps.", comment: "Shown in a small panel when a gesture that switches apps with the macOS app switcher cannot begin because a modifier key is held. Use the macOS names of the keys.")
        case .secureInput: return Loc.string("Switching apps is off while Secure Input is on, for example in a password field.", comment: "Shown in a small panel when a gesture that switches apps with the macOS app switcher cannot begin because macOS has Secure Input on, which hides typed keys from other apps. Secure Input is the macOS term.")
        case .accessibility: return Loc.format("Dexterity needs the “%@” permission to switch apps.", AccessibilityPane.current.name, comment: "Shown in a small panel when a gesture that switches apps with the macOS app switcher cannot begin because Dexterity may not press keys. %@ is the name of the pane in System Settings → Privacy & Security.")
        case .keyTapOff: return Loc.string("Switching apps needs the Keyboard module to be on.", comment: "Shown in a small panel when a gesture that switches apps with the macOS app switcher cannot begin because the Keyboard module (its switch is in the Overview) is off.")
        case .cannotProtect: return Loc.string("Dexterity cannot make sure the Command key is let go again, so it does not switch apps.", comment: "Shown in a small panel when a gesture that switches apps cannot begin because Dexterity could not write the small file that lets it release the Command key (⌘) after a crash. Use the macOS name of the Command key.")
        }
    }
}

/// What the panel shows (#88). The engine publishes the newest state to main; the app draws it. `closed` is the
/// state of every end.
public enum WindowSwitchPanelState: Equatable, Sendable {
    case closed
    /// The list is ready: the windows front to back, which one is selected, and the axis the panel lies along.
    case open(windows: [WindowSwitchEntry], selected: Int, axis: SlideAxis)
    /// Dexterity may not use Accessibility: it says so and nothing is picked.
    case needsAccessibility(axis: SlideAxis)
    /// Switching apps with the macOS switcher (#90) did not begin; nothing was pressed. Otherwise Dexterity draws no
    /// panel for it: macOS shows its own.
    case cannotSwitchApps(AppSwitchRefusal, axis: SlideAxis)

    public var isOpen: Bool { self != .closed }

    /// "Dexterity needs the “Accessibility” permission to switch windows.", with the pane's name on this macOS.
    public static var accessibilityMessage: String {
        Loc.format("Dexterity needs the “%@” permission to switch windows.", AccessibilityPane.current.name, comment: "Shown in the window switcher's panel when Dexterity may not use Accessibility, so it cannot list or raise windows. %@ is the name of the pane in System Settings → Privacy & Security.")
    }

    /// For VoiceOver: what the panel is and which window is selected.
    public var accessibilityLabel: String {
        switch self {
        case .closed: return ""
        case .needsAccessibility: return Self.accessibilityMessage
        case .cannotSwitchApps(let refusal, _): return refusal.message
        case .open(let windows, let selected, _):
            guard windows.indices.contains(selected) else {
                return Loc.string("No windows to switch to", comment: "Shown in the window switcher's panel when there is no other window to switch to, and read by VoiceOver.")
            }
            return Loc.format("Window %1$lld of %2$lld: %3$@", selected + 1, windows.count, windows[selected].displayTitle, comment: "Read by VoiceOver in the window switcher's panel: the selected window's place in the list, then its title. %1$lld is its number, %2$lld the number of windows, %3$@ the window's title (or the app's name).")
        }
    }
}

/// Which window a window switch has selected, as the fingers go on (#88, ADR-0044). Pure: the slider feeds it the
/// slide's progress and the clock; it keeps no window, only numbers.
///
/// - One step per 1/8 of the full range, counted from where the last was counted, as the brightness keys count
///   (`KeyStepper`): turning back steps back at once, a trembling finger steps once. More is forward in the list.
/// - The front window, number 0, is selected at the start. Steps stop at both ends of the list: no wrap.
/// - The list is made off the input thread and may come later than the first steps: until it is there, the steps are
///   kept (with their time) and walked through the list when it comes, so none is lost.
public struct WindowSwitchSelection: Sendable {
    /// One step per this part of the full range.
    public static let stepsPerRange = 8
    /// `pick: rest`: the selection must not have changed for this long before the lift.
    public static let restTime: TimeInterval = 0.3
    /// A list that is ready later than this after the lift is too late: nothing is picked (a late switch the user no
    /// longer expects is worse than none).
    public static let lateAfterLift: TimeInterval = 1.0

    public let pick: WindowSwitchPick
    private var stepper = KeyStepper(stepsPerRange: WindowSwitchSelection.stepsPerRange)

    /// The selected window; 0 is the front one. Meaningful only once `count` is known.
    public private(set) var selected = 0
    /// The number of windows once the list is ready; nil before.
    public private(set) var count: Int?
    /// When the selection last changed (or the slide began).
    public private(set) var changedAt: TimeInterval

    private struct Step {
        var steps: Int
        var time: TimeInterval
    }
    /// Steps counted before the list was ready.
    private var backlog: [Step] = []

    /// `capacity`: room for the steps before the list is ready, reserved now so a frame never allocates.
    public init(pick: WindowSwitchPick, began: TimeInterval, backlogCapacity: Int = 64) {
        self.pick = pick
        changedAt = began
        backlog.reserveCapacity(backlogCapacity)
    }

    public var isReady: Bool { count != nil }

    /// A frame of the slide: `progress` is the travel since the start (1 = the full range). True if the selected
    /// window changed (and the list is ready), so the panel needs to show it.
    @discardableResult
    public mutating func move(to progress: Double, at time: TimeInterval) -> Bool {
        let steps = stepper.move(to: progress)
        guard steps != 0 else { return false }
        guard let count else {
            backlog.append(Step(steps: steps, time: time))
            return false
        }
        return walk(steps, in: count, at: time)
    }

    /// The list is ready with `count` windows: the steps counted so far are walked through it, each stopping at the
    /// ends. True if the selection is not the front window now.
    @discardableResult
    public mutating func listReady(count: Int) -> Bool {
        guard self.count == nil else { return selected != 0 }
        self.count = count
        selected = 0
        for step in backlog { _ = walk(step.steps, in: count, at: step.time) }
        backlog = []
        return selected != 0
    }

    private mutating func walk(_ steps: Int, in count: Int, at time: TimeInterval) -> Bool {
        guard count > 0 else { return false }
        let new = min(max(selected + steps, 0), count - 1)
        guard new != selected else { return false }
        selected = new
        changedAt = time
        return true
    }

    /// What lifting the fingers at `time` means, with the list ready.
    public enum Outcome: Equatable, Sendable {
        /// Raise this window.
        case pick(Int)
        /// Nothing changes: the front window was selected, or there is nothing to pick.
        case stay
        /// The rule asks for a rest and the fingers did not rest.
        case cancel
    }

    public func outcome(liftedAt time: TimeInterval) -> Outcome {
        guard let count, count > 0, selected > 0, selected < count else { return .stay }
        // A hair of slack: 0.3 s after, as the clock counts it, is 0.3 s.
        if pick == .rest, time - changedAt < Self.restTime - 1e-9 { return .cancel }
        return .pick(selected)
    }
}

/// How long the row or column of the panel's cells is: what the panel's scroll view must be given, so that every
/// cell fits (#88). `cell` is the cell's real length, its own padding included.
public enum WindowSwitchLayout {
    public static func length(count: Int, cell: Double, spacing: Double, edge: Double) -> Double {
        guard count > 0 else { return 2 * edge }
        return Double(count) * cell + Double(count - 1) * spacing + 2 * edge
    }
}

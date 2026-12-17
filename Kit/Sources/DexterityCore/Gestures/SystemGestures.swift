import Foundation

// System gesture conflicts (#7).
//
// macOS handles its own trackpad gestures and nobody can intercept them: if a rule uses the same gesture
// as Mission Control, both happen. We cannot fix that, so the rule editor warns. This file is the pure
// part: preference values in, system gestures with the triggers they use out. Reading the preferences
// is the engine's job (`SystemPreferencesReading`); nothing here touches `defaults` or AppKit.
//
// ## Where the keys come from
//
// "Confirmed" = the key exists with this kind of value in the domain on the Mac mini M4, macOS 27.2.1
// (build 26B131), read with `defaults read` on 2026-12-17. Seeing a key does not tell what each value
// means: the meanings and the defaults below come from general knowledge (Apple's Trackpad settings and
// the widely used `defaults` recipes), not from toggling settings on that Mac. Only one value was seen
// in action there: TrackpadThreeFingerVertSwipeGesture = 2 while a 3-finger swipe up opened Mission
// Control.
//
// Trackpad domains (`com.apple.AppleMultitouchTrackpad`, built in, and
// `com.apple.driver.AppleBluetoothMultitouch.trackpad`, Magic Trackpad); all keys confirmed in both:
//
// | Key                                    | Values (general knowledge)                 | Default |
// |----------------------------------------|--------------------------------------------|---------|
// | TrackpadThreeFingerVertSwipeGesture    | 0 off, 2 Mission Control / App Exposé      | 2       |
// | TrackpadFourFingerVertSwipeGesture     | 0 off, 2 Mission Control / App Exposé      | 2       |
// | TrackpadThreeFingerHorizSwipeGesture   | 0 off, 1 swipe between pages, 2 spaces     | 2       |
// | TrackpadFourFingerHorizSwipeGesture    | 0 off, 2 swipe between full-screen apps    | 2       |
// | TrackpadFourFingerPinchGesture         | 0 off, 2 Apps (in) / Show Desktop (out)    | 2       |
// | TrackpadFiveFingerPinchGesture         | 0 off, 2 Apps (in) / Show Desktop (out)    | 2       |
// | TrackpadThreeFingerTapGesture          | 0 off, 2 Look up                           | 0       |
// | TrackpadThreeFingerDrag                | 0 off, 1 three-finger drag                 | 0       |
// | TrackpadRightClick                     | 0 off, 1 two-finger secondary click        | 1       |
// | Clicking                               | 0 off, 1 tap to click                      | 0       |
// | TrackpadPinch                          | 0 off, 1 zoom in or out                    | 1       |
//
// `com.apple.dock` (none of these keys exist on that Mac, so it uses the defaults; general knowledge):
//
// | Key                               | Values      | Default                                     |
// |-----------------------------------|-------------|---------------------------------------------|
// | showMissionControlGestureEnabled  | 0 off, 1 on | 1                                           |
// | showAppExposeGestureEnabled       | 0 off, 1 on | 0 (App Exposé is off on a new Mac)          |
// | showLaunchpadGestureEnabled       | 0 off, 1 on | 1                                           |
// | showDesktopGestureEnabled         | 0 off, 1 on | 1                                           |
//
// Not mapped, because no trigger of ours can be the same gesture: swipe between pages with two fingers
// (NSGlobalDomain `AppleEnableSwipeNavigateWithScrolls`, confirmed), Notification Center
// (`TrackpadTwoFingerFromRightEdgeSwipeGesture`, confirmed: an edge swipe), smart zoom
// (`TrackpadTwoFingerDoubleTapGesture`, confirmed: a double tap), Look up by force click
// (`com.apple.trackpad.forceClick`, confirmed), rotate (`TrackpadRotate`), corner secondary click
// (`TrackpadCornerSecondaryClick`: a one-finger click). We have no 2-finger swipe, edge, double tap,
// force click, rotation or one-finger trigger.
//
// Rules of the mapping:
// - A missing key means the macOS default above.
// - Three-finger drag takes the three-finger swipes over, so with it on, a missing three-finger swipe key
//   means off. A swipe key that is stored still counts.
// - A value we do not know (another number, a string) means "no gesture": never a crash, never a guess.
// - A trackpad domain with none of our keys is a trackpad never set up on this Mac and is skipped. If
//   both are like that, the defaults apply once.
// - Two trackpad domains: we cannot tell which device uses which, so a gesture counts if either domain
//   turns it on. macOS usually writes the same values to both. If it ever updates only one, a warning may
//   stay after the gesture is turned off.

/// One preference value as read from `defaults`.
public enum PreferenceValue: Hashable, Sendable {
    /// A number or a boolean (stored as 0 or 1), or a string holding a whole number.
    case number(Int)
    /// Anything else. Treated as unknown.
    case other
}

/// The preferences the mapping needs, already read. Holds only the keys in `SystemGestureMap.*Keys`.
public struct TrackpadPreferences: Hashable, Sendable {
    /// `com.apple.AppleMultitouchTrackpad`; nil if the domain does not exist.
    public var builtIn: [String: PreferenceValue]?
    /// `com.apple.driver.AppleBluetoothMultitouch.trackpad`; nil if the domain does not exist.
    public var bluetooth: [String: PreferenceValue]?
    /// `com.apple.dock`.
    public var dock: [String: PreferenceValue]

    public init(
        builtIn: [String: PreferenceValue]? = nil,
        bluetooth: [String: PreferenceValue]? = nil,
        dock: [String: PreferenceValue] = [:]
    ) {
        self.builtIn = builtIn
        self.bluetooth = bluetooth
        self.dock = dock
    }
}

/// A macOS trackpad gesture that one of our triggers can collide with.
public enum SystemGesture: String, Codable, CaseIterable, Hashable, Sendable {
    case missionControl
    case appExpose
    case switchSpaces
    case pageSwipe
    case apps
    case showDesktop
    case lookUp
    case threeFingerDrag
    case secondaryClick
    case zoom

    /// The name in Trackpad settings.
    public var title: String {
        switch self {
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Exposé"
        case .switchSpaces: return "Swipe between full-screen apps"
        case .pageSwipe: return "Swipe between pages"
        case .apps: return "Apps (Launchpad)"
        case .showDesktop: return "Show Desktop"
        case .lookUp: return "Look up"
        case .threeFingerDrag: return "Three-finger drag"
        case .secondaryClick: return "Secondary click"
        case .zoom: return "Zoom in or out"
        }
    }

    /// Three-finger drag lives in Accessibility, every other gesture in Trackpad settings.
    public var settingsPane: SystemSettingsPane {
        self == .threeFingerDrag ? .accessibility : .trackpad
    }

    /// What macOS does on the gesture, as a clause: "Mission Control opens".
    public var effect: String {
        switch self {
        case .missionControl: return "Mission Control opens"
        case .appExpose: return "App Exposé shows the app's windows"
        case .switchSpaces: return "macOS moves to the next desktop or full-screen app"
        case .pageSwipe: return "apps like Safari go back or forward a page"
        case .apps: return "Apps (Launchpad) opens"
        case .showDesktop: return "windows move aside to show the desktop"
        case .lookUp: return "macOS looks up the word under the pointer"
        case .threeFingerDrag: return "the pointer moves and may drag what is under it"
        case .secondaryClick: return "macOS right-clicks"
        case .zoom: return "the app under the pointer zooms"
        }
    }
}

/// The System Settings pane where a gesture can be turned off.
public enum SystemSettingsPane: Hashable, Sendable {
    case trackpad
    case accessibility

    public var buttonTitle: String {
        switch self {
        case .trackpad: return "Trackpad Settings…"
        case .accessibility: return "Accessibility Settings…"
        }
    }

    /// Where to look, for the button's tooltip.
    public var help: String {
        switch self {
        case .trackpad: return "Open System Settings → Trackpad to turn the macOS gesture off"
        case .accessibility: return "Open System Settings → Accessibility, then Pointer Control → Trackpad Options"
        }
    }

    public var urlString: String {
        switch self {
        case .trackpad: return "x-apple.systempreferences:com.apple.Trackpad-Settings.extension"
        case .accessibility: return "x-apple.systempreferences:com.apple.Accessibility-Settings.extension"
        }
    }
}

/// A system gesture and one trigger of ours it uses. Taps carry no zone: a system tap covers the whole
/// trackpad.
public struct SystemGestureUse: Codable, Hashable, Sendable {
    public var gesture: SystemGesture
    public var trigger: Trigger

    public init(_ gesture: SystemGesture, _ trigger: Trigger) {
        self.gesture = gesture
        self.trigger = trigger
    }
}

public enum SystemGestureMap {
    public static let builtInDomain = "com.apple.AppleMultitouchTrackpad"
    public static let bluetoothDomain = "com.apple.driver.AppleBluetoothMultitouch.trackpad"
    public static let dockDomain = "com.apple.dock"

    enum Key {
        static let threeVert = "TrackpadThreeFingerVertSwipeGesture"
        static let fourVert = "TrackpadFourFingerVertSwipeGesture"
        static let threeHoriz = "TrackpadThreeFingerHorizSwipeGesture"
        static let fourHoriz = "TrackpadFourFingerHorizSwipeGesture"
        static let fourPinch = "TrackpadFourFingerPinchGesture"
        static let fivePinch = "TrackpadFiveFingerPinchGesture"
        static let threeTap = "TrackpadThreeFingerTapGesture"
        static let threeDrag = "TrackpadThreeFingerDrag"
        static let rightClick = "TrackpadRightClick"
        static let tapToClick = "Clicking"
        static let pinch = "TrackpadPinch"

        static let missionControl = "showMissionControlGestureEnabled"
        static let appExpose = "showAppExposeGestureEnabled"
        static let launchpad = "showLaunchpadGestureEnabled"
        static let showDesktop = "showDesktopGestureEnabled"
    }

    /// macOS defaults for missing keys (see the table at the top of this file).
    static let trackpadDefaults: [String: Int] = [
        Key.threeVert: 2, Key.fourVert: 2, Key.threeHoriz: 2, Key.fourHoriz: 2,
        Key.fourPinch: 2, Key.fivePinch: 2, Key.threeTap: 0, Key.threeDrag: 0,
        Key.rightClick: 1, Key.tapToClick: 0, Key.pinch: 1
    ]
    static let dockDefaults: [String: Int] = [
        Key.missionControl: 1, Key.appExpose: 0, Key.launchpad: 1, Key.showDesktop: 1
    ]

    /// The keys to read from each trackpad domain. Nothing else is read.
    public static var trackpadKeys: [String] { trackpadDefaults.keys.sorted() }
    /// The keys to read from `com.apple.dock`.
    public static var dockKeys: [String] { dockDefaults.keys.sorted() }

    /// Every system gesture that is on, with the triggers it uses. Sorted, without duplicates.
    public static func uses(_ preferences: TrackpadPreferences) -> [SystemGestureUse] {
        var domains = [preferences.builtIn, preferences.bluetooth].compactMap { $0 }.filter(isSetUp)
        if domains.isEmpty { domains = [[:]] }
        let dock = Values(stored: preferences.dock, defaults: dockDefaults)
        var all = Set<SystemGestureUse>()
        for domain in domains {
            var defaults = trackpadDefaults
            if domain[Key.threeDrag] == .number(1) {
                defaults[Key.threeVert] = 0
                defaults[Key.threeHoriz] = 0
            }
            all.formUnion(uses(trackpad: Values(stored: domain, defaults: defaults), dock: dock))
        }
        return all.sorted { a, b in
            (a.gesture.rawValue, a.trigger.title) < (b.gesture.rawValue, b.trigger.title)
        }
    }

    /// The system gestures that use `trigger`, in `uses` order. Taps match in any zone; key combos never.
    public static func gestures(using trigger: Trigger, in uses: [SystemGestureUse]) -> [SystemGesture] {
        let plain = trigger.withoutZone
        var found: [SystemGesture] = []
        for use in uses where use.trigger == plain && !found.contains(use.gesture) {
            found.append(use.gesture)
        }
        return found
    }

    // MARK: - Mapping

    private static func isSetUp(_ domain: [String: PreferenceValue]) -> Bool {
        trackpadDefaults.keys.contains { domain[$0] != nil }
    }

    /// Stored values with defaults for missing keys. An unknown value reads as nil.
    private struct Values {
        var stored: [String: PreferenceValue]
        var defaults: [String: Int]

        func number(_ key: String) -> Int? {
            switch stored[key] {
            case nil: return defaults[key]
            case .number(let value)?: return value
            case .other?: return nil
            }
        }

        /// True only for exactly `value`: anything else, unknown included, is off.
        func `is`(_ key: String, _ value: Int) -> Bool { number(key) == value }
    }

    private static func uses(trackpad: Values, dock: Values) -> [SystemGestureUse] {
        var list: [SystemGestureUse] = []

        // Mission Control (up) and App Exposé (down).
        for (fingers, key) in [(3, Key.threeVert), (4, Key.fourVert)] where trackpad.is(key, 2) {
            if dock.is(Key.missionControl, 1) {
                list.append(SystemGestureUse(.missionControl, .trackpadSwipe(fingers: fingers, direction: .up)))
            }
            if dock.is(Key.appExpose, 1) {
                list.append(SystemGestureUse(.appExpose, .trackpadSwipe(fingers: fingers, direction: .down)))
            }
        }

        // Left and right: between full-screen apps (spaces), or with three fingers between pages.
        let sideways: [SwipeDirection] = [.left, .right]
        for (fingers, key) in [(3, Key.threeHoriz), (4, Key.fourHoriz)] {
            let gesture: SystemGesture?
            switch trackpad.number(key) {
            case 2?: gesture = .switchSpaces
            case 1? where fingers == 3: gesture = .pageSwipe
            default: gesture = nil
            }
            guard let gesture else { continue }
            for direction in sideways {
                list.append(SystemGestureUse(gesture, .trackpadSwipe(fingers: fingers, direction: direction)))
            }
        }

        // Pinch with thumb and three (or four) fingers: in opens Apps, out shows the desktop.
        for (fingers, key) in [(4, Key.fourPinch), (5, Key.fivePinch)] where trackpad.is(key, 2) {
            if dock.is(Key.launchpad, 1) {
                list.append(SystemGestureUse(.apps, .trackpadPinch(fingers: fingers, direction: .inward)))
            }
            if dock.is(Key.showDesktop, 1) {
                list.append(SystemGestureUse(.showDesktop, .trackpadPinch(fingers: fingers, direction: .outward)))
            }
        }

        // Two-finger pinch zooms in apps.
        if trackpad.is(Key.pinch, 1) {
            for direction in PinchDirection.allCases {
                list.append(SystemGestureUse(.zoom, .trackpadPinch(fingers: 2, direction: direction)))
            }
        }

        // Look up with a three-finger tap: anywhere on the trackpad.
        if trackpad.is(Key.threeTap, 2) {
            list.append(SystemGestureUse(.lookUp, .trackpadTap(fingers: 3)))
        }

        // A two-finger tap is a right click only with tap to click on; a physical click is not a tap.
        if trackpad.is(Key.rightClick, 1) && trackpad.is(Key.tapToClick, 1) {
            list.append(SystemGestureUse(.secondaryClick, .trackpadTap(fingers: 2)))
        }

        // Three-finger drag takes every three-finger movement.
        if trackpad.is(Key.threeDrag, 1) {
            for direction in SwipeDirection.allCases {
                list.append(SystemGestureUse(.threeFingerDrag, .trackpadSwipe(fingers: 3, direction: direction)))
            }
        }
        return list
    }
}

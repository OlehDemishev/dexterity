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
// | TrackpadTwoFingerDoubleTapGesture      | 0 off, 1 smart zoom                        | 1       |
// | TrackpadTwoFingerFromRightEdgeSwipeGesture | 0 off, 3 Notification Center (#58)     | 3       |
// | TrackpadRotate (not confirmed, #59)    | 0 off, 1 rotate with two fingers           | 1       |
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
// Taps (#55): a one-finger tap clicks with tap to click on (`Clicking`), and a one-finger double tap is
// then a double click; a two-finger tap is a secondary click with tap to click and `TrackpadRightClick` on;
// a two-finger double tap is smart zoom (`TrackpadTwoFingerDoubleTapGesture`, confirmed; its default of on
// is general knowledge); a three-finger tap is Look up with `TrackpadThreeFingerTapGesture` = 2.
//
// Clicks (#56): a two-finger click is a secondary click with `TrackpadRightClick` on (whether tap to click is
// on or not); a one-finger click in a bottom corner is one with `TrackpadCornerSecondaryClick` (1 bottom left,
// 2 bottom right, 0 off; confirmed as 0 on the Mac mini, the meanings are general knowledge); a one-finger
// Force Click is Look up with `com.apple.trackpad.forceClick` = 1 in NSGlobalDomain (confirmed 1; default on),
// unless "Force Click and haptic feedback" is off (`ForceSuppressed` = 1 in the trackpad domains, confirmed 0
// and seen as "ForceSuppressed"=No in the IORegistry): then no trackpad makes a Force Click at all
// (`forceClickSuppressed`, for `ForceClickAvailability`).
//
// Clicks without the button (#56): with tap to click (`Clicking` = 1), three-finger drag
// (`TrackpadThreeFingerDrag` = 1) or dragging (`Dragging` = 1, Accessibility → Pointer Control → Trackpad
// Options, with or without drag lock; general knowledge, 0 on the Mac mini) macOS makes button-downs from
// touches alone, while fingers are in contact. Whether they differ from a physical click is not measured, so
// with any of them on Dexterity never keeps a click back (`clicksWithoutTheButton`, ADR-0040).
//
// Swipes in from an edge (#58, ADR-0041) are made with two fingers, so two macOS gestures meet them:
// Notification Center, two fingers in from the right edge (`TrackpadTwoFingerFromRightEdgeSwipeGesture` in the
// trackpad domains, confirmed to exist; 3 on, 0 off, default on: general knowledge, not toggled on that Mac),
// and swipe between pages by scrolling left or right with two fingers (NSGlobalDomain
// `AppleEnableSwipeNavigateWithScrolls`, confirmed to exist; 1 on, 0 off, default on: general knowledge), which
// a swipe in from the left or right edge also is. Scrolling itself is no setting: a swipe in from the top or
// bottom edge scrolls the app under the pointer as any two-finger movement does; the ADR says so, the editor
// does not warn.
//
// Diagonal swipes (#58): macOS has none, it takes a diagonal of three or four fingers as its vertical or its
// horizontal swipe. A diagonal therefore meets the gestures of both straight directions it is made of
// (`gestures(using:in:)`); `uses` lists straight swipes only, as before.
//
// Rotate (#59, ADR-0042): macOS turns what the app under the pointer shows (a photo, a map) when two fingers
// turn, with `TrackpadRotate` = 1 in the trackpad domains (Trackpad → Scroll & Zoom → Rotate). The key, its
// values and its default of on are general knowledge (the widely used `defaults` recipes); unlike the keys in
// the table above it was not seen in the domains on that Mac. A two-finger rotation of ours (either way) meets
// it; macOS has no rotation with more fingers.
//
// Holds and taps beside resting fingers (#57, ADR-0043): macOS has no gesture of resting fingers. With tap to
// click on, the tapping finger of a tap beside resting fingers is also a tap to macOS, which clicks where the
// pointer is (ADR-0040 assumes the same for a tap while a thumb rests; not measured): every such trigger meets
// "Tap to click". A hold is not mapped: no setting makes resting fingers do anything. Three-finger drag starts a
// drag when three fingers move, not while they rest (general knowledge, not checked), so a three-finger hold
// does not meet it either.
//
// Not mapped, because no trigger of ours can be the same gesture: a plain two-finger swipe (that is a scroll;
// we have none).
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
    /// A string that is not a whole number, e.g. the type of a symbolic hotkey (#113).
    case text(String)
    /// A list or a dictionary with string keys (#113: `AppleSymbolicHotKeys`). The reader limits their depth and size.
    case array([PreferenceValue])
    case dictionary([String: PreferenceValue])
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
    /// NSGlobalDomain: only `SystemGestureMap.globalKeys` (#56).
    public var global: [String: PreferenceValue]

    public init(
        builtIn: [String: PreferenceValue]? = nil,
        bluetooth: [String: PreferenceValue]? = nil,
        dock: [String: PreferenceValue] = [:],
        global: [String: PreferenceValue] = [:]
    ) {
        self.builtIn = builtIn
        self.bluetooth = bluetooth
        self.dock = dock
        self.global = global
    }
}

/// A macOS setting with which a button-down can come from touches alone, without the button (#56).
public enum ButtonlessClickSetting: String, Codable, CaseIterable, Hashable, Sendable {
    case tapToClick
    case threeFingerDrag
    case dragging

    var key: String {
        switch self {
        case .tapToClick: return SystemGestureMap.Key.tapToClick
        case .threeFingerDrag: return SystemGestureMap.Key.threeDrag
        case .dragging: return SystemGestureMap.Key.dragging
        }
    }

    /// The name in System Settings.
    public var title: String {
        switch self {
        case .tapToClick: return SystemGesture.tapToClick.title
        case .threeFingerDrag: return SystemGesture.threeFingerDrag.title
        case .dragging: return Loc.string("Use trackpad for dragging", comment: "macOS setting in Accessibility → Pointer Control → Trackpad Options. Use the macOS name.")
        }
    }

    /// Where the setting is.
    public var settingsPane: SystemSettingsPane {
        self == .tapToClick ? .trackpad : .accessibility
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
    case tapToClick
    case smartZoom
    case notificationCenter
    case rotate

    /// The name in Trackpad settings.
    public var title: String {
        switch self {
        case .missionControl: return Loc.string("Mission Control", comment: "System command and macOS feature name. Use the name macOS uses in your language.")
        case .appExpose: return Loc.string("App Exposé", comment: "macOS trackpad gesture, as named in System Settings → Trackpad → More Gestures. Use the macOS name.")
        case .switchSpaces: return Loc.string("Swipe between full-screen apps", comment: "macOS trackpad gesture, as named in System Settings → Trackpad → More Gestures. Use the macOS name.")
        case .pageSwipe: return Loc.string("Swipe between pages", comment: "macOS trackpad gesture, as named in System Settings → Trackpad → More Gestures. Use the macOS name.")
        case .apps: return Loc.string("Apps (Launchpad)", comment: "macOS trackpad gesture “Apps” (formerly Launchpad), as named in System Settings → Trackpad → More Gestures.")
        case .showDesktop: return Loc.string("Show Desktop", comment: "macOS trackpad gesture, as named in System Settings → Trackpad → More Gestures. Use the macOS name.")
        case .lookUp: return Loc.string("Look up", comment: "macOS trackpad gesture “Look up & data detectors”, as named in System Settings → Trackpad.")
        case .threeFingerDrag: return Loc.string("Three-finger drag", comment: "macOS setting in Accessibility → Pointer Control → Trackpad Options. Use the macOS name.")
        case .secondaryClick: return Loc.string("Secondary click", comment: "macOS trackpad gesture, as named in System Settings → Trackpad. Use the macOS name.")
        case .zoom: return Loc.string("Zoom in or out", comment: "macOS trackpad gesture, as named in System Settings → Trackpad → Scroll & Zoom. Use the macOS name.")
        case .tapToClick: return Loc.string("Tap to click", comment: "macOS trackpad setting, as named in System Settings → Trackpad → Point & Click. Use the macOS name.")
        case .smartZoom: return Loc.string("Smart zoom", comment: "macOS trackpad gesture (double-tap with two fingers), as named in System Settings → Trackpad → Scroll & Zoom. Use the macOS name.")
        case .notificationCenter: return Loc.string("Notification Center", comment: "macOS trackpad gesture (swipe left from the right edge with two fingers), as named in System Settings → Trackpad → More Gestures. Use the macOS name.")
        case .rotate: return Loc.string("Rotate", comment: "macOS trackpad gesture (two fingers turn around each other), as named in System Settings → Trackpad → Scroll & Zoom. Use the macOS name. Also the title of the section of the trigger list that holds rotations.")
        }
    }

    /// Three-finger drag lives in Accessibility, every other gesture in Trackpad settings.
    public var settingsPane: SystemSettingsPane {
        self == .threeFingerDrag ? .accessibility : .trackpad
    }

    /// What macOS does on the gesture, as a clause: "Mission Control opens".
    public var effect: String {
        switch self {
        case .missionControl: return Loc.string("Mission Control opens", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .appExpose: return Loc.string("App Exposé shows the app's windows", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .switchSpaces: return Loc.string("macOS moves to the next desktop or full-screen app", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .pageSwipe: return Loc.string("apps like Safari go back or forward a page", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .apps: return Loc.string("Apps (Launchpad) opens", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .showDesktop: return Loc.string("windows move aside to show the desktop", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .lookUp: return Loc.string("macOS looks up the word under the pointer", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .threeFingerDrag: return Loc.string("the pointer moves and may drag what is under it", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .secondaryClick: return Loc.string("macOS right-clicks", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .zoom: return Loc.string("the app under the pointer zooms", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .tapToClick: return Loc.string("macOS clicks where the pointer is", comment: "What macOS does on its gesture (tap to click); a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .smartZoom: return Loc.string("the app under the pointer zooms in or back out", comment: "What macOS does on its gesture (smart zoom); a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .notificationCenter: return Loc.string("Notification Center opens", comment: "What macOS does on its gesture; a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        case .rotate: return Loc.string("the app under the pointer turns what it shows", comment: "What macOS does on its gesture (rotate with two fingers: a photo or a map turns); a clause inside the warning “Both will happen: %2$@, and this rule runs.”")
        }
    }
}

/// The System Settings pane where a gesture can be turned off.
public enum SystemSettingsPane: Hashable, Sendable {
    case trackpad
    case accessibility
    /// Where macOS's keyboard shortcuts are (#113).
    case keyboard

    public var buttonTitle: String {
        switch self {
        case .trackpad: return Loc.string("Trackpad Settings…", comment: "Button next to a warning: opens System Settings → Trackpad. Use the macOS name of the pane.")
        case .keyboard: return Loc.string("Keyboard Settings…", comment: "Button in the section Keyboard Shortcuts: opens System Settings → Keyboard. Use the macOS name of the pane.")
        case .accessibility: return Loc.string("Accessibility Settings…", comment: "Button next to a warning: opens System Settings → Accessibility. Use the macOS name of the pane.")
        }
    }

    /// Where to look, for the button's tooltip.
    public var help: String {
        switch self {
        case .trackpad: return Loc.string("Open System Settings → Trackpad to turn the macOS gesture off", comment: "Tooltip of the Trackpad Settings… button. Use the macOS names of System Settings and its panes.")
        case .keyboard: return Loc.string("Open System Settings → Keyboard, then Keyboard Shortcuts…", comment: "Tooltip of the Keyboard Settings… button. Use the macOS names of System Settings, Keyboard and the Keyboard Shortcuts… button.")
        case .accessibility: return Loc.string("Open System Settings → Accessibility, then Pointer Control → Trackpad Options", comment: "Tooltip of the Accessibility Settings… button. Use the macOS names of System Settings, Accessibility, Pointer Control and Trackpad Options.")
        }
    }

    public var urlString: String {
        switch self {
        case .trackpad: return "x-apple.systempreferences:com.apple.Trackpad-Settings.extension"
        case .accessibility: return "x-apple.systempreferences:com.apple.Accessibility-Settings.extension"
        case .keyboard: return "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        }
    }
}

/// A system gesture and one trigger of ours it uses. Taps and double taps carry no zone: a system tap
/// covers the whole trackpad. A click may carry a corner (#56: the corner secondary click).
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
    /// NSGlobalDomain (`SystemPreferencesReading` reads it as any application's preferences).
    public static let globalDomain = "NSGlobalDomain"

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
        static let dragging = "Dragging"
        static let pinch = "TrackpadPinch"
        static let smartZoom = "TrackpadTwoFingerDoubleTapGesture"
        static let cornerSecondaryClick = "TrackpadCornerSecondaryClick"
        static let forceSuppressed = "ForceSuppressed"
        static let forceClickLookUp = "com.apple.trackpad.forceClick"
        static let notificationCenter = "TrackpadTwoFingerFromRightEdgeSwipeGesture"
        static let twoFingerPageSwipe = "AppleEnableSwipeNavigateWithScrolls"
        static let rotate = "TrackpadRotate"

        static let missionControl = "showMissionControlGestureEnabled"
        static let appExpose = "showAppExposeGestureEnabled"
        static let launchpad = "showLaunchpadGestureEnabled"
        static let showDesktop = "showDesktopGestureEnabled"
    }

    /// macOS defaults for missing keys (see the table at the top of this file).
    static let trackpadDefaults: [String: Int] = [
        Key.threeVert: 2, Key.fourVert: 2, Key.threeHoriz: 2, Key.fourHoriz: 2,
        Key.fourPinch: 2, Key.fivePinch: 2, Key.threeTap: 0, Key.threeDrag: 0,
        Key.rightClick: 1, Key.tapToClick: 0, Key.pinch: 1, Key.smartZoom: 1,
        Key.cornerSecondaryClick: 0, Key.forceSuppressed: 0, Key.dragging: 0, Key.notificationCenter: 3,
        Key.rotate: 1
    ]
    static let dockDefaults: [String: Int] = [
        Key.missionControl: 1, Key.appExpose: 0, Key.launchpad: 1, Key.showDesktop: 1
    ]

    /// The keys to read from each trackpad domain. Nothing else is read.
    public static var trackpadKeys: [String] { trackpadDefaults.keys.sorted() }
    /// The keys to read from `com.apple.dock`.
    public static var dockKeys: [String] { dockDefaults.keys.sorted() }
    static let globalDefaults: [String: Int] = [Key.forceClickLookUp: 1, Key.twoFingerPageSwipe: 1]
    /// The keys to read from NSGlobalDomain.
    public static var globalKeys: [String] { globalDefaults.keys.sorted() }

    /// "Force Click and haptic feedback" is off (#56): true if every trackpad domain that was set up says so,
    /// false if one does not, nil if none was ever set up (a new Mac: on). Read-only, like everything here.
    public static func forceClickSuppressed(_ preferences: TrackpadPreferences) -> Bool? {
        let domains = [preferences.builtIn, preferences.bluetooth].compactMap { $0 }.filter(isSetUp)
        guard !domains.isEmpty else { return nil }
        return domains.allSatisfy { Values(stored: $0, defaults: trackpadDefaults).is(Key.forceSuppressed, 1) }
    }

    /// The settings that make macOS send a button-down from touches alone (#56) that are on in either trackpad
    /// domain, in `ButtonlessClickSetting` order. While any is on, a click is never kept back (ADR-0040).
    /// A missing key is the default (off); a value we do not know is off, like everywhere here.
    public static func clicksWithoutTheButton(_ preferences: TrackpadPreferences) -> [ButtonlessClickSetting] {
        let domains = [preferences.builtIn, preferences.bluetooth].compactMap { $0 }
            .map { Values(stored: $0, defaults: trackpadDefaults) }
        return ButtonlessClickSetting.allCases.filter { setting in
            domains.contains { $0.is(setting.key, 1) }
        }
    }

    /// Every system gesture that is on, with the triggers it uses. Sorted, without duplicates.
    public static func uses(_ preferences: TrackpadPreferences) -> [SystemGestureUse] {
        var domains = [preferences.builtIn, preferences.bluetooth].compactMap { $0 }.filter(isSetUp)
        if domains.isEmpty { domains = [[:]] }
        let dock = Values(stored: preferences.dock, defaults: dockDefaults)
        let global = Values(stored: preferences.global, defaults: globalDefaults)
        var all = Set<SystemGestureUse>()
        for domain in domains {
            var defaults = trackpadDefaults
            if domain[Key.threeDrag] == .number(1) {
                defaults[Key.threeVert] = 0
                defaults[Key.threeHoriz] = 0
            }
            all.formUnion(uses(trackpad: Values(stored: domain, defaults: defaults), dock: dock, global: global))
        }
        // English titles: the same order in every language.
        return Loc.inEnglish {
            all.sorted { a, b in
                (a.gesture.rawValue, a.trigger.title) < (b.gesture.rawValue, b.trigger.title)
            }
        }
    }

    /// The system gestures that use `trigger`, in `uses` order. A use without a zone matches the trigger in
    /// any zone; a use in a zone (the corner secondary click) matches a trigger that fires there: for that
    /// zone, or for one that holds it, or for the whole trackpad (`Trigger.matchChain`). Key combos never.
    ///
    /// A diagonal swipe (#58) also matches the uses of the straight swipes it is made of: macOS takes it as one
    /// of them. A slide (#84, ADR-0044) matches the uses of the swipes of its count in both directions of its axis:
    /// macOS takes the fingers whichever way they go along it.
    public static func gestures(using trigger: Trigger, in uses: [SystemGestureUse]) -> [SystemGesture] {
        var plain = [trigger.withoutZone]
        if case .trackpadSwipe(let fingers, let direction) = trigger, direction.isDiagonal {
            plain += direction.components.map { Trigger.trackpadSwipe(fingers: fingers, direction: $0) }
        }
        if case .trackpadSlide(let fingers, let axis) = trigger {
            plain += axis.directions.map { Trigger.trackpadSwipe(fingers: fingers, direction: $0) }
        }
        // A turn (#86) matches the uses of the rotations of its count, either way round: macOS Rotate turns the
        // picture whichever way the fingers go.
        if case .trackpadTurn(let fingers) = trigger {
            plain += RotateDirection.allCases.map { Trigger.trackpadRotate(fingers: fingers, direction: $0) }
        }
        // A spread (#91) matches the uses of the pinches of its count, in and out: macOS zooms, or opens Apps and
        // shows the desktop, whichever way the fingers go.
        if case .trackpadSpread(let fingers) = trigger {
            plain += PinchDirection.allCases.map { Trigger.trackpadPinch(fingers: fingers, direction: $0) }
        }
        // A shape drawn with 3 or 4 fingers (#61, ADR-0046) matches the uses of every gesture of those fingers that
        // moves: macOS takes the fingers whichever way they go. With 5 fingers, and with one finger and keys, macOS
        // has nothing of its own in the settings.
        if case .trackpadShape(_, let fingers, _) = trigger, fingers == 3 || fingers == 4 {
            plain += SwipeDirection.allCases.map { Trigger.trackpadSwipe(fingers: fingers, direction: $0) }
            plain += PinchDirection.allCases.map { Trigger.trackpadPinch(fingers: fingers, direction: $0) }
        }
        var found: [SystemGesture] = []
        for use in uses where !found.contains(use.gesture) {
            let matches = use.trigger.tapZone == nil ? plain.contains(use.trigger) : use.trigger.matchChain.contains(trigger)
            if matches { found.append(use.gesture) }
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
            case .text?, .array?, .dictionary?, .other?: return nil
            }
        }

        /// True only for exactly `value`: anything else, unknown included, is off.
        func `is`(_ key: String, _ value: Int) -> Bool { number(key) == value }
    }

    private static func uses(trackpad: Values, dock: Values, global: Values) -> [SystemGestureUse] {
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

        // Two fingers turning rotate a photo or a map (#59), either way.
        if trackpad.is(Key.rotate, 1) {
            for direction in RotateDirection.allCases {
                list.append(SystemGestureUse(.rotate, .trackpadRotate(fingers: 2, direction: direction)))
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

        // Tap to click: a one-finger tap clicks, two in a row double-click (#55).
        if trackpad.is(Key.tapToClick, 1) {
            list.append(SystemGestureUse(.tapToClick, .trackpadTap(fingers: 1)))
            list.append(SystemGestureUse(.tapToClick, .trackpadDoubleTap(fingers: 1)))
            // The tapping finger beside resting ones is a tap to macOS too (#57; assumed, not measured).
            for resting in TipTapSettings.restingCounts {
                for side in TipTapSide.allCases {
                    list.append(SystemGestureUse(.tapToClick, .trackpadTipTap(resting: resting, side: side)))
                }
            }
        }

        // Smart zoom: a two-finger double tap zooms in or back out (#55). Not a setting of tap to click.
        if trackpad.is(Key.smartZoom, 1) {
            list.append(SystemGestureUse(.smartZoom, .trackpadDoubleTap(fingers: 2)))
        }

        // Clicks (#56). A two-finger click is a secondary click whenever that setting is on.
        if trackpad.is(Key.rightClick, 1) {
            list.append(SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 2)))
        }
        // A one-finger click in a bottom corner, if set so.
        switch trackpad.number(Key.cornerSecondaryClick) {
        case 1?: list.append(SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 1, zone: .bottomLeftCorner)))
        case 2?: list.append(SystemGestureUse(.secondaryClick, .trackpadClick(fingers: 1, zone: .bottomRightCorner)))
        default: break
        }
        // Look up with a one-finger Force Click, unless Force Click itself is off.
        if global.is(Key.forceClickLookUp, 1), trackpad.is(Key.forceSuppressed, 0) {
            list.append(SystemGestureUse(.lookUp, .trackpadForceClick(fingers: 1)))
        }

        // Swipes in from an edge (#58). Two fingers in from the right edge open Notification Center.
        if trackpad.is(Key.notificationCenter, 3) {
            list.append(SystemGestureUse(.notificationCenter, .trackpadEdgeSwipe(edge: .right)))
        }
        // Two fingers moving left or right go back or forward a page, wherever they landed.
        if global.is(Key.twoFingerPageSwipe, 1) {
            list.append(SystemGestureUse(.pageSwipe, .trackpadEdgeSwipe(edge: .left)))
            list.append(SystemGestureUse(.pageSwipe, .trackpadEdgeSwipe(edge: .right)))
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

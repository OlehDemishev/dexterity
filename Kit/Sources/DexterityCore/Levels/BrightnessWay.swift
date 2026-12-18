import Foundation

/// One online display, as far as the choice of brightness needs it (ADR-0038).
public struct DisplayFacts: Hashable, Sendable {
    public var id: UInt32
    public var isBuiltIn: Bool
    public var isAsleep: Bool
    /// DisplayServices says it can change this display's brightness.
    public var canChangeBrightness: Bool

    public init(id: UInt32, isBuiltIn: Bool, isAsleep: Bool, canChangeBrightness: Bool) {
        self.id = id
        self.isBuiltIn = isBuiltIn
        self.isAsleep = isAsleep
        self.canChangeBrightness = canChangeBrightness
    }
}

/// A running app that answers the brightness keys for a display macOS has no brightness for (ADR-0038).
public struct BrightnessKeyApp: Hashable, Sendable {
    /// Its name, as the Dock shows it.
    public var name: String
    /// Its process: a restart is another app as far as a slide goes.
    public var processID: Int32

    public init(name: String, processID: Int32) {
        self.name = name
        self.processID = processID
    }

    /// Apps known to answer the keys macOS sends for brightness (F14 down, F15 up, after their own HID
    /// remap of the keyboard's brightness keys), by bundle id, with the name used if the app gives none.
    /// Add one only with evidence that it answers F14 and F15.
    public static let known: [(bundleID: String, name: String)] = [
        ("pro.betterdisplay.BetterDisplay", "BetterDisplay")
    ]
}

/// The two keys macOS uses for display brightness: F14 lowers it, F15 raises it (its own shortcuts, and
/// what apps such as BetterDisplay remap the keyboard's brightness keys to). Fixed: no rule chooses them.
public enum BrightnessKey: Hashable, Sendable {
    case down
    case up

    /// The virtual key code: F14 is 107, F15 is 113.
    public var keyCode: UInt16 {
        switch self {
        case .down: return 107
        case .up: return 113
        }
    }
}

/// How the brightness slide changes brightness on this Mac now (ADR-0036, 0038).
public enum BrightnessWay: Hashable, Sendable {
    /// macOS changes this display's brightness (DisplayServices).
    case macOS(display: UInt32)
    /// No display macOS can change, but this app answers the brightness keys: press them.
    case keys(BrightnessKeyApp)
    /// Neither.
    case none

    /// The built-in display if it is awake and macOS can change it; else the first awake external display
    /// macOS can change (Apple's and some others); else the brightness keys, if an app that answers them
    /// runs and there is an awake display at all. `keyApp` is looked up only then: a Mac whose display macOS
    /// can change never pays for it on every frame.
    public static func choose(_ displays: [DisplayFacts], keyApp: @autoclosure () -> BrightnessKeyApp?) -> BrightnessWay {
        let awake = displays.filter { !$0.isAsleep }
        if let builtIn = awake.first(where: { $0.isBuiltIn && $0.canChangeBrightness }) {
            return .macOS(display: builtIn.id)
        }
        if let external = awake.first(where: { !$0.isBuiltIn && $0.canChangeBrightness }) {
            return .macOS(display: external.id)
        }
        if !awake.isEmpty, let app = keyApp() { return .keys(app) }
        return .none
    }

    /// What an edge slide follows (`LevelReading`): the display, or the app's process with the high bit set,
    /// which keeps it apart from the small numbers macOS gives displays. An app that starts or quits during
    /// a slide changes it, so the slide reads again.
    public var target: UInt32? {
        switch self {
        case .macOS(let display): return display
        case .keys(let app): return UInt32(bitPattern: app.processID) | Self.appBit
        case .none: return nil
        }
    }

    private static let appBit: UInt32 = 0x8000_0000

    /// `target` is an app that answers the brightness keys, not a display.
    public static func isApp(_ target: UInt32) -> Bool { target & appBit != 0 }
}

/// Turns a finger's travel into brightness key presses (ADR-0038): `pressesPerRange` presses for the full
/// range, as macOS's brightness keys have 16 steps.
///
/// A press is counted when the finger has gone a whole step from where the last press was counted (at
/// first, where the slide began). So a finger that trembles on the border of a step presses once, not
/// again and again, and a finger that turns round presses the other key after one step back from there.
/// `move(to:)` takes the finger's position, not its change: called for every frame, nothing is lost or
/// counted twice, however the presses are later delivered.
public struct KeyStepper: Hashable, Sendable {
    /// Presses for the full range (`EdgeSlideSettings`' travel, 60 mm).
    public static let pressesPerRange = 16

    /// Steps for the full range: `pressesPerRange` for the brightness keys, fewer for the windows of a list (#88).
    public let stepsPerRange: Int

    /// Where the last press was counted, in steps from the start.
    public private(set) var counted = 0

    public init(stepsPerRange: Int = KeyStepper.pressesPerRange) {
        self.stepsPerRange = stepsPerRange
    }

    /// The presses for the finger at `progress` (travel since the start; 1 = the full range): positive
    /// raises, negative lowers, 0 nothing.
    public mutating func move(to progress: Double) -> Int {
        guard progress.isFinite else { return 0 }
        // A hair of slack, so a position exactly on a step is not lost to rounding.
        let steps = progress * Double(stepsPerRange) - Double(counted)
        // A finger never travels this far; a broken value must not overflow.
        guard abs(steps) < 10_000 else { return 0 }
        let whole = Int((steps + (steps > 0 ? 1e-9 : -1e-9)).rounded(.towardZero))
        counted += whole
        return whole
    }
}

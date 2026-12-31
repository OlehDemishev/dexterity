import Foundation
import DexterityCore

/// macOS permissions a module may need. Asked for only when the module is turned on (spec, principles).
public enum Permission: String, Codable, Sendable {
    case accessibility
    case inputMonitoring
    case screenRecording

    public var isGranted: Bool {
        switch self {
        case .accessibility: return Permissions.isAccessibilityTrusted
        case .inputMonitoring: return Permissions.isInputMonitoringGranted
        case .screenRecording: return Permissions.isScreenRecordingGranted
        }
    }
}

/// A feature of Dexterity (ADR-0002). Every module is compiled in, registered in Engine, and can be
/// switched off completely: a stopped module holds no hooks and uses no CPU.
///
/// Threading: `start`, `stop` and `rulesDidChange` are called on the main thread. Work that touches
/// input must hop to `context.inputThread`.
public protocol DexterityModule: AnyObject {
    var id: String { get }
    var title: String { get }
    var requiredPermissions: [Permission] { get }
    var isRunning: Bool { get }
    /// Whether it runs while the user never switched it on or off.
    var enabledByDefault: Bool { get }

    /// Returns false if the module could not start (missing permission, no device).
    func start(context: ModuleContext) -> Bool
    func stop()

    /// The rule index changed. Arm exactly the triggers that have rules (ADR-0005).
    func rulesDidChange(_ index: RuleIndex, settings: AppSettings)

    /// The known drawn shapes changed, or are known for the first time (ADR-0046): the ready-made ones and the user's own.
    /// Called on the main thread before the module's first `rulesDidChange`, and again on every change; a module that has
    /// no use for shapes ignores it. A module that runs rebuilds what it armed, so a drawing under way is dropped.
    func shapesDidChange(_ shapes: ShapeLibrary)

    /// The snippets typing can insert now: on, approved, with an abbreviation (ADR-0054). Called on the main thread before
    /// every `rulesDidChange`.
    func snippetsDidChange(_ snippets: [Snippet])

    /// Actions this module knows how to perform.
    var actionHandlers: [ActionHandler] { get }
}

public extension DexterityModule {
    var actionHandlers: [ActionHandler] { [] }
    var enabledByDefault: Bool { true }
    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {}
    func shapesDidChange(_ shapes: ShapeLibrary) {}
    func snippetsDidChange(_ snippets: [Snippet]) {}

    var missingPermissions: [Permission] {
        requiredPermissions.filter { !$0.isGranted }
    }
}

/// What a module may use from the engine.
public final class ModuleContext {
    public let inputThread: InputThread
    public let settings: ModuleSettings
    /// Applies and clears hidutil remaps without blocking; covers a crash (security audit D5).
    let hidRemaps: HIDRemapController
    private let fireHandler: (Trigger, Bool) -> Bool
    /// Whether a key the user types now is swallowed, because Dexterity holds Command for the app switcher (#90). Input
    /// thread. The engine sets it; without one nothing is swallowed.
    var swallowsTypedKey: () -> Bool = { false }
    /// Whether a typed key may wait for the key engine to decide it (ADR-0048): not paused, not asleep, no trigger being
    /// recorded, Dexterity not in front, the app switcher not holding Command. Input thread; snapshots only. The engine sets
    /// it; without one nothing ever waits (fail open).
    var keysMayWait: () -> Bool = { false }
    /// Which gestures the rules can run now (#132), asked once as a touch begins; nil when every armed one can. Input
    /// thread; snapshots only. The engine sets it; without one every armed gesture can.
    var touchRules: () -> TouchRules? = { nil }
    /// The bundle ID of the app in front, as the engine's snapshot has it (nil: unknown). Input thread; snapshots only.
    var frontBundleID: () -> String? = { nil }
    /// A snapshot of what decides whether a rule can run a key trigger, and the way to run it from that same snapshot (#106, ADR-0051).
    /// Input thread. The engine sets it; without one nothing can fire (fail open).
    var keyTriggerSession: () -> KeyEngine.KeyTriggerSession = { KeyEngine.KeyTriggerSession() }
    /// For the protection from ⌘Q and ⌘W (ADR-0060): the app in front, nil when nothing may be kept back (unknown, Dexterity,
    /// paused, asleep, recording); the keys that type q and w with ⌘; its hint. Input thread; snapshots only. Without them
    /// nothing is kept back.
    var protectedApp: () -> String? = { nil }
    var protectedKeys: () -> ProtectedKeys = { .ansi }
    var quitHint: (QuitHint?) -> Void = { _ in }
    /// Whether a slide holds the pointer (ADR-0036): mouse keys do not move it meanwhile (#114). Any thread.
    var pointerIsHeld: () -> Bool = { false }
    /// The key of the layer switched on by a tap, for its sign (nil: none). Input thread; never blocks.
    var layerSign: (String?) -> Void = { _ in }
    /// The user pressed a key (ADR-0061: a macro stops), and the key tap went blind for a moment. Input thread.
    var userPressedKey: () -> Void = {}
    var keyTapFailed: () -> Void = {}
    /// Tells the leader hint panel what to show (#107, ADR-0052). Input thread; never blocks. The default shows nothing.
    var sequenceHint: (SequenceHintContent) -> Void = { _ in }
    /// What matching and inserting abbreviations needs from the engine (ADR-0054). Without one nothing is ever matched.
    var typingEnvironment: () -> TypingEnvironment = { TypingEnvironment() }
    /// For the module "Keyboard layouts" (ADR-0055): switching and showing its label. The engine sets it; without one the module
    /// does not start.
    var layouts: LayoutsHost?
    /// For the module "Keep Awake" (#172). The engine sets it; without one the module does not start.
    var keepAwake: KeepAwakeHost?
    /// For the module "Mac load" (#172). The engine sets it; without one the module does not start.
    var macLoad: MacLoadHost?
    /// For the module "Menu shortcuts" (#113). The engine sets it; without one the module does not start.
    var menuShortcuts: MenuShortcutsHost?
    var fans: FansHost?
    private let statusHandler: () -> Void
    private let continuousHandler: ContinuousHandler
    private let explainedHandler: ExplainedHandler?
    private let doubleTapWaitHandler: (Trigger) -> Bool
    private let clickHandler: ClickHandler
    private let shapeHandler: (ShapeCaptureResult, Int) -> Void
    private let shapeLiveHandler: (ShapeLive?, Int) -> Void

    /// What the engine does with a continuous gesture (ADR-0036). Input thread.
    struct ContinuousHandler {
        var begin: (_ trigger: Trigger, _ device: Int?) -> Bool
        var changed: (_ device: Int?, _ progress: Double) -> Void
        var ended: (_ device: Int?, _ reason: GestureEndReason) -> Void

        init(begin: @escaping (_ trigger: Trigger, _ device: Int?) -> Bool,
             changed: @escaping (_ device: Int?, _ progress: Double) -> Void,
             ended: @escaping (_ device: Int?, _ reason: GestureEndReason) -> Void) {
            self.begin = begin
            self.changed = changed
            self.ended = ended
        }

        /// For a handler that does not care why it ended (a level does not).
        init(begin: @escaping (_ trigger: Trigger, _ device: Int?) -> Bool,
             changed: @escaping (_ device: Int?, _ progress: Double) -> Void,
             ended: @escaping (_ device: Int?) -> Void) {
            self.init(begin: begin, changed: changed, ended: { device, _ in ended(device) })
        }

        static let none = ContinuousHandler(begin: { _, _ in false }, changed: { _, _ in }, ended: { _, _ in })
    }

    /// What the engine does with a click of the trackpad when its button goes down (#56, ADR-0040). Input
    /// thread, from the mouse tap's callback: reads snapshots, returns fast.
    struct ClickHandler {
        var down: (_ trigger: Trigger, _ windows: ClickWindows, _ explain: Bool) -> ClickDecision

        /// Every click goes on, nothing fires at the down (tests that do not care about clicks).
        static let none = ClickHandler(down: { _, _, _ in ClickDecision(plan: .pass, outcome: .unexplained) })
    }

    /// The same firing, with what came of it, for the touch visualizer (#54). Input thread.
    struct ExplainedHandler {
        var fire: (_ trigger: Trigger) -> Fired
        var begin: (_ trigger: Trigger, _ device: Int?) -> Fired
    }

    init(
        inputThread: InputThread,
        settings: ModuleSettings,
        hidRemaps: HIDRemapController,
        fire: @escaping (Trigger, Bool) -> Bool,
        continuous: ContinuousHandler = .none,
        explained: ExplainedHandler? = nil,
        mayWaitForDoubleTap: @escaping (Trigger) -> Bool = { _ in true },
        clicks: ClickHandler = .none,
        shapeRecorded: @escaping (ShapeCaptureResult, Int) -> Void = { _, _ in },
        shapeLive: @escaping (ShapeLive?, Int) -> Void = { _, _ in },
        statusChanged: @escaping () -> Void
    ) {
        self.shapeHandler = shapeRecorded
        self.shapeLiveHandler = shapeLive
        self.clickHandler = clicks
        self.explainedHandler = explained
        self.doubleTapWaitHandler = mayWaitForDoubleTap
        self.inputThread = inputThread
        self.settings = settings
        self.hidRemaps = hidRemaps
        self.fireHandler = fire
        self.continuousHandler = continuous
        self.statusHandler = statusChanged
    }

    /// A continuous gesture would begin on `device` (ADR-0036). True if a rule takes it: the engine then
    /// follows it until `continuousEnded`. Input thread; must return fast.
    public func beginContinuous(_ trigger: Trigger, device: Int?) -> Bool {
        continuousHandler.begin(trigger, device)
    }

    /// A frame of the continuous gesture on `device`: its travel since the start. Input thread.
    public func continuousChanged(device: Int?, progress: Double) {
        continuousHandler.changed(device, progress)
    }

    /// The continuous gesture on `device` is over: `.lifted` when the fingers' count went down, `.interrupted` for
    /// anything else (ADR-0044). Input thread.
    public func continuousEnded(device: Int?, reason: GestureEndReason = .interrupted) {
        continuousHandler.ended(device, reason)
    }

    /// Report a trigger. Returns true if a rule matched (so a key press can be swallowed).
    /// Safe to call from the input thread; must return fast.
    @discardableResult
    public func fire(_ trigger: Trigger, reportUnmatched: Bool = true) -> Bool {
        fireHandler(trigger, reportUnmatched)
    }

    /// `fire`, and why nothing ran if nothing did (#54). Only while the touch visualizer is open. Input thread.
    func fireExplained(_ trigger: Trigger) -> Fired {
        if let explainedHandler { return explainedHandler.fire(trigger) }
        let accepted = fireHandler(trigger, true)
        return Fired(accepted: accepted, outcome: accepted ? .ran(rule: "") : .unexplained)
    }

    /// `beginContinuous`, and why not if not (#54). Only while the touch visualizer is open. Input thread.
    func beginContinuousExplained(_ trigger: Trigger, device: Int?) -> Fired {
        if let explainedHandler { return explainedHandler.begin(trigger, device) }
        let accepted = continuousHandler.begin(trigger, device)
        return Fired(accepted: accepted, outcome: accepted ? .ran(rule: "") : .unexplained)
    }

    /// Whether a tap may wait to become this double tap (GestureArbiter rule 9, #55): no while paused, asleep
    /// or another user is in front, or when no double-tap rule applies in the app in front. Input thread;
    /// reads snapshots, returns fast.
    public func mayWaitForDoubleTap(_ trigger: Trigger) -> Bool {
        doubleTapWaitHandler(trigger)
    }

    /// A click of the trackpad went down (#56, ADR-0040): whether it goes on and what fires, decided once, now.
    /// `windows` are the windows the down names (0: unknown). Input thread; returns fast.
    func clickDown(_ trigger: Trigger, windows: ClickWindows, explain: Bool) -> ClickDecision {
        clickHandler.down(trigger, windows, explain)
    }

    /// A touch ended while a new shape is being recorded (ADR-0046): the drawing, or why it is none. `number` is the
    /// recording the module was told to serve; the engine drops a result of another one. Input thread; the engine hands it
    /// to main. Never stored or logged.
    func shapeRecorded(_ result: ShapeCaptureResult, number: Int) {
        shapeHandler(result, number)
    }

    /// The drawing so far, newest only (nil: it is over). Input thread, at most 60 a second; the engine hands it to main.
    func shapeLive(_ live: ShapeLive?, number: Int) {
        shapeLiveHandler(live, number)
    }

    /// Ask the engine to republish status (device count changed etc.).
    public func statusChanged() {
        statusHandler()
    }
}

/// What the engine decided for a click at its down (#56), and why, for the touch visualizer.
struct ClickDecision: Equatable {
    var plan: ClickPlan
    var outcome: FireOutcome
}

/// What came of a trigger (#54): whether the engine took it (a key is swallowed, a slide begins: what
/// `ModuleContext.fire` and `beginContinuous` return) and why, for the touch visualizer.
struct Fired: Equatable {
    var accepted: Bool
    var outcome: FireOutcome
    /// A slide began that switches windows, not a level (#88): the visualizer words its end differently. Says
    /// nothing about which windows.
    var switchesWindows = false
}

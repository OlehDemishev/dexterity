import Foundation
import DexterityCore

/// Trackpad and Magic Mouse gestures (spec: "Trackpad and Magic Mouse").
/// Frames arrive on the MultitouchSupport thread and are processed on the input thread (ADR-0006).
final class TrackpadModule: TouchSourceModule {
    let id = "trackpad"
    var title: String { Loc.string("Trackpad & Magic Mouse", comment: "Module name in Settings → Modules. Use the macOS word for trackpad; Magic Mouse is a product name.") }
    let requiredPermissions: [Permission] = []
    private(set) var isRunning = false

    private let source = MultitouchSource()
    private let arbiter = GestureArbiter(settings: GestureSettings())
    private var context: ModuleContext?
    /// Touched only on the input thread.
    private var recorder: TouchRecorder?
    // What to arm. Main thread only; the arbiter gets a copy on the input thread.
    private var ruleTriggers = Set<Trigger>()
    private var gestureSettings = GestureSettings()
    private var recordingTriggers = false
    /// Only triggers that have rules (ADR-0005), or while recording a trigger every recordable one.
    private var armedTriggers: Set<Trigger> {
        recordingTriggers ? TriggerRecording.recordableTrackpadTriggers : ruleTriggers
    }

    var deviceCount: Int { source.deviceCount }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        let input = context.inputThread
        source.onFrame = { [weak self] frame in
            input.perform { self?.handle(frame) }
        }
        let triggers = armedTriggers
        let settings = gestureSettings
        let arbiter = self.arbiter
        input.perform {
            // The lift that ended the last session may have been lost while the module was stopped.
            arbiter.reset()
            arbiter.configure(activeTriggers: triggers, settings: settings)
        }
        source.start()
        isRunning = true
        context.statusChanged()
        return true
    }

    func stop() {
        source.stop()
        source.onFrame = nil
        isRunning = false
        context?.statusChanged()
    }

    /// After sleep, devices have to be opened again.
    func restartDevices() {
        guard isRunning else { return }
        // The lift that ended the last session may have been lost during sleep.
        let arbiter = self.arbiter
        context?.inputThread.perform { arbiter.reset() }
        source.start()
        context?.statusChanged()
    }

    func rulesDidChange(_ index: RuleIndex, settings: AppSettings) {
        ruleTriggers = index.activeTriggers(forModule: id)
        gestureSettings = settings.gestures
        applyConfiguration()
    }

    func setTriggerRecording(_ active: Bool) {
        guard active != recordingTriggers else { return }
        recordingTriggers = active
        applyConfiguration()
    }

    /// Before `start` there is no input thread yet; `start` applies the configuration then.
    /// Mid-gesture, the arbiter stays silent until the fingers lift (GestureArbiter rule 4).
    private func applyConfiguration() {
        let triggers = armedTriggers
        let settings = gestureSettings
        let arbiter = self.arbiter
        context?.inputThread.perform {
            arbiter.configure(activeTriggers: triggers, settings: settings)
        }
    }

    // MARK: - Recording (ADR-0007)

    func startRecording(label: String?) {
        context?.inputThread.perform { [weak self] in
            self?.recorder = TouchRecorder(label: label)
        }
    }

    func stopRecording() -> TouchRecording? {
        guard let input = context?.inputThread else { return nil }
        return input.performSync { [weak self] () -> TouchRecording? in
            defer { self?.recorder = nil }
            return self?.recorder?.finish(expected: nil)
        }
    }

    // MARK: - Input thread

    private func handle(_ frame: TouchFrame) {
        recorder?.append(frame)
        for trigger in arbiter.process(frame) {
            context?.fire(trigger)
        }
    }
}

/// Keyboard shortcuts and remaps (spec: "Keyboard"). Step 3 adds Hyper key, tap-hold, layers, snippets.
final class KeyboardModule: KeyTapModule {
    let id = "keyboard"
    var title: String { Loc.string("Keyboard", comment: "Section of the action and trigger lists; also the keyboard module's name.") }
    let requiredPermissions: [Permission] = [.accessibility]
    private(set) var isRunning = false

    private let tap: KeyTapping
    /// nil: the real permissions (`missingPermissions`).
    private let permissionsGranted: (() -> Bool)?
    private var context: ModuleContext?
    private var appliedRemaps = false

    var tapActive: Bool { tap.isRunning }

    /// Tests pass a fake tap and permission, so they never install an event tap.
    init(tap: KeyTapping = KeyEventTap(), permissionsGranted: (() -> Bool)? = nil) {
        self.tap = tap
        self.permissionsGranted = permissionsGranted
    }

    func start(context: ModuleContext) -> Bool {
        self.context = context
        guard permissionsGranted?() ?? missingPermissions.isEmpty else { return false }
        tap.onKey = { [weak self] combo in
            // Unmatched keys are never reported or logged: Dexterity is not a key logger (ADR-0015).
            self?.context?.fire(.keyboardShortcut(combo: combo), reportUnmatched: false) ?? false
        }
        let input = context.inputThread
        let tap = self.tap
        let started = input.performSync { tap.start(on: CFRunLoopGetCurrent()) }

        // Simple 1:1 remaps through hidutil. Option "hidRemaps" = JSON array of HIDKeyRemap. Does not wait;
        // a marker covers a crash before `stop` (HIDRemapController).
        let remaps = HIDRemapController.configuredRemaps(context.settings)
        if !remaps.isEmpty {
            context.hidRemaps.apply(remaps)
            appliedRemaps = true
        }

        isRunning = started
        context.statusChanged()
        return started
    }

    func stop() {
        if let input = context?.inputThread {
            let tap = self.tap
            input.performSync { tap.stop() }
        }
        if appliedRemaps {
            // Does not wait; Quit waits for it in `Engine.stop` (security audit F6).
            context?.hidRemaps.clear()
            appliedRemaps = false
        }
        isRunning = false
        context?.statusChanged()
    }
}

import DexterityCore
import Foundation

/// Drag a window to an edge or a corner and see where it will go before letting go (ADR-0066 point 3).
///
/// It only watches: every click goes on. A drag counts once the window under the button-down has moved without changing its
/// size, so selecting text or resizing near an edge does nothing. Accessibility is asked on its own queue, never in the tap.
final class EdgeSnapController {
    struct Environment {
        /// False while paused, asleep and so on.
        var allowed: () -> Bool = { false }
        var excluded: () -> Set<String> = { [] }
        var ownUI: () -> OwnUISnapshot = { OwnUISnapshot() }
        /// Asked on the queue.
        var displays: () -> SnapGeometry.Displays = { SnapGeometry.Displays(screens: [], main: nil) }
        var settings: () -> WindowSettings = { WindowSettings() }
        /// Where the window would go, in Cocoa coordinates; nil takes the picture away. Called on the queue.
        var preview: (CGRect?) -> Void = { _ in }
    }

    private let tap: MouseTapping
    private let windows: DragWindows
    private let environment: Environment
    private let settle: TimeInterval
    private let queue = DispatchQueue(label: "app.dexterity.edge-snap", qos: .userInteractive)

    // Main thread.
    private var thread: InputThread?

    /// The newest point of a drag not looked at yet, and whether the queue is going to.
    private let newest = Atomic<(point: CGPoint?, scheduled: Bool)>((nil, false))

    // The queue.
    private var dragged: (window: DraggedWindow, start: CGRect)?
    private var target: CGRect?

    init(tap: MouseTapping, windows: DragWindows, environment: Environment, settle: TimeInterval = 0.05) {
        self.tap = tap
        self.windows = windows
        self.environment = environment
        self.settle = settle
        tap.onEvent = { [weak self] event in self?.handle(event); return false }
        tap.onGap = { [weak self] in self?.queue.async { self?.drop() } }
    }

    /// Main thread.
    func configure(enabled: Bool) {
        if enabled {
            if thread != nil { return }
            let thread = InputThread()
            thread.name = "app.dexterity.edge-snap"
            thread.startAndWait()
            guard thread.performSync({ [tap] in tap.start(on: CFRunLoopGetCurrent()) }) else {
                thread.cancel()
                return
            }
            self.thread = thread
        } else if let thread {
            thread.performSync { [tap] in tap.stop() }
            thread.cancel()
            self.thread = nil
            queue.async { [weak self] in self?.drop() }
        }
    }

    /// The queue has done what there was. Tests only.
    func flush() { queue.sync {} }

    private func handle(_ event: MouseEvent) {
        guard !event.synthetic, event.button == .left else { return }
        let point = CGPoint(x: event.x, y: event.y)
        switch event.kind {
        case .down:
            let own = environment.ownUI().covers(event.windows)
            queue.async { [weak self] in self?.begin(at: point, own: own) }
        case .dragged:
            let schedule = newest.mutate { value -> Bool in
                value.point = point
                defer { value.scheduled = true }
                return !value.scheduled
            }
            if schedule { queue.async { [weak self] in self?.look() } }
        case .up:
            queue.async { [weak self] in self?.end(at: point) }
        }
    }

    // MARK: - The queue

    private func begin(at point: CGPoint, own: Bool) {
        drop()
        guard !own, environment.allowed(), let window = windows.window(at: point),
              !environment.excluded().contains(window.bundleID ?? "") else { return }
        dragged = (window, window.frame)
    }

    private func look() {
        let point = newest.mutate { value -> CGPoint? in
            defer { value = (nil, false) }
            return value.point
        }
        guard let point else { return }
        aim(at: point)
    }

    private func aim(at point: CGPoint) {
        var next: CGRect?
        var shown: CGRect?
        if let dragged, environment.allowed() {
            let displays = environment.displays()
            let screens = displays.screens.map { SnapGeometry.axRect(fromCocoa: $0.frame, primaryHeight: displays.primaryHeight) }
            if let screen = screens.first(where: { $0.contains(point) }),
               let position = SnapZones.position(at: point, screen: screen),
               let now = dragged.window.currentFrame(), now.size == dragged.start.size, now.origin != dragged.start.origin {
                var settings = environment.settings()
                settings.cycle = false
                let pointed = CGRect(origin: point, size: CGSize(width: 1, height: 1))
                if let area = settings.edgeAreas[position.rawValue] {
                    next = SnapGeometry.targetFrame(for: area, window: pointed, displays: displays, settings: settings)
                } else {
                    next = SnapGeometry.targetFrame(for: position, window: pointed, displays: displays, settings: settings)
                }
                shown = next.map { SnapGeometry.axRect(fromCocoa: $0, primaryHeight: displays.primaryHeight) }
            }
        }
        guard next != target else { return }
        target = next
        // The same turn of the y axis goes both ways.
        environment.preview(shown)
    }

    private func end(at point: CGPoint) {
        newest.set((nil, false))
        aim(at: point)
        if let dragged, let target {
            // The app has finished its own move by then.
            queue.asyncAfter(deadline: .now() + settle) {
                dragged.window.move(to: target.origin)
                dragged.window.resize(to: target.size)
                dragged.window.move(to: target.origin)
            }
        }
        drop()
    }

    private func drop() {
        dragged = nil
        if target != nil {
            target = nil
            environment.preview(nil)
        }
    }
}

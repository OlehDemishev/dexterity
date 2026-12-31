import AppKit
import ApplicationServices
import DexterityCore

/// A window of another app that can be dragged.
protocol DraggedWindow: AnyObject {
    var frame: CGRect { get }
    var bundleID: String? { get }
    /// The frame as it is now; `frame` is the one it had when it was found.
    func currentFrame() -> CGRect?
    func move(to origin: CGPoint)
    func resize(to size: CGSize)
    func minimize()
}

extension DraggedWindow {
    func minimize() {}
}

extension DragWindows {
    func dockWindow(at point: CGPoint) -> DraggedWindow? { nil }
}

/// Finds the window under the pointer. Called on the drag's own queue, never on main or the input thread.
protocol DragWindows {
    func window(at point: CGPoint) -> DraggedWindow?
    /// The windows of regular apps that can be placed (not minimized, not full screen), each app's front to back.
    func all() -> [DraggedWindow]
    /// The window whose green button is under the point; nil anywhere else, and for a window in full screen.
    func greenButton(at point: CGPoint) -> DraggedWindow?
    /// The front window of the app in front, when the point is over that app's icon in the Dock; else nil.
    func dockWindow(at point: CGPoint) -> DraggedWindow?
}

/// Finds nothing: the default outside `EngineDependencies.live`.
struct NoDragWindows: DragWindows {
    func window(at point: CGPoint) -> DraggedWindow? { nil }
    func all() -> [DraggedWindow] { [] }
    func greenButton(at point: CGPoint) -> DraggedWindow? { nil }
}

/// Move and resize a window from anywhere in it, with chosen modifier keys held (ADR-0066 point 2).
///
/// Its click tap has a thread of its own: the callback waits at a button-down, at most `answerWithin`, for Accessibility
/// to say which window is there, and nothing else must wait with it. No answer, no window, an excluded app, a window of
/// Dexterity, pause or sleep: the click goes on. A press that was taken has its drags and its release taken too, also
/// after the drag was ended early or the feature was switched off; a press that went on is never touched.
final class WindowDragController {
    struct Environment {
        /// False while paused, asleep, recording and so on. Read on the drag thread and the drag queue.
        var mayDrag: () -> Bool = { false }
        /// Bundle ids of the excluded apps.
        var excluded: () -> Set<String> = { [] }
        /// A click on one of these windows (or while a menu of Dexterity is open) is Dexterity's own.
        var ownUI: () -> OwnUISnapshot = { OwnUISnapshot() }
        /// Lets the window fill its screen. Called on the drag queue.
        var fill: (DraggedWindow) -> Void = { _ in }
    }

    static let answerWithin = 0.1

    private let tap: MouseTapping
    private let windows: DragWindows
    private let environment: Environment
    private let interval: TimeInterval
    private let queue = DispatchQueue(label: "app.dexterity.window-drag", qos: .userInteractive)

    // Main thread.
    private var thread: InputThread?

    private let lock = NSLock()
    private var keys: Set<KeyModifier> = []
    /// A click on a green button fills the screen.
    private var greenFills = false
    private var minimizes = false
    /// A press on the Dock icon of the app in front. It is not taken: the Dock gets it as ever.
    private var onDock: (window: DraggedWindow, at: CGPoint)?
    /// The press on a green button that was taken: the window and where it began.
    private var onGreen: (window: DraggedWindow, at: CGPoint)?
    /// The press that was taken. `window` is nil once the drag has ended and only the release is still owed.
    private var press: (button: ClickButton, window: DraggedWindow?, geometry: WindowDragGeometry)?
    /// The newest frame not applied yet, and whether the queue is going to apply one.
    private var pending: (window: DraggedWindow, frame: CGRect, resizes: Bool)?
    private var scheduled = false

    init(tap: MouseTapping, windows: DragWindows, environment: Environment, interval: TimeInterval = 1.0 / 60) {
        self.tap = tap
        self.windows = windows
        self.environment = environment
        self.interval = interval
        tap.onEvent = { [weak self] event in self?.handle(event) ?? false }
        tap.onGap = { [weak self] in self?.forget() }
    }

    /// Main thread. An empty set and no green button switch it off.
    func configure(keys asked: Set<KeyModifier>, greenFills green: Bool = false, minimizes dock: Bool = false) {
        let owes = lock.withLock { () -> Bool in
            guard keys != asked || greenFills != green || minimizes != dock else { return press != nil }
            minimizes = dock
            onDock = nil
            keys = asked
            greenFills = green
            press?.window = nil
            onGreen = nil
            return press != nil
        }
        if !asked.isEmpty || green || dock {
            startIfNeeded()
        } else if !owes {
            // With a release still owed the tap stays until it came (`released`).
            stopTap()
        }
    }

    /// Main thread. Quit: the tap goes at once.
    func close() {
        lock.withLock { keys = []; greenFills = false; minimizes = false; onDock = nil; onGreen = nil; press = nil; pending = nil }
        stopTap()
    }

    /// The queue has applied what there was. Tests only.
    func flush() { queue.sync {} }

    private func startIfNeeded() {
        if thread != nil { return }
        let thread = InputThread()
        thread.name = "app.dexterity.window-drag"
        thread.startAndWait()
        guard thread.performSync({ [tap] in tap.start(on: CFRunLoopGetCurrent()) }) else {
            thread.cancel()
            return
        }
        self.thread = thread
    }

    private func stopTap() {
        guard let thread else { return }
        thread.performSync { [tap] in tap.stop() }
        thread.cancel()
        self.thread = nil
    }

    /// Events were missed: whatever was held is not known any more.
    private func forget() {
        lock.withLock { press = nil; onGreen = nil; pending = nil }
    }

    // MARK: - The drag thread

    private func handle(_ event: MouseEvent) -> Bool {
        if event.synthetic { return false }
        let held = lock.withLock { press }
        if let held, held.button == event.button {
            switch event.kind {
            case .down:
                // Its release never came: that press is over.
                forget()
            case .dragged:
                follow(event)
                return true
            case .up:
                follow(event)
                fillIfStillOnGreen(event)
                released()
                return true
            }
        }
        if event.kind == .up, event.button == .left { minimizeIfStillOnDock(event) }
        guard event.kind == .down else { return false }
        watchDock(event)
        return begin(event)
    }

    private func watchDock(_ event: MouseEvent) {
        lock.withLock { onDock = nil }
        guard lock.withLock({ minimizes }), event.button == .left, event.modifiers.isEmpty, environment.mayDrag(),
              !environment.ownUI().covers(event.windows) else { return }
        let point = CGPoint(x: event.x, y: event.y)
        let answer = DispatchSemaphore(value: 0)
        let found = Atomic<DraggedWindow?>(nil)
        let windows = self.windows
        queue.async {
            found.set(windows.dockWindow(at: point))
            answer.signal()
        }
        guard answer.wait(timeout: .now() + Self.answerWithin) == .success, let window = found.value,
              !environment.excluded().contains(window.bundleID ?? "") else { return }
        lock.withLock { onDock = (window, point) }
    }

    /// Minimized a moment after the release, when the Dock has handled its click: the Dock would bring the window back.
    private func minimizeIfStillOnDock(_ event: MouseEvent) {
        guard let held = lock.withLock({ () -> (window: DraggedWindow, at: CGPoint)? in defer { onDock = nil }; return onDock }),
              abs(event.x - held.at.x) < 8, abs(event.y - held.at.y) < 8, environment.mayDrag() else { return }
        queue.asyncAfter(deadline: .now() + 0.15) { held.window.minimize() }
    }

    private func begin(_ event: MouseEvent) -> Bool {
        let (wanted, green) = lock.withLock { press == nil ? (keys, greenFills) : ([], false) }
        let drags = !wanted.isEmpty && event.modifiers == wanted
        // With a modifier held the green button keeps macOS's meaning.
        let fills = !drags && green && event.button == .left && event.modifiers.isEmpty
        guard drags || fills, environment.mayDrag(), !environment.ownUI().covers(event.windows) else { return false }
        let point = CGPoint(x: event.x, y: event.y)
        let answer = DispatchSemaphore(value: 0)
        let found = Atomic<DraggedWindow?>(nil)
        let windows = self.windows
        queue.async {
            found.set(fills ? windows.greenButton(at: point) : windows.window(at: point))
            answer.signal()
        }
        guard answer.wait(timeout: .now() + Self.answerWithin) == .success, let window = found.value,
              !environment.excluded().contains(window.bundleID ?? "") else { return false }
        let geometry = WindowDragGeometry(window: window.frame, pointer: point, resizes: event.button == .right)
        lock.withLock {
            press = (event.button, fills ? nil : window, geometry)
            onGreen = fills ? (window, point) : nil
        }
        return true
    }

    private func follow(_ event: MouseEvent) {
        let may = environment.mayDrag()
        let schedule = lock.withLock { () -> Bool in
            // Ended early (pause, sleep): the window stays where it is until the release, and after it.
            if !may { press?.window = nil; pending = nil }
            guard let held = press, let window = held.window else { return false }
            let frame = held.geometry.frame(at: CGPoint(x: event.x, y: event.y))
            pending = (window, frame, held.geometry.corner != nil)
            if scheduled { return false }
            scheduled = true
            return true
        }
        if schedule { queue.async { [weak self] in self?.apply() } }
    }

    /// Let go where it was pressed: the window fills its screen. Moved away, the click is taken back.
    private func fillIfStillOnGreen(_ event: MouseEvent) {
        guard let held = lock.withLock({ () -> (window: DraggedWindow, at: CGPoint)? in defer { onGreen = nil }; return onGreen }),
              abs(event.x - held.at.x) < 8, abs(event.y - held.at.y) < 8, environment.mayDrag() else { return }
        let fill = environment.fill
        queue.async { fill(held.window) }
    }

    private func released() {
        let off = lock.withLock { () -> Bool in
            press = nil
            return keys.isEmpty && !greenFills && !minimizes
        }
        // Not from inside the tap's own callback.
        if off {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lock.withLock({ self.keys.isEmpty && !self.greenFills && !self.minimizes && self.press == nil }) else { return }
                self.stopTap()
            }
        }
    }

    // MARK: - The drag queue

    /// The newest frame only, at most once per screen refresh.
    private func apply() {
        let next = lock.withLock { () -> (window: DraggedWindow, frame: CGRect, resizes: Bool)? in
            let next = pending
            pending = nil
            if next == nil { scheduled = false }
            return next
        }
        guard let next else { return }
        next.window.move(to: next.frame.origin)
        if next.resizes { next.window.resize(to: next.frame.size) }
        if interval > 0 {
            queue.asyncAfter(deadline: .now() + interval) { [weak self] in self?.apply() }
        } else {
            apply()
        }
    }
}

/// The real windows, through Accessibility, with a time limit for every question.
struct SystemDragWindows: DragWindows {
    func window(at point: CGPoint) -> DraggedWindow? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Float(WindowDragController.answerWithin))
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        var pid = pid_t(0)
        // Never Dexterity's own: asking itself would run AppKit off main.
        guard AXUIElementGetPid(hit, &pid) == .success, pid != getpid() else { return nil }
        AXUIElementSetMessagingTimeout(hit, Float(WindowDragController.answerWithin))
        var value: CFTypeRef?
        var element = hit
        if AXUIElementCopyAttributeValue(hit, kAXWindowAttribute as CFString, &value) == .success,
           let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            element = value as! AXUIElement
            AXUIElementSetMessagingTimeout(element, Float(WindowDragController.answerWithin))
        }
        guard Self.string(element, kAXRoleAttribute) == kAXWindowRole, !Self.isFullScreen(element),
              let frame = Self.frame(element) else { return nil }
        return SystemDraggedWindow(element: element, frame: frame,
                                   bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
    }

    func dockWindow(at point: CGPoint) -> DraggedWindow? {
        // Every click passes here: the Dock is asked only near the sides and the bottom of a screen.
        var display = CGDirectDisplayID()
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count == 1 else { return nil }
        let screen = CGDisplayBounds(display)
        guard screen.maxY - point.y < 140 || point.x - screen.minX < 140 || screen.maxX - point.x < 140,
              let front = NSWorkspace.shared.frontmostApplication, let bundle = front.bundleURL else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Float(WindowDragController.answerWithin))
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var out: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
        }
        guard value(hit, kAXSubroleAttribute) as? String == "AXApplicationDockItem",
              let url = value(hit, kAXURLAttribute) as? URL,
              url.standardizedFileURL.path == bundle.standardizedFileURL.path else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, Float(WindowDragController.answerWithin))
        guard let focused = value(app, kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let window = focused as! AXUIElement
        guard value(window, kAXMinimizedAttribute) as? Bool == false, let frame = Self.frame(window) else { return nil }
        return SystemDraggedWindow(element: window, frame: frame, bundleID: front.bundleIdentifier)
    }

    func greenButton(at point: CGPoint) -> DraggedWindow? {
        // Every click passes here: ask an app only near the top left corner of the window under the pointer.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        let top = list?.first { info in
            guard info[kCGWindowLayer as String] as? Int == 0, let bounds = info[kCGWindowBounds as String],
                  let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary) else { return false }
            return frame.contains(point)
        }
        guard let top, let bounds = top[kCGWindowBounds as String],
              let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary),
              point.x - frame.minX < 100, point.y - frame.minY < 50 else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Float(WindowDragController.answerWithin))
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        AXUIElementSetMessagingTimeout(hit, Float(WindowDragController.answerWithin))
        let kind = Self.string(hit, kAXSubroleAttribute)
        guard kind == kAXFullScreenButtonSubrole || kind == kAXZoomButtonSubrole else { return nil }
        return window(at: point)
    }

    func all() -> [DraggedWindow] {
        var found: [DraggedWindow] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, Float(WindowDragController.answerWithin))
            for window in Self.attribute(element, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                AXUIElementSetMessagingTimeout(window, Float(WindowDragController.answerWithin))
                guard Self.string(window, kAXSubroleAttribute) == kAXStandardWindowSubrole, !Self.isFullScreen(window),
                      Self.attribute(window, kAXMinimizedAttribute) as? Bool != true, let frame = Self.frame(window) else { continue }
                found.append(SystemDraggedWindow(element: window, frame: frame, bundleID: app.bundleIdentifier))
            }
        }
        return found
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private static func isFullScreen(_ element: AXUIElement) -> Bool {
        attribute(element, "AXFullScreen") as? Bool ?? false
    }

    fileprivate static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

private final class SystemDraggedWindow: DraggedWindow {
    let frame: CGRect
    let bundleID: String?
    private let element: AXUIElement

    init(element: AXUIElement, frame: CGRect, bundleID: String?) {
        self.element = element
        self.frame = frame
        self.bundleID = bundleID
    }

    func currentFrame() -> CGRect? { SystemDragWindows.frame(element) }

    func minimize() {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    }

    func move(to origin: CGPoint) {
        var point = origin
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
        }
    }

    func resize(to size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        }
    }
}

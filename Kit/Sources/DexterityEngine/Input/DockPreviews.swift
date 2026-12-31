import AppKit
import ApplicationServices
import DexterityCore
import ScreenCaptureKit

/// A window as the pictures show it. Its title and picture go to the panel only: never to a log, the status or a file.
public struct DockPreviewWindow: Identifiable {
    public let id: UInt32
    public let title: String
    /// In screen coordinates with the origin at the top left, as Accessibility has them.
    public let frame: CGRect
    public let image: CGImage?

    public init(id: UInt32, title: String, frame: CGRect, image: CGImage?) {
        (self.id, self.title, self.frame, self.image) = (id, title, frame, image)
    }
}

/// What the panel draws. `frame` is in screen coordinates with the origin at the top left of the main screen.
public struct DockPreviewPanelState {
    public let frame: CGRect
    public let windows: [DockPreviewWindow]
}

/// An icon of an app in the Dock.
struct DockIcon: Equatable {
    var pid: pid_t
    var bundleID: String?
    var frame: CGRect
}

/// What the pictures need from the system. Every call may block and is made off main. The default finds nothing, so tests
/// never ask for the permission, read a window or raise one.
protocol DockPreviewSystem: AnyObject {
    var allowed: Bool { get }
    /// Asks macOS for Screen Recording. Only when the user switches the pictures on.
    func requestAccess()
    func screen(at point: CGPoint) -> CGRect?
    func icon(at point: CGPoint) -> DockIcon?
    func windows(of pid: pid_t) -> [DockPreviewWindow]
    func raise(_ window: DockPreviewWindow, pid: pid_t)
}

final class NoDockPreviewSystem: DockPreviewSystem {
    var allowed: Bool { false }
    func requestAccess() {}
    func screen(at point: CGPoint) -> CGRect? { nil }
    func icon(at point: CGPoint) -> DockIcon? { nil }
    func windows(of pid: pid_t) -> [DockPreviewWindow] { [] }
    func raise(_ window: DockPreviewWindow, pid: pid_t) {}
}

/// Where the pointer moves. Main thread.
protocol PointerMovements: AnyObject {
    var onMove: ((CGPoint) -> Void)? { get set }
    /// A button went down somewhere else than in Dexterity's own windows.
    var onPress: (() -> Void)? { get set }
    func watch(_ on: Bool)
}

final class NoPointerMovements: PointerMovements {
    var onMove: ((CGPoint) -> Void)?
    var onPress: (() -> Void)?
    func watch(_ on: Bool) {}
}

/// AppKit's global monitor: it only hears, needs no permission, and exists only while the pictures are on.
final class GlobalPointerMovements: PointerMovements {
    var onMove: ((CGPoint) -> Void)?
    var onPress: (() -> Void)?
    private var monitor: Any?

    func watch(_ on: Bool) {
        if on, monitor == nil {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                if event.type == .mouseMoved {
                    if let point = CGEvent(source: nil)?.location { self?.onMove?(point) }
                } else {
                    self?.onPress?()
                }
            }
        } else if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

/// Shows an app's windows while the pointer rests on its Dock icon. Main thread; the system is asked on a queue of its own,
/// and an answer that comes after the pointer has gone on is dropped.
final class DockPreviewController {
    static let thumbnail = CGSize(width: 200, height: 130)
    static let most = 8

    private let system: DockPreviewSystem
    private let pointer: PointerMovements
    private let mayShow: () -> Bool
    private let excluded: () -> Set<String>
    private let show: (DockPreviewPanelState?) -> Void
    private let queue = DispatchQueue(label: "app.dexterity.dockpreviews", qos: .userInitiated)

    private var hover = DockHover()
    private var generation = 0
    private var restTimer: DispatchWorkItem?
    private var leaveTimer: DispatchWorkItem?
    private var point = CGPoint.zero
    private var shownApp: pid_t?
    private var shownWindows: [DockPreviewWindow] = []

    init(system: DockPreviewSystem, pointer: PointerMovements, mayShow: @escaping () -> Bool, excluded: @escaping () -> Set<String>,
         show: @escaping (DockPreviewPanelState?) -> Void) {
        (self.system, self.pointer, self.mayShow, self.excluded, self.show) = (system, pointer, mayShow, excluded, show)
        pointer.onMove = { [weak self] in self?.moved($0) }
        pointer.onPress = { [weak self] in self?.close() }
    }

    func configure(enabled: Bool) {
        if !enabled { close() }
        pointer.watch(enabled)
    }

    /// Waits until the queue is empty (tests).
    func flush() { queue.sync {} }

    func moved(_ to: CGPoint) {
        point = to
        switch hover.moved(to: to, screen: system.screen(at: to)) {
        case .keep: break
        case .rest: startRest()
        case .cancelRest: cancelRest()
        case .stay:
            leaveTimer?.cancel()
            leaveTimer = nil
        case .leave: startLeave()
        }
    }

    /// The pointer is over the panel (its own window: the global monitor does not hear it there).
    func pointerOverPanel(_ inside: Bool) {
        guard hover.shown != nil else { return }
        if inside {
            leaveTimer?.cancel()
            leaveTimer = nil
        } else {
            startLeave()
        }
    }

    /// Every end: nothing under way shows anything any more.
    func close() {
        generation += 1
        cancelRest()
        leaveTimer?.cancel()
        leaveTimer = nil
        guard hover.shown != nil else { return }
        hover.close()
        shownApp = nil
        shownWindows = []
        show(nil)
    }

    /// The user clicked a picture.
    func pick(_ id: UInt32) {
        guard let pid = shownApp, let window = shownWindows.first(where: { $0.id == id }) else { return }
        close()
        let system = self.system
        queue.async { system.raise(window, pid: pid) }
    }

    private func startRest() {
        cancelRest()
        let timer = DispatchWorkItem { [weak self] in self?.rested() }
        restTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHover.rest, execute: timer)
    }

    private func cancelRest() {
        restTimer?.cancel()
        restTimer = nil
        generation += 1
    }

    private func startLeave() {
        guard leaveTimer == nil else { return }
        let timer = DispatchWorkItem { [weak self] in self?.close() }
        leaveTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + DockHover.grace, execute: timer)
    }

    /// The pointer rests: ask what is under it. Internal for tests.
    func rested() {
        restTimer = nil
        guard mayShow(), system.allowed else { return }
        generation += 1
        let mine = generation, at = point, system = self.system, excluded = self.excluded()
        queue.async { [weak self] in
            guard let icon = system.icon(at: at), !excluded.contains(icon.bundleID ?? ""),
                  let screen = system.screen(at: at) else { return }
            let windows = Array(system.windows(of: icon.pid).prefix(Self.most))
            guard !windows.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, mine == self.generation, self.mayShow() else { return }
                let size = Self.panelSize(windows.count, screen: screen)
                let frame = DockHover.place(size, icon: icon.frame, screen: screen)
                self.hover.show(icon: icon.frame, panel: frame)
                self.shownApp = icon.pid
                self.shownWindows = windows
                self.show(DockPreviewPanelState(frame: frame, windows: windows))
            }
        }
    }

    static func panelSize(_ count: Int, screen: CGRect) -> CGSize {
        let cell = CGSize(width: thumbnail.width + 12, height: thumbnail.height + 34)
        let across = max(1, min(count, Int((screen.width - 40) / cell.width)))
        let down = (count + across - 1) / across
        return CGSize(width: CGFloat(across) * cell.width + 12, height: CGFloat(down) * cell.height + 12)
    }
}

/// The real Dock and windows (ScreenCaptureKit for the pictures, Accessibility for the icon and for raising).
final class SystemDockPreviews: DockPreviewSystem {
    private static let answerWithin: Float = 0.2

    var allowed: Bool { CGPreflightScreenCaptureAccess() }
    func requestAccess() { _ = CGRequestScreenCaptureAccess() }

    func screen(at point: CGPoint) -> CGRect? {
        var display = CGDirectDisplayID()
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count == 1 else { return nil }
        return CGDisplayBounds(display)
    }

    func icon(at point: CGPoint) -> DockIcon? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Self.answerWithin)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit,
              Self.value(hit, kAXSubroleAttribute) as? String == "AXApplicationDockItem",
              let url = Self.value(hit, kAXURLAttribute) as? URL,
              let frame = Self.frame(hit) else { return nil }
        let path = url.standardizedFileURL.path
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.standardizedFileURL.path == path }),
              app.processIdentifier != getpid() else { return nil }
        return DockIcon(pid: app.processIdentifier, bundleID: app.bundleIdentifier, frame: frame)
    }

    func windows(of pid: pid_t) -> [DockPreviewWindow] {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            defer { done.signal() }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let mine = content.windows.filter {
                $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60
            }
            for window in mine.prefix(DockPreviewController.most) {
                let configuration = SCStreamConfiguration()
                let scale = min(DockPreviewController.thumbnail.width / window.frame.width,
                                DockPreviewController.thumbnail.height / window.frame.height, 1) * 2
                configuration.width = max(1, Int(window.frame.width * scale))
                configuration.height = max(1, Int(window.frame.height * scale))
                configuration.showsCursor = false
                let image = try? await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
                box.add(DockPreviewWindow(id: window.windowID, title: window.title ?? "", frame: window.frame, image: image))
            }
        }
        // A window server that hangs costs two seconds, once, on this queue only.
        _ = done.wait(timeout: .now() + 2)
        return box.all
    }

    func raise(_ window: DockPreviewWindow, pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let windows = Self.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        // Matched by its place, the one thing both lists have (ADR-0044).
        guard let element = windows.first(where: { candidate in
            guard let frame = Self.frame(candidate) else { return false }
            return abs(frame.minX - window.frame.minX) < 2 && abs(frame.minY - window.frame.minY) < 2
                && abs(frame.width - window.frame.width) < 2 && abs(frame.height - window.frame.height) < 2
        }), AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success else { return }
        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [DockPreviewWindow] = []
        func add(_ window: DockPreviewWindow) { lock.lock(); stored.append(window); lock.unlock() }
        var all: [DockPreviewWindow] { lock.lock(); defer { lock.unlock() }; return stored }
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

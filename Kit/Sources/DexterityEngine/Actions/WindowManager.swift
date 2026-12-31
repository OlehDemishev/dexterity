import AppKit
import DexterityCore

/// The "Snap window" action: the focused window of the front app moves to a half, a quarter, the centre or
/// the whole visible frame of the display it is on. Through Accessibility, like Rectangle and BTT.
///
/// Threads (ADR-0006), as in WindowMinimizer: `snapFocusedWindow` is called on the actions queue. Only a
/// value snapshot (the front app's pid and the displays) is read on main. Every AX call to another app runs
/// here, off main, with a short messaging timeout, so a hung front app never freezes the UI. If Dexterity
/// itself is in front, its key window is moved with AppKit on main, without AX calls to itself.
///
/// The geometry is in `SnapGeometry`. Logs never contain window titles or app names (ADR-0015).
enum WindowManager {
    /// Windows of other apps, compared as AX elements. `memoryLock` guards it.
    private static var memory = WindowMemory<AXUIElement>()
    private static let memoryLock = NSLock()

    /// Where the focused window is to go.
    enum Place {
        case position(SnapPosition)
        case area(GridArea)

        func frame(window: CGRect?, displays: SnapGeometry.Displays, settings: WindowSettings) -> CGRect? {
            switch self {
            case .position(let position):
                return SnapGeometry.targetFrame(for: position, window: window, displays: displays, settings: settings)
            case .area(let area):
                return SnapGeometry.targetFrame(for: area, window: window, displays: displays, settings: settings)
            }
        }
    }

    static func snapFocusedWindow(to place: Place, settings: WindowSettings) {
        var frontPID: pid_t?
        var displays = SnapGeometry.Displays(screens: [], main: nil)
        onMain {
            frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            displays = currentDisplays()
        }
        guard let pid = frontPID else {
            dexLog("Dexterity: snap window: no front app")
            return
        }
        if pid == ProcessInfo.processInfo.processIdentifier {
            onMain { snapOwnWindow(to: place, settings: settings) }
            return
        }
        guard AXIsProcessTrusted() else {
            dexLog("Dexterity: snap window: Accessibility permission is missing")
            return
        }
        let app = AXUIElementCreateApplication(pid)
        AXHelpers.setTimeout(app)
        let (focused, error) = AXHelpers.copyElement(app, kAXFocusedWindowAttribute)
        guard let window = focused else {
            dexLog(error == .noValue
                ? "Dexterity: snap window: the front app has no focused window"
                : "Dexterity: snap window: reading the focused window failed: AX error \(error.rawValue)")
            return
        }
        AXHelpers.setTimeout(window)

        // A window without a readable frame goes to the main display at a default size, as before. But if the
        // app did not answer, stop: guessing could move the window to another display.
        let (current, frameError) = AXHelpers.frame(of: window)
        if current == nil {
            dexLog("Dexterity: snap window: reading the window frame failed: AX error \(frameError.rawValue)")
            if AXHelpers.isFatal(frameError) { return }
        }
        if case .position(.restore) = place {
            guard let before = memoryLock.withLock({ memory.take(window) }) else { return }
            let result = AXHelpers.setFrame(before, of: window)
            if result != .success { dexLog("Dexterity: snap window: setting the frame failed: AX error \(result.rawValue)") }
            return
        }
        guard let target = place.frame(window: current, displays: displays, settings: settings) else {
            dexLog("Dexterity: snap window: no display for it")
            return
        }
        let result = AXHelpers.setFrame(target, of: window)
        if result != .success {
            dexLog("Dexterity: snap window: setting the frame failed: AX error \(result.rawValue)")
        }
        // What the window took, not what was asked: an app may keep its own smallest size.
        if let current {
            let placed = AXHelpers.frame(of: window).0 ?? target
            memoryLock.withLock { memory.moved(window, from: current, to: placed) }
        }
    }

    // MARK: - Main thread

    static func currentDisplays() -> SnapGeometry.Displays {
        func snapshot(_ screen: NSScreen) -> SnapGeometry.Screen {
            SnapGeometry.Screen(frame: screen.frame, visibleFrame: screen.visibleFrame)
        }
        return SnapGeometry.Displays(screens: NSScreen.screens.map(snapshot), main: NSScreen.main.map(snapshot))
    }

    /// Dexterity's own key window, with AppKit: AX would make Dexterity query its own main thread.
    private static func snapOwnWindow(to place: Place, settings: WindowSettings) {
        guard let window = NSApp.keyWindow, window.isVisible, !window.styleMask.contains(.fullScreen) else {
            dexLog("Dexterity: snap window: no Dexterity window can be moved")
            return
        }
        let displays = currentDisplays()
        let current = SnapGeometry.axRect(fromCocoa: window.frame, primaryHeight: displays.primaryHeight)
        guard var target = place.frame(window: current, displays: displays, settings: settings) else {
            dexLog("Dexterity: snap window: no display for it")
            return
        }
        // A window that cannot be resized only moves, as AX would leave its size alone.
        if !window.styleMask.contains(.resizable) { target.size = current.size }
        window.setFrame(SnapGeometry.axRect(fromCocoa: target, primaryHeight: displays.primaryHeight), display: true)
    }
}

/// The windows module: window snapping and minimizing actions (ADR-0002). Step 4 adds layouts, Alt-Tab, Dock previews.
final class WindowsModule: DexterityModule {
    let id = "windows"
    var title: String { Loc.string("Windows", comment: "Section of the action list: actions on windows. Also the windows module's name in a tile of the Overview.") }
    let requiredPermissions: [Permission] = [.accessibility]
    private(set) var isRunning = false
    private let handler = WindowActionHandler()

    var actionHandlers: [ActionHandler] { [handler] }

    func update(_ settings: WindowSettings) { handler.settings = settings }

    func start(context: ModuleContext) -> Bool {
        handler.settings = WindowSettings(settings: context.settings)
        isRunning = missingPermissions.isEmpty
        return isRunning
    }

    func stop() {
        isRunning = false
    }
}

final class WindowActionHandler: ActionHandler {
    /// Set on main, read on the actions queue.
    private let lock = NSLock()
    private var stored = WindowSettings()
    var settings: WindowSettings {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func handles(_ action: Action) -> Bool {
        switch action {
        case .snapWindow, .snapToArea, .minimizeFrontWindow: return true
        default: return false
        }
    }

    func perform(_ action: Action) {
        switch action {
        // Neither is wrapped in onMain: AX calls to another app stay on the actions queue (ADR-0006).
        case .snapWindow(let position):
            WindowManager.snapFocusedWindow(to: .position(position), settings: settings)
        case .snapToArea(let area):
            WindowManager.snapFocusedWindow(to: .area(area), settings: settings)
        case .minimizeFrontWindow:
            WindowMinimizer.minimizeFrontWindow()
        default:
            break
        }
    }
}

/// The action that puts a saved layout back (ADR-0066 point 5); the engine has the layouts.
final class WindowLayoutActionHandler: ActionHandler {
    private let restore: (String) -> Void

    init(restore: @escaping (String) -> Void) {
        self.restore = restore
    }

    func handles(_ action: Action) -> Bool {
        if case .restoreLayout = action { return true }
        return false
    }

    func perform(_ action: Action) {
        if case .restoreLayout(let name) = action { restore(name) }
    }
}

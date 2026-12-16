import AppKit
import DexterityCore

/// Window control through the Accessibility API (like Rectangle and BTT).
///
/// Coordinate systems:
/// - AX: origin at the TOP-left of the primary screen, Y grows down;
/// - Cocoa (NSScreen): origin at the BOTTOM-left of the primary screen, Y grows up.
enum WindowManager {
    static func snapFocusedWindow(to position: SnapPosition) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = element(axApp, kAXFocusedWindowAttribute) else { return }

        let current = frame(of: window)
        guard let screen = screen(containing: current) ?? NSScreen.main else { return }
        let visible = axRect(fromCocoa: screen.visibleFrame)
        setFrame(target(for: position, in: visible, current: current), of: window)
    }

    /// Sends the front window of the front app to the Dock by setting AXMinimized (#19). Not Cmd-M:
    /// apps can remap it. The focused window, or the main window if none is focused. No window, or one
    /// that cannot be minimized (a panel, a full-screen window): nothing happens. Logs never contain
    /// window titles or app names (ADR-0015).
    static func minimizeFrontWindow() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = element(axApp, kAXFocusedWindowAttribute) ?? element(axApp, kAXMainWindowAttribute) else {
            NSLog("Dexterity: minimize window: the front app has no window")
            return
        }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXMinimizedAttribute as CFString, &settable) == .success,
              settable.boolValue
        else {
            NSLog("Dexterity: minimize window: the front window cannot be minimized")
            return
        }
        let result = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        if result != .success {
            NSLog("Dexterity: minimize window failed: AX error \(result.rawValue)")
        }
    }

    // MARK: - Geometry

    private static func target(for position: SnapPosition, in v: CGRect, current: CGRect?) -> CGRect {
        let halfW = v.width / 2
        let halfH = v.height / 2
        switch position {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        case .rightHalf: return CGRect(x: v.minX + halfW, y: v.minY, width: halfW, height: v.height)
        case .topHalf: return CGRect(x: v.minX, y: v.minY, width: v.width, height: halfH)
        case .bottomHalf: return CGRect(x: v.minX, y: v.minY + halfH, width: v.width, height: halfH)
        case .topLeft: return CGRect(x: v.minX, y: v.minY, width: halfW, height: halfH)
        case .topRight: return CGRect(x: v.minX + halfW, y: v.minY, width: halfW, height: halfH)
        case .bottomLeft: return CGRect(x: v.minX, y: v.minY + halfH, width: halfW, height: halfH)
        case .bottomRight: return CGRect(x: v.minX + halfW, y: v.minY + halfH, width: halfW, height: halfH)
        case .maximize: return v
        case .center:
            let size = current?.size ?? CGSize(width: v.width * 0.6, height: v.height * 0.6)
            let width = min(size.width, v.width)
            let height = min(size.height, v.height)
            return CGRect(x: v.midX - width / 2, y: v.midY - height / 2, width: width, height: height)
        }
    }

    private static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    private static func axRect(fromCocoa rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func screen(containing axFrame: CGRect?) -> NSScreen? {
        guard let axFrame else { return nil }
        let center = CGPoint(x: axFrame.midX, y: primaryScreenHeight - axFrame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    // MARK: - Accessibility

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func axValue(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        return (value as! AXValue)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let positionValue = axValue(window, kAXPositionAttribute),
              let sizeValue = axValue(window, kAXSizeAttribute)
        else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func setFrame(_ rect: CGRect, of window: AXUIElement) {
        var origin = rect.origin
        var size = rect.size
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        // Set the position again: some apps clamp the size against the old position.
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
    }
}

/// The windows module: window snapping and minimizing actions (ADR-0002). Step 4 adds layouts, Alt-Tab, Dock previews.
final class WindowsModule: DexterityModule {
    let id = "windows"
    let title = "Windows"
    let requiredPermissions: [Permission] = [.accessibility]
    private(set) var isRunning = false
    private let handler = WindowActionHandler()

    var actionHandlers: [ActionHandler] { [handler] }

    func start(context: ModuleContext) -> Bool {
        isRunning = missingPermissions.isEmpty
        return isRunning
    }

    func stop() {
        isRunning = false
    }
}

final class WindowActionHandler: ActionHandler {
    func handles(_ action: Action) -> Bool {
        switch action {
        case .snapWindow, .minimizeFrontWindow: return true
        default: return false
        }
    }

    func perform(_ action: Action) {
        switch action {
        case .snapWindow(let position):
            onMain { WindowManager.snapFocusedWindow(to: position) }
        case .minimizeFrontWindow:
            onMain { WindowManager.minimizeFrontWindow() }
        default:
            break
        }
    }
}

import AppKit

/// macOS permissions (TCC). They are tied to the app's code signature: sign every build with the
/// Developer ID (ADR-0029), otherwise each rebuild looks like a new app and the grants disappear.
public enum Permissions {
    public static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    public static var isInputMonitoringGranted: Bool {
        CGPreflightListenEventAccess()
    }

    public static func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
    }

    public static var isScreenRecordingGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    public static func openSettings(for permission: Permission) {
        let anchor: String
        switch permission {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .inputMonitoring: anchor = "Privacy_ListenEvent"
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Keeps the frontmost app's bundle ID readable from the input thread without touching AppKit there.
final class FrontAppTracker {
    let bundleID = Atomic<String?>(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    private var observer: NSObjectProtocol?

    init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.bundleID.set(app?.bundleIdentifier)
        }
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}

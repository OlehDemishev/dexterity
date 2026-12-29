import AppKit
import DexterityCore

/// macOS permissions (TCC). They are tied to the app's code signature: sign every build with the
/// Developer ID (ADR-0029), otherwise each rebuild looks like a new app and the grants disappear.
public enum Permissions {
    /// Allowed in every app. Where macOS can allow single apps only (27.3, #156), that is not enough. Asked every time: the access
    /// can change at any moment.
    public static var isAccessibilityTrusted: Bool {
        fullAccessCheck(prompt: false) ?? AXIsProcessTrusted()
    }

    public static var accessibilityAccess: AccessibilityAccess {
        AccessibilityAccess(full: fullAccessCheck(prompt: false), plain: { AXIsProcessTrusted() })
    }

    public static func requestAccessibility() {
        if fullAccessCheck(prompt: true) == nil {
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }

    private static var promptKey: String { kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String }

    /// Whether every application is allowed; with `prompt`, macOS is asked for all of them. nil where macOS has no such check.
    private static func fullAccessCheck(prompt: Bool) -> Bool? {
        guard let target = allApplicationsTarget else { return nil }
        var options: [String: Any] = [target.key: target.value]
        if prompt { options[promptKey] = true }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// `kAXTrustedCheckOptionTargetBundleIdentifier` and `kAXTrustedCheckTargetAllApplications`, looked up once. CI's SDK does not
    /// declare them, so they are found at run time.
    private static let allApplicationsTarget: (key: String, value: CFString)? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY) else {
            return nil
        }
        func constant(_ name: String) -> CFString? {
            dlsym(handle, name).flatMap { $0.load(as: Unmanaged<CFString>?.self)?.takeUnretainedValue() }
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let value = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (key as String, value)
    }()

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
    /// Grows with every app that comes to the front, so that going away and back is seen.
    let activations = Counter()
    /// Counts every change of the app in front, after `bundleID` was written (#132).
    private let changes: ContextChanges?

    /// `follows` false: only `activated` changes it, so a test does not depend on the apps used on the Mac meanwhile.
    init(changes: ContextChanges? = nil, follows: Bool = true) {
        self.changes = changes
        guard follows else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.activated(app?.bundleIdentifier)
        }
    }

    /// Main thread: called with the app that was in front and the one now in front.
    var onChange: ((_ old: String?, _ new: String?) -> Void)?

    /// Main thread. Another app came to the front.
    func activated(_ bundleID: String?) {
        dispatchPrecondition(condition: .onQueue(.main))
        let old = self.bundleID.value
        self.bundleID.set(bundleID)
        activations.increment()
        if bundleID != old { changes?.note() }
        onChange?(old, bundleID)
    }

    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}

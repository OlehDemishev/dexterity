import AppKit
import DexterityCore
import DexterityEngine

/// The window that leads through macOS 27.3's way of allowing Dexterity (#156). macOS may show no prompt there, so Dexterity
/// guides the user itself. Before 27.3 the window is never opened: macOS's own prompt does. What it shows comes with the status,
/// which the engine keeps current while the permission is missing: no timer here.
final class AccessModel: ObservableObject {
    /// The status of the first launch was looked at: the window never opens by itself after that.
    private var lookedAtLaunch = false
    /// The window opened by itself and may still have to be put in front. False for a window nobody presented (pictures).
    private var showsQuietly = false
    private let windowTracker = SceneWindowTracker()

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    /// The "Allow Access…" buttons: asks macOS, and on 27.3 and later also opens the window.
    func allow(open: () -> Void) {
        // From here on the user has seen to it: nothing opens by itself any more.
        lookedAtLaunch = true
        app.run(.requestAccessibility)
        if AccessibilityPane.current == .protectionOverride { present(byUser: true, open: open) }
    }

    /// Once per launch, when the permission is missing (the engine has asked macOS for it already).
    func presentAtLaunch(open: () -> Void) {
        guard !lookedAtLaunch, let access = app.status.accessibility else { return }
        lookedAtLaunch = true
        if access != .all, AccessibilityPane.current == .protectionOverride { present(byUser: false, open: open) }
    }

    private func present(byUser: Bool, open: () -> Void) {
        showsQuietly = !byUser
        open()
        if byUser {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // SwiftUI orders the window a moment after `openWindow` returns.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self else { return }
                showQuietly()
                // Shown: later changes of the status never put it over System Settings. Without a window yet, `attach` shows it.
                if windowTracker.window != nil { showsQuietly = false }
            }
        }
    }

    /// The NSWindow of the scene, once it exists.
    func attach(_ window: NSWindow) {
        windowTracker.attach(window)
        showQuietly()
    }

    /// At launch Dexterity is not the active app: the window is put in front without taking the keyboard.
    private func showQuietly() {
        if showsQuietly { windowTracker.window?.orderFrontRegardless() }
    }

    func openSettings() {
        Permissions.openSettings(for: .accessibility)
    }

    func showInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}

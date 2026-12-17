import AppKit
import SwiftUI

/// Follows the NSWindow of a SwiftUI `Window` scene. Opening and closing are read from the window itself,
/// not from `onAppear` and `onDisappear`: SwiftUI keeps the window and its views when the window is closed
/// and has been seen to skip both calls when it is opened again (#31). Main thread only.
final class SceneWindowTracker {
    /// The window was shown after being closed (or for the first time), whatever opened it.
    var onOpen: (() -> Void)?
    /// The window is about to close (close button, Cmd-W, `dismiss`).
    var onClose: (() -> Void)?

    private(set) weak var window: NSWindow?
    /// Between `onOpen` and the next close.
    private(set) var isOpen = false
    private var observers: [NSObjectProtocol] = []

    /// Starts following `window`. Called again with the same window it does nothing; with a new one (SwiftUI
    /// made a new window) it follows that one instead.
    func attach(_ window: NSWindow) {
        guard window !== self.window else { return }
        stopObserving()
        self.window = window
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.closed()
            },
            // Ordered on screen again after a close. Also sent on un-minimizing and on Space changes,
            // which do not count: `isOpen` is still true then.
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                self?.openedIfVisible()
            },
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.openedIfVisible()
            }
        ]
        openedIfVisible()
    }

    private func openedIfVisible() {
        guard !isOpen, let window, window.isVisible else { return }
        isOpen = true
        onOpen?()
    }

    private func closed() {
        isOpen = false
        onClose?()
    }

    private func stopObserving() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    deinit {
        stopObserving()
    }
}

/// Hands over the NSWindow a SwiftUI view is in, once it is in one. Put it in the window's `background`.
struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { found(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

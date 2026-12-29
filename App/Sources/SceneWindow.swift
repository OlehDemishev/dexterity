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
        // Whatever the old window was, this one has not been reported as open yet.
        isOpen = false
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

/// Hands over the NSWindow a SwiftUI view is in, each time it is put in one. Put it in the window's
/// `background`.
struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> FinderView {
        FinderView(found: found)
    }

    func updateNSView(_ view: FinderView, context: Context) {
        view.found = found
    }

    final class FinderView: NSView {
        var found: (NSWindow) -> Void

        init(found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Not now: SwiftUI is in the middle of an update.
            DispatchQueue.main.async { [weak self] in
                if let self, let window = self.window { self.found(window) }
            }
        }
    }
}

/// Says whether the view is on screen: in a window, and that window visible (or whatever `sees` asks of it). For the window
/// under the menu bar icon, which is ordered out, not closed, when it goes, and keeps its views, so `onDisappear` cannot be relied
/// on (as with #31).
final class VisibilityTracker {
    private let changed: (Bool) -> Void
    private(set) var isVisible = false
    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var visibility: NSKeyValueObservation?
    /// Looks again while visible, so the end is seen even if macOS says nothing as the window goes: nothing is there afterwards.
    private var again: Timer?
    private let interval: TimeInterval
    private let sees: (NSWindow) -> Bool

    init(interval: TimeInterval = 2, sees: @escaping (NSWindow) -> Bool = { $0.isVisible }, changed: @escaping (Bool) -> Void) {
        self.interval = interval
        self.sees = sees
        self.changed = changed
    }

    /// nil: the view is in no window any more.
    func attach(_ window: NSWindow?) {
        // `self.window` is weak: nil must still end what a window that is gone began.
        if let window, window === self.window { return }
        detach()
        guard let window else { return report(false) }
        self.window = window
        let center = NotificationCenter.default
        observers = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification].map { name in
            center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.look() }
        }
        observers += [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.look() }
        }
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            // Still visible as this is sent.
            self?.report(false)
        })
        // Ordering a window out sends no notification of its own.
        visibility = window.observe(\.isVisible) { [weak self] _, _ in self?.look() }
        look()
    }

    func look() { report(window.map(sees) ?? false) }

    private func report(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        again?.invalidate()
        again = nil
        if visible {
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.look() }
            timer.tolerance = interval / 4
            RunLoop.main.add(timer, forMode: .common)
            again = timer
        }
        changed(visible)
    }

    private func detach() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        visibility = nil
        window = nil
    }

    deinit {
        again?.invalidate()
        detach()
    }
}

/// Put it in a view's `background`.
struct WindowVisibility: NSViewRepresentable {
    var sees: (NSWindow) -> Bool = { $0.isVisible }
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        TrackingView(sees: sees, changed: changed)
    }

    func updateNSView(_ view: TrackingView, context: Context) {}

    static func dismantleNSView(_ view: TrackingView, coordinator: ()) {
        view.tracker.attach(nil)
    }

    final class TrackingView: NSView {
        let tracker: VisibilityTracker

        init(sees: @escaping (NSWindow) -> Bool, changed: @escaping (Bool) -> Void) {
            // Not at once: SwiftUI may be in the middle of an update. In the order they happened.
            tracker = VisibilityTracker(sees: sees) { visible in DispatchQueue.main.async { changed(visible) } }
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tracker.attach(window)
        }
    }
}

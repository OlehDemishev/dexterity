import AppKit
import ApplicationServices
import DexterityCore

/// The windows a window switch lists and raises (#88, ADR-0044). A protocol, so tests use a fake and never see or move
/// this Mac's real windows. Every call blocks and is made off the input thread and off main.
///
/// A list belongs to a `token` (the slide that asked for it). What it learned about each window beyond the
/// `WindowSwitchEntry` (the Accessibility element, which is the window itself) stays inside the list object, keyed by
/// the token, until `forget`: the entry the panel shows and the window that is raised are the same window.
protocol WindowListing: AnyObject {
    /// The windows of regular apps on the current Space, front to back: not minimized, not hidden, not Dexterity's.
    /// Needs the Accessibility permission for titles; the caller does not ask without it.
    func list(token: UInt64) -> [WindowSwitchEntry]
    /// Brings exactly that window of that list to the front, then its app. False if it is gone (nothing else is
    /// raised instead).
    ///
    /// Contract: `list` and `raise` block (Accessibility calls to other apps). `forget` is quick, never blocks and
    /// never calls back; it still must not run on the input thread, since letting go of an element is a call too.
    func raise(_ entry: WindowSwitchEntry, token: UInt64) -> Bool
    /// The list of `token` is not needed any more (the switch ended, was picked or a newer list replaced it).
    func forget(token: UInt64)
}

/// No windows, nothing raised: the default outside `EngineDependencies.live`.
final class NoWindowList: WindowListing {
    func list(token: UInt64) -> [WindowSwitchEntry] { [] }
    func raise(_ entry: WindowSwitchEntry, token: UInt64) -> Bool { false }
    func forget(token: UInt64) {}
}

/// A window the window server shows (`CGWindowListCopyWindowInfo`): its order, owner and place. Its name is empty
/// without the Screen Recording permission, which Dexterity never needs: titles come from Accessibility.
struct WindowCandidate: Equatable {
    var windowNumber: UInt32
    var pid: Int32
    var appName: String
    var bundleID: String?
    var frame: CGRect
}

/// What an app says about one of its windows through Accessibility. `element` is the window itself (an
/// `AXUIElement` in the real sources): it never leaves the engine's list.
struct WindowDescription {
    var title: String
    var frame: CGRect
    var minimized = false
    var element: AnyObject?

    init(title: String, frame: CGRect, minimized: Bool = false, element: AnyObject? = nil) {
        self.title = title
        self.frame = frame
        self.minimized = minimized
        self.element = element
    }
}

/// What one app answered: its windows, and whether it told all of them (an app that began to time out did not).
struct AppWindows {
    var windows: [WindowDescription]
    var complete = true
}

/// Where the list takes its facts from. Tests give fakes; `SystemWindowSources` is the real one.
protocol WindowSources: AnyObject {
    /// On-screen windows of regular, visible apps other than Dexterity, front to back.
    func candidates() -> [WindowCandidate]
    /// The app's windows through Accessibility, or nil if it did not answer. Blocks as long as the app does, but
    /// asks nothing more after its first timeout or once `deadline` has passed. `titles: false` reads frames only.
    func windows(pid: Int32, titles: Bool, deadline: TimeInterval) -> AppWindows?
    /// Raises that window (an element this source gave) and, only if that worked, brings its app to the front.
    func raise(_ element: AnyObject) -> Bool
}

/// Builds the list: order and owners from the window server, titles and the windows themselves from the apps
/// (ADR-0044).
///
/// A window is matched to what its app says by position and size (public API only), once, when the list is made: the
/// element found then is the one raised later. Every app is asked at the same time and none for longer than
/// `perAppTimeout`: an app that does not answer keeps its windows in the list under the app's name. An app that did
/// answer and does not know a candidate window (a helper window nobody can switch to) loses it from the list.
/// Nothing here is logged: titles are private.
final class WindowListBuilder: WindowListing {
    private enum Handle {
        case element(AnyObject)
        /// The app did not answer in time: its window is looked for again by frame, if raised.
        case unanswered
    }

    private let sources: WindowSources
    let perAppTimeout: TimeInterval
    private let lock = NSLock()
    private var handles: [UInt64: [UInt32: Handle]] = [:]

    init(sources: WindowSources, perAppTimeout: TimeInterval = 0.4) {
        self.sources = sources
        self.perAppTimeout = perAppTimeout
    }

    /// Frames from the window server and from Accessibility agree to within this many points.
    static let frameTolerance: CGFloat = 3

    func list(token: UInt64) -> [WindowSwitchEntry] {
        let candidates = sources.candidates()
        let answers = ask(Set(candidates.map(\.pid)), titles: true)
        var taken: [Int32: Set<Int>] = [:]
        var entries: [WindowSwitchEntry] = []
        var found: [UInt32: Handle] = [:]
        for candidate in candidates {
            var title = ""
            if let answer = answers[candidate.pid] {
                // A minimized window is never the one on screen.
                var blocked = taken[candidate.pid] ?? []
                for (index, window) in answer.windows.enumerated() where window.minimized { blocked.insert(index) }
                if let match = Self.match(candidate.frame, in: answer.windows, excluding: blocked) {
                    taken[candidate.pid, default: []].insert(match)
                    title = answer.windows[match].title
                    if let element = answer.windows[match].element { found[candidate.windowNumber] = .element(element) }
                } else if answer.complete {
                    continue
                } else {
                    found[candidate.windowNumber] = .unanswered
                }
            } else {
                found[candidate.windowNumber] = .unanswered
            }
            entries.append(WindowSwitchEntry(windowNumber: candidate.windowNumber, pid: candidate.pid,
                                             appName: candidate.appName, bundleID: candidate.bundleID, title: title,
                                             frame: candidate.frame))
        }
        lock.lock()
        let replaced = handles[token]
        handles[token] = found
        lock.unlock()
        // Elements of a list this one replaces are released here, outside the lock.
        withExtendedLifetime(replaced) {}
        return entries
    }

    func raise(_ entry: WindowSwitchEntry, token: UInt64) -> Bool {
        lock.lock()
        let handle = handles[token]?[entry.windowNumber]
        lock.unlock()
        switch handle {
        case .element(let element)?:
            // The window itself. If it is gone (closed, process ended, pid reused) this fails: nothing else is raised.
            return sources.raise(element)
        case .unanswered?:
            return raiseByFrame(entry)
        case nil:
            return false
        }
    }

    func forget(token: UInt64) {
        lock.lock()
        let removed = handles.removeValue(forKey: token)
        lock.unlock()
        // Released after the unlock: quick, and the lock is never held while an element goes.
        withExtendedLifetime(removed) {}
    }

    /// For a window whose app did not answer when the list was made: asks again, frames only (never titles), and
    /// raises only if exactly one window that is not minimized is where the list saw it.
    private func raiseByFrame(_ entry: WindowSwitchEntry) -> Bool {
        guard let answer = sources.windows(pid: entry.pid, titles: false, deadline: ProcessInfo.processInfo.systemUptime + perAppTimeout)
        else { return false }
        // A partial answer proves nothing about "exactly one": raise nothing.
        guard answer.complete else { return false }
        let same = answer.windows.filter { window in
            !window.minimized && window.element != nil
                && Self.match(entry.frame, in: [window], excluding: []) != nil
        }
        guard same.count == 1, let element = same[0].element else { return false }
        return sources.raise(element)
    }

    /// The index in `windows` of the one at `frame` that is not `used` yet: the closest within the tolerance.
    static func match(_ frame: CGRect, in windows: [WindowDescription], excluding used: Set<Int>) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, window) in windows.enumerated() where !used.contains(index) {
            let distance = max(abs(window.frame.minX - frame.minX), abs(window.frame.minY - frame.minY),
                               abs(window.frame.width - frame.width), abs(window.frame.height - frame.height))
            guard distance <= frameTolerance else { continue }
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        return best?.index
    }

    /// Asks every app at once and takes what has come back when the time is up. An app that has not answered by
    /// then is not in the result.
    private func ask(_ pids: Set<Int32>, titles: Bool) -> [Int32: AppWindows] {
        guard !pids.isEmpty else { return [:] }
        let box = AnswerBox()
        let group = DispatchGroup()
        let deadline = ProcessInfo.processInfo.systemUptime + perAppTimeout
        for pid in pids {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async { [sources] in
                if let answer = sources.windows(pid: pid, titles: titles, deadline: deadline) { box.set(pid, answer) }
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + perAppTimeout)
        return box.take()
    }

    /// What the apps said, safe to fill from many threads and to read once. A late answer after `take` is dropped.
    private final class AnswerBox: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int32: AppWindows] = [:]
        private var taken = false

        func set(_ pid: Int32, _ answer: AppWindows) {
            lock.lock()
            defer { lock.unlock() }
            if !taken { values[pid] = answer }
        }

        func take() -> [Int32: AppWindows] {
            lock.lock()
            defer { lock.unlock() }
            taken = true
            return values
        }
    }
}

/// The real window server and Accessibility. Never created in tests.
final class SystemWindowSources: WindowSources {
    /// A window smaller than this is no window to switch to (a toolbar sliver, a shadow).
    static let smallest: CGFloat = 40

    func candidates() -> [WindowCandidate] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return Self.candidates(from: info, own: ProcessInfo.processInfo.processIdentifier) { pid in
            // Only regular apps that are not hidden: not menu bar apps, helpers or background agents.
            guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, !app.isHidden
            else { return nil }
            return (app.localizedName ?? "", app.bundleIdentifier)
        }
    }

    /// The window server's list (front to back) as candidates: ordinary windows (layer 0) that can be seen, of apps
    /// `app` accepts (nil: not one to switch to), never `own` (Dexterity's). Pure, so a test can feed it dictionaries.
    static func candidates(from info: [[String: Any]], own: Int32,
                           app: (Int32) -> (name: String, bundleID: String?)?) -> [WindowCandidate] {
        var apps: [Int32: (name: String, bundleID: String?)?] = [:]
        var result: [WindowCandidate] = []
        for window in info {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let number = window[kCGWindowNumber as String] as? UInt32,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32, pid != own,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width >= smallest, frame.height >= smallest else { continue }
            if let alpha = window[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
            if apps[pid] == nil { apps[pid] = .some(app(pid)) }
            guard let known = apps[pid], let owner = known else { continue }
            result.append(WindowCandidate(windowNumber: number, pid: pid, appName: owner.name,
                                          bundleID: owner.bundleID, frame: frame))
        }
        return result
    }

    func windows(pid: Int32, titles: Bool, deadline: TimeInterval) -> AppWindows? {
        guard ProcessInfo.processInfo.systemUptime < deadline, let windows = Self.axWindows(of: pid) else { return nil }
        return Self.collect(windows, deadline: deadline, now: { ProcessInfo.processInfo.systemUptime }) { window in
            // Frame first: it is what matching needs, and a title is never read for a fallback search.
            let (frame, frameError) = AXHelpers.frame(of: window)
            if Self.stopsTheApp(frameError) { return .cannotComplete }
            // A window that has just closed (invalidUIElement) is left out; the app's other windows are still read.
            guard let frame else { return .skipped }
            var minimized = false
            var value: CFTypeRef?
            let minimizedError = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
            if Self.stopsTheApp(minimizedError) { return .cannotComplete }
            if minimizedError == .invalidUIElement { return .skipped }
            if minimizedError == .success, let flag = value as? Bool { minimized = flag }
            var title = ""
            if titles {
                var text: CFTypeRef?
                let titleError = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &text)
                if Self.stopsTheApp(titleError) { return .cannotComplete }
                if titleError == .invalidUIElement { return .skipped }
                if titleError == .success, let string = text as? String { title = string }
            }
            return .window(WindowDescription(title: title, frame: frame, minimized: minimized, element: window))
        }
    }

    /// Only an app that does not answer, or the missing permission, stops asking it: one window gone
    /// (`invalidUIElement`) is just that window. `AXHelpers.isFatal` also counts it, for the window actions.
    static func stopsTheApp(_ error: AXError) -> Bool {
        error == .cannotComplete || error == .apiDisabled
    }

    /// One window read.
    enum Read {
        case window(WindowDescription)
        /// Not a window to match (no frame): left out, the app is fine.
        case skipped
        /// The app did not answer in time (or the window is gone): every further call would wait as long.
        case cannotComplete
    }

    /// Reads the windows one by one and stops asking after the first timeout and once `deadline` has passed: what
    /// is read until then is the answer, marked incomplete if the rest was not asked. Generic and pure, so a test can
    /// count the reads.
    static func collect<Window>(_ windows: [Window], deadline: TimeInterval, now: () -> TimeInterval,
                                read: (Window) -> Read) -> AppWindows {
        var result: [WindowDescription] = []
        for window in windows {
            if now() >= deadline { return AppWindows(windows: result, complete: false) }
            switch read(window) {
            case .window(let description): result.append(description)
            case .skipped: continue
            case .cannotComplete: return AppWindows(windows: result, complete: false)
            }
        }
        return AppWindows(windows: result, complete: true)
    }

    /// The app's windows, each with a short messaging timeout, or nil if it did not answer.
    static func axWindows(of pid: Int32) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        for window in windows { AXUIElementSetMessagingTimeout(window, 0.3) }
        return windows
    }

    /// Raises the window itself, makes it the app's main window, and only after the raise worked brings the app to the
    /// front. False if the window is gone or the app does not answer.
    func raise(_ element: AnyObject) -> Bool {
        guard AXIsProcessTrusted(), CFGetTypeID(element) == AXUIElementGetTypeID() else { return false }
        let window = element as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.3)
        // Minimized since the list was made: nothing is done (raising it would un-minimize or do nothing useful).
        if AXHelpers.boolAttribute(window, kAXMinimizedAttribute as String) == true { return false }
        guard AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success else { return false }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return true }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        return true
    }
}

/// The live list: `WindowListBuilder` over the real sources.
enum LiveWindowList {
    static func make() -> WindowListing {
        WindowListBuilder(sources: SystemWindowSources())
    }
}

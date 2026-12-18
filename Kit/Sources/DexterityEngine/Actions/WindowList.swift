import AppKit
import ApplicationServices
import DexterityCore

/// The windows a window switch lists and raises (#88, ADR-0044). A protocol, so tests use a fake and never see or move
/// this Mac's real windows. Both calls block and are made off the input thread and off main.
protocol WindowListing: AnyObject {
    /// The windows of regular apps on the current Space, front to back: not minimized, not hidden, not Dexterity's.
    /// Needs the Accessibility permission for titles; the caller does not ask without it.
    func list() -> [WindowSwitchEntry]
    /// Brings the window to the front and its app with it. False if the window is gone.
    func raise(_ entry: WindowSwitchEntry) -> Bool
}

/// No windows, nothing raised: the default outside `EngineDependencies.live`.
final class NoWindowList: WindowListing {
    func list() -> [WindowSwitchEntry] { [] }
    func raise(_ entry: WindowSwitchEntry) -> Bool { false }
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

/// What an app says about one of its windows through Accessibility.
struct WindowDescription: Equatable {
    var title: String
    var frame: CGRect
}

/// Where the list takes its facts from. Tests give fakes; `SystemWindowSources` is the real one.
protocol WindowSources: AnyObject {
    /// On-screen windows of regular, visible apps other than Dexterity, front to back.
    func candidates() -> [WindowCandidate]
    /// The app's windows through Accessibility. Blocks as long as the app does.
    func descriptions(pid: Int32) -> [WindowDescription]
}

/// Builds the list: order and owners from the window server, titles from the apps (ADR-0044).
///
/// A window is matched to what its app says by position and size (public API only). Every app is asked at the same
/// time and none for longer than `perAppTimeout`: an app that hangs only loses its titles (its windows are listed
/// under the app's name), it never delays the list. Nothing here is logged: titles are private.
final class WindowListBuilder: WindowListing {
    private let sources: WindowSources
    let perAppTimeout: TimeInterval
    private let raiser: (WindowSwitchEntry) -> Bool

    init(sources: WindowSources, perAppTimeout: TimeInterval = 0.4,
         raiser: @escaping (WindowSwitchEntry) -> Bool = { _ in false }) {
        self.sources = sources
        self.perAppTimeout = perAppTimeout
        self.raiser = raiser
    }

    /// Frames from the window server and from Accessibility agree to within this many points.
    static let frameTolerance: CGFloat = 3

    func list() -> [WindowSwitchEntry] {
        let candidates = sources.candidates()
        let described = describe(Set(candidates.map(\.pid)))
        var taken: [Int32: Set<Int>] = [:]
        return candidates.map { candidate in
            var title = ""
            if let windows = described[candidate.pid] {
                let used = taken[candidate.pid] ?? []
                if let match = Self.match(candidate.frame, in: windows, excluding: used) {
                    taken[candidate.pid, default: []].insert(match)
                    title = windows[match].title
                }
            }
            return WindowSwitchEntry(windowNumber: candidate.windowNumber, pid: candidate.pid, appName: candidate.appName,
                                     bundleID: candidate.bundleID, title: title, frame: candidate.frame)
        }
    }

    func raise(_ entry: WindowSwitchEntry) -> Bool { raiser(entry) }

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

    /// Asks every app at once and takes what has come back when the time is up.
    private func describe(_ pids: Set<Int32>) -> [Int32: [WindowDescription]] {
        guard !pids.isEmpty else { return [:] }
        let box = DescriptionBox()
        let group = DispatchGroup()
        for pid in pids {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async { [sources] in
                let windows = sources.descriptions(pid: pid)
                box.set(pid, windows)
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + perAppTimeout)
        return box.take()
    }

    /// What the apps said, safe to fill from many threads and to read once. A late answer after `take` is dropped.
    private final class DescriptionBox: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int32: [WindowDescription]] = [:]
        private var taken = false

        func set(_ pid: Int32, _ windows: [WindowDescription]) {
            lock.lock()
            defer { lock.unlock() }
            if !taken { values[pid] = windows }
        }

        func take() -> [Int32: [WindowDescription]] {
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

    func descriptions(pid: Int32) -> [WindowDescription] {
        guard let windows = Self.axWindows(of: pid) else { return [] }
        return windows.compactMap { window in
            guard let frame = AXHelpers.frame(of: window).0 else { return nil }
            return WindowDescription(title: Self.title(of: window), frame: frame)
        }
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

    static func title(of window: AXUIElement) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success,
              let title = value as? String else { return "" }
        return title
    }
}

/// The live list: `WindowListBuilder` over the real sources, and the raise through Accessibility.
enum LiveWindowList {
    static func make() -> WindowListing {
        WindowListBuilder(sources: SystemWindowSources(), raiser: raise)
    }

    /// Raises the window (found again by app and frame, since a window number is not an Accessibility value), makes it
    /// the app's main window and brings the app to the front. False if the window is gone or the app does not answer.
    static func raise(_ entry: WindowSwitchEntry) -> Bool {
        guard AXIsProcessTrusted(), let windows = SystemWindowSources.axWindows(of: entry.pid) else { return false }
        let descriptions = windows.map {
            WindowDescription(title: SystemWindowSources.title(of: $0), frame: AXHelpers.frame(of: $0).0 ?? .null)
        }
        // Same place and size; of several alike, the one with the title the list saw.
        let alike = descriptions.indices.filter {
            WindowListBuilder.match(entry.frame, in: [descriptions[$0]], excluding: []) != nil
        }
        guard let index = alike.first(where: { descriptions[$0].title == entry.title }) ?? alike.first else { return false }
        let window = windows[index]
        guard AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success else { return false }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let app = AXUIElementCreateApplication(entry.pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        return true
    }
}

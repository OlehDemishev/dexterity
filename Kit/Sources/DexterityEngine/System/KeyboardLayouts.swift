import Carbon.HIToolbox
import DexterityCore
import Foundation

/// The keyboard layouts and the switch between them (#110, ADR-0055). Main thread only: TIS asks for it. Nothing here is ever
/// logged (ADR-0055 point 9).
protocol KeyboardLayoutSwitching: AnyObject {
    /// The keyboard input sources that are switched on and can be selected, in macOS's order.
    func layouts() -> [KeyboardLayoutInfo]
    /// The id of the one selected now, if known.
    func currentID() -> String?
    /// Selects one of `layouts()`. False if macOS refused. Never enables or adds one.
    func select(id: String) -> Bool
    /// Calls `changed` after every change of the selected input source, the user's own too.
    func observe(_ changed: @escaping () -> Void)
    func stopObserving()
}

/// Touches nothing. The default: a test never switches this Mac's layout.
final class NoKeyboardLayouts: KeyboardLayoutSwitching {
    func layouts() -> [KeyboardLayoutInfo] { [] }
    func currentID() -> String? { nil }
    func select(id: String) -> Bool { false }
    func observe(_ changed: @escaping () -> Void) {}
    func stopObserving() {}
}

/// The real ones, through Text Input Sources (`EngineDependencies.live` only).
final class SystemKeyboardLayouts: NSObject, KeyboardLayoutSwitching {
    private var changed: (() -> Void)?
    /// The read itself; a test replaces it to see what is asked for.
    var createList: (CFDictionary, Bool) -> [TISInputSource] = {
        TISCreateInputSourceList($0, $1)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    func layouts() -> [KeyboardLayoutInfo] {
        dispatchPrecondition(condition: .onQueue(.main))
        return sources().compactMap { source in
            guard let id = Self.string(source, kTISPropertyInputSourceID),
                  let name = Self.string(source, kTISPropertyLocalizedName) else { return nil }
            return KeyboardLayoutInfo(id: id, name: name,
                                      composes: Self.string(source, kTISPropertyInputSourceType) != (kTISTypeKeyboardLayout as String),
                                      language: Self.strings(source, kTISPropertyInputSourceLanguages).first)
        }
    }

    func currentID() -> String? {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return Self.string(source, kTISPropertyInputSourceID)
    }

    func select(id: String) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let source = sources().first(where: { Self.string($0, kTISPropertyInputSourceID) == id }) else { return false }
        return TISSelectInputSource(source) == noErr
    }

    func observe(_ changed: @escaping () -> Void) {
        stopObserving()
        self.changed = changed
        // Delivered at once: by default a menu bar app that is not in front would get it only when it comes to the front.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(sourceChanged), name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, suspensionBehavior: .deliverImmediately)
    }

    func stopObserving() {
        DistributedNotificationCenter.default().removeObserver(self)
        changed = nil
    }

    @objc private func sourceChanged() {
        if Thread.isMainThread { changed?() } else { DispatchQueue.main.async { [weak self] in self?.changed?() } }
    }

    /// Enabled, selectable keyboard sources only (`includeAllInstalled` false): palettes are another category.
    private func sources() -> [TISInputSource] {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceIsSelectCapable as String: true] as CFDictionary
        return createList(filter, false)
    }

    private static func strings(_ source: TISInputSource, _ key: CFString) -> [String] {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return [] }
        return Unmanaged<CFArray>.fromOpaque(pointer).takeUnretainedValue() as? [String] ?? []
    }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}

/// The switch between layouts, for the action "Switch keyboard layout" and the module "Keyboard layouts". Main thread only. It
/// observes the input source once, while "previous" needs the history (`watch(true)`) or the module follows the changes (`follow`).
/// It remembers the layout selected before the present one only for the former; "previous" with nothing seen yet (just started, or
/// no change since) switches nothing and says so. Nothing about which layouts are used is stored or logged.
final class LayoutSwitcher {
    enum Problem: Equatable {
        /// The chosen layout is not switched on (any more).
        case notAvailable
        /// macOS did not switch (read back).
        case failed
        /// "Previous" and none is known.
        case noPrevious

        var message: String {
            switch self {
            case .notAvailable: return Loc.string("That keyboard layout is not switched on in System Settings.", comment: "Short on-screen notice: a rule wanted a keyboard layout (input source) that is not switched on. Use the macOS terms.")
            case .failed: return Loc.string("The keyboard layout did not change.", comment: "Short on-screen notice: macOS did not switch the keyboard layout (input source).")
            case .noPrevious: return Loc.string("There is no previous keyboard layout yet.", comment: "Short on-screen notice: a rule wanted the keyboard layout selected before the present one, but no change was seen yet.")
            }
        }
    }

    private let backend: KeyboardLayoutSwitching
    private(set) var history = KeyboardLayoutHistory()
    private(set) var isWatching = false
    private var follower: ((String) -> Void)?
    /// The last one the follower knows of.
    private var seen: String?
    private var isObserving = false
    /// A switch macOS has not shown yet: asking for what is still selected must take its place.
    private var unsettled: String?
    /// Numbers the switches asked for, so only the newest one is read again.
    private var requests = 0
    /// How "one main turn later" is scheduled; a test may replace it.
    var later: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    init(_ backend: KeyboardLayoutSwitching) {
        self.backend = backend
    }

    /// The enabled layouts.
    func layouts() -> [KeyboardLayoutInfo] { backend.layouts() }

    /// The id of the one selected now, if known.
    func currentID() -> String? { backend.currentID() }

    /// Starts or stops remembering the one before.
    func watch(_ wanted: Bool) {
        guard wanted != isWatching else { return }
        isWatching = wanted
        history = KeyboardLayoutHistory()
        if wanted { history.note(backend.currentID()) }
        observeIfNeeded()
    }

    /// Calls `changed` with the new id after every change of the selected layout (nil: stop).
    func follow(_ changed: ((String) -> Void)?) {
        follower = changed
        seen = changed == nil ? nil : backend.currentID()
        observeIfNeeded()
    }

    private func observeIfNeeded() {
        let wanted = isWatching || follower != nil
        guard wanted != isObserving else { return }
        isObserving = wanted
        if wanted {
            backend.observe { [weak self] in
                guard let self else { return }
                self.note(self.backend.currentID())
            }
        } else {
            backend.stopObserving()
        }
    }

    /// The selected layout is `id` now.
    private func note(_ id: String?) {
        if let id, id == unsettled { unsettled = nil }
        if isWatching { history.note(id) }
        guard let follower, let id, id != seen else { return }
        seen = id
        follower(id)
    }

    /// Switches. `report` is told what went wrong, if anything; nothing is said when it is done or there was nothing to do
    /// (only one layout, or the chosen one is selected).
    ///
    /// The switch is read back at once. It is not known how late TIS or an input method that composes can show the new source,
    /// so a mismatch is read once more on the next main turn before it is called a failure; nothing is polled. Something slower
    /// than that still gets the notice although it switches.
    func perform(_ target: KeyboardLayoutTarget, report: @escaping (Problem) -> Void) {
        let list = backend.layouts()
        let current = backend.currentID()
        // A change the notification has not told yet (or never did) is noticed here.
        note(current)
        let wanted: String
        switch target {
        case .chosen(let id):
            guard list.contains(where: { $0.id == id }) else { return report(.notAvailable) }
            wanted = id
        case .next:
            guard let next = KeyboardLayoutHistory.next(after: current, in: list) else { return }
            wanted = next
        case .previous:
            guard let previous = history.previous else { return report(.noPrevious) }
            guard list.contains(where: { $0.id == previous }) else { return report(.notAvailable) }
            wanted = previous
        }
        if wanted == current, unsettled == nil || unsettled == wanted { return }
        guard backend.select(id: wanted) else { return report(.failed) }
        // Only a switch that was made takes the place of the one before: a refused one leaves that one to be read again.
        requests += 1
        let request = requests
        if backend.currentID() == wanted {
            unsettled = nil
            note(wanted)
            return
        }
        unsettled = wanted
        later { [weak self] in
            guard let self, self.requests == request else { return }
            self.unsettled = nil
            guard self.backend.currentID() == wanted else { return report(.failed) }
            self.note(wanted)
        }
    }
}

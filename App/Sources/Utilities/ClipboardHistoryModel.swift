import AppKit
import DexterityCore

/// The clipboard as the history reads it. The default reads and writes nothing.
struct ClipboardAccess {
    var changeCount: () -> Int = { 0 }
    var types: () -> [String] = { [] }
    var text: () -> String? = { nil }
    var write: (String) -> Void = { _ in }

    static var live: ClipboardAccess {
        ClipboardAccess(changeCount: { NSPasteboard.general.changeCount },
                        types: { NSPasteboard.general.types?.map(\.rawValue) ?? [] },
                        text: { NSPasteboard.general.string(forType: .string) },
                        write: { text in
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                        })
    }
}

/// Keeps the history while it is switched on (ADR-0075). Off by default; switching it off forgets everything.
@MainActor
final class ClipboardHistoryModel: ObservableObject {
    @Published private(set) var history: ClipboardHistory
    @Published private(set) var isOn: Bool
    private let access: ClipboardAccess
    private let defaults: UserDefaults?
    private var timer: Timer?
    private var seen = 0

    /// `defaults` nil: nothing of the choice is kept (checks).
    init(access: ClipboardAccess = ClipboardAccess(), defaults: UserDefaults? = nil) {
        self.access = access
        self.defaults = defaults
        history = ClipboardHistory(limit: defaults?.integer(forKey: "clipboardHistoryLimit") ?? 0)
        isOn = defaults?.bool(forKey: "clipboardHistory") ?? false
        if isOn { start() }
    }

    func set(on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults?.set(on, forKey: "clipboardHistory")
        if on {
            start()
        } else {
            timer?.invalidate()
            timer = nil
            history.clear()
        }
    }

    func set(limit: Int) {
        history.setLimit(limit)
        defaults?.set(history.limit, forKey: "clipboardHistoryLimit")
    }

    /// What was copied before it was switched on stays out.
    private func start() {
        seen = access.changeCount()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func look() {
        guard isOn else { return }
        let count = access.changeCount()
        guard count != seen else { return }
        seen = count
        // The kinds first: what is marked is not read at all.
        guard ClipboardHistory.mayRead(types: access.types()), let text = access.text() else { return }
        history.add(text)
    }

    func copy(_ entry: ClipboardHistory.Entry) { access.write(entry.text) }
    func remove(_ entry: ClipboardHistory.Entry) { history.remove(entry.id) }
    func clear() { history.clear() }
}

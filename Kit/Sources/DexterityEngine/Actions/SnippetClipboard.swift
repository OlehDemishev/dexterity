import AppKit
import Carbon.HIToolbox
import DexterityCore

/// Everything on a clipboard, item by item and type by type, to be put back.
struct ClipboardContents: Equatable {
    struct Entry: Equatable {
        var type: String
        var data: Data
    }
    var items: [[Entry]]
}

/// The clipboard (ADR-0054 point 6). Main thread. The default (`NoClipboard`) reads and writes nothing; only
/// `EngineDependencies.live` touches the real one.
protocol ClipboardAccess: AnyObject {
    var changeCount: Int { get }
    func text() -> String
    /// nil: more than `maxBytes`, or too many items, to be kept.
    func contents(maxBytes: Int) -> ClipboardContents?
    /// Puts `text` on the clipboard, marked as transient and concealed, on this Mac only. False if it could not.
    func put(_ text: String) -> Bool
    /// Copies `text` as the user's own copy would: it stays, and syncs as usual. False if it could not.
    func copy(_ text: String) -> Bool
    func restore(_ contents: ClipboardContents)
    /// The key code that types "v" with ⌘ in the layout in use.
    func pasteKeyCode() -> UInt16
}

final class NoClipboard: ClipboardAccess {
    var changeCount: Int { 0 }
    func text() -> String { "" }
    func contents(maxBytes: Int) -> ClipboardContents? { nil }
    func put(_ text: String) -> Bool { false }
    func copy(_ text: String) -> Bool { false }
    func restore(_ contents: ClipboardContents) {}
    func pasteKeyCode() -> UInt16 { 9 }
}

/// Pastes a snippet and puts back what was on the clipboard, unless someone put something else there meanwhile. Main thread.
///
/// **The restore has an owner:** the token the newest `put` returned. Only its end restores; the end of an older one, or
/// of an insertion that never pasted, changes nothing. So a late answer can neither put the old contents back under a
/// newer paste nor leave them unrestored.
final class SnippetClipboard {
    static let maxKeptBytes = 50 * 1024 * 1024
    static let maxKeptItems = 100

    private let access: ClipboardAccess
    /// How long after ⌘V the old contents come back: the app must have read the clipboard by then.
    var restoreDelay: TimeInterval = 0.75
    /// How long after ⌘V the next text waits: until then the app may still have to read the one before.
    var readTime: TimeInterval = 0.2
    private var lastPaste: TimeInterval?
    /// What was there before Dexterity's text, and the change count of that text.
    private var kept: (contents: ClipboardContents, count: Int)?
    private var restoreWork: DispatchWorkItem?
    private var tokens = 0
    /// The token of the text that is on the clipboard now and not restored; 0: none. Read by the input thread too.
    private let owner = Atomic(0)

    init(_ access: ClipboardAccess) { self.access = access }

    /// The user's clipboard, also while Dexterity's own text is still on it.
    func userText() -> String {
        if let kept, access.changeCount == kept.count {
            let plain = NSPasteboard.PasteboardType.string.rawValue
            let data = kept.contents.items.first?.first { $0.type == plain }?.data
            return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        return access.text()
    }

    /// The token to report the end with (`end`). nil: nothing was changed, because what is there could not be kept or
    /// the text could not be written.
    func put(_ text: String) -> Int? {
        restoreWork?.cancel()
        restoreWork = nil
        // Still our own text: what is to be put back is what was there before the first one.
        let contents: ClipboardContents
        if let kept, access.changeCount == kept.count {
            contents = kept.contents
        } else {
            // Something else is there now: what was kept is nobody's any more.
            forget()
            guard let fresh = access.contents(maxBytes: Self.maxKeptBytes) else { return nil }
            contents = fresh
        }
        guard access.put(text) else {
            access.restore(contents)
            forget()
            return nil
        }
        kept = (contents, access.changeCount)
        tokens += 1
        owner.set(tokens)
        return tokens
    }

    /// Any thread: the text of this `put` is still what Dexterity has on the clipboard.
    func stands(_ token: Int) -> Bool { owner.value == token }

    /// The insertion that put `token` is over: its paste was posted (restore in a moment) or will not be (restore now).
    /// A newer `put` owns the restore instead.
    func end(_ token: Int, posted: Bool) {
        guard owner.value == token else { return }
        if posted {
            lastPaste = ProcessInfo.processInfo.systemUptime
            restoreLater()
        } else {
            restoreNow()
        }
    }

    func pasteKeyCode() -> UInt16 { access.pasteKeyCode() }

    /// Seconds until another text may be put: two abbreviations in one go must not change the first text under the app that
    /// is about to paste it. The keys wait meanwhile, well within the watchdog.
    var waitBeforePut: TimeInterval {
        guard let lastPaste else { return 0 }
        return max(0, lastPaste + readTime - ProcessInfo.processInfo.systemUptime)
    }

    private func restoreLater() {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restoreNow() }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay, execute: work)
    }

    /// Whoever owns it (Quit).
    func restoreNow() {
        restoreWork?.cancel()
        restoreWork = nil
        guard let kept else { return }
        forget()
        // Something copied in the meantime stays.
        guard access.changeCount == kept.count else { return }
        access.restore(kept.contents)
    }

    /// The old contents are dropped as soon as nobody needs them.
    private func forget() {
        kept = nil
        owner.set(0)
    }

    /// Tests: something of the user's is held.
    var holdsContents: Bool { kept != nil }
}

final class SystemClipboard: ClipboardAccess {
    private var board: NSPasteboard { .general }

    var changeCount: Int { board.changeCount }

    func text() -> String { board.string(forType: .string) ?? "" }

    func contents(maxBytes: Int) -> ClipboardContents? {
        let items = board.pasteboardItems ?? []
        guard items.count <= SnippetClipboard.maxKeptItems else { return nil }
        var total = 0
        var result = ClipboardContents(items: [])
        for item in items {
            var entries: [ClipboardContents.Entry] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                total += data.count
                guard total <= maxBytes else { return nil }
                entries.append(.init(type: type.rawValue, data: data))
            }
            result.items.append(entries)
        }
        return result
    }

    /// The item of a paste. Apart from the general clipboard, so tests can look at it.
    static func item(for text: String) -> NSPasteboardItem? {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return nil }
        // Clipboard managers leave these out (nspasteboard.org).
        for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"] {
            item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
        }
        return item
    }

    func put(_ text: String) -> Bool {
        guard let item = Self.item(for: text) else { return false }
        board.prepareForNewContents(with: .currentHostOnly)
        return board.writeObjects([item])
    }

    func copy(_ text: String) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    func restore(_ contents: ClipboardContents) {
        let items = contents.items.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for entry in entries { item.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.type)) }
            return item
        }
        board.prepareForNewContents(with: .currentHostOnly)
        if !items.isEmpty { board.writeObjects(items) }
    }

    func pasteKeyCode() -> UInt16 {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return 9 }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> UInt16 in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return 9 }
            // With ⌘ held, as a shortcut is read ("Dvorak - QWERTY ⌘" moves its keys then).
            let command = UInt32(cmdKey >> 8) & 0xFF
            for code in UInt16(0)..<50 {
                var dead: UInt32 = 0
                var length = 0
                var units = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), command, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, units.count, &length, &units)
                if status == noErr, length == 1, units[0] == 0x76 { return code }
            }
            return 9
        }
    }
}

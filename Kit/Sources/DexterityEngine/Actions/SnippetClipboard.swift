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
    func restore(_ contents: ClipboardContents)
    /// The key code that types "v" with ⌘ in the layout in use.
    func pasteKeyCode() -> UInt16
}

final class NoClipboard: ClipboardAccess {
    var changeCount: Int { 0 }
    func text() -> String { "" }
    func contents(maxBytes: Int) -> ClipboardContents? { nil }
    func put(_ text: String) -> Bool { false }
    func restore(_ contents: ClipboardContents) {}
    func pasteKeyCode() -> UInt16 { 9 }
}

/// Pastes a snippet and puts back what was on the clipboard, unless someone put something else there meanwhile. Main thread.
final class SnippetClipboard {
    static let maxKeptBytes = 50 * 1024 * 1024
    static let maxKeptItems = 100

    private let access: ClipboardAccess
    /// How long after ⌘V the old contents come back: the app must have read the clipboard by then.
    var restoreDelay: TimeInterval = 0.75
    /// What was there before Dexterity's text, and the change count of that text.
    private var kept: (contents: ClipboardContents, count: Int)?
    private var restoreWork: DispatchWorkItem?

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

    /// False: nothing was changed, because what is there could not be kept or the text could not be written.
    func put(_ text: String) -> Bool {
        restoreWork?.cancel()
        restoreWork = nil
        // Still our own text: what is to be put back is what was there before the first one.
        let contents: ClipboardContents
        if let kept, access.changeCount == kept.count {
            contents = kept.contents
        } else {
            guard let fresh = access.contents(maxBytes: Self.maxKeptBytes) else { return false }
            contents = fresh
        }
        guard access.put(text) else {
            access.restore(contents)
            kept = nil
            return false
        }
        kept = (contents, access.changeCount)
        return true
    }

    func pasteKeyCode() -> UInt16 { access.pasteKeyCode() }

    func restoreLater() {
        restoreWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.restoreNow() }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay, execute: work)
    }

    func restoreNow() {
        restoreWork?.cancel()
        restoreWork = nil
        guard let kept else { return }
        self.kept = nil
        // Something copied in the meantime stays.
        guard access.changeCount == kept.count else { return }
        access.restore(kept.contents)
    }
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

    func put(_ text: String) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string) else { return false }
        // Clipboard managers leave these out (nspasteboard.org).
        for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"] {
            item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
        }
        board.prepareForNewContents(with: .currentHostOnly)
        return board.writeObjects([item])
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

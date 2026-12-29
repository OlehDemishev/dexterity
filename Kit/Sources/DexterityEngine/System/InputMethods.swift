import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// The selected input source as typing needs it (ADR-0054).
struct InputSource: Equatable {
    /// An input method (Chinese, Japanese, …) is selected, rather than a plain keyboard layout: it composes.
    var composes: Bool
    /// The layout's data for `KeyboardLayout`, where it has one.
    var layout: Data?
}

/// What a key types in a layout. Pure: any thread. Needed for the keys Dexterity posts itself (they waited, or a layer
/// made them): an event made by hand carries the characters of the modifiers held when it was made, not of its own flags.
enum KeyboardLayout {
    /// Empty: a dead key.
    static func characters(layout data: Data, code: UInt16, flags: CGEventFlags, keyboardType: UInt32 = UInt32(LMGetKbdType())) -> String {
        var modifiers: Int = 0
        if flags.contains(.maskShift) { modifiers |= shiftKey }
        if flags.contains(.maskAlternate) { modifiers |= optionKey }
        if flags.contains(.maskAlphaShift) { modifiers |= alphaLock }
        return data.withUnsafeBytes { raw -> String in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "" }
            var dead: UInt32 = 0
            var length = 0
            var units = [UniChar](repeating: 0, count: 20)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(modifiers >> 8) & 0xFF, keyboardType,
                                        0, &dead, units.count, &length, &units)
            guard status == noErr else { return "" }
            return String(decoding: units.prefix(length), as: UTF16.self)
        }
    }
}

extension KeyboardLayout {
    /// What a key types with ⌘ held, as a shortcut is read ("Dvorak - QWERTY ⌘" moves its keys then).
    static func commandCharacter(layout data: Data, code: UInt16, keyboardType: UInt32 = UInt32(LMGetKbdType())) -> String {
        data.withUnsafeBytes { raw -> String in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "" }
            var dead: UInt32 = 0
            var length = 0
            var units = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8) & 0xFF, keyboardType,
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, units.count, &length, &units)
            guard status == noErr else { return "" }
            return String(decoding: units.prefix(length), as: UTF16.self)
        }
    }
}

/// Watches the selected input source. Main thread. The default watches nothing.
protocol InputMethodWatching: AnyObject {
    /// Reports now and after every change of the input source.
    func start(changed: @escaping (InputSource) -> Void)
    func stop()
    /// Whether an input method that composes is selected right now. Asks once, watches nothing. Main thread.
    func composesNow() -> Bool
}

final class NoInputMethods: InputMethodWatching {
    func start(changed: @escaping (InputSource) -> Void) {}
    func stop() {}
    func composesNow() -> Bool { false }
}

final class SystemInputMethods: InputMethodWatching {
    private var observer: NSObjectProtocol?

    func start(changed: @escaping (InputSource) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        stop()
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { _ in
            changed(Self.current())
        }
        changed(Self.current())
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
    }

    func composesNow() -> Bool { Self.current().composes }

    private static func current() -> InputSource {
        var composes = true
        if let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) {
            let type = Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue()
            composes = !CFEqual(type, kTISTypeKeyboardLayout)
        }
        var layout: Data?
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            layout = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        }
        return InputSource(composes: composes, layout: layout)
    }
}

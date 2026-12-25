import XCTest
import DexterityCore
@testable import DexterityEngine

/// #129: which repeats the key tap swallows after a shortcut. A tap that installs nothing; events are never posted.
final class KeyTapSwallowTests: XCTestCase {
    func testTheUpOfAShortcutsKeyEndsTheSwallowingOfItsRepeats() {
        let tap = KeyEventTap(installs: false)
        tap.onKeyEvent = { _ in .pass }
        tap.onKey = { $0.modifiers == [.cmd] }
        func passes(_ down: Bool, flags: CGEventFlags = [], isRepeat: Bool = false) -> Bool {
            let event = TypingKeys.event(49, down: down, flags: flags, isRepeat: isRepeat)
            return tap.handle(type: event.type, event: event) != nil
        }
        XCTAssertFalse(passes(true, flags: .maskCommand))
        XCTAssertFalse(passes(true, isRepeat: true), "the modifier let go first: still the shortcut's key")
        _ = passes(false)
        // The next press went unseen (Secure Input); only its repeats arrive.
        XCTAssertTrue(passes(true, isRepeat: true))
    }
}

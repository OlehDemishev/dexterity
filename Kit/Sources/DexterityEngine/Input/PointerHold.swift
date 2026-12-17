import CoreGraphics
import Foundation
import DexterityCore

/// Keeps the pointer where it is while a slide runs (#65, ADR-0036). Called on the slider's pointer queue
/// only. `live` uses the real pointer; tests pass a fake, so they never touch it.
protocol PointerHolding: AnyObject {
    func hold()
    /// Must be safe to call any number of times, held or not.
    func release()
}

/// Never touches the pointer. The default outside `EngineDependencies.live`.
final class NoPointerHold: PointerHolding {
    func hold() {}
    func release() {}
}

/// `CGAssociateMouseAndMouseCursorPosition`: with the association off, pointing devices still send their
/// movements to apps, but the pointer on screen stays put, on every display, whatever moves it (the
/// trackpad's slide or a mouse moved at the same time). One call to hold, one to release; nothing per
/// event. Releasing when nothing is held changes nothing.
final class CursorAssociationHold: PointerHolding {
    func hold() {
        let error = CGAssociateMouseAndMouseCursorPosition(0)
        if error != .success { dexLog("Dexterity: could not hold the pointer: \(error.rawValue)") }
    }

    func release() {
        let error = CGAssociateMouseAndMouseCursorPosition(1)
        if error != .success { dexLog("Dexterity: could not release the pointer: \(error.rawValue)") }
    }
}

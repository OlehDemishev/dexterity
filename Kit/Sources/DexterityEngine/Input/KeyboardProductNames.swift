import Foundation
import IOKit
import IOKit.hid

/// Reads the product name of a keyboard service for the Key Remaps sheet (ADR-0049). Only `kIOHIDProductKey`, the maker's
/// own string: never the Bluetooth name a user gave a device, a serial number, an address or a location. The result is
/// shown and never kept (not in a file, a log or a summary). Called on the remap controller's queue only.
protocol KeyboardProductReading: AnyObject {
    /// `registryID` is the hexadecimal id `hidutil list` gives; nil if the service or its product cannot be read.
    func productName(registryID: String) -> String?
}

/// Reads nothing. The default outside `EngineDependencies.live`, so no test reads this Mac's IORegistry.
final class NoKeyboardProductNames: KeyboardProductReading {
    func productName(registryID: String) -> String? { nil }
}

/// The real IORegistry.
final class IORegistryKeyboardProductNames: KeyboardProductReading {
    func productName(registryID: String) -> String? {
        guard let id = UInt64(registryID, radix: 16),
              let matching = IORegistryEntryIDMatching(id) else { return nil }
        // Consumes `matching`.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(service, kIOHIDProductKey as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return property.takeRetainedValue() as? String
    }
}

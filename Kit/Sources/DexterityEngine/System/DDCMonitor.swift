import CoreGraphics
import DexterityCore
import Foundation
import IOKit

/// Brightness of an external monitor over DDC/CI (ADR-0076), for a Mac with Apple silicon: the private `IOAVService` calls of
/// IOKit, each looked up with `dlsym`, so a missing one only means "no DDC". Written after m1ddc (MIT,
/// https://github.com/waydabber/m1ddc). Only with exactly one such monitor, so that the slide never changes another one.
/// Any thread.
final class DDCMonitor {
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private let create: Create?
    private let readI2C: Transfer?
    private let writeI2C: Transfer?
    private let lock = NSLock()
    /// What the last look found, for this set of displays.
    private var asked: [UInt32] = []
    private var found: (display: UInt32, service: CFTypeRef, maximum: UInt16)?

    init() {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }
        create = symbol("IOAVServiceCreateWithService", as: Create.self)
        readI2C = symbol("IOAVServiceReadI2C", as: Transfer.self)
        writeI2C = symbol("IOAVServiceWriteI2C", as: Transfer.self)
    }

    /// The display this can change, of the external ones macOS has no brightness for. Asks the monitor only when that list
    /// changes: this is read on every frame of a slide.
    func display(among others: [UInt32]) -> UInt32? {
        lock.lock()
        defer { lock.unlock() }
        if others != asked {
            asked = others
            found = nil
            if others.count == 1, let service = externalService(), let answer = value(of: service) {
                found = (others[0], service, answer.maximum)
            }
        }
        return found?.display
    }

    func get(_ display: UInt32) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let found, found.display == display, let answer = value(of: found.service) else { return nil }
        return Double(answer.value) / Double(answer.maximum)
    }

    func set(_ display: UInt32, _ value: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let found, found.display == display else { return false }
        return send(DDCPacket.set(UInt16((min(1, max(0, value)) * Double(found.maximum)).rounded())), to: found.service)
    }

    private func externalService() -> CFTypeRef? {
        guard let create else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator)
            == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var services: [CFTypeRef] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            guard location == "External", let service = create(kCFAllocatorDefault, entry) else { continue }
            services.append(service.takeRetainedValue())
        }
        return services.count == 1 ? services[0] : nil
    }

    /// Written twice, as m1ddc and MonitorControl do: some monitors miss the first one.
    private func send(_ packet: [UInt8], to service: CFTypeRef) -> Bool {
        guard let writeI2C else { return false }
        var bytes = packet
        var status = kIOReturnError
        for _ in 0..<2 {
            usleep(10_000)
            status = bytes.withUnsafeMutableBytes {
                writeI2C(service, DDCPacket.chip, DDCPacket.host, $0.baseAddress!, UInt32($0.count))
            }
        }
        return status == kIOReturnSuccess
    }

    private func value(of service: CFTypeRef) -> (value: UInt16, maximum: UInt16)? {
        for _ in 0..<3 {
            if let answer = askOnce(service) { return answer }
        }
        return nil
    }

    private func askOnce(_ service: CFTypeRef) -> (value: UInt16, maximum: UInt16)? {
        guard let readI2C, send(DDCPacket.read(), to: service) else { return nil }
        usleep(50_000)
        var bytes = [UInt8](repeating: 0, count: 11)
        let status = bytes.withUnsafeMutableBytes {
            readI2C(service, DDCPacket.chip, DDCPacket.host, $0.baseAddress!, UInt32($0.count))
        }
        return status == kIOReturnSuccess ? DDCPacket.reply(bytes) : nil
    }
}

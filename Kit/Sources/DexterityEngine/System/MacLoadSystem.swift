import Darwin
import DexterityCore
import Foundation
import IOKit
import IOKit.ps

// The system side of the module "Mac load" (#172, ADR-0062): the counters, `ps` and the one timer. Nothing here needs a
// permission, nothing is written, logged or kept.
// Adapted from AI Hub Bar (AIHubBar/Services/SystemMonitor.swift), MIT, Copyright (c) 2026 Oleh Demishev.

/// Everything "Mac load" uses from the Mac. Every call comes from the module's own serial queue. The default
/// (`NoMacLoadSystem`) reads nothing and starts no timer.
protocol MacLoadSystem: AnyObject {
    /// Seconds of a clock that goes on while the Mac sleeps.
    func now() -> TimeInterval
    func read() -> MacRawReading
    /// Asks `ps` for the processes; `done` comes later on any thread, with nil if it failed or ran out of time, or never.
    func readProcesses(_ done: @escaping (_ output: String?, _ pid: Int32?) -> Void)
    /// The one timer: calls `fire` on `queue` once after `delay` seconds, replacing the one before; nil stops it.
    func setTimer(_ delay: TimeInterval?, on queue: DispatchQueue, _ fire: @escaping () -> Void)
}

/// The default outside `EngineDependencies.live`.
final class NoMacLoadSystem: MacLoadSystem {
    func now() -> TimeInterval { 0 }
    func read() -> MacRawReading { MacRawReading() }
    func readProcesses(_ done: @escaping (String?, Int32?) -> Void) { done(nil, nil) }
    func setTimer(_ delay: TimeInterval?, on queue: DispatchQueue, _ fire: @escaping () -> Void) {}
}

/// Runs a program and hands over what it wrote, within a time limit: a program that does not end is killed.
enum CommandOutput {
    static func read(_ path: String, _ arguments: [String], limit: TimeInterval,
                     done: @escaping (_ output: String?, _ pid: Int32?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            // Numbers with a point, names as UTF-8.
            process.environment = ["LC_ALL": "en_US.UTF-8"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return done(nil, nil) }
            let pid = process.processIdentifier
            let kill = DispatchWorkItem { if process.isRunning { Darwin.kill(pid, SIGKILL) } }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + limit, execute: kill)
            // Read before waiting: a long list does not fit the pipe's buffer.
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            process.waitUntilExit()
            kill.cancel()
            let ended = process.terminationReason == .exit && process.terminationStatus == 0
            done(ended ? String(decoding: data, as: UTF8.self) : nil, pid)
        }
    }
}

/// The real Mac.
final class LiveMacLoadSystem: MacLoadSystem {
    /// Asked once: every call gives a new right to this Mac's host port.
    private let host = mach_host_self()
    private var timer: DispatchSourceTimer?
    private var disk: (at: TimeInterval, free: Int64?, total: Int64?)?
    /// Free space "for important usage" costs about 20 ms to ask (everything else together about 1 ms) and moves slowly.
    private static let diskAge: TimeInterval = 30

    func now() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    func read() -> MacRawReading {
        let time = now()
        if disk.map({ time - $0.at >= Self.diskAge }) ?? true {
            let values = Self.diskSpace()
            disk = (time, values.free, values.total)
        }
        return MacRawReading(processors: processors(), interfaces: Self.interfaces(), memoryUsed: memoryUsed(),
                             memoryTotal: ProcessInfo.processInfo.physicalMemory, pressure: Self.pressure(), swapUsed: Self.swapUsed(),
                             graphics: Self.graphics(), diskFree: disk?.free, diskTotal: disk?.total, battery: Self.battery())
    }

    func readProcesses(_ done: @escaping (String?, Int32?) -> Void) {
        CommandOutput.read("/bin/ps", ["-Axo", "pid=,pcpu=,comm=", "-r"], limit: 4, done: done)
    }

    func setTimer(_ delay: TimeInterval?, on queue: DispatchQueue, _ fire: @escaping () -> Void) {
        timer?.cancel()
        timer = nil
        guard let delay else { return }
        let next = DispatchSource.makeTimerSource(queue: queue)
        next.schedule(deadline: .now() + delay, leeway: .milliseconds(Int(delay * 100)))
        next.setEventHandler(handler: fire)
        next.resume()
        timer = next
    }

    private func processors() -> [ProcessorTicks]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { processor in
            let base = processor * Int(CPU_STATE_MAX)
            // The counters are unsigned: past 2^31 they read as negative here.
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[base + Int(state)]) }
            return ProcessorTicks(user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM), idle: ticks(CPU_STATE_IDLE),
                                  nice: ticks(CPU_STATE_NICE))
        }
    }

    /// "Used" as Activity Monitor counts it: app memory, wired and compressed.
    private func memoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * UInt64(vm_kernel_page_size)
    }

    private static func pressure() -> MemoryPressure? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return MemoryPressure(rawValue: Int(level))
    }

    private static func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }

    private static func diskSpace() -> (free: Int64?, total: Int64?) {
        // A new URL each time: it keeps the values it has read.
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey
        ])
        var free = values?.volumeAvailableCapacityForImportantUsage
        // 0 is also what a volume says that does not know this number.
        if (free ?? 0) == 0 { free = values?.volumeAvailableCapacity.map(Int64.init) }
        return (free, values?.volumeTotalCapacity.map(Int64.init))
    }

    private static func interfaces() -> [String: InterfaceBytes]? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var result: [String: InterfaceBytes] = [:]
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = pointer?.pointee {
            pointer = entry.ifa_next
            let flags = Int32(entry.ifa_flags)
            guard entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let data = entry.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            let name = String(cString: entry.ifa_name)
            guard MacNetwork.counts(name: name, type: data.ifi_type) else { continue }
            result[name] = InterfaceBytes(received: data.ifi_ibytes, sent: data.ifi_obytes)
        }
        return result
    }

    private static func battery() -> MacBattery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            let minutes = description[kIOPSTimeToEmptyKey] as? Int
            let onAC = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            return MacBattery(percent: current * 100 / max, charging: description[kIOPSIsChargingKey] as? Bool ?? false, onAC: onAC,
                              minutesLeft: onAC ? nil : minutes.flatMap { $0 > 0 ? $0 : nil })
        }
        return nil
    }

    private static func graphics() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            guard let stats = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                let value = (stats["Device Utilization %"] as? NSNumber)?.doubleValue else { continue }
            best = max(best ?? 0, value)
        }
        return best
    }
}

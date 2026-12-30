// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Sources/MacFanOverrideHelper/CoolingDaemon.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed: identifiers and names; the caller must run with the hardened runtime; os_log, not NSLog.
import Darwin
import Foundation
import os
import MachO
import Security
import SystemConfiguration
import FanContract
import CFanActuator

// Read the running image. An update can replace the enclosing app on disk
// while launchd is still serving connections from the previous executable.
private let runningHelperBuild: String? = {
    guard let header = _dyld_get_image_header(0), header.pointee.magic == MH_MAGIC_64 else { return nil }
    var size: UInt = 0
    let image = UnsafeRawPointer(header).assumingMemoryBound(to: mach_header_64.self)
    guard let bytes = getsectiondata(image, "__TEXT", "__info_plist", &size),
          size > 0, size <= 1_048_576 else { return nil }
    let data = Data(bytes: bytes, count: Int(size))
    let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    return info?["CFBundleVersion"] as? String
}()

private func monotonicSeconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
}

private func activeConsoleUser(_ uid: uid_t) -> Bool {
    var console: uid_t = 0, group: gid_t = 0
    return uid != 0 && SCDynamicStoreCopyConsoleUser(nil, &console, &group) != nil && console == uid
}

/// ADR-0065 point 4: without the hardened runtime foreign code can be put into an app signed by the right team. The code
/// signing requirement language cannot ask for it, so the flags of the caller's running code are read. The connection's
/// requirement stays the check of who it is.
private func hardenedRuntime(_ pid: pid_t) -> Bool {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var information: CFDictionary?
    let attributes = [kSecGuestAttributePid as String: pid] as CFDictionary
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
          let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32
    else { return false }
    return flags & SecCodeSignatureFlags.runtime.rawValue != 0
}

private final class CoolingWorkWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    func start() {
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 7) {
            self.lock.lock()
            defer { self.lock.unlock() }
            if !self.finished { _exit(75) } // launchd recovers the durable before-write journal
        }
    }
    func finish() { lock.lock(); finished = true; lock.unlock() }
}

// Mutable state is touched only on ioQueue.
private final class CoolingService: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let engine: CoolingEngine
    // The app waits 5 s for an answer. A utility thread can miss that on a fully loaded Mac, just when cooling matters.
    private let ioQueue = DispatchQueue(label: "app.dexterity.helper.hardware", qos: .userInitiated)
    private var timers = [any DispatchSourceProtocol]()
    private var sleepAcknowledgement: (token: Int, deadline: Double)?

    init(engine: CoolingEngine) {
        self.engine = engine
        super.init()
    }

    func perform(_ action: @escaping @Sendable (CoolingEngine) -> Void) {
        ioQueue.async {
            let watch = CoolingWorkWatch()
            watch.start()
            defer { watch.finish() }
            action(self.engine)
        }
    }

    func startMonitoring() {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.perform { engine in
                if let wait = self.sleepAcknowledgement {
                    let restored = engine.prepareForSleep()
                    if restored || monotonicSeconds() >= wait.deadline {
                        // At timeout keep the durable recovery intent and retry
                        // on wake; a failed read must not prevent system sleep.
                        MFAcknowledgeSleep(wait.token)
                        self.sleepAcknowledgement = nil
                    }
                } else { engine.tick() }
            }
        }
        timer.resume()
        timers.append(timer)
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let signalSource = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            signalSource.setEventHandler { [weak self] in
                self?.perform { engine in
                    _ = engine.abandon()
                    if engine.mayTurnManualLate {
                        // Longer than the 3 s between two release writes, shorter than the watchdog.
                        Thread.sleep(forTimeInterval: 3.1)
                        _ = engine.abandon()
                    }
                    exit(0)
                }
            }
            signalSource.resume()
            timers.append(signalSource)
        }
    }

    func powerEvent(_ token: Int, sleeping: Bool) {
        perform { engine in
            if sleeping {
                let restored = engine.prepareForSleep()
                if restored { MFAcknowledgeSleep(token) }
                else { self.sleepAcknowledgement = (token, monotonicSeconds() + 3) }
            } else {
                self.sleepAcknowledgement = nil
                engine.didWake()
            }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        guard activeConsoleUser(uid), hardenedRuntime(connection.processIdentifier) else { return false }
        let session = CoolingSession(service: self, uid: uid)
        connection.exportedInterface = NSXPCInterface(with: CoolingXPC.self)
        connection.exportedObject = session
        connection.invalidationHandler = { [weak self] in self?.perform { $0.disconnected(session.id) } }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.resume()
        return true
    }
}

private final class CoolingSession: NSObject, CoolingXPC, @unchecked Sendable {
    let id = UUID()
    private let service: CoolingService
    private let uid: uid_t
    init(service: CoolingService, uid: uid_t) { self.service = service; self.uid = uid }
    private func run(_ reply: @escaping @Sendable (Data) -> Void, _ action: @escaping @Sendable (CoolingEngine) -> CoolingReply) {
        service.perform { engine in
            var result: CoolingReply
            if activeConsoleUser(self.uid) { result = action(engine) }
            else {
                engine.disconnected(self.id)
                result = CoolingReply(state: "conflict", message: "The active session user changed.")
            }
            result.helperBuild = runningHelperBuild
            reply((try? JSONEncoder().encode(result)) ?? Data())
        }
    }
    func status(withReply reply: @escaping @Sendable (Data) -> Void) { run(reply) { $0.status(self.id) } }
    func qualify(fan: Int, withReply reply: @escaping @Sendable (Data) -> Void) {
        run(reply) { $0.qualify(fan, sender: self.id) }
    }
    func apply(request: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        run(reply) { engine in
            guard request.count <= 1024, let command = try? JSONDecoder().decode(CoolingRequest.self, from: request) else {
                return CoolingReply(state: "invalid", message: "Could not read the request.")
            }
            return engine.apply(command, sender: self.id)
        }
    }
    func heartbeat(lease: String, withReply reply: @escaping @Sendable (Data) -> Void) {
        run(reply) { $0.heartbeat(sender: self.id, lease: lease) }
    }
    func release(lease: String, withReply reply: @escaping @Sendable (Data) -> Void) {
        run(reply) { $0.release(sender: self.id, lease: lease) }
    }
}

// Written once in main() before the power watcher starts, then only read.
nonisolated(unsafe) private var powerService: CoolingService?
private func coolingPowerChanged(_ token: Int, _ sleeping: Bool) { powerService?.powerEvent(token, sleeping: sleeping) }

@main private enum DaemonEntry {
    static func main() {
        guard geteuid() == 0 else { exit(77) }
        do {
            let requirement = try coolingPeerRequirement(identifier: coolingAppID)
            let engine = try CoolingEngine(io: MacCoolingIO(), journal: DiskCoolingJournal(), power: PmsetLowPowerSwitch(),
                                           now: monotonicSeconds)
            let delegate = CoolingService(engine: engine)
            powerService = delegate
            guard MFWatchPower(coolingPowerChanged) else { exit(69) }
            let listener = NSXPCListener(machServiceName: coolingService)
            listener.setConnectionCodeSigningRequirement(requirement)
            listener.delegate = delegate
            delegate.startMonitoring()
            listener.resume()
            withExtendedLifetime((listener, delegate)) { dispatchMain() }
        } catch {
            os_log(.error, "Dexterity fan helper startup: %{public}@", error.localizedDescription)
            exit(78)
        }
    }
}

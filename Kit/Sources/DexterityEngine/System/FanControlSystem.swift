// Adapted from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Sources/MacFanOverride/Adapters/CoolingClient.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed: completion handlers instead of async, identifiers, names.

import DexterityCore
import FanContract
import Foundation
import ServiceManagement

/// The root helper as the module "Fans" uses it (ADR-0065). Main thread.
public protocol FanControlSystem: AnyObject {
    var helperStatus: FanHelperStatus { get }
    /// The build of the helper this app carries; nil: not to be compared.
    var helperBuild: String? { get }
    /// Asks macOS to install the helper. The user allows it in System Settings.
    func register() throws
    func unregister(completion: @escaping () -> Void)
    func openSettings()
    /// nil: no answer. Called on the main thread, exactly once.
    func send(_ request: FanRequest, reply: @escaping (CoolingReply?) -> Void)
    func disconnect()
}

/// No helper: the default, so no test registers, asks or writes anything.
public final class NoFanControl: FanControlSystem {
    public init() {}
    public var helperStatus: FanHelperStatus { .unavailable }
    public var helperBuild: String? { nil }
    public func register() throws {}
    public func unregister(completion: @escaping () -> Void) { completion() }
    public func openSettings() {}
    public func send(_ request: FanRequest, reply: @escaping (CoolingReply?) -> Void) { reply(nil) }
    public func disconnect() {}
}

public final class LiveFanControl: FanControlSystem {
    private var connection: NSXPCConnection?
    private var service: SMAppService { .daemon(plistName: coolingService + ".plist") }
    private let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/DexterityFanHelper")
    /// A build without a team cannot prove who it is (ADR-0065 point 4).
    private lazy var signed: Bool = (try? coolingPeerRequirement(identifier: coolingService)) != nil

    public init() {}

    public var helperStatus: FanHelperStatus {
        guard signed, Bundle.main.bundleIdentifier == coolingAppID, FileManager.default.fileExists(atPath: helper.path)
        else { return .unavailable }
        switch service.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .notRegistered
        }
    }

    public var helperBuild: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String }

    public func register() throws {
        do {
            try service.register()
        } catch {
            // Thrown while macOS waits for the user's approval: the expected path.
            guard service.status == .requiresApproval else { throw error }
        }
    }

    public func unregister(completion: @escaping () -> Void) {
        disconnect()
        service.unregister { _ in DispatchQueue.main.async(execute: completion) }
    }

    public func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    public func disconnect() {
        connection?.invalidate()
        connection = nil
    }

    private func connected() throws -> NSXPCConnection {
        if let connection { return connection }
        let requirement = try coolingPeerRequirement(identifier: coolingService)
        let new = NSXPCConnection(machServiceName: coolingService, options: .privileged)
        new.setCodeSigningRequirement(requirement)
        new.remoteObjectInterface = NSXPCInterface(with: CoolingXPC.self)
        new.invalidationHandler = { [weak self, weak new] in
            DispatchQueue.main.async {
                if let self, self.connection === new { self.connection = nil }
            }
        }
        new.interruptionHandler = { [weak new] in new?.invalidate() }
        new.resume()
        connection = new
        return new
    }

    public func send(_ request: FanRequest, reply: @escaping (CoolingReply?) -> Void) {
        let once = FanAnswer(reply)
        guard let connection = try? connected(),
              let peer = connection.remoteObjectProxyWithErrorHandler({ _ in once.finish(nil) }) as? CoolingXPC
        else {
            once.finish(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if once.finish(nil) { self?.disconnect() }
        }
        let answer: @Sendable (Data) -> Void = { once.finish(try? JSONDecoder().decode(CoolingReply.self, from: $0)) }
        switch request {
        case .status: peer.status(withReply: answer)
        case .check: peer.qualify(fan: 0, withReply: answer)
        case .apply(let targets, let lease):
            guard let data = try? JSONEncoder().encode(CoolingRequest(version: 1, targets: targets.map(Optional.init), lease: lease))
            else {
                once.finish(nil)
                return
            }
            peer.apply(request: data, withReply: answer)
        case .heartbeat(let lease): peer.heartbeat(lease: lease, withReply: answer)
        case .release(let lease): peer.release(lease: lease, withReply: answer)
        }
    }
}

/// One answer, on the main thread: the reply, the connection's error or the time limit, whichever is first.
private final class FanAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var reply: ((CoolingReply?) -> Void)?

    init(_ reply: @escaping (CoolingReply?) -> Void) { self.reply = reply }

    @discardableResult func finish(_ value: CoolingReply?) -> Bool {
        lock.lock()
        let taken = reply
        reply = nil
        lock.unlock()
        guard let taken else { return false }
        if Thread.isMainThread { taken(value) } else { DispatchQueue.main.async { taken(value) } }
        return true
    }
}

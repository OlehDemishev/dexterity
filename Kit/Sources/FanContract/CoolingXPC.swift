// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Packages/MacFanOverrideKit/Sources/CoolingContract/CoolingXPC.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed only: identifiers and names.
import Foundation
import Security

public let coolingService = "app.dexterity.helper.fans"
public let coolingAppID = "app.dexterity"

public struct CoolingFan: Codable, Equatable, Sendable {
    public let index, mode, target, actual, minimum, maximum: Int

    public init(index: Int, mode: Int, target: Int, actual: Int, minimum: Int, maximum: Int) {
        (self.index, self.mode, self.target, self.actual, self.minimum, self.maximum) = (index, mode, target, actual, minimum, maximum)
    }
}

/// The one-time check that the fans of an untested Mac follow their targets and return to macOS.
public enum FanCheck: String, Codable, Sendable { case needed, running }

public struct CoolingReply: Codable, Sendable {
    public let state, message: String
    public var lease: String?
    public var fans: [CoolingFan] = []
    public var verified: [Int] = []
    public var qualified: [Int] = []
    // nil when talking to a helper predating this per-process observation.
    public var manualUnavailable: [Int]?
    public var helperBuild: String?
    // Channels currently stopped by the system controller on this Mac model.
    public var waitingForSystemFans: [Int]?
    // A validated controller can apply every channel directly, including from standstill.
    public var pairedControl: Bool?
    // nil when control needs no check, and from a helper that has none.
    public var fanCheck: FanCheck?
    public var failedTargets: [Int?]?
    public var failedActual: [Int?]?
    // Proof covers every fan and the shared control flag.
    public var systemControlConfirmed: Bool?
    public var issue: CoolingIssue?

    public init(state: String, message: String, lease: String? = nil, fans: [CoolingFan] = [], verified: [Int] = [], qualified: [Int] = [],
                manualUnavailable: [Int]? = nil, helperBuild: String? = nil, waitingForSystemFans: [Int]? = nil, pairedControl: Bool? = nil,
                failedTargets: [Int?]? = nil, failedActual: [Int?]? = nil, systemControlConfirmed: Bool? = nil, issue: CoolingIssue? = nil) {
        (self.state, self.message, self.lease, self.fans, self.verified, self.qualified) = (state, message, lease, fans, verified, qualified)
        (self.manualUnavailable, self.helperBuild, self.waitingForSystemFans, self.pairedControl) = (manualUnavailable, helperBuild, waitingForSystemFans, pairedControl)
        (self.failedTargets, self.failedActual, self.systemControlConfirmed, self.issue) = (failedTargets, failedActual, systemControlConfirmed, issue)
    }
}

public struct CoolingRequest: Codable, Sendable {
    public let version: Int
    public let targets: [Int?]
    public let lease: String?
    /// Low Power Mode wish; nil from an older app means no change wanted. An older helper ignores the key.
    public let lowPower: Bool?

    public init(version: Int, targets: [Int?], lease: String?, lowPower: Bool? = nil) {
        (self.version, self.targets, self.lease, self.lowPower) = (version, targets, lease, lowPower)
    }
}

@objc public protocol CoolingXPC {
    func status(withReply reply: @escaping @Sendable (Data) -> Void)
    func qualify(fan: Int, withReply reply: @escaping @Sendable (Data) -> Void)
    func apply(request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
    func heartbeat(lease: String, withReply reply: @escaping @Sendable (Data) -> Void)
    func release(lease: String, withReply reply: @escaping @Sendable (Data) -> Void)
}

public enum CoolingIssue: String, Codable, Sendable {
    case rampTimeout, globalModeDenied, globalModeReadback, changedOwnership
    case invalidTemperature, targetRejected, leaseExpired, thermalLimit
    case checkTooHot, checkFansBusy, returnTimeout

    /// English text, which is also the key of its translation in the core catalog.
    public var text: String {
        switch self {
        case .rampTimeout: return "Fan speeds did not reach the targets within 30 seconds."
        case .globalModeDenied: return "The controller rejected the request for shared manual mode."
        case .globalModeReadback: return "The controller did not confirm the shared mode change."
        case .changedOwnership: return "Fan ownership changed during control."
        case .invalidTemperature: return "Fresh temperatures within the allowed range are unavailable."
        case .targetRejected: return "The controller rejected the requested fan speed."
        case .leaseExpired: return "The helper lost contact with the app."
        case .thermalLimit: return "The CPU is above 85 °C: manual control may only speed the fans up, and above 100 °C only to maximum. macOS is back in control."
        case .checkTooHot: return "The Mac is above 85 °C. Let it cool down, then check the fans again."
        case .checkFansBusy: return "macOS already runs the fans fast. Check them again when the Mac is idle."
        case .returnTimeout: return "The fans did not return to macOS within 30 seconds."
        }
    }
}

public enum CoolingFailure: Error, LocalizedError {
    case reason(String)
    case control(CoolingIssue)

    public var errorDescription: String? {
        switch self {
        case .reason(let text): return text
        case .control(let issue): return issue.text
        }
    }
}

// Both ends derive the team from their own signature. Neither IPC messages
// nor an Info.plist field supplied by a caller can configure peer identity.
public func coolingPeerRequirement(identifier: String) throws -> String {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var information: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
          let dictionary = information as? [String: Any],
          let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
          team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil
    else { throw CoolingFailure.reason("An Apple Development or Developer ID signature from the same team is required.") }
    let forbidden = [
        "com.apple.security.get-task-allow",
        "com.apple.security.cs.disable-library-validation",
        "com.apple.security.cs.allow-dyld-environment-variables",
        "com.apple.security.cs.allow-unsigned-executable-memory",
        "com.apple.security.cs.disable-executable-page-protection",
        "com.apple.security.cs.allow-jit"
    ]
    let constraints = forbidden.map { "!(entitlement[\"\($0)\"] exists)" }.joined(separator: " and ")
    let protocolMark = identifier == coolingAppID ? " and info[DexterityFanProtocol] = \"1\"" : ""
    let requirement = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\" and \(constraints)\(protocolMark)"
    var compiled: SecRequirement?
    guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess else {
        throw CoolingFailure.reason("Could not check the code signing requirement.")
    }
    return requirement
}

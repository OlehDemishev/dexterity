// Adapted from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Packages/MacFanOverrideKit/Sources/CoolingCore/CoolingCoordinator.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Rewritten as a pure state machine for Dexterity's one helper: no older helpers, no per-fan
// qualification, no Low Power Mode, and control that ended is never taken again without the user.

import FanContract
import Foundation

/// What the user chose for the fans. Never stored: after every start of the app macOS has them.
public enum FanProfile: Hashable, Codable, Sendable {
    case system, silent, adaptive, turbo
    /// One of the user's own, by its id.
    case preset(String)

    /// The ones every Mac has.
    public static let builtIn: [FanProfile] = [.system, .silent, .adaptive, .turbo]

    /// Its speeds follow a temperature.
    public var needsTemperature: Bool {
        switch self {
        case .system, .turbo: return false
        case .silent, .adaptive, .preset: return true
        }
    }
}

/// The registration of the root helper, as macOS tells it.
public enum FanHelperStatus: String, Codable, Sendable {
    /// A build that cannot have it: not signed by a team, or without the helper.
    case unavailable
    case notRegistered, requiresApproval, enabled
}

public enum FanRequest: Equatable, Sendable {
    case status
    /// The check of a Mac nobody has tried (ADR-0065 point 6).
    case check
    case apply(targets: [Int], lease: String?)
    case heartbeat(String)
    case release(String)
}

/// Why control ended or did not start.
public enum FanNotice: Codable, Hashable, Sendable {
    case issue(CoolingIssue)
    /// Another program or another session holds the fans.
    case busy
    case noAnswer
    case refused
    case checkPassed
}

extension CoolingIssue {
    /// `text` (FanContract, which has no catalog) in the app's language.
    public var localized: String {
        let comment: StaticString = "Why the control of the Mac's fans ended. Shown under the fan profile."
        switch self {
        case .rampTimeout: return Loc.string("Fan speeds did not reach the targets within 30 seconds.", comment: comment)
        case .globalModeDenied: return Loc.string("The controller rejected the request for shared manual mode.", comment: comment)
        case .globalModeReadback: return Loc.string("The controller did not confirm the shared mode change.", comment: comment)
        case .changedOwnership: return Loc.string("Fan ownership changed during control.", comment: comment)
        case .invalidTemperature: return Loc.string("Fresh temperatures within the allowed range are unavailable.", comment: comment)
        case .targetRejected: return Loc.string("The controller rejected the requested fan speed.", comment: comment)
        case .leaseExpired: return Loc.string("The helper lost contact with the app.", comment: comment)
        case .thermalLimit: return Loc.string("The CPU is above 85 °C: manual control may only speed the fans up, and above 100 °C only to maximum. macOS is back in control.", comment: comment)
        case .checkTooHot: return Loc.string("The Mac is above 85 °C. Let it cool down, then check the fans again.", comment: comment)
        case .checkFansBusy: return Loc.string("macOS already runs the fans fast. Check them again when the Mac is idle.", comment: comment)
        case .returnTimeout: return Loc.string("The fans did not return to macOS within 30 seconds.", comment: comment)
        }
    }
}

/// What the window shows.
public enum FanControlPhase: String, Codable, Sendable {
    case connecting, system, starting, active, checking, needsCheck, conflict, recovering, unavailable
}

/// Decides what to ask the helper next. Holds no timer and calls nothing: `next` says what to send, `receive` and `failed` take
/// what came of it. One request at a time. Main thread.
public struct FanController {
    public private(set) var profile = FanProfile.system
    public private(set) var reply: CoolingReply?
    public private(set) var notice: FanNotice?
    private var lease: String?
    private var inFlight: FanRequest?
    private var checkStarted: TimeInterval?
    private var lastStatus = -Double.infinity
    private var dropConnection = false
    /// The speeds last asked for.
    private var asked: [Int] = []
    private var boostUntil: TimeInterval?
    private var afterBoost = FanProfile.system
    /// The user's own profiles.
    public private(set) var presets: [FanPreset] = []

    /// Boost: Turbo for this long, then what was chosen before.
    public static let boostTime: TimeInterval = 5 * 60

    /// A check that has not ended by then is given up. The helper bounds each of its steps itself.
    static let checkLimit: TimeInterval = 120

    public init() {}

    /// The fans are, or may be about to be, in this app's hands: the helper has to be asked in time.
    public var holding: Bool {
        if lease != nil || checkStarted != nil || profile != .system { return true }
        switch inFlight {
        case .apply, .check, .release: return true
        default: return false
        }
    }

    /// The user went back to macOS while a lease was still on its way: it is given back at once, not at the next tick.
    public var owesRelease: Bool { lease != nil && profile == .system && checkStarted == nil }

    /// True once after control was given up without the helper's word: closing the connection makes it hand the fans back.
    public mutating func takeDisconnect() -> Bool {
        defer { dropConnection = false }
        return dropConnection
    }

    public var phase: FanControlPhase {
        guard let reply else { return .connecting }
        if checkStarted != nil { return .checking }
        switch reply.state {
        case "conflict": return .conflict
        case "recovery": return .recovering
        case "unavailable": return .unavailable
        default: break
        }
        if lease != nil && reply.state == "confirmed" && profile != .system { return .active }
        if profile != .system { return .starting }
        if reply.fanCheck == .needed { return .needsCheck }
        return .system
    }

    public var fans: [CoolingFan] { reply?.fans ?? [] }
    public var boosting: Bool { boostUntil != nil }

    public func preset(_ profile: FanProfile) -> FanPreset? {
        guard case .preset(let id) = profile else { return nil }
        return presets.first { $0.id == id }
    }

    /// The reading the chosen profile follows.
    public var sensorID: String { preset(profile)?.sensor.sensorID ?? FanPreset.Sensor.cpu.sensorID }

    /// A profile that is gone gives the fans back.
    public mutating func setPresets(_ presets: [FanPreset]) {
        self.presets = presets
        if case .preset = afterBoost, preset(afterBoost) == nil { afterBoost = .system }
        if case .preset = profile, preset(profile) == nil { choose(.system) }
    }

    public mutating func choose(_ profile: FanProfile) {
        guard checkStarted == nil || profile == .system else { return }
        if case .preset = profile, preset(profile) == nil { return }
        notice = nil
        if profile == .system {
            checkStarted = nil
        } else if reply?.fanCheck == .needed {
            return
        }
        self.profile = profile
        boostUntil = nil
        lastStatus = -.infinity
    }

    public mutating func toggleBoost(now: TimeInterval) {
        if boostUntil != nil {
            choose(afterBoost)
            return
        }
        let back = profile
        choose(.turbo)
        guard profile == .turbo else { return }
        afterBoost = back
        boostUntil = now + Self.boostTime
    }

    public mutating func startCheck(now: TimeInterval) {
        guard reply?.fanCheck == .needed, lease == nil, checkStarted == nil, inFlight == nil else { return }
        notice = nil
        profile = .system
        checkStarted = now
    }

    /// The next request, or nil while one is under way or there is nothing to say.
    /// `celsius`: the CPU's temperature of the last reading, for the profiles that follow it.
    public mutating func next(now: TimeInterval, celsius: Double? = nil) -> FanRequest? {
        guard inFlight == nil else { return nil }
        if let until = boostUntil, now >= until { choose(afterBoost) }
        let request = decide(now: now, celsius: celsius)
        inFlight = request
        if request == .status { lastStatus = now }
        return request
    }

    private mutating func decide(now: TimeInterval, celsius: Double?) -> FanRequest? {
        if let started = checkStarted {
            if now - started > Self.checkLimit {
                giveUp(.noAnswer)
                return nil
            }
            if let lease { return .heartbeat(lease) }
            return reply?.fanCheck == .running ? .status : .check
        }
        guard profile != .system else {
            if let lease { return .release(lease) }
            return now - lastStatus >= 2 ? .status : nil
        }
        guard let reply else { return .status }
        let fans = reply.fans.sorted { $0.index < $1.index }
        let targets = FanCurves.targets(profile, preset: preset(profile), fans: fans, celsius: celsius,
                                        previous: lease == nil ? [] : asked)
        if let lease {
            guard let targets else {
                // A curve without a temperature has nothing to follow.
                notice = .issue(.invalidTemperature)
                profile = .system
                boostUntil = nil
                return .release(lease)
            }
            // A new speed is asked only once the fans hold the old one.
            guard reply.state == "confirmed", targets != asked else { return .heartbeat(lease) }
            asked = targets
            return .apply(targets: targets, lease: lease)
        }
        guard let targets, !targets.isEmpty else { return .status }
        asked = targets
        return .apply(targets: targets, lease: nil)
    }

    public mutating func receive(_ reply: CoolingReply, now: TimeInterval) {
        guard let request = inFlight else { return }
        inFlight = nil
        self.reply = reply
        let controls = reply.state == "confirmed" || reply.state == "starting"
        switch request {
        case .apply:
            // The user may have gone back to macOS while this was under way: then the lease is released next.
            if controls, let token = reply.lease { lease = token } else { end(reply) }
        case .heartbeat:
            if checkStarted != nil { followCheck(reply) } else if !controls { end(reply) }
        case .release:
            lease = nil
            asked = []
        case .check:
            if reply.fanCheck == .running {
                lease = reply.lease
            } else {
                checkStarted = nil
                notice = reply.issue.map(FanNotice.issue) ?? (reply.state == "conflict" ? .busy : .refused)
            }
        case .status:
            if checkStarted != nil {
                followCheck(reply)
            } else if lease != nil && !controls {
                end(reply)
            } else if profile != .system && ["conflict", "recovery", "unavailable"].contains(reply.state) {
                end(reply)
            }
        }
    }

    /// The request got no answer.
    public mutating func failed() {
        inFlight = nil
        if holding {
            giveUp(.noAnswer)
        } else {
            reply = nil
        }
    }

    /// Sleep, another user, the module stopping: everything is forgotten and the connection closed.
    public mutating func reset() {
        let held = holding
        let presets = self.presets
        self = FanController()
        self.presets = presets
        dropConnection = held
    }

    private mutating func followCheck(_ reply: CoolingReply) {
        guard reply.fanCheck != .running && reply.state != "recovery" else { return }
        checkStarted = nil
        lease = nil
        if reply.fanCheck == .needed || reply.issue != nil {
            notice = reply.issue.map(FanNotice.issue) ?? .refused
        } else {
            notice = .checkPassed
        }
    }

    /// The helper said that control ended or did not start. It is not taken again on its own.
    private mutating func end(_ reply: CoolingReply) {
        // The user's own return to macOS needs no explanation.
        if profile != .system {
            notice = reply.issue.map(FanNotice.issue) ?? (reply.state == "conflict" ? .busy : .refused)
        }
        profile = .system
        boostUntil = nil
        lease = nil
    }

    private mutating func giveUp(_ notice: FanNotice) {
        self.notice = notice
        profile = .system
        boostUntil = nil
        lease = nil
        checkStarted = nil
        reply = nil
        dropConnection = true
    }
}

/// What the menu shows: there only while the fans can be controlled.
public struct FanStatus: Codable, Hashable, Sendable {
    public var profile: FanProfile
    public var boost: Bool
    public var presets: [FanPreset]

    public init(profile: FanProfile, boost: Bool, presets: [FanPreset] = []) {
        (self.profile, self.boost, self.presets) = (profile, boost, presets)
    }
}

/// What the windows show of the control, in `FansState`.
public struct FanControlState: Codable, Hashable, Sendable {
    /// The user's second switch (ADR-0065 point 1).
    public var enabled: Bool
    public var helper: FanHelperStatus
    public var profile: FanProfile
    public var phase: FanControlPhase
    public var notice: FanNotice?
    public var boost: Bool

    public init(enabled: Bool = false, helper: FanHelperStatus = .unavailable, profile: FanProfile = .system,
                phase: FanControlPhase = .connecting, notice: FanNotice? = nil, boost: Bool = false) {
        (self.enabled, self.helper, self.profile, self.phase, self.notice, self.boost) = (enabled, helper, profile, phase, notice, boost)
    }
}

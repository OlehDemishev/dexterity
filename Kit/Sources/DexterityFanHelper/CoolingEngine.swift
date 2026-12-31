// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Sources/MacFanOverrideHelper/CoolingEngine.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed only: identifiers and names.
import Foundation
import FanContract

struct CoolingSnapshot {
    let fans: [CoolingFan]
    let diagnostic: Bool
    /// Whether the controller has the shared mode flag. Without it a mode command takes effect on its own.
    var hasFlag = true
}

/// What a passed fan check is valid for. A new major macOS version can change the fan firmware.
struct CheckedMac: Codable, Equatable {
    let model: String
    let macOS: Int
}

protocol CoolingIO {
    /// Tested by us on real hardware: needs no fan check.
    var supportsPairedControl: Bool { get }
    var mac: CheckedMac? { get }
    func snapshot() throws -> CoolingSnapshot
    func hasCompetitor() -> Bool
    func manual(_ index: Int, diagnostic: Bool) -> Bool
    func target(_ index: Int, _ rpm: Int, diagnostic: Bool) -> Bool
    func auto(_ index: Int, diagnostic: Bool) -> Bool
    func setDiagnostic(_ enabled: Bool) -> Bool
    func thermalLevel() -> CoolingThermal
}

/// Hottest qualified die zone, read by the helper itself.
enum CoolingThermal { case normal, hot, critical, invalid }

enum GlobalClaim: String, Codable {
    case prepared, enabling, enabled
    /// The controller has no shared flag.
    case direct
}

struct CoolingClaim: Codable {
    var original: CoolingFan
    var targets: [Int]
    var entering: Bool?
    // Only F0 carries the transaction marker. The before-images of all fans are persisted
    // together. Absent in journals written by the per-channel helper.
    var global: GlobalClaim?
}

protocol CoolingJournal {
    func load() throws -> [Int: CoolingClaim]
    func save(_ records: [Int: CoolingClaim]) throws
    /// Whether the helper turned Low Power Mode on and still owes turning it off.
    func loadLowPowerOwned() -> Bool
    func saveLowPowerOwned(_ owned: Bool) throws
    /// Whether the user turned off Low Power Mode the helper had turned on; kept until the Mac is on the adapter.
    func loadLowPowerDeclined() -> Bool
    func saveLowPowerDeclined(_ declined: Bool) throws
    /// The Mac whose fans passed the check.
    func loadCheck() -> CheckedMac?
    func saveCheck(_ mac: CheckedMac) throws
}

/// macOS Low Power Mode on battery. The only system setting the helper changes besides the fans.
protocol LowPowerSwitch {
    var isOn: Bool { get }
    /// Read-only: whether the Mac draws from the power adapter.
    var onAdapter: Bool { get }
    func set(_ on: Bool) -> Bool
}

// All commands, timers, connection invalidations and sleep events use the daemon's
// serial hardware queue. Its independent watchdog restarts a stalled helper.
final class CoolingEngine {
    private enum Check {
        case low, high
        /// Both speeds were reached; the fans are on their way back to macOS.
        case returning(owner: UUID, token: String, since: Double)
    }

    private let io: CoolingIO, journal: CoolingJournal, power: LowPowerSwitch
    private let now: () -> TimeInterval
    private var claims: [Int: CoolingClaim]
    private var client: UUID?, token: String?
    private var leaseDeadline = 0.0
    private var desired = [Int]()
    private var startDeadline: Double?
    private var lastCheck = -Double.infinity
    private var lastAttempt = -Double.infinity
    private var lastManual = [Int: Double]()
    private var enableUntil = 0.0
    private var handoffSince: Double?
    private var lastReleaseWrite = -Double.infinity
    private var lastOffCommand = -Double.infinity
    private var offAcknowledged = false
    private var lastCleanSample = -Double.infinity
    private var cleanSamples = 0
    private var matches = 0
    private var sleeping = false
    private var lowPowerOwned: Bool
    private var lowPowerDeclined: Bool
    private var check: Check?
    private var checkedMac: CheckedMac?
    private var lastFailure: (owner: UUID, token: String, text: String, issue: CoolingIssue?, targets: [Int?], actual: [Int?])?

    init(io: CoolingIO, journal: CoolingJournal, power: LowPowerSwitch, now: @escaping () -> TimeInterval) throws {
        self.io = io; self.journal = journal; self.power = power; self.now = now
        lowPowerOwned = journal.loadLowPowerOwned()
        lowPowerDeclined = journal.loadLowPowerDeclined()
        checkedMac = journal.loadCheck()
        do {
            claims = try journal.load()
            guard claims.allSatisfy({ i, c in
                (0...1).contains(i) && i == c.original.index && [0, 3].contains(c.original.mode)
                    && !c.targets.isEmpty && (i == 0 || c.global == nil)
            }), claims[0]?.global == nil || claims.keys.sorted() == Array(0..<claims.count) else {
                throw CoolingFailure.reason("The recovery journal is damaged.")
            }
        } catch {
            // Dexterity: ending here would leave the fans as the lost session set them until the Mac restarts.
            claims = [:]
            try Self.handBackWithoutJournal(io)
            try journal.save([:])
        }
        // No session survives a restart. With fans still claimed, the first tick's abandon() reverts after the handback.
        if claims.isEmpty { revertLowPower() }
    }

    /// The journal says nothing: every fan goes to macOS, unless another fan app runs. Throws while a fan stays manual, so the
    /// journal is kept and the next start tries again.
    private static func handBackWithoutJournal(_ io: CoolingIO) throws {
        guard !io.hasCompetitor() else { throw CoolingFailure.reason("The recovery journal is damaged.") }
        let before = try io.snapshot()
        for fan in before.fans where fan.mode == 1 { _ = io.auto(fan.index, diagnostic: before.diagnostic) }
        if before.diagnostic { _ = io.setDiagnostic(false) }
        let after = try io.snapshot()
        guard !after.diagnostic, after.fans.allSatisfy({ $0.mode != 1 }) else {
            throw CoolingFailure.reason("The recovery journal is damaged.")
        }
    }

    private var allowed: Bool { io.supportsPairedControl || (checkedMac != nil && checkedMac == io.mac) }
    /// How the shared flag reads while this session holds the fans.
    private var sessionFlag: Bool { claims[0]?.global != .direct }

    private func reply(_ state: String, _ message: String, _ s: CoolingSnapshot? = nil,
                       owner: UUID? = nil, verified: [Int] = []) -> CoolingReply {
        var response = CoolingReply(state: state, message: message,
                                    lease: owner != nil && client == owner ? token : nil,
                                    fans: s?.fans ?? [], verified: verified, manualUnavailable: [],
                                    waitingForSystemFans: [])
        response.pairedControl = s != nil && allowed
        response.fanCheck = check != nil ? .running : s != nil && !allowed ? .needed : nil
        response.systemControlConfirmed = claims.isEmpty && s?.diagnostic == false &&
            s?.fans.allSatisfy { $0.mode != 1 } == true && !io.hasCompetitor()
        return response
    }

    private func snapshot() throws -> CoolingSnapshot {
        let s = try io.snapshot()
        guard (1...2).contains(s.fans.count), s.fans.map(\.index) == Array(s.fans.indices), s.fans.allSatisfy({
            [0, 1, 3].contains($0.mode) && $0.actual >= 0 && $0.target >= 0 &&
                $0.minimum > 0 && $0.maximum > $0.minimum
        }) else { throw CoolingFailure.reason("The controller reports an unknown fan state.") }
        return s
    }

    private func persist(_ records: [Int: CoolingClaim]) throws {
        try journal.save(records)
        claims = records
    }

    private func change(_ index: Int, _ action: (inout CoolingClaim) -> Void) throws {
        guard var c = claims[index] else { throw CoolingFailure.reason("No ownership record for the channel.") }
        action(&c)
        var next = claims; next[index] = c
        try persist(next)
    }

    private func failureReply(_ sender: UUID, snapshot: CoolingSnapshot?) -> CoolingReply? {
        guard let failure = lastFailure, failure.owner == sender else { return nil }
        let restored = claims.isEmpty
        var result = reply(restored ? "rejected" : "recovery", failure.text, snapshot,
                           verified: restored ? Array(failure.targets.indices) : [])
        result.issue = failure.issue
        result.failedTargets = failure.targets
        result.failedActual = failure.actual
        return result
    }

    func status(_ sender: UUID) -> CoolingReply {
        do {
            let s = try snapshot()
            if let result = failureReply(sender, snapshot: s) { return result }
            if !claims.isEmpty && client == nil {
                return reply("recovery", "Waiting for confirmation that macOS has control.", s)
            }
            if io.hasCompetitor() || (claims.isEmpty && (s.diagnostic || s.fans.contains { $0.mode == 1 })) {
                return reply("conflict", "Another app is controlling the fans.", s)
            }
            guard let client else { return reply("automatic", "", s) }
            guard client == sender else { return reply("conflict", "Another control session is active.", s) }
            let confirmed = startDeadline == nil && targetsMatch(s)
            return reply(confirmed ? "confirmed" : "starting", "", s, owner: sender,
                         verified: confirmed ? s.fans.map(\.index) : [])
        } catch { return reply("unavailable", error.localizedDescription) }
    }

    /// Starts the check of an untested Mac: every fan holds two speeds, then returns to macOS. Only a pass is recorded.
    /// The index is part of the signed XPC interface; the check always covers all fans.
    func qualify(_ index: Int, sender: UUID) -> CoolingReply {
        guard !allowed else { return reply("unavailable", "On this version, apply a profile to both fans.", try? snapshot()) }
        guard !sleeping else { return reply("unavailable", "The Mac is going to sleep.") }
        guard claims.isEmpty, client == nil else { return reply("conflict", "Another session is active or recovery is in progress.") }
        lastFailure = nil
        do {
            let s = try snapshot()
            guard !io.hasCompetitor(), !s.diagnostic, s.fans.allSatisfy({ $0.mode != 1 }) else {
                return reply("conflict", "The controller is already busy.", s)
            }
            let low = Self.checkSpeeds(s, percent: 40)
            // Slowing down fans that macOS runs faster would work against the heat.
            guard zip(s.fans, low).allSatisfy({ $0.actual <= $1 }) else { throw CoolingFailure.control(.checkFansBusy) }
            check = .low
            try checkHardware(low)
            try begin(s, speeds: low, sender: sender)
            return status(sender)
        } catch { return fail(error, sender: sender) }
    }

    private static func checkSpeeds(_ s: CoolingSnapshot, percent: Int) -> [Int] {
        s.fans.map { $0.minimum + ($0.maximum - $0.minimum) * percent / 100 }
    }

    /// The fans held the current speed: take the next one, or hand them back after the last.
    private func advanceCheck(_ s: CoolingSnapshot) throws {
        switch check {
        case .low:
            check = .high
            desired = Self.checkSpeeds(s, percent: 70)
            resetProof()
            try issueTargets()
        case .high:
            guard let owner = client, let lease = token else { return }
            check = .returning(owner: owner, token: lease, since: now())
            abandon()
        case .returning, nil: break
        }
    }

    private func finishCheck() {
        guard case let .returning(owner, lease, since) = check else { return }
        let late = now() - since > 30
        guard late || claims.isEmpty else { return }
        check = nil
        do {
            guard !late else { throw CoolingFailure.control(.returnTimeout) }
            // Next to another fan app the return ends on less proof than a pass needs.
            guard !io.hasCompetitor() else { throw CoolingFailure.control(.changedOwnership) }
            guard let mac = io.mac else { throw CoolingFailure.reason("Could not save the result of the fan check.") }
            try journal.saveCheck(mac)
            checkedMac = mac
        } catch CoolingFailure.control(let issue) {
            lastFailure = (owner, lease, issue.text, issue, [], [])
        } catch {
            lastFailure = (owner, lease, "Could not save the result of the fan check.", nil, [], [])
        }
    }

    private func checkHardware(_ speeds: [Int]? = nil) throws {
        guard !io.hasCompetitor() else { throw CoolingFailure.control(.changedOwnership) }
        let level = io.thermalLevel()
        if level == .normal { return }
        guard level != .invalid else { throw CoolingFailure.control(.invalidTemperature) }
        guard check == nil else { throw CoolingFailure.control(.checkTooHot) }
        // Hot silicon: manual control may only run fans at or above the speed macOS ran
        // before the takeover; near the limit only the maximum is allowed.
        let wanted = speeds ?? desired
        let s = try snapshot()
        let allowed = wanted.count == s.fans.count && s.fans.allSatisfy { fan in
            guard wanted.indices.contains(fan.index) else { return false }
            let rpm = wanted[fan.index]
            if level == .critical { return rpm >= fan.maximum }
            // A tachometer reads up to ~2 % around a held speed: macOS's own speed must not count as slower.
            let before = claims[fan.index]?.original.actual ?? fan.actual
            return rpm >= before - before * 3 / 100
        }
        guard allowed else { throw CoolingFailure.control(.thermalLimit) }
    }

    private func owned(_ fan: CoolingFan) -> Bool {
        guard let c = claims[fan.index] else { return false }
        if fan.mode != 1 { return true }
        if c.targets.contains(fan.target) { return true }
        // A journaled mode command can initialize a new firmware-selected RPM
        // before a process crash. This window applies only to a complete before-image.
        return claims[0]?.global != nil && c.entering == true &&
            (fan.target == 0 || (fan.minimum...fan.maximum).contains(fan.target))
    }

    /// On an untested Mac firmware may replace the target we wrote. A fan left in manual mode is the greater risk there,
    /// so a journaled one goes back to macOS whatever its target says.
    private func releasable(_ fan: CoolingFan) -> Bool { owned(fan) || !io.supportsPairedControl }

    /// Another fan app is open and has set a speed of its own: the fan is that app's until it quits.
    /// shortcut: a fan it took at exactly our speed looks like ours and goes to macOS once.
    private func taken(_ fan: CoolingFan) -> Bool {
        guard fan.mode == 1, let c = claims[fan.index], io.hasCompetitor() else { return false }
        // After 8 s no mode command of ours can still land, so only the target tells whose fan it is.
        if let since = handoffSince, now() - since >= 8 { return !c.targets.contains(fan.target) }
        return !owned(fan)
    }

    /// The shared flag serves both fans. While another app holds one of them, clearing the flag would take that fan away, and
    /// our own fan in automatic mode under a set flag is not known to follow the heat: neither is touched.
    private func yields(_ s: CoolingSnapshot) -> Bool { claims[0]?.global != .direct && s.fans.contains(where: taken) }

    /// Without the shared flag a mode command can land after the helper looked: before it exits it has to look again.
    var mayTurnManualLate: Bool {
        !claims.isEmpty && !sessionFlag && lastManual.values.contains { now() - $0 < 2 }
    }

    private func checkOwned(_ s: CoolingSnapshot, diagnostic: Bool) throws {
        guard !io.hasCompetitor(), s.diagnostic == diagnostic, s.fans.allSatisfy(owned) else {
            throw CoolingFailure.control(.changedOwnership)
        }
    }

    func apply(_ r: CoolingRequest, sender: UUID) -> CoolingReply {
        guard !sleeping else { return reply("unavailable", "The Mac is going to sleep.") }
        guard r.version == 1, (1...2).contains(r.targets.count) else { return reply("invalid", "Invalid request.") }
        if r.targets.allSatisfy({ $0 == nil }) { return release(sender: sender, lease: r.lease) }
        if !claims.isEmpty || client != nil {
            guard client == sender, token == r.lease, now() < leaseDeadline else {
                return reply("conflict", "Another session is active or recovery is in progress.")
            }
        } else if r.lease != nil { return reply("expired", "The session expired.") }
        guard check == nil else { return reply("conflict", "The fan check is still running.") }
        let speeds = r.targets.compactMap { $0 }
        guard speeds.count == r.targets.count else {
            return reply("invalid", "Manual mode on one fan alongside system mode on the other is not verified.", try? snapshot())
        }
        do {
            let s = try snapshot()
            guard allowed else { return reply("unavailable", "Check the fans on this Mac first.", s) }
            guard speeds.count == s.fans.count else { return reply("invalid", "Invalid request.", s) }
            guard zip(s.fans, speeds).allSatisfy({ ($0.minimum...$0.maximum).contains($1) }) else {
                return reply("invalid", "The target is outside the hardware limits.", s)
            }
            try checkHardware(speeds)
            if client == nil {
                guard claims.isEmpty, !s.diagnostic, s.fans.allSatisfy({ $0.mode != 1 }) else {
                    return reply("conflict", "The controller is already busy.", s)
                }
                try begin(s, speeds: speeds, sender: sender)
            } else {
                let enabling = claims[0]?.global == .enabling
                try checkOwned(s, diagnostic: enabling ? s.diagnostic : sessionFlag)
                if desired != speeds {
                    // Preserve a running deadline when a ramp is still unproven.
                    desired = speeds
                    resetProof()
                    if !enabling { try issueTargets() }
                }
            }
            leaseDeadline = now() + 8
            if let wish = r.lowPower { updateLowPower(wish) }
            return status(sender)
        } catch { return fail(error, sender: sender) }
    }

    // Turns Low Power Mode on only when it is off and nobody declined it; never touches the user's own.
    private func updateLowPower(_ wanted: Bool) {
        clearDeclineOnAdapter()
        guard wanted else { revertLowPower(); return }
        if lowPowerOwned {
            // Off by hand while ours: write the battery profile off too, so the flag can be dropped without a leftover.
            if !power.isOn {
                revertLowPower()
                lowPowerDeclined = true
                try? journal.saveLowPowerDeclined(true) // unsaved, it still holds until the helper restarts
            }
            return
        }
        guard !lowPowerDeclined, !power.isOn, (try? journal.saveLowPowerOwned(true)) != nil else { return }
        lowPowerOwned = true
        // A failed switch keeps the marker: the session end reverts, so this request runs pmset only once.
        _ = power.set(true)
    }

    // The app's false wish has many causes; only the helper's own adapter reading ends a decline.
    private func clearDeclineOnAdapter() {
        guard lowPowerDeclined, power.onAdapter, (try? journal.saveLowPowerDeclined(false)) != nil else { return }
        lowPowerDeclined = false
    }

    private func revertLowPower() {
        guard lowPowerOwned, power.set(false), (try? journal.saveLowPowerOwned(false)) != nil else { return }
        lowPowerOwned = false
    }

    private func begin(_ s: CoolingSnapshot, speeds: [Int], sender: UUID) throws {
        var next = [Int: CoolingClaim]()
        for f in s.fans { next[f.index] = CoolingClaim(original: f, targets: [f.target]) }
        next[0]?.global = s.hasFlag ? .prepared : .direct
        try persist(next)
        client = sender; token = UUID().uuidString; desired = speeds; lastFailure = nil
        leaseDeadline = now() + 8
        resetProof()
        lastManual = [:]
        guard s.hasFlag else { try issueTargets(); return }
        // On this model the first per-channel mode command can be rejected
        // with the fans parked. The original still advances to the global flag.
        for i in speeds.indices {
            try checkHardware()
            try checkOwned(try snapshot(), diagnostic: false)
            try change(i) { $0.entering = true }
            if !io.manual(i, diagnostic: false) { break }
        }
        try checkHardware()
        try checkOwned(try snapshot(), diagnostic: false)
        try change(0) { $0.global = .enabling }
        enableUntil = now() + 8
        guard io.setDiagnostic(true) else { throw CoolingFailure.control(.globalModeDenied) }
        try observeEnable(try snapshot())
    }

    // Readback on this controller can lag an acknowledged command. The
    // before-image remains armed even after an ambiguous transport failure.
    private func observeEnable(_ s: CoolingSnapshot) throws {
        try checkOwned(s, diagnostic: s.diagnostic)
        if s.diagnostic {
            try change(0) { $0.global = .enabled }
            try issueTargets()
        } else if now() >= enableUntil {
            throw CoolingFailure.control(.globalModeReadback)
        }
    }

    private func resetProof() {
        matches = 0; lastCheck = -.infinity
        if startDeadline == nil { startDeadline = now() + 30 }
    }

    private func issueTargets() throws {
        lastAttempt = now()
        for (i, rpm) in desired.enumerated() {
            try checkHardware()
            var s = try snapshot()
            try checkOwned(s, diagnostic: sessionFlag)
            if s.fans[i].mode != 1 {
                // Without the flag a command lands up to a second late: a repeat too soon could undo the target.
                if !sessionFlag, let sent = lastManual[i], now() - sent < 3 { continue }
                try change(i) { $0.entering = true }
                lastManual[i] = now()
                _ = io.manual(i, diagnostic: sessionFlag)
                s = try snapshot()
                try checkOwned(s, diagnostic: sessionFlag)
                if s.fans[i].mode != 1 { continue }  // retry on a later daemon tick
            }
            let previous = s.fans[i].target
            if previous != rpm {
                try change(i) { $0.targets = [previous, rpm]; $0.entering = false }
                guard io.target(i, rpm, diagnostic: sessionFlag) else {
                    throw CoolingFailure.control(.targetRejected)
                }
            }
            let after = try snapshot()
            try checkOwned(after, diagnostic: sessionFlag)
            if after.fans[i].mode == 1 && after.fans[i].target == rpm {
                if claims[i]?.targets != [rpm] || claims[i]?.entering == true {
                    try change(i) { $0.targets = [rpm]; $0.entering = false }
                }
            }
        }
    }

    private func matchesTarget(_ fan: CoolingFan) -> Bool {
        let rpm = desired[fan.index]
        return fan.mode == 1 && fan.target == rpm && fan.actual > 0 &&
            abs(fan.actual - rpm) <= max(120, rpm / 20)
    }

    private func targetsMatch(_ s: CoolingSnapshot) -> Bool {
        desired.count == s.fans.count && s.diagnostic == sessionFlag && s.fans.allSatisfy(matchesTarget)
    }

    func tick() {
        // Between sessions only: during one, applies check it, and nothing runs ahead of a fan handback.
        guard !claims.isEmpty else { clearDeclineOnAdapter(); return }
        guard let sender = client else { abandon(); finishCheck(); return }
        guard now() < leaseDeadline else {
            _ = fail(CoolingFailure.control(.leaseExpired), sender: sender)
            return
        }
        do {
            try checkHardware()
            let s = try snapshot()
            if claims[0]?.global == .enabling {
                try observeEnable(s)
                return
            }
            try checkOwned(s, diagnostic: sessionFlag)
            if targetsMatch(s) {
                if startDeadline == nil { return }
                if now() - lastCheck >= 0.9 { matches += 1; lastCheck = now() }
                if matches >= 3, let due = startDeadline, now() <= due { startDeadline = nil; try advanceCheck(s); return }
            } else {
                matches = 0
                if startDeadline == nil { resetProof() }
            }
            if let due = startDeadline, now() >= due {
                throw CoolingFailure.control(.rampTimeout)
            }
            // Without the flag a fan turns manual on its own time and must not wait there for its target.
            if now() - lastAttempt >= (sessionFlag ? 3 : 0.9) && s.fans.contains(where: { $0.mode != 1 || $0.target != desired[$0.index] }) {
                try issueTargets()
            }
        } catch { _ = fail(error, sender: sender) }
    }

    private func restore() throws {
        guard !claims.isEmpty else { return }
        if handoffSince == nil { handoffSince = now() }
        var s = try snapshot()
        guard !yields(s) else { throw CoolingFailure.reason("The handoff is waiting for the controller to be released.") }
        let phase = claims[0]?.global
        guard !s.diagnostic || phase == .enabling || phase == .enabled else {
            throw CoolingFailure.reason("An external shared controller mode was detected.")
        }
        let indices = claims.keys.sorted()
        guard indices.allSatisfy(s.fans.indices.contains), phase == nil || indices.count == s.fans.count else {
            throw CoolingFailure.reason("The controller reports an unknown fan state.")
        }
        guard indices.allSatisfy({ releasable(s.fans[$0]) }) else {
            throw CoolingFailure.reason("The manual target was changed externally.")
        }
        let writeDue = now() - lastReleaseWrite >= 3
        if s.diagnostic || s.fans.contains(where: { $0.mode == 1 }) {
            cleanSamples = 0
            lastCleanSample = -.infinity
        }
        for i in indices where writeDue {
            s = try snapshot()
            guard !yields(s), !s.diagnostic || phase == .enabling || phase == .enabled,
                  indices.allSatisfy({ releasable(s.fans[$0]) }) else {
                throw CoolingFailure.reason("Ownership changed while handing control back.")
            }
            if s.fans[i].mode == 1 && !taken(s.fans[i]) {
                // A build-9 journal with an interrupted per-channel handoff
                // cannot attribute an arbitrary firmware-initialized target.
                guard phase != nil || claims[i]?.entering != true else {
                    throw CoolingFailure.reason("The owner of an earlier transition is not confirmed.")
                }
                lastReleaseWrite = now()
                _ = io.auto(i, diagnostic: s.diagnostic)
            }
        }
        s = try snapshot()
        let mayOwnFlag = phase == .enabling || phase == .enabled
        if mayOwnFlag && (s.diagnostic || !offAcknowledged) && now() - lastOffCommand >= 3 {
            guard !yields(s),
                  indices.allSatisfy({ releasable(s.fans[$0]) }) else {
                throw CoolingFailure.reason("The owner of the shared mode is not confirmed.")
            }
            // Send OFF even when a queued ON is still invisible. A later tick
            // can send OFF again if the controller subsequently publishes ON.
            lastOffCommand = now()
            offAcknowledged = io.setDiagnostic(false)
            s = try snapshot()
        }
        guard !s.diagnostic, !yields(s), indices.allSatisfy({ s.fans[$0].mode != 1 }) else {
            throw CoolingFailure.reason("Waiting for system control to be confirmed.")
        }
        // With the shared flag cleared, both raw 0 (automatic) and 3 (parked)
        // are system states. A recovered legacy claim retains its original proof.
        if phase == nil && !indices.allSatisfy({ s.fans[$0].mode == claims[$0]?.original.mode }) {
            throw CoolingFailure.reason("Waiting for the original controller mode.")
        }
        if phase != nil {
            if now() - lastCleanSample > 2.5 { cleanSamples = 0 }
            if now() - lastCleanSample >= 0.9 {
                cleanSamples += 1
                lastCleanSample = now()
            }
            // Next to another fan app a later change is that app's, not a late command of ours: once all of ours have
            // landed, one clean reading ends the handoff.
            let settled = io.hasCompetitor() && phase != .enabling && claims.values.allSatisfy { $0.entering != true }
                && lastManual.values.allSatisfy { now() - $0 >= 8 }
            guard let since = handoffSince, settled || (now() - since >= 8 && cleanSamples >= 3),
                  !mayOwnFlag || offAcknowledged else {
                throw CoolingFailure.reason("Waiting for a stable confirmation that macOS has control.")
            }
        }
        let confirm = try snapshot()
        guard !confirm.diagnostic, !yields(confirm), indices.allSatisfy({
            phase == nil ? confirm.fans[$0].mode == claims[$0]?.original.mode : confirm.fans[$0].mode != 1
        }) else { throw CoolingFailure.reason("A second reading did not confirm that macOS has control.") }
        try persist([:])
        handoffSince = nil; lastReleaseWrite = -.infinity; lastOffCommand = -.infinity
        offAcknowledged = false; lastCleanSample = -.infinity; cleanSamples = 0
    }

    @discardableResult
    func abandon() -> CoolingReply {
        let touched = claims.keys.sorted()
        client = nil; token = nil; desired = []; startDeadline = nil
        let result: CoolingReply
        do {
            try restore()
            result = reply("automatic", "macOS control is confirmed.", try? snapshot(), verified: touched)
        } catch { result = reply("recovery", error.localizedDescription, try? snapshot()) }
        // Every session end (release, failure, lease expiry, disconnect, sleep, SIGTERM) passes here; fans go first.
        revertLowPower()
        return result
    }

    private func fail(_ error: Error, sender: UUID) -> CoolingReply {
        check = nil
        var issue: CoolingIssue?
        if case let CoolingFailure.control(code) = error { issue = code }
        guard let owner = client, let oldToken = token else {
            var result = reply("rejected", error.localizedDescription, try? snapshot())
            result.issue = issue
            return result
        }
        let actual = (try? snapshot())?.fans.map { Optional($0.actual) } ?? desired.map { _ in nil }
        let wanted = desired.map(Optional.init)
        let restored = abandon()
        lastFailure = (owner, oldToken, error.localizedDescription, issue, wanted, actual)
        return failureReply(sender, snapshot: try? snapshot()) ?? restored
    }

    func release(sender: UUID, lease: String?) -> CoolingReply {
        if claims.isEmpty { lastFailure = nil; return status(sender) }
        // Both speeds of the check are proven and the fans are already on their way back.
        if case let .returning(owner, old, _) = check, owner == sender, old == lease { return status(sender) }
        guard client == sender, let token, token == lease else { return reply("conflict", "This control session belongs to someone else.") }
        lastFailure = nil
        check = nil
        return abandon()
    }

    func heartbeat(sender: UUID, lease: String) -> CoolingReply {
        if let failure = lastFailure, failure.token == lease, let result = failureReply(sender, snapshot: try? snapshot()) { return result }
        if case let .returning(owner, old, _) = check, owner == sender, old == lease { return status(sender) }
        guard !sleeping, sender == client, token == lease, now() < leaseDeadline else {
            return reply("expired", "The control session expired.")
        }
        leaseDeadline = now() + 8
        return status(sender)
    }

    func disconnected(_ sender: UUID) {
        guard client == sender else { return }
        check = nil
        abandon()
    }
    func prepareForSleep() -> Bool {
        sleeping = true
        check = nil
        return claims.isEmpty || abandon().state == "automatic"
    }
    func didWake() {
        if !claims.isEmpty { abandon() }
        sleeping = false
    }
}

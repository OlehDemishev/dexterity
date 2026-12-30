// Copied from MacFanOverride (github.com/huntly-digital/MacFanOverride, commit 47c92f1,
// Tests/CoolingEngineChecks.swift), MIT License, Copyright (c) 2026 Huntly Digital.
// See THIRD-PARTY-NOTICES.md. Changed only: identifiers and names.
import Foundation
import Testing
import FanContract
@testable import DexterityFanHelper

private final class Fake: CoolingIO, CoolingJournal, LowPowerSwitch {
    var supportsPairedControl = true
    var mac: CheckedMac? = CheckedMac(model: "Mac16,10", macOS: 27), checked: CheckedMac?, failCheckSave = false
    var hasFlag = true, autoDelay = 0.0
    var fans = (0...1).map { CoolingFan(index: $0, mode: 3, target: 0, actual: 0, minimum: 1000, maximum: 4000) }
    var records = [Int: CoolingClaim]()
    var time = 100.0, thermal = true, competitor = false, diagnostic = false
    var level = CoolingThermal.normal
    var acceptManualAt = 100.0, failTarget: Int?, failClear = false, failSave = false
    var immediateMotion = true, preflightManualSucceeds = false
    var enableDelay = 0.0, disableDelay = 0.0, enableRejected = false
    var modeDelay = 0.0, targetDelay = 0.0
    private var pending = [(at: Double, run: () -> Void)]()
    var writes = [String]()
    var lowPowerOn = false, lowPowerOwned = false, lowPowerDeclined = false, lowPowerSets = [Bool]()
    var onAdapter = false, failLowPowerOn = false
    var checkpoints = [(records: [Int: CoolingClaim], fans: [CoolingFan], flag: Bool)]()

    func snapshot() throws -> CoolingSnapshot {
        let ready = pending.filter { $0.at <= time }.sorted { $0.at < $1.at }
        pending.removeAll { $0.at <= time }
        for event in ready { event.run() }
        return CoolingSnapshot(fans: fans, diagnostic: diagnostic, hasFlag: hasFlag)
    }
    private func enqueue(_ delay: Double, _ action: @escaping () -> Void) {
        if delay == 0 { action() } else { pending.append((time + delay, action)) }
    }
    func hasCompetitor() -> Bool { competitor }
    func thermalLevel() -> CoolingThermal { thermal ? level : .invalid }
    var failLoad = false
    func load() throws -> [Int: CoolingClaim] {
        if failLoad { throw CoolingFailure.reason("unreadable") }
        return records
    }
    func save(_ next: [Int: CoolingClaim]) throws {
        if failSave { throw CoolingFailure.reason("disk") }
        records = next
        checkpoints.append((records, fans, diagnostic))
    }
    var isOn: Bool { lowPowerOn }
    func set(_ on: Bool) -> Bool {
        precondition(!on || lowPowerOwned) // the intent is durable before the switch turns on
        lowPowerSets.append(on)
        writes.append("lowPower:\(on)") // ordered against the fan writes
        if on && failLowPowerOn { return false }
        lowPowerOn = on
        return true
    }
    func loadLowPowerOwned() -> Bool { lowPowerOwned }
    func saveLowPowerOwned(_ owned: Bool) throws {
        if failSave { throw CoolingFailure.reason("disk") }
        lowPowerOwned = owned
    }
    func loadLowPowerDeclined() -> Bool { lowPowerDeclined }
    func saveLowPowerDeclined(_ declined: Bool) throws {
        if failSave { throw CoolingFailure.reason("disk") }
        lowPowerDeclined = declined
    }
    func loadCheck() -> CheckedMac? { checked }
    func saveCheck(_ mac: CheckedMac) throws {
        precondition(records.isEmpty && fans.allSatisfy { $0.mode != 1 }) // a pass includes the return to macOS
        if failCheckSave { throw CoolingFailure.reason("disk") }
        checked = mac
    }
    func update(_ i: Int, mode: Int? = nil, target: Int? = nil, actual: Int? = nil) {
        let f = fans[i]
        fans[i] = CoolingFan(index: i, mode: mode ?? f.mode, target: target ?? f.target,
                             actual: actual ?? f.actual, minimum: f.minimum, maximum: f.maximum)
    }

    private func sent(_ write: String) {
        writes.append(write)
        // Only the hand-back of an unreadable journal writes without a record.
        precondition(!records.isEmpty || failLoad)
        checkpoints.append((records, fans, diagnostic))
    }
    func manual(_ i: Int, diagnostic flag: Bool) -> Bool {
        precondition(diagnostic == flag)
        let canSet = flag || !hasFlag ? time >= acceptManualAt : preflightManualSucceeds
        if canSet { enqueue(modeDelay) { self.update(i, mode: 1, target: 1500) } }
        sent("manual\(i):\(flag)")
        return canSet
    }
    func target(_ i: Int, _ rpm: Int, diagnostic flag: Bool) -> Bool {
        precondition(flag == hasFlag && diagnostic == flag && fans[i].mode == 1 && records[i]!.targets.contains(rpm))
        if i != failTarget { enqueue(targetDelay) { self.update(i, target: rpm, actual: self.immediateMotion ? rpm : nil) } }
        sent("target\(i)")
        return i != failTarget
    }
    func auto(_ i: Int, diagnostic flag: Bool) -> Bool {
        precondition(flag == diagnostic && fans[i].mode == 1)
        enqueue(autoDelay) { self.update(i, mode: 0) }
        sent("auto\(i)")
        return true
    }
    func setDiagnostic(_ enabled: Bool) -> Bool {
        precondition(hasFlag && (records.count == fans.count || failLoad))
        if enabled { precondition(!diagnostic && records[0]?.global == .enabling) }
        if enabled || !failClear {
            enqueue(enabled ? enableDelay : disableDelay) { self.diagnostic = enabled }
        }
        sent("flag:\(enabled)")
        return enabled ? !enableRejected : !failClear
    }
    func engine() throws -> CoolingEngine { try CoolingEngine(io: self, journal: self, power: self, now: { self.time }) }
}

// shortcut: assertions are still precondition, so a failure crashes the test run; move to #expect when touching a check.
@Suite(.serialized) enum CoolingEngineChecks {
    static let user = UUID(), other = UUID()
    static func apply(_ e: CoolingEngine, _ a: Int? = 3000, _ b: Int? = 3000, _ token: String? = nil,
                      lowPower: Bool? = nil) -> CoolingReply {
        e.apply(.init(version: 1, targets: [a, b], lease: token, lowPower: lowPower), sender: user)
    }
    fileprivate static func seconds(_ count: Int, _ e: CoolingEngine, _ f: Fake, _ token: String) {
        for _ in 0..<count { f.time += 1; e.tick(); _ = e.heartbeat(sender: user, lease: token) }
    }
    fileprivate static func handoff(_ e: CoolingEngine, _ f: Fake, _ token: String) {
        let result = e.release(sender: user, lease: token)
        precondition(result.state == "recovery" && result.systemControlConfirmed == false && !f.records.isEmpty)
        finishHandoff(e, f)
        precondition(e.status(user).state == "automatic" && e.status(user).systemControlConfirmed == true)
    }

    fileprivate static func finishHandoff(_ e: CoolingEngine, _ f: Fake) {
        for _ in 0..<12 where !f.records.isEmpty { f.time += 1; e.tick() }
        precondition(f.records.isEmpty && !f.diagnostic && f.fans.allSatisfy { $0.mode != 1 })
    }

    @Test static func anUnreadableJournalStillHandsTheFansBack() throws {
        let f = Fake()
        f.failLoad = true
        f.diagnostic = true
        f.fans = (0...1).map { CoolingFan(index: $0, mode: 1, target: 4000, actual: 4000, minimum: 1000, maximum: 4000) }
        _ = try f.engine()
        precondition(!f.diagnostic && f.fans.allSatisfy { $0.mode != 1 } && f.records.isEmpty)
        // Next to another fan app nothing is touched, and the helper does not start.
        let g = Fake()
        g.failLoad = true
        g.competitor = true
        g.fans = f.fans.map { CoolingFan(index: $0.index, mode: 1, target: 4000, actual: 4000, minimum: 1000, maximum: 4000) }
        precondition((try? g.engine()) == nil && g.writes.isEmpty)
    }

    @Test static func profiles() throws {
        let f = Fake(), e = try f.engine()
        precondition(e.status(user).pairedControl == true && e.status(user).state == "automatic")
        f.acceptManualAt = f.time + 9 // cold controller retains modes 3 and 0 for several seconds
        let start = apply(e), token = start.lease!
        precondition(start.state == "starting" && f.diagnostic && start.verified.isEmpty)
        precondition(f.writes.prefix(2) == ["manual0:false", "flag:true"])
        precondition(e.release(sender: other, lease: token).state == "conflict")
        precondition(e.heartbeat(sender: other, lease: token).state == "expired")
        f.update(0, mode: 0, target: 1000); f.update(1, mode: 0, target: 1000)
        seconds(9, e, f, token)
        precondition(f.fans.allSatisfy { $0.target == 3000 })
        e.tick(); e.tick()
        precondition(e.heartbeat(sender: user, lease: token).state == "starting")
        seconds(3, e, f, token)
        precondition(e.status(user).state == "confirmed" && e.status(user).verified == [0, 1])
        let stableWrites = f.writes.count
        precondition(apply(e, 3000, 3000, token).state == "confirmed" && f.writes.count == stableWrites)
        let edit = apply(e, 2600, 3200, token)
        precondition(edit.state == "starting" && edit.lease == token)
        seconds(3, e, f, token)
        precondition(e.status(user).state == "confirmed" && f.fans.map(\.actual) == [2600, 3200])
        f.update(1, actual: 1000); e.tick()
        precondition(e.status(user).state == "starting")
        handoff(e, f, token)
        print("PASS parked and intervening firmware states, one paired request, three distinct tachometer samples, retargeting and return")
    }

    @Test static func failures() throws {
        let f = Fake(), e = try f.engine()
        precondition(apply(e, nil, 3200).state == "invalid" && f.writes.isEmpty)
        precondition(apply(e, 5000, 3000).state == "invalid" && f.writes.isEmpty)
        f.supportsPairedControl = false
        precondition(apply(e).state == "unavailable" && f.writes.isEmpty)
        f.supportsPairedControl = true; f.diagnostic = true
        precondition(apply(e).state == "conflict" && f.writes.isEmpty && f.diagnostic)
        f.diagnostic = false; f.failSave = true
        precondition(apply(e).state == "rejected" && f.writes.isEmpty)
        f.failSave = false; f.failTarget = 1
        let partial = apply(e)
        precondition(partial.state == "recovery" && partial.failedTargets == [3000, 3000] && partial.issue == .targetRejected)
        finishHandoff(e, f)
        precondition(e.status(user).state == "rejected" && e.status(user).verified == [0, 1])
        f.failTarget = nil; f.immediateMotion = false
        f.update(0, actual: 3000); f.update(1, actual: 0)
        let spin = apply(e), token = spin.lease!
        seconds(31, e, f, token)
        finishHandoff(e, f)
        let timeout = e.heartbeat(sender: user, lease: token)
        precondition(timeout.state == "rejected" && timeout.failedActual == [3000, 0] &&
                     timeout.issue == .rampTimeout && f.records.isEmpty && !f.diagnostic)
        let hot = apply(e)
        f.thermal = false; e.tick(); finishHandoff(e, f)
        precondition(e.heartbeat(sender: user, lease: hot.lease!).state == "rejected" && f.records.isEmpty)
        f.thermal = true
        _ = apply(e); f.time += 9; e.tick(); finishHandoff(e, f)
        precondition(f.records.isEmpty && !f.diagnostic)
        let sleep = apply(e)
        precondition(!e.prepareForSleep())
        finishHandoff(e, f)
        precondition(e.prepareForSleep() && !f.diagnostic)
        precondition(e.heartbeat(sender: user, lease: sleep.lease!).state == "expired")
        precondition(apply(e).state == "unavailable")
        e.didWake()
        _ = apply(e); e.disconnected(user); finishHandoff(e, f)
        precondition(f.records.isEmpty && !f.diagnostic)
        print("PASS foreign owners, unsupported/mixed profiles, failed writes, bounded spin-up, lease, sensor, sleep and disconnect")
    }

    @Test static func restart() throws {
        let f = Fake(), e = try f.engine()
        f.preflightManualSucceeds = true
        let token = apply(e).lease!
        handoff(e, f, token)
        for point in f.checkpoints where !point.records.isEmpty {
            let copy = Fake()
            copy.records = point.records; copy.fans = point.fans; copy.diagnostic = point.flag
            let recovered = try copy.engine(); recovered.tick(); finishHandoff(recovered, copy)
            precondition(copy.records.isEmpty && !copy.diagnostic && copy.fans.allSatisfy { $0.mode != 1 })
        }
        let new = apply(e)
        f.competitor = true
        let before = f.writes.count
        let shared = e.release(sender: user, lease: new.lease!)
        precondition(f.writes[before...] == ["auto0", "auto1", "flag:false"] && f.records.isEmpty)
        precondition(shared.systemControlConfirmed == false && e.status(user).state == "conflict")
        f.competitor = false
        let stuck = apply(e)
        f.failClear = true
        precondition(e.release(sender: user, lease: stuck.lease!).state == "recovery")
        precondition(f.diagnostic && !f.records.isEmpty)
        f.failClear = false; e.tick(); finishHandoff(e, f)
        precondition(!f.diagnostic && f.records.isEmpty)
        let outside = apply(e)
        f.update(1, target: 3300)
        let writes = f.writes.count
        precondition(e.release(sender: user, lease: outside.lease!).state == "recovery" && f.writes.count == writes)
        f.update(1, target: 3000); e.tick(); finishHandoff(e, f)
        precondition(f.records.isEmpty)
        let legacy = Fake()
        let old = Data(#"{"0":{"original":{"index":0,"mode":3,"target":0,"actual":0,"minimum":1000,"maximum":4000},"targets":[1400],"entering":true}}"#.utf8)
        legacy.records = try JSONDecoder().decode([Int: CoolingClaim].self, from: old)
        legacy.update(0, mode: 1, target: 1750)
        let engine = try legacy.engine(); engine.tick()
        precondition(!legacy.records.isEmpty && legacy.writes.isEmpty)
        legacy.update(0, mode: 3); engine.tick()
        precondition(legacy.records.isEmpty)
        print("PASS restart at every durable intent and hardware write, external override, failed rollback, old journal")
    }

    @Test static func asynchronousController() throws {
        let f = Fake(), e = try f.engine()
        f.enableDelay = 2; f.disableDelay = 2; f.modeDelay = 1; f.targetDelay = 1
        let result = apply(e), token = result.lease!
        precondition(!f.diagnostic && !f.records.isEmpty && result.state == "starting")
        seconds(1, e, f, token)
        precondition(!f.diagnostic && e.heartbeat(sender: user, lease: token).state == "starting")
        seconds(9, e, f, token)
        precondition(f.diagnostic && e.status(user).state == "confirmed")
        handoff(e, f, token)

        // Transport returned an error even though its ON reaches the controller
        // four ticks later. The first OFF (currently still reads zero) comes
        // before that stale ON. The journal must survive and clear it again.
        let f2 = Fake(), e2 = try f2.engine()
        f2.enableDelay = 4; f2.enableRejected = true; f2.disableDelay = 1
        let failure = apply(e2)
        precondition(failure.state == "recovery" && failure.issue == .globalModeDenied && !f2.records.isEmpty)
        e2.tick(); e2.tick(); e2.tick()
        precondition(!f2.records.isEmpty)
        for _ in 0..<3 { f2.time += 1; e2.tick() }
        precondition(!f2.records.isEmpty && !f2.diagnostic)
        // Restart during the vulnerable interval. The hardware command queue is
        // independent of this process and will still publish the earlier ON.
        let relaunched = try f2.engine()
        f2.time += 1; relaunched.tick()
        precondition(f2.diagnostic && !f2.records.isEmpty)
        finishHandoff(relaunched, f2)
        precondition(f2.writes.filter { $0 == "flag:false" }.count >= 2)

        let f3 = Fake(), e3 = try f3.engine()
        f3.enableDelay = 10
        let accepted = apply(e3)
        seconds(8, e3, f3, accepted.lease!)
        precondition(e3.status(user).state == "recovery" && e3.status(user).issue == .globalModeReadback)
        finishHandoff(e3, f3)
        precondition(e3.status(user).state == "rejected" && e3.status(user).systemControlConfirmed == true)
        print("PASS delayed ON/OFF, delayed mode and target, post-rejection ON after restart, slow readback timeout")
    }

    @Test static func hotSilicon() throws {
        let f = Fake(), e = try f.engine()
        f.update(0, actual: 2000); f.update(1, actual: 2000) // speed macOS runs before the takeover
        f.level = .hot
        let low = apply(e, 1500, 3000)
        precondition(low.issue == .thermalLimit && f.records.isEmpty && f.writes.isEmpty)
        let start = apply(e, 4000, 3000), token = start.lease!
        precondition(start.state == "starting")
        seconds(3, e, f, token)
        precondition(e.status(user).state == "confirmed" && f.fans.map(\.actual) == [4000, 3000])
        let lower = apply(e, 1500, 3000, token)
        precondition(lower.issue == .thermalLimit)
        finishHandoff(e, f)
        f.level = .critical
        precondition(apply(e, 3000, 3000).issue == .thermalLimit)
        let maxed = apply(e, 4000, 4000), maxToken = maxed.lease!
        precondition(maxed.state == "starting")
        seconds(3, e, f, maxToken)
        precondition(e.status(user).state == "confirmed")
        handoff(e, f, maxToken)
        f.level = .normal; f.thermal = false
        precondition(apply(e, 4000, 4000).issue == .invalidTemperature && f.records.isEmpty)
        print("PASS hot silicon allows only speeds at or above macOS, critical only maximum, missing sensors refuse")
    }

    @Test static func hotSiliconIgnoresReadingJitter() throws {
        // macOS holds a fan at its minimum and the tachometer reads a little above it at the takeover.
        let f = Fake(), e = try f.engine()
        f.update(0, actual: 2040); f.update(1, actual: 2040)
        f.level = .hot
        precondition(apply(e, 2000, 2000).state == "starting")
        let f2 = Fake(), e2 = try f2.engine()
        f2.update(0, actual: 2040); f2.update(1, actual: 2040)
        f2.level = .hot
        precondition(apply(e2, 1900, 2000).issue == .thermalLimit)
        print("PASS hot silicon accepts macOS's own speed despite a jittery reading, still refuses a slower one")
    }

    @Test static func lowPowerTurnsOnAndIsOwned() throws {
        let f = Fake(), e = try f.engine()
        let token = apply(e, lowPower: true).lease!
        #expect(f.lowPowerOn && f.lowPowerOwned)
        _ = apply(e, 3000, 3000, token) // an older app sends no wish: no change
        #expect(f.lowPowerOn && f.lowPowerOwned)
        handoff(e, f, token)
        #expect(!f.lowPowerOn && !f.lowPowerOwned)
    }

    @Test static func leaseExpiryRevertsOwnedLowPower() throws {
        let f = Fake(), e = try f.engine()
        _ = apply(e, lowPower: true)
        #expect(f.lowPowerOn)
        f.time += 9; e.tick()
        #expect(!f.lowPowerOn && !f.lowPowerOwned)
        finishHandoff(e, f)
    }

    @Test static func notOwnedIsNeverReverted() throws {
        let f = Fake(), e = try f.engine()
        f.lowPowerOn = true // the user's own
        let token = apply(e, lowPower: true).lease!
        #expect(f.lowPowerOn && !f.lowPowerOwned)
        _ = apply(e, 3000, 3000, token, lowPower: false)
        handoff(e, f, token)
        #expect(f.lowPowerOn && f.lowPowerSets.isEmpty)
    }

    /// Starts a session that turns Low Power Mode on, which the user then turns off by hand.
    fileprivate static func declined() throws -> (Fake, CoolingEngine, String) {
        let f = Fake(), e = try f.engine()
        let token = apply(e, lowPower: true).lease!
        f.lowPowerOn = false // the user turns it off by hand
        _ = apply(e, 3000, 3000, token, lowPower: true)
        #expect(!f.lowPowerOn && !f.lowPowerOwned && f.lowPowerDeclined)
        return (f, e, token)
    }

    @Test static func manualOffIsNotFought() throws {
        let (f, e, token) = try declined()
        _ = apply(e, 3000, 3000, token, lowPower: true)
        #expect(!f.lowPowerOn)
        handoff(e, f, token)
        #expect(!f.lowPowerOn && !f.lowPowerOwned)
    }

    /// The app sends a false wish for many reasons besides charging; only the adapter clears a decline.
    @Test static func declineSurvivesFalseWish() throws {
        let (f, e, token) = try declined()
        _ = apply(e, 3000, 3000, token, lowPower: false)
        _ = apply(e, 3000, 3000, token, lowPower: true)
        #expect(!f.lowPowerOn && f.lowPowerDeclined)
        handoff(e, f, token)
    }

    @Test static func declineSurvivesRestart() throws {
        let (f, e, token) = try declined()
        handoff(e, f, token)
        let relaunched = try f.engine()
        let next = apply(relaunched, lowPower: true).lease!
        #expect(!f.lowPowerOn && f.lowPowerDeclined)
        handoff(relaunched, f, next)
    }

    @Test static func declineClearsOnAdapter() throws {
        let (f, e, token) = try declined()
        handoff(e, f, token)
        f.onAdapter = true
        e.tick() // also with no session running
        #expect(!f.lowPowerDeclined)
        f.onAdapter = false
        let next = apply(e, lowPower: true).lease!
        #expect(f.lowPowerOn && f.lowPowerOwned)
        handoff(e, f, next)
        #expect(!f.lowPowerOn && !f.lowPowerOwned)
    }

    /// A failed pmset is not followed by a second one on the same request; the marker stays for the session end.
    @Test static func failedSwitchOnRevertsAtSessionEnd() throws {
        let f = Fake(), e = try f.engine()
        f.failLowPowerOn = true
        let token = apply(e, lowPower: true).lease!
        #expect(f.lowPowerSets == [true] && f.lowPowerOwned)
        handoff(e, f, token)
        #expect(f.lowPowerSets == [true, false] && !f.lowPowerOwned)
    }

    @Test static func startupCleansUpAfterCrash() throws {
        let f = Fake()
        f.lowPowerOn = true; f.lowPowerOwned = true
        _ = try f.engine()
        #expect(!f.lowPowerOn && !f.lowPowerOwned)
    }

    /// Fans go back to macOS first: a slow pmset must not delay the handback.
    @Test static func fansRestoreBeforeLowPowerRevert() throws {
        let f = Fake(), e = try f.engine()
        let token = apply(e, lowPower: true).lease!
        seconds(3, e, f, token)
        _ = e.release(sender: user, lease: token)
        let revert = try #require(f.writes.lastIndex(of: "lowPower:false"))
        #expect(f.writes[..<revert].contains("auto0") && f.writes[..<revert].contains("auto1"))
        finishHandoff(e, f)
    }

    /// Another fan app starts while both fans carry our targets: they go back to macOS with the flag we set, at once.
    /// What that app does afterwards, even at our own speeds, is not ours to undo.
    @Test(arguments: [true, false], [0.0, 1.5]) static func anotherFanAppStarts(tested: Bool, delay: Double) throws {
        let f = Fake()
        (f.supportsPairedControl, f.checked) = (tested, tested ? nil : f.mac)
        let e = try f.engine(), token = apply(e).lease!
        seconds(5, e, f, token)
        #expect(e.status(user).state == "confirmed")
        let before = f.writes.count
        (f.autoDelay, f.disableDelay, f.competitor) = (delay, delay, true)
        for _ in 0..<5 where !f.records.isEmpty { f.time += 1; e.tick() }
        #expect(f.writes[before...] == ["auto0", "auto1", "flag:false"])
        #expect(f.records.isEmpty && !f.diagnostic && f.fans.allSatisfy { $0.mode == 0 })
        #expect(e.heartbeat(sender: user, lease: token).issue == .changedOwnership)
        #expect(e.status(user).systemControlConfirmed == false && apply(e).issue == .changedOwnership)

        f.diagnostic = true
        for i in 0...1 { f.update(i, mode: 1, target: 3000) }
        for _ in 0..<20 { f.time += 1; e.tick() }
        #expect(f.writes.count == before + 3 && f.diagnostic && f.fans.allSatisfy { $0.mode == 1 })
    }

    /// The early end of the handoff leaves none of our commands behind, whenever the other app starts and however late
    /// the controller carries them out.
    @Test static func nothingOfOursLandsAfterTheHandoff() throws {
        for mode in [0.0, 1, 2, 4] {
            // At 4 s a repeated command resets the target 7 s into the session, which ends it for another reason.
            for start in 0...(mode == 4 ? 5 : 12) { for enable in [0.0, 2, 4] { for off in [0.0, 1.5, 2] {
                let f = Fake()
                (f.modeDelay, f.enableDelay, f.disableDelay, f.autoDelay) = (mode, enable, off, off)
                let e = try f.engine(), token = apply(e).lease!
                seconds(start, e, f, token)
                f.competitor = true
                for _ in 0..<40 { f.time += 1; e.tick() }
                let clean = try f.snapshot()
                #expect(f.records.isEmpty && !clean.diagnostic && clean.fans.allSatisfy { $0.mode != 1 },
                        "start \(start), mode \(mode), enable \(enable), off \(off)")
            } } }
        }
    }

    /// The flag is shared: clearing it would take the other app's fan away, and a fan in automatic mode under a set flag is
    /// not known to follow the heat. So nothing is written until that app quits.
    @Test static func anotherFanAppTookOneOfTwo() throws {
        let f = Fake(), e = try f.engine(), token = apply(e).lease!
        seconds(5, e, f, token)
        let before = f.writes.count
        f.competitor = true
        f.update(1, target: 1234)
        for _ in 0..<20 { f.time += 1; e.tick() }
        #expect(f.writes.count == before && f.diagnostic && f.fans.map(\.target) == [3000, 1234])
        #expect(e.status(user).state == "recovery")
        f.competitor = false
        f.update(1, mode: 0)
        finishHandoff(e, f)
    }

    /// The other app starts while our first commands are still on their way: they are undone when they land.
    /// Then the fans are that app's, however often it takes them.
    @Test static func anotherFanAppStartsDuringTheSpinUp() throws {
        let slow = Fake(), first = try slow.engine()
        slow.enableDelay = 4
        _ = apply(first)
        slow.competitor = true
        slow.time += 1; first.tick()
        #expect(!slow.records.isEmpty) // the flag reads zero, but our command to set it has not landed
        finishHandoff(first, slow)
        #expect(slow.writes.filter { $0 == "flag:false" }.count == 2)

        let f = Fake(), e = try f.engine()
        f.modeDelay = 2
        _ = apply(e)
        f.competitor = true
        for second in 1...30 {
            f.time += 1
            if second >= 4 { f.diagnostic = true; for i in 0...1 { f.update(i, mode: 1, target: 1234) } }
            if second == 9 { f.writes = [] }
            e.tick()
        }
        #expect(f.writes.isEmpty && f.diagnostic && f.fans.allSatisfy { $0.mode == 1 && $0.target == 1234 })
    }

    /// After a crash mid-session no pmset runs at launch; the first handback attempt comes before the revert.
    @Test static func restartRevertsAfterFanHandback() throws {
        let f = Fake(), e = try f.engine()
        let token = apply(e, lowPower: true).lease!
        seconds(3, e, f, token)
        let relaunched = try f.engine()
        #expect(f.lowPowerOn && f.lowPowerOwned)
        let before = f.writes.count
        relaunched.tick()
        let after = Array(f.writes[before...])
        let revert = try #require(after.firstIndex(of: "lowPower:false"))
        #expect(after[..<revert].contains("auto0") && !f.lowPowerOn && !f.lowPowerOwned)
        finishHandoff(relaunched, f)
    }
}

/// Macs outside the tested list: one fan, a controller without the shared flag, and the fan check they have to pass.
@Suite struct OtherMacChecks {
    private static let user = CoolingEngineChecks.user

    /// A Mac mini: one fan, no flag, and mode commands that land after the call.
    private static func mini(checked: Bool = false) -> Fake {
        let f = Fake()
        (f.supportsPairedControl, f.hasFlag, f.modeDelay) = (false, false, 0.7)
        f.fans = [CoolingFan(index: 0, mode: 0, target: 1000, actual: 1000, minimum: 1000, maximum: 4000)]
        if checked { f.checked = f.mac }
        return f
    }

    private static func apply(_ e: CoolingEngine, _ rpm: Int, _ token: String? = nil) -> CoolingReply {
        e.apply(.init(version: 1, targets: [rpm], lease: token), sender: user)
    }

    /// Runs the check with a heartbeat a second, as the app does, until it is over.
    @discardableResult
    private static func run(_ e: CoolingEngine, _ f: Fake, limit: Int = 120, each: (Int) -> Void = { _ in }) -> CoolingReply {
        let start = e.qualify(0, sender: user)
        guard let token = start.lease else { return start }
        var last = start
        for second in 0..<limit where last.fanCheck == .running || last.state == "recovery" {
            f.time += 1
            each(second)
            e.tick()
            last = last.lease == nil ? e.status(user) : e.heartbeat(sender: user, lease: token)
        }
        return last
    }

    @Test func oneFanWithoutFlag() throws {
        let f = Self.mini(checked: true), e = try f.engine()
        #expect(e.status(Self.user).pairedControl == true && e.status(Self.user).fanCheck == nil)
        #expect(e.apply(.init(version: 1, targets: [3000, 3000], lease: nil), sender: Self.user).state == "invalid")
        #expect(Self.apply(e, 4001).state == "invalid" && f.writes.isEmpty)
        let token = try #require(Self.apply(e, 3000).lease)
        CoolingEngineChecks.seconds(5, e, f, token)
        let live = e.status(Self.user)
        #expect(live.state == "confirmed" && live.verified == [0] && f.fans[0].target == 3000)
        #expect(f.writes == ["manual0:false", "target0"])
        CoolingEngineChecks.handoff(e, f, token)
        #expect(f.writes == ["manual0:false", "target0", "auto0"])
    }

    @Test func manualModeLandingAfterTheReleaseIsUndone() throws {
        let f = Self.mini(checked: true), e = try f.engine()
        f.modeDelay = 1
        let token = try #require(Self.apply(e, 3000).lease)
        #expect(e.release(sender: Self.user, lease: token).state == "recovery" && f.writes == ["manual0:false"])
        #expect(e.mayTurnManualLate) // a helper told to quit now waits and looks once more
        f.time += 3.1
        e.abandon()
        #expect(f.writes == ["manual0:false", "auto0"] && !e.mayTurnManualLate)
        CoolingEngineChecks.finishHandoff(e, f)
        #expect(f.writes == ["manual0:false", "auto0"])
    }

    /// Another fan app starts during a session. Our fan goes back to macOS; one that the other app took is left alone.
    @Test func startingAnotherFanAppDoesNotStrandTheFan() throws {
        for taken in [false, true] {
            let f = Self.mini(checked: true), e = try f.engine()
            let token = try #require(Self.apply(e, 3000).lease)
            CoolingEngineChecks.seconds(5, e, f, token)
            f.competitor = true
            if taken { f.update(0, target: 1234) }
            for _ in 0..<15 { f.time += 1; e.tick() }
            #expect(f.writes.contains("auto0") != taken)
            #expect(f.records.isEmpty != taken && (f.fans[0].mode == 1) == taken)
            guard taken else { continue }
            f.competitor = false
            CoolingEngineChecks.finishHandoff(e, f)
        }
    }

    /// Without the shared flag the fans are independent: ours goes back while the other app keeps the one it took.
    @Test func anotherFanAppTakesOneOfTwoWithoutTheFlag() throws {
        let f = Self.mini(checked: true)
        f.fans.append(CoolingFan(index: 1, mode: 0, target: 1000, actual: 1000, minimum: 1000, maximum: 4000))
        let e = try f.engine(), token = try #require(CoolingEngineChecks.apply(e).lease)
        CoolingEngineChecks.seconds(5, e, f, token)
        f.competitor = true
        f.update(1, target: 1234)
        for _ in 0..<15 { f.time += 1; e.tick() }
        #expect(f.fans.map(\.mode) == [0, 1] && f.writes.last == "auto0" && !f.records.isEmpty)
        f.competitor = false
        CoolingEngineChecks.finishHandoff(e, f)
    }

    /// Also from every write on: the journal of a one-fan session brings the fan back after a crash.
    @Test func restartReturnsTheOnlyFan() throws {
        let f = Self.mini(checked: true), e = try f.engine()
        let token = try #require(Self.apply(e, 3000).lease)
        CoolingEngineChecks.seconds(5, e, f, token)
        CoolingEngineChecks.handoff(e, f, token)
        for point in f.checkpoints where !point.records.isEmpty {
            let copy = Self.mini(checked: true)
            (copy.records, copy.fans) = (point.records, point.fans)
            CoolingEngineChecks.finishHandoff(try copy.engine(), copy)
        }
    }

    @Test func nothingIsWrittenBeforeTheCheck() throws {
        let f = Self.mini(), e = try f.engine()
        let status = e.status(Self.user)
        #expect(status.state == "automatic" && status.pairedControl == false && status.fanCheck == .needed)
        #expect(Self.apply(e, 3000).state == "unavailable" && f.writes.isEmpty && f.records.isEmpty)
    }

    @Test func passedCheckTurnsControlOn() throws {
        let f = Self.mini(), e = try f.engine()
        var speeds = [Int]()
        let result = Self.run(e, f) { _ in
            if f.fans[0].mode == 1, speeds.last != f.fans[0].target { speeds.append(f.fans[0].target) }
            #expect(Self.apply(e, 3000).state == "conflict")
        }
        #expect(speeds == [2200, 3100]) // 40 % and 70 % of the range
        #expect(result.state == "automatic" && result.pairedControl == true && result.fanCheck == nil)
        #expect(result.systemControlConfirmed == true && f.checked == f.mac && f.records.isEmpty)
        #expect(!f.writes.contains { $0.hasPrefix("flag") })
        #expect(Self.apply(e, 3000).state == "starting")
        #expect(e.qualify(0, sender: Self.user).state == "unavailable")
    }

    @Test func releaseDuringTheReturnKeepsThePass() throws {
        let f = Self.mini(), e = try f.engine()
        let token = try #require(e.qualify(0, sender: Self.user).lease)
        for _ in 0..<60 where e.heartbeat(sender: Self.user, lease: token).state != "recovery" { f.time += 1; e.tick() }
        #expect(e.release(sender: Self.user, lease: token).state == "recovery")
        for _ in 0..<15 { f.time += 1; e.tick() }
        #expect(e.status(Self.user).pairedControl == true && f.checked == f.mac && f.fans[0].mode == 0)
    }

    @Test func anotherFanAppDuringTheReturnFailsTheCheck() throws {
        let f = Self.mini(), e = try f.engine()
        let result = Self.run(e, f) { _ in if f.writes.contains("auto0") { f.competitor = true } }
        #expect(result.issue == .changedOwnership && f.checked == nil && f.records.isEmpty && f.fans[0].mode == 0)
    }

    @Test func checkCoversBothFansAndTheFlag() throws {
        let f = Fake(), e = try f.engine()
        f.supportsPairedControl = false
        #expect(Self.run(e, f).pairedControl == true && f.checked == f.mac)
        #expect(f.writes.contains("flag:true") && f.writes.contains("flag:false"))
        #expect(f.writes.filter { $0 == "target0" }.count == 2 && f.writes.filter { $0 == "target1" }.count == 2)
    }

    @Test func newMajorMacOSNeedsANewCheck() throws {
        let f = Self.mini(checked: true)
        f.mac = CheckedMac(model: "Mac16,10", macOS: 28)
        #expect(try f.engine().status(Self.user).fanCheck == .needed)
        f.mac = nil
        f.checked = nil
        #expect(try f.engine().status(Self.user).pairedControl == false)
    }

    @Test func checkRefusesWithoutWriting() throws {
        func refusal(_ change: (Fake) -> Void) throws -> CoolingReply {
            let f = Self.mini(), e = try f.engine()
            change(f)
            let result = e.qualify(0, sender: Self.user)
            #expect(f.writes.isEmpty && f.records.isEmpty && result.lease == nil && result.fanCheck != .running)
            return result
        }
        #expect(try refusal { $0.level = .hot }.issue == .checkTooHot)
        #expect(try refusal { $0.thermal = false }.issue == .invalidTemperature)
        #expect(try refusal { $0.update(0, actual: 2300) }.issue == .checkFansBusy)
        #expect(try refusal { $0.competitor = true }.state == "conflict")
        #expect(try refusal { $0.update(0, mode: 1) }.state == "conflict")
        #expect(try refusal { $0.update(0, mode: 2) }.state == "rejected")
        #expect(try refusal { $0.failSave = true }.state == "rejected")
        #expect(try refusal { $0.fans = [] }.state == "rejected")
    }

    @Test func fanThatIgnoresItsTargetFailsTheCheck() throws {
        let f = Self.mini(), e = try f.engine()
        f.immediateMotion = false
        let result = Self.run(e, f)
        #expect(result.state == "rejected" && result.issue == .rampTimeout && result.fanCheck == .needed)
        #expect(result.failedTargets == [2200] && result.failedActual == [1000])
        #expect(result.systemControlConfirmed == true && f.checked == nil && f.fans[0].mode == 0)
        f.immediateMotion = true // a second try is allowed and can pass
        #expect(Self.run(e, f).pairedControl == true && f.checked == f.mac)
    }

    @Test func fanThatStopsFollowingAtTheSecondSpeedFailsTheCheck() throws {
        let f = Self.mini(), e = try f.engine()
        let result = Self.run(e, f) { _ in if f.fans[0].target == 2200 { f.immediateMotion = false } }
        #expect(result.issue == .rampTimeout && result.failedTargets == [3100] && f.checked == nil)
    }

    @Test func firmwareThatReplacesTheTargetFailsTheCheckAndGetsItsFanBack() throws {
        let f = Self.mini(), e = try f.engine()
        let result = Self.run(e, f) { second in if second == 3 { f.update(0, target: 1234) } }
        #expect(result.state == "rejected" && result.issue == .changedOwnership && f.checked == nil && f.fans[0].mode == 0)
    }

    @Test func heatEndsTheCheck() throws {
        let f = Self.mini(), e = try f.engine()
        let result = Self.run(e, f) { second in if second == 3 { f.level = .hot } }
        #expect(result.issue == .checkTooHot && f.checked == nil && f.fans[0].mode == 0)
    }

    @Test func slowReturnFailsTheCheck() throws {
        let f = Self.mini(), e = try f.engine()
        f.autoDelay = 32
        let result = Self.run(e, f, limit: 200)
        #expect(result.state == "rejected" && result.issue == .returnTimeout && f.checked == nil && f.fans[0].mode == 0)
    }

    @Test func unsavedResultIsNotAPass() throws {
        let f = Self.mini(), e = try f.engine()
        f.failCheckSave = true
        let result = Self.run(e, f)
        #expect(result.state == "rejected" && result.pairedControl == false && result.fanCheck == .needed)
    }

    /// Nothing but a finished check counts, however it is cut short; the fan always returns.
    @Test func interruptedCheckRecordsNothing() throws {
        let cuts: [(CoolingEngine, Fake, String) -> Void] = [
            { e, _, _ in e.disconnected(Self.user) },
            { e, _, token in _ = e.release(sender: Self.user, lease: token) },
            { e, _, _ in _ = e.prepareForSleep(); e.didWake() },
            { e, f, _ in f.time += 9; e.tick() }
        ]
        for cut in cuts {
            for seconds in [0, 2, 5] {
                let f = Self.mini(), e = try f.engine()
                let token = try #require(e.qualify(0, sender: Self.user).lease)
                CoolingEngineChecks.seconds(seconds, e, f, token)
                #expect(e.status(Self.user).fanCheck == .running)
                cut(e, f, token)
                CoolingEngineChecks.finishHandoff(e, f)
                for _ in 0..<5 { f.time += 1; e.tick() }
                #expect(f.checked == nil && e.status(Self.user).fanCheck == .needed)
            }
        }
        let f = Self.mini(), e = try f.engine()
        let token = try #require(e.qualify(0, sender: Self.user).lease)
        CoolingEngineChecks.seconds(3, e, f, token)
        let relaunched = try f.engine()
        CoolingEngineChecks.finishHandoff(relaunched, f)
        #expect(f.checked == nil && relaunched.status(Self.user).fanCheck == .needed)
    }
}

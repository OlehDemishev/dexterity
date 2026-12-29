import XCTest
@testable import DexterityCore

/// A model test of the protection from ⌘Q and ⌘W (ADR-0060), as `KeyModelTests` is for the key engine: random downs, ups,
/// repeats, ⌘ changes, app changes, ends and timer ticks over every setting of both kinds. The seed is logged and can be set
/// with `MODEL_SEED`. Always true:
/// - a press that went on has its up go on; after an end every up goes on;
/// - at most one shortcut is sent for one press, only for a press held long enough in "hold", and none after an end, an app
///   change, ⌘ let go, another key or the key's release;
/// - the shortcut reaches a protected app only as that one sending or as a second press within its time, never as a repeat;
/// - with both kinds off nothing is ever kept back.
final class QuitProtectionModelTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
        mutating func chance(_ percent: Int) -> Bool { int(100) < percent }
    }

    private struct Press {
        var wentOn: Bool
        var ended = false
        var sent = false
    }

    func testRandomStreams() {
        let seed = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap { UInt64($0) } ?? UInt64.random(in: 1...UInt64.max)
        print("QuitProtectionModelTests MODEL_SEED=\(seed)")
        var random = Generator(state: seed)
        var total = (kept: 0, sent: 0, pairs: 0)
        for round in 0..<10000 {
            var failed: String?
            run(&random, total: &total) { failed = failed ?? $0 }
            if let failed { return XCTFail("MODEL_SEED=\(seed) round \(round): \(failed)") }
        }
        XCTAssertGreaterThan(total.kept, 1000)
        XCTAssertGreaterThan(total.sent, 100)
        XCTAssertGreaterThan(total.pairs, 100)
    }

    private func run(_ random: inout Generator, total: inout (kept: Int, sent: Int, pairs: Int), fail: (String) -> Void) {
        let modes = QuitProtectionMode.allCases
        let rule: QuitProtectionApps = random.chance(70) ? .allExceptListed : .onlyListed
        let settings = QuitProtectionSettings(quit: modes[random.int(3)], close: modes[random.int(3)], holdTime: 0.6,
                                              secondPressTime: 1, appsRule: rule, apps: ["B"])
        var machine = QuitProtection(settings: settings)
        let keys: [UInt16] = [12, 13, 48]
        var down: [UInt16: Press] = [:]
        var flags: KeyFlags = []
        var app: String? = "a"
        var time: TimeInterval = 0
        /// What a hold may still send, and what a second press may still complete.
        var hold: (code: UInt16, at: TimeInterval, app: String)?
        var first: (code: UInt16, at: TimeInterval, app: String)?

        func applies(_ code: UInt16, _ app: String?) -> Bool {
            guard let app, let shortcut = ProtectedKeys.ansi.shortcut(of: code) else { return false }
            return settings.mode(of: shortcut) != .off && settings.applies(to: app)
        }
        func tick() {
            let sent = machine.timeUp(now: time, app: app, flags: random.chance(50) ? nil : flags)
            guard !sent.isEmpty else { return }
            total.sent += 1
            guard let due = hold, sent.map(\.code) == [due.code, due.code], sent.map(\.isDown) == [true, false] else {
                return fail("a shortcut nobody holds was sent")
            }
            if due.app != app || time - due.at < 0.6 - 1e-9 || !QuitProtection.isExactlyCommand(flags) { fail("sent although it may not") }
            if down[due.code]?.sent != false { fail("sent twice for one press, or after the key came up") }
            down[due.code]?.sent = true
            hold = nil
        }

        for _ in 0..<60 {
            time += Double(random.int(40)) / 100
            if let deadline = machine.deadline, time >= deadline, random.chance(80) { tick() }
            switch random.int(12) {
            case 0, 1, 2:
                let code = keys[random.int(keys.count)]
                if down[code] != nil { continue }
                if hold?.code != code { hold = nil }
                if first?.code != code { first = nil }
                machine.sawPress(code)
                let kept = machine.keepsBack(.down(code, at: time, flags: flags), app: app)
                let shortcut = QuitProtection.isExactlyCommand(flags) && applies(code, app)
                if kept, !shortcut { fail("an ordinary press was kept back") }
                if !kept, shortcut {
                    guard let pair = first, pair.code == code, pair.app == app, time - pair.at < 1,
                          settings.mode(of: ProtectedKeys.ansi.shortcut(of: code)!) == .pressTwice else {
                        return fail("the shortcut went to a protected app on one press")
                    }
                    total.pairs += 1
                }
                down[code] = Press(wentOn: !kept)
                hold = nil
                first = nil
                if kept {
                    total.kept += 1
                    let mode = settings.mode(of: ProtectedKeys.ansi.shortcut(of: code)!)
                    if mode == .hold { hold = (code, time, app!) } else { first = (code, time, app!) }
                }
            case 3, 4:
                guard let code = keys.filter({ down[$0] != nil }).randomElement(using: &random), let press = down[code] else { continue }
                machine.sawRelease(code)
                let kept = machine.keepsBack(.up(code, at: time), app: app)
                if press.wentOn, kept { fail("the up of a press that went on was kept back") }
                if press.ended, kept { fail("an up was kept back after an end") }
                if !press.wentOn, !press.ended, !kept { fail("the up of a kept press went on") }
                down[code] = nil
                if hold?.code == code { hold = nil }
            case 5:
                guard let code = keys.filter({ down[$0] != nil }).randomElement(using: &random) else { continue }
                let kept = machine.keepsBack(.down(code, at: time, flags: flags, isRepeat: true), app: app)
                if !kept, QuitProtection.isExactlyCommand(flags), applies(code, app) { fail("the shortcut repeated into a protected app") }
                if !kept, down[code]?.wentOn == false { fail("a repeat of a kept press went on") }
            case 6, 7:
                flags = [[], .command, .command, [.command, .shift], [.command, .capsLock]][random.int(5)]
                machine.sawModifiers(flags)
                if !QuitProtection.isExactlyCommand(flags) { hold = nil }
            case 8:
                app = ["a", "a", "B", "c", nil][random.int(5)]
                machine.appChanged(to: app)
                if hold?.app != app { hold = nil }
                if first?.app != app { first = nil }
            case 9:
                if random.chance(40) {
                    machine.end()
                    hold = nil
                    first = nil
                    for code in down.keys { down[code]?.ended = true }
                }
            default:
                tick()
            }
            if !settings.isOn, machine.deadline != nil { fail("waits although both are off") }
        }
    }
}

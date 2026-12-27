import XCTest
@testable import DexterityCore

/// Mac load (#172): the differences between readings, the notifications, the rhythm, `ps` and the settings. No clock, no Mac.
final class MacLoadTests: XCTestCase {
    private func ticks(_ busy: UInt32, _ idle: UInt32) -> ProcessorTicks {
        ProcessorTicks(user: busy, system: 0, idle: idle, nice: 0)
    }

    private func reading(_ processors: [ProcessorTicks]? = nil, _ interfaces: [String: InterfaceBytes]? = nil) -> MacRawReading {
        MacRawReading(processors: processors, interfaces: interfaces)
    }

    // MARK: - Differences

    func testTheFirstReadingHasNoDifferenceAndTheSecondHas() {
        var sampler = MacSampler()
        let first = sampler.take(reading([ticks(100, 100)], ["en0": .init(received: 10, sent: 10)]), at: 100)
        XCTAssertNil(first.processor)
        XCTAssertNil(first.received)
        XCTAssertNil(first.sent)
        let second = sampler.take(reading([ticks(175, 125)], ["en0": .init(received: 2010, sent: 410)]), at: 102)
        XCTAssertEqual(second.processor, 75)
        XCTAssertEqual(second.received, 1000)
        XCTAssertEqual(second.sent, 200)
    }

    func testProcessorCountersWrapPastBothLimitsProcessorByProcessor() {
        var sampler = MacSampler()
        _ = sampler.take(reading([ticks(.max - 9, 100), ticks((1 << 31) - 5, (1 << 31) - 5)]), at: 0)
        let next = sampler.take(reading([ticks(20, 170), ticks((1 << 31) + 5, (1 << 31) + 75)]), at: 2)
        // 30 busy + 70 idle, and 10 busy + 80 idle.
        XCTAssertEqual(next.processor!, 40.0 / 190.0 * 100, accuracy: 0.001)
    }

    func testACounterThatWentBackAndAChangedNumberOfProcessorsSayNothing() {
        var sampler = MacSampler()
        _ = sampler.take(reading([ticks(1000, 1000), ticks(100, 100)]), at: 0)
        // The first went back; the second counts alone.
        XCTAssertEqual(sampler.take(reading([ticks(500, 1100), ticks(150, 150)]), at: 2).processor, 50)
        XCTAssertNil(sampler.take(reading([ticks(600, 1200)]), at: 4).processor)
        XCTAssertNil(sampler.take(reading(nil), at: 6).processor, "not read")
    }

    func testReadingsTooCloseKeepTheNumbersAndTheirStart() {
        var sampler = MacSampler()
        _ = sampler.take(reading([ticks(0, 0)]), at: 0)
        XCTAssertEqual(sampler.take(reading([ticks(50, 50)]), at: 2).processor, 50)
        XCTAssertEqual(sampler.take(reading([ticks(51, 50)]), at: 2.1).processor, 50, "not the share of one tick")
        XCTAssertEqual(sampler.take(reading([ticks(150, 50)]), at: 4).processor, 100, "compared with the reading at 2")
    }

    func testAfterALongGapOrAResetThereIsNoDifference() {
        var sampler = MacSampler()
        _ = sampler.take(reading([ticks(0, 0)], ["en0": .init(received: 0, sent: 0)]), at: 0)
        let late = sampler.take(reading([ticks(50, 50)], ["en0": .init(received: 1000, sent: 1000)]), at: 30)
        XCTAssertEqual(late.processor, 50, "the slow rhythm still measures the processor")
        XCTAssertNil(late.received, "over 30 s a 32-bit counter can wrap twice")
        XCTAssertNil(sampler.take(reading([ticks(60, 60)]), at: 1000).processor)
        sampler.reset()
        XCTAssertFalse(sampler.hasBaseline)
        XCTAssertNil(sampler.take(reading([ticks(70, 70)]), at: 1002).processor)
    }

    func testInterfacesThatComeAndGoAndByteCountersThatWrapOrAreReset() {
        var sampler = MacSampler()
        _ = sampler.take(reading(nil, ["en0": .init(received: UInt32.max - 99, sent: 500), "en5": .init(received: 7000, sent: 7000)]), at: 0)
        // en5 went, en7 came with a large count: neither counts. en0 wrapped.
        let next = sampler.take(reading(nil, ["en0": .init(received: 100, sent: 700), "en7": .init(received: 900_000, sent: 900_000)]), at: 2)
        XCTAssertEqual(next.received, 100)
        XCTAssertEqual(next.sent, 100)
        // en0 was reset: the old count is not traffic.
        XCTAssertEqual(sampler.take(reading(nil, ["en0": .init(received: 5, sent: 900)]), at: 4).received, 0)
        XCTAssertNil(sampler.take(reading(nil, nil), at: 6).received)
    }

    func testOnlyRealInterfacesCount() {
        for name in ["en0", "en12"] { XCTAssertTrue(MacNetwork.counts(name: name, type: MacNetwork.ethernetType), name) }
        for name in ["utun4", "bridge0", "bridge100", "lo0", "awdl0", "llw0", "ap1", "anpi0", "ipsec0", "ppp0", "vmenet0", "en", "enx0"] {
            XCTAssertFalse(MacNetwork.counts(name: name, type: MacNetwork.ethernetType), name)
        }
        XCTAssertFalse(MacNetwork.counts(name: "en0", type: 1))
    }

    func testAValueThatIsNotReadIsAbsentNeverZero() {
        var sampler = MacSampler()
        let snapshot = sampler.take(MacRawReading(), at: 0)
        XCTAssertEqual(snapshot, MacSnapshot())
        XCTAssertNil(snapshot.memoryShare)
        XCTAssertNil(snapshot.diskUsedShare)
        XCTAssertEqual(MacSnapshot(memoryUsed: 8, memoryTotal: 16).memoryShare, 50)
        XCTAssertEqual(MacSnapshot(diskFree: 25, diskTotal: 100).diskUsedShare, 75)
    }

    // MARK: - Notifications

    private let gb: UInt64 = 1 << 30
    private let all = MacLoadSettings(notifications: true)

    private func snapshot(processor: Double? = 10, pressure: MemoryPressure? = .normal, swap: UInt64? = 0, free: Int64? = 100_000_000_000,
                          battery: MacBattery? = nil) -> MacSnapshot {
        MacSnapshot(processor: processor, memoryTotal: 16 << 30, pressure: pressure, swapUsed: swap, diskFree: free,
                    battery: battery)
    }

    /// Readings every 30 s from `from`, `count` of them.
    private func run(_ alerts: inout MacAlerts, _ value: MacSnapshot, from: TimeInterval, count: Int,
                     settings: MacLoadSettings? = nil) -> [MacAlert] {
        (0..<count).flatMap { alerts.take(value, at: from + Double($0) * 30, interval: 30, settings: settings ?? all) }
    }

    func testTheProcessorIsToldAfterFiveMinutesOnceAndAgainOnlyAfterItCleared() {
        var alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 0, count: 10), [], "4.5 minutes")
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 300, count: 10), [.processor])
        // Down to 75 does not clear what was told; under 70 does.
        XCTAssertEqual(run(&alerts, snapshot(processor: 75), from: 600, count: 5), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 750, count: 20), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 20), from: 1350, count: 1), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 90), from: 1380, count: 11), [.processor])
    }

    func testAMomentOverTheLimitIsNotFiveMinutesOverIt() {
        var alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 0, count: 1), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 75), from: 30, count: 30), [], "95 % once, then 75 %")
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 930, count: 9), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 89), from: 1200, count: 1), [], "under the limit just before the end")
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 1230, count: 10), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 95), from: 1530, count: 1), [.processor])
    }

    func testAGapAWakeOrAMissingValueStartsTheFiveMinutesOver() {
        var alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 0, count: 8), [])
        // The Mac slept for an hour.
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 3600, count: 10), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 3900, count: 1), [.processor])

        alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 0, count: 10), [])
        alerts.interrupted()
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 300, count: 10), [])

        alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 0, count: 10), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: nil), from: 300, count: 1), [])
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 330, count: 10), [])
        // What was told stays told across a gap.
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 630, count: 1), [.processor])
        XCTAssertEqual(run(&alerts, snapshot(processor: 99), from: 5000, count: 20), [])
    }

    func testEveryOtherKindIsToldOnceAndAgainAfterItCleared() {
        var alerts = MacAlerts()
        var time = 0.0
        func take(_ value: MacSnapshot) -> [MacAlert] {
            time += 30
            return alerts.take(value, at: time, interval: 30, settings: all)
        }
        XCTAssertEqual(take(snapshot(pressure: .warning)), [])
        XCTAssertEqual(take(snapshot(pressure: .critical)), [.memory])
        XCTAssertEqual(take(snapshot(pressure: .warning)), [])
        XCTAssertEqual(take(snapshot(pressure: .critical)), [], "not yet normal again")
        XCTAssertEqual(take(snapshot(pressure: .normal)), [])
        XCTAssertEqual(take(snapshot(pressure: .critical)), [.memory])

        // Half of 16 GB.
        XCTAssertEqual(take(snapshot(swap: 8 * gb - 1)), [])
        XCTAssertEqual(take(snapshot(swap: 9 * gb)), [.swap(used: 9 * gb)])
        XCTAssertEqual(take(snapshot(swap: 7 * gb + 1)), [])
        XCTAssertEqual(take(snapshot(swap: 9 * gb)), [])
        XCTAssertEqual(take(snapshot(swap: 6 * gb)), [])
        XCTAssertEqual(take(snapshot(swap: 8 * gb)), [.swap(used: 8 * gb)])
        XCTAssertEqual(MacAlerts.swapLimit(memoryTotal: 4 * gb), 4 * gb)

        XCTAssertEqual(take(snapshot(free: 10_000_000_000)), [])
        XCTAssertEqual(take(snapshot(free: 9_000_000_000)), [.disk(free: 9_000_000_000)])
        XCTAssertEqual(take(snapshot(free: 11_000_000_000)), [])
        XCTAssertEqual(take(snapshot(free: 9_000_000_000)), [], "not 2 GB over the limit yet")
        XCTAssertEqual(take(snapshot(free: 12_000_000_000)), [])
        XCTAssertEqual(take(snapshot(free: 0)), [.disk(free: 0)], "a full disk is full")

        func battery(_ percent: Int, onAC: Bool = false) -> MacSnapshot {
            snapshot(battery: MacBattery(percent: percent, charging: false, onAC: onAC))
        }
        XCTAssertEqual(take(battery(15)), [])
        XCTAssertEqual(take(battery(14)), [.battery(percent: 14)])
        XCTAssertEqual(take(battery(17)), [])
        XCTAssertEqual(take(battery(12)), [])
        XCTAssertEqual(take(battery(12, onAC: true)), [])
        XCTAssertEqual(take(battery(12)), [.battery(percent: 12)])
        XCTAssertEqual(take(battery(20)), [])
        XCTAssertEqual(take(battery(5)), [.battery(percent: 5)])
    }

    func testMissingValuesTellNothingAndMutedKindsAreNotTold() {
        var alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, MacSnapshot(), from: 0, count: 30), [])
        let bad = snapshot(pressure: .critical, free: 1)
        XCTAssertEqual(run(&alerts, bad, from: 900, count: 2, settings: MacLoadSettings()), [], "notifications are off")
        let diskOnly = MacLoadSettings(notifications: true, mutedKinds: [.memory])
        XCTAssertEqual(run(&alerts, bad, from: 960, count: 2, settings: diskOnly), [.disk(free: 1)])
        // Switched on again while it is still so: told.
        XCTAssertEqual(run(&alerts, bad, from: 1020, count: 1), [.memory])
        let limit = MacLoadSettings(notifications: true, diskLimitGB: 200)
        alerts = MacAlerts()
        XCTAssertEqual(run(&alerts, snapshot(), from: 0, count: 1, settings: limit), [.disk(free: 100_000_000_000)])
    }

    // MARK: - Rhythm

    func testTheRhythmInEveryCombination() {
        let settings: [(MacLoadSettings, asks: Bool)] = [
            (MacLoadSettings(), false),
            (MacLoadSettings(menuBarProcessor: true), true),
            (MacLoadSettings(menuBarMemory: true), true),
            (MacLoadSettings(notifications: true), true),
            (MacLoadSettings(notifications: true, mutedKinds: Set(MacAlertKind.allCases)), false),
            (MacLoadSettings(mutedKinds: [.disk], diskLimitGB: 50), false)
        ]
        for running in [false, true] {
            for onScreen in [false, true] {
                for asleep in [false, true] {
                    for (value, asks) in settings {
                        let expected: TimeInterval? = !running || asleep ? nil : onScreen ? 2 : asks ? 30 : nil
                        XCTAssertEqual(MacLoadRhythm.interval(running: running, onScreen: onScreen, settings: value, asleep: asleep),
                                       expected, "\(running) \(onScreen) \(asleep) \(value)")
                    }
                }
            }
        }
    }

    // MARK: - ps

    func testTheBusiestProcessesFromPs() {
        let output = """
          501  45,3 /Applications/Xcode.app/Contents/MacOS/Xcode
          502  12.0 /Applications/Safari.app/Contents/MacOS/Safari
           77   9.0 /bin/ps
        bad line
          503   x   /usr/bin/y
          504 130.5 /Library/Google Chrome Helper (Renderer)
          505   1.0 kernel_task
          506   1.0 /a/b\u{202E}txt
          507   0.0 /usr/sbin/six
        """
        let list = MacProcessList.parse(output, skipping: 77)
        XCTAssertEqual(list.map(\.name), ["Xcode", "Safari", "Google Chrome Helper (Renderer)", "kernel_task", "b⟨U+202E⟩txt"])
        XCTAssertEqual(list[0].cpu, 45.3)
        XCTAssertEqual(list[2].cpu, 130.5)
        XCTAssertEqual(MacProcessList.parse(""), [])
    }

    // MARK: - Settings (ADR-0004)

    func testSettingsAreLenientAndKeptAsAModuleOption() throws {
        func decode(_ text: String) throws -> MacLoadSettings {
            try JSONDecoder().decode(MacLoadSettings.self, from: Data(text.utf8))
        }
        XCTAssertEqual(try decode("{}"), MacLoadSettings())
        XCTAssertEqual(try decode(#"{"notifications":"yes","mutedKinds":["disk","moon"],"diskLimitGB":100000,"menuBarMemory":true}"#),
                       MacLoadSettings(menuBarMemory: true, mutedKinds: [.disk], diskLimitGB: 1000))
        XCTAssertEqual(try decode(#"{"diskLimitGB":0}"#).diskLimitGB, 1)
        var module = ModuleSettings()
        let value = MacLoadSettings(menuBarProcessor: true, notifications: true, mutedKinds: [.swap, .battery], diskLimitGB: 25)
        value.write(into: &module)
        XCTAssertEqual(MacLoadSettings(settings: module), value)
        XCTAssertEqual(ModuleOptions.unreadable(in: module), [])
        MacLoadSettings().write(into: &module)
        XCTAssertNil(module.options[MacLoadSettings.optionKey])
        module.options[MacLoadSettings.optionKey] = "nonsense"
        XCTAssertEqual(ModuleOptions.unreadable(in: module), [MacLoadSettings.optionKey])
        XCTAssertEqual(MacLoadSettings(settings: module), MacLoadSettings())
    }
}

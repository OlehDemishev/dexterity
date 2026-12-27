import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// A made-up Mac for "Mac load": nothing of this one is read. Set what it gives between `settle()` calls.
final class FakeMacLoadSystem: MacLoadSystem {
    var time: TimeInterval = 1000
    var reading = MacRawReading(memoryTotal: 16 << 30, pressure: .normal)
    private(set) var reads = 0
    private(set) var timer: (delay: TimeInterval, due: TimeInterval, fire: () -> Void)?
    private(set) var queue: DispatchQueue?
    /// The `ps` calls that have not answered.
    private(set) var asked: [(String?, Int32?) -> Void] = []
    private(set) var processCalls = 0
    /// Anything was called on the main thread.
    private(set) var usedMain = false
    private var ticks: UInt32 = 0
    /// Called inside a reading, on the module's queue.
    var onRead: (() -> Void)?

    func now() -> TimeInterval { time }

    func read() -> MacRawReading {
        usedMain = usedMain || Thread.isMainThread
        reads += 1
        onRead?()
        ticks &+= 100
        var result = reading
        // Half busy unless a test says otherwise.
        if result.processors == nil { result.processors = [ProcessorTicks(user: ticks, system: 0, idle: ticks, nice: 0)] }
        return result
    }

    func readProcesses(_ done: @escaping (String?, Int32?) -> Void) {
        usedMain = usedMain || Thread.isMainThread
        processCalls += 1
        asked.append(done)
    }

    func setTimer(_ delay: TimeInterval?, on queue: DispatchQueue, _ fire: @escaping () -> Void) {
        usedMain = usedMain || Thread.isMainThread
        self.queue = queue
        timer = delay.map { ($0, time + $0, fire) }
    }

    /// The `ps` calls answer. Call `settle()` after.
    func answer(_ output: String? = "  501 45.0 /Applications/Secret Diary.app/Contents/MacOS/Secret Diary\n") {
        let waiting = asked
        asked = []
        waiting.forEach { $0(output, 1) }
    }

    /// Time passes and the timer fires when due, on the module's queue.
    func advance(_ seconds: TimeInterval) {
        time += seconds
        guard let timer, let queue, timer.due <= time else { return }
        self.timer = nil
        // Not `sync`: that would run it on the test's thread, main.
        queue.async { timer.fire() }
    }
}

final class MacLoadEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var module: MacLoadModule!
    private var system = FakeMacLoadSystem()
    private var states: [MacLoadState] = []
    private var alerts: [MacAlert] = []

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(on: Bool = true, root: URL? = nil) {
        module = MacLoadModule(system: system)
        h = EngineHarness(root: root, macLoadModule: module)
        h.engine.onMacLoad = { [unowned self] in states.append($0) }
        h.engine.onMacAlert = { [unowned self] in alerts.append($0) }
        h.engine.start()
        if on { turn(on: true) }
    }

    /// Waits for the module's queue and for what it sends to main.
    private func settle() {
        for _ in 0..<2 {
            module.worker.queue.sync {}
            let done = expectation(description: "main")
            DispatchQueue.main.async { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
    }

    private func turn(on: Bool) {
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "macload", enabled: on), from: .ui), .ok)
        settle()
    }

    private func screen(_ active: Bool) {
        XCTAssertEqual(h.engine.execute(.setMacSectionOnScreen(active: active), from: .ui), .ok)
        settle()
    }

    private func save(_ settings: MacLoadSettings, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.saveMacLoad(settings: settings), from: .ui), .ok, file: file, line: line)
        settle()
    }

    private func advance(_ seconds: TimeInterval) {
        system.advance(seconds)
        settle()
    }

    private var state: MacLoadState {
        guard case .macLoad(let state) = h.engine.execute(.getMacLoad, from: .ui) else {
            XCTFail("no state")
            return MacLoadState()
        }
        return state
    }

    private func post(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
        settle()
    }

    private func assertIdle(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(system.timer, "a timer is left", file: file, line: line)
        let reads = system.reads, calls = system.processCalls
        advance(120)
        XCTAssertEqual(system.reads, reads, "something was read", file: file, line: line)
        XCTAssertEqual(system.processCalls, calls, "ps was run", file: file, line: line)
    }

    // MARK: - When anything is read

    func testOffUntilSwitchedOnAndNothingUntilAsked() {
        start(on: false)
        screen(true)
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(system.reads, 0)
        XCTAssertNil(system.timer)
        screen(false)
        turn(on: true)
        XCTAssertTrue(state.enabled)
        XCTAssertNil(state.snapshot)
        assertIdle()
        XCTAssertEqual(system.reads, 0)
    }

    func testOnScreenItReadsEveryTwoSecondsAndStopsWhenTheSectionGoes() {
        start()
        screen(true)
        XCTAssertEqual(system.reads, 1, "at once")
        XCTAssertEqual(system.timer?.delay, 2)
        XCTAssertNil(state.snapshot?.processor, "no difference yet")
        advance(2)
        XCTAssertEqual(system.reads, 2)
        XCTAssertEqual(state.snapshot?.processor, 50)
        XCTAssertEqual(states.last?.snapshot?.processor, 50)
        XCTAssertFalse(system.usedMain, "read on main")
        screen(false)
        XCTAssertNil(state.snapshot, "shown and forgotten")
        assertIdle()
    }

    func testNumbersInTheMenuBarAndNotificationsReadEveryThirtySeconds() {
        for settings in [MacLoadSettings(menuBarProcessor: true), MacLoadSettings(notifications: true)] {
            system = FakeMacLoadSystem()
            start()
            save(settings)
            XCTAssertEqual(system.reads, 1)
            XCTAssertEqual(system.timer?.delay, 2, "the second reading soon, so that there is a number")
            advance(2)
            XCTAssertEqual(system.timer?.delay, 30)
            screen(true)
            XCTAssertEqual(system.timer?.delay, 2)
            advance(2)
            XCTAssertEqual(system.timer?.delay, 2)
            screen(false)
            XCTAssertEqual(system.timer?.delay, 30, "back to the slow rhythm")
            XCTAssertNotNil(state.snapshot)
            XCTAssertEqual(state.processes, [])
            save(MacLoadSettings())
            assertIdle()
            XCTAssertNil(state.snapshot)
            h.tearDown()
        }
    }

    func testEveryWayItEndsLeavesNoTimerAndReadsNothing() {
        let ways: [(String, () -> Void)] = [
            ("section closed", { self.screen(false) }),
            ("module off", { self.turn(on: false) }),
            ("system sleep", { self.post(NSWorkspace.willSleepNotification) }),
            ("display sleep", { self.post(NSWorkspace.screensDidSleepNotification) }),
            ("another user", { self.post(NSWorkspace.sessionDidResignActiveNotification) }),
            ("stop", { self.h.engine.stop(); self.settle() })
        ]
        for (name, way) in ways {
            system = FakeMacLoadSystem()
            start()
            screen(true)
            XCTAssertNotNil(system.timer, name)
            way()
            XCTAssertNil(system.timer, name)
            assertIdle()
            // A `ps` that answers late shows nothing.
            system.answer()
            settle()
            XCTAssertEqual(module.latest.processes, [], name)
            h.tearDown()
        }
    }

    func testItGoesOnAfterAWakeWithoutADifferenceOverTheSleep() {
        start()
        save(MacLoadSettings(menuBarProcessor: true))
        advance(2)
        XCTAssertEqual(state.snapshot?.processor, 50)
        post(NSWorkspace.willSleepNotification)
        post(NSWorkspace.screensDidSleepNotification)
        XCTAssertNil(state.snapshot)
        post(NSWorkspace.didWakeNotification)
        XCTAssertNil(system.timer, "the display still sleeps")
        system.time += 3600
        post(NSWorkspace.screensDidWakeNotification)
        XCTAssertNil(state.snapshot?.processor)
        XCTAssertEqual(system.timer?.delay, 2)
    }

    func testTheModuleSwitchedOnWhileTheMacSleepsReadsNothing() {
        start(on: false)
        post(NSWorkspace.willSleepNotification)
        turn(on: true)
        save(MacLoadSettings(menuBarMemory: true))
        XCTAssertEqual(system.reads, 0)
        XCTAssertNil(system.timer)
        post(NSWorkspace.didWakeNotification)
        XCTAssertEqual(system.reads, 1)
    }

    // MARK: - Processes

    func testProcessesOnlyOnScreenAtMostEveryFiveSecondsAndOneAtATime() {
        start()
        save(MacLoadSettings(menuBarProcessor: true))
        advance(2)
        XCTAssertEqual(system.processCalls, 0, "only while the section is on screen")
        screen(true)
        XCTAssertEqual(system.processCalls, 1)
        system.answer()
        settle()
        XCTAssertEqual(state.processes.map(\.name), ["Secret Diary"])
        XCTAssertEqual(states.last?.processes.count, 1)
        advance(2)
        advance(2)
        XCTAssertEqual(system.processCalls, 1, "4 s")
        advance(2)
        XCTAssertEqual(system.processCalls, 2)
        // It never returns: no second one, whatever happens.
        for _ in 0..<50 { advance(2) }
        screen(false)
        screen(true)
        advance(20)
        XCTAssertEqual(system.processCalls, 2)
        // It answers at last, for a list asked before the section was closed: not shown.
        system.answer()
        settle()
        XCTAssertEqual(state.processes, [])
        advance(6)
        XCTAssertEqual(system.processCalls, 3)
        system.answer(nil)
        settle()
        XCTAssertEqual(state.processes, [], "a failed ps shows nothing")
    }

    func testTheListIsAskedAtOnceWhenTheSectionComesBack() {
        start()
        screen(true)
        system.answer()
        settle()
        screen(false)
        system.time += 1
        screen(true)
        XCTAssertEqual(system.processCalls, 2, "not a dash for five seconds")
        system.answer()
        settle()
        XCTAssertEqual(state.processes.count, 1)
    }

    func testTheSecondReadingComesSoonAlsoAfterAChangeInBetween() {
        start()
        save(MacLoadSettings(menuBarProcessor: true))
        XCTAssertEqual(system.timer?.delay, 2)
        system.time += 1
        save(MacLoadSettings(menuBarProcessor: true, menuBarMemory: true))
        XCTAssertEqual(system.timer?.delay ?? 0, 1, accuracy: 0.001, "a change put the first number off")
        advance(1)
        XCTAssertEqual(state.snapshot?.processor, 50)
        XCTAssertEqual(system.timer?.delay, 30)
    }

    /// The module is stopped while a reading is being taken, and started again: nothing of the first run goes on.
    func testAStopWhileReadingEndsThatReading() {
        start()
        let begun = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        system.onRead = { begun.signal(); goOn.wait() }
        XCTAssertEqual(h.engine.execute(.setMacSectionOnScreen(active: true), from: .ui), .ok)
        begun.wait()
        system.onRead = nil
        module.stop()
        goOn.signal()
        settle()
        XCTAssertEqual(system.processCalls, 0, "ps after the stop")
        XCTAssertNil(system.timer)
        XCTAssertEqual(states.count, 0)
    }

    /// The section stays on screen while the Mac sleeps, or the module goes off and on: a list asked before is not shown after.
    func testAListAskedBeforeASleepOrAStopIsNotShownAfter() {
        let ways: [(String, () -> Void)] = [
            ("sleep", { self.post(NSWorkspace.willSleepNotification); self.post(NSWorkspace.didWakeNotification) }),
            ("off and on", { self.turn(on: false); self.turn(on: true) })
        ]
        for (name, way) in ways {
            system = FakeMacLoadSystem()
            start()
            screen(true)
            way()
            XCTAssertEqual(system.processCalls, 1, name)
            system.answer()
            settle()
            XCTAssertEqual(state.processes, [], name)
            advance(2)
            system.answer()
            settle()
            XCTAssertEqual(state.processes.count, 1, name)
            h.tearDown()
            h = nil
        }
    }

    /// The section opens and the module stops before the module's queue has done either.
    func testAnOpenedSectionWhoseModuleStopsAtOnceRunsNoPs() {
        start()
        save(MacLoadSettings(menuBarMemory: true))
        advance(2)
        advance(30)
        system.time += 1
        let hold = DispatchSemaphore(value: 0)
        module.worker.queue.async { hold.wait() }
        module.setOnScreen(true)
        module.stop()
        hold.signal()
        settle()
        XCTAssertEqual(system.processCalls, 0)
        XCTAssertNil(system.timer)
    }

    func testARealCommandThatDoesNotEndIsKilledAtItsTimeLimit() {
        let done = expectation(description: "killed")
        CommandOutput.read("/bin/sleep", ["30"], limit: 0.2) { output, pid in
            XCTAssertNil(output)
            XCTAssertTrue(pid.map { kill($0, 0) == -1 && errno == ESRCH } ?? false, "it still runs")
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        let read = expectation(description: "read")
        CommandOutput.read("/bin/echo", ["12"], limit: 5) { output, _ in
            XCTAssertEqual(output, "12\n")
            read.fulfill()
        }
        let missing = expectation(description: "missing")
        CommandOutput.read("/no/such/program", [], limit: 5) { output, _ in
            XCTAssertNil(output)
            missing.fulfill()
        }
        wait(for: [read, missing], timeout: 10)
    }

    // MARK: - Notifications

    func testNotificationsComeOnlyWhileTheyAreOnAndOnce() {
        start()
        system.reading.pressure = .critical
        screen(true)
        advance(2)
        XCTAssertEqual(alerts, [])
        screen(false)
        save(MacLoadSettings(notifications: true))
        XCTAssertEqual(alerts, [.memory])
        for _ in 0..<5 { advance(30) }
        screen(true)
        advance(2)
        screen(false)
        XCTAssertEqual(alerts, [.memory])
    }

    func testFiveMinutesOfProcessorNeedReadingsWithoutASleep() {
        start()
        var ticks: UInt32 = 0
        func busy(_ seconds: TimeInterval) {
            ticks &+= 1000
            system.reading.processors = [ProcessorTicks(user: ticks, system: 0, idle: 0, nice: 0)]
            advance(seconds)
        }
        system.reading.processors = [ProcessorTicks(user: 0, system: 0, idle: 0, nice: 0)]
        save(MacLoadSettings(notifications: true))
        busy(2)
        for _ in 0..<8 { busy(30) }
        post(NSWorkspace.willSleepNotification)
        system.time += 30
        post(NSWorkspace.didWakeNotification)
        busy(2)
        for _ in 0..<9 { busy(30) }
        XCTAssertEqual(alerts, [], "the sleep started the time over")
        // Opening the menu changes the rhythm: no gap.
        screen(true)
        busy(2)
        screen(false)
        for _ in 0..<2 { busy(30) }
        XCTAssertEqual(alerts, [.processor])
    }

    // MARK: - Settings and commands

    func testSettingsAreSavedLoadedAndNotWrittenOverAnOutsideChange() throws {
        start(on: false)
        save(MacLoadSettings(diskLimitGB: 50))
        XCTAssertFalse(state.enabled, "saving switched the module on")
        XCTAssertEqual(state.settings.diskLimitGB, 50)
        turn(on: true)
        XCTAssertEqual(state.settings.diskLimitGB, 50)
        let revision = h.engine.status.macLoadRevision ?? 0
        let url = h.store.modulesDirectory.appendingPathComponent("macload.json")
        try Data(#"{"enabled":true,"options":{"macLoad":"{\"menuBarMemory\":true}"}}"#.utf8).write(to: url)
        guard case .failed = h.engine.execute(.saveMacLoad(settings: MacLoadSettings()), from: .ui) else {
            return XCTFail("written over")
        }
        settle()
        XCTAssertEqual(state.settings, MacLoadSettings(menuBarMemory: true))
        XCTAssertGreaterThan(h.engine.status.macLoadRevision ?? 0, revision)
        XCTAssertNotNil(system.timer, "the file asks for numbers")
    }

    func testOnlyTheAppMayAskAndNothingReadIsInTheStatusOrAFile() throws {
        start()
        for command in [Command.getMacLoad, .saveMacLoad(settings: MacLoadSettings()), .setMacSectionOnScreen(active: true)] {
            for transport in [Transport.url, .cli, .http, .mcp] {
                XCTAssertEqual(transport.decision(for: command), .deny, command.summary)
            }
        }
        system.reading.memoryUsed = 7_777_777_777
        screen(true)
        system.answer()
        settle()
        XCTAssertEqual(state.processes.count, 1)
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else { return XCTFail("no status") }
        let said = String(decoding: try JSONEncoder().encode(status), as: UTF8.self)
        XCTAssertFalse(said.contains("Secret") || said.contains("7777777"), said)
        let files = FileManager.default.enumerator(at: h.root, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            XCTAssertFalse(text.contains("Secret") || text.contains("7777777"), file.lastPathComponent)
        }
    }

    func testNoFileOfMacLoadLogsOrPrints() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let folders = ["Kit/Sources/DexterityCore/MacLoad"]
        var files = ["Kit/Sources/DexterityEngine/Modules/MacLoadModule.swift", "Kit/Sources/DexterityEngine/System/MacLoadSystem.swift",
                     "App/Sources/Menu/MacSection.swift"]
        files += ["Model", "Text", "Views"].map { "App/Sources/System/MacLoad\($0).swift" } + ["App/Sources/System/MacNotifications.swift"]
        for folder in folders {
            files += try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path).filter { $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }
        }
        XCTAssertGreaterThanOrEqual(files.count, 10)
        for file in files {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "print(", "NSLog", "os_log", "Logger("] {
                XCTAssertFalse(text.contains(word), "\(file): \(word)")
            }
        }
    }

    // MARK: - Random

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// After any stream of events the timer is there exactly while something asks for readings, with the right interval.
    /// `MODEL_SEED=n swift test --filter MacLoadEngineTests` replays one run.
    func testRandomEventsKeepTheTimerExactlyWhileSomethingAsks() {
        let chosen = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap(UInt64.init)
        let seed = chosen ?? UInt64.random(in: 0...UInt64.max)
        var random = Random(state: seed)
        start()
        var on = true, onScreen = false, systemSleeps = false, screenSleeps = false
        var settings = MacLoadSettings()
        var trail: [Int] = []
        for _ in 0..<400 {
            let event = Int.random(in: 0..<10, using: &random)
            trail.append(event)
            switch event {
            case 0: on.toggle(); turn(on: on)
            case 1: onScreen.toggle(); screen(onScreen)
            case 2:
                settings = MacLoadSettings(menuBarProcessor: Int.random(in: 0..<3, using: &random) == 0,
                                           notifications: Bool.random(using: &random),
                                           mutedKinds: Bool.random(using: &random) ? [] : Set(MacAlertKind.allCases))
                save(settings)
            case 3:
                systemSleeps.toggle()
                post(systemSleeps ? NSWorkspace.willSleepNotification : NSWorkspace.didWakeNotification)
            case 4:
                screenSleeps.toggle()
                post(screenSleeps ? NSWorkspace.screensDidSleepNotification : NSWorkspace.screensDidWakeNotification)
            case 5: system.answer(); settle()
            case 6: h.engine.execute(.reloadConfig, from: .ui); settle()
            default: advance(Double.random(in: 0.1...40, using: &random))
            }
            let expected = MacLoadRhythm.interval(running: on, onScreen: onScreen, settings: settings,
                                                  asleep: systemSleeps || screenSleeps)
            let replay = "MODEL_SEED=\(seed), events \(trail.suffix(20))"
            if let expected {
                guard let timer = system.timer else { return XCTFail("no timer; \(replay)") }
                XCTAssertGreaterThan(timer.delay, 0, replay)
                XCTAssertLessThanOrEqual(timer.due, system.time + expected + 0.001, replay)
                // Due: the next reading comes with the rhythm.
                advance(timer.due - system.time + 0.001)
                XCTAssertEqual(system.timer?.delay, expected, replay)
            } else {
                XCTAssertNil(system.timer, replay)
                XCTAssertNil(state.snapshot, replay)
            }
            if !onScreen { XCTAssertEqual(state.processes, [], replay) }
            XCTAssertLessThanOrEqual(system.asked.count, 1, replay)
            if testRun?.failureCount ?? 0 > 0 { return }
        }
    }
}

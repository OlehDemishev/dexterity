import XCTest
import DexterityCore
@testable import DexterityEngine

/// A made-up Mac for "Keep Awake": nothing is asserted, read or observed for real.
final class FakeKeepAwakeSystem: KeepAwakeSystem {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var hasBattery = true
    var power = false
    var display = false
    var apps: Set<String> = []
    /// Kinds macOS refuses.
    var refuses: Set<KeepAwakeAssertion> = []
    private(set) var held: [UInt32: KeepAwakeAssertion] = [:]
    private(set) var takes = 0
    private var nextID: UInt32 = 0
    private(set) var observers: [KeepAwakeEvent: () -> Void] = [:]
    private(set) var timer: (date: Date, fire: () -> Void)?
    private(set) var reads = 0
    /// More than one assertion of a kind was held at once.
    private(set) var doubled = false
    /// An assertion that is not held was released.
    private(set) var strayReleases = 0

    func onPower() -> Bool { reads += 1; return power }
    func hasExternalDisplay() -> Bool { reads += 1; return display }
    func runningApps() -> Set<String> { reads += 1; return apps }

    func take(_ kind: KeepAwakeAssertion) -> UInt32? {
        takes += 1
        guard !refuses.contains(kind) else { return nil }
        if held.values.contains(kind) { doubled = true }
        nextID += 1
        held[nextID] = kind
        return nextID
    }

    func release(_ id: UInt32) {
        if held.removeValue(forKey: id) == nil { strayReleases += 1 }
    }

    func observe(_ event: KeepAwakeEvent, _ changed: (() -> Void)?) {
        observers[event] = changed
    }

    func setTimer(_ date: Date?, _ fire: @escaping () -> Void) {
        timer = date.map { ($0, fire) }
    }

    var holdsSystem: Bool { held.values.contains(.system) }
    var holdsDisplay: Bool { held.values.contains(.display) }

    // What the Mac does.
    func setPower(_ on: Bool) { power = on; observers[.power]?() }
    func setDisplay(_ on: Bool) { display = on; observers[.displays]?() }
    func setApps(_ running: Set<String>) { apps = running; observers[.apps]?() }
    /// Time passes: the timer fires when it is due.
    func advance(_ seconds: TimeInterval) {
        now += seconds
        if let timer, timer.date <= now {
            self.timer = nil
            timer.fire()
        }
    }
    /// The clock is changed (or the Mac wakes): the timer does not fire by itself, the notification comes.
    func jump(_ seconds: TimeInterval) { now += seconds; observers[.wakeAndClock]?() }
}

/// The module "Keep Awake" (#172, ADR-0062) on the engine with a made-up Mac.
final class KeepAwakeEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var system = FakeKeepAwakeSystem()
    private var notices: [String] = []
    private let app = "com.example.render"

    override func tearDown() {
        h?.tearDown()
        h = nil
        super.tearDown()
    }

    private func start(on: Bool = true, root: URL? = nil) {
        h = EngineHarness(root: root, keepAwakeModule: KeepAwakeModule(system: system))
        h.engine.onShowHUD = { [weak self] in self?.notices.append($0) }
        h.engine.start()
        if on { turn(on: true) }
    }

    /// Quit and the next launch, on the same folder and the same made-up Mac's clock.
    private func restart() {
        let root = h.root
        h.engine.stop()
        XCTAssertEqual(system.held.count, 0, "Quit lets go")
        XCTAssertEqual(system.observers.count, 0)
        XCTAssertNil(system.timer)
        h = EngineHarness(root: root, keepAwakeModule: KeepAwakeModule(system: system))
        h.engine.onShowHUD = { [weak self] in self?.notices.append($0) }
        h.engine.start()
    }

    private func turn(on: Bool) {
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keepawake", enabled: on), from: .ui), .ok)
    }

    private func save(_ settings: KeepAwakeSettings, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(h.engine.execute(.saveKeepAwake(settings: settings), from: .ui), .ok, file: file, line: line)
    }

    private func hold(_ duration: KeepAwakeDuration) {
        XCTAssertEqual(h.engine.execute(.holdAwake(duration: duration), from: .ui), .ok)
    }

    private var state: KeepAwakeState {
        guard case .keepAwake(let state) = h.engine.execute(.getKeepAwake, from: .ui) else {
            XCTFail("no state")
            return KeepAwakeState()
        }
        return state
    }

    private var status: KeepAwakeStatus? {
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else { return nil }
        return status.keepAwake
    }

    private var holdFile: URL { h.store.keepAwakeHoldURL }

    private func assertNothingLeft(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(system.held.count, 0, "assertions", file: file, line: line)
        XCTAssertEqual(system.observers.count, 0, "observers", file: file, line: line)
        XCTAssertNil(system.timer, "timer", file: file, line: line)
    }

    private func assertSound(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(system.doubled, "two assertions of a kind", file: file, line: line)
        XCTAssertEqual(system.strayReleases, 0, file: file, line: line)
    }

    // MARK: - Off and on

    func testOffUntilSwitchedOnItHoldsReadsAndObservesNothing() {
        start(on: false)
        guard case .modules(let modules) = h.engine.execute(.listModules, from: .ui) else { return XCTFail("modules") }
        XCTAssertEqual(modules.first { $0.id == "keepawake" }?.enabled, false)
        save(KeepAwakeSettings(whileOnPower: true))
        system.power = true
        XCTAssertEqual(state.settings, KeepAwakeSettings(whileOnPower: true))
        XCTAssertFalse(state.enabled)
        XCTAssertNil(status)
        XCTAssertEqual(system.reads, 0)
        XCTAssertEqual(h.engine.execute(.holdAwake(duration: .hour), from: .ui),
                       .failed(message: "Keep Awake is off. Switch it on in Dexterity’s window, under System."))
        assertNothingLeft()
        turn(on: true)
        XCTAssertTrue(system.holdsSystem, "the saved rule applies at once")
    }

    func testWithoutARuleOrAHoldNothingIsObserved() {
        start()
        assertNothingLeft()
        XCTAssertEqual(system.reads, 0)
        XCTAssertEqual(status, KeepAwakeStatus())
    }

    // MARK: - Every rule and every way it ends

    func testEachRuleObservesOnlyItsOwnAndEndsWhenItNoLongerHolds() {
        start()
        save(KeepAwakeSettings(whileOnPower: true))
        XCTAssertEqual(Set(system.observers.keys), [.power, .wakeAndClock])
        XCTAssertNil(system.timer)
        system.setPower(true)
        XCTAssertTrue(system.holdsSystem)
        XCTAssertFalse(system.holdsDisplay)
        XCTAssertEqual(status, KeepAwakeStatus(holds: true, kind: .power))
        system.setPower(false)
        XCTAssertEqual(system.held.count, 0, "power gone")

        save(KeepAwakeSettings(whileExternalDisplay: true))
        XCTAssertEqual(Set(system.observers.keys), [.displays, .wakeAndClock])
        system.setDisplay(true)
        XCTAssertEqual(status?.kind, .display)
        system.setDisplay(false)
        XCTAssertEqual(system.held.count, 0, "display gone")

        save(KeepAwakeSettings(whileApps: [app]))
        XCTAssertEqual(Set(system.observers.keys), [.apps, .wakeAndClock])
        system.setApps([app, "com.example.other"])
        XCTAssertEqual(status?.kind, .app)
        XCTAssertEqual(state.reason, .app(app))
        system.setApps(["com.example.other"])
        XCTAssertEqual(system.held.count, 0, "app ended")

        system.setApps([app])
        save(KeepAwakeSettings())
        assertNothingLeft()
        assertSound()
    }

    func testAHoldByHandEndsWithItsTimeAndByOff() {
        start()
        hold(.quarterHour)
        XCTAssertTrue(system.holdsSystem)
        XCTAssertEqual(system.timer?.date, system.now.addingTimeInterval(900))
        XCTAssertEqual(Set(system.observers.keys), [.wakeAndClock])
        XCTAssertEqual(status, KeepAwakeStatus(holds: true, kind: .manual, until: system.now.addingTimeInterval(900)))
        system.advance(899)
        XCTAssertTrue(system.holdsSystem)
        system.advance(1)
        assertNothingLeft()
        XCTAssertNil(state.hold)
        XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path))

        hold(.untilOff)
        XCTAssertNil(system.timer)
        system.advance(1e7)
        XCTAssertTrue(system.holdsSystem)
        XCTAssertEqual(h.engine.execute(.releaseAwake, from: .cli), .ok)
        assertNothingLeft()
        assertSound()
    }

    func testARuleThatStillAppliesKeepsHoldingAfterTheHoldByHandEnds() {
        start()
        save(KeepAwakeSettings(whileOnPower: true))
        system.setPower(true)
        hold(.hour)
        XCTAssertEqual(status?.kind, .manual)
        let takes = system.takes
        XCTAssertEqual(h.engine.execute(.releaseAwake, from: .ui), .ok)
        XCTAssertEqual(status?.kind, .power)
        XCTAssertEqual(system.takes, takes, "never let go in between")
        assertSound()
    }

    func testTheDisplayIsHeldOnlyWithItsSwitchAndOnlyWhileSomethingHolds() {
        start()
        save(KeepAwakeSettings(keepDisplayOn: true))
        assertNothingLeft()
        hold(.hour)
        XCTAssertTrue(system.holdsSystem && system.holdsDisplay)
        XCTAssertEqual(system.held.count, 2)
        save(KeepAwakeSettings())
        XCTAssertTrue(system.holdsSystem)
        XCTAssertFalse(system.holdsDisplay)
        save(KeepAwakeSettings(keepDisplayOn: true))
        XCTAssertTrue(system.holdsDisplay)
        _ = h.engine.execute(.releaseAwake, from: .ui)
        assertNothingLeft()
        assertSound()
    }

    func testSwitchingTheModuleOffLetsGoAndForgetsTheHold() {
        start()
        save(KeepAwakeSettings(whileOnPower: true, keepDisplayOn: true))
        system.setPower(true)
        hold(.untilOff)
        turn(on: false)
        assertNothingLeft()
        XCTAssertNil(status)
        XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path))
        system.power = false
        turn(on: true)
        XCTAssertEqual(system.held.count, 0, "switching it on again brings no hold back")
        XCTAssertNil(state.hold)
        assertSound()
    }

    func testAReloadAppliesChangedRulesWithoutLettingGoAndCanSwitchItOff() throws {
        start()
        save(KeepAwakeSettings(whileOnPower: true))
        system.power = true
        system.setPower(true)
        let takes = system.takes
        let url = h.store.modulesDirectory.appendingPathComponent("keepawake.json")
        var module = ModuleSettings()
        KeepAwakeSettings(whileOnPower: true, whileExternalDisplay: true).write(into: &module)
        try JSONEncoder().encode(module).write(to: url)
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(system.takes, takes)
        XCTAssertEqual(Set(system.observers.keys), [.power, .displays, .wakeAndClock])
        hold(.hour)
        module.enabled = false
        try JSONEncoder().encode(module).write(to: url)
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        assertNothingLeft()
        XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path))
        assertSound()
    }

    /// Settings shows the rules while the module is off too, so it must hear of a changed file.
    func testAFileChangedWhileTheModuleIsOffIsTold() throws {
        start(on: false)
        let before = h.engine.status.keepAwakeRevision
        var module = ModuleSettings(enabled: false)
        KeepAwakeSettings(whileExternalDisplay: true).write(into: &module)
        try JSONEncoder().encode(module).write(to: h.store.modulesDirectory.appendingPathComponent("keepawake.json"))
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertNotEqual(h.engine.status.keepAwakeRevision, before)
        XCTAssertEqual(state.settings, KeepAwakeSettings(whileExternalDisplay: true))
        assertNothingLeft()
    }

    func testAChangedSettingsFileIsNotWrittenOver() throws {
        start()
        save(KeepAwakeSettings(whileOnPower: true))
        let url = h.store.modulesDirectory.appendingPathComponent("keepawake.json")
        h.clock.advance(10)
        var module = ModuleSettings()
        KeepAwakeSettings(whileExternalDisplay: true).write(into: &module)
        try JSONEncoder().encode(module).write(to: url)
        guard case .failed = h.engine.execute(.saveKeepAwake(settings: KeepAwakeSettings()), from: .ui) else {
            return XCTFail("saved over an outside change")
        }
        XCTAssertEqual(state.settings, KeepAwakeSettings(whileExternalDisplay: true))
    }

    func testPauseDoesNotEndIt() {
        start()
        hold(.hour)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertTrue(system.holdsSystem)
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertTrue(system.holdsSystem)
        XCTAssertEqual(system.takes, 1)
    }

    // MARK: - Restart and clock

    func testAHoldByHandSurvivesARestartOnlyUntilItsTime() {
        start()
        hold(.hour)
        let end = system.now.addingTimeInterval(3600)
        system.now += 600
        restart()
        XCTAssertTrue(system.holdsSystem)
        XCTAssertEqual(status?.until, end)
        h.engine.stop()
        system.now += 3600
        restart()
        assertNothingLeft()
        XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path))

        hold(.untilOff)
        system.now += 1e7
        restart()
        XCTAssertTrue(system.holdsSystem)
        assertSound()
    }

    func testAStoredHoldThatMakesNoSenseIsDropped() throws {
        start()
        for text in ["nonsense", #"{"duration":"year","until":null}"#, #"{"duration":"hour"}"#,
                     #"{"duration":"hour","until":1e12}"#] {
            h.engine.stop()
            try FileManager.default.createDirectory(at: holdFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeText(text, to: holdFile)
            restart()
            assertNothingLeft()
            XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path), text)
        }
    }

    func testAStoredHoldOfASwitchedOffModuleIsRemovedAtTheStart() throws {
        start(on: false)
        h.engine.stop()
        try JSONEncoder().encode(KeepAwakeHold(duration: .untilOff, until: nil)).write(to: holdFile)
        restart()
        XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path))
        assertNothingLeft()
    }

    func testAChangedClockAndAWakeAreLookedAt() {
        start()
        hold(.quarterHour)
        system.jump(3600)
        assertNothingLeft()
        hold(.hour)
        system.jump(-3600)
        assertNothingLeft()
        hold(.hour)
        system.jump(-60)
        XCTAssertTrue(system.holdsSystem)
        XCTAssertEqual(status?.until, system.now.addingTimeInterval(3600))
        assertSound()
    }

    // MARK: - Refused

    func testARefusedAssertionIsSaidAndNotShownAsHolding() {
        start()
        system.refuses = [.system]
        XCTAssertEqual(h.engine.execute(.holdAwake(duration: .hour), from: .ui),
                       .failed(message: "macOS refused to keep the Mac awake."))
        XCTAssertEqual(status, KeepAwakeStatus(refused: true), "the menu cannot tell a refusal from nothing asked")
        XCTAssertFalse(state.holds)
        XCTAssertTrue(state.systemRefused)
        XCTAssertNotNil(state.reason)
        XCTAssertEqual(system.held.count, 0)
        // Ending the hold is no failure, also while a rule asks for the same and is refused.
        system.power = true
        save(KeepAwakeSettings(whileOnPower: true))
        XCTAssertEqual(h.engine.execute(.releaseAwake, from: .ui), .ok)
        XCTAssertTrue(state.systemRefused)
        system.refuses = [.display]
        // The Mac is held: only the display is not, which the menu says.
        hold(.hour)
        save(KeepAwakeSettings(keepDisplayOn: true))
        hold(.hour)
        XCTAssertTrue(state.holds)
        XCTAssertTrue(state.displayRefused)
        XCTAssertEqual(status?.refused, true)
        XCTAssertFalse(state.holdsDisplay)
        XCTAssertFalse(state.systemRefused)
        system.refuses = []
        hold(.hour)
        XCTAssertTrue(state.holdsDisplay && !state.displayRefused)
        XCTAssertNil(status?.refused)
        assertSound()
    }

    // MARK: - Rules

    func testTheActionHoldsTogglesAndLetsGo() {
        start()
        let run = { (request: KeepAwakeRequest) in
            XCTAssertEqual(self.h.engine.execute(.runActions(actions: [.keepAwake(request: request)]), from: .cli), .ok)
            self.h.drainActions()
        }
        run(.twoHours)
        XCTAssertEqual(state.hold?.duration, .twoHours)
        run(.toggle)
        assertNothingLeft()
        run(.toggle)
        XCTAssertEqual(state.hold?.duration, .untilOff)
        run(.off)
        assertNothingLeft()
        XCTAssertEqual(notices, [])
    }

    func testWithTheModuleOffTheActionSaysSoAndDoesNothing() {
        start(on: false)
        XCTAssertEqual(h.engine.execute(.runActions(actions: [.keepAwake(request: .hour)]), from: .ui), .ok)
        h.drainActions()
        XCTAssertEqual(notices, ["Keep Awake is off. Switch it on in Dexterity’s window, under System."])
        XCTAssertFalse(FileManager.default.fileExists(atPath: holdFile.path))
        assertNothingLeft()
    }

    // MARK: - Privacy

    func testNoAppIsInTheStatusTheReportOrTheStoredHold() throws {
        start()
        save(KeepAwakeSettings(whileApps: ["com.secret.diary"]))
        system.setApps(["com.secret.diary"])
        hold(.hour)
        _ = h.engine.execute(.releaseAwake, from: .ui)
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else { return XCTFail("status") }
        XCTAssertEqual(status.keepAwake?.kind, .app)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(status), as: UTF8.self).contains("secret"))
        guard case .problemReport(let report, _) = h.engine.execute(.getProblemReport, from: .ui) else { return XCTFail("report") }
        XCTAssertFalse(String(describing: report).contains("secret"))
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

    /// Random events: after each one an assertion is held exactly while a reason holds. `MODEL_SEED=n` replays one run.
    func testRandomEventsHoldExactlyWhileAReasonHolds() {
        let chosen = ProcessInfo.processInfo.environment["MODEL_SEED"].flatMap(UInt64.init)
        let seeds: [UInt64] = chosen.map { [$0] } ?? (1...40).map { $0 }
        for seed in seeds {
            var random = Random(state: seed)
            system = FakeKeepAwakeSystem()
            start()
            var enabled = true
            var settings = KeepAwakeSettings()
            var hold: KeepAwakeHold?
            var trail: [String] = []
            for _ in 0..<60 {
                let step = Int.random(in: 0..<12, using: &random)
                switch step {
                case 0: system.setPower(.random(using: &random))
                case 1: system.setDisplay(.random(using: &random))
                case 2: system.setApps(Bool.random(using: &random) ? [app] : [])
                case 3: system.advance(TimeInterval(Int.random(in: 1...5000, using: &random)))
                case 4: system.jump(TimeInterval(Int.random(in: -8000...8000, using: &random)))
                case 5:
                    let duration = KeepAwakeDuration.allCases.randomElement(using: &random)!
                    _ = h.engine.execute(.holdAwake(duration: duration), from: .ui)
                    if enabled { hold = .starting(duration, at: system.now) }
                case 6:
                    _ = h.engine.execute(.releaseAwake, from: .ui)
                    hold = nil
                case 7:
                    settings = KeepAwakeSettings(whileOnPower: .random(using: &random), whileExternalDisplay: .random(using: &random),
                                                 whileApps: Bool.random(using: &random) ? [app] : [],
                                                 keepDisplayOn: .random(using: &random))
                    save(settings)
                case 8: _ = h.engine.execute(.setPaused(paused: .random(using: &random)), from: .ui)
                case 9:
                    enabled.toggle()
                    turn(on: enabled)
                    if !enabled { hold = nil }
                case 10: restart()
                default: _ = h.engine.execute(.reloadConfig, from: .ui)
                }
                trail.append("\(step)")
                // What the Mac was told or saw: a hold over at any step stays over.
                hold = hold?.standing(at: system.now)
                let expected = enabled
                    && (hold != nil || settings.whileOnPower && system.power || settings.whileExternalDisplay && system.display
                        || !settings.whileApps.isEmpty && system.apps.contains(app))
                let context = "seed \(seed): \(trail.joined(separator: " "))"
                XCTAssertEqual(system.holdsSystem, expected, context)
                XCTAssertEqual(system.holdsDisplay, expected && settings.keepDisplayOn, context)
                XCTAssertFalse(system.doubled, context)
                XCTAssertEqual(system.strayReleases, 0, context)
                if !enabled { XCTAssertEqual(system.observers.count, 0, context) }
                if system.holdsSystem != expected { break }
            }
            h.tearDown()
            h = nil
            assertNothingLeft()
        }
    }
}

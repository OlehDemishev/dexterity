import AppKit
import XCTest
import DexterityCore
@testable import DexterityEngine

/// Scripts and volumes of the test's own. Nothing of this Mac is touched.
private final class FakeQuickSystem: QuickActionSystem {
    private let lock = NSLock()
    private var waiting: [(QuickScript, (QuickScriptRun) -> Void)] = []
    private var scripts: [QuickScript] = []
    private var mounted: [MountedVolume] = []
    private var inUse: Set<String> = []
    /// Ejecting one takes these with it, as a device with several volumes does.
    private var together: [String: [String]] = [:]
    private var asked: [String] = []
    private var onMain = false

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var ran: [QuickScript] { locked { scripts } }
    var ejectCalls: [String] { locked { asked } }
    var calledOnMain: Bool { locked { onMain } }

    func set(_ volumes: [MountedVolume], inUse: Set<String> = [], together: [String: [String]] = [:]) {
        locked { mounted = volumes; self.inUse = inUse; self.together = together; asked = [] }
    }

    func answer(_ run: QuickScriptRun) {
        let done = locked { waiting.isEmpty ? nil : waiting.removeFirst().1 }
        done?(run)
    }

    func run(_ script: QuickScript, done: @escaping (QuickScriptRun) -> Void) {
        locked { scripts.append(script); waiting.append((script, done)) }
    }

    func volumes() -> [MountedVolume] {
        let main = Thread.isMainThread
        return locked { onMain = onMain || main; return mounted }
    }

    func eject(path: String) -> Bool {
        let main = Thread.isMainThread
        return locked {
            onMain = onMain || main
            asked.append(path)
            guard !inUse.contains(path) else { return false }
            let gone = [path] + (together[path] ?? [])
            mounted.removeAll { gone.contains($0.path) }
            return true
        }
    }
}

/// Quick actions (#172, ADR-0062 points 2, 3, 6) through the engine.
final class QuickActionsEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var system: FakeQuickSystem!
    private var questions: [TrashQuestionState] = []
    private var notices: [QuickNotice] = []
    private let tap = Trigger.trackpadTap(fingers: 5)

    override func setUp() {
        super.setUp()
        system = FakeQuickSystem()
        h = EngineHarness(quickActionsModule: QuickActionsModule(), quickActions: system)
        h.engine.onTrashQuestion = { [unowned self] state in
            XCTAssertTrue(Thread.isMainThread)
            questions.append(state)
            return true
        }
        h.engine.onQuickNotice = { [unowned self] in notices.append($0) }
        h.engine.start()
        for old in h.engine.ruleFile.rules { _ = h.engine.execute(.deleteRule(id: old.id), from: .ui) }
        questions = []
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var state: QuickActionsState {
        guard case .quickActions(let state) = h.engine.execute(.getQuickActions, from: .ui) else {
            XCTFail("no state")
            return QuickActionsState()
        }
        return state
    }

    private func rule(_ commands: [SystemCommand], name: String = "Quick") {
        let rule = Rule(name: name, trigger: tap, actions: commands.map { .system(command: $0) }, allowExternalRun: true)
        XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
    }

    private func perform(_ action: QuickAction) {
        XCTAssertEqual(h.engine.execute(.performQuickAction(action: action), from: .ui), .ok)
    }

    private func pause(_ paused: Bool) {
        XCTAssertEqual(h.engine.execute(.setPaused(paused: paused), from: .ui), .ok)
    }

    private func wait(_ what: String, until condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let limit = Date().addingTimeInterval(5)
        while !condition(), Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    private func fire() {
        _ = h.trackpad.context?.fire(tap)
        h.drainActions()
    }

    // MARK: - The Trash

    func testAGestureAsksAndOnlyItsYesEmpties() {
        rule([.emptyTrash])
        fire()
        XCTAssertEqual(questions, [.ask(1)])
        XCTAssertEqual(system.ran, [], "nothing is emptied by itself")
        XCTAssertEqual(h.engine.execute(.confirmEmptyTrash(question: 2), from: .ui), .failed(message: oldQuestion), "another question")
        XCTAssertEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .ok)
        XCTAssertEqual(questions.last, .closed)
        XCTAssertEqual(system.ran, [.emptyTrash])
        XCTAssertEqual(state.running, [.emptyTrash])
        XCTAssertEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .failed(message: oldQuestion), "a second yes")
        // While it empties nothing is asked again.
        fire()
        perform(.emptyTrash)
        XCTAssertEqual(questions, [.ask(1), .closed])
        system.answer(QuickScriptRun(status: 0))
        wait("ended") { state.running.isEmpty }
        XCTAssertEqual(system.ran, [.emptyTrash])
        XCTAssertNil(state.notice)
        XCTAssertEqual(notices, [])
    }

    private var oldQuestion: String {
        "The question about the Trash is no longer open, so nothing was emptied."
    }

    func testOneQuestionAtATimeAndAnOldYesIsRefused() {
        rule([.emptyTrash])
        perform(.emptyTrash)
        fire()
        XCTAssertEqual(questions, [.ask(1), .ask(1)], "the open one comes to the front")
        XCTAssertEqual(h.engine.execute(.cancelEmptyTrash(question: 1), from: .ui), .ok)
        perform(.emptyTrash)
        XCTAssertEqual(questions.last, .ask(2))
        XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .ok)
        XCTAssertEqual(system.ran, [])
    }

    func testWithNoAppListeningNothingHappens() {
        h.engine.onTrashQuestion = nil
        perform(.emptyTrash)
        XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .ok)
        h.engine.onTrashQuestion = { _ in false }
        perform(.emptyTrash)
        XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: 2), from: .ui), .ok)
        XCTAssertEqual(system.ran, [])
    }

    func testNoQuestionOpensWhileTheMacSleeps() {
        post(NSWorkspace.willSleepNotification)
        perform(.emptyTrash)
        XCTAssertEqual(questions, [])
        post(NSWorkspace.didWakeNotification)
        XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .ok)
        perform(.emptyTrash)
        XCTAssertEqual(questions, [.ask(1)])
    }

    /// The window of an open question can no longer be shown: its yes is worth nothing, and the next one is asked anew.
    func testAQuestionThatCannotBeShownAgainIsClosed() {
        perform(.emptyTrash)
        h.engine.onTrashQuestion = { _ in false }
        perform(.emptyTrash)
        XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .ok)
        XCTAssertEqual(system.ran, [])
    }

    func testPauseSleepAndQuitAnswerNo() {
        let ends: [(String, () -> Void, () -> Void)] = [
            ("Pause", { self.pause(true) }, { self.pause(false) }),
            ("sleep", { self.post(NSWorkspace.willSleepNotification) }, { self.post(NSWorkspace.didWakeNotification) }),
            ("display sleep", { self.post(NSWorkspace.screensDidSleepNotification) }, { self.post(NSWorkspace.screensDidWakeNotification) }),
            ("another user", { self.post(NSWorkspace.sessionDidResignActiveNotification) },
             { self.post(NSWorkspace.sessionDidBecomeActiveNotification) })
        ]
        var number = 0
        for (name, begin, end) in ends {
            perform(.emptyTrash)
            number += 1
            XCTAssertEqual(questions.last, .ask(number), name)
            begin()
            wait("\(name) closes the question") { questions.last == .closed }
            XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: number), from: .ui), .ok, name)
            end()
        }
        perform(.emptyTrash)
        h.engine.stop()
        XCTAssertEqual(questions.last, .closed)
        XCTAssertNotEqual(h.engine.execute(.confirmEmptyTrash(question: number + 1), from: .ui), .ok)
        XCTAssertEqual(system.ran, [])
    }

    private func post(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
    }

    func testEveryWayARuleCanReachIt() {
        rule([.emptyTrash], name: "Trash")
        for transport in [Transport.cli, .url, .http, .mcp] {
            guard case .denied = h.engine.execute(.runRule(name: "Trash"), from: transport, confirmed: true) else {
                return XCTFail("\(transport) ran the rule")
            }
            guard case .denied = h.engine.execute(.runActions(actions: [.system(command: .emptyTrash)]), from: transport,
                                                  confirmed: true) else { return XCTFail("\(transport) ran the action") }
            guard case .denied = h.engine.execute(.performQuickAction(action: .emptyTrash), from: transport, confirmed: true) else {
                return XCTFail("\(transport) pressed the button")
            }
        }
        h.drainActions()
        XCTAssertEqual(questions, [])
        XCTAssertEqual(h.engine.execute(.runRule(name: "Trash"), from: .ui), .ok)
        h.drainActions()
        XCTAssertEqual(questions, [.ask(1)])
        XCTAssertEqual(h.engine.execute(.cancelEmptyTrash(question: 1), from: .ui), .ok)
        XCTAssertEqual(h.engine.execute(.runActions(actions: [.system(command: .emptyTrash)]), from: .ui), .ok)
        h.drainActions()
        XCTAssertEqual(questions.last, .ask(2))
        XCTAssertEqual(system.ran, [])
    }

    func testARuleFromOutsideWaitsForApproval() throws {
        // Written by something else than the app.
        let file = RuleFile(profile: "default", rules: [Rule(name: "Planted", trigger: tap, actions: [.system(command: .emptyTrash)])])
        h.clock.advance(5)
        try JSONEncoder().encode(file).write(to: h.store.ruleFileURL("default"), options: .atomic)
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertEqual(h.engine.status.waitingRules, 1)
        fire()
        guard case .denied = h.engine.execute(.runRule(name: "Planted"), from: .ui) else { return XCTFail("ran unapproved") }
        XCTAssertEqual(questions, [])
    }

    // MARK: - Pause

    func testRulesObeyPauseAndTheButtonsDoNot() {
        rule([.toggleDarkMode, .ejectDisks, .emptyTrash])
        pause(true)
        fire()
        for command in [Command.runRule(name: "Quick"), .runActions(actions: [.system(command: .toggleDarkMode)])] {
            guard case .failed = h.engine.execute(command, from: .ui) else { return XCTFail("\(command.summary) ran while paused") }
        }
        XCTAssertEqual(system.ran, [])
        XCTAssertEqual(questions, [])
        perform(.darkMode)
        XCTAssertEqual(system.ran, [.toggleDarkMode])
        perform(.emptyTrash)
        XCTAssertEqual(questions, [.ask(1)])
    }

    // MARK: - Scripts

    func testOneRunOfEachAndAScriptThatNeverReturns() {
        perform(.darkMode)
        perform(.darkMode)
        rule([.toggleDarkMode])
        fire()
        XCTAssertEqual(system.ran, [.toggleDarkMode])
        XCTAssertEqual(state.running, [.darkMode])
        // The others are free meanwhile.
        perform(.emptyTrash)
        XCTAssertEqual(questions, [.ask(1)])
    }

    func testRefusedIsSaidAndNotTriedAgain() {
        perform(.darkMode)
        system.answer(QuickScriptRun(status: 1, errorOutput: "Not authorised (-1743)"))
        wait("said") { state.notice == .notAllowed(.toggleDarkMode) }
        XCTAssertEqual(state.running, [])
        XCTAssertEqual(system.ran, [.toggleDarkMode])
        XCTAssertEqual(notices, [], "the card shows it")
        XCTAssertEqual(h.engine.execute(.dismissQuickNotice, from: .ui), .ok)
        XCTAssertNil(state.notice)
        rule([.emptyTrash])
        fire()
        XCTAssertEqual(h.engine.execute(.confirmEmptyTrash(question: 1), from: .ui), .ok)
        system.answer(QuickScriptRun(status: 1, errorOutput: "Not authorised (-1743)"))
        wait("said on screen for a rule") { notices == [.notAllowed(.emptyTrash)] }
    }

    func testTooLate() {
        perform(.darkMode)
        system.answer(QuickScriptRun(status: nil, timedOut: true))
        wait("said") { state.notice == .timedOut(.toggleDarkMode) }
    }

    // MARK: - Ejecting

    private func volume(_ name: String, devices: Set<String>? = nil, startup: Bool = false) -> MountedVolume {
        MountedVolume(path: startup ? "/" : "/Volumes/" + name, name: name, isEjectable: !startup, isInternal: startup,
                      devices: devices ?? [name])
    }

    private func eject() {
        perform(.ejectDisks)
        wait("ended") { state.running.isEmpty }
        XCTAssertFalse(system.calledOnMain)
    }

    func testEjectingSaysWhatStayed() {
        system.set([volume("Macintosh HD", startup: true), volume("SecretStick"), volume("BusyDisk")], inUse: ["/Volumes/BusyDisk"])
        eject()
        XCTAssertEqual(state.notice, .notEjected(names: ["BusyDisk"]))
        XCTAssertEqual(system.ejectCalls, ["/Volumes/SecretStick", "/Volumes/BusyDisk"])
        system.set([volume("Macintosh HD", startup: true)])
        eject()
        XCTAssertEqual(state.notice, .nothingToEject)
        XCTAssertEqual(system.ejectCalls, [])
    }

    func testAnotherActionThatWentWellDoesNotTakeAFailureAway() {
        system.set([volume("BusyDisk")], inUse: ["/Volumes/BusyDisk"])
        perform(.darkMode)
        perform(.ejectDisks)
        wait("said") { state.notice == .notEjected(names: ["BusyDisk"]) }
        system.answer(QuickScriptRun(status: 0))
        wait("ended") { state.running.isEmpty }
        XCTAssertEqual(state.notice, .notEjected(names: ["BusyDisk"]))
    }

    func testADeviceWithTwoVolumesIsEjectedOnce() {
        system.set([volume("One", devices: ["disk8"]), volume("Two", devices: ["disk8"])],
                   together: ["/Volumes/One": ["/Volumes/Two"]])
        eject()
        XCTAssertEqual(system.ejectCalls, ["/Volumes/One"])
        XCTAssertEqual(state.notice, .ejected(count: 2))
        // Refused for the first, gone with the second: ejected.
        system.set([volume("One", devices: ["disk8"]), volume("Two", devices: ["disk8"])], inUse: ["/Volumes/One"],
                   together: ["/Volumes/Two": ["/Volumes/One"]])
        eject()
        XCTAssertEqual(state.notice, .ejected(count: 2))
    }

    func testAVolumeHoldingTheConfigFolderStays() {
        let holding = MountedVolume(path: h.root.resolvingSymlinksInPath().deletingLastPathComponent().path, name: "Holds",
                                    isEjectable: true, devices: ["disk9"])
        system.set([holding, volume("Beside", devices: ["disk9"])])
        eject()
        XCTAssertEqual(system.ejectCalls, [])
    }

    func testNamesOfDisksStayOutOfTheStatusAndTheFiles() throws {
        rule([.ejectDisks])
        system.set([volume("SecretStick")], inUse: ["/Volumes/SecretStick"])
        fire()
        wait("said on screen") { !notices.isEmpty }
        guard case .status(let status) = h.engine.execute(.getStatus, from: .ui) else { return XCTFail("no status") }
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(status), as: UTF8.self).contains("SecretStick"))
        XCTAssertGreaterThan(status.quickActionsRevision ?? 0, 0)
        let files = FileManager.default.enumerator(at: h.root, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            XCTAssertFalse(((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("SecretStick"), file.lastPathComponent)
        }
    }

    // MARK: - The module

    func testOffByDefaultTheActionsStillWorkAndTheButtonsAreSaved() {
        XCTAssertFalse(state.enabled)
        rule([.toggleDarkMode])
        fire()
        XCTAssertEqual(system.ran, [.toggleDarkMode])
        XCTAssertEqual(h.engine.execute(.saveQuickActions(settings: QuickActionsSettings(hidden: [.emptyTrash])), from: .ui), .ok)
        XCTAssertEqual(state.settings.hidden, [.emptyTrash])
        XCTAssertFalse(state.enabled, "saving does not switch it on")
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "quickactions", enabled: true), from: .ui), .ok)
        XCTAssertTrue(state.enabled)
        XCTAssertEqual(state.settings.hidden, [.emptyTrash])
    }

    func testLockAndDisplayOffGoTheWayRulesGo() {
        perform(.lockScreen)
        perform(.displayOff)
        h.drainActions()
        XCTAssertEqual(h.handler.performed, [.system(command: .lockScreen), .system(command: .sleepDisplay)])
    }

    // MARK: - Privacy

    func testNoFileOfQuickActionsLogsOrPrints() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        var files = ["Kit/Sources/DexterityEngine/Actions/QuickActionsRunner.swift",
                     "Kit/Sources/DexterityEngine/System/QuickActionSystem.swift",
                     "Kit/Sources/DexterityEngine/Modules/QuickActionsModule.swift"]
        for folder in ["Kit/Sources/DexterityCore/QuickActions", "App/Sources/QuickActions"] {
            files += try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }
        }
        XCTAssertGreaterThanOrEqual(files.count, 8)
        for file in files {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for word in ["dexLog", "print(", "NSLog", "os_log", "Logger("] {
                XCTAssertFalse(text.contains(word), "\(file): \(word)")
            }
        }
    }
}

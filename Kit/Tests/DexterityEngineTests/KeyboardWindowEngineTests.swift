import XCTest
import DexterityCore
@testable import DexterityEngine

/// What the Keyboard window (#149) relies on in the engine: Caps Lock as a remap to F19 with its rule on the real keyboard
/// module, and saves that fail leaving everything as it was. A fake tap and a fake hidutil: no real key, no real remap.
final class KeyboardWindowEngineTests: XCTestCase {
    private let boot = "6478DCB3-0000-4000-8000-000000000001"
    private let service = FakeHIDUtil.Service(registryID: "300000a01", vendorID: 0x46d, productID: 0xc33c, locationID: 0x100_0000)
    private let capsToF19 = HIDMappingEntry(HIDKeyRemap(fromUsage: 0x39, toUsage: 0x6E))
    private let f19 = KeyCombo(key: "keycode:80", modifiers: [])

    private var h: EngineHarness!
    private let tap = ArmedFakeKeyTap()
    private let hidutil = FakeHIDUtil()

    override func setUp() {
        super.setUp()
        hidutil.services = [service]
        let boot = self.boot
        let module = KeyboardModule(tap: tap, permissionsGranted: { true }, keyPosting: FakeKeyPoster(), secureInputIsOn: { false },
                                    now: KeyTest.now, watchInterval: 0.02, modifierFlags: { [] })
        h = EngineHarness(hidutil: hidutil, bootSession: { boot }, keyboardModule: module)
        hidutil.markerURL = h.store.hidRemapMarkerURL
        h.engine.start()
        for rule in rules() { XCTAssertEqual(h.engine.execute(.deleteRule(id: rule.id), from: .ui), .ok) }
    }

    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: h.store.modulesDirectory.path)
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private func rules() -> [Rule] {
        guard case .rules(let rules) = h.engine.execute(.listRules, from: .ui) else { return [] }
        return rules
    }

    private func sources() -> KeyRoleSources {
        var sources = KeyRoleSources(rules: rules())
        if case .keyRemaps(let state) = h.engine.execute(.listKeyRemaps, from: .ui) { sources.remaps = state.remaps }
        return sources
    }

    private func make(_ choice: KeyRoleChoice, for usage: UInt32, file: StaticString = #filePath, line: UInt = #line) {
        guard case .success(let steps) = KeyRoles.plan(for: usage, to: choice, in: sources()) else {
            return XCTFail("no plan", file: file, line: line)
        }
        for step in steps {
            switch step.write {
            case .upsertRule(let rule, let basedOn):
                XCTAssertEqual(h.engine.execute(.upsertRule(rule: rule, basedOn: basedOn), from: .ui), .ok, file: file, line: line)
            case .deleteRule(let id):
                XCTAssertEqual(h.engine.execute(.deleteRule(id: id), from: .ui), .ok, file: file, line: line)
            case .saveRemaps(let remaps):
                XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: remaps), from: .ui), .ok, file: file, line: line)
            }
        }
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5), file: file, line: line)
    }

    private func fires() -> Bool { tap.onKey?(f19) ?? false }

    func testCapsLockWithItsRuleThroughPauseADeletedRuleAndTheModuleStopping() {
        make(.action([.hideFrontApp]), for: 0x39)
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [capsToF19])
        XCTAssertTrue(fires())
        XCTAssertFalse(KeyRoles.capsLockDoesNothing(in: sources()))

        // Paused: the remap stays, nothing runs.
        XCTAssertEqual(h.engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [capsToF19])
        XCTAssertFalse(fires())
        XCTAssertEqual(h.engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertTrue(fires())

        // The rule deleted: Caps Lock is still on F19 and does nothing; "as usual" repairs it.
        XCTAssertEqual(h.engine.execute(.deleteRule(id: rules()[0].id), from: .ui), .ok)
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [capsToF19])
        XCTAssertFalse(fires())
        XCTAssertTrue(KeyRoles.capsLockDoesNothing(in: sources()))
        make(.asUsual, for: 0x39)
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [])

        // The module stopping clears the remap, and the rule stays for the next start.
        make(.language, for: 0x39)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [])
        XCTAssertEqual(rules().count, 1)
    }

    func testASwitchedOffRuleLeavesCapsLockDoingNothingAndReleasingItKeepsTheRule() {
        make(.language, for: 0x39)
        XCTAssertEqual(h.engine.execute(.setRuleEnabled(id: rules()[0].id, enabled: false), from: .ui), .ok)
        XCTAssertTrue(KeyRoles.capsLockDoesNothing(in: sources()))
        for step in KeyRoles.releaseCapsLock(in: sources()) {
            guard case .saveRemaps(let remaps) = step.write else { return XCTFail("only the remap is written") }
            XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: remaps), from: .ui), .ok)
        }
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [])
        XCTAssertEqual(rules().count, 1)
    }

    func testAModuleSettingsSaveThatFailsSaysSoAndKeepsWhatWasThere() throws {
        let remap = KeyRemap(fromUsage: 0x39, toUsage: 0x29)
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: [remap]), from: .ui), .ok)
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: h.store.modulesDirectory.path)

        var hyper = HyperSuperSettings()
        hyper.hyper.enabled = true
        hyper.hyper.key = .f13
        let layers = LayerSettings(layers: [Layer(key: "semicolon", remaps: [LayerRemap(from: "h", to: "left")])])
        let commands: [Command] = [.saveKeyRemaps(remaps: []), .saveHyperSuper(settings: hyper),
                                   .saveKeyPresses(settings: KeyPressSettings(tapHold: [TapHoldKey(key: "a", modifiers: [.ctrl])])),
                                   .saveLayers(settings: layers)]
        let armed = tap.isArmed
        for command in commands {
            guard case .failed = h.engine.execute(command, from: .ui) else { return XCTFail("\(command) was reported as done") }
        }
        XCTAssertTrue(h.engine.hidRemaps.waitUntilIdle(timeout: 5))
        XCTAssertEqual(sources().remaps, [remap])
        XCTAssertEqual(hidutil.mapping(of: service.registryID), [HIDMappingEntry(HIDKeyRemap(fromUsage: 0x39, toUsage: 0x29))])
        guard case .hyperSuper(let now) = h.engine.execute(.getHyperSuper, from: .ui) else { return XCTFail("no state") }
        XCTAssertEqual(now.settings, HyperSuperSettings())
        // What the engine holds is what it held: nothing was taken over before the file was written.
        guard case .keyPresses(let presses) = h.engine.execute(.getKeyPresses, from: .ui) else { return XCTFail("no state") }
        XCTAssertEqual(presses.settings, KeyPressSettings())
        guard case .layers(let held) = h.engine.execute(.getLayers, from: .ui) else { return XCTFail("no state") }
        XCTAssertEqual(held.settings, LayerSettings())
        XCTAssertEqual(tap.isArmed, armed)
        XCTAssertTrue(tap.isRunning, "the module still runs")
    }

    func testAModuleIsSwitchedOffForTheSessionEvenWhenThatCannotBeSaved() throws {
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: []), from: .ui), .ok)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: h.store.modulesDirectory.path)
        guard case .failed(let message) = h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui) else {
            return XCTFail("reported as saved")
        }
        XCTAssertTrue(message.contains("could not be saved"), message)
        XCTAssertFalse(tap.isRunning)
        XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
        XCTAssertFalse(tap.isRunning, "a reload switched it on again")
        // On needs the file.
        guard case .failed = h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true), from: .ui) else {
            return XCTFail("switched on without saving")
        }
        XCTAssertFalse(tap.isRunning)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: h.store.modulesDirectory.path)
        XCTAssertEqual(h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: true), from: .ui), .ok)
        XCTAssertTrue(tap.isRunning)
    }

    /// #129: once the switched-off state is in the file, the file decides again.
    func testASavedKeyboardSettingEndsTheSessionsOwnOff() throws {
        XCTAssertEqual(h.engine.execute(.saveKeyRemaps(remaps: []), from: .ui), .ok)
        let file = h.store.modulesDirectory.appendingPathComponent("keyboard.json")
        for command: Command in [.saveKeyRemaps(remaps: []), .saveHyperSuper(settings: HyperSuperSettings()),
                                 .saveKeyPresses(settings: KeyPressSettings()), .saveLayers(settings: LayerSettings())] {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: h.store.modulesDirectory.path)
            _ = h.engine.execute(.setModuleEnabled(moduleID: "keyboard", enabled: false), from: .ui)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: h.store.modulesDirectory.path)
            XCTAssertFalse(tap.isRunning, "off for this session")
            XCTAssertTrue(try JSONDecoder().decode(ModuleSettings.self, from: Data(contentsOf: file)).enabled, "not written")
            XCTAssertEqual(h.engine.execute(command, from: .ui), .ok)
            var written = try JSONDecoder().decode(ModuleSettings.self, from: Data(contentsOf: file))
            XCTAssertFalse(written.enabled)
            written.enabled = true
            try JSONEncoder().encode(written).write(to: file)
            XCTAssertEqual(h.engine.execute(.reloadConfig, from: .ui), .ok)
            XCTAssertTrue(tap.isRunning, "\(command)")
        }
    }

    /// One failed write of the rules costs none of their backups.
    func testAFailedWritePrunesNoBackup() throws {
        let backups = h.store.root.appendingPathComponent("backups")
        for n in 1...40 {
            try "old".write(to: backups.appendingPathComponent(String(format: "default-20200101-000000-%03d.json", n)), atomically: true, encoding: .utf8)
        }
        let before = try FileManager.default.contentsOfDirectory(atPath: backups.path).sorted()
        let folder = h.store.ruleFileURL("default").deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        // A new name for the copy this write makes, or it could not be told from an older one.
        h.clock.advance(5)
        let rule = Rule(name: "", trigger: .modifierTap(key: .rightCommand), actions: [.hideFrontApp])
        guard case .failed = h.engine.execute(.upsertRule(rule: rule), from: .ui) else { return XCTFail("saved") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backups.path).sorted(), before)
    }
}

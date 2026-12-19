import XCTest
@testable import DexterityCore
@testable import DexterityEngine

/// Own drawn shapes in the engine (ADR-0046, step 2): shapes.json in a temp folder, the commands that are the only way to
/// write it, and every way a recording of a drawing ends.
final class OwnShapeEngineTests: XCTestCase {
    private var h: EngineHarness!
    private var engine: Engine { h.engine }
    private let fm = FileManager.default
    private var events: [ShapeRecordingEvent] = []

    override func setUp() {
        super.setUp()
        h = EngineHarness()
        events = []
        engine.onShapeRecording = { [unowned self] in self.events.append($0) }
        engine.start()
        engine.frontApp.bundleID.set("test.front")
    }

    override func tearDown() {
        h.tearDown()
        h = nil
        super.tearDown()
    }

    private var shapesURL: URL { h.store.shapesURL }
    private var context: ModuleContext { h.trackpad.context! }

    /// A shape of one's own: the corners of a U drawn with a tremor (the engine only stores and validates it).
    static func make(_ name: String) -> OwnShape {
        let corners = [ShapePoint(x: 0, y: 1), ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0), ShapePoint(x: 1, y: 1)]
        var polyline: [ShapePoint] = []
        for index in 0..<63 {
            let along = Double(index) / 63 * 3
            let leg = min(2, Int(along))
            let t = along - Double(leg)
            let a = corners[leg]
            let b = corners[leg + 1]
            polyline.append(ShapePoint(x: a.x + (b.x - a.x) * t + 0.004 * sin(Double(index)), y: a.y + (b.y - a.y) * t))
        }
        polyline.append(corners[3])
        let sample = OwnShape.sample(from: polyline) ?? []
        return OwnShape(name: name, onlyAsDrawn: false, samples: [sample])
    }

    private func shape(_ name: String = "Hook") -> OwnShape {
        Self.make(name)
    }

    private func list() -> ShapeList? {
        if case .shapes(let list) = engine.execute(.listShapes, from: .ui) { return list }
        return nil
    }

    private func waitForMain() {
        let done = expectation(description: "main queue")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    // MARK: - The file

    func testNoFileIsMadeUntilTheFirstSave() {
        XCTAssertFalse(fm.fileExists(atPath: shapesURL.path))
        XCTAssertEqual(list()?.library, .readyMade)
        XCTAssertEqual(engine.execute(.saveShape(shape: shape()), from: .ui), .ok)
        XCTAssertTrue(fm.fileExists(atPath: shapesURL.path))
        XCTAssertEqual(list()?.library.own.count, 1)
    }

    func testASaveKeepsABackupOfTheFileBeforeIt() throws {
        XCTAssertEqual(engine.execute(.saveShape(shape: shape("One")), from: .ui), .ok)
        h.clock.advance(5)
        XCTAssertEqual(engine.execute(.saveShape(shape: shape("Two")), from: .ui), .ok)
        let backups = try fm.contentsOfDirectory(atPath: h.store.backupsDirectory.path).filter { $0.hasPrefix("shapes-") }
        XCTAssertFalse(backups.isEmpty, "the file as it was is kept before it is written over")
    }

    func testASavedShapeChangesWhatTheModuleKnowsAndTheRevision() {
        let before = engine.status.shapesRevision
        let one = shape()
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.shapeHistory.last?.own, [one])
        XCTAssertNotEqual(engine.status.shapesRevision, before)
        // The same shape again changes nothing for the module.
        let count = h.trackpad.shapeHistory.count
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
        XCTAssertEqual(h.trackpad.shapeHistory.count, count)
    }

    func testDeletingAShapeKeepsTheRulesThatUseItAndTheyNeverRun() {
        let one = shape()
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
        let way = ShapeWay(fingers: 1, keys: [.ctrl, .opt])
        let rule = Rule(name: "Hide", trigger: .shape(one.id, way: way), actions: [.hideFrontApp])
        XCTAssertEqual(engine.execute(.upsertRule(rule: rule), from: .ui), .ok)
        XCTAssertEqual(context.fireExplained(.shape(one.id, way: way)), Fired(accepted: true, outcome: .ran(rule: "Hide")))
        XCTAssertEqual(engine.execute(.deleteShape(id: one.id), from: .ui), .ok)
        XCTAssertEqual(list()?.library, .readyMade)
        if case .rules(let rules) = engine.execute(.listRules, from: .ui) { XCTAssertTrue(rules.contains { $0.name == "Hide" }, "the rule stays") } else { XCTFail() }
        guard case .failed = engine.execute(.deleteShape(id: one.id), from: .ui) else { return XCTFail() }
    }

    func testAnInvalidShapeIsRefusedAndNothingIsWritten() {
        var bad = shape()
        bad.name = "  "
        guard case .failed = engine.execute(.saveShape(shape: bad), from: .ui) else { return XCTFail() }
        bad = shape()
        bad.samples = []
        guard case .failed = engine.execute(.saveShape(shape: bad), from: .ui) else { return XCTFail() }
        bad = shape()
        bad.id = "circle"
        guard case .failed = engine.execute(.saveShape(shape: bad), from: .ui) else { return XCTFail() }
        XCTAssertFalse(fm.fileExists(atPath: shapesURL.path))
    }

    func testAnEditedShapeReplacesItAndTheCapIsTwentyFourNewOnes() {
        var one = shape("Old")
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
        one.name = "New"
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
        XCTAssertEqual(list()?.library.own.map(\.name), ["New"])
        for index in 1..<ShapeLibrary.maxOwnShapes {
            XCTAssertEqual(engine.execute(.saveShape(shape: shape("S\(index)")), from: .ui), .ok)
        }
        XCTAssertEqual(list()?.library.own.count, ShapeLibrary.maxOwnShapes)
        guard case .failed = engine.execute(.saveShape(shape: shape("Too many")), from: .ui) else { return XCTFail() }
        // Changing one that exists is still fine at the cap.
        one.name = "Newer"
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
    }

    func testShapeCommandsComeFromTheUIOnly() {
        let one = shape()
        for transport in [Transport.url, .cli, .http, .mcp] {
            for command in [Command.saveShape(shape: one), .deleteShape(id: one.id), .startShapeRecording, .cancelShapeRecording, .listShapes] {
                guard case .denied = engine.execute(command, from: transport) else { return XCTFail("\(command) from \(transport)") }
            }
        }
        XCTAssertFalse(fm.fileExists(atPath: shapesURL.path))
    }

    func testAnOutsideEditIsNotWrittenOver() throws {
        XCTAssertEqual(engine.execute(.saveShape(shape: shape("Mine")), from: .ui), .ok)
        h.clock.advance(5)
        let other = ShapeFile(shapes: [shape("Outside")])
        try Data(try JSONEncoder().encode(other)).write(to: shapesURL, options: .atomic)
        guard case .failed = engine.execute(.saveShape(shape: shape("Late")), from: .ui) else { return XCTFail("the file changed under the list") }
        XCTAssertEqual(list()?.library.own.map(\.name), ["Outside"], "the list now shows the file as it is")
        XCTAssertEqual(engine.execute(.saveShape(shape: shape("Next")), from: .ui), .ok)
        XCTAssertEqual(Set(list()?.library.own.map(\.name) ?? []), ["Outside", "Next"])
    }

    /// The watcher picks up a shapes.json somebody else wrote (a text editor, an agent), the file being new to the folder.
    func testAnOutsideEditOfTheFileIsPickedUpByTheWatcher() throws {
        XCTAssertEqual(list()?.library, .readyMade)
        let before = engine.status.shapesRevision
        h.clock.advance(5)
        try Data(try JSONEncoder().encode(ShapeFile(shapes: [shape("Written outside")]))).write(to: shapesURL, options: .atomic)
        let deadline = Date().addingTimeInterval(5)
        while engine.status.shapesRevision == before, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNotEqual(engine.status.shapesRevision, before, "the watcher reloaded")
        XCTAssertEqual(list()?.library.own.map(\.name), ["Written outside"])
        XCTAssertEqual(h.trackpad.shapeHistory.last?.own.map(\.name), ["Written outside"])
    }

    func testAShapeThatCannotBeReadIsKeptWhenAnotherIsSaved() throws {
        let broken = #"{"id":"nope","name":"Odd","samples":[],"future":{"a":1}}"#
        let good = String(decoding: try JSONEncoder().encode(shape("Good")), as: UTF8.self)
        try writeText(#"{"schemaVersion":1,"shapes":[\#(good),\#(broken)]}"#, to: shapesURL)
        let root = h.root
        h.engine.stop()
        let again = EngineHarness(root: root)
        defer { again.engine.stop() }
        again.engine.start()
        guard case .shapes(let loaded) = again.engine.execute(.listShapes, from: .ui) else { return XCTFail() }
        XCTAssertEqual(loaded.library.own.map(\.name), ["Good"])
        XCTAssertEqual(loaded.unreadable, 1)
        XCTAssertEqual(again.engine.execute(.saveShape(shape: shape("More")), from: .ui), .ok)
        let text = try String(contentsOf: again.store.shapesURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"future\""), "the shape it could not read is written back unchanged")
        XCTAssertTrue(text.contains("More"))
    }

    func testABrokenFileIsMovedAsideAndANewOneIsNotMadeAtOnce() throws {
        let root = h.root
        h.engine.stop()
        try writeText("{ not json", to: root.appendingPathComponent("shapes.json"))
        let again = EngineHarness(root: root)
        defer { again.engine.stop() }
        again.engine.start()
        XCTAssertFalse(fm.fileExists(atPath: again.store.shapesURL.path))
        let moved = try fm.contentsOfDirectory(atPath: again.store.backupsDirectory.path).filter { $0.hasSuffix("shapes.json") }
        XCTAssertEqual(moved.count, 1)
        guard case .shapes(let loaded) = again.engine.execute(.listShapes, from: .ui) else { return XCTFail() }
        XCTAssertEqual(loaded.library, .readyMade)
    }

    func testAFileOverTheSizeCapIsRefusedUnread() throws {
        let root = h.root
        h.engine.stop()
        let url = root.appendingPathComponent("shapes.json")
        try writeText(#"{"shapes":[]}"#, to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ConfigFolderStore.maxFileSize + 1))
        try handle.close()
        let again = EngineHarness(root: root)
        defer { again.engine.stop() }
        again.engine.start()
        XCTAssertFalse(fm.fileExists(atPath: url.path), "moved to backups, not read")
        guard case .shapes(let loaded) = again.engine.execute(.listShapes, from: .ui) else { return XCTFail() }
        XCTAssertEqual(loaded.library, .readyMade)
    }

    func testMoreThanTwentyFourInTheFileAreKeptAndReportedAsUnused() throws {
        let file = ShapeFile(shapes: (0..<26).map { shape("S\($0)") })
        let root = h.root
        h.engine.stop()
        try Data(try JSONEncoder().encode(file)).write(to: root.appendingPathComponent("shapes.json"))
        let again = EngineHarness(root: root)
        defer { again.engine.stop() }
        again.engine.start()
        guard case .shapes(let loaded) = again.engine.execute(.listShapes, from: .ui) else { return XCTFail() }
        XCTAssertEqual(loaded.library.own.count, ShapeLibrary.maxOwnShapes)
        XCTAssertEqual(loaded.unused, 2)
    }

    // MARK: - Recording a drawing

    private var heldBack: Bool {
        context.fireExplained(.trackpadTap(fingers: 4)).accepted == false
    }

    private func hideRule() {
        XCTAssertEqual(engine.execute(.upsertRule(rule: Rule(name: "Hide", trigger: .trackpadTap(fingers: 4), actions: [.hideFrontApp])), from: .ui), .ok)
    }

    private func assertEnded(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(events, [.ended], "\(label): reported once", file: file, line: line)
        XCTAssertFalse(h.trackpad.shapeRecording, "\(label): the module records no more", file: file, line: line)
        XCTAssertFalse(heldBack, "\(label): the rules run again", file: file, line: line)
        XCTAssertFalse(engine.status.paused, label, file: file, line: line)
        events = []
    }

    func testRecordingHoldsTheRulesBackWithoutTheUsersPauseAndCancelGivesThemBack() {
        hideRule()
        XCTAssertFalse(heldBack)
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertTrue(h.trackpad.shapeRecording)
        XCTAssertTrue(heldBack)
        XCTAssertFalse(engine.status.paused, "the menu shows only the user's own Pause")
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        assertEnded("cancel")
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        XCTAssertEqual(events, [], "nothing to end: nothing reported")
    }

    func testASavedShapeEndsTheRecordingThatMadeIt() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertEqual(engine.execute(.saveShape(shape: shape()), from: .ui), .ok)
        assertEnded("save")
    }

    func testAFailedSaveKeepsRecording() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        var bad = shape()
        bad.samples = []
        guard case .failed = engine.execute(.saveShape(shape: bad), from: .ui) else { return XCTFail() }
        XCTAssertTrue(h.trackpad.shapeRecording)
        XCTAssertEqual(events, [])
    }

    func testPauseEndsTheRecordingAndTheUsersPauseStays() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertEqual(engine.execute(.setPaused(paused: true), from: .ui), .ok)
        XCTAssertEqual(events, [.ended])
        XCTAssertFalse(h.trackpad.shapeRecording)
        XCTAssertTrue(engine.status.paused)
        XCTAssertTrue(heldBack, "the user's Pause is still on")
        XCTAssertEqual(engine.execute(.setPaused(paused: false), from: .ui), .ok)
        XCTAssertFalse(heldBack)
    }

    func testSleepDisplaySleepAndSessionSwitchEndTheRecording() {
        hideRule()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok, name.rawValue)
            NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
            waitForMain()
            XCTAssertEqual(events.last, .ended, name.rawValue)
            XCTAssertFalse(h.trackpad.shapeRecording, name.rawValue)
            events = []
            let wake = [NSWorkspace.willSleepNotification: NSWorkspace.didWakeNotification,
                        NSWorkspace.screensDidSleepNotification: NSWorkspace.screensDidWakeNotification,
                        NSWorkspace.sessionDidResignActiveNotification: NSWorkspace.sessionDidBecomeActiveNotification][name]!
            NSWorkspace.shared.notificationCenter.post(name: wake, object: nil)
            waitForMain()
        }
        XCTAssertFalse(heldBack)
    }

    func testQuitEndsTheRecording() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        engine.stop()
        XCTAssertEqual(events, [.ended])
        XCTAssertFalse(h.trackpad.shapeRecording)
    }

    func testTheTrackpadModuleStoppingEndsTheRecording() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertEqual(engine.execute(.setModuleEnabled(moduleID: "trackpad", enabled: false), from: .ui), .ok)
        XCTAssertEqual(events, [.ended])
        XCTAssertFalse(h.trackpad.shapeRecording)
        // And it cannot begin while the module is off.
        guard case .failed = engine.execute(.startShapeRecording, from: .ui) else { return XCTFail() }
        XCTAssertEqual(events, [.ended])
        XCTAssertFalse(h.trackpad.shapeRecording)
    }

    func testRecordingATriggerTakesTheRecordingOfADrawingOver() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertEqual(engine.execute(.startTriggerRecording, from: .ui), .ok)
        XCTAssertEqual(events, [.ended])
        XCTAssertFalse(h.trackpad.shapeRecording)
        engine.execute(.cancelTriggerRecording, from: .ui)
    }

    func testStartingAgainRestartsCleanly() {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        XCTAssertEqual(events, [.ended], "the first ended, the second goes on")
        XCTAssertTrue(h.trackpad.shapeRecording)
        XCTAssertTrue(heldBack)
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        XCTAssertFalse(heldBack)
    }

    func testDrawingsAndRejectionsReachTheEditorOnlyWhileRecording() throws {
        let sample = Self.make("x").samples[0]
        let miss = GestureMiss.shapeTooShort(length: 2, needed: 8, inMillimetres: true)
        context.shapeRecorded(.drawn(sample), number: 1)
        waitForMain()
        XCTAssertEqual(events, [], "not recording: nothing is passed on")
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        let number = try XCTUnwrap(h.trackpad.shapeRecordingNumber)
        context.shapeRecorded(.drawn(sample), number: number)
        context.shapeRecorded(.rejected(miss), number: number)
        waitForMain()
        XCTAssertEqual(events, [.drawn(sample), .rejected(miss)])
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        events = []
        context.shapeRecorded(.drawn(sample), number: number)
        waitForMain()
        XCTAssertEqual(events, [], "a drawing that arrives after the end is nothing")
    }

    func testAReloadKeepsRecordingWhenTheModuleStillRuns() throws {
        hideRule()
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        h.clock.advance(5)
        try writeText(#"{"showHUD": false}"#, to: h.store.configURL)
        engine.execute(.reloadConfig, from: .ui)
        XCTAssertTrue(heldBack, "rules stay held while a drawing is recorded")
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        XCTAssertFalse(heldBack)
    }

    /// A result of a recording that ended, still on its way to main, is never taken for one of the next recording.
    func testAResultOfAnEndedRecordingIsDroppedByTheNextOne() throws {
        let sample = Self.make("x").samples[0]
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        let first = try XCTUnwrap(h.trackpad.shapeRecordingNumber)
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        events = []
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        let second = try XCTUnwrap(h.trackpad.shapeRecordingNumber)
        XCTAssertNotEqual(first, second)
        context.shapeRecorded(.drawn(sample), number: first)
        context.shapeLive(ShapeLive(points: sample, width: 1, height: 1), number: first)
        waitForMain()
        XCTAssertEqual(events, [], "from the recording that ended")
        context.shapeRecorded(.drawn(sample), number: second)
        waitForMain()
        XCTAssertEqual(events, [.drawn(sample)])
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
    }

    func testTheLiveDrawingReachesTheEditorNewestOnlyAndOnlyWhileRecording() throws {
        let live = ShapeLive(points: Self.make("x").samples[0], width: 160, height: 115)
        context.shapeLive(live, number: 1)
        waitForMain()
        XCTAssertEqual(events, [], "no recording")
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        let number = try XCTUnwrap(h.trackpad.shapeRecordingNumber)
        for _ in 0..<5 { context.shapeLive(live, number: number) }
        context.shapeLive(nil, number: number)
        let deadline = Date().addingTimeInterval(2)
        while events.isEmpty, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        waitForMain()
        XCTAssertEqual(events.last, .live(nil), "the newest one wins")
        XCTAssertLessThan(events.count, 6, "not every post is delivered")
        // Ended: what was on its way is dropped.
        events = []
        context.shapeLive(live, number: number)
        XCTAssertEqual(engine.execute(.cancelShapeRecording, from: .ui), .ok)
        waitForMain()
        XCTAssertEqual(events, [.ended], "nothing of the drawing is delivered after the end")
    }

    /// An outside edit that changes only what cannot be read still moves the revision, so the editor's counts follow.
    func testAnEditOfOnlyTheUnreadableShapesMovesTheRevisionButNotTheModule() throws {
        let good = String(decoding: try JSONEncoder().encode(shape("Good")), as: UTF8.self)
        try writeText(#"{"shapes":[\#(good)]}"#, to: shapesURL)
        h.clock.advance(5)
        engine.execute(.reloadConfig, from: .ui)
        let first = engine.status.shapesRevision
        let told = h.trackpad.shapeHistory.count
        XCTAssertEqual(list()?.unreadable, 0)
        try writeText(#"{"shapes":[\#(good),{"id":"nope","name":"Odd"}]}"#, to: shapesURL)
        h.clock.advance(5)
        engine.execute(.reloadConfig, from: .ui)
        XCTAssertNotEqual(engine.status.shapesRevision, first)
        XCTAssertEqual(h.trackpad.shapeHistory.count, told, "the library did not change")
        XCTAssertEqual(list()?.unreadable, 1)
        // And the same text again changes nothing.
        let second = engine.status.shapesRevision
        engine.execute(.reloadConfig, from: .ui)
        XCTAssertEqual(engine.status.shapesRevision, second)
        // More than 24: the count of those not used moves the revision too.
        let many = (0..<26).map { String(decoding: try! JSONEncoder().encode(shape("S\($0)")), as: UTF8.self) }.joined(separator: ",")
        try writeText(#"{"shapes":[\#(many)]}"#, to: shapesURL)
        h.clock.advance(5)
        engine.execute(.reloadConfig, from: .ui)
        XCTAssertEqual(list()?.unused, 2)
        let beforeUnused = engine.status.shapesRevision
        let fewer = (0..<25).map { String(decoding: try! JSONEncoder().encode(shape("S\($0)")), as: UTF8.self) }.joined(separator: ",")
        try writeText(#"{"shapes":[\#(fewer)]}"#, to: shapesURL)
        h.clock.advance(5)
        engine.execute(.reloadConfig, from: .ui)
        XCTAssertEqual(list()?.unused, 1)
        XCTAssertNotEqual(engine.status.shapesRevision, beforeUnused)
    }

    /// A shapes.json of a newer schema is read as it is, rule by rule, and its version written back unchanged, as the
    /// other config files are.
    func testANewerSchemaVersionIsReadAsIsAndKept() throws {
        let good = String(decoding: try JSONEncoder().encode(shape("Good")), as: UTF8.self)
        try writeText(#"{"schemaVersion":9,"shapes":[\#(good),{"id":"nope","name":"Future","samples":[],"newKey":1}]}"#, to: shapesURL)
        let root = h.root
        h.engine.stop()
        let again = EngineHarness(root: root)
        defer { again.engine.stop() }
        again.engine.start()
        XCTAssertEqual(again.engine.shapeFile.schemaVersion, 9)
        XCTAssertEqual(again.engine.shapeFile.shapes.count, 1)
        XCTAssertEqual(again.engine.status.configError, nil)
        XCTAssertEqual(again.engine.execute(.saveShape(shape: shape("More")), from: .ui), .ok)
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: again.store.shapesURL)) as? [String: Any]
        XCTAssertEqual(saved?["schemaVersion"] as? Int, 9)
        let text = try String(contentsOf: again.store.shapesURL, encoding: .utf8)
        XCTAssertTrue(text.contains("newKey"), "what it cannot read is written back as it was")
    }

    // MARK: - Privacy

    /// ADR-0015: a problem report names no shape and holds no point of a drawing; neither does a command summary or the status.
    func testNoShapeNameOrPointReachesAReportASummaryOrTheStatus() throws {
        let secret = "Zebra-Diary-Secret"
        let one = shape(secret)
        XCTAssertEqual(engine.execute(.saveShape(shape: one), from: .ui), .ok)
        XCTAssertEqual(engine.execute(.startShapeRecording, from: .ui), .ok)
        var everything = [Command.saveShape(shape: one), .deleteShape(id: one.id), .startShapeRecording].map(\.summary)
        everything.append(String(describing: engine.status))
        let report = ProblemReport.make(system: SystemInfo(), modules: ["trackpad"], crashLog: nil)
        let draft = report.issue(whatHappened: "")
        everything += [draft.title, draft.body, draft.url.absoluteString.removingPercentEncoding ?? "",
                       String(decoding: try JSONEncoder().encode(report), as: UTF8.self)]
        for text in everything {
            XCTAssertFalse(text.contains(secret), text)
            XCTAssertFalse(text.contains(one.id), text)
            XCTAssertFalse(text.contains("samples"), text)
        }
        engine.execute(.cancelShapeRecording, from: .ui)
    }
}

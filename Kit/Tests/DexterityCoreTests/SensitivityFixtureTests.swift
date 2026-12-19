import XCTest
@testable import DexterityCore

/// The sensitivity steps against every real recording (#62, ADR-0047): at the middle step everything is as it was; at
/// every other step, one kind at a time and all together, a recording that fires nothing today fires nothing, and the
/// two resting hands that fire a 5-finger hold keep exactly that status. A factor that breaks this is smaller for its
/// kind (`SensitivityFactors`); no recording is exempted.
final class SensitivityFixtureTests: XCTestCase {
    private struct Recorded {
        let name: String
        let recording: TouchRecording
        var expected: Trigger? { recording.header.expected }
    }

    private func fixtures() throws -> [Recorded] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("touches")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".jsonl") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(files.count, 200)
        return try files.map { Recorded(name: $0.lastPathComponent, recording: try TouchRecording.decode(String(contentsOf: $0, encoding: .utf8))) }
    }

    private static let devices: [TouchDevice?] = [nil, RestTests.magicTrackpad, RestTests.builtIn]

    private func tagged(_ recording: TouchRecording, as device: TouchDevice?) -> TouchRecording {
        guard let device else { return recording }
        var copy = recording
        copy.header.devices = [device]
        copy.frames = copy.frames.map { var f = $0; f.device = device.id; return f }
        return copy
    }

    /// As if recorded live: every finger touching, no button down.
    private func live(_ recording: TouchRecording) -> TouchRecording {
        var copy = recording
        copy.frames = copy.frames.map { frame in
            var f = frame
            f.touches = f.touches.map { var t = $0; t.phase = t.phase ?? .touching; return t }
            if !f.touches.isEmpty { f.pressed = f.pressed ?? false }
            return f
        }
        return copy
    }

    /// Everything the recording has a rule for in a real setup, but the continuous gestures: the usual 3-5 finger triggers
    /// of its kind, 1-2 finger and double taps, edge swipes, diagonals, rotations, 2-finger pinches, holds, taps beside
    /// resting fingers, every shape.
    static func discrete(for expected: Trigger?) -> Set<Trigger> {
        let precision: TapZone.Precision = expected?.tapZone?.precision ?? .none
        var all = TouchRecordingTests.broadTriggers(zonePrecision: precision, own: expected)
        all.formUnion(TouchRecordingTests.smallAndDoubleTaps(zonePrecision: precision))
        all.formUnion(Set(TrackpadEdge.allCases.map { Trigger.trackpadEdgeSlide(edge: $0) }))
        all.formUnion(Set(SwipeEdge.allCases.map { Trigger.trackpadEdgeSwipe(edge: $0) }))
        for n in 3...5 { for d in SwipeDirection.diagonals { all.insert(.trackpadSwipe(fingers: n, direction: d)) } }
        for n in 2...5 { for d in RotateDirection.allCases { all.insert(.trackpadRotate(fingers: n, direction: d)) } }
        for d in PinchDirection.allCases { all.insert(.trackpadPinch(fingers: 2, direction: d)) }
        all.formUnion(Set((2...5).map { Trigger.trackpadHold(fingers: $0) }))
        all.formUnion(RestTests.tipTaps)
        all.formUnion(ShapeFixtureTests.everyShapeWithFingers)
        return all
    }

    /// ... and the slides, turns and spreads on top: they begin where a swipe, a rotation or a pinch would fire.
    static func withContinuous(for expected: Trigger?) -> Set<Trigger> {
        var all = discrete(for: expected)
        for n in 3...5 { for axis in SlideAxis.allCases { all.insert(.trackpadSlide(fingers: n, axis: axis)) } }
        for n in 2...5 { all.insert(.trackpadTurn(fingers: n)); all.insert(.trackpadSpread(fingers: n)) }
        return all
    }

    /// One replay: what a recording fired, for a settings value, an armed set and a device. Slides, turns and spreads are
    /// accepted; their beginning counts as fired.
    private func fired(_ recording: TouchRecording, _ armed: Set<Trigger>, _ settings: GestureSettings) -> [Trigger] {
        recording.replay(activeTriggers: armed, settings: settings)
    }

    /// The replays one recording goes through at one step: with the discrete set as recorded and as if live on each device
    /// size, and with the continuous ones too.
    private func replays(_ item: Recorded, _ settings: GestureSettings) -> [(label: String, fired: [Trigger])] {
        let discrete = Self.discrete(for: item.expected)
        let continuous = Self.withContinuous(for: item.expected)
        var list: [(String, [Trigger])] = [("recorded", fired(item.recording, discrete, settings))]
        let liveRecording = live(item.recording)
        for device in Self.devices where device == nil || !TouchRecordingTests.onlyOnItsOwnDevice.contains(item.name) {
            let label = device.map { "\($0.kind)" } ?? "unknown device"
            let replay = tagged(liveRecording, as: device)
            list.append(("live, \(label)", fired(replay, discrete, settings)))
            list.append(("live, \(label), continuous", fired(replay, continuous, settings)))
        }
        return list
    }

    private static func settings(_ sensitivity: GestureSensitivity) -> GestureSettings {
        var s = GestureSettings()
        s.sensitivity = sensitivity
        return s
    }

    /// The sensitivities tried: one kind at a time at each step, and all kinds together.
    static let tries: [(label: String, sensitivity: GestureSensitivity)] = {
        var list: [(String, GestureSensitivity)] = []
        for kind in SensitivityKind.allCases {
            for step in [-2, -1, 1, 2] {
                var s = GestureSensitivity()
                s[kind] = step
                list.append(("\(kind.rawValue) \(step)", s))
            }
        }
        for step in [-2, -1, 1, 2] {
            var s = GestureSensitivity()
            for kind in SensitivityKind.allCases { s[kind] = step }
            list.append(("all \(step)", s))
        }
        return list
    }()

    private func check(_ tries: [(label: String, sensitivity: GestureSensitivity)]) throws {
        let items = try fixtures()
        let normal = Dictionary(uniqueKeysWithValues: items.map { ($0.name, replays($0, GestureSettings())) })
        var problems: [String] = []
        for attempt in tries {
            let settings = Self.settings(attempt.sensitivity)
            for item in items {
                let base = normal[item.name] ?? []
                let now = replays(item, settings)
                for (index, entry) in now.enumerated() {
                    let before = base[index].fired
                    var fine: Bool
                    if item.expected == nil || before.isEmpty {
                        // Noise, or something that fires nothing today: exactly what it does today.
                        fine = entry.fired == before
                    } else {
                        // A real gesture may stop being recognized at a step, but never becomes another one.
                        fine = entry.fired == before || entry.fired.isEmpty
                    }
                    if !fine {
                        problems.append("\(attempt.label): \(item.name) (\(entry.label)) fires \(entry.fired.map(\.title)), today \(before.map(\.title))")
                    }
                }
            }
        }
        for line in problems { print("PROBLEM " + line) }
        XCTAssertTrue(problems.isEmpty, "\(problems.count) replays changed; the first: \(problems.first ?? "")")
    }

    func testTheMiddleStepIsToday() throws {
        for item in try fixtures() {
            let raw = GestureSettings()
            XCTAssertEqual(raw.effective, raw)
            XCTAssertEqual(Self.settings(GestureSensitivity()).effective, raw)
            XCTAssertEqual(replays(item, raw).map(\.fired), replays(item, Self.settings(GestureSensitivity())).map(\.fired), item.name)
        }
    }

    func testTapsAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("taps ") }) }
    func testSwipesAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("swipes ") }) }
    func testPinchesAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("pinches ") }) }
    func testRotationsAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("rotations ") }) }
    func testHoldsAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("holds ") }) }
    func testFollowingAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("following ") }) }
    func testShapesAtEveryStep() throws { try check(Self.tries.filter { $0.label.hasPrefix("shapes ") }) }
    func testAllKindsTogether() throws { try check(Self.tries.filter { $0.label.hasPrefix("all ") }) }

    /// The two resting hands of ADR-0043 stay a 5-finger hold at every step, with every hold armed.
    func testTheRestingHandsKeepTheirStatusAtEveryStep() throws {
        let items = try fixtures().filter { RestTests.restingHandsThatAreAFiveFingerHold.contains($0.name) }
        XCTAssertEqual(items.count, 2)
        for attempt in Self.tries {
            for item in items {
                let armed = Self.discrete(for: nil)
                XCTAssertEqual(fired(item.recording, armed, Self.settings(attempt.sensitivity)), [.trackpadHold(fingers: 5)],
                               "\(item.name) at \(attempt.label)")
            }
        }
    }

    // MARK: - The table of the report

    /// The kind whose step moves a recording's gesture.
    private static func kind(of trigger: Trigger) -> SensitivityKind? {
        switch trigger {
        case .trackpadTap, .trackpadDoubleTap: return .taps
        case .trackpadSwipe, .trackpadEdgeSwipe: return .swipes
        case .trackpadPinch: return .pinches
        case .trackpadRotate: return .rotations
        case .trackpadHold: return .holds
        default: return nil
        }
    }

    /// How many real gestures of each kind are recognized at each step of their kind (the others at 0), and with every kind
    /// at -2 and at +2: every real recording that is a gesture, replayed as if live with its own family armed. Printed for
    /// the report; a step that stops recognizing a real gesture is allowed (the limit is what noise allows), a middle step that
    /// does not is a bug.
    func testRecognitionAtEveryStep() throws {
        let items = try fixtures().filter { $0.expected != nil }
        func group(_ item: Recorded) -> String {
            var base = item.name.replacingOccurrences(of: ".dexterity-touches.jsonl", with: "")
            while let last = base.last, last.isNumber || last == "-" { base.removeLast() }
            return base
        }
        func recognized(_ members: [Recorded], _ sensitivity: GestureSensitivity) -> Int {
            let settings = Self.settings(sensitivity)
            return members.filter { item in
                fired(live(item.recording), Self.discrete(for: item.expected), settings) == [item.expected!]
            }.count
        }
        var lines = ["gesture | recordings | -2 | -1 | 0 | +1 | +2 | all -2 | all +2"]
        for (name, members) in Dictionary(grouping: items, by: group).sorted(by: { $0.key < $1.key }) {
            guard let kind = members.first?.expected.flatMap(Self.kind(of:)) else { continue }
            var cells: [String] = []
            for step in [-2, -1, 0, 1, 2] {
                var sensitivity = GestureSensitivity()
                sensitivity[kind] = step
                cells.append("\(recognized(members, sensitivity))")
            }
            for step in [-2, 2] {
                var sensitivity = GestureSensitivity()
                for each in SensitivityKind.allCases { sensitivity[each] = step }
                cells.append("\(recognized(members, sensitivity))")
            }
            let middle = Int(cells[2]) ?? 0
            XCTAssertEqual(middle, members.count, "\(name) at the middle step")
            lines.append("\(name) (\(kind.rawValue)) | \(members.count) | " + cells.joined(separator: " | "))
        }
        print("RECOGNITION TABLE\n" + lines.joined(separator: "\n"))
    }

    // MARK: - The scan that set the factors (not run by default)

    /// Finds, for each kind and step alone, the factor nearest to the target that breaks no recording.
    func testScanFactors() throws {
        guard ProcessInfo.processInfo.environment["DEX_SCAN"] != nil else { return }
        let items = try fixtures()
        let normal = Dictionary(uniqueKeysWithValues: items.map { ($0.name, replays($0, GestureSettings()).map(\.fired)) })
        func clean(_ settings: GestureSettings) -> Bool {
            for item in items {
                let base = normal[item.name] ?? []
                let now = replays(item, settings).map(\.fired)
                for index in now.indices {
                    let before = base[index]
                    if item.expected == nil || before.isEmpty {
                        if now[index] != before { return false }
                    } else if now[index] != before && !now[index].isEmpty { return false }
                }
            }
            return true
        }
        func neutral(_ kind: SensitivityKind) -> Double { kind == .shapes ? 0 : 1 }
        func settings(_ kind: SensitivityKind, _ step: Int, _ factor: Double, many: Bool) -> GestureSettings {
            var s = GestureSettings()
            s.sensitivity[kind] = step
            let own: (SensitivityKind, Int) -> Double = { k, _ in k == kind ? factor : neutral(k) }
            let none: (SensitivityKind, Int) -> Double = { k, _ in neutral(k) }
            return s.applying(many ? none : own, many: many ? own : none).withNormalSensitivity
        }
        // "pinchesMany": the factor for three to five fingers, "pinches": for two (and for every other kind).
        let names = (ProcessInfo.processInfo.environment["DEX_SCAN"] ?? "").split(separator: ",").map(String.init)
        for name in names {
            let many = name.hasSuffix("Many")
            guard let kind = SensitivityKind(rawValue: many ? String(name.dropLast(4)) : name) else { continue }
            for step in [1, 2, -1, -2] {
                let target = SensitivityFactors.value(kind, step, manyFingers: many)
                let aim = ProcessInfo.processInfo.environment["DEX_AIM"].flatMap(Double.init)
                let goal = (step > 0 ? aim : nil) ?? target
                var near = neutral(kind)    // clean
                var far = goal      // maybe
                if clean(settings(kind, step, far, many: many)) { near = far } else {
                    for _ in 0..<7 {
                        let mid = (near + far) / 2
                        if clean(settings(kind, step, mid, many: many)) { near = mid } else { far = mid }
                    }
                }
                print("SCAN \(name) \(step) target \(goal) clean \(near)")
            }
        }
    }
}

extension GestureSettings {
    /// The same numbers, saying "normal" (the steps already applied).
    var withNormalSensitivity: GestureSettings {
        var s = self
        s.sensitivity = GestureSensitivity()
        return s
    }
}

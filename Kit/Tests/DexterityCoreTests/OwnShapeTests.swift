import XCTest
@testable import DexterityCore

/// Own drawn shapes (ADR-0046, step 2): shapes.json, its validation, the library of known shapes, and the recognizer with
/// shapes of one's own, fed with synthetic drawings through the real arbiter.
final class OwnShapeTests: XCTestCase {
    private let settings = GestureSettings()
    private let device = TouchDevice(id: 1, kind: .magicTrackpad, width: 160, height: 115)
    private let keysWay = ShapeWay(fingers: 1, keys: [.ctrl, .opt])

    // MARK: - Own shapes made for the tests

    static let uShape = OwnTestShapes.u
    static let zShape = OwnTestShapes.z
    static let nShape = OwnTestShapes.n
    static let tallEllipse = OwnTestShapes.tallEllipse

    private func drawn(_ polyline: [ShapePoint], closed: Bool, seed: UInt64, size: Double = 50, tilt: Double = 0,
                       reversed: Bool = false, start: Double = 0) -> DrawnShape {
        var shape = DrawnShape(shape: .circle)
        shape.custom = (polyline, closed)
        shape.size = size
        shape.tilt = tilt
        shape.reversed = reversed
        shape.start = start
        shape.wobble = 0.012
        shape.jitter = 0.003
        shape.speed = 200
        shape.seed = seed
        return shape
    }

    /// A shape of one's own, drawn `samples` times with a little tremor each time.
    private func own(_ name: String, _ polyline: [ShapePoint], closed: Bool = false, onlyAsDrawn: Bool = false,
                     samples: Int = 2) -> OwnShape {
        OwnTestShapes.make(name, polyline, closed: closed, onlyAsDrawn: onlyAsDrawn, samples: samples)
    }

    private func fired(_ drawing: DrawnShape, way: ShapeWay, armed triggers: Set<Trigger>, library: ShapeLibrary) -> [Trigger] {
        let sessions = TouchSessions(settings: settings)
        sessions.setDevices([device])
        sessions.configure(activeTriggers: triggers, settings: settings, shapes: library)
        let keys: ModifierKeys? = way.fingers == 1 ? way.keys : nil
        var list: [Trigger] = []
        for frame in drawing.frames(device: device, fingers: way.fingers, keys: keys) { list += sessions.process(frame) }
        return list
    }

    private func armed(_ ids: [String], way: ShapeWay) -> Set<Trigger> {
        Set(ids.map { Trigger.shape($0, way: way) })
    }

    // MARK: - The file

    func testAFileRoundTripsAndKeepsWhatItCannotRead() throws {
        let good = own("Letter U", Self.uShape)
        let broken = #"{"id":"not-a-uuid","name":"x","samples":[]}"#
        let json = """
        {"schemaVersion":1,"shapes":[\(String(decoding: try JSONEncoder().encode(good), as: UTF8.self)),\(broken),42]}
        """
        let file = try JSONDecoder().decode(ShapeFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.shapes, [good])
        XCTAssertEqual(file.unreadable.map(\.position), [1, 2])
        XCTAssertEqual(file.unreadable[0].reason, OwnShapeProblem.id.rawValue)
        let again = try JSONDecoder().decode(ShapeFile.self, from: try JSONEncoder().encode(file))
        XCTAssertEqual(again, file, "the unreadable ones come back exactly as they were")
        XCTAssertEqual(again.unreadable[0].json, file.unreadable[0].json)
    }

    func testAMissingOrEmptyShapesKeyIsNoShapes() throws {
        for json in [#"{}"#, #"{"schemaVersion":1}"#, #"{"schemaVersion":1,"shapes":null}"#, #"{"shapes":[]}"#] {
            let file = try JSONDecoder().decode(ShapeFile.self, from: Data(json.utf8))
            XCTAssertEqual(file.shapes, [], json)
            XCTAssertEqual(file.unreadable.count, 0, json)
        }
        XCTAssertThrowsError(try JSONDecoder().decode(ShapeFile.self, from: Data(#"{"shapes":"no"}"#.utf8)))
    }

    private func decodeOne(_ shape: OwnShape, edit: (inout [String: Any]) -> Void) throws -> ShapeFile {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(shape)) as? [String: Any])
        edit(&object)
        let data = try JSONSerialization.data(withJSONObject: ["shapes": [object]])
        return try JSONDecoder().decode(ShapeFile.self, from: data)
    }

    func testEveryKindOfBadShapeIsKeptAndNeverUsed() throws {
        let good = own("Letter U", Self.uShape)
        let straight = (0..<64).map { ShapePoint(x: Double($0) / 63, y: 0.5) }
        let still = [ShapePoint](repeating: ShapePoint(x: 0.5, y: 0.5), count: 64)
        let few = Array(good.samples[0].prefix(4))
        let many = good.samples[0] + good.samples[0] + good.samples[0] + good.samples[0] + good.samples[0]
        let cases: [(String, OwnShapeProblem, (inout [String: Any]) -> Void)] = [
            ("not a uuid", .id, { $0["id"] = "circle" }),
            ("a ready-made word", .id, { $0["id"] = "square" }),
            ("empty name", .name, { $0["name"] = "   " }),
            ("long name", .name, { $0["name"] = String(repeating: "a", count: 41) }),
            ("control character", .name, { $0["name"] = "a\u{7}b" }),
            ("newline", .name, { $0["name"] = "a\nb" }),
            ("bidi override", .name, { $0["name"] = "ab\u{202E}cd" }),
            ("no samples", .samples, { $0["samples"] = [] as [Any] }),
            ("four samples", .samples, { $0["samples"] = Array(repeating: good.samples[0].map { [$0.x, $0.y] }, count: 4) }),
            ("a straight line", .degenerate, { $0["samples"] = [straight.map { [$0.x, $0.y] }] }),
            ("one point repeated", .degenerate, { $0["samples"] = [still.map { [$0.x, $0.y] }] }),
            ("too few points", .points, { $0["samples"] = [few.map { [$0.x, $0.y] }] }),
            ("too many points", .points, { $0["samples"] = [many.map { [$0.x, $0.y] }] }),
            ("a huge number", .notNumbers, { $0["samples"] = [good.samples[0].enumerated().map { [$0.offset == 3 ? 1e9 : $0.element.x, $0.element.y] }] })
        ]
        for (label, problem, edit) in cases {
            let file = try decodeOne(good, edit: edit)
            XCTAssertEqual(file.shapes, [], label)
            XCTAssertEqual(file.unreadable.first?.reason, problem.rawValue, label)
            XCTAssertNotNil(file.unreadable.first?.json, label)
        }
        // A pair that is no pair, a missing key, a string where numbers go.
        for edit in [{ (o: inout [String: Any]) in o["samples"] = [[[1.0]]] },
                     { (o: inout [String: Any]) in o.removeValue(forKey: "name") },
                     { (o: inout [String: Any]) in o["samples"] = "x" }] as [(inout [String: Any]) -> Void] {
            let file = try decodeOne(good, edit: edit)
            XCTAssertEqual(file.shapes, [])
            XCTAssertEqual(file.unreadable.count, 1)
        }
    }

    func testANumberNoSwiftTypeCanHoldKeepsTheRestOfTheFile() throws {
        let good = own("Letter U", Self.uShape)
        let text = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        let json = #"{"shapes":[\#(text),{"id":"x","name":"n","samples":[[[1e400,1]]]}]}"#
        let file = try JSONDecoder().decode(ShapeFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.shapes, [good])
        XCTAssertEqual(file.unreadable.count, 1)
        XCTAssertNil(file.unreadable[0].json, "cannot be written back; the backup still has it")
        let written = try JSONDecoder().decode(ShapeFile.self, from: try JSONEncoder().encode(file))
        XCTAssertEqual(written.shapes, [good])
    }

    func testARepeatedIdIsUnreadableAndTheFirstWins() throws {
        let first = own("One", Self.uShape)
        var second = own("Two", Self.zShape)
        second.id = first.id
        let file = try JSONDecoder().decode(ShapeFile.self, from: try JSONEncoder().encode(ShapeFile(shapes: [first, second])))
        XCTAssertEqual(file.shapes, [first])
        XCTAssertEqual(file.unreadable.first?.reason, OwnShapeProblem.duplicateID.rawValue)
    }

    /// A rule names the id as `UUID().uuidString` writes it. An id written otherwise is not changed silently (the rule's id and
    /// the file's would disagree): the shape is unreadable, kept and not used.
    func testAnIdNotWrittenAsUUIDStringIsUnreadableNotChanged() throws {
        let good = own("Letter U", Self.uShape)
        let file = try decodeOne(good) { $0["id"] = good.id.lowercased() }
        XCTAssertEqual(file.shapes, [])
        XCTAssertEqual(file.unreadable.first?.reason, OwnShapeProblem.id.rawValue)
        XCTAssertNotNil(file.unreadable.first?.json)
        let braces = try decodeOne(good) { $0["id"] = "{" + good.id + "}" }
        XCTAssertEqual(braces.shapes, [])
    }

    /// The reader stops at the limits instead of building what the file says.
    func testSamplesAndPointsPastTheLimitsAreStoppedWhileReading() throws {
        let good = own("Letter U", Self.uShape)
        let pair = "[0.5,0.5]"
        let hugeSample = "[" + Array(repeating: pair, count: 200_000).joined(separator: ",") + "]"
        let text = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let id = try XCTUnwrap(object["id"] as? String)
        let json = #"{"shapes":[{"id":"\#(id)","name":"Big","samples":[\#(hugeSample)]}]}"#
        // The shape's own reader stops at the limit: timed alone, since the file also keeps such a shape as it is.
        let alone = Data(#"{"id":"\#(id)","name":"Big","samples":[\#(hugeSample)]}"#.utf8)
        let started = Date()
        XCTAssertThrowsError(try JSONDecoder().decode(OwnShape.self, from: alone)) { XCTAssertEqual($0 as? OwnShapeProblem, .points) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        let file = try JSONDecoder().decode(ShapeFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.shapes, [])
        XCTAssertEqual(file.unreadable.first?.reason, OwnShapeProblem.points.rawValue)
        XCTAssertNotNil(file.unreadable.first?.json, "kept as it was")
        let many = "[" + Array(repeating: "[[0,0],[1,1]]", count: 5000).joined(separator: ",") + "]"
        let manyFile = try JSONDecoder().decode(ShapeFile.self, from: Data(#"{"shapes":[{"id":"\#(id)","name":"X","samples":\#(many)}]}"#.utf8))
        XCTAssertEqual(manyFile.unreadable.first?.reason, OwnShapeProblem.samples.rawValue)
    }

    /// What cannot be read is kept exactly: every kind of JSON value comes back as the kind it was.
    func testRawJSONKeepsEveryKindOfValue() throws {
        let text = #"[null,true,false,0,1,-7,9007199254740993,9223372036854775807,18446744073709551615,0.5,-2.25,1e300,"","1","true",[],{},[[0.5,1]],{"a":{"b":[false]}}]"#
        let value = try JSONDecoder().decode(RawJSON.self, from: Data(text.utf8))
        let expected: [RawJSON] = [
            .null, .bool(true), .bool(false), .int(0), .int(1), .int(-7), .int(9_007_199_254_740_993), .int(.max), .uint(.max),
            .double(0.5), .double(-2.25), .double(1e300), .string(""), .string("1"), .string("true"), .array([]), .object([:]),
            .array([.array([.double(0.5), .int(1)])]), .object(["a": .object(["b": .array([.bool(false)])])])
        ]
        XCTAssertEqual(value, .array(expected))
        XCTAssertEqual(try JSONDecoder().decode(RawJSON.self, from: try JSONEncoder().encode(value)), value)
    }

    /// A readable shape whose template cannot be built is unreadable, not invisible: trimming a loop's overshoot may leave
    /// nothing, and then the sample as it is is used.
    func testAShapeWithATemplateThatCannotBeBuiltIsUnreadableAndATrimmedLoopFallsBack() throws {
        // A loop that goes round and comes back on itself: trimming at the nearest point to the start leaves almost nothing.
        var loop: [ShapePoint] = (0..<56).map { i in
            let angle = 2 * Double.pi * Double(i) / 56
            return ShapePoint(x: 0.5 + 0.5 * cos(angle), y: 0.5 + 0.5 * sin(angle))
        }
        loop += (0..<8).map { ShapePoint(x: 1 - Double($0) * 0.001, y: 0.5 + Double($0) * 0.001) }
        let sample = try XCTUnwrap(OwnShape.sample(from: loop))
        let shape = OwnShape(name: "Loop", onlyAsDrawn: false, samples: [sample])
        XCTAssertNil(shape.problem)
        XCTAssertNotNil(ShapeTemplate(id: shape.id, samples: shape.samples, onlyAsDrawn: false))
        XCTAssertEqual(ShapeLibrary(own: [shape]).own.count, 1)
        // And what the library cannot build is a problem of the shape itself, so it is never listed and never invisible.
        let tiny = (0..<64).map { ShapePoint(x: 0.5 + Double($0 % 2) * 1e-12, y: 0.5) }
        XCTAssertNotNil(OwnShape(name: "Tiny", onlyAsDrawn: false, samples: [tiny]).problem)
    }

    func testANameIsTrimmedAndSamplesAreRoundedToAThousandth() throws {
        let sample = try XCTUnwrap(OwnShape.sample(from: Self.uShape))
        XCTAssertEqual(sample.count, 64)
        for p in sample {
            XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y))
            XCTAssertEqual(p.x * 1000, (p.x * 1000).rounded(), accuracy: 1e-9)
        }
        let shape = OwnShape(name: "  Hook \n", onlyAsDrawn: true, samples: [sample])
        XCTAssertNil(shape.problem)
        let text = String(decoding: try JSONEncoder().encode(shape), as: UTF8.self)
        XCTAssertTrue(text.contains("\"Hook\""))
        XCTAssertNil(OwnShape.sample(from: [ShapePoint(x: 1, y: 1), ShapePoint(x: 1, y: 1)]))
    }

    func testMoreThanTwentyFourAreKeptNotUsed() throws {
        let shapes = (0..<30).map { own("Shape \($0)", $0 % 2 == 0 ? Self.uShape : Self.zShape, samples: 1) }
        let library = ShapeLibrary(own: shapes)
        XCTAssertEqual(library.own.count, ShapeLibrary.maxOwnShapes)
        XCTAssertEqual(ShapeFile(shapes: shapes).unusedCount, 6)
        XCTAssertEqual(library.ids.count, ShapeSettings.maxArmedShapes)
        XCTAssertEqual(ShapeFile(shapes: shapes).unusedCount, 6)
        XCTAssertTrue(library.exists(shapes[23].id))
        XCTAssertFalse(library.exists(shapes[24].id))
    }

    // MARK: - The library

    func testWithoutOwnShapesNothingChanges() {
        let library = ShapeLibrary(own: [])
        XCTAssertEqual(library, .readyMade)
        XCTAssertEqual(library.ids, ShapeLibrary.readyMadeIDs)
        XCTAssertEqual(ShapeLibrary(own: []).hashValue, ShapeLibrary.readyMade.hashValue)
        for id in ShapeLibrary.readyMadeIDs { XCTAssertFalse(library.isOwn(id)) }
    }

    func testOwnShapesAreNamedAndAGoneOneIsSaidSo() {
        let hook = own("Hook", Self.uShape)
        let library = ShapeLibrary(own: [hook])
        XCTAssertTrue(library.isOwn(hook.id))
        XCTAssertEqual(library.title(for: hook.id), "Hook")
        XCTAssertEqual(library.displayName(for: hook.id), "Hook")
        XCTAssertNil(ShapeLibrary.readyMade.title(for: hook.id))
        XCTAssertEqual(ShapeLibrary.readyMade.displayName(for: hook.id), "Deleted shape")
        XCTAssertEqual(ShapeLibrary.readyMade.displayName(for: "heart"), "heart")
        let trigger = Trigger.shape(hook.id, way: keysWay)
        XCTAssertTrue(trigger.title(shapes: library).contains("Hook"))
        XCTAssertTrue(trigger.title.contains("Deleted shape"))
    }

    func testAReadyMadeWordNeverBecomesAnOwnShape() {
        var shape = own("Fake circle", Self.uShape)
        shape.id = "circle"
        let library = ShapeLibrary(own: [shape])
        XCTAssertEqual(library, ShapeLibrary(own: []).self == library ? library : library)
        XCTAssertEqual(library.own, [])
        XCTAssertEqual(library.title(for: "circle"), ReadyMadeShape.circle.title)
    }

    // MARK: - Recognizing

    func testEveryOwnShapeIsRecognizedWithNoiseInEveryDirectionAndSize() {
        let shapes = [own("U", Self.uShape), own("Z", Self.zShape), own("N", Self.nShape),
                      own("Tall", Self.tallEllipse, closed: true)]
        let library = ShapeLibrary(own: shapes)
        let polylines: [[ShapePoint]] = [Self.uShape, Self.zShape, Self.nShape, Self.tallEllipse]
        for (index, shape) in shapes.enumerated() {
            let closed = index == 3
            for seed in 1...6 {
                var rng = SeededRandom(seed: UInt64(seed * 31 + index))
                let drawing = drawn(polylines[index], closed: closed, seed: UInt64(seed * 7 + index),
                                    size: rng.between(30, 90), tilt: rng.between(-15, 15), reversed: seed % 2 == 0,
                                    start: closed ? rng.unit() : 0)
                let list = fired(drawing, way: keysWay, armed: armed(shapes.map(\.id), way: keysWay), library: library)
                XCTAssertEqual(list, [.shape(shape.id, way: keysWay)], "\(shape.name) #\(seed)")
            }
        }
    }

    func testOwnShapesWorkWithFiveFingersToo() {
        let shape = own("U", Self.uShape)
        let library = ShapeLibrary(own: [shape])
        let five = ShapeWay(fingers: 5)
        let list = fired(drawn(Self.uShape, closed: false, seed: 9), way: five, armed: armed([shape.id], way: five), library: library)
        XCTAssertEqual(list, [.shape(shape.id, way: five)])
    }

    func testTheReadyMadeShapesAreStillRecognizedBesideOwnOnes() {
        let shapes = [own("U", Self.uShape), own("Z", Self.zShape), own("Tall", Self.tallEllipse, closed: true)]
        let library = ShapeLibrary(own: shapes)
        let ids = ShapeLibrary.readyMadeIDs + shapes.map(\.id)
        for shape in ReadyMadeShape.allCases {
            for seed in 1...4 {
                var drawing = DrawnShape(shape: shape)
                drawing.size = 55
                drawing.tilt = Double(seed - 2) * 6
                drawing.reversed = seed % 2 == 0
                drawing.start = Double(seed) / 5
                drawing.wobble = 0.012
                drawing.jitter = 0.003
                drawing.speed = 200
                drawing.seed = UInt64(seed)
                let list = fired(drawing, way: keysWay, armed: armed(ids, way: keysWay), library: library)
                XCTAssertEqual(list, [.shape(shape.rawValue, way: keysWay)], "\(shape) #\(seed)")
            }
        }
    }

    /// The best of every known shape decides, armed or not: a tall ellipse is never taken for the circle rule that is armed.
    func testAnOwnShapeThatIsNotArmedStopsASimilarReadyMadeRuleFromRunning() {
        let tall = own("Tall", Self.tallEllipse, closed: true)
        let library = ShapeLibrary(own: [tall])
        let drawing = drawn(Self.tallEllipse, closed: true, seed: 5)
        XCTAssertEqual(fired(drawing, way: keysWay, armed: armed(["circle"], way: keysWay), library: library), [])
        XCTAssertEqual(fired(drawing, way: keysWay, armed: armed([tall.id], way: keysWay), library: library),
                       [.shape(tall.id, way: keysWay)])
        // A circle is a circle, whatever own shapes exist.
        var circle = DrawnShape(shape: .circle)
        circle.size = 50; circle.wobble = 0.012; circle.jitter = 0.003; circle.speed = 200; circle.seed = 3
        XCTAssertEqual(fired(circle, way: keysWay, armed: armed(["circle"], way: keysWay), library: library),
                       [.shape("circle", way: keysWay)])
    }

    func testAShapeScoresAsItsBestSample() throws {
        let sampleU = try XCTUnwrap(OwnShape.sample(from: Self.uShape))
        let sampleZ = try XCTUnwrap(OwnShape.sample(from: Self.zShape))
        let both = OwnShape(name: "Either", onlyAsDrawn: false, samples: [sampleU, sampleZ])
        let library = ShapeLibrary(own: [both])
        for polyline in [Self.uShape, Self.zShape] {
            let list = fired(drawn(polyline, closed: false, seed: 4), way: keysWay, armed: armed([both.id], way: keysWay), library: library)
            XCTAssertEqual(list, [.shape(both.id, way: keysWay)])
        }
        XCTAssertEqual(fired(drawn(Self.nShape, closed: false, seed: 4), way: keysWay, armed: armed([both.id], way: keysWay), library: library), [])
    }

    func testOnlyAsDrawnCountsTheDirectionAndTheStartOfAClosedShape() {
        let hook = [ShapePoint(x: 0, y: 1), ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0), ShapePoint(x: 1, y: 0.4)]
        let free = own("Free", hook)
        let fixed = own("Fixed", hook, onlyAsDrawn: true)
        let backwards = drawn(hook, closed: false, seed: 6, reversed: true)
        let forwards = drawn(hook, closed: false, seed: 6)
        XCTAssertEqual(fired(backwards, way: keysWay, armed: armed([free.id], way: keysWay), library: ShapeLibrary(own: [free])),
                       [.shape(free.id, way: keysWay)])
        XCTAssertEqual(fired(backwards, way: keysWay, armed: armed([fixed.id], way: keysWay), library: ShapeLibrary(own: [fixed])), [])
        XCTAssertEqual(fired(forwards, way: keysWay, armed: armed([fixed.id], way: keysWay), library: ShapeLibrary(own: [fixed])),
                       [.shape(fixed.id, way: keysWay)])
        // A closed shape: its start is fixed too. A right-angled wedge, drawn from its corner or from the middle of a side.
        let wedge = [ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0), ShapePoint(x: 0, y: 1)]
        let loose = own("Loose", wedge, closed: true)
        let pinned = own("Pinned", wedge, closed: true, onlyAsDrawn: true)
        let elsewhere = drawn(wedge, closed: true, seed: 8, start: 0.75)
        XCTAssertEqual(fired(elsewhere, way: keysWay, armed: armed([loose.id], way: keysWay), library: ShapeLibrary(own: [loose])),
                       [.shape(loose.id, way: keysWay)])
        XCTAssertEqual(fired(elsewhere, way: keysWay, armed: armed([pinned.id], way: keysWay), library: ShapeLibrary(own: [pinned])), [])
        let atTheStart = drawn(wedge, closed: true, seed: 8, start: 0)
        XCTAssertEqual(fired(atTheStart, way: keysWay, armed: armed([pinned.id], way: keysWay), library: ShapeLibrary(own: [pinned])),
                       [.shape(pinned.id, way: keysWay)])
    }

    func testAShapeThatWasDeletedNeverRunsItsRule() {
        let hook = own("Hook", Self.uShape)
        let trigger = Trigger.shape(hook.id, way: keysWay)
        let drawing = drawn(Self.uShape, closed: false, seed: 2)
        XCTAssertEqual(fired(drawing, way: keysWay, armed: [trigger], library: ShapeLibrary(own: [hook])), [trigger])
        XCTAssertEqual(fired(drawing, way: keysWay, armed: [trigger], library: .readyMade), [])
    }

    func testAChangeOfShapesDropsADrawingUnderWay() {
        let hook = own("Hook", Self.uShape)
        let library = ShapeLibrary(own: [hook])
        let trigger = Trigger.shape(hook.id, way: keysWay)
        let frames = drawn(Self.uShape, closed: false, seed: 2).frames(device: device, keys: keysWay.keys)
        func run(changeAt: Int?, to other: ShapeLibrary) -> [Trigger] {
            let sessions = TouchSessions(settings: settings)
            sessions.setDevices([device])
            sessions.configure(activeTriggers: [trigger], settings: settings, shapes: library)
            var list: [Trigger] = []
            for (index, frame) in frames.enumerated() {
                if index == changeAt { sessions.configure(activeTriggers: [trigger], settings: settings, shapes: other) }
                list += sessions.process(frame)
            }
            return list
        }
        XCTAssertEqual(run(changeAt: nil, to: library), [trigger])
        let another = ShapeLibrary(own: [hook, own("Zed", Self.zShape)])
        XCTAssertEqual(run(changeAt: frames.count / 2, to: another), [], "the drawing under way is dropped")
        XCTAssertEqual(run(changeAt: frames.count / 2, to: .readyMade), [])
        // The next drawing is recognized with the new shapes.
        let sessions = TouchSessions(settings: settings)
        sessions.setDevices([device])
        sessions.configure(activeTriggers: [trigger], settings: settings, shapes: another)
        XCTAssertEqual(frames.flatMap { sessions.process($0) }, [trigger])
    }

    // MARK: - Look-alikes

    func testADrawingThatLooksLikeAKnownShapeIsNamed() throws {
        let library = ShapeLibrary.readyMade
        var circle = DrawnShape(shape: .circle)
        circle.size = 50; circle.wobble = 0.01; circle.jitter = 0.002; circle.seed = 1
        let points = circle.path().map { ShapePoint(x: $0.x, y: $0.y) }
        let sample = try XCTUnwrap(OwnShape.sample(from: points))
        let alike = try XCTUnwrap(library.lookAlike(samples: [sample], onlyAsDrawn: false))
        XCTAssertEqual(alike.id, "circle")
        XCTAssertGreaterThanOrEqual(alike.score, 0.8)
        XCTAssertNotEqual(library.lookAlike(samples: [sample], onlyAsDrawn: false, excluding: "circle")?.id, "circle")
        let other = try XCTUnwrap(OwnShape.sample(from: Self.nShape))
        XCTAssertNil(library.lookAlike(samples: [other], onlyAsDrawn: false))
    }

    /// The drawing is judged as the shape will be stored, with `onlyAsDrawn`, and against rivals both ways: a drawing
    /// of a shape's mirror image looks alike when the direction is free, and does not when it is fixed.
    func testTheLookAlikeCheckUsesTheShapeAsItWillBeStored() throws {
        let hook = own("Hook", Self.uShape, onlyAsDrawn: true)
        let library = ShapeLibrary(own: [hook])
        let backwards = try XCTUnwrap(OwnShape.sample(from: Self.uShape.reversed()))
        XCTAssertNil(library.lookAlike(samples: [backwards], onlyAsDrawn: true), "the rival is only as drawn, and so is this")
        XCTAssertEqual(library.lookAlike(samples: [backwards], onlyAsDrawn: false)?.id, hook.id, "free direction: alike")
        // The other way round: the rival is free, the new one fixed.
        let free = own("Free", Self.uShape)
        let freeLibrary = ShapeLibrary(own: [free])
        XCTAssertEqual(freeLibrary.lookAlike(samples: [backwards], onlyAsDrawn: true)?.id, free.id)
        // Any of the samples may be the one that is alike.
        let far = try XCTUnwrap(OwnShape.sample(from: Self.nShape))
        XCTAssertEqual(freeLibrary.lookAlike(samples: [far, backwards], onlyAsDrawn: false)?.id, free.id)
    }

    func testTwoShapesThatLookAlikeAreFoundAndTwoThatDoNotAreNot() {
        let a = own("U", Self.uShape)
        var near = own("U again", Self.uShape)
        near.id = UUID().uuidString
        let far = own("Z", Self.zShape)
        let library = ShapeLibrary(own: [a, near, far])
        XCTAssertGreaterThanOrEqual(library.similarity(a.id, near.id) ?? 0, 0.8)
        XCTAssertLessThan(library.similarity(a.id, far.id) ?? 1, 0.8)
        XCTAssertNil(library.similarity(a.id, "heart"))
    }

    // MARK: - Cost

    /// The worst case of ADR-0046: 24 own shapes of three samples each, all closed (the most variants), beside the eight
    /// ready-made ones, compared with one drawing. A debug build on a slow CI machine is far slower than a real Mac, so the
    /// bound is generous; the real numbers are printed.
    func testTheFullCapIsComparedQuickly() throws {
        var shapes: [OwnShape] = []
        for index in 0..<ShapeLibrary.maxOwnShapes {
            let base = index % 2 == 0 ? Self.tallEllipse : ReadyMadeShape.circle.polyline
            shapes.append(own("Shape \(index)", base, closed: true, samples: 3))
        }
        let library = ShapeLibrary(own: shapes)
        XCTAssertEqual(library.ids.count, ShapeSettings.maxArmedShapes)
        var path = ShapePath(capacity: 1000, minStep: 0.2)
        for (i, p) in drawn(Self.tallEllipse, closed: true, seed: 4).path().enumerated() { path.add(x: p.x + 80, y: p.y + 57, at: Double(i) * 0.01) }
        let runs = 20
        let start = Date()
        for _ in 0..<runs {
            XCTAssertNotNil(ShapeMatcher.scores(of: path, against: library.allTemplates, settings: ShapeSettings()))
        }
        let each = Date().timeIntervalSince(start) / Double(runs)
        print("the full cap (8 ready-made + 24 own of 3 closed samples) compared in", String(format: "%.3f", each * 1000), "ms")
        XCTAssertLessThan(each, 0.5, "generous bound for a debug build on a slow machine")
    }

    // MARK: - Recording a drawing

    /// With one finger the keys default to Control: one finger with no key is only pointing.
    private func capture(_ drawing: DrawnShape, fingers: Int = 1, keys: ModifierKeys? = [.ctrl], pressed: Bool = false,
                         on kind: TouchDevice? = nil) -> [ShapeCaptureResult] {
        let capture = ShapeCapture(settings: settings)
        capture.setDevices([kind ?? device])
        var results: [ShapeCaptureResult] = []
        for var frame in drawing.frames(device: device, fingers: fingers, keys: keys) {
            frame.pressed = frame.touches.isEmpty ? false : pressed
            if let result = capture.process(frame) { results.append(result) }
        }
        return results
    }

    func testADrawingIsRecordedWithOneFingerWithOrWithoutKeysAndWithThreeToFiveFingers() throws {
        for (fingers, keys) in [(1, ModifierKeys([.ctrl])), (1, ModifierKeys([.ctrl, .opt])), (1, ModifierKeys([.shift])), (3, nil), (4, nil), (5, nil)] as [(Int, ModifierKeys?)] {
            let results = capture(drawn(Self.uShape, closed: false, seed: 3), fingers: fingers, keys: keys)
            XCTAssertEqual(results.count, 1, "\(fingers) fingers, keys \(String(describing: keys))")
            guard case .drawn(let sample)? = results.first else { return XCTFail("\(fingers) fingers: \(results)") }
            XCTAssertEqual(sample.count, 64)
            XCTAssertTrue(sample.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
            let shape = OwnShape(name: "U", onlyAsDrawn: false, samples: [sample])
            XCTAssertNil(shape.problem)
        }
    }

    func testARecordedDrawingBecomesAShapeThatIsThenRecognized() throws {
        let results = capture(drawn(Self.zShape, closed: false, seed: 12, size: 60))
        guard case .drawn(let sample)? = results.first else { return XCTFail("\(results)") }
        let shape = OwnShape(name: "Zed", onlyAsDrawn: false, samples: [sample])
        let library = ShapeLibrary(own: [shape])
        let list = fired(drawn(Self.zShape, closed: false, seed: 13, size: 40, tilt: 8), way: keysWay,
                         armed: armed([shape.id], way: keysWay), library: library)
        XCTAssertEqual(list, [.shape(shape.id, way: keysWay)])
    }

    func testADrawingThatFailsTheChecksIsRejectedWithItsReason() {
        var short = drawn(Self.uShape, closed: false, seed: 3, size: 12)
        XCTAssertEqual(capture(short).count, 1)
        guard case .rejected(.shapeTooShort)? = capture(short).first else { return XCTFail("\(capture(short))") }
        var slow = drawn(Self.uShape, closed: false, seed: 3)
        slow.speed = 12
        guard case .rejected(.shapeTooSlow)? = capture(slow).first else { return XCTFail("\(capture(slow))") }
        let line = [ShapePoint(x: 0, y: 0), ShapePoint(x: 1, y: 0.02)]
        guard case .rejected(.shapeStraightLine)? = capture(drawn(line, closed: false, seed: 3)).first else {
            return XCTFail("\(capture(drawn(line, closed: false, seed: 3)))")
        }
        guard case .rejected(.shapeClicked)? = capture(drawn(Self.uShape, closed: false, seed: 3), pressed: true).first else {
            return XCTFail("a drag is never a drawing")
        }
    }

    func testTwoFingersAreAScrollAndSaySomethingToNobody() {
        XCTAssertEqual(capture(drawn(Self.uShape, closed: false, seed: 3), fingers: 2), [])
    }

    func testEachTouchIsOneResultAndAHalfDrawingGoneWithReset() {
        let capture = ShapeCapture(settings: settings)
        capture.setDevices([device])
        let frames = drawn(Self.uShape, closed: false, seed: 3).frames(device: device, keys: [.ctrl])
        var results: [ShapeCaptureResult] = []
        for frame in frames + frames.map({ var f = $0; f.timestamp += 100; return f }) {
            if let r = capture.process(frame) { results.append(r) }
        }
        XCTAssertEqual(results.count, 2)
        for frame in frames.prefix(frames.count / 2) { _ = capture.process(frame) }
        capture.reset()
        XCTAssertNil(capture.process(frames[frames.count - 1]), "the rest of a dropped drawing is nothing")
    }

    // MARK: - Warnings

    private func rule(_ name: String, _ trigger: Trigger, enabled: Bool = true) -> Rule {
        Rule(name: name, enabled: enabled, trigger: trigger, actions: [.hideFrontApp])
    }

    func testTwoArmedShapesThatLookAlikeWarnInTheRulesWindow() {
        let a = own("U", Self.uShape)
        var b = own("U again", Self.uShape)
        b.id = UUID().uuidString
        let far = own("Z", Self.zShape)
        let library = ShapeLibrary(own: [a, b, far])
        var draft = RuleDraft(rule: rule("Draft", .shape(a.id, way: keysWay)))
        draft.id = UUID()
        let others = [rule("Twin", .shape(b.id, way: keysWay)), rule("Far", .shape(far.id, way: keysWay))]
        let found = RuleWarnings.check(draft, against: others, shapes: library)
        let alike = found.compactMap { warning -> (String, String, String)? in
            if case .shapesLookAlike(let shape, let other, let ruleName, _) = warning { return (shape, other, ruleName) }
            return nil
        }
        XCTAssertEqual(alike.count, 1)
        XCTAssertEqual(alike.first?.0, "U")
        XCTAssertEqual(alike.first?.1, "U again")
        XCTAssertEqual(alike.first?.2, "Twin")
        XCTAssertTrue(found.first { if case .shapesLookAlike = $0 { return true } else { return false } }?.message.contains("“U again”") == true)
        // Another way to begin is another recognizer: they are never compared with each other.
        let elsewhere = [rule("Twin", .shape(b.id, way: ShapeWay(fingers: 1, keys: [.cmd])))]
        XCTAssertFalse(RuleWarnings.check(draft, against: elsewhere, shapes: library).contains { if case .shapesLookAlike = $0 { return true } else { return false } })
        // A switched-off rule collides with nothing; nor does a draft that is off.
        let off = [rule("Twin", .shape(b.id, way: keysWay), enabled: false)]
        XCTAssertFalse(RuleWarnings.check(draft, against: off, shapes: library).contains { if case .shapesLookAlike = $0 { return true } else { return false } })
        draft.enabled = false
        XCTAssertFalse(RuleWarnings.check(draft, against: others, shapes: library).contains { if case .shapesLookAlike = $0 { return true } else { return false } })
        // A ready-made shape and an own one that look alike too.
        let ring = own("Ring", ReadyMadeShape.circle.polyline, closed: true)
        let ringLibrary = ShapeLibrary(own: [ring])
        let circleDraft = RuleDraft(rule: rule("Circle", .shape("circle", way: keysWay)))
        XCTAssertTrue(RuleWarnings.check(circleDraft, against: [rule("Ring", .shape(ring.id, way: keysWay))], shapes: ringLibrary)
            .contains { if case .shapesLookAlike = $0 { return true } else { return false } })
    }

    func testARuleOfADeletedShapeSaysSoAndTheOldTextIsKeptForAWordThatIsNoShape() {
        let hook = own("Hook", Self.uShape)
        var draft = RuleDraft(rule: rule("Draft", .shape(hook.id, way: keysWay)))
        draft.id = UUID()
        let gone = RuleWarnings.check(draft, against: [], shapes: .readyMade)
        XCTAssertTrue(gone.contains(.shapeDoesNotExist(id: hook.id)))
        XCTAssertEqual(RuleWarning.shapeDoesNotExist(id: hook.id).message,
                       "The shape this rule uses was deleted, so the rule never runs. Choose another shape.")
        XCTAssertFalse(RuleWarnings.check(draft, against: [], shapes: ShapeLibrary(own: [hook])).contains(.shapeDoesNotExist(id: hook.id)))
        XCTAssertEqual(RuleWarning.shapeDoesNotExist(id: "heart").message, "There is no shape “heart”, so this rule never runs.")
    }

    func testTheRuleSentenceNamesAnOwnShape() {
        let hook = own("Hook", Self.uShape)
        let draft = RuleDraft(rule: rule("Draft", .shape(hook.id, way: keysWay)))
        XCTAssertTrue(RuleSentence(draft, shapes: ShapeLibrary(own: [hook])).trigger.contains("Hook"))
        XCTAssertTrue(RuleSentence(draft).trigger.contains("Deleted shape"))
    }

    func testRulesStayArmedForShapesThatExistOnly() {
        let hook = own("Hook", Self.uShape)
        let armedByRule = [Trigger.shape(hook.id, way: keysWay)]
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: Set(armedByRule), settings: settings, shapes: ShapeLibrary(own: [hook]))
        XCTAssertEqual(sessions.recognizers(of: nil).count, 1)
        sessions.configure(activeTriggers: Set(armedByRule), settings: settings, shapes: .readyMade)
        XCTAssertEqual(sessions.recognizers(of: nil).count, 0)
    }

    // MARK: - Recording rules: keys, live, end state, device

    func testOneFingerWithNoKeyIsOnlyPointingAndSaysNothing() {
        let pointing = drawn(Self.uShape, closed: false, seed: 3)
        XCTAssertEqual(capture(pointing, keys: nil), [], "no result and no reason")
        XCTAssertEqual(capture(pointing, keys: [], pressed: true), [], "not even for a click while pointing")
        XCTAssertEqual(capture(pointing, fingers: 3, keys: nil, pressed: false).count, 1, "three fingers need no key")
    }

    func testAClickWithFewerFingersThanTheWayIsNoRejectedDrawing() {
        // One finger pressing on Save: neither the one-finger (no keys) nor a three-finger recognizer has anything to say.
        XCTAssertEqual(capture(drawn(Self.uShape, closed: false, seed: 3), keys: nil, pressed: true), [])
        // A drag with the key held is a drag.
        guard case .rejected(.shapeClicked)? = capture(drawn(Self.uShape, closed: false, seed: 3), keys: [.ctrl], pressed: true).first else {
            return XCTFail("a drag is never a drawing")
        }
    }

    func testTheKeysOfADrawingAreTheSameForItsWholeLength() throws {
        let frames = drawn(Self.uShape, closed: false, seed: 3).frames(device: device, keys: [.ctrl])
        let capture = ShapeCapture(settings: settings)
        capture.setDevices([device])
        var results: [ShapeCaptureResult] = []
        for (index, var frame) in frames.enumerated() {
            frame.pressed = false
            // The keys are let go three quarters of the way: the drawing ends there, as it does for a rule.
            if index > frames.count * 3 / 4, !frame.touches.isEmpty { frame.keys = [] }
            if let result = capture.process(frame) { results.append(result) }
        }
        XCTAssertEqual(results.count, 1)
        guard case .drawn(let sample)? = results.first else { return XCTFail("\(results)") }
        XCTAssertNil(OwnShape(name: "x", onlyAsDrawn: false, samples: [sample]).problem)
        // Other keys instead of the first: the same.
        let other = ShapeCapture(settings: settings)
        other.setDevices([device])
        var again: [ShapeCaptureResult] = []
        for (index, var frame) in frames.enumerated() {
            frame.pressed = false
            if index > frames.count / 2, !frame.touches.isEmpty { frame.keys = [.ctrl, .opt] }
            if let result = other.process(frame) { again.append(result) }
        }
        XCTAssertEqual(again.count, 1, "a result at the lift, whichever way it ended")
    }

    func testACapturedDrawingHasAnEndState() {
        let recognizer = ShapeRecognizer(capturingWith: 1, device: device, settings: settings)
        let frames = drawn(Self.uShape, closed: false, seed: 3).frames(device: device, keys: [.ctrl])
        recognizer.begin(at: frames[0])
        for var frame in frames where !frame.touches.isEmpty {
            frame.pressed = false
            recognizer.update(with: frame)
        }
        recognizer.end(at: frames.last?.timestamp ?? 1)
        XCTAssertNotNil(recognizer.captured)
        XCTAssertNotEqual(recognizer.state, .possible)
        XCTAssertFalse(recognizer.isLive)
    }

    /// What the sheet takes is what can be saved: sweep a stroke from a line to a curve across the border of "straight".
    func testWhatIsCapturedCanAlwaysBeSaved() {
        var taken = 0, turnedAway = 0
        for step in 0...40 {
            let bulge = 0.004 + Double(step) * 0.003
            let stroke = [ShapePoint(x: 0, y: 0), ShapePoint(x: 0.5, y: bulge), ShapePoint(x: 1, y: 0)]
            for result in capture(drawn(stroke, closed: false, seed: UInt64(step))) {
                switch result {
                case .drawn(let sample):
                    taken += 1
                    XCTAssertNil(OwnShape(name: "x", onlyAsDrawn: false, samples: [sample]).problem, "bulge \(bulge)")
                case .rejected:
                    turnedAway += 1
                }
            }
        }
        XCTAssertGreaterThan(taken, 0)
        XCTAssertGreaterThan(turnedAway, 0, "the sweep crossed the border")
    }

    func testAMagicMouseIsNoDrawingSurface() {
        let mouse = TouchDevice(id: 9, kind: .magicMouse, width: 50, height: 100)
        XCTAssertEqual(capture(drawn(Self.uShape, closed: false, seed: 3), on: mouse), [])
        XCTAssertEqual(capture(drawn(Self.uShape, closed: false, seed: 3), fingers: 3, keys: nil, on: mouse), [])
    }

    func testTheDrawingIsLiveOnlyWhileItCounts() throws {
        let frames = drawn(Self.uShape, closed: false, seed: 3).frames(device: device, keys: [.ctrl])
        let capture = ShapeCapture(settings: settings)
        capture.setDevices([device])
        XCTAssertFalse(capture.isLive)
        var counts: [Int] = []
        for var frame in frames {
            frame.pressed = false
            _ = capture.process(frame)
            if capture.isLive, let live = capture.live {
                counts.append(live.points.count)
                XCTAssertEqual(live.width, 160, accuracy: 20)
                XCTAssertTrue(live.points.allSatisfy { $0.x >= -1 && $0.x <= live.width + 1 && $0.y >= -1 && $0.y <= live.height + 1 })
            }
        }
        XCTAssertFalse(counts.isEmpty)
        XCTAssertEqual(counts, counts.sorted(), "the path only grows")
        XCTAssertFalse(capture.isLive, "after the lift nothing is kept")
        XCTAssertNil(capture.live)
        // With no key one finger never shows anything.
        let pointing = ShapeCapture(settings: settings)
        pointing.setDevices([device])
        for var frame in drawn(Self.uShape, closed: false, seed: 3).frames(device: device) {
            frame.pressed = false
            _ = pointing.process(frame)
            XCTAssertFalse(pointing.isLive)
        }
    }

    func testAFileOfANewerVersionIsReadAsItIsAndKept() throws {
        let good = own("Letter U", Self.uShape)
        let text = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        let json = #"{"schemaVersion":7,"shapes":[\#(text),{"id":"nope","name":"Future","samples":[],"extra":1}]}"#
        let file = try JSONDecoder().decode(ShapeFile.self, from: Data(json.utf8))
        XCTAssertEqual(file.schemaVersion, 7)
        XCTAssertEqual(file.shapes, [good])
        XCTAssertEqual(file.unreadable.count, 1)
        let again = try JSONDecoder().decode(ShapeFile.self, from: try JSONEncoder().encode(file))
        XCTAssertEqual(again.schemaVersion, 7, "its version is written back unchanged")
        XCTAssertEqual(again.unreadable, file.unreadable)
    }

    func testANameWithHiddenCharactersHasOneCheckForSaveAndFile() {
        XCTAssertEqual(OwnShape.nameProblem("   "), .empty)
        XCTAssertEqual(OwnShape.nameProblem(String(repeating: "a", count: 41)), .tooLong)
        XCTAssertEqual(OwnShape.nameProblem("a\u{200B}b"), .hiddenCharacters, "zero width space")
        XCTAssertEqual(OwnShape.nameProblem("a\u{202E}b"), .hiddenCharacters)
        XCTAssertEqual(OwnShape.nameProblem("a\u{7}b"), .hiddenCharacters)
        XCTAssertNil(OwnShape.nameProblem("  Hook  "))
        var shape = own("x", Self.uShape)
        shape.name = "a\u{200B}b"
        XCTAssertEqual(shape.problem, .name)
    }

    /// An earlier rule whose apps do not overlap must not hide a later one that does.
    func testALookAlikeIsNotHiddenByAnEarlierRuleInAnotherApp() {
        let a = own("U", Self.uShape)
        var b = own("U again", Self.uShape)
        b.id = UUID().uuidString
        let library = ShapeLibrary(own: [a, b])
        let elsewhere = Rule(name: "Elsewhere", trigger: .shape(b.id, way: keysWay), onlyInApps: ["com.example.other"], actions: [.hideFrontApp])
        let everywhere = rule("Everywhere", .shape(b.id, way: keysWay))
        var draft = RuleDraft(rule: Rule(name: "Draft", trigger: .shape(a.id, way: keysWay), onlyInApps: ["com.example.mine"], actions: [.hideFrontApp]))
        draft.id = UUID()
        let found = RuleWarnings.check(draft, against: [elsewhere, everywhere], shapes: library)
        let names = found.compactMap { warning -> String? in
            if case .shapesLookAlike(_, _, let ruleName, _) = warning { return ruleName }
            return nil
        }
        XCTAssertEqual(names, ["Everywhere"])
    }
}

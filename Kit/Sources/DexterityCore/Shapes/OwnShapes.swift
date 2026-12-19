import Foundation

/// Why a shape in `shapes.json` cannot be used (ADR-0046, ADR-0030). Fixed words, never a value from the file (ADR-0015):
/// a name or a point may be anything.
public enum OwnShapeProblem: String, Error, Hashable, Sendable {
    case id = "id: not a UUID"
    case duplicateID = "id: used by an earlier shape"
    case name = "name: empty, too long or holds control characters"
    case samples = "samples: one to three needed"
    case points = "samples: each needs 8 to 256 points"
    case notNumbers = "samples: a point is not two finite numbers"
    case degenerate = "samples: a drawing has no size, or is a straight line"
}

/// What is wrong with a name (the sheet says which, in words; the file only says `OwnShapeProblem.name`).
public enum OwnShapeNameProblem: Hashable, Sendable {
    case empty
    case tooLong
    /// A control, invisible or direction-changing character.
    case hiddenCharacters
}

/// A shape the user drew (ADR-0046): a name and one to three drawings of it, each as points in the unit box (0…1, y up).
/// Read from and written to `shapes.json`; a rule names it by `id`.
public struct OwnShape: Hashable, Sendable, Codable, Identifiable {
    /// The most characters of a name.
    public static let maxNameLength = 40
    public static let maxSamples = 3
    public static let pointCountRange = 8...256
    /// Points are written with this many decimals: a drawing is not a measurement.
    static let decimals = 1000.0

    /// A UUID, in capitals: how `UUID.uuidString` writes it. A rule's `shape` is the same text.
    public var id: String
    public var name: String
    /// The direction the shape was drawn in counts (an arrow drawn backwards is another thing), and the start of a closed
    /// shape is fixed.
    public var onlyAsDrawn: Bool
    public var samples: [[ShapePoint]]

    public init(id: String, name: String, onlyAsDrawn: Bool = false, samples: [[ShapePoint]]) {
        self.id = id
        self.name = name
        self.onlyAsDrawn = onlyAsDrawn
        self.samples = samples
    }

    /// A new shape with a new id.
    public init(name: String, onlyAsDrawn: Bool, samples: [[ShapePoint]]) {
        self.init(id: UUID().uuidString, name: name, onlyAsDrawn: onlyAsDrawn, samples: samples)
    }

    /// Whether `text` is an id an own shape can have: a UUID in capitals.
    public static func isID(_ text: String) -> Bool {
        UUID(uuidString: text)?.uuidString == text
    }

    /// The name as it is stored: no space at either end, one line.
    public static func clean(name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What is wrong with a name as it would be stored, or nil. The one check the sheet's Save button and `problem` share.
    public static func nameProblem(_ name: String) -> OwnShapeNameProblem? {
        let trimmed = clean(name: name)
        if trimmed.isEmpty { return .empty }
        if trimmed.count > maxNameLength { return .tooLong }
        if trimmed.unicodeScalars.contains(where: isHiddenOrControl) { return .hiddenCharacters }
        return nil
    }

    /// What is wrong with the shape, or nil if it can be used. Checked after reading and before saving.
    public var problem: OwnShapeProblem? {
        if !Self.isID(id) { return .id }
        if Self.nameProblem(name) != nil { return .name }
        guard (1...Self.maxSamples).contains(samples.count) else { return .samples }
        for sample in samples {
            guard Self.pointCountRange.contains(sample.count) else { return .points }
            for point in sample {
                guard point.x.isFinite, point.y.isFinite, abs(point.x) <= 1e6, abs(point.y) <= 1e6 else { return .notNumbers }
            }
            guard Self.isUsable(sample) else { return .degenerate }
        }
        // A shape that cannot be compared would be invisible, not deletable by its rules' sake, and take a slot.
        guard ShapeTemplate(id: id, samples: samples, onlyAsDrawn: onlyAsDrawn) != nil else { return .degenerate }
        return nil
    }

    static func isHiddenOrControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .unassigned, .privateUse, .surrogate: return true
        default: return false
        }
    }

    /// A drawing can be compared: it has a length and a size, and is not nearly a straight line (a swipe is never a
    /// shape, so a straight shape could never be drawn).
    static func isUsable(_ sample: [ShapePoint]) -> Bool {
        var path = ShapePath(capacity: sample.count, minStep: 0)
        for (index, point) in sample.enumerated() { path.add(x: point.x, y: point.y, at: Double(index)) }
        guard path.length > 0, path.extent > 1e-9 else { return false }
        return !path.isStraight(deviation: ShapeSettings().straightDeviation)
            && ShapeNormalizer.resample(xs: sample.map(\.x), ys: sample.map(\.y), count: ShapeSettings().pointCount) != nil
    }

    /// Whether a sample is one the sheet may take and the file may hold: as `problem` will judge it.
    static func isAcceptable(_ sample: [ShapePoint]) -> Bool {
        guard pointCountRange.contains(sample.count), isUsable(sample) else { return false }
        return ShapeTemplate(id: "draft", samples: [sample], onlyAsDrawn: false) != nil
    }

    /// A drawing, as the recognizer collected it (millimetres, y up, any size), made into a sample: `pointCount` points at
    /// equal distances, moved to the unit box and rounded. nil if it has no size.
    public static func sample(from drawing: [ShapePoint], count: Int = ShapeSettings().pointCount) -> [ShapePoint]? {
        guard let points = ShapeNormalizer.resample(xs: drawing.map(\.x), ys: drawing.map(\.y), count: count) else { return nil }
        var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
        for i in 0..<count {
            minX = min(minX, points[2 * i]); maxX = max(maxX, points[2 * i])
            minY = min(minY, points[2 * i + 1]); maxY = max(maxY, points[2 * i + 1])
        }
        let side = max(maxX - minX, maxY - minY)
        guard side > 1e-9, side.isFinite else { return nil }
        return (0..<count).map { i in
            ShapePoint(x: ((points[2 * i] - minX) / side * decimals).rounded() / decimals,
                       y: ((points[2 * i + 1] - minY) / side * decimals).rounded() / decimals)
        }
    }

    private enum CodingKeys: String, CodingKey { case id, name, onlyAsDrawn, samples }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // The id is written as `UUID().uuidString` writes it, or the rule's id and the file's could disagree.
        let rawID = try c.decode(String.self, forKey: .id)
        guard Self.isID(rawID) else { throw OwnShapeProblem.id }
        id = rawID
        name = Self.clean(name: try c.decode(String.self, forKey: .name))
        onlyAsDrawn = try c.decodeIfPresent(Bool.self, forKey: .onlyAsDrawn) ?? false
        // Read sample by sample and point by point, and stop at the limits: a file with a million points in it costs no more
        // than the limit.
        var list = try c.nestedUnkeyedContainer(forKey: .samples)
        var made: [[ShapePoint]] = []
        while !list.isAtEnd {
            guard made.count < Self.maxSamples else { throw OwnShapeProblem.samples }
            var sample = try list.nestedUnkeyedContainer()
            var points: [ShapePoint] = []
            while !sample.isAtEnd {
                guard points.count < Self.pointCountRange.upperBound else { throw OwnShapeProblem.points }
                var pair = try sample.nestedUnkeyedContainer()
                guard pair.count == 2 else { throw OwnShapeProblem.notNumbers }
                let x = try pair.decode(Double.self)
                let y = try pair.decode(Double.self)
                points.append(ShapePoint(x: x, y: y))
            }
            made.append(points)
        }
        samples = made
        if let problem { throw problem }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(Self.clean(name: name), forKey: .name)
        try c.encode(onlyAsDrawn, forKey: .onlyAsDrawn)
        try c.encode(samples.map { sample in sample.map { [$0.x, $0.y] } }, forKey: .samples)
    }
}

/// A shape in `shapes.json` that this version cannot read or use: kept as it was and written back, never used (ADR-0030).
public struct UnreadableShape: Hashable, Sendable {
    /// Its place in the file's `shapes` array when it was read.
    public var position: Int
    /// A fixed description (`OwnShapeProblem`), never a value from the file.
    public var reason: String
    /// The shape as it was in the file; nil only if it holds a number no Swift type can hold (such a shape cannot be
    /// written back and is left out when the file is saved; the backup taken before each save still has it).
    public var json: RawJSON?

    public init(position: Int, reason: String, json: RawJSON?) {
        self.position = position
        self.reason = reason
        self.json = json
    }
}

/// shapes.json (ADR-0046). Read shape by shape: one that cannot be read, or repeats an earlier one's id, goes to
/// `unreadable` instead of making the file broken, and is written back unchanged. A file that is not JSON, not an object
/// or whose `shapes` is not an array fails as a whole, like the others: it is moved aside.
public struct ShapeFile: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    /// The shapes that can be read, in the order of the file.
    public var shapes: [OwnShape]
    /// Shapes that cannot be read: never used, saved back as they were.
    public var unreadable: [UnreadableShape]

    public init(schemaVersion: Int = ConfigSchema.currentVersion, shapes: [OwnShape] = [], unreadable: [UnreadableShape] = []) {
        self.schemaVersion = schemaVersion
        self.shapes = shapes
        self.unreadable = unreadable
    }

    /// Readable shapes beyond `ShapeLibrary.maxOwnShapes`: kept, not used.
    public var unusedCount: Int { max(0, shapes.count - ShapeLibrary.maxOwnShapes) }

    private enum CodingKeys: String, CodingKey { case schemaVersion, shapes }

    private struct Slot: Decodable {
        let json: RawJSON?
        let result: Result<OwnShape, Error>

        init(from decoder: Decoder) throws {
            json = try? RawJSON(from: decoder)
            result = Result { try OwnShape(from: decoder) }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? ConfigSchema.currentVersion
        shapes = []
        unreadable = []
        guard c.contains(.shapes), try !c.decodeNil(forKey: .shapes) else { return }
        var list = try c.nestedUnkeyedContainer(forKey: .shapes)
        var seen = Set<String>(ReadyMadeShape.allCases.map(\.rawValue))
        var position = 0
        while !list.isAtEnd {
            let slot = try list.decode(Slot.self)
            switch slot.result {
            case .success(let shape) where seen.contains(shape.id):
                unreadable.append(UnreadableShape(position: position, reason: OwnShapeProblem.duplicateID.rawValue, json: slot.json))
            case .success(let shape):
                seen.insert(shape.id)
                shapes.append(shape)
            case .failure(let error):
                let reason = (error as? OwnShapeProblem)?.rawValue
                    ?? "not a shape: id, name or samples is missing or of the wrong kind"
                unreadable.append(UnreadableShape(position: position, reason: reason, json: slot.json))
            }
            position += 1
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        var list = c.nestedUnkeyedContainer(forKey: .shapes)
        for shape in shapes { try list.encode(shape) }
        // Shapes that could not be read go back as they were, after the others.
        for shape in unreadable.sorted(by: { $0.position < $1.position }) {
            if let json = shape.json { try list.encode(json) }
        }
    }
}

import Foundation

/// How fast a mouse's pointer goes (ADR-0067 point 5): the module's option `pointer` in modules/mouse.json. For every mouse;
/// trackpads are never touched.
public struct PointerSettings: Codable, Hashable, Sendable {
    public static let optionKey = "pointer"
    /// macOS's own range of "Tracking speed".
    public static let speeds: ClosedRange<Double> = 0...3

    /// The tracking speed. nil: as macOS has it.
    public var speed: Double?
    /// The pointer goes as far as the hand does, however fast it moves.
    public var withoutAcceleration: Bool
    /// How long the pointer rests in a corner or at an edge before its rule runs (ADR-0067 point 6). Not about speed, but
    /// about the pointer too.
    public var edgeRest: Double
    public static let edgeRests = [0.2, 0.4, 0.6, 1.0]

    public init(speed: Double? = nil, withoutAcceleration: Bool = false, edgeRest: Double = ScreenEdges.restTime) {
        self.edgeRest = Self.edgeRests.contains(edgeRest) ? edgeRest : ScreenEdges.restTime
        self.speed = speed.flatMap { $0.isFinite ? min(Self.speeds.upperBound, max(Self.speeds.lowerBound, $0)) : nil }
        self.withoutAcceleration = withoutAcceleration
    }

    public var changesSomething: Bool { speed != nil || withoutAcceleration }

    private enum Key: String, CodingKey { case speed, withoutAcceleration, edgeRest }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init(speed: (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? nil,
                  withoutAcceleration: (try? c.decodeIfPresent(Bool.self, forKey: .withoutAcceleration)) ?? false,
                  edgeRest: (try? c.decodeIfPresent(Double.self, forKey: .edgeRest)) ?? ScreenEdges.restTime)
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(PointerSettings.self, from: Data($0.utf8)) }
            ?? PointerSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        settings.options[Self.optionKey] = changesSomething || edgeRest != ScreenEdges.restTime
            ? (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } : nil
    }
}

import Foundation

/// What a mouse wheel does (ADR-0067 point 3): the module's option `scroll` in modules/mouse.json. A continuous flow
/// (trackpad, Magic Mouse) is never touched.
public struct ScrollSettings: Codable, Hashable, Sendable {
    public static let optionKey = "scroll"
    public static let steps: [Double] = [0.5, 1, 2, 3, 5]
    /// With the "faster" key a step goes this much further, with the "slower" key this much less.
    public static let fast = 3.0, slow = 1.0 / 3

    /// The wheel's direction turned round.
    public var reversed: Bool
    /// How far a step goes, as a multiple of macOS's.
    public var step: Double
    /// Keys held while turning the wheel. nil: nothing special.
    public var fasterKey: KeyModifier?
    public var slowerKey: KeyModifier?
    public var sidewaysKey: KeyModifier?
    public var zoomKey: KeyModifier?
    /// The page glides instead of jumping (ADR-0067 point 3).
    public var smooth: Bool
    /// Bundle ids of apps where the wheel is left as macOS has it.
    public var excludedApps: [String]

    public init(reversed: Bool = false, step: Double = 1, fasterKey: KeyModifier? = nil, slowerKey: KeyModifier? = nil,
                sidewaysKey: KeyModifier? = nil, zoomKey: KeyModifier? = nil, smooth: Bool = false, excludedApps: [String] = []) {
        (self.smooth, self.excludedApps) = (smooth, excludedApps)
        self.reversed = reversed
        self.step = step.isFinite ? min(5, max(0.5, step)) : 1
        (self.fasterKey, self.slowerKey, self.sidewaysKey, self.zoomKey) = (fasterKey, slowerKey, sidewaysKey, zoomKey)
    }

    private enum Key: String, CodingKey { case reversed, step, fasterKey, slowerKey, sidewaysKey, zoomKey, smooth, excludedApps }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func key(_ name: Key) -> KeyModifier? { (try? c.decodeIfPresent(KeyModifier.self, forKey: name)) ?? nil }
        self.init(reversed: (try? c.decodeIfPresent(Bool.self, forKey: .reversed)) ?? false,
                  step: (try? c.decodeIfPresent(Double.self, forKey: .step)) ?? 1,
                  fasterKey: key(.fasterKey), slowerKey: key(.slowerKey), sidewaysKey: key(.sidewaysKey), zoomKey: key(.zoomKey),
                  smooth: (try? c.decodeIfPresent(Bool.self, forKey: .smooth)) ?? false,
                  excludedApps: (try? c.decodeIfPresent([String].self, forKey: .excludedApps)) ?? [])
    }

    public init(settings: ModuleSettings) {
        self = settings.options[Self.optionKey].flatMap { try? JSONDecoder().decode(ScrollSettings.self, from: Data($0.utf8)) }
            ?? ScrollSettings()
    }

    public func write(into settings: inout ModuleSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        settings.options[Self.optionKey] = self == ScrollSettings()
            ? nil : (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// What becomes of one step of a wheel with these keys held.
    public enum Change: Equatable, Sendable {
        case pass
        /// The step is kept: Dexterity moves the page itself.
        case taken
        /// Zoom in (the wheel turned up) or out; the step itself is not passed on.
        case zoom(in: Bool)
        /// Both axes times `factor`, swapped if `sideways`; `drop` is the key that was meant for Dexterity, not the app.
        case scroll(factor: Double, sideways: Bool, drop: KeyModifier?)
    }

    /// `vertical` is positive when the wheel is turned away from the user (content moves down).
    public func change(vertical: Int, held: Set<KeyModifier>) -> Change {
        var factor = step * (reversed ? -1 : 1)
        var sideways = false
        var drop: KeyModifier?
        // Only one held key means something; with more the app gets them.
        if held.count == 1, let key = held.first {
            if key == zoomKey {
                return vertical == 0 ? .pass : .zoom(in: (vertical > 0) != reversed)
            }
            if key == fasterKey { factor *= Self.fast; drop = key }
            else if key == slowerKey { factor *= Self.slow; drop = key }
            else if key == sidewaysKey { sideways = true; drop = key }
        }
        if factor == 1 && !sideways && drop == nil { return .pass }
        return .scroll(factor: factor, sideways: sideways, drop: drop)
    }

    /// A count of lines times `factor`: never to nothing.
    public static func scaled(_ lines: Int64, by factor: Double) -> Int64 {
        guard lines != 0 else { return 0 }
        let value = Int64((Double(lines) * factor).rounded())
        return value != 0 ? value : (Double(lines) * factor > 0 ? 1 : -1)
    }
}

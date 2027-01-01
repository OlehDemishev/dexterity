import Foundation

/// The radial menu (roadmap step 6): up to eight of the user's rules around the pointer. The option `radialMenu` of
/// modules/radialmenu.json: the rules' ids, clockwise from the top.
public struct RadialMenuSettings: Codable, Hashable, Sendable {
    public static let optionKey = "radialMenu"
    public static let most = 8

    public var rules: [UUID]

    public init(rules: [UUID] = []) { self.rules = Array(rules.prefix(Self.most)) }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(rules: (try? values.decode([UUID].self, forKey: .rules)) ?? [])
    }

    public init(settings: ModuleSettings) {
        let data = settings.options[Self.optionKey].flatMap { $0.data(using: .utf8) }
        self = data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    public func write(into settings: inout ModuleSettings) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        settings.options[Self.optionKey] = String(data: data, encoding: .utf8)
    }
}

public struct RadialMenuItem: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) { (self.id, self.name) = (id, name) }
}

public struct RadialMenuState: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var settings: RadialMenuSettings
    /// The rules that may be put on the menu.
    public var choices: [RadialMenuItem]

    public init(enabled: Bool = false, settings: RadialMenuSettings = RadialMenuSettings(), choices: [RadialMenuItem] = []) {
        (self.enabled, self.settings, self.choices) = (enabled, settings, choices)
    }
}

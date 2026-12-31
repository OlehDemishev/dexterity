import Foundation

/// "Microphone" (roadmap step 6, microphone tools): a sign while the microphone is off, and hold a key to talk.
/// The option `microphone` of modules/microphone.json.
public struct MicrophoneSettings: Codable, Hashable, Sendable {
    public static let optionKey = "microphone"

    /// The key that lets the microphone on while it is held. Only keys that type nothing.
    public enum HoldKey: String, Codable, CaseIterable, Sendable {
        case none, rightCommand, rightOption, function

        public var keyCode: UInt16? {
            switch self {
            case .none: return nil
            case .rightCommand: return 54
            case .rightOption: return 61
            case .function: return 63
            }
        }

        /// The bit of the event flags that says this key, and no other, is down.
        public var flag: UInt64 {
            switch self {
            case .none: return 0
            case .rightCommand: return 0x10
            case .rightOption: return 0x40
            case .function: return 0x80_0000
            }
        }
    }

    public var sign: Bool
    public var holdKey: HoldKey

    public init(sign: Bool = true, holdKey: HoldKey = .none) {
        (self.sign, self.holdKey) = (sign, holdKey)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sign = (try? values.decode(Bool.self, forKey: .sign)) ?? true
        holdKey = (try? values.decode(HoldKey.self, forKey: .holdKey)) ?? .none
    }

    public init(settings: ModuleSettings) {
        let data = settings.options[Self.optionKey].flatMap { $0.data(using: .utf8) }
        self = data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    public func write(into settings: inout ModuleSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        settings.options[Self.optionKey] = String(data: data, encoding: .utf8)
    }
}

public struct MicrophoneState: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var settings: MicrophoneSettings

    public init(enabled: Bool = false, settings: MicrophoneSettings = MicrophoneSettings()) {
        (self.enabled, self.settings) = (enabled, settings)
    }
}

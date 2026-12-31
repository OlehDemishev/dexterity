import Foundation

/// What the `dex` command line asks of the running app (ADR-0069). Any program of the user can send it and Dexterity holds
/// Accessibility, so there is nothing here that a program could not do without Dexterity or that a `dexterity://` link could
/// not ask: rules that allow being run from outside, the state, and Keep Awake.
public enum DexRequest: Equatable, Sendable {
    case status
    case list
    case run(name: String)
    case awake(KeepAwakeDuration)
    case sleep

    public static let usage = """
        usage: dex status
               dex list                  rules that allow being run from outside
               dex run <rule name>
               dex awake [15m|1h|2h]     keep the Mac awake, until switched off without a time
               dex sleep                 end that
        """

    public init?(arguments: [String]) {
        guard let first = arguments.first else { return nil }
        let rest = Array(arguments.dropFirst())
        switch (first, rest.count) {
        case ("status", 0): self = .status
        case ("list", 0): self = .list
        case ("sleep", 0): self = .sleep
        case ("awake", 0): self = .awake(.untilOff)
        case ("awake", 1):
            switch rest[0] {
            case "15m": self = .awake(.quarterHour)
            case "1h": self = .awake(.hour)
            case "2h": self = .awake(.twoHours)
            default: return nil
            }
        case ("run", 1) where !rest[0].isEmpty && rest[0].count <= 200: self = .run(name: rest[0])
        default: return nil
        }
    }
}

/// The app's answer: what to print, and whether the command did what was asked.
public struct DexReply: Codable, Equatable, Sendable {
    public var ok: Bool
    public var text: String

    public init(ok: Bool, text: String) {
        self.ok = ok
        self.text = text
    }
}

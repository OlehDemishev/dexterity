import Foundation

/// What the picker of "Set variable" shows: On, Off or "Another value" (#108). It is its own state, not read from the text each
/// time: typing "one" letter by letter passes through "on", and the picker must not jump to On meanwhile.
public struct VariableValueChoice: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case on, off, other }

    public private(set) var kind: Kind

    /// The choice a rule starts with: On or Off for those values, "Another value" for anything else.
    public init(value: String) {
        switch value {
        case VariableRules.on: kind = .on
        case VariableRules.off: kind = .off
        default: kind = .other
        }
    }

    /// The user picked in the picker. Returns the value the action has now: On and Off set theirs; "Another value" keeps a value that is
    /// there already (one that is neither on nor off) and starts empty otherwise.
    public mutating func pick(_ choice: Kind, current value: String) -> String {
        kind = choice
        switch choice {
        case .on: return VariableRules.on
        case .off: return VariableRules.off
        case .other: return value == VariableRules.on || value == VariableRules.off ? "" : value
        }
    }

    /// The user typed in the text field: "Another value" stays chosen, whatever the text is, until On or Off is picked.
    public mutating func edited() { kind = .other }
}

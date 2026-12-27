import Foundation

/// The steps of the action "Play macro" (#114, ADR-0061 part 2): keys, clicks and pauses, played in order. Pure. A macro is
/// written in the rules file as plain text. Its keys, places and apps are the user's own: never in a log, the status or a
/// problem report (ADR-0015).

/// Where the places of a macro's clicks are counted from.
public enum MacroOrigin: String, CaseIterable, Codable, Hashable, Sendable {
    /// The top left corner of the front window, read as each click is made.
    case window
    /// The top left corner of the main display (the one with the menu bar).
    case screen
    /// Where the pointer is when the macro starts.
    case pointer

    public var title: String {
        switch self {
        case .window: return Loc.string("Front window’s top left corner", comment: "Macro: a choice of the picker “Clicks are placed from”. Places are counted from the top left corner of the window in front.")
        case .screen: return Loc.string("Screen’s top left corner", comment: "Macro: a choice of the picker “Clicks are placed from”. Places are counted from the top left corner of the main display.")
        case .pointer: return Loc.string("Pointer’s place at the start", comment: "Macro: a choice of the picker “Clicks are placed from”. Places are counted from where the pointer is when the macro starts.")
        }
    }
}

/// One click: which button, where, and how many times (2 is a double click).
public struct MacroClick: Hashable, Sendable {
    public var button: MouseKeyButton
    /// Points right and down from the origin; negative is left and up.
    public var x: Double
    public var y: Double
    public var count: Int
    /// The bundle ID of the app the click is for; nil: any app.
    public var app: String?

    public init(button: MouseKeyButton = .left, x: Double = 0, y: Double = 0, count: Int = 1, app: String? = nil) {
        self.button = button
        self.x = x
        self.y = y
        self.count = count
        self.app = app
    }
}

public enum MacroStep: Hashable, Sendable {
    /// One key combination, down and up. `app` as in a click.
    case key(combo: KeyCombo, app: String?)
    case click(MacroClick)
    case pause(seconds: Double)

    /// The app the step is for; nil: any, and always nil for a pause.
    public var app: String? {
        switch self {
        case .key(_, let app): return app
        case .click(let click): return click.app
        case .pause: return nil
        }
    }

    public func with(app: String?) -> MacroStep {
        switch self {
        case .key(let combo, _): return .key(combo: combo, app: app)
        case .click(var click):
            click.app = app
            return .click(click)
        case .pause: return self
        }
    }

    public var isPause: Bool {
        if case .pause = self { return true }
        return false
    }

    /// Within the limits a rules file may hold.
    public var isStorable: Bool {
        if let app, app.isEmpty || app.unicodeScalars.count > Macro.maxAppLength { return false }
        switch self {
        case .key:
            return true
        case .click(let click):
            return (1...Macro.maxClickCount).contains(click.count) && Macro.isPlace(click.x) && Macro.isPlace(click.y)
        case .pause(let seconds):
            return seconds.isFinite && seconds >= 0 && seconds <= Macro.maxPause
        }
    }
}

public struct Macro: Hashable, Sendable {
    public static let maxSteps = 200
    /// One pause, and all of them together, in seconds.
    public static let maxPause = 30.0
    public static let maxTotalPause = 600.0
    public static let maxClickCount = 3
    /// Farther than this from the origin is on no display.
    public static let maxPlace = 100_000.0
    public static let maxAppLength = 255

    public var steps: [MacroStep]
    public var origin: MacroOrigin

    public init(steps: [MacroStep] = [], origin: MacroOrigin = .window) {
        self.steps = steps
        self.origin = origin
    }

    static func isPlace(_ value: Double) -> Bool { value.isFinite && abs(value) <= maxPlace }

    public var totalPause: Double {
        steps.reduce(0) { total, step in
            if case .pause(let seconds) = step { return total + seconds }
            return total
        }
    }

    /// Whether a rules file can hold it and read it back as it is: 1 to 200 steps, every value in its range.
    public var isStorable: Bool {
        (1...Self.maxSteps).contains(steps.count) && steps.allSatisfy(\.isStorable) && totalPause <= Self.maxTotalPause
    }

    // MARK: - Editing

    public mutating func move(at index: Int, by offset: Int) {
        let to = index + offset
        guard steps.indices.contains(index), steps.indices.contains(to) else { return }
        steps.swapAt(index, to)
    }

    public mutating func remove(at index: Int) {
        guard steps.indices.contains(index) else { return }
        steps.remove(at: index)
    }

    /// False if the macro is full.
    @discardableResult
    public mutating func append(_ step: MacroStep) -> Bool {
        guard steps.count < Self.maxSteps else { return false }
        steps.append(step)
        return true
    }
}

/// What becomes of the pauses of a macro (ADR-0061 part 2, point 3). The editor uses it, and the recorder will.
public enum MacroPauses: Hashable, Sendable {
    case keep
    case leaveOut
    /// One pause of this length between every two keys or clicks, and none before the first or after the last.
    case same(seconds: Double)

    /// The steps with their pauses as chosen. nil: the result would break a limit (too many steps, or pauses too long
    /// together), so nothing is changed.
    public func apply(to steps: [MacroStep]) -> [MacroStep]? {
        switch self {
        case .keep:
            return steps
        case .leaveOut:
            return steps.filter { !$0.isPause }
        case .same(let seconds):
            guard MacroStep.pause(seconds: seconds).isStorable else { return nil }
            var result: [MacroStep] = []
            for step in steps where !step.isPause {
                if !result.isEmpty { result.append(.pause(seconds: seconds)) }
                result.append(step)
            }
            let macro = Macro(steps: result)
            guard result.count <= Macro.maxSteps, macro.totalPause <= Macro.maxTotalPause else { return nil }
            return result
        }
    }
}

// MARK: - Reading and writing

// `{"origin":"window","steps":[{"key":{"combo":{…},"app":"…"}},{"click":{"button":"left","x":1,"y":2,"count":1}},{"pause":{"seconds":1}}]}`.
// Strict: a key this version does not know, a value out of range or an explicit null where a value is expected makes the
// rule unreadable (ADR-0030), so nothing is ever cut or played without a part of it.

private func strictContainer(_ decoder: Decoder, allowed: Set<String>) throws -> KeyedDecodingContainer<AnyCodingKey> {
    let container = try decoder.container(keyedBy: AnyCodingKey.self)
    guard container.allKeys.allSatisfy({ allowed.contains($0.stringValue) }) else {
        throw DecodingError.dataCorrupted(DecodingError.Context(
            codingPath: decoder.codingPath, debugDescription: "A macro holds a key this version does not know"))
    }
    return container
}

private func codingKey(_ name: String) -> AnyCodingKey { AnyCodingKey(stringValue: name)! }

private func corrupted(_ decoder: Decoder, _ description: String) -> DecodingError {
    DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: description))
}

extension Macro: Codable {
    public init(from decoder: Decoder) throws {
        let c = try strictContainer(decoder, allowed: ["origin", "steps"])
        var origin = MacroOrigin.window
        if c.contains(codingKey("origin")) {
            guard let known = MacroOrigin(rawValue: try c.decode(String.self, forKey: codingKey("origin"))) else {
                throw corrupted(decoder, "Unknown origin of a macro")
            }
            origin = known
        }
        var list = try c.nestedUnkeyedContainer(forKey: codingKey("steps"))
        // Counted before anything is read: a list of millions is not decoded to be refused.
        guard let count = list.count, (1...Self.maxSteps).contains(count) else {
            throw corrupted(decoder, "A macro needs 1 to 200 steps")
        }
        var steps: [MacroStep] = []
        while !list.isAtEnd { steps.append(try list.decode(MacroStep.self)) }
        self.init(steps: steps, origin: origin)
        guard isStorable else { throw corrupted(decoder, "A macro is out of its limits") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyCodingKey.self)
        try c.encode(origin.rawValue, forKey: codingKey("origin"))
        try c.encode(steps, forKey: codingKey("steps"))
    }
}

extension MacroStep: Codable {
    public init(from decoder: Decoder) throws {
        let outer = try strictContainer(decoder, allowed: ["key", "click", "pause"])
        guard outer.allKeys.count == 1, let kind = outer.allKeys.first else { throw corrupted(decoder, "A step is one thing") }
        let body = try outer.superDecoder(forKey: kind)
        func app(_ c: KeyedDecodingContainer<AnyCodingKey>) throws -> String? {
            c.contains(codingKey("app")) ? try c.decode(String.self, forKey: codingKey("app")) : nil
        }
        switch kind.stringValue {
        case "key":
            let c = try strictContainer(body, allowed: ["combo", "app"])
            _ = try strictContainer(try c.superDecoder(forKey: codingKey("combo")), allowed: ["key", "modifiers"])
            self = .key(combo: try c.decode(KeyCombo.self, forKey: codingKey("combo")), app: try app(c))
        case "click":
            let c = try strictContainer(body, allowed: ["button", "x", "y", "count", "app"])
            guard let button = MouseKeyButton(macroName: try c.decode(String.self, forKey: codingKey("button"))) else {
                throw corrupted(decoder, "Unknown mouse button")
            }
            self = .click(MacroClick(
                button: button,
                x: try c.decode(Double.self, forKey: codingKey("x")),
                y: try c.decode(Double.self, forKey: codingKey("y")),
                count: c.contains(codingKey("count")) ? try c.decode(Int.self, forKey: codingKey("count")) : 1,
                app: try app(c)))
        default:
            let c = try strictContainer(body, allowed: ["seconds"])
            self = .pause(seconds: try c.decode(Double.self, forKey: codingKey("seconds")))
        }
        guard isStorable else { throw corrupted(decoder, "A step of a macro is out of its limits") }
    }

    public func encode(to encoder: Encoder) throws {
        var outer = encoder.container(keyedBy: AnyCodingKey.self)
        switch self {
        case .key(let combo, let app):
            var c = outer.nestedContainer(keyedBy: AnyCodingKey.self, forKey: codingKey("key"))
            try c.encode(combo, forKey: codingKey("combo"))
            try c.encodeIfPresent(app, forKey: codingKey("app"))
        case .click(let click):
            var c = outer.nestedContainer(keyedBy: AnyCodingKey.self, forKey: codingKey("click"))
            try c.encode(click.button.macroName, forKey: codingKey("button"))
            try c.encode(click.x, forKey: codingKey("x"))
            try c.encode(click.y, forKey: codingKey("y"))
            try c.encode(click.count, forKey: codingKey("count"))
            try c.encodeIfPresent(click.app, forKey: codingKey("app"))
        case .pause(let seconds):
            var c = outer.nestedContainer(keyedBy: AnyCodingKey.self, forKey: codingKey("pause"))
            try c.encode(seconds, forKey: codingKey("seconds"))
        }
    }
}

extension MouseKeyButton {
    /// As a rules file writes it. Never renamed: files hold these words.
    public var macroName: String {
        switch self {
        case .left: return "left"
        case .right: return "right"
        case .middle: return "middle"
        }
    }

    public init?(macroName: String) {
        guard let button = Self.allCases.first(where: { $0.macroName == macroName }) else { return nil }
        self = button
    }

    public var macroTitle: String {
        switch self {
        case .left: return Loc.string("Left click", comment: "A click of the left mouse button (the normal click), a step of a macro.")
        case .right: return Loc.string("Right click", comment: "A click of the right mouse button, a step of a macro. Use the macOS term (secondary click) if your language uses it.")
        case .middle: return Loc.string("Middle click", comment: "Action: click the middle mouse button (the wheel) where the pointer is. Opens a link in a new tab in browsers. Also a default rule name.")
        }
    }
}

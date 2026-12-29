import Foundation

/// The keyboard the Keyboard section draws (#149, ADR-0058): the keys of a Mac keyboard with where they are, as data. A key is
/// known by its HID usage on the keyboard page (7), the number a remap names; `code` is the virtual key code a rule sees.
/// Physical positions on the US layout: what a key types depends on the layout selected.

public enum KeyboardForm: String, Sendable, CaseIterable {
    case ansi, iso
}

public struct BoardKey: Identifiable, Hashable, Sendable {
    /// Fn (the globe) is not on the keyboard page: hidutil cannot name it. It is drawn, and cannot be chosen (ADR-0058 point 5).
    public static let fnUsage: UInt32 = 0xFF_0003

    public let usage: UInt32
    /// Where it is, in key units (one letter key is 1 by 1).
    public let x, y, width, height: Double

    public var id: UInt32 { usage }
    public var isFn: Bool { usage == Self.fnUsage }

    public init(usage: UInt32, x: Double, y: Double, width: Double = 1, height: Double = 1) {
        self.usage = usage
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum BoardDirection: Sendable { case left, right, up, down }

public struct KeyboardBoard: Sendable {
    public let keys: [BoardKey]
    public let width: Double
    public let height: Double

    public func key(_ usage: UInt32) -> BoardKey? { keys.first { $0.usage == usage } }

    /// The key an arrow key moves to from `usage`: the nearest one that way, keys that overlap across the direction first.
    /// The key itself when there is none. Fn is passed over.
    public func neighbor(of usage: UInt32, _ direction: BoardDirection) -> UInt32 {
        guard let from = key(usage) else { return keys.first { !$0.isFn }?.usage ?? usage }
        let horizontal = direction == .left || direction == .right
        func center(_ k: BoardKey) -> (Double, Double) { (k.x + k.width / 2, k.y + k.height / 2) }
        let (fx, fy) = center(from)
        var best: (score: Double, usage: UInt32)?
        for other in keys where other.usage != usage && !other.isFn {
            let (ox, oy) = center(other)
            let along: Double
            switch direction {
            case .left: along = fx - ox
            case .right: along = ox - fx
            case .up: along = fy - oy
            case .down: along = oy - fy
            }
            guard along > 0.01 else { continue }
            let across = horizontal ? abs(oy - fy) : abs(ox - fx)
            // How far the two are apart across the direction, after their sizes: 0 while they overlap.
            let reach = horizontal ? (from.height + other.height) / 2 : (from.width + other.width) / 2
            let apart = max(0, across - reach + 0.01)
            // Sideways stays in the row: a key that does not overlap it is no neighbor.
            if horizontal, apart > 0 { continue }
            let score = apart * 100 + along + across * (horizontal ? 1 : 0.5)
            if best == nil || score < best!.score { best = (score, other.usage) }
        }
        return best?.usage ?? usage
    }

    /// The Mac's own keyboard, or with `fullSize` the keyboard with the extra block: F13 to F19, the navigation keys, the
    /// arrows and the number pad. `form` is the ANSI (US) or ISO (European) shape.
    public static func make(form: KeyboardForm, fullSize: Bool) -> KeyboardBoard {
        var keys: [BoardKey] = []
        func row(_ y: Double, _ items: [(UInt32, Double)], from start: Double = 0, height: Double = 1) {
            var x = start
            for (usage, width) in items {
                keys.append(BoardKey(usage: usage, x: x, y: y, width: width, height: height))
                x += width
            }
        }
        func ones(_ usages: [UInt32]) -> [(UInt32, Double)] { usages.map { ($0, 1) } }

        // Escape and F1-F12.
        row(0, [(0x29, 2.5)] + ones(Array(0x3A...0x45)))
        // Numbers. The top left key is ` on ANSI, § on ISO.
        let topLeft: UInt32 = form == .iso ? 0x64 : 0x35
        row(1, [(topLeft, 1)] + ones(Array(0x1E...0x27) + [0x2D, 0x2E]) + [(0x2A, 1.5)])
        let q: [UInt32] = [0x14, 0x1A, 0x08, 0x15, 0x17, 0x1C, 0x18, 0x0C, 0x12, 0x13]
        let a: [UInt32] = [0x04, 0x16, 0x07, 0x09, 0x0A, 0x0B, 0x0D, 0x0E, 0x0F, 0x33, 0x34]
        let z: [UInt32] = [0x1D, 0x1B, 0x06, 0x19, 0x05, 0x11, 0x10, 0x36, 0x37, 0x38]
        switch form {
        case .ansi:
            row(2, [(0x2B, 1.5)] + ones(q + [0x2F, 0x30, 0x31]))
            row(3, [(0x39, 1.75)] + ones(a) + [(0x28, 1.75)])
            row(4, [(0xE1, 2.25)] + ones(z) + [(0xE5, 2.25)])
        case .iso:
            row(2, [(0x2B, 1.5)] + ones(q + [0x2F]) + [(0x30, 1.25)])
            row(3, [(0x39, 1.75)] + ones(a + [0x31]))
            // Return is the tall key at the right of both rows.
            keys.append(BoardKey(usage: 0x28, x: 13.75, y: 2, width: 0.75, height: 2))
            // The extra key left of Z.
            row(4, [(0xE1, 1.25), (0x35, 1)] + ones(z) + [(0xE5, 2.25)])
        }
        if fullSize {
            row(5, [(0xE0, 1.5), (0xE2, 1.25), (0xE3, 1.5), (0x2C, 6), (0xE7, 1.5), (0xE6, 1.25), (0xE4, 1.5)])
            let nav = 15.0
            row(0, ones([0x68, 0x69, 0x6A]), from: nav)
            // Fn is where the help key of a full-size keyboard is.
            row(1, ones([BoardKey.fnUsage, 0x4A, 0x4B]), from: nav)
            row(2, ones([0x4C, 0x4D, 0x4E]), from: nav)
            row(4, ones([0x52]), from: nav + 1)
            row(5, ones([0x50, 0x51, 0x4F]), from: nav)
            let pad = 18.5
            row(0, ones([0x6B, 0x6C, 0x6D, 0x6E]), from: pad)
            row(1, ones([0x53, 0x67, 0x54, 0x55]), from: pad)
            row(2, ones([0x5F, 0x60, 0x61, 0x56]), from: pad)
            row(3, ones([0x5C, 0x5D, 0x5E, 0x57]), from: pad)
            row(4, ones([0x59, 0x5A, 0x5B]), from: pad)
            row(5, [(0x62, 2), (0x63, 1)], from: pad)
            keys.append(BoardKey(usage: 0x58, x: pad + 3, y: 4, width: 1, height: 2))
            return KeyboardBoard(keys: keys, width: pad + 4, height: 6)
        }
        // The Mac's own bottom row: Fn, Control, Option, Command, Space, Command, Option and the arrows.
        row(5, [(BoardKey.fnUsage, 1), (0xE0, 1), (0xE2, 1), (0xE3, 1.25), (0x2C, 5), (0xE7, 1.25), (0xE6, 1)])
        keys.append(BoardKey(usage: 0x50, x: 11.5, y: 5.5, height: 0.5))
        keys.append(BoardKey(usage: 0x52, x: 12.5, y: 5, height: 0.5))
        keys.append(BoardKey(usage: 0x51, x: 12.5, y: 5.5, height: 0.5))
        keys.append(BoardKey(usage: 0x4F, x: 13.5, y: 5.5, height: 0.5))
        return KeyboardBoard(keys: keys, width: 14.5, height: 6)
    }

    /// Every key any form of the drawing has, once each, Fn left out: what the window can speak of.
    public static let allUsages: [UInt32] = {
        var seen = Set<UInt32>()
        var result: [UInt32] = []
        for form in KeyboardForm.allCases {
            for full in [false, true] {
                for key in make(form: form, fullSize: full).keys where !key.isFn && seen.insert(key.usage).inserted {
                    result.append(key.usage)
                }
            }
        }
        return result
    }()
}

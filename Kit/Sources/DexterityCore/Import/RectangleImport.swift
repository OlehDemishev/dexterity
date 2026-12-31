import Foundation

/// Rectangle's "Export" file (RectangleConfig.json): the shortcuts of its window actions. Its other settings are not taken over.
extension AppImport {
    static func rectangle(_ root: [String: Any]) -> AppImport {
        var result = AppImport(source: .rectangle)
        let shortcuts = root["shortcuts"] as? [String: Any] ?? [:]
        for name in shortcuts.keys.sorted().prefix(maxEntries) {
            guard let entry = shortcuts[name] as? [String: Any], let code = entry["keyCode"] as? Int, code >= 0 else { continue }
            guard let action = rectangleAction(name) else {
                result.skipped.append(Skipped(name, .action))
                continue
            }
            guard let combo = combo(code: code, eventFlags: entry["modifierFlags"] as? Int ?? 0) else {
                result.skipped.append(Skipped(name, .keys))
                continue
            }
            result.take(.keyboardShortcut(combo: combo), [action], what: name)
        }
        return result
    }

    /// The names of `WindowAction.name` in Rectangle's sources.
    static func rectangleAction(_ name: String) -> Action? {
        let thirds: [String: SnapPosition] = [
            "firstThird": .leftThird, "lastThird": .rightThird, "firstTwoThirds": .leftTwoThirds, "lastTwoThirds": .rightTwoThirds
        ]
        if let position = thirds[name] ?? SnapPosition(rawValue: name) { return .snapWindow(position: position) }
        func area(_ columns: Int, _ rows: Int, _ x: Int, _ y: Int, _ width: Int = 1, _ height: Int = 1) -> Action {
            .snapToArea(area: GridArea(columns: columns, rows: rows, x: x, y: y, width: width, height: height))
        }
        /// "<row><column><size>" names, row by row, on a grid of this size.
        func cell(_ rows: [String], _ columns: [String], _ size: String) -> Action? {
            for (y, row) in rows.enumerated() {
                for (x, column) in columns.enumerated() where name == row + column + size {
                    return area(columns.count, rows.count, x, y)
                }
            }
            return nil
        }
        let three = ["Left", "Center", "Right"], four = ["Left", "CenterLeft", "CenterRight", "Right"]
        if let found = cell(["top", "middle", "bottom"], three, "Ninth") ?? cell(["top", "bottom"], four, "Eighth")
            ?? cell(["top", "middle", "bottom"], four, "Twelfth")
            ?? cell(["top", "upperMiddle", "lowerMiddle", "bottom"], four, "Sixteenth") { return found }
        switch name {
        case "firstFourth": return area(4, 1, 0, 0)
        case "secondFourth": return area(4, 1, 1, 0)
        case "thirdFourth": return area(4, 1, 2, 0)
        case "lastFourth": return area(4, 1, 3, 0)
        case "firstThreeFourths": return area(4, 1, 0, 0, 3)
        case "lastThreeFourths": return area(4, 1, 1, 0, 3)
        case "centerThreeFourths": return area(8, 1, 1, 0, 6)
        case "centerHalf": return area(4, 1, 1, 0, 2)
        case "centerTwoThirds": return area(6, 1, 1, 0, 4)
        case "topVerticalThird": return area(1, 3, 0, 0)
        case "middleVerticalThird": return area(1, 3, 0, 1)
        case "bottomVerticalThird": return area(1, 3, 0, 2)
        case "topVerticalTwoThirds": return area(1, 3, 0, 0, 1, 2)
        case "bottomVerticalTwoThirds": return area(1, 3, 0, 1, 1, 2)
        default: return nil
        }
    }

    /// A key code with the modifier bits of `NSEvent`. Nil for a key that is itself a modifier, or with Fn or Caps Lock held.
    static func combo(code: Int, eventFlags: Int) -> KeyCombo? {
        guard let key = UInt16(exactly: code), !modifierCodes.keys.contains(code) else { return nil }
        var modifiers: [KeyModifier] = []
        if eventFlags & 1 << 17 != 0 { modifiers.append(.shift) }
        if eventFlags & 1 << 18 != 0 { modifiers.append(.ctrl) }
        if eventFlags & 1 << 19 != 0 { modifiers.append(.opt) }
        if eventFlags & 1 << 20 != 0 { modifiers.append(.cmd) }
        return KeyCombo(key: KeyCodes.name(for: key), modifiers: modifiers)
    }

    /// Virtual key codes of the modifier keys, either side.
    static let modifierCodes: [Int: KeyModifier] = [
        55: .cmd, 54: .cmd, 56: .shift, 60: .shift, 58: .opt, 61: .opt, 59: .ctrl, 62: .ctrl
    ]
}

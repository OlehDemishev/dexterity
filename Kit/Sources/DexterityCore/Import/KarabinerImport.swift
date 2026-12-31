import Foundation

/// Karabiner-Elements' karabiner.json, the selected profile. A plain key to a plain key is a key remap; a key with modifiers that
/// sends one key or runs one command is a rule. Everything else (another tap or hold, variables, mouse keys) is listed, not taken.
extension AppImport {
    static func karabiner(_ profiles: [[String: Any]]) -> AppImport {
        var result = AppImport(source: .karabiner)
        guard let profile = profiles.first(where: { $0["selected"] as? Bool == true }) ?? profiles.first else { return result }
        result.takeSimple(profile["simple_modifications"], keyboards: .all)
        for device in (profile["devices"] as? [[String: Any]] ?? []).prefix(32) {
            let ids = device["identifiers"] as? [String: Any]
            guard let list = device["simple_modifications"] as? [[String: Any]], !list.isEmpty else { continue }
            guard let vendor = (ids?["vendor_id"] as? Int).flatMap(UInt32.init(exactly:)),
                  let product = (ids?["product_id"] as? Int).flatMap(UInt32.init(exactly:)) else {
                result.skipped.append(Skipped("devices", .condition))
                continue
            }
            result.takeSimple(list, keyboards: .device(vendor: vendor, product: product))
        }
        let complex = profile["complex_modifications"] as? [String: Any]
        for rule in (complex?["rules"] as? [[String: Any]] ?? []).prefix(maxEntries) {
            let described = rule["description"] as? String
            for manipulator in (rule["manipulators"] as? [[String: Any]] ?? []).prefix(100) {
                result.takeManipulator(manipulator, described: described)
                if result.rules.count + result.skipped.count >= Self.maxEntries { return result }
            }
        }
        return result
    }

    private mutating func takeSimple(_ list: Any?, keyboards: KeyboardTarget) {
        for entry in (list as? [[String: Any]] ?? []).prefix(Self.maxEntries) {
            let from = (entry["from"] as? [String: Any])?["key_code"] as? String
            // Written as a list, or in older files as one object.
            let targets = entry["to"] as? [[String: Any]] ?? (entry["to"] as? [String: Any]).map { [$0] } ?? []
            let to = targets.count == 1 ? targets[0]["key_code"] as? String : nil
            let what = "\(from ?? "?") → \(to ?? "?")"
            guard let from = from.flatMap(Self.karabinerKey), let to = to.flatMap(Self.karabinerKey),
                  KeyRemap.usageRange.contains(from.usage), KeyRemap.usageRange.contains(to.usage) else {
                skipped.append(Skipped(what, .keys))
                continue
            }
            addRemap(from: from.usage, to: to.usage, keyboards: keyboards)
        }
    }

    private mutating func addRemap(from: UInt32, to: UInt32, keyboards: KeyboardTarget) {
        guard from != to, !remaps.contains(where: { $0.fromUsage == from && $0.keyboards == keyboards }) else { return }
        remaps.append(KeyRemap(fromUsage: from, toUsage: to, keyboards: keyboards))
    }

    private mutating func takeManipulator(_ manipulator: [String: Any], described: String?) {
        let from = manipulator["from"] as? [String: Any] ?? [:]
        let fromName = from["key_code"] as? String
        let fallback = described ?? fromName ?? "?"
        guard manipulator["type"] as? String == "basic", let fromName, let key = Self.karabinerKey(fromName) else {
            skipped.append(Skipped(fallback, .trigger))
            return
        }
        let mandatory = (from["modifiers"] as? [String: Any])?["mandatory"] as? [String] ?? []
        let to = manipulator["to"] as? [[String: Any]] ?? []
        let written = to.count == 1 ? Set([to[0]["key_code"] as? String ?? ""] + (to[0]["modifiers"] as? [String] ?? [])) : []
        if fromName == "caps_lock", written.compactMap(Self.karabinerModifier).count == 4 {
            skipped.append(Skipped(fallback, .hyper))
            return
        }
        // What happens besides the one key or command cannot be taken over.
        let extras = ["to_if_alone", "to_if_held_down", "to_after_key_up", "to_delayed_action"]
        guard extras.allSatisfy({ manipulator[$0] == nil }), to.count == 1 else {
            skipped.append(Skipped(fallback, .action))
            return
        }
        var apps: [String]?
        for condition in manipulator["conditions"] as? [[String: Any]] ?? [] {
            let found = (condition["bundle_identifiers"] as? [String] ?? []).compactMap(Self.literal)
            guard condition["type"] as? String == "frontmost_application_if", apps == nil, !found.isEmpty,
                  found.count == (condition["bundle_identifiers"] as? [String])?.count, condition["file_paths"] == nil else {
                skipped.append(Skipped(fallback, .condition))
                return
            }
            apps = found
        }
        var modifiers: [KeyModifier] = []
        for name in mandatory {
            guard let modifier = Self.karabinerModifier(name) else {
                skipped.append(Skipped(fallback, .keys))
                return
            }
            modifiers.append(modifier)
        }
        // A modifier key or Caps Lock never arrives as a shortcut's key.
        let isSilent = Self.karabinerModifier(fromName) != nil || fromName == "caps_lock"
        let target = to[0]
        let outModifiers = target["modifiers"] as? [String] ?? []
        if let command = target["shell_command"] as? String, !isSilent {
            take(.keyboardShortcut(combo: KeyCombo(key: key.name, modifiers: modifiers)), [.runShell(command: command)],
                 apps: apps, what: fallback)
            return
        }
        guard let outName = target["key_code"] as? String, let out = Self.karabinerKey(outName) else {
            skipped.append(Skipped(fallback, .action))
            return
        }
        // A plain key for a plain key, everywhere: what hidutil does.
        if modifiers.isEmpty, outModifiers.isEmpty, apps == nil {
            if KeyRemap.usageRange.contains(key.usage), KeyRemap.usageRange.contains(out.usage) {
                addRemap(from: key.usage, to: out.usage, keyboards: .all)
            } else {
                skipped.append(Skipped(fallback, .keys))
            }
            return
        }
        let sent = outModifiers.compactMap(Self.karabinerModifier)
        guard !isSilent, sent.count == outModifiers.count, Self.karabinerModifier(outName) == nil else {
            skipped.append(Skipped(fallback, .keys))
            return
        }
        take(.keyboardShortcut(combo: KeyCombo(key: key.name, modifiers: modifiers)),
             [.sendShortcut(combo: KeyCombo(key: out.name, modifiers: sent))], apps: apps, what: fallback)
    }

    /// Karabiner names apps by regular expressions; only one that says exactly one id is taken: "^com\\.apple\\.Terminal$".
    static func literal(_ pattern: String) -> String? {
        guard pattern.hasPrefix("^"), pattern.hasSuffix("$"), pattern.count > 2 else { return nil }
        let id = pattern.dropFirst().dropLast().replacingOccurrences(of: "\\.", with: ".")
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" } ? id : nil
    }

    /// Either side counts: Dexterity's shortcuts do not tell them apart.
    static func karabinerModifier(_ name: String) -> KeyModifier? {
        switch name.replacingOccurrences(of: "left_", with: "").replacingOccurrences(of: "right_", with: "") {
        case "command", "gui": return .cmd
        case "option", "alt": return .opt
        case "control": return .ctrl
        case "shift": return .shift
        default: return nil
        }
    }

    /// Karabiner's key name → Dexterity's and the HID usage on the keyboard page.
    static func karabinerKey(_ name: String) -> (name: String, usage: UInt32)? {
        karabinerKeys[name].map { ($0.0, $0.1) }
    }

    private static let karabinerKeys: [String: (String, UInt32)] = {
        var table: [String: (String, UInt32)] = [:]
        for (index, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() { table[String(letter)] = (String(letter), 0x04 + UInt32(index)) }
        for (index, digit) in "1234567890".enumerated() { table[String(digit)] = (String(digit), 0x1E + UInt32(index)) }
        for number in 1...12 { table["f\(number)"] = ("f\(number)", 0x39 + UInt32(number)) }
        let rest: [(String, String, UInt32)] = [
            ("return_or_enter", "return", 0x28), ("escape", "escape", 0x29), ("delete_or_backspace", "delete", 0x2A), ("tab", "tab", 0x2B),
            ("spacebar", "space", 0x2C), ("hyphen", "minus", 0x2D), ("equal_sign", "equal", 0x2E), ("open_bracket", "leftbracket", 0x2F),
            ("close_bracket", "rightbracket", 0x30), ("backslash", "backslash", 0x31), ("semicolon", "semicolon", 0x33),
            ("quote", "quote", 0x34), ("grave_accent_and_tilde", "grave", 0x35), ("comma", "comma", 0x36), ("period", "period", 0x37),
            ("slash", "slash", 0x38), ("caps_lock", "capslock", 0x39), ("home", "home", 0x4A), ("page_up", "pageup", 0x4B),
            ("delete_forward", "forwarddelete", 0x4C), ("end", "end", 0x4D), ("page_down", "pagedown", 0x4E),
            ("right_arrow", "right", 0x4F), ("left_arrow", "left", 0x50), ("down_arrow", "down", 0x51), ("up_arrow", "up", 0x52),
            ("left_control", "keycode:59", 0xE0), ("left_shift", "keycode:56", 0xE1), ("left_option", "keycode:58", 0xE2),
            ("left_command", "keycode:55", 0xE3), ("right_control", "keycode:62", 0xE4), ("right_shift", "keycode:60", 0xE5),
            ("right_option", "keycode:61", 0xE6), ("right_command", "keycode:54", 0xE7)
        ]
        for (karabiner, name, usage) in rest { table[karabiner] = (name, usage) }
        return table
    }()
}

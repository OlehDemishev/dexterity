import Foundation

/// A BetterTouchTool preset (.bttpreset) or the JSON its "Copy JSON" gives. The numbers are the ones of its documentation
/// (docs.folivora.ai, Trigger and Action JSON Definitions). An entry with anything not understood is left out whole.
extension AppImport {
    static func betterTouchTool(_ content: [[String: Any]], bundleID: (String) -> String?) -> AppImport {
        var result = AppImport(source: .betterTouchTool)
        // A preset holds one group per app; "Copy JSON" holds the triggers themselves.
        var entries: [(app: String?, trigger: [String: Any])] = []
        for item in content {
            if let triggers = item["BTTTriggers"] as? [[String: Any]] {
                let id = item["BTTAppBundleIdentifier"] as? String
                let app = id == nil || id == "BT.G" || id?.isEmpty == true ? nil : id
                entries += triggers.map { (app, $0) }
            } else {
                entries.append((nil, item))
            }
        }
        for entry in entries.prefix(maxEntries) {
            result.takeBetterTouchTool(entry.trigger, app: entry.app, bundleID: bundleID)
        }
        return result
    }

    private mutating func takeBetterTouchTool(_ entry: [String: Any], app: String?, bundleID: (String) -> String?) {
        let kind = entry["BTTTriggerClass"] as? String ?? ""
        let number = entry["BTTTriggerType"] as? Int
        let described = (entry["BTTTriggerTypeDescription"] ?? entry["BTTTriggerTypeDescriptionReadOnly"]) as? String
        var what = described ?? number.map { "BetterTouchTool \($0)" } ?? kind

        let trigger: Trigger
        if kind == "BTTTriggerTypeKeyboardShortcut" {
            guard let code = entry["BTTShortcutKeyCode"] as? Int,
                  let combo = Self.combo(code: code, eventFlags: entry["BTTShortcutModifierKeys"] as? Int ?? 0) else {
                skipped.append(Skipped(what, .keys))
                return
            }
            trigger = .keyboardShortcut(combo: combo)
            what = combo.title
        } else if kind.hasPrefix("BTTTriggerTypeTouchpad"), let found = number.flatMap(Self.gesture) {
            trigger = found
            if described == nil { what = found.title }
        } else {
            skipped.append(Skipped(what, .trigger))
            return
        }
        // Keys that must be held for a gesture, and BetterTouchTool's conditions, have no counterpart: without them the rule would
        // run when it should not.
        if (entry["BTTRequiredModifierKeys"] as? Int ?? 0) != 0 || entry["BTTAdditionalConditions"] != nil {
            skipped.append(Skipped(what, .condition))
            return
        }

        var steps = entry["BTTActionsToExecute"] as? [[String: Any]] ?? []
        if entry["BTTPredefinedActionType"] != nil || entry["BTTShortcutToSend"] != nil { steps.insert(entry, at: 0) }
        var actions: [Action] = []
        for step in steps {
            // -1 and 366 ("continue with next action") do nothing by themselves.
            let type = step["BTTPredefinedActionType"] as? Int
            if (type == nil || type == -1 || type == 366), step["BTTShortcutToSend"] == nil { continue }
            switch Self.action(step, type: type, bundleID: bundleID) {
            case .success(let action): actions.append(action)
            case .failure(let failure):
                skipped.append(Skipped(what, failure.reason))
                return
            }
        }
        guard !actions.isEmpty else {
            skipped.append(Skipped(what, .action))
            return
        }
        let enabled = entry["BTTEnabled"] as? Int != 0 && entry["BTTEnabled2"] as? Int != 0
        take(trigger, actions, apps: app.map { [$0] }, enabled: enabled, what: what)
    }

    private struct Unread: Error { let reason: Reason }

    private static func action(_ step: [String: Any], type: Int?, bundleID: (String) -> String?) -> Result<Action, Unread> {
        func text(_ keys: String...) -> String? {
            // Some settings are one level down, as an object or as that object written as text.
            var data = step["BTTAdditionalActionData"] as? [String: Any]
            if data == nil, let written = step["BTTAdditionalActionData"] as? String {
                data = (try? JSONSerialization.jsonObject(with: Data(written.utf8))) as? [String: Any]
            }
            for key in keys {
                if let found = (step[key] ?? data?[key]) as? String, !found.isEmpty { return found }
            }
            return nil
        }
        func done(_ action: Action?, or reason: Reason = .action) -> Result<Action, Unread> {
            action.map { .success($0) } ?? .failure(Unread(reason: reason))
        }
        switch type {
        case nil, -1, 366, 264:
            return done(text("BTTShortcutToSend").flatMap(shortcut).map { .sendShortcut(combo: $0) }, or: .keys)
        case 1: return done(.middleClick)
        case 5: return done(.system(command: .missionControl))
        case 13: return done(.system(command: .sleepDisplay))
        case 19: return done(.snapWindow(position: .leftHalf))
        case 20: return done(.snapWindow(position: .rightHalf))
        case 21: return done(.snapWindow(position: .maximize))
        case 30: return done(.system(command: .ejectDisks))
        case 47: return done(.snapWindow(position: .nextDisplay))
        case 49:
            guard let path = text("BTTLaunchPath") else { return done(nil) }
            let id = path.contains("/") ? bundleID(path.hasPrefix("file://") ? URL(string: path)?.path ?? path : path) : path
            return done(id.map { .openApp(bundleID: $0) }, or: .appNotFound)
        case 59: return done(text("BTTOpenURL").map { .openURL(url: $0) })
        case 84: return done(.snapWindow(position: .restore))
        case 97: return done(.snapWindow(position: .center))
        case 137, 246: return done(text("BTTTerminalCommand").map { .runShell(command: $0) })
        case 156: return done(.system(command: .emptyTrash))
        case 158: return done(.system(command: .lockScreen))
        case 172, 195: return done(text("BTTAppleScriptString", "BTTInlineAppleScript").map { .runAppleScript(source: $0) })
        case 197: return done(.system(command: .toggleDarkMode))
        default: return done(nil)
        }
    }

    /// "55,0": virtual key codes, the modifiers first. Nil unless there is exactly one key that is not a modifier.
    static func shortcut(_ written: String) -> KeyCombo? {
        var modifiers: [KeyModifier] = []
        var keys: [UInt16] = []
        for part in written.split(separator: ",") {
            guard let code = Int(part.trimmingCharacters(in: .whitespaces)) else { return nil }
            if let modifier = modifierCodes[code] {
                modifiers.append(modifier)
            } else if let key = UInt16(exactly: code), code != 63 {
                keys.append(key)
            } else {
                return nil
            }
        }
        guard keys.count == 1 else { return nil }
        return KeyCombo(key: KeyCodes.name(for: keys[0]), modifiers: modifiers)
    }

    private static func gesture(_ number: Int) -> Trigger? {
        func swipe(_ fingers: Int, _ direction: SwipeDirection) -> Trigger { .trackpadSwipe(fingers: fingers, direction: direction) }
        func tap(_ fingers: Int, _ zone: TapZone? = nil) -> Trigger { .trackpadTap(fingers: fingers, zone: zone) }
        switch number {
        case 100: return swipe(3, .left)
        case 101: return swipe(3, .right)
        case 102: return swipe(3, .up)
        case 103: return swipe(3, .down)
        case 105: return swipe(4, .left)
        case 106: return swipe(4, .right)
        case 107: return swipe(4, .down)
        case 108: return swipe(4, .up)
        case 128: return swipe(5, .left)
        case 129: return swipe(5, .right)
        case 130: return swipe(5, .down)
        case 131: return swipe(5, .up)
        case 159: return swipe(2, .left)
        case 160: return swipe(2, .right)
        case 161: return swipe(2, .up)
        case 162: return swipe(2, .down)
        case 165: return .trackpadEdgeSwipe(edge: .left)
        case 166: return .trackpadEdgeSwipe(edge: .right)
        case 167: return .trackpadEdgeSwipe(edge: .top)
        case 168: return .trackpadEdgeSwipe(edge: .bottom)
        case 104: return tap(3)
        case 110: return tap(4)
        case 111: return tap(5)
        case 173: return tap(2)
        case 122: return tap(1, .topLeftCorner)
        case 123: return tap(1, .topRightCorner)
        case 124: return tap(1, .topEdge)
        case 125: return tap(1, .bottomLeftCorner)
        case 126: return tap(1, .bottomRightCorner)
        case 127: return tap(1, .bottomEdge)
        case 134: return tap(1, .leftEdge)
        case 135: return tap(1, .rightEdge)
        case 139: return tap(3, .lower)
        case 140: return tap(3, .upper)
        case 163: return .trackpadDoubleTap(fingers: 3)
        case 169: return .trackpadDoubleTap(fingers: 4)
        case 179: return .trackpadDoubleTap(fingers: 2)
        case 208: return .trackpadDoubleTap(fingers: 1)
        case 112: return .trackpadClick(fingers: 3)
        case 121: return .trackpadClick(fingers: 4)
        case 141: return .trackpadClick(fingers: 5)
        case 174: return .trackpadClick(fingers: 2)
        case 157: return .trackpadClick(fingers: 1, zone: .bottomLeftCorner)
        case 158: return .trackpadClick(fingers: 1, zone: .bottomRightCorner)
        case 182: return .trackpadClick(fingers: 1, zone: .topLeftCorner)
        case 183: return .trackpadClick(fingers: 1, zone: .topRightCorner)
        case 170: return .trackpadForceClick(fingers: 3)
        case 171: return .trackpadForceClick(fingers: 4)
        case 172: return .trackpadForceClick(fingers: 5)
        case 175: return .trackpadForceClick(fingers: 2)
        case 203: return .trackpadForceClick(fingers: 1)
        case 115: return .trackpadPinch(fingers: 2, direction: .inward)
        case 116: return .trackpadPinch(fingers: 2, direction: .outward)
        case 117: return .trackpadRotate(fingers: 2, direction: .counterclockwise)
        case 118: return .trackpadRotate(fingers: 2, direction: .clockwise)
        case 113: return .trackpadTipTap(resting: 1, side: .left)
        case 114: return .trackpadTipTap(resting: 1, side: .right)
        case 132: return .trackpadTipTap(resting: 2, side: .left)
        case 133: return .trackpadTipTap(resting: 2, side: .right)
        case 136: return .trackpadTipTap(resting: 3, side: .left)
        case 137: return .trackpadTipTap(resting: 3, side: .right)
        default: return nil
        }
    }
}

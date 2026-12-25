import Foundation

extension Trigger {
    /// A shape drawn the way `way` says (ADR-0046); the keys of a way with none are left out, so that it equals what a
    /// file without `modifiers` decodes to.
    public static func shape(_ id: String, way: ShapeWay) -> Trigger {
        .trackpadShape(shape: id, fingers: way.fingers, modifiers: way.keys.isEmpty ? nil : way.keys)
    }

    /// A drawn shape (#61).
    public var isShape: Bool {
        if case .trackpadShape = self { return true }
        return false
    }

    /// The shape id and the way of a drawn shape's trigger; nil for any other.
    public var shapeAndWay: (shape: String, way: ShapeWay)? {
        guard case .trackpadShape(let shape, let fingers, let modifiers) = self else { return nil }
        return (shape, ShapeWay(fingers: fingers, keys: modifiers ?? []))
    }

    /// The trigger with one spelling: a shape's `modifiers` of none are nil, whichever way the file wrote them. A rule
    /// index and the recognizers compare triggers, so every trigger that comes from a file goes through this.
    public var canonical: Trigger {
        if let keys = keyPressCanonical { return keys }
        if let typed = typedParts { return .typed(typed.text, wordStart: typed.wordStart, exactCase: typed.exactCase) }
        guard case .trackpadShape(let shape, let fingers, let modifiers?) = self, modifiers.isEmpty else { return self }
        return .trackpadShape(shape: shape, fingers: fingers, modifiers: nil)
    }

    /// What a rule index files the trigger under, and what the key tap asks for: `canonical`, except that a shortcut on F13 to F20 written
    /// by name (`f13`) is filed under the name the tap builds for the key, `keycode:105`. The rule itself and its fingerprint keep
    /// the spelling the file has (main's fingerprint of it, so no approval is lost or changed); only the lookup is the same key.
    public var matchKey: Trigger {
        let trigger = canonical
        // An abbreviation that ignores case is one trigger however it is written.
        if let typed = trigger.typedParts, !typed.exactCase {
            return .typed(Abbreviation.folded(typed.text), wordStart: typed.wordStart, exactCase: false)
        }
        if case .keyboardShortcut(let combo) = trigger, let code = KeyCodes.readOnlyCode(named: combo.key) {
            return .keyboardShortcut(combo: KeyCombo(key: "keycode:\(code)", modifiers: combo.modifiers))
        }
        return trigger
    }

    /// Whether a drawn shape's way can be used (`ShapeWay.isValid`); true for every other trigger.
    public var hasUsableWay: Bool {
        guard hasUsableKeys else { return false }
        guard let (_, way) = shapeAndWay else { return true }
        return way.isValid
    }
}

extension Trigger {
    /// The same drawn shape with another way to begin, or another shape in the same way (the editor's pickers). Other
    /// triggers are returned unchanged.
    public func withShapeWay(_ way: ShapeWay) -> Trigger {
        guard let (shape, _) = shapeAndWay else { return self }
        return .shape(shape, way: way)
    }

    public func withShape(_ id: String) -> Trigger {
        guard let (_, way) = shapeAndWay else { return self }
        return .shape(id, way: way)
    }
}

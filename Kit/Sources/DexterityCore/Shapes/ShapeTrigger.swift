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
        // A shortcut on F13 to F20 written by name (`f13`) is the key `keycode:105`, the name every file had before they had one.
        if case .keyboardShortcut(let combo) = self, let code = KeyCodes.readOnlyCode(named: combo.key) {
            return .keyboardShortcut(combo: KeyCombo(key: "keycode:\(code)", modifiers: combo.modifiers))
        }
        guard case .trackpadShape(let shape, let fingers, let modifiers?) = self, modifiers.isEmpty else { return self }
        return .trackpadShape(shape: shape, fingers: fingers, modifiers: nil)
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

import Foundation

/// Where a finger is in its contact with the surface, as the multitouch device reports it (MTFinger.state).
/// Every reported finger counts as a touch (#53); 1- and 2-finger taps also need a finger that pressed on
/// the surface (`isContact`, #55).
public enum TouchPhase: String, Codable, Hashable, Sendable, CaseIterable {
    case notTracking, starting, hovering, making, touching, breaking, lingering, leaving
    /// A value this version does not know, from the device or from a newer recording.
    case unknown

    /// MultitouchSupport's numbers: 0 not tracking … 7 leaving the surface's range.
    public init(rawState: Int) {
        switch rawState {
        case 0: self = .notTracking
        case 1: self = .starting
        case 2: self = .hovering
        case 3: self = .making
        case 4: self = .touching
        case 5: self = .breaking
        case 6: self = .lingering
        case 7: self = .leaving
        default: self = .unknown
        }
    }

    public init(from decoder: Decoder) throws {
        self = TouchPhase(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    /// The finger is on the surface: making contact, touching, or just letting go. Not a finger that only
    /// hovers near it or has left it (#55).
    public var isContact: Bool {
        self == .making || self == .touching || self == .breaking
    }

    /// The finger presses on the surface and is not letting go yet (#55): a click seen in such a frame is the
    /// user's own, not the click macOS makes for tap to click when the finger lifts.
    public var isPressing: Bool {
        self == .making || self == .touching
    }
}

/// One finger in normalized coordinates (0…1, origin bottom-left).
public struct TouchPoint: Codable, Hashable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double
    /// Contact size as the device reports it (MTFinger.size, no unit). nil in recordings made before #53.
    public var size: Double?
    /// nil in recordings made before #53.
    public var phase: TouchPhase?

    public init(id: Int, x: Double, y: Double, size: Double? = nil, phase: TouchPhase? = nil) {
        self.id = id
        self.x = x
        self.y = y
        self.size = size
        self.phase = phase
    }
}

/// Everything one device reported at one moment. An empty `touches` means all its fingers lifted.
public struct TouchFrame: Codable, Hashable, Sendable {
    public var timestamp: Double
    public var touches: [TouchPoint]
    /// `TouchDevice.id` of the device that sent it. nil: one unnamed device (recordings made before #53,
    /// tests). Frames of different devices are never mixed in one touch session (`TouchSessions`).
    public var device: Int?
    /// A mouse button (left or right) was down when the frame arrived: a physical click (#55). Read by the
    /// trackpad module only while a 1- or 2-finger tap or a click (#56) is armed, a recording runs or the touch
    /// visualizer is open; nil when not read, and in recordings made before #55.
    public var pressed: Bool?
    /// The modifier keys held when the frame arrived (ADR-0046): only Control, Option, Shift and Command, never any
    /// other key. Read by the trackpad module only while a shape rule that begins with keys is armed or the touch
    /// visualizer is open; nil when not read, and in every recording made before. A recording made while they were
    /// read carries them, because a drawing with keys held cannot be replayed without them; one that cannot be
    /// read (a name this version does not know) is read as not there.
    public var keys: ModifierKeys?

    public init(timestamp: Double, touches: [TouchPoint], device: Int? = nil, pressed: Bool? = nil,
                keys: ModifierKeys? = nil) {
        self.timestamp = timestamp
        self.touches = touches
        self.device = device
        self.pressed = pressed
        self.keys = keys
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp, touches, device, pressed, keys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try c.decode(Double.self, forKey: .timestamp)
        touches = try c.decode([TouchPoint].self, forKey: .touches)
        device = try c.decodeIfPresent(Int.self, forKey: .device)
        pressed = try c.decodeIfPresent(Bool.self, forKey: .pressed)
        // Lenient: a list this version cannot read is no key state.
        keys = (try? c.decodeIfPresent(ModifierKeys.self, forKey: .keys)) ?? nil
    }

    public var centroid: (x: Double, y: Double) {
        guard !touches.isEmpty else { return (0, 0) }
        let n = Double(touches.count)
        return (touches.reduce(0) { $0 + $1.x } / n, touches.reduce(0) { $0 + $1.y } / n)
    }

    /// Mean distance of fingers from the centroid. Its change over time is a pinch.
    public var spread: Double {
        guard touches.count > 1 else { return 0 }
        let c = centroid
        let total = touches.reduce(0.0) { sum, t in
            let dx = t.x - c.x
            let dy = t.y - c.y
            return sum + (dx * dx + dy * dy).squareRoot()
        }
        return total / Double(touches.count)
    }
}

/// A multitouch device as touch sessions and recordings see it (#53). Nothing in it identifies the
/// hardware or its owner: no serial number, address or name (ADR-0015; recordings go into public issues).
public struct TouchDevice: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case builtInTrackpad, magicTrackpad, magicMouse, unknown

        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }

        /// Magic Mouse family ids, from open-source MultitouchSupport users (Jitouch, MiddleClick).
        static let magicMouseFamilies: ClosedRange<Int> = 112...113
        /// Magic Trackpad family ids; this Mac's Magic Trackpad (2) reports 129.
        static let magicTrackpadFamilies: ClosedRange<Int> = 128...130

        /// What a device is, from what MultitouchSupport and the IORegistry say. Each fact may be
        /// missing (a private symbol gone after a macOS update); with none of them it is `.unknown`.
        /// - Parameters:
        ///   - builtIn: MTDeviceIsBuiltIn.
        ///   - familyID: MTDeviceGetFamilyID.
        ///   - driverClass: IORegistry class of the device's parent, e.g. AppleMultitouchTrackpadHIDEventDriver
        ///     or AppleMultitouchMouseHIDEventDriver. Kept for models whose family id is not in the lists.
        public init(builtIn: Bool?, familyID: Int?, driverClass: String?) {
            let driver = driverClass?.lowercased() ?? ""
            if driver.contains("mouse") || familyID.map(Self.magicMouseFamilies.contains) == true {
                self = .magicMouse
            } else if builtIn == true {
                self = .builtInTrackpad
            } else if familyID.map(Self.magicTrackpadFamilies.contains) == true
                        || (builtIn == false && driver.contains("trackpad")) {
                self = .magicTrackpad
            } else {
                self = .unknown
            }
        }
    }

    /// Small number given when the device appears, unique while Dexterity runs; a device that
    /// reconnects gets a new one. Not a hardware id.
    public var id: Int
    public var kind: Kind
    /// Size of the touch surface in millimetres, if the device reports it.
    public var width: Double?
    public var height: Double?
    /// The trackpad has Force Touch: it can make a Force Click (#56; the IORegistry's `ForceSupported`). nil
    /// when the device does not say, and in recordings made before #56.
    public var forceTouch: Bool?

    public init(id: Int, kind: Kind, width: Double? = nil, height: Double? = nil, forceTouch: Bool? = nil) {
        self.id = id
        self.kind = kind
        self.width = width
        self.height = height
        self.forceTouch = forceTouch
    }
}

import Foundation

/// A recorded touch session for regression tests and bug reports (ADR-0007).
///
/// File format: JSON Lines (`.dexterity-touches.jsonl`).
///   line 1: header  {"format":"dexterity-touches","version":1,"expected":<Trigger or null>,"note":"…"}
///   line 2…: one TouchFrame per line
/// `expected` is what the recording should be recognized as; null means "must recognize nothing".
///
/// Since #53, all optional (absent in older recordings, which load unchanged): `devices` in the header
/// (kind and surface size of each device that sent frames, never a serial number, address or name),
/// `device` on a frame (its `TouchDevice.id`), `size` and `phase` on a finger.
public struct TouchRecording: Equatable, Sendable {
    public struct Header: Codable, Equatable, Sendable {
        public var format: String
        public var version: Int
        public var expected: Trigger?
        public var note: String?
        /// The devices the frames name, by `TouchDevice.id`. nil in recordings made before #53.
        public var devices: [TouchDevice]?

        public init(expected: Trigger?, note: String? = nil, devices: [TouchDevice]? = nil) {
            self.format = "dexterity-touches"
            self.version = 1
            self.expected = expected
            self.note = note
            self.devices = devices
        }
    }

    public var header: Header
    public var frames: [TouchFrame]

    public init(expected: Trigger?, note: String? = nil, devices: [TouchDevice]? = nil, frames: [TouchFrame]) {
        self.header = Header(expected: expected, note: note, devices: devices)
        self.frames = frames
    }

    public enum FormatError: Error, Equatable {
        case empty
        case wrongFormat(String)
    }

    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var lines = [String(decoding: try encoder.encode(header), as: UTF8.self)]
        for frame in frames {
            lines.append(String(decoding: try encoder.encode(frame), as: UTF8.self))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func decode(_ text: String) throws -> TouchRecording {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        guard let first = lines.first else { throw FormatError.empty }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: Data(first.utf8))
        guard header.format == "dexterity-touches" else { throw FormatError.wrongFormat(header.format) }
        let frames = try lines.dropFirst().map { try decoder.decode(TouchFrame.self, from: Data($0.utf8)) }
        var recording = TouchRecording(expected: header.expected, note: header.note, frames: frames)
        recording.header = header
        return recording
    }

    /// Replays the frames through touch sessions armed for `activeTriggers`, one per device as live
    /// input has them (#53); returns everything that fired. A tap still waiting for a second one at the end
    /// fires as the trackpad module's timer would make it (GestureArbiter rule 9).
    public func replay(activeTriggers: Set<Trigger>, settings: GestureSettings, shapes: ShapeLibrary = .readyMade,
                       rules: TouchRules? = nil) -> [Trigger] {
        let sessions = TouchSessions(settings: settings)
        sessions.configure(activeTriggers: activeTriggers, settings: settings, shapes: shapes)
        // Every device a frame names, with what the header says about it.
        let described = Dictionary((header.devices ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(frames.compactMap(\.device))
        sessions.setDevices(ids.sorted().map { described[$0] ?? TouchDevice(id: $0, kind: .unknown) })
        var fired: [Trigger] = []
        var last: [Int?: TouchFrame] = [:]
        for frame in frames {
            fired += sessions.processEvents(frame, shouldBegin: { _ in true }, rules: { rules }).compactMap(\.firedTrigger)
            last[frame.device] = frame
        }
        // A device whose recording ends with fingers down still gets its lift.
        let open = last.values.filter { !$0.touches.isEmpty }.sorted { ($0.device ?? -1) < ($1.device ?? -1) }
        for frame in open {
            let lift = TouchFrame(timestamp: frame.timestamp + 0.01, touches: [], device: frame.device)
            fired += sessions.processEvents(lift, shouldBegin: { _ in true }, rules: { rules }).compactMap(\.firedTrigger)
        }
        fired += sessions.expireWaitingTaps().compactMap(\.event.firedTrigger)
        return fired
    }
}

/// Collects frames while recording is on. Used by the trackpad module, on the input thread.
public final class TouchRecorder {
    public private(set) var frames: [TouchFrame] = []
    public let label: String?
    /// The devices that sent frames, by id; kept after a device is gone.
    private var devices: [Int: TouchDevice] = [:]
    /// Timestamp of the first frame, as the device gave it.
    private var origin: Double?

    public init(label: String?) {
        self.label = label
    }

    /// - Parameter device: what is known about the frame's device, for the header.
    public func append(_ frame: TouchFrame, device: TouchDevice? = nil) {
        // Store timestamps relative to the first frame so recordings are stable across machines. (Before
        // #53 the origin was read back from the stored first frame, which is 0: later frames kept their
        // absolute times.)
        let origin = self.origin ?? frame.timestamp
        self.origin = origin
        var stored = frame
        stored.timestamp = frame.timestamp - origin
        frames.append(stored)
        if let device, devices[device.id] == nil {
            devices[device.id] = device
        }
    }

    public func finish(expected: Trigger?) -> TouchRecording {
        let list = devices.values.sorted { $0.id < $1.id }
        return TouchRecording(expected: expected, note: label, devices: list.isEmpty ? nil : list, frames: frames)
    }
}

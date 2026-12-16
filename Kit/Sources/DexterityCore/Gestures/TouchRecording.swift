import Foundation

/// A recorded touch session for regression tests and bug reports (ADR-0007).
///
/// File format: JSON Lines (`.dexterity-touches.jsonl`).
///   line 1: header  {"format":"dexterity-touches","version":1,"expected":<Trigger or null>,"note":"…"}
///   line 2…: one TouchFrame per line
/// `expected` is what the recording should be recognized as; null means "must recognize nothing".
public struct TouchRecording: Equatable, Sendable {
    public struct Header: Codable, Equatable, Sendable {
        public var format: String
        public var version: Int
        public var expected: Trigger?
        public var note: String?

        public init(expected: Trigger?, note: String? = nil) {
            self.format = "dexterity-touches"
            self.version = 1
            self.expected = expected
            self.note = note
        }
    }

    public var header: Header
    public var frames: [TouchFrame]

    public init(expected: Trigger?, note: String? = nil, frames: [TouchFrame]) {
        self.header = Header(expected: expected, note: note)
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

    /// Replays the frames through an arbiter armed for `activeTriggers`; returns everything that fired.
    public func replay(activeTriggers: Set<Trigger>, settings: GestureSettings) -> [Trigger] {
        let arbiter = GestureArbiter(settings: settings)
        arbiter.configure(activeTriggers: activeTriggers, settings: settings)
        var fired: [Trigger] = []
        for frame in frames {
            fired += arbiter.process(frame)
        }
        // A recording that ends with fingers down still gets its lift.
        if let last = frames.last, !last.touches.isEmpty {
            fired += arbiter.process(TouchFrame(timestamp: last.timestamp + 0.01, touches: []))
        }
        return fired
    }
}

/// Collects frames while recording is on. Used by the trackpad module.
public final class TouchRecorder {
    public private(set) var frames: [TouchFrame] = []
    public let label: String?

    public init(label: String?) {
        self.label = label
    }

    public func append(_ frame: TouchFrame) {
        // Store timestamps relative to the first frame so recordings are stable across machines.
        let origin = frames.first?.timestamp ?? frame.timestamp
        frames.append(TouchFrame(timestamp: frame.timestamp - origin, touches: frame.touches))
    }

    public func finish(expected: Trigger?) -> TouchRecording {
        TouchRecording(expected: expected, note: label, frames: frames)
    }
}

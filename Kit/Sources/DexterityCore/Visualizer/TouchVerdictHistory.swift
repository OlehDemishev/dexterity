import Foundation

/// The verdicts the touch visualizer lists, newest first (#54, ADR-0037).
///
/// One entry per touch session: a session decided again (a slide that began, then another device in
/// between) is updated where it is, so no session is listed twice. A passing verdict (`TouchVerdict.isPassing`,
/// two fingers that only scrolled) at the top is replaced by the next one rather than pushed down.
public struct TouchVerdictHistory: Hashable, Sendable {
    public static let defaultLength = 6

    public private(set) var entries: [SessionVerdict] = []
    public let length: Int

    public init(length: Int = Self.defaultLength) {
        self.length = max(1, length)
    }

    /// Adds `verdict`. True when it is new or changed, so it should be announced (VoiceOver).
    @discardableResult
    public mutating func add(_ verdict: SessionVerdict) -> Bool {
        if let index = entries.firstIndex(where: { $0.session == verdict.session }) {
            guard entries[index] != verdict else { return false }
            entries[index] = verdict
            return true
        }
        if let first = entries.first, first.verdict.isPassing {
            entries[0] = verdict
        } else {
            entries.insert(verdict, at: 0)
        }
        if entries.count > length { entries.removeLast(entries.count - length) }
        return true
    }

    public mutating func clear() {
        entries = []
    }
}

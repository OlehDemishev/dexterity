import Foundation

/// What became of one step of a run (#79, ADR-0045).
public struct GestureCheckStepRecord: Hashable, Sendable {
    public var attempts: [GestureCheckAttempt] = []
    /// Touches that were no attempt (`GestureCheckJudge`: too few fingers, a click on a button).
    public var strayTouches = 0
    public var skipped = false
    public var answer: GestureCheckManualAnswer?
    /// The user's words about the step: the only free text of a run.
    public var note: String?
    /// The file name of the step's touch recording, in the run's folder.
    public var recording: String?

    public init() {}
}

/// How a step came out, for the summary and the results file.
public enum GestureCheckStepStatus: String, Codable, Hashable, Sendable {
    /// The run never got to it.
    case notReached
    /// Begun, not every touch made, none failed.
    case incomplete
    case passed
    /// At least one touch was not what the step asked for.
    case failed
    /// Watched only: every touch was made.
    case observed
    case skipped
    case works
    case doesNotWork
}

/// The gesture check's progress (#79, ADR-0045): which step, the touches judged so far, skip, back, stop. A value
/// with no timers and no I/O; the window drives it with the visualizer's updates and the user's buttons.
public struct GestureCheckRun: Hashable, Sendable {
    public let steps: [GestureCheckStep]
    /// The current step; `steps.count` once the last one is done.
    public private(set) var index = 0
    public private(set) var records: [GestureCheckStepRecord]
    /// Ended before the last step.
    public private(set) var stopped = false
    /// The latest touch judged in the current step and its verdict, for the window to show in its own words.
    public private(set) var lastVerdict: SessionVerdict?
    public private(set) var lastAttempt: GestureCheckAttempt?
    /// Touch sessions numbered up to this one began before the current step: they are not its attempts.
    private var boundary = 0
    /// The newest session number seen in an update.
    private var newestSession = 0
    /// Sessions of the current step already judged (a verdict comes in many updates).
    private var judged: Set<Int> = []

    /// The longest note kept, in characters.
    public static let maxNoteLength = 1000

    /// - Parameter session: the newest touch session the window has seen when the run starts. Touches up to it
    ///   were made before the run: the visualizer keeps showing the last verdict, and it is not the first
    ///   step's attempt.
    public init(steps: [GestureCheckStep] = GestureCheckPlan.standard, startingAfter session: Int = 0) {
        self.steps = steps
        records = Array(repeating: GestureCheckStepRecord(), count: steps.count)
        boundary = session
        newestSession = session
    }

    public var isFinished: Bool { stopped || index >= steps.count }

    public var current: GestureCheckStep? {
        isFinished ? nil : steps[index]
    }

    public var currentRecord: GestureCheckStepRecord? {
        isFinished ? nil : records[index]
    }

    /// What one update did to the run.
    public enum Event: Hashable, Sendable {
        /// A touch of the current step was judged.
        case attempt(GestureCheckAttempt)
        /// …and it was the step's last: the run moved on to the next step (or finished).
        case stepDone(GestureCheckAttempt)
        /// A touch that is no attempt.
        case stray
    }

    /// Looks at an update of the visualizer. A session is judged once, when it is over (its fingers lifted)
    /// and has a verdict: a verdict published while the fingers are still down may still learn what the check
    /// recognized at the lift.
    public mutating func observe(_ update: TouchVisualizerUpdate) -> Event? {
        newestSession = max(newestSession, update.session)
        guard let step = current, !step.isManual, let latest = update.latest, latest.session > boundary,
              !judged.contains(latest.session) else { return nil }
        let over = !(update.touching && update.session == latest.session)
        guard over else { return nil }
        judged.insert(latest.session)
        switch GestureCheckJudge.judge(step, latest) {
        case .stray:
            records[index].strayTouches += 1
            return .stray
        case .attempt(let attempt):
            records[index].attempts.append(attempt)
            lastVerdict = latest
            lastAttempt = attempt
            guard records[index].attempts.count >= step.repetitions else { return .attempt(attempt) }
            advance()
            return .stepDone(attempt)
        }
    }

    /// The touch recording of the current step was saved under this file name.
    public mutating func setRecording(_ name: String?, ofStep stepIndex: Int) {
        guard records.indices.contains(stepIndex) else { return }
        records[stepIndex].recording = name
    }

    /// Leaves the current step out and moves on. What was judged of it stays.
    public mutating func skip() {
        guard !isFinished else { return }
        if steps[index].isManual {
            records[index].answer = .skipped
        } else {
            records[index].skipped = true
        }
        advance()
    }

    /// The step before, from the start: what it had is dropped (its recording too, the window makes a new one),
    /// and so is what the step left had, which begins again from the start when it comes back.
    public mutating func back() {
        guard !stopped, index > 0 else { return }
        if index < steps.count { records[index] = GestureCheckStepRecord() }
        index -= 1
        records[index] = GestureCheckStepRecord()
        enterStep()
    }

    /// The current step from the start.
    public mutating func restartStep() {
        guard !isFinished else { return }
        records[index] = GestureCheckStepRecord()
        enterStep()
    }

    /// The user's answer to a manual step, with an optional note; moves on.
    public mutating func answer(_ answer: GestureCheckManualAnswer, note: String?) {
        guard let step = current, step.isManual else { return }
        records[index].answer = answer
        records[index].note = Self.cleaned(note)
        advance()
    }

    /// A note on the current step (automatic steps too), kept with the step.
    public mutating func setNote(_ note: String?) {
        guard !isFinished else { return }
        records[index].note = Self.cleaned(note)
    }

    /// Ends the run where it is. What was judged stays.
    public mutating func stop() {
        stopped = true
    }

    public func status(of stepIndex: Int) -> GestureCheckStepStatus {
        let step = steps[stepIndex], record = records[stepIndex]
        if let answer = record.answer {
            switch answer {
            case .works: return .works
            case .doesNotWork: return .doesNotWork
            case .skipped: return .skipped
            }
        }
        if record.attempts.contains(where: { $0.result == .failed }) { return .failed }
        if record.skipped { return .skipped }
        if step.isManual || record.attempts.isEmpty { return .notReached }
        guard record.attempts.count >= step.repetitions else { return .incomplete }
        return record.attempts.contains { $0.result == .observed } ? .observed : .passed
    }

    /// Per group, in plan order: how many steps passed, failed, were only watched, and were skipped or not done.
    public var summary: [GestureCheckGroupSummary] {
        var result: [GestureCheckGroupSummary] = []
        for (offset, step) in steps.enumerated() {
            if result.last?.group != step.group { result.append(GestureCheckGroupSummary(group: step.group)) }
            switch status(of: offset) {
            case .passed, .works: result[result.count - 1].passed += 1
            case .failed, .doesNotWork: result[result.count - 1].failed += 1
            case .observed: result[result.count - 1].observed += 1
            case .skipped, .notReached, .incomplete: result[result.count - 1].notDone += 1
            }
        }
        return result
    }

    // MARK: -

    private mutating func advance() {
        index += 1
        enterStep()
    }

    /// A step begins: touches that began before now are not its own.
    private mutating func enterStep() {
        boundary = newestSession
        judged = []
        lastVerdict = nil
        lastAttempt = nil
    }

    static func cleaned(_ note: String?) -> String? {
        guard let note else { return nil }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxNoteLength))
    }
}

/// One group's line of the summary.
public struct GestureCheckGroupSummary: Hashable, Sendable {
    public var group: GestureCheckGroup
    public var passed = 0
    public var failed = 0
    public var observed = 0
    /// Skipped, not reached or not finished.
    public var notDone = 0

    public init(group: GestureCheckGroup) {
        self.group = group
    }
}

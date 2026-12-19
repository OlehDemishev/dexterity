import AppKit
import Combine
import DexterityCore

/// The guided gesture check in the Touch Visualizer window (#79, ADR-0045). The steps, the judging and the
/// results are the core's (`GestureCheckRun`); this model only drives a run: it tells the engine, through
/// commands, what each step arms and whether rules are held back, records each automatic step's touches into
/// the run's folder, saves the results after every step, and ends the run on every way out: the last step,
/// Stop, closing the window, Quit or a restart.
final class GestureCheckModel: ObservableObject {
    /// The run under way or just ended; nil before the first one.
    @Published private(set) var run: GestureCheckRun?
    /// The run's folder, once results were saved there.
    @Published private(set) var folder: URL?
    /// The note typed for the current step.
    @Published var note = ""
    /// The last touch judged, with its verdict, shown until the next one; it may belong to the step before.
    @Published private(set) var lastAttempt: GestureCheckAttempt?
    @Published private(set) var lastVerdict: SessionVerdict?

    /// A run is under way: the window shows the step instead of the recording controls.
    var isRunning: Bool { run.map { !$0.isFinished } ?? false }
    /// A run ended and its summary is shown, until Done.
    var showsSummary: Bool { run?.isFinished ?? false }

    private var runName = ""
    private var started = Date()
    /// The step whose touches are being recorded, if any.
    private var recordingStep: Int?
    private unowned let app: AppModel
    private var shapeObservation: Set<AnyCancellable> = []
    /// The shapes Dexterity knows, to name a drawn shape (ADR-0046).
    var shapes: ShapeLibrary { app.shapes }

    init(app: AppModel) {
        self.app = app
        // A shape renamed, added or deleted while the check runs: the words that name it follow.
        app.$shapes
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &shapeObservation)
    }

    // MARK: - Starting and ending

    func start() {
        guard !isRunning else { return }
        // A recording made by hand ends first: the check makes its own.
        if app.status.recordingTouches { app.run(.stopTouchRecording, revealRecording: false) }
        started = Date()
        runName = GestureCheckRunName.make(started)
        folder = nil
        note = ""
        // What was touched in the window before now is not the first step's attempt.
        let seen = app.touchVisualizer.update
        run = GestureCheckRun(startingAfter: max(seen?.session ?? 0, seen?.latest?.session ?? 0))
        lastAttempt = nil
        lastVerdict = nil
        enterStep(announce: true)
    }

    /// Stop: what was done is saved, rules run again.
    func stop() {
        end(.stopped)
    }

    /// The window is closing or the app is quitting: the same as Stop, under its own name in the results.
    func end(_ ending: GestureCheckResults.Ending) {
        guard var current = run, !current.isFinished else { return }
        keepNote(in: &current)
        current.stop()
        run = current
        finish(ending)
    }

    /// The summary goes; the window is the visualizer again.
    func close() {
        guard !isRunning else { return }
        run = nil
        folder = nil
    }

    // MARK: - The user's buttons

    func skip() {
        change { $0.skip() }
    }

    func back() {
        // Back starts the step it leaves over: its touches so far are saved, as every recording is, but not
        // as that step's recording, which the step makes anew when it comes back.
        saveRecording(attach: false)
        change { $0.back() }
    }

    func answer(_ answer: GestureCheckManualAnswer) {
        let typed = note
        change { $0.answer(answer, note: typed) }
    }

    // MARK: - Touches

    /// An update of the visualizer. Main thread.
    func receive(_ update: TouchVisualizerUpdate) {
        guard var current = run, !current.isFinished else { return }
        // The note typed so far stays with its step, which this touch may end.
        keepNote(in: &current)
        guard let event = current.observe(update) else { return }
        run = current
        switch event {
        case .attempt(let attempt):
            show(attempt, update.latest)
        case .stepDone(let attempt):
            show(attempt, update.latest)
            stepChanged()
        case .stray:
            break
        }
    }

    // MARK: - Steps

    /// Runs `body` on the run; when it moved to another step, the old step's recording is saved and the new
    /// step begins.
    private func change(_ body: (inout GestureCheckRun) -> Void) {
        guard var current = run, !current.isFinished else { return }
        let before = current.index
        keepNote(in: &current)
        body(&current)
        run = current
        if current.index != before || current.isFinished {
            lastAttempt = nil
            lastVerdict = nil
            stepChanged()
        }
    }

    private func show(_ attempt: GestureCheckAttempt, _ verdict: SessionVerdict?) {
        lastAttempt = attempt
        lastVerdict = verdict
        announce([resultText(attempt.result), recognizedText(attempt.recognized)].joined(separator: "\n"))
    }

    private func stepChanged() {
        note = run?.currentRecord?.note ?? ""
        if run?.isFinished == true {
            finish(.finished)
        } else {
            enterStep(announce: true)
        }
    }

    /// The current step begins: the last step's recording is saved, the engine is told what to arm, and an
    /// automatic step records its touches under its id.
    private func enterStep(announce shouldAnnounce: Bool) {
        saveRecording()
        guard let current = run, let step = current.current else { return }
        if step.isManual {
            // Real rules, unpaused: what the user tries by hand must work as it always does.
            app.run(.setGestureCheck(arm: [], holdRules: false))
        } else {
            app.run(.setGestureCheck(arm: Array(step.arm), holdRules: true))
            if case .ok = app.run(.startTouchRecording(label: step.id, checkRun: runName)) {
                recordingStep = current.index
            }
        }
        saveResults(.inProgress)
        if shouldAnnounce { announce(stepText(step, index: current.index, of: current.steps.count)) }
    }

    /// The step's touches, saved in the run's folder; none is written for a step nobody touched in.
    private func saveRecording(attach: Bool = true) {
        guard let step = recordingStep else { return }
        recordingStep = nil
        // Not guarded by the status: it reaches the window a moment later, and a quick Skip must still stop.
        if case .recordingSaved(let path) = app.run(.stopTouchRecording, revealRecording: false, quiet: true), attach {
            run?.setRecording(URL(fileURLWithPath: path).lastPathComponent, ofStep: step)
        }
    }

    private func finish(_ ending: GestureCheckResults.Ending) {
        saveRecording()
        app.run(.setGestureCheck(arm: [], holdRules: false))
        saveResults(ending)
        if ending == .finished || ending == .stopped {
            announce(String(localized: "The gesture check is over. The results are saved.",
                            comment: "Gesture check: read by VoiceOver when a run ends."))
        }
    }

    /// The note typed so far stays with its step, also a step tried by hand that is left without an answer.
    private func keepNote(in current: inout GestureCheckRun) {
        current.setNote(note)
    }

    private func saveResults(_ ending: GestureCheckResults.Ending) {
        guard let current = run else { return }
        let info = Bundle.main.infoDictionary
        // Numbers only: `operatingSystemVersionString` is in the system's language, the file is in English.
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let results = GestureCheckResults.make(
            current, run: runName, started: started, saved: Date(), ending: ending,
            app: .init(version: info?["CFBundleShortVersionString"] as? String ?? "?",
                       build: info?["CFBundleVersion"] as? String ?? "?",
                       macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"))
        if case .gestureCheckSaved(let path) = app.run(.saveGestureCheck(run: runName, results: results)) {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    // MARK: - The summary's buttons

    func revealResults() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("results.txt")])
    }

    /// The plain text of the results file as saved, with the Mac's settings the engine filled in.
    func copyResults() {
        guard let folder, let text = try? String(contentsOf: folder.appendingPathComponent("results.txt"), encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Words

    /// What the check recognized in a touch, by the gesture's name in the trigger list.
    func recognizedText(_ recognized: Trigger?) -> String {
        if let trigger = recognized {
            return String(localized: "Recognized: \(trigger.title(shapes: app.shapes))",
                          comment: "Gesture check: what the check recognized in the last touch. The value is a gesture's name, e.g. “3-finger swipe up”.")
        }
        return String(localized: "Nothing recognized.", comment: "Gesture check: the check recognized no gesture in the last touch.")
    }

    func resultText(_ result: GestureCheckAttempt.Result) -> String {
        switch result {
        case .passed: return String(localized: "That was it.", comment: "Gesture check: the last touch was the gesture the step asks for (or, in a step of things that must not be recognized, nothing was).")
        case .failed: return String(localized: "That was not it.", comment: "Gesture check: the last touch was not what the step asks for.")
        case .observed: return String(localized: "Noted.", comment: "Gesture check: in a step that only watches, the last touch was written down.")
        }
    }

    func stepText(_ step: GestureCheckStep, index: Int, of count: Int) -> String {
        String(localized: "Step \(index + 1) of \(count): \(step.instruction)",
               comment: "Gesture check: read by VoiceOver when a step begins. The values: the step's number, how many there are, and what to do.")
    }

    /// VoiceOver hears each step and each attempt, as it hears the visualizer's verdicts.
    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled,
              let window = NSApp.windows.first(where: { $0.isVisible && $0.isKeyWindow }) else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }
}

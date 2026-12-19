import AppKit
import Combine
import DexterityCore

/// State of the Touch Visualizer window (#54, ADR-0037). Talks to the engine only through commands; the
/// updates come from `Engine.onTouchVisualizer`, at most one per screen refresh, only while the window is
/// open. Nothing here is written anywhere: when the window closes, the fingers, the trail and the verdicts
/// are dropped (ADR-0015).
final class TouchVisualizerModel: ObservableObject {
    /// The newest update: fingers, device, latest verdict.
    @Published private(set) var update: TouchVisualizerUpdate?
    /// The fingers' last positions; empty with Reduce Motion.
    @Published private(set) var trail = TouchTrail()
    /// The latest verdicts, newest first, one per touch session.
    @Published private(set) var history = TouchVerdictHistory()
    /// The shapes Dexterity knows, to name a drawn shape (ADR-0046).
    var shapes: ShapeLibrary { app.shapes }

    /// The name typed for the next touch recording.
    @Published var label = ""
    /// The recording this window saved last.
    @Published private(set) var savedRecording: URL?

    /// Set by the view from the environment: no trail, no motion.
    var reduceMotion = false {
        didSet { if reduceMotion { trail.clear() } }
    }

    private(set) var isOpen = false
    /// A touch recording was started from this window: closing it stops and saves the recording.
    private var startedRecording = false
    private let windowTracker = SceneWindowTracker()
    private unowned let app: AppModel
    private var shapeObservation: Set<AnyCancellable> = []
    /// The guided gesture check in this window (#79, ADR-0045).
    let gestureCheck: GestureCheckModel

    init(app: AppModel) {
        self.app = app
        gestureCheck = GestureCheckModel(app: app)
        windowTracker.onOpen = { [weak self] in self?.opened() }
        windowTracker.onClose = { [weak self] in self?.closed() }
        // A shape renamed, added or deleted while the window is open: the words that name it follow.
        app.$shapes
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &shapeObservation)
    }

    /// The window's NSWindow (#31): opening and closing are read from it.
    func attach(_ window: NSWindow) {
        windowTracker.attach(window)
    }

    private func opened() {
        isOpen = true
        app.run(.setTouchVisualizer(active: true))
    }

    private func closed() {
        isOpen = false
        // A run under way saves its step and its results and gives the rules back, before the feed stops.
        gestureCheck.end(.windowClosed)
        gestureCheck.close()
        app.run(.setTouchVisualizer(active: false))
        if startedRecording && app.status.recordingTouches {
            // Saved, not dropped; the menu says where.
            app.run(.stopTouchRecording, revealRecording: false)
        }
        startedRecording = false
        update = nil
        trail = TouchTrail()
        history.clear()
        savedRecording = nil
    }

    /// An update from the engine. Main thread.
    func receive(_ update: TouchVisualizerUpdate) {
        guard isOpen else { return }
        self.update = update
        if !reduceMotion {
            trail.add(update, on: surface(for: update))
        }
        // An update without fingers and without a verdict: the feed stopped or the device went. The
        // fingers go; the verdicts stay.
        if let latest = update.latest, history.add(latest), !gestureCheck.isRunning {
            announce(latest.verdict)
        }
        // During a check, VoiceOver hears the step's own words for each touch instead.
        gestureCheck.receive(update)
    }

    /// The surface the update's device has, with the user's settings.
    func surface(for update: TouchVisualizerUpdate?) -> TouchSurface {
        TouchSurface(device: update?.device, settings: app.gestures, borderZones: update?.borderZones ?? false)
    }

    /// VoiceOver says what was recognized and why, never where the fingers are. Each reason is read as the
    /// gesture's name, then the sentence, as the window shows them.
    private func announce(_ verdict: TouchVerdict) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let window = NSApp.windows.first(where: { $0.isVisible && $0.isKeyWindow }) else { return }
        let spoken = ([verdict.headline(shapes: shapes)] + verdict.misses.flatMap { [$0.kind.title, $0.miss.message(shapes: shapes)] }).joined(separator: "\n")
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: spoken,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    // MARK: - Recording (ADR-0007)

    var isRecording: Bool { app.status.recordingTouches }

    /// The name the recording gets, made safe for a file name; nil without one.
    var slug: String? { TouchRecordingLabel.slug(label) }

    func startRecording() {
        savedRecording = nil
        if case .ok = app.run(.startTouchRecording(label: slug)) {
            startedRecording = true
        }
    }

    func stopRecording() {
        startedRecording = false
        if case .recordingSaved(let path) = app.run(.stopTouchRecording, revealRecording: false) {
            savedRecording = URL(fileURLWithPath: path)
        }
    }

    func revealRecording() {
        if let savedRecording { NSWorkspace.shared.activateFileViewerSelecting([savedRecording]) }
    }

    // MARK: - What the window says above the surface

    var notices: [TouchVisualizerNotice] {
        let module = app.modules.first { $0.id == "trackpad" }
        return TouchVisualizerNotice.current(moduleEnabled: module?.enabled ?? false, moduleRunning: module?.running ?? false,
                                             devices: app.status.trackpadDevices, paused: app.status.paused)
    }

    /// The device touched last, by kind (with its number when several are connected).
    var deviceTitle: String? {
        update?.device?.title(numbered: app.status.trackpadDevices > 1)
    }
}

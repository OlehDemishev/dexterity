import AppKit
import DexterityCore

/// State of the "Report a Problem" window (#10, ADR-0015). Talks to the engine only through commands.
/// Nothing is sent from here: "Open GitHub Issue…" opens a prefilled page in the browser, and the user
/// still presses Submit there.
final class ProblemReportModel: ObservableObject {
    /// More than the link can ever hold (`IssueDraft.maxURLLength`); a pasted megabyte is cut here, so
    /// the window never builds drafts from it.
    static let maxWhatHappenedLength = 4000

    @Published private(set) var report: ProblemReport? { didSet { updateDraft() } }
    /// The newest touch recording, offered for the user to drag into the issue by hand.
    @Published private(set) var latestTouchRecording: URL? { didSet { updateDraft() } }
    @Published var whatHappened = "" {
        didSet {
            if whatHappened.count > Self.maxWhatHappenedLength {
                whatHappened = String(whatHappened.prefix(Self.maxWhatHappenedLength))
            } else if whatHappened != oldValue {
                updateDraft()
            }
        }
    }
    @Published var attachTouchRecording = false { didSet { updateDraft() } }
    /// The issue exactly as it will be opened: the window shows `draft.body`, the link carries it.
    /// Built once per change, not on every render.
    @Published private(set) var draft: IssueDraft?

    /// The window was opened by the user from the menu (activate the app) rather than after a crash
    /// (stay quiet: do not take the keyboard from whatever the user is typing in).
    private var openedByUser = false
    private var isWindowOpen = false
    /// The report's NSWindow (#31): closing it finishes the report.
    private let windowTracker = SceneWindowTracker()

    /// Opens the prefilled issue. A seam: nothing else in the app opens it.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Shows a recording in Finder.
    var revealFile: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        windowTracker.onClose = { [weak self] in self?.finish() }
    }

    /// Opens the window through `open` (SwiftUI's `openWindow`). All opening and closing goes through here
    /// and `attach`, not through `onAppear` and `onDisappear`: for a `Window` scene SwiftUI calls neither
    /// when the window is closed and opened again.
    func present(byUser: Bool, open: () -> Void) {
        refresh()
        // A crash found while the user is writing a report: it is in the window now, nothing to open.
        if isWindowOpen && !byUser { return }
        openedByUser = byUser
        isWindowOpen = true
        open()
        if byUser {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            // Only matters for a window that was open before; a new one comes through `attach`. SwiftUI
            // orders the window a moment after `openWindow` returns, so go after it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.showQuietly() }
        }
    }

    func windowAppeared() {
        isWindowOpen = true
        if report == nil { refresh() }
    }

    /// The NSWindow of the report, once it exists.
    func attach(_ window: NSWindow) {
        windowTracker.attach(window)
        showQuietly()
    }

    /// After a crash the app is not active, so the window would open behind the front app's window. Puts
    /// it in front without activating the app or making it key: it is seen, and the keyboard stays with
    /// the app the user is typing in.
    private func showQuietly() {
        if isWindowOpen && !openedByUser { windowTracker.window?.orderFrontRegardless() }
    }

    private func updateDraft() {
        draft = report?.issue(whatHappened: whatHappened,
                              touchRecordingAttached: attachTouchRecording && latestTouchRecording != nil)
    }

    /// Reads the report again. A crash in it is not marked shown here: only `finish()` does that, when
    /// the user closes the window or presses a button. If the app quits first, it is offered again.
    func refresh() {
        guard case .problemReport(let fresh, let recording) = app.run(.getProblemReport) else { return }
        // Keep a crash that is already on screen.
        report = report?.crash != nil && fresh.crash == nil ? report : fresh
        // The engine gives the file name only; the folder is the store's.
        latestTouchRecording = recording.map { app.engine.store.recordingsDirectory.appendingPathComponent($0) }
        if latestTouchRecording == nil { attachTouchRecording = false }
    }

    func openIssue() {
        guard let draft else { return }
        // Finder first, so the browser ends up in front.
        if attachTouchRecording, let latestTouchRecording {
            revealFile(latestTouchRecording)
        }
        openURL(draft.url)
    }

    /// The window is open with words the user typed: a restart would lose them (#51).
    var hasTypedText: Bool {
        isWindowOpen && !whatHappened.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func revealRecording() {
        if let latestTouchRecording { revealFile(latestTouchRecording) }
    }

    /// The window closed, sent or not: the crash it showed is never offered again, and the next report
    /// starts empty.
    func finish() {
        if let crash = report?.crash {
            app.run(.markCrashReportShown(crashDate: crash.date))
        }
        whatHappened = ""
        attachTouchRecording = false
        report = nil
        isWindowOpen = false
        openedByUser = false
    }
}

import AppKit
import DexterityCore

/// State of the "Report a Problem" window (#10, ADR-0015). Talks to the engine only through commands.
/// Nothing is sent from here: "Open GitHub Issue…" opens a prefilled page in the browser, and the user
/// still presses Submit there.
final class ProblemReportModel: ObservableObject {
    @Published private(set) var report: ProblemReport?
    /// The newest touch recording, offered for the user to drag into the issue by hand.
    @Published private(set) var latestTouchRecording: URL?
    @Published var whatHappened = ""
    @Published var attachTouchRecording = false
    /// The window was opened by the user from the menu (activate the app) rather than after a crash
    /// (stay quiet: do not take the keyboard from whatever the user is typing in).
    var openedByUser = false
    /// Set by the window. A crash counts as shown only once the window really shows it.
    var isWindowOpen = false

    /// Opens the prefilled issue. A seam: nothing else in the app opens it.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Shows a recording in Finder.
    var revealFile: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
    }

    /// The issue exactly as it will be opened: the window shows `draft.body`, the link carries it.
    var draft: IssueDraft? {
        report?.issue(whatHappened: whatHappened,
                      touchRecordingAttached: attachTouchRecording && latestTouchRecording != nil)
    }

    /// Reads the report again. A crash in it counts as shown from now on: it is offered once, whether
    /// the user sends it or not.
    func refresh() {
        guard case .problemReport(let fresh, let recording) = app.run(.getProblemReport) else { return }
        // Keep a crash that is already on screen: once marked shown, the engine no longer returns it.
        report = report?.crash != nil && fresh.crash == nil ? report : fresh
        latestTouchRecording = recording.map { URL(fileURLWithPath: $0) }
        if latestTouchRecording == nil { attachTouchRecording = false }
        if let crash = fresh.crash {
            app.run(.markCrashReportShown(crashDate: crash.date))
        }
    }

    func openIssue() {
        guard let draft else { return }
        openURL(draft.url)
        if attachTouchRecording, let latestTouchRecording {
            revealFile(latestTouchRecording)
        }
    }

    func revealRecording() {
        if let latestTouchRecording { revealFile(latestTouchRecording) }
    }

    /// Called when the window closes, sent or not: the next report starts empty.
    func reset() {
        whatHappened = ""
        attachTouchRecording = false
        report = nil
    }
}

import AppKit
import DexterityCore
import SwiftUI

/// What the views of the lock watch.
@MainActor
final class CleaningWindowState: ObservableObject {
    @Published var content = CleaningContent(locksPointer: false, secondsLeft: 0, commandProgress: 0)
}

private struct CleaningBlackView: View {
    @ObservedObject var state: CleaningWindowState
    let finish: () -> Void

    var body: some View {
        ZStack {
            Color.black
            CleaningContentView(content: state.content, finish: finish)
        }
    }
}

private struct CleaningLiveSignView: View {
    @ObservedObject var state: CleaningWindowState
    let finish: () -> Void

    var body: some View { CleaningSignView(content: state.content, finish: finish) }
}

/// A click on the button counts although the app is not in front.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The windows of the cleaning lock (#112, ADR-0060): black on every screen, or a small sign on the active one. They are on
/// screen before the lock takes hold and close with it. While they are up, their clock asks the engine for the time left ten
/// times a second; that question is also one of the three looks at the deadline.
@MainActor
final class CleaningWindows {
    private let read: () -> CleaningProgress?
    private let finish: () -> Void
    private let state = CleaningWindowState()
    private(set) var panels: [NSPanel] = []
    private var info: CleaningScreenInfo?
    private var timer: Timer?
    private var screenObserver: NSObjectProtocol?

    /// The screens to cover. A check replaces these three, so nothing is ever shown by one.
    var screens: () -> [NSScreen] = { NSScreen.screens }
    var activeScreen: () -> NSScreen? = { SequenceHintPanel.activeScreen() }
    var present: (NSPanel) -> Bool = { panel in
        panel.orderFrontRegardless()
        panel.display()
        return panel.isVisible
    }
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    init(read: @escaping () -> CleaningProgress?, finish: @escaping () -> Void) {
        self.read = read
        self.finish = finish
    }

    var content: CleaningContent { state.content }

    /// The engine's `onCleaningScreen`. True: the windows are on screen.
    func handle(_ screenState: CleaningScreenState) -> Bool {
        switch screenState {
        case .open(let info): return open(info)
        case .closed:
            close()
            return false
        }
    }

    private func open(_ info: CleaningScreenInfo) -> Bool {
        close()
        self.info = info
        state.content = CleaningContent(locksPointer: info.locksPointer, secondsLeft: info.duration, commandProgress: 0)
        guard build() else {
            close()
            return false
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Also while a menu or a slider tracks.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        announce(state.content.title + ". " + CleaningContent.hint)
        return true
    }

    func refresh() {
        guard let info, let running = read() else { return }
        let next = CleaningContent(locksPointer: info.locksPointer, secondsLeft: running.secondsLeft,
                                   commandProgress: running.commandProgress)
        if next != state.content { state.content = next }
    }

    /// Screens came or went: cover what is there now. With nothing to show them on, the lock ends.
    func screensChanged() {
        guard info != nil else { return }
        removePanels()
        if !build() { finish() }
    }

    private func build() -> Bool {
        guard let info else { return false }
        switch info.screen {
        case .black:
            let all = screens()
            guard !all.isEmpty else { return false }
            for screen in all {
                let panel = makePanel()
                panel.isOpaque = true
                panel.backgroundColor = .black
                panel.contentView = FirstClickHostingView(rootView: CleaningBlackView(state: state, finish: finish))
                (panel.contentView as? NSHostingView<CleaningBlackView>)?.sizingOptions = []
                panel.setFrame(screen.frame, display: false)
                panels.append(panel)
            }
        case .sign:
            guard let screen = activeScreen() else { return false }
            let panel = makePanel()
            panel.isOpaque = false
            panel.backgroundColor = .clear
            let host = FirstClickHostingView(rootView: CleaningLiveSignView(state: state, finish: finish))
            // Measured with the finished text; the digits of the clock are all as wide, so the size stays.
            let size = PanelSizing.measure(host)
            guard PanelSizing.isPlausible(size) else { return false }
            let area = screen.visibleFrame
            PanelSizing.apply(host: host, size: size, to: panel, wrap: { $0 },
                              origin: { NSPoint(x: floor(area.midX - $0.width / 2), y: floor(area.midY - $0.height / 2)) })
            panels.append(panel)
        }
        guard panels.allSatisfy(present) else {
            removePanels()
            return false
        }
        return true
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    private func removePanels() {
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels = []
    }

    private func close() {
        let wasOpen = info != nil && timer != nil
        info = nil
        timer?.invalidate()
        timer = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        removePanels()
        if wasOpen {
            announce(String(localized: "The cleaning lock has ended", comment: "Said by VoiceOver when the lock for cleaning the keyboard ends."))
        }
    }
}

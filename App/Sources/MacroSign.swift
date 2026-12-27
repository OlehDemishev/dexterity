import AppKit
import DexterityCore
import SwiftUI

/// What the sign says (#114, ADR-0061 part 2): that keys and clicks are being written down, for how long and how many steps.
struct MacroSignContent: Equatable {
    var seconds = 0
    var steps = 0

    static var title: String {
        String(localized: "Recording a macro", bundle: PanelSizing.resources, comment: "Title of the sign on every screen while a macro is being recorded.")
    }
    static var note: String {
        String(localized: "Your keys and clicks are being written down.", bundle: PanelSizing.resources, comment: "On the sign while a macro is being recorded.")
    }
    var counts: String {
        String(localized: "Seconds: \(seconds) of \(Int(MacroRecorder.maxSeconds)). Steps: \(steps).", bundle: PanelSizing.resources, comment: "On the sign while a macro is being recorded: seconds gone, the most seconds there can be, steps so far.")
    }
}

/// The sign itself. It never takes the keyboard: its panel cannot become the key window.
struct MacroSignView: View {
    static let width: CGFloat = 360

    let content: MacroSignContent
    var stop: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "record.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: MacroSignContent.title).font(.system(size: 14, weight: .semibold))
                Text(verbatim: MacroSignContent.note).font(.system(size: 12)).foregroundStyle(.secondary)
                Text(verbatim: content.counts).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: stop) {
                Text("Stop", bundle: PanelSizing.resources, comment: "Button on the sign while a macro is being recorded: ends the recording.")
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.red, lineWidth: 2))
    }
}

/// The one place the sign is measured (`PanelSizing`), also used by the check tool (`PanelCheck`).
@MainActor
enum MacroSign {
    static func fit(_ content: MacroSignContent) -> PanelSizing.Fit<MacroSignView> {
        // With the largest numbers, so that the sign does not grow while it counts.
        PanelSizing.fit(MacroSignView(content: content),
                        limit: NSSize(width: MacroSignView.width, height: 400))
    }

    /// At the top of the screen, under the menu bar.
    static func origin(for size: NSSize, area: CGRect) -> NSPoint {
        NSPoint(x: floor(area.midX - size.width / 2), y: floor(area.maxY - size.height - 12))
    }

    /// A frame of AppKit (origin bottom left of the first screen) as the events see it (origin top left).
    static func global(_ frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

@MainActor
private final class MacroSignModel: ObservableObject {
    @Published var content = MacroSignContent()
}

private struct MacroLiveSignView: View {
    @ObservedObject var state: MacroSignModel
    let stop: () -> Void

    var body: some View { MacroSignView(content: state.content, stop: stop) }
}

/// One click on Stop counts although the app is not in front.
private final class MacroSignHostingView: NSHostingView<MacroLiveSignView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class MacroSignPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The signs of a recording, one on every screen, from before anything is taken down until the recording ends. No sign, no
/// recording: `handle` answers nil if one of them is not on screen.
@MainActor
final class MacroSignWindows {
    private let read: () -> MacroRecordingProgress?
    private let stop: (Int) -> Void
    private let state = MacroSignModel()
    private(set) var panels: [NSPanel] = []
    private var number: Int?
    private var timer: Timer?
    private var screenObserver: NSObjectProtocol?

    /// The screens. A check replaces these three, so nothing is ever shown by one.
    var screens: () -> [NSScreen] = { NSScreen.screens }
    var present: (NSPanel) -> Bool = { panel in
        panel.orderFrontRegardless()
        panel.display()
        return panel.isVisible
    }
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    init(read: @escaping () -> MacroRecordingProgress?, stop: @escaping (Int) -> Void) {
        self.read = read
        self.stop = stop
    }

    var content: MacroSignContent { state.content }

    /// The engine's `onMacroSign`.
    func handle(_ signState: MacroSignState) -> MacroSignShown? {
        switch signState {
        case .open(let number): return open(number)
        case .closed:
            close()
            return nil
        }
    }

    private func open(_ number: Int) -> MacroSignShown? {
        close()
        state.content = MacroSignContent()
        self.number = number
        let all = screens()
        guard !all.isEmpty else { return nil }
        // Measured with the widest numbers there can be.
        let widest = MacroSignContent(seconds: Int(MacroRecorder.maxSeconds), steps: Macro.maxSteps)
        let size = MacroSign.fit(widest).size
        guard PanelSizing.isPlausible(size) else { return nil }
        let primaryHeight = all[0].frame.height
        var shown = MacroSignShown()
        for screen in all {
            let panel = MacroSignPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
                                       defer: false)
            panel.level = .screenSaver
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = MacroSignHostingView(rootView: MacroLiveSignView(state: state, stop: { [weak self] in self?.stopClicked() }))
            host.sizingOptions = []
            panel.contentView = host
            panel.setFrame(NSRect(origin: MacroSign.origin(for: size, area: screen.visibleFrame), size: size), display: false)
            panels.append(panel)
            guard present(panel) else {
                close()
                return nil
            }
            if panel.windowNumber > 0 { shown.windows.insert(panel.windowNumber) }
            shown.frames.append(MacroSign.global(panel.frame, primaryHeight: primaryHeight))
        }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Also while a menu or a slider tracks.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Screens came or went: the signs are no longer where the engine was told. When in doubt, it ends.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopClicked() }
        }
        announce(MacroSignContent.title + ". " + MacroSignContent.note)
        return shown
    }

    func refresh() {
        guard number != nil, let progress = read() else { return }
        let next = MacroSignContent(seconds: Int(progress.seconds), steps: progress.steps)
        if next != state.content { state.content = next }
    }

    func stopClicked() {
        if let number { stop(number) }
    }

    private func close() {
        let wasOpen = timer != nil
        number = nil
        timer?.invalidate()
        timer = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels = []
        if wasOpen {
            announce(String(localized: "The recording has ended", bundle: PanelSizing.resources, comment: "Said by VoiceOver when the recording of a macro ends."))
        }
    }
}

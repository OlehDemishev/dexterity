import AppKit
import SwiftUI

/// Shows the question before the Trash is emptied (#172). `answer` comes at most once: true empties.
protocol TrashQuestionPresenting: AnyObject {
    /// Shows it, or brings the one of this number to the front.
    func show(number: Int, answer: @escaping (_ empty: Bool) -> Void)
    /// Gone without an answer: the engine already took it as no.
    func close()
}

/// Return and Enter do nothing, and neither does a key that repeats: a key still held down from the shortcut that asked cannot
/// say yes. Escape says no. Neither button is the default one.
final class TrashQuestionPanel: NSPanel {
    var onEscape: () -> Void = {}

    static func ignores(keyCode: UInt16, isRepeat: Bool) -> Bool {
        isRepeat || keyCode == 36 || keyCode == 76
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.keyCode == 53 { return onEscape() }
            if Self.ignores(keyCode: event.keyCode, isRepeat: event.isARepeat) { return }
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }
}

final class TrashQuestionWindow: NSObject, TrashQuestionPresenting, NSWindowDelegate {
    private var panel: TrashQuestionPanel?
    private var number: Int?
    private var answer: ((Bool) -> Void)?

    func show(number: Int, answer: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            if number != self.number || panel == nil {
                close()
                self.number = number
                self.answer = answer
                panel = makePanel()
                panel?.center()
            }
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
        }
    }

    func close() {
        answer = nil
        number = nil
        let old = panel
        panel = nil
        MainActor.assumeIsolated {
            old?.delegate = nil
            old?.orderOut(nil)
        }
    }

    /// The close button of the window.
    func windowWillClose(_ notification: Notification) { finish(false) }

    private func finish(_ empty: Bool) {
        let answer = self.answer
        close()
        answer?(empty)
    }

    @MainActor private func makePanel() -> TrashQuestionPanel {
        let view = TrashQuestionView(cancel: { [weak self] in self?.finish(false) }, empty: { [weak self] in self?.finish(true) })
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.sizingOptions = []
        let panel = TrashQuestionPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                                       backing: .buffered, defer: false)
        panel.title = String(localized: "Empty Trash", comment: "Title of the window that asks before the Trash is emptied. Use Finder's words.")
        panel.contentView = host
        panel.level = .modalPanel
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.finish(false) }
        return panel
    }
}

struct TrashQuestionView: View {
    var cancel: () -> Void
    var empty: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "trash")
                .font(.system(size: 34))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Are you sure you want to permanently erase the items in the Trash?", comment: "Question before the Trash is emptied. Use the sentence Finder asks.")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("You can’t undo this action.", comment: "Under the question before the Trash is emptied. Use Finder's sentence.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(action: cancel) { Text("Cancel") }
                    Button(role: .destructive, action: empty) {
                        Text("Empty Trash", comment: "Button that empties the Trash. Use Finder's words.")
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

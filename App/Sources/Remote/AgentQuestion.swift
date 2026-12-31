import AppKit
import SwiftUI
import DexterityCore

/// Asks before an AI agent's request is done (ADR-0073). One at a time; no answer in 60 s is a no. No button is the default.
@MainActor
final class AgentQuestion: NSObject, NSWindowDelegate {
    private var panel: TrashQuestionPanel?
    private var answer: ((Bool) -> Void)?
    private var number = 0

    /// False at once while another question is open.
    func ask(_ request: DexRequest, answer: @escaping (Bool) -> Void) {
        guard panel == nil else { return answer(false) }
        number += 1
        let number = self.number
        self.answer = answer
        let host = NSHostingView(rootView: AgentQuestionView(question: Self.text(request),
                                                             allow: { [weak self] in self?.finish(true) },
                                                             refuse: { [weak self] in self?.finish(false) }))
        let size = host.fittingSize
        host.sizingOptions = []
        let panel = TrashQuestionPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                                       backing: .buffered, defer: false)
        panel.title = "Dexterity"
        panel.contentView = host
        panel.level = .modalPanel
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.finish(false) }
        self.panel = panel
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            if self?.number == number { self?.finish(false) }
        }
    }

    static func text(_ request: DexRequest) -> String {
        switch request {
        case .run(let name):
            return String(localized: "An AI agent asks to run the rule “\(VisibleText.make(name).text)”.", comment: "Question before an AI agent's request is done. The value is the rule's name. Use the quotation marks of your language.")
        case .awake:
            return String(localized: "An AI agent asks to keep your Mac awake.", comment: "Question before an AI agent's request is done.")
        default:
            return String(localized: "An AI agent asks to stop keeping your Mac awake.", comment: "Question before an AI agent's request is done.")
        }
    }

    func windowWillClose(_ notification: Notification) { finish(false) }

    private func finish(_ allowed: Bool) {
        let answer = self.answer
        self.answer = nil
        number += 1
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        answer?(allowed)
    }
}

struct AgentQuestionView: View {
    var question: String
    var allow: () -> Void
    var refuse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: question).font(.headline).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(action: refuse) { Text("Don’t Allow", comment: "Button: refuse an AI agent's request. Use macOS's words.") }
                Button(action: allow) { Text("Allow", comment: "Button: let an AI agent's request be done. Use macOS's words.") }
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

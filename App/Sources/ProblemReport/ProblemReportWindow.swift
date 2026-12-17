import SwiftUI
import DexterityCore

/// "Report a Problem" (#10, ADR-0015): shows exactly what would be sent, lets the user add a few words,
/// and opens a prefilled public GitHub issue only when they press the button. Opened from the menu, or
/// once after a crash. A SwiftUI `Window` scene, like the Rules window (#17).
struct ProblemReportWindow: View {
    static let id = "problem-report"

    @EnvironmentObject var problem: ProblemReportModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    whatHappenedField
                    touchRecording
                    issueText
                }
                .padding(.trailing, 4)
            }
            Divider()
            buttons
        }
        .padding(16)
        .frame(minWidth: 420, idealWidth: 560, minHeight: 380, idealHeight: 620)
        .background(WindowFinder { window in
            // After a crash the app is not active, so a new window would open behind the front app's
            // window. Put it in front without activating the app or making it key: it is seen, and the
            // keyboard stays with the app the user is typing in.
            if !problem.openedByUser { window.orderFrontRegardless() }
        })
        .onAppear {
            problem.isWindowOpen = true
            problem.refresh()
            // Opened from the menu: come to the front as usual.
            if problem.openedByUser { NSApp.activate(ignoringOtherApps: true) }
        }
        .onDisappear {
            // Closed by a button or the close box: now the crash counts as shown.
            problem.isWindowOpen = false
            problem.finish()
            problem.openedByUser = false
        }
    }

    private var isCrash: Bool { problem.report?.crash != nil }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isCrash ? "exclamationmark.triangle" : "ladybug")
                .font(.largeTitle)
                .foregroundStyle(isCrash ? .orange : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(isCrash ? "Dexterity quit unexpectedly last time" : "Report a Problem")
                    .font(.headline)
                Text("Nothing has been sent. “Open GitHub Issue…” opens a new public issue in your browser with the text below. Anyone can read it. You can still change it there, and nothing is posted until you press Submit on GitHub.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var whatHappenedField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What happened?").font(.subheadline.weight(.semibold))
            TextEditor(text: $problem.whatHappened)
                .font(.body)
                .frame(minHeight: 60, maxHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                .accessibilityLabel("What happened?")
                .accessibilityHint("Optional. Your words go into the public issue.")
            Text("Optional. Please don’t write anything private: the issue is public.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var touchRecording: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Attach a touch recording", isOn: $problem.attachTouchRecording)
                .disabled(problem.latestTouchRecording == nil)
            if let file = problem.latestTouchRecording {
                HStack {
                    Text(file.lastPathComponent)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Show in Finder") { problem.revealRecording() }
                        .controlSize(.small)
                }
                Text("GitHub can’t take files through a link. After the issue opens, drag this file into it. A recording holds finger positions on the trackpad only, never keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No recording yet. To make one, choose Record touches in the menu, repeat the gesture, then stop.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var issueText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This is the full text that will be in the issue").font(.subheadline.weight(.semibold))
            if let draft = problem.draft {
                Text(verbatim: "Title: " + draft.title)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Text(verbatim: draft.body)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    .accessibilityLabel("Text of the issue")
                    .accessibilityValue(draft.body)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var buttons: some View {
        HStack {
            Spacer()
            Button("Don’t Send") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close without sending anything")
            Button("Open GitHub Issue…") {
                problem.openIssue()
                dismiss()
            }
            // No Return shortcut: Return belongs to the text field, and must never open the browser.
            .disabled(problem.draft == nil)
            .help("Opens a prefilled public issue in your browser. Nothing is posted until you press Submit there.")
        }
    }
}

/// Hands over the NSWindow a SwiftUI view is in, once it is in one.
private struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window { found(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

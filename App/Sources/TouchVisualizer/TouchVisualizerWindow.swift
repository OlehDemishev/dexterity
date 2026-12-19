import SwiftUI
import DexterityCore

/// The Touch Visualizer (#54, ADR-0037): the fingers live on a drawing of the trackpad, the zones its
/// gestures use, and in plain words what Dexterity recognized and what came of it, or why nothing was
/// recognized. Touches can be recorded here, with a name, for bug reports and test fixtures. Opened from the
/// menu and from Settings → Gestures; reads the trackpad only while it is open, and keeps nothing.
struct TouchVisualizerWindow: View {
    static let id = "touch-visualizer"

    @EnvironmentObject var visualizer: TouchVisualizerModel
    /// Observed so the notices, the device, the recording state and the drawing's settings change without a
    /// touch: the module turned off, Pause, a recording from the menu, an unplugged trackpad.
    @EnvironmentObject var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ForEach(visualizer.notices, id: \.self) { notice in
                Label {
                    Text(verbatim: notice.message)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: notice.hidesTouches ? "exclamationmark.triangle" : "pause.circle")
                        .accessibilityHidden(true)
                }
                .font(.callout)
                .foregroundStyle(.orange)
            }
            HStack(alignment: .top, spacing: 16) {
                TouchSurfaceView(surface: visualizer.surface(for: visualizer.update), update: visualizer.update,
                                 trail: visualizer.trail)
                    .frame(minWidth: 320, maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
                SideColumn(check: visualizer.gestureCheck, history: visualizer.history.entries, slide: visualizer.update?.slide, shape: visualizer.update?.shape, palm: visualizer.update?.palm, shapes: visualizer.shapes)
            }
            Text("Dashed lines: the upper and lower part and the quarters that taps can use. Shaded: the strips along the edges where an edge slide starts.", comment: "Touch Visualizer: legend under the drawn trackpad.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            BottomSection(check: visualizer.gestureCheck)
        }
        .padding(16)
        .frame(minWidth: 700, idealWidth: 820, minHeight: 520, idealHeight: 620)
        .background(WindowFinder { visualizer.attach($0) })
        .onAppear { visualizer.reduceMotion = reduceMotion }
        .onChange(of: reduceMotion) { visualizer.reduceMotion = reduceMotion }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Try a gesture on the trackpad. Dexterity shows your fingers, the zones its gestures use, and what it recognized, or why not.", comment: "Touch Visualizer: the sentence at the top of the window.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if let device = visualizer.deviceTitle {
                    Text(verbatim: device)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if visualizer.isRecording {
                Label {
                    Text("Recording", comment: "Touch Visualizer: shown in the corner while touches are being recorded.")
                } icon: {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                }
                .font(.callout.weight(.semibold))
            }
        }
    }
}

/// Beside the drawing: the verdicts, or the gesture check while one runs or shows its summary (#79).
private struct SideColumn: View {
    @ObservedObject var check: GestureCheckModel
    let history: [SessionVerdict]
    /// A slide with 3-5 fingers under way or just ended (#84): its progress, in words from the Kit.
    var slide: SlideReadout?
    /// A shape just drawn (ADR-0046): what it was, or why it was none, in words from the Kit.
    var shape: ShapeReadout?
    /// What palm rejection did in this touch (ADR-0047), in words from the Kit.
    var palm: PalmReadout?
    var shapes = ShapeLibrary.readyMade

    var body: some View {
        // Scrolls when the reasons are long, so the window keeps its size.
        ScrollView {
            Group {
                if check.run != nil {
                    GestureCheckPanel(check: check)
                } else {
                    VerdictPanel(history: history, slide: slide, shape: shape, palm: palm, shapes: shapes)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: check.run != nil ? 340 : 300)
    }
}

/// Under the drawing: recording touches, and the way into the gesture check; nothing while a check runs, which
/// records by itself.
private struct BottomSection: View {
    @ObservedObject var check: GestureCheckModel
    @EnvironmentObject var visualizer: TouchVisualizerModel
    @EnvironmentObject var app: AppModel

    var body: some View {
        if check.run == nil {
            VStack(alignment: .leading, spacing: 10) {
                RecordingSection()
                Divider()
                HStack(alignment: .firstTextBaseline) {
                    Text("Try each gesture Dexterity knows, one at a time: the window says whether it recognized it and saves your touches, so the gestures can be tuned to your hands. About 15 minutes.", comment: "Touch Visualizer: next to the button that starts the gesture check.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { check.start() } label: {
                        Text("Check Gestures…", comment: "Touch Visualizer: button that starts the guided gesture check in this window.")
                    }
                    .disabled(visualizer.isRecording)
                }
            }
        }
    }
}

/// What came of the latest touches, newest first.
private struct VerdictPanel: View {
    let history: [SessionVerdict]
    let slide: SlideReadout?
    let shape: ShapeReadout?
    let palm: PalmReadout?
    let shapes: ShapeLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What happened", comment: "Touch Visualizer: heading over the result of the last touch.")
                .font(.headline)
            if let slide {
                Text(verbatim: slide.sentence)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let sentence = palm?.sentence {
                Label {
                    Text(verbatim: sentence)
                } icon: {
                    Image(systemName: "hand.raised").accessibilityHidden(true)
                }
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let sentence = shape?.sentence(shapes: shapes) {
                Text(verbatim: sentence)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let latest = history.first {
                VerdictRow(verdict: latest.verdict, prominent: true, shapes: shapes)
                if history.count > 1 {
                    Text("Before", comment: "Touch Visualizer: heading over the results of earlier touches.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    ForEach(history.dropFirst(), id: \.session) { entry in
                        VerdictRow(verdict: entry.verdict, prominent: false, shapes: shapes)
                    }
                }
            } else {
                Text("No touch yet.", comment: "Touch Visualizer: nothing has been touched since the window opened.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct VerdictRow: View {
    let verdict: TouchVerdict
    let prominent: Bool
    let shapes: ShapeLibrary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: verdict.headline(shapes: shapes))
                    .font(prominent ? .body.weight(.semibold) : .caption)
                    .fixedSize(horizontal: false, vertical: true)
                if prominent {
                    // The gesture on a line of its own, the reason under it: never joined into one sentence.
                    ForEach(Array(verdict.misses.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: entry.kind.title)
                                .font(.caption.weight(.semibold))
                            Text(verbatim: entry.miss.message(shapes: shapes))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if verdict.ran { return "checkmark.circle.fill" }
        if case .nothing = verdict { return "xmark.circle" }
        return "exclamationmark.circle"
    }

    private var color: Color {
        if verdict.ran { return .green }
        if case .nothing = verdict { return .secondary }
        return .orange
    }
}

/// Record touches with a name, for a bug report or a test fixture (ADR-0007).
private struct RecordingSection: View {
    @EnvironmentObject var visualizer: TouchVisualizerModel
    /// The recording state lives in the app's status; a recording may start or stop from the menu.
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Record touches").font(.headline)
            HStack {
                TextField(text: $visualizer.label, prompt: Text(verbatim: "edge-left-up")) {
                    Text("Name", comment: "Touch Visualizer: label of the field for the name of a touch recording.")
                }
                .frame(maxWidth: 260)
                .disabled(visualizer.isRecording)
                .onSubmit { if !visualizer.isRecording { visualizer.startRecording() } }
                Menu {
                    ForEach(TouchRecordingLabel.suggestions(for: visualizer.label), id: \.self) { name in
                        Button { visualizer.label = name } label: { Text(verbatim: name) }
                    }
                } label: {
                    Image(systemName: "text.badge.plus")
                        .accessibilityLabel(Text("Suggested names", comment: "Touch Visualizer: menu of names for a touch recording."))
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(visualizer.isRecording)
                .help(Text("Suggested names", comment: "Touch Visualizer: menu of names for a touch recording."))
                if visualizer.isRecording {
                    Button { visualizer.stopRecording() } label: { Text("Stop recording") }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button { visualizer.startRecording() } label: {
                        Text("Start recording", comment: "Touch Visualizer: starts recording touches under the name typed.")
                    }
                }
                Spacer()
            }
            status
            Text("A recording holds finger positions and times, never keys. To record without running rules, turn on Pause in the menu first.", comment: "Touch Visualizer: under the recording controls.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var status: some View {
        if visualizer.isRecording {
            if let slug = visualizer.slug {
                Text("Recording “\(slug)”… Repeat the gesture a few times, then stop.", comment: "Touch Visualizer: while recording; the value is the recording's name.")
                    .font(.callout)
            } else {
                Text("Recording… Repeat the gesture a few times, then stop.", comment: "Touch Visualizer: while recording without a name.")
                    .font(.callout)
            }
        } else if let file = visualizer.savedRecording {
            HStack {
                Text("Saved as \(file.lastPathComponent)", comment: "Touch Visualizer: after a recording; the value is the file's name.")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Button("Show in Finder") { visualizer.revealRecording() }
                    .controlSize(.small)
            }
        }
    }
}

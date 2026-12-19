import SwiftUI
import DexterityCore

/// The gesture check's column in the Touch Visualizer window (#79, ADR-0045): the step, its attempts and the last
/// touch in the visualizer's own words, then a summary. The drawn trackpad stays beside it, so the user sees what
/// his fingers do. Thin: everything it shows comes from `GestureCheckModel` and the core.
struct GestureCheckPanel: View {
    @ObservedObject var check: GestureCheckModel

    var body: some View {
        if let run = check.run {
            if let step = run.current {
                StepView(check: check, run: run, step: step)
            } else {
                SummaryView(check: check, run: run)
            }
        }
    }
}

private struct StepView: View {
    @ObservedObject var check: GestureCheckModel
    let run: GestureCheckRun
    let step: GestureCheckStep

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: step.group.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Step \(run.index + 1) of \(run.steps.count)", comment: "Gesture check: which step this is, of how many.")
                    .font(.headline)
            }
            .accessibilityElement(children: .combine)
            Text(verbatim: step.instruction)
                .fixedSize(horizontal: false, vertical: true)
            if let hint = step.hint {
                Text(verbatim: hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if step.isManual {
                Label {
                    Text("Your rules run as usual in this step.", comment: "Gesture check: in a step the user tries by hand, his own rules work.")
                } icon: {
                    Image(systemName: "play.circle").accessibilityHidden(true)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                noteField
                // Side by side where they fit (English), one under the other where they do not (German).
                ViewThatFits(in: .horizontal) {
                    HStack { answers }
                    VStack(alignment: .leading) { answers }
                }
            } else {
                Label {
                    Text("Your rules do not run in this step.", comment: "Gesture check: during an automatic step, Dexterity runs none of the user's rules, as when paused.")
                } icon: {
                    Image(systemName: "pause.circle").accessibilityHidden(true)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                AttemptsView(attempts: run.currentRecord?.attempts ?? [], repetitions: step.repetitions)
                LastTouchView(check: check)
                noteField
                Button { check.skip() } label: {
                    Text("Skip Step", comment: "Gesture check: button that leaves the current step out and goes to the next one.")
                }
            }
            Divider()
            HStack {
                Button { check.back() } label: {
                    Text("Back", comment: "Gesture check: button that goes back to the step before, from its start.")
                }
                .disabled(run.index == 0)
                Spacer()
                Button { check.stop() } label: {
                    Text("Stop", comment: "Gesture check: button that ends the check here; what was done is saved.")
                }
            }
        }
    }

    @ViewBuilder private var answers: some View {
        Button { check.answer(.works) } label: {
            Text("Works", comment: "Gesture check: answer to a step tried by hand: it works as described.")
        }
        Button { check.answer(.doesNotWork) } label: {
            Text("Does Not Work", comment: "Gesture check: answer to a step tried by hand: it does not work as described.")
        }
        Button { check.answer(.skipped) } label: {
            Text("Skip", comment: "Gesture check: answer to a step tried by hand: not tried.")
        }
    }

    private var noteField: some View {
        TextField(text: $check.note, prompt: Text("Note (optional)", comment: "Gesture check: placeholder of the note field."), axis: .vertical) {
            Text("Note", comment: "Gesture check: label of a field for a short note on the step, saved with the results.")
        }
        .lineLimit(1...4)
    }
}

/// One mark per attempt: a tick, a cross, or a dot for a touch only watched.
private struct AttemptsView: View {
    let attempts: [GestureCheckAttempt]
    let repetitions: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Attempts: \(attempts.count) of \(repetitions)", comment: "Gesture check: how many touches of the step were judged, of how many it asks for.")
                .font(.callout)
            HStack(spacing: 4) {
                ForEach(0..<max(repetitions, attempts.count), id: \.self) { index in
                    mark(index < attempts.count ? attempts[index].result : nil)
                }
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func mark(_ result: GestureCheckAttempt.Result?) -> some View {
        switch result {
        case .passed?: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed?: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .observed?: Image(systemName: "circle.inset.filled").foregroundStyle(.blue)
        case nil: Image(systemName: "circle").foregroundStyle(.secondary)
        }
    }
}

/// The last touch judged: right or not, what the check recognized, and why the gestures it watched for were not.
private struct LastTouchView: View {
    @ObservedObject var check: GestureCheckModel

    var body: some View {
        if let attempt = check.lastAttempt {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: check.resultText(attempt.result))
                    .font(.body.weight(.semibold))
                Text(verbatim: check.recognizedText(attempt.recognized))
                    .font(.callout)
                if let verdict = check.lastVerdict?.verdict {
                    // The gesture on a line of its own, the reason under it, as in the visualizer.
                    ForEach(Array(verdict.misses.enumerated()), id: \.offset) { _, entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: entry.kind.title)
                                .font(.caption.weight(.semibold))
                            Text(verbatim: entry.miss.message(shapes: check.shapes))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct SummaryView: View {
    @ObservedObject var check: GestureCheckModel
    let run: GestureCheckRun

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if run.stopped {
                Text("Check stopped", comment: "Gesture check: heading of the summary when the user stopped before the end.")
                    .font(.headline)
            } else {
                Text("Check finished", comment: "Gesture check: heading of the summary after the last step.")
                    .font(.headline)
            }
            ForEach(run.summary, id: \.group) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: line.group.title)
                        .font(.callout.weight(.semibold))
                    Text("Passed: \(line.passed), failed: \(line.failed), watched: \(line.observed), not done: \(line.notDone)",
                         comment: "Gesture check: summary of one group of steps. Steps that passed (or work), failed (or do not work), were only watched, and were skipped or not reached.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if check.folder != nil {
                Text("The results and your touches are saved in one folder, beside the touch recordings.", comment: "Gesture check: under the summary.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack { resultButtons }
                    VStack(alignment: .leading) { resultButtons }
                }
            }
            HStack {
                Spacer()
                Button("Done") { check.close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private var resultButtons: some View {
        Button("Show in Finder") { check.revealResults() }
        Button { check.copyResults() } label: {
            Text("Copy Results", comment: "Gesture check: copies the results, as plain text, to the clipboard.")
        }
    }
}
